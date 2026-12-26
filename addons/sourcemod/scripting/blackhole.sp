#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#include <vphysics>
#define REQUIRE_PLUGIN

native void Overlay_RestorePersonal(int client);

#define PLUGIN_VERSION "1.0.0"
#define BH_TAG "\x07AA44FF[Black Hole]\x01"

#define MAX_BLACKHOLES 2
#define BH_DURATION 8.0
#define BH_PULL_RADIUS 680.0
#define BH_CORE_RADIUS 115.0

#define BH_CORE_MODEL "models/props_halloween/eyeball_projectile.mdl"
#define BH_SOUND_OPEN "halloween/merasmus_spell.wav"
#define BH_SOUND_HUM "weapons/teleporter_spin2.wav"
#define BH_SOUND_COLLAPSE "ambient/explosions/citadel_end_explosion1.wav"

enum struct BlackHoleEntry
{
	bool active;
	int ownerUserId;
	int coreEntRef;
	int vortexEntRef;
	float origin[3];
	float createdAt;
	float expiresAt;
	float nextRingAt;
	float nextVoidDmgAt;
	float nextPhysPullAt;
}

// =========================================================================
// Globals
// =========================================================================

ConVar g_cvEnabled = null;
ConVar g_cvCooldown = null;
ConVar g_cvAdminCooldown = null;

BlackHoleEntry g_BlackHoles[MAX_BLACKHOLES];
Handle g_hTickTimer = null;
float g_fNextUse[MAXPLAYERS + 1];
bool g_bVoidOverlayActive[MAXPLAYERS + 1];

int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "Black Hole Launcher",
	author = "Monkedas Server",
	description = "Launch a swirling gravitational singularity that pulls players, projectiles, and physics props before imploding (!blackhole)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	MarkNativeAsOptional("Dim_IsSameDimension");
	MarkNativeAsOptional("Overlay_RestorePersonal");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_blackhole_enabled", "1", "Enable Black Hole Launcher (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCooldown = CreateConVar("sm_blackhole_cooldown", "20.0", "Cooldown in seconds for regular players", FCVAR_NOTIFY, true, 1.0, false);
	g_cvAdminCooldown = CreateConVar("sm_blackhole_admin_cooldown", "5.0", "Cooldown in seconds for admins", FCVAR_NOTIFY, true, 0.5, false);

	RegConsoleCmd("sm_blackhole", Command_BlackHole, "Launch a gravitational black hole at your crosshair");
	RegConsoleCmd("sm_bh", Command_BlackHole, "Launch a gravitational black hole at your crosshair");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	for (int i = 0; i < MAX_BLACKHOLES; i++)
		ResetSlot(i);

	for (int c = 1; c <= MaxClients; c++)
		g_fNextUse[c] = 0.0;

	g_hTickTimer = CreateTimer(0.1, Timer_BlackHoleTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapStart()
{
	PrecacheModel(BH_CORE_MODEL, true);
	PrecacheSound(BH_SOUND_OPEN, true);
	PrecacheSound(BH_SOUND_HUM, true);
	PrecacheSound(BH_SOUND_COLLAPSE, true);

	g_iBeamSprite = PrecacheModel("materials/sprites/laser.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	ClearAllBlackHoles();
	for (int c = 1; c <= MaxClients; c++)
		g_fNextUse[c] = 0.0;

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.1, Timer_BlackHoleTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllBlackHoles();
	g_hTickTimer = null;
}

public void OnPluginEnd()
{
	ClearAllBlackHoles();
	delete g_hTickTimer;
}

public void OnClientDisconnect(int client)
{
	g_fNextUse[client] = 0.0;
	g_bVoidOverlayActive[client] = false;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllBlackHoles();
}

// =========================================================================
// Mode Gating
// =========================================================================

bool IsBlackHoleAllowed(int client, bool notify)
{
	if (g_cvEnabled == null || !g_cvEnabled.BoolValue)
	{
		if (notify)
			PrintToChat(client, "%s Black Hole Launcher is currently disabled.", BH_TAG);
		return false;
	}

	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));

		if (StrEqual(mode, "deathrun", false)
			|| StrEqual(mode, "prophunt", false)
			|| StrEqual(mode, "vsh", false)
			|| StrEqual(mode, "dodgeball", false)
			|| StrEqual(mode, "jailbreak", false)
			|| StrEqual(mode, "microtf2", false)
			|| StrEqual(mode, "zi", false)
			|| StrEqual(mode, "smashbros", false)
			|| StrEqual(mode, "bowling", false)
			|| StrEqual(mode, "surf", false))
		{
			if (notify)
				PrintToChat(client, "%s Disabled in \x03%s\x01 mode.", BH_TAG, mode);
			return false;
		}
	}

	return true;
}

// =========================================================================
// Command & Spawning
// =========================================================================

public Action Command_BlackHole(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!IsBlackHoleAllowed(client, true))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now < g_fNextUse[client])
	{
		PrintToChat(client, "%s Singularity recharging (%.1fs remaining).", BH_TAG, g_fNextUse[client] - now);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int i = 0; i < MAX_BLACKHOLES; i++)
	{
		if (!g_BlackHoles[i].active)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
	{
		PrintToChat(client, "%s Maximum active black holes reached (%d). Wait for one to collapse!", BH_TAG, MAX_BLACKHOLES);
		return Plugin_Handled;
	}

	float eyePos[3], eyeAng[3], fwd[3], targetPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (TR_DidHit(tr))
	{
		float hitPos[3], hitNormal[3];
		TR_GetEndPosition(hitPos, tr);
		TR_GetPlaneNormal(tr, hitNormal);

		float dist = GetVectorDistance(eyePos, hitPos);
		if (dist > 1100.0)
		{
			targetPos[0] = eyePos[0] + fwd[0] * 1100.0;
			targetPos[1] = eyePos[1] + fwd[1] * 1100.0;
			targetPos[2] = eyePos[2] + fwd[2] * 1100.0;
		}
		else
		{
			// Hover cleanly off the impacted surface
			targetPos[0] = hitPos[0] + hitNormal[0] * 85.0;
			targetPos[1] = hitPos[1] + hitNormal[1] * 85.0;
			targetPos[2] = hitPos[2] + hitNormal[2] * 85.0;
		}
	}
	else
	{
		targetPos[0] = eyePos[0] + fwd[0] * 700.0;
		targetPos[1] = eyePos[1] + fwd[1] * 700.0;
		targetPos[2] = eyePos[2] + fwd[2] * 700.0;
	}
	delete tr;

	SpawnBlackHole(slot, client, targetPos);

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	float cd = isAdmin ? g_cvAdminCooldown.FloatValue : g_cvCooldown.FloatValue;
	g_fNextUse[client] = now + cd;

	return Plugin_Handled;
}

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, int client)
{
	return (entity > MaxClients || entity == 0);
}

void SpawnBlackHole(int slot, int client, const float pos[3])
{
	int core = CreateEntityByName("prop_dynamic_override");
	if (core == -1)
		return;

	DispatchKeyValue(core, "model", BH_CORE_MODEL);
	DispatchKeyValue(core, "solid", "0");
	DispatchSpawn(core);
	SetEntPropFloat(core, Prop_Send, "m_flModelScale", 1.8);
	SetEntityRenderMode(core, RENDER_TRANSCOLOR);
	SetEntityRenderColor(core, 15, 0, 30, 245);
	TeleportEntity(core, pos, NULL_VECTOR, NULL_VECTOR);

	if (GetFeatureStatus(FeatureType_Native, "Dim_TagEntityToClient") == FeatureStatus_Available)
		Dim_TagEntityToClient(core, client);

	int vortex = SpawnParticleAt(pos, "eyeboss_vortex_blue", client);

	EmitSoundToAll(BH_SOUND_OPEN, core, SNDCHAN_AUTO, SNDLEVEL_GUNFIRE, SND_NOFLAGS, 0.9);
	EmitSoundToAll(BH_SOUND_HUM, core, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7);

	float now = GetGameTime();
	g_BlackHoles[slot].active = true;
	g_BlackHoles[slot].ownerUserId = GetClientUserId(client);
	g_BlackHoles[slot].coreEntRef = EntIndexToEntRef(core);
	g_BlackHoles[slot].vortexEntRef = (vortex != -1) ? EntIndexToEntRef(vortex) : INVALID_ENT_REFERENCE;
	g_BlackHoles[slot].origin = pos;
	g_BlackHoles[slot].createdAt = now;
	g_BlackHoles[slot].expiresAt = now + BH_DURATION;
	g_BlackHoles[slot].nextRingAt = now;
	g_BlackHoles[slot].nextVoidDmgAt = now + 0.35;
	g_BlackHoles[slot].nextPhysPullAt = now;

	PrintToChat(client, "%s Singularity deployed! Collapsing in %.0fs.", BH_TAG, BH_DURATION);
}

int SpawnParticleAt(const float pos[3], const char[] effectName, int owner)
{
	int p = CreateEntityByName("info_particle_system");
	if (p == -1)
		return -1;

	DispatchKeyValue(p, "effect_name", effectName);
	DispatchKeyValue(p, "start_active", "1");
	DispatchSpawn(p);
	ActivateEntity(p);
	TeleportEntity(p, pos, NULL_VECTOR, NULL_VECTOR);

	if (owner > 0 && IsClientInGame(owner) && GetFeatureStatus(FeatureType_Native, "Dim_TagEntityToClient") == FeatureStatus_Available)
		Dim_TagEntityToClient(p, owner);

	AcceptEntityInput(p, "Start");
	return p;
}

// =========================================================================
// Gravitational Pull & Supernova Collapse Loop
// =========================================================================

public Action Timer_BlackHoleTick(Handle timer)
{
	float now = GetGameTime();
	bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available);
	bool inVoidNow[MAXPLAYERS + 1];

	for (int i = 0; i < MAX_BLACKHOLES; i++)
	{
		if (!g_BlackHoles[i].active)
			continue;

		int core = EntRefToEntIndex(g_BlackHoles[i].coreEntRef);
		if (core == INVALID_ENT_REFERENCE || !IsValidEntity(core))
		{
			DestroyBlackHole(i, false);
			continue;
		}

		if (now >= g_BlackHoles[i].expiresAt)
		{
			DestroyBlackHole(i, true);
			continue;
		}

		float bhPos[3];
		bhPos = g_BlackHoles[i].origin;
		int owner = GetClientOfUserId(g_BlackHoles[i].ownerUserId);

		// Spin core orb
		float ang[3];
		GetEntPropVector(core, Prop_Send, "m_angRotation", ang);
		ang[1] += 28.0;
		ang[0] += 14.0;
		TeleportEntity(core, NULL_VECTOR, ang, NULL_VECTOR);

		// Pulsing purple accretion rings
		if (now >= g_BlackHoles[i].nextRingAt && g_iBeamSprite != -1 && g_iHaloSprite != -1)
		{
			g_BlackHoles[i].nextRingAt = now + 0.35;
			int ringColor[4] = { 165, 40, 255, 220 };
			TE_SetupBeamRingPoint(bhPos, 320.0, 20.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.4, 10.0, 0.0, ringColor, 10, 0);
			TE_SendToAll();
		}

		bool doVoidDmg = (now >= g_BlackHoles[i].nextVoidDmgAt);
		if (doVoidDmg)
			g_BlackHoles[i].nextVoidDmgAt = now + 0.35;

		// 1. Pull players in same dimension
		float pPos[3], delta[3], curVel[3];
		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || !IsPlayerAlive(c))
				continue;
			if (hasDim && !Dim_IsSameDimension(c, core))
				continue;

			GetClientAbsOrigin(c, pPos);
			pPos[2] += 36.0;
			float dist = GetVectorDistance(pPos, bhPos);
			if (dist > BH_PULL_RADIUS || dist < 1.0)
				continue;

			SubtractVectors(bhPos, pPos, delta);
			NormalizeVector(delta, delta);

			// Stronger pull closer to the event horizon, with slight orbital swirl
			float strength = 220.0 + (1.0 - (dist / BH_PULL_RADIUS)) * 420.0;
			GetEntPropVector(c, Prop_Data, "m_vecVelocity", curVel);

			// Unstick grounded players slightly upward so gravity can lift them
			if ((GetEntityFlags(c) & FL_ONGROUND) != 0 && curVel[2] < 120.0)
				curVel[2] = 150.0;

			curVel[0] += delta[0] * strength * 0.35;
			curVel[1] += delta[1] * strength * 0.35;
			curVel[2] += delta[2] * strength * 0.35;

			// Clamp max pull speed so players stay inside Source limits
			float spd = GetVectorLength(curVel);
			if (spd > 1100.0)
				ScaleVector(curVel, 1100.0 / spd);

			TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, curVel);

			// Vortex & event horizon void damage (scales from 6 dmg at 260 HU up to 18 dmg at core)
			if (dist <= 260.0)
			{
				inVoidNow[c] = true;
				if (!g_bVoidOverlayActive[c])
				{
					g_bVoidOverlayActive[c] = true;
					SetVoidOverlay(c, "effects/tp_eyefx/tpeye2");
				}
			}
			if (doVoidDmg && dist <= 260.0)
			{
				float frac = (dist <= BH_CORE_RADIUS) ? 1.0 : (1.0 - ((dist - BH_CORE_RADIUS) / (260.0 - BH_CORE_RADIUS)));
				float voidDmg = 6.0 + frac * 12.0;
				int dmgAttacker = (owner > 0 && IsClientInGame(owner) && c != owner && GetClientTeam(c) != GetClientTeam(owner)) ? owner : 0;
				SDKHooks_TakeDamage(c, core, dmgAttacker, voidDmg, DMG_ENERGYBEAM | DMG_PREVENT_PHYSICS_FORCE);
			}
		}

		// 2. Pull projectiles in same dimension
		int proj = -1;
		while ((proj = FindEntityByClassname(proj, "tf_projectile_*")) != -1)
		{
			if (!IsValidEntity(proj))
				continue;
			if (!IsEntityInSameDimAsCore(proj, core))
				continue;

			float prPos[3], prVel[3];
			GetEntPropVector(proj, Prop_Send, "m_vecOrigin", prPos);
			float dist = GetVectorDistance(prPos, bhPos);
			if (dist > BH_PULL_RADIUS || dist < 8.0)
				continue;

			GetEntPropVector(proj, Prop_Data, "m_vecAbsVelocity", prVel);
			float spd = GetVectorLength(prVel);
			if (spd < 50.0)
				continue;

			SubtractVectors(bhPos, prPos, delta);
			NormalizeVector(delta, delta);

			prVel[0] += delta[0] * 420.0;
			prVel[1] += delta[1] * 420.0;
			prVel[2] += delta[2] * 420.0;

			float newSpd = GetVectorLength(prVel);
			if (newSpd > 1800.0)
				ScaleVector(prVel, 1800.0 / newSpd);

			float prAng[3];
			GetVectorAngles(prVel, prAng);
			TeleportEntity(proj, NULL_VECTOR, prAng, prVel);
		}

		// 3. Pull unfrozen physics props & vehicles inward using Havok TeleportEntity + VPhysics wake
		if (now >= g_BlackHoles[i].nextPhysPullAt)
		{
			g_BlackHoles[i].nextPhysPullAt = now + 0.10;
			PullPhysicsPropsInward(bhPos, core, BH_PULL_RADIUS);
		}
	}

	// Clear void warp overlay for anyone who escaped or died
	for (int c = 1; c <= MaxClients; c++)
	{
		if (g_bVoidOverlayActive[c] && (!IsClientInGame(c) || !IsPlayerAlive(c) || !inVoidNow[c]))
		{
			g_bVoidOverlayActive[c] = false;
			ClearVoidOverlay(c);
		}
	}

	return Plugin_Continue;
}

void SetVoidOverlay(int client, const char[] material)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	char script[160];
	FormatEx(script, sizeof(script), "self.SetScriptOverlayMaterial(\"%s\")", material);
	SetVariantString(script);
	AcceptEntityInput(client, "RunScriptCode");
}

void ClearVoidOverlay(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (GetFeatureStatus(FeatureType_Native, "Overlay_RestorePersonal") == FeatureStatus_Available)
		Overlay_RestorePersonal(client);
	else
		SetVoidOverlay(client, "");
}

bool IsEntityInSameDimAsCore(int ent, int core)
{
	if (!LibraryExists("dimensions") || core == INVALID_ENT_REFERENCE || !IsValidEntity(core))
		return true;

	int coreDim = Dim_GetEntityDimension(core);
	if (coreDim <= 0)
		return true;

	int entDim = Dim_GetEntityDimension(ent);
	if (entDim <= 0)
		return true;

	return (entDim == coreDim);
}

void PullPhysicsPropsInward(const float bhPos[3], int core, float radius)
{
	bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsPhysicsObject") == FeatureStatus_Available);
	bool hasSetVel = (GetFeatureStatus(FeatureType_Native, "Phys_SetVelocity") == FeatureStatus_Available);

	char cls[48];
	float entPos[3], delta[3], pullVel[3], spin[3];

	for (int ent = MaxClients + 1; ent < 2048; ent++)
	{
		if (ent == core || !IsValidEntity(ent))
			continue;

		GetEntityClassname(ent, cls, sizeof(cls));
		if (StrContains(cls, "prop_physics", false) != 0 && StrContains(cls, "prop_vehicle", false) != 0)
			continue;

		if (!IsEntityInSameDimAsCore(ent, core))
			continue;

		// Skip frozen / static-motion props (e.g. frozen with Physics Gun)
		if (hasVPhys && (!Phys_IsPhysicsObject(ent) || !Phys_IsMotionEnabled(ent) || !Phys_IsGravityEnabled(ent)))
			continue;

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", entPos);
		float dist = GetVectorDistance(entPos, bhPos);
		if (dist > radius || dist < 1.0)
			continue;

		AcceptEntityInput(ent, "Wake");
		if (hasVPhys)
			Phys_Wake(ent);

		SubtractVectors(bhPos, entPos, delta);
		NormalizeVector(delta, delta);

		// Inward pull + orbital swirl + upward lift so grounded props lift cleanly into the vortex
		float strength = 360.0 + (1.0 - (dist / radius)) * 520.0;
		pullVel[0] = delta[0] * strength - delta[1] * 160.0;
		pullVel[1] = delta[1] * strength + delta[0] * 160.0;
		pullVel[2] = delta[2] * strength + 145.0;

		if (hasSetVel)
		{
			spin[0] = GetRandomFloat(-180.0, 180.0);
			spin[1] = GetRandomFloat(-180.0, 180.0);
			spin[2] = GetRandomFloat(-180.0, 180.0);
			Phys_SetVelocity(ent, pullVel, spin, true);
		}

		// TeleportEntity directly sets Havok IPhysicsObject velocity in C++ (works with vphysics_x64)
		TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, pullVel);
	}
}

void FlingPhysicsPropsOutward(const float bhPos[3], int core, float radius)
{
	bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsPhysicsObject") == FeatureStatus_Available);
	bool hasSetVel = (GetFeatureStatus(FeatureType_Native, "Phys_SetVelocity") == FeatureStatus_Available);

	TriggerPhysImpulse(bhPos, 650.0, radius);

	char cls[48];
	float entPos[3], push[3], spin[3];

	for (int ent = MaxClients + 1; ent < 2048; ent++)
	{
		if (ent == core || !IsValidEntity(ent))
			continue;

		GetEntityClassname(ent, cls, sizeof(cls));
		if (StrContains(cls, "prop_physics", false) != 0 && StrContains(cls, "prop_vehicle", false) != 0)
			continue;

		if (!IsEntityInSameDimAsCore(ent, core))
			continue;

		if (hasVPhys && (!Phys_IsPhysicsObject(ent) || !Phys_IsMotionEnabled(ent) || !Phys_IsGravityEnabled(ent)))
			continue;

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", entPos);
		float dist = GetVectorDistance(entPos, bhPos);
		if (dist > radius)
			continue;

		AcceptEntityInput(ent, "Wake");
		if (hasVPhys)
			Phys_Wake(ent);

		MakeVectorFromPoints(bhPos, entPos, push);
		if (GetVectorLength(push) < 1.0)
		{
			push[0] = 1.0; push[1] = 0.0; push[2] = 0.4;
		}
		NormalizeVector(push, push);

		float strength = 600.0 + (1.0 - (dist / radius)) * 1000.0;
		ScaleVector(push, strength);
		push[2] += 480.0;

		if (hasSetVel)
		{
			spin[0] = GetRandomFloat(-360.0, 360.0);
			spin[1] = GetRandomFloat(-360.0, 360.0);
			spin[2] = GetRandomFloat(-360.0, 360.0);
			Phys_SetVelocity(ent, push, spin, true);
		}

		TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, push);
	}
}

void TriggerPhysImpulse(const float pos[3], float magnitude, float radius)
{
	int exp = CreateEntityByName("env_physexplosion");
	if (exp == -1)
		return;

	char magStr[24], radStr[24];
	FloatToString(magnitude, magStr, sizeof(magStr));
	FloatToString(radius, radStr, sizeof(radStr));

	DispatchKeyValue(exp, "magnitude", magStr);
	DispatchKeyValue(exp, "radius", radStr);
	DispatchKeyValue(exp, "spawnflags", "1"); // No damage, physics force only
	DispatchSpawn(exp);
	TeleportEntity(exp, pos, NULL_VECTOR, NULL_VECTOR);
	AcceptEntityInput(exp, "Explode");
	AcceptEntityInput(exp, "Kill");
}

void DestroyBlackHole(int slot, bool supernova)
{
	float pos[3];
	pos = g_BlackHoles[slot].origin;
	int core = EntRefToEntIndex(g_BlackHoles[slot].coreEntRef);
	int vortex = EntRefToEntIndex(g_BlackHoles[slot].vortexEntRef);
	int owner = GetClientOfUserId(g_BlackHoles[slot].ownerUserId);

	if (supernova)
	{
		// Outward shockwave flinging sucked-in physics props & vehicles
		FlingPhysicsPropsOutward(pos, core, BH_PULL_RADIUS);

		if (core != INVALID_ENT_REFERENCE && IsValidEntity(core))
		{
			StopSound(core, SNDCHAN_AUTO, BH_SOUND_HUM);
			EmitSoundToAll(BH_SOUND_COLLAPSE, core, SNDCHAN_AUTO, SNDLEVEL_GUNFIRE, SND_NOFLAGS, 0.9);
		}

		if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
		{
			int burstColor[4] = { 210, 120, 255, 255 };
			TE_SetupBeamRingPoint(pos, 24.0, 950.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.6, 22.0, 0.0, burstColor, 10, 0);
			TE_SendToAll();
		}

		int burst = SpawnParticleAt(pos, "cinefx_goldrush", owner);
		if (burst != -1)
			CreateTimer(3.0, Timer_KillEntRef, EntIndexToEntRef(burst), TIMER_FLAG_NO_MAPCHANGE);

		// Screen shake nearby players
		int shake = CreateEntityByName("env_shake");
		if (shake != -1)
		{
			DispatchKeyValue(shake, "amplitude", "12");
			DispatchKeyValue(shake, "radius", "1200");
			DispatchKeyValue(shake, "duration", "1.5");
			DispatchKeyValue(shake, "frequency", "40");
			DispatchSpawn(shake);
			TeleportEntity(shake, pos, NULL_VECTOR, NULL_VECTOR);
			AcceptEntityInput(shake, "StartShake");
			CreateTimer(2.0, Timer_KillEntRef, EntIndexToEntRef(shake), TIMER_FLAG_NO_MAPCHANGE);
		}

		// Launch & damage nearby players outward on supernova collapse
		bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available);
		int inflictor = (core != INVALID_ENT_REFERENCE && IsValidEntity(core)) ? core : 0;
		float pPos[3], push[3];
		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || !IsPlayerAlive(c))
				continue;
			if (hasDim && core != INVALID_ENT_REFERENCE && IsValidEntity(core) && !Dim_IsSameDimension(c, core))
				continue;

			GetClientAbsOrigin(c, pPos);
			pPos[2] += 36.0;
			float dist = GetVectorDistance(pPos, pos);
			if (dist > 520.0)
				continue;

			SubtractVectors(pPos, pos, push);
			NormalizeVector(push, push);
			ScaleVector(push, 750.0);
			push[2] = 420.0;
			TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, push);

			// Supernova blast damage: 140 at center tapering down to 35 at 520 HU
			float blastDmg = 35.0 + (1.0 - (dist / 520.0)) * 105.0;
			int dmgAttacker = (owner > 0 && IsClientInGame(owner) && c != owner && GetClientTeam(c) != GetClientTeam(owner)) ? owner : 0;
			SDKHooks_TakeDamage(c, inflictor, dmgAttacker, blastDmg, DMG_BLAST | DMG_ENERGYBEAM);
		}
	}

	if (core != INVALID_ENT_REFERENCE && IsValidEntity(core))
	{
		StopSound(core, SNDCHAN_AUTO, BH_SOUND_HUM);
		AcceptEntityInput(core, "Kill");
	}
	if (vortex != INVALID_ENT_REFERENCE && IsValidEntity(vortex))
	{
		AcceptEntityInput(vortex, "Stop");
		AcceptEntityInput(vortex, "Kill");
	}

	ResetSlot(slot);
}

public Action Timer_KillEntRef(Handle timer, int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	return Plugin_Stop;
}

void ClearAllBlackHoles()
{
	for (int i = 0; i < MAX_BLACKHOLES; i++)
	{
		if (g_BlackHoles[i].active)
			DestroyBlackHole(i, false);
		else
			ResetSlot(i);
	}

	for (int c = 1; c <= MaxClients; c++)
	{
		if (g_bVoidOverlayActive[c])
		{
			g_bVoidOverlayActive[c] = false;
			ClearVoidOverlay(c);
		}
	}
}

void ResetSlot(int slot)
{
	g_BlackHoles[slot].active = false;
	g_BlackHoles[slot].ownerUserId = 0;
	g_BlackHoles[slot].coreEntRef = INVALID_ENT_REFERENCE;
	g_BlackHoles[slot].vortexEntRef = INVALID_ENT_REFERENCE;
}
