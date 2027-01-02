#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#include <vphysics>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox prop-ownership & Atmosphere natives
native bool Build_RegisterEntityOwner(int entity, int client, bool doll = false, bool phys = false);
native int Build_ReturnEntityOwner(int entity);
native void Build_AddToPropCount(int client, bool phys = false);
native void Build_RemoveFromPropCount(int client, bool phys = false);
native void Atmosphere_SetDimTemp(int dim, int preset, float duration);

#define PLUGIN_VERSION "1.2.0"
#define NUKE_TAG "\x07FF5500[Nuke]\x01"
#define MAX_ACTIVE_NUKES 2
#define NUKE_ANNOT_BASE 88000

// Proven solid TF2 physics hull (Concrete Pipe 1 stood upright at 90 deg pitch so it sits flat & never rolls!)
#define NUKE_PHYS_HULL_MODEL "models/props_farm/concrete_pipe001.mdl"
#define DEFAULT_NUKE_MODEL "models/props_td/atom_bomb.mdl"

#define SOUND_ALARM "mvm/mvm_bomb_warning.wav"
#define SOUND_BEEP "buttons/blip1.wav"
#define SOUND_EXPLODE_1 "mvm/mvm_bomb_explode.wav"
#define SOUND_EXPLODE_2 "ambient/explosions/citadel_end_explosion2.wav"
#define SOUND_EXPLODE_3 "ambient/explosions/explode_1.wav"
#define SOUND_RICOCHET "physics/metal/metal_solid_impact_bullet1.wav"
#define SOUND_WIND "ambient/levels/labs/teleport_winddown1.wav"

enum struct NukeEntry
{
	bool active;
	int physRef;         // solid prop_physics_override hull (touchable, shootable, PhysGun-grabbable)
	int visualRef;       // parented prop_dynamic_override (atom_bomb.mdl)
	int ownerUserId;
	int dim;
	float hp;
	bool warnedUnstable;
	bool armed;
	int countdown;
	int armingClientUserId;
	bool chainPending;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvCooldown;
ConVar g_cvNukeModel;
ConVar g_cvNukeScale;
ConVar g_cvNukeHP;

// State
NukeEntry g_Nukes[MAX_ACTIVE_NUKES];
float g_fNextNukeTime[MAXPLAYERS + 1];
int g_iPrevButtons[MAXPLAYERS + 1];

// Ragdoll yeet state for nuke victims
bool g_bPendingNukeRagdoll[MAXPLAYERS + 1];
float g_fPendingNukePush[MAXPLAYERS + 1][3];

// Persistent fallout state (survives player respawns!)
float g_fFalloutUntil = 0.0;
int g_iFalloutDim = 1;
float g_fFalloutOrigin[3];

int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
Handle g_hTickTimer = null;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Physical Nuke (G-Bombs Style)",
	author = "Monkedas Server",
	description = "Heavy physical atomic bomb: PhysGun-grabbable, E/+use to arm, shoot to blow up, mushroom cloud, ragdoll shockwave & persistent scorched fallout",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_RegisterEntityOwner");
	MarkNativeAsOptional("Build_ReturnEntityOwner");
	MarkNativeAsOptional("Build_AddToPropCount");
	MarkNativeAsOptional("Build_RemoveFromPropCount");
	MarkNativeAsOptional("Atmosphere_SetDimTemp");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled       = CreateConVar("sm_nuke_enabled", "1", "Enable Sandbox Physical Nuke (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCooldown      = CreateConVar("sm_nuke_cooldown", "90.0", "Cooldown in seconds between nuke spawns for non-admins", FCVAR_NONE, true, 5.0, true, 600.0);
	g_cvNukeModel     = CreateConVar("sm_nuke_model", DEFAULT_NUKE_MODEL, "Visual model path for the physical nuke prop");
	g_cvNukeScale     = CreateConVar("sm_nuke_scale", "2.8", "Visual scale multiplier for the physical nuke prop", FCVAR_NONE, true, 0.5, true, 8.0);
	g_cvNukeHP        = CreateConVar("sm_nuke_hp", "220.0", "Damage required to prematurely detonate an unarmed nuke", FCVAR_NONE, true, 50.0, true, 5000.0);

	RegAdminCmd("sm_nuke", Command_SpawnNuke, ADMFLAG_GENERIC, "Spawn a heavy physical nuclear bomb (Admin only)");
	RegConsoleCmd("sm_armnuke", Command_ArmNuke, "Arm a nearby physical nuclear bomb");
	RegAdminCmd("sm_clearnukes", Command_ClearNukes, ADMFLAG_SLAY, "Remove all active physical nukes");

	AddCommandListener(Listener_VoiceMenu, "voicemenu");
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);

	ClearAllNukes();
	g_hTickTimer = CreateTimer(1.0, Timer_NukeTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllNukes();
	delete g_hTickTimer;
}

public void OnMapStart()
{
	PrecacheModel(NUKE_PHYS_HULL_MODEL, true);

	char mdl[PLATFORM_MAX_PATH];
	g_cvNukeModel.GetString(mdl, sizeof(mdl));
	if (mdl[0] == '\0')
		strcopy(mdl, sizeof(mdl), DEFAULT_NUKE_MODEL);
	PrecacheModel(mdl, true);

	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	PrecacheModel("materials/sprites/glow01.vmt", true);
	PrecacheModel("materials/particle/particle_smokegrenade1.vmt", true);

	PrecacheSound(SOUND_ALARM, true);
	PrecacheSound(SOUND_BEEP, true);
	PrecacheSound(SOUND_EXPLODE_1, true);
	PrecacheSound(SOUND_EXPLODE_2, true);
	PrecacheSound(SOUND_EXPLODE_3, true);
	PrecacheSound(SOUND_RICOCHET, true);
	PrecacheSound(SOUND_WIND, true);

	g_fFalloutUntil = 0.0;
	ClearAllNukes();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(1.0, Timer_NukeTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_fFalloutUntil = 0.0;
	ClearAllNukes();
	g_hTickTimer = null;
}

public void OnClientDisconnect(int client)
{
	g_fNextNukeTime[client] = 0.0;
	g_iPrevButtons[client] = 0;
	g_bPendingNukeRagdoll[client] = false;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreNukesAllowed())
	{
		g_fFalloutUntil = 0.0;
		ClearAllNukes();
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_fFalloutUntil = 0.0;
	ClearAllNukes();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	// Re-apply nuclear fallout haze immediately when respawning during fallout!
	if (GetGameTime() < g_fFalloutUntil && IsClientInDimension(client, g_iFalloutDim))
	{
		SendClientFade(client, 800, 2200, 0x0001, 185, 78, 22, 85);
	}
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity > MaxClients && StrEqual(classname, "tf_ragdoll"))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_NukeRagdollSpawnPost);
	}
}

public void Hook_NukeRagdollSpawnPost(int entity)
{
	if (!IsValidEntity(entity))
		return;

	int victim = -1;
	if (HasEntProp(entity, Prop_Send, "m_hPlayer"))
		victim = GetEntPropEnt(entity, Prop_Send, "m_hPlayer");
	else if (HasEntProp(entity, Prop_Send, "m_iPlayerIndex"))
		victim = GetEntProp(entity, Prop_Send, "m_iPlayerIndex");
	if (victim <= 0 || victim > MaxClients || !g_bPendingNukeRagdoll[victim])
		return;

	g_bPendingNukeRagdoll[victim] = false;

	float force[3], initVel[3];
	force[0] = g_fPendingNukePush[victim][0] * 45.0;
	force[1] = g_fPendingNukePush[victim][1] * 45.0;
	force[2] = 35000.0;

	// Clamp initial velocity to Source's [-2048, 2048] SendPropVector limit to avoid DataTable warnings
	initVel[0] = ClampFloat(g_fPendingNukePush[victim][0], -1900.0, 1900.0);
	initVel[1] = ClampFloat(g_fPendingNukePush[victim][1], -1900.0, 1900.0);
	initVel[2] = 1200.0;

	SetEntPropVector(entity, Prop_Send, "m_vecForce", force);
	SetEntPropVector(entity, Prop_Send, "m_vecInitialVelocity", initVel);
	SetEntProp(entity, Prop_Send, "m_bBurning", 1);
}

float ClampFloat(float val, float minVal, float maxVal)
{
	if (val < minVal) return minVal;
	if (val > maxVal) return maxVal;
	return val;
}

// =========================================================================
// Mode Gating & Helpers
// =========================================================================

bool AreNukesAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (!LibraryExists("server_core"))
		return true;

	if (Core_IsLowPopActive())
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return (StrEqual(mode, "sandbox", false)
		|| StrEqual(mode, "trade", false)
		|| StrEqual(mode, "idle", false));
}

bool IsClientInDimension(int client, int dim)
{
	if (!LibraryExists("dimensions") || dim <= 0)
		return true;
	return (Dim_GetClientDimension(client) == dim);
}

void ClearNukeSlot(int idx)
{
	if (idx < 0 || idx >= MAX_ACTIVE_NUKES)
		return;

	HideNukeAnnotation(idx);

	int vis = EntRefToEntIndex(g_Nukes[idx].visualRef);
	if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
		AcceptEntityInput(vis, "Kill");

	int phys = EntRefToEntIndex(g_Nukes[idx].physRef);
	if (phys != INVALID_ENT_REFERENCE && IsValidEntity(phys))
		AcceptEntityInput(phys, "Kill");

	g_Nukes[idx].active = false;
	g_Nukes[idx].physRef = INVALID_ENT_REFERENCE;
	g_Nukes[idx].visualRef = INVALID_ENT_REFERENCE;
	g_Nukes[idx].ownerUserId = 0;
	g_Nukes[idx].dim = 1;
	g_Nukes[idx].hp = 0.0;
	g_Nukes[idx].warnedUnstable = false;
	g_Nukes[idx].armed = false;
	g_Nukes[idx].countdown = 0;
	g_Nukes[idx].armingClientUserId = 0;
	g_Nukes[idx].chainPending = false;
}

void ClearAllNukes()
{
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
		ClearNukeSlot(i);
}

int FindNukeSlotByEnt(int entity)
{
	int ref = EntIndexToEntRef(entity);
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (g_Nukes[i].active && (g_Nukes[i].physRef == ref || g_Nukes[i].visualRef == ref))
			return i;
	}
	return -1;
}

// =========================================================================
// Spawning (!nuke / !clearnukes)
// =========================================================================

public Action Command_ClearNukes(int client, int args)
{
	ClearAllNukes();
	g_fFalloutUntil = 0.0;
	ReplyToCommand(client, "[Nuke] Cleared all active physical nukes.");
	return Plugin_Handled;
}

public Action Command_SpawnNuke(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreNukesAllowed())
	{
		PrintToChat(client, "%s Physical Nukes are only available in Sandbox and Trade.", NUKE_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	if (!isAdmin)
	{
		PrintToChat(client, "%s Physical Nukes are restricted to Admins.", NUKE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (!isAdmin && now < g_fNextNukeTime[client])
	{
		PrintToChat(client, "%s Nuke cooldown: %.0fs remaining.", NUKE_TAG, g_fNextNukeTime[client] - now);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (g_Nukes[i].active)
		{
			int existing = EntRefToEntIndex(g_Nukes[i].physRef);
			if (existing == INVALID_ENT_REFERENCE || !IsValidEntity(existing))
				ClearNukeSlot(i);
		}
		if (!g_Nukes[i].active && slot == -1)
			slot = i;
	}

	if (slot == -1)
	{
		PrintToChat(client, "%s There are already %d active nukes in the world!", NUKE_TAG, MAX_ACTIVE_NUKES);
		return Plugin_Handled;
	}

	// Trace in front of player to find a clean drop spot
	float eyePos[3], eyeAng[3], endPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayer, client);
	if (TR_DidHit(tr))
		TR_GetEndPosition(endPos, tr);
	else
		endPos = eyePos;
	delete tr;

	float dist = GetVectorDistance(eyePos, endPos);
	if (dist > 220.0 || dist < 40.0)
	{
		float fwd[3];
		GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
		endPos[0] = eyePos[0] + fwd[0] * 120.0;
		endPos[1] = eyePos[1] + fwd[1] * 120.0;
		endPos[2] = eyePos[2] + 24.0;
	}
	else
	{
		endPos[2] += 40.0;
	}

	// Edict safety guard: refuse spawning a multi-entity nuke if near the 2048 ED_Alloc crash wall
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available && !ForgeGuard_IsEdictSafe(140))
	{
		PrintToChat(client, "%s Server entity budget is currently too high to safely spawn a nuke — clear some props first!", NUKE_TAG);
		return Plugin_Handled;
	}

	// 1. Spawn a real solid VPhysics hull (oildrum.mdl has a guaranteed .phy collision model!)
	int physHull = CreateEntityByName("prop_physics_override");
	if (physHull == -1)
		return Plugin_Handled;

	DispatchKeyValue(physHull, "model", NUKE_PHYS_HULL_MODEL);
	DispatchKeyValue(physHull, "massScale", "6.0");
	DispatchKeyValue(physHull, "physdamagescale", "0.0");
	DispatchKeyValue(physHull, "health", "999999");
	DispatchKeyValue(physHull, "targetname", "sandbox_nuke_hull");
	DispatchKeyValueVector(physHull, "origin", endPos);
	DispatchKeyValueVector(physHull, "angles", view_as<float>({90.0, 0.0, 0.0}));
	DispatchSpawn(physHull);

	// Register hull with TF2Sandbox so the owner can lift & throw it with the Physics Gun!
	if (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available)
	{
		Build_RegisterEntityOwner(physHull, client, false, true);
	}

	// Hide the collision crate AFTER Build_RegisterEntityOwner (which resets render mode!)
	SetEntityRenderMode(physHull, RENDER_NONE);
	SetEntityRenderColor(physHull, 255, 255, 255, 0);

	// Force DAMAGE_YES after Build_RegisterEntityOwner so bullets/rockets/melee always hit!
	SetEntProp(physHull, Prop_Data, "m_takedamage", 2);
	SetEntProp(physHull, Prop_Data, "m_iHealth", 999999);

	// 2. Spawn the visible giant atomic bomb prop parented to the solid VPhysics hull!
	int visual = CreateEntityByName("prop_dynamic_override");
	if (visual != -1)
	{
		char mdl[PLATFORM_MAX_PATH];
		g_cvNukeModel.GetString(mdl, sizeof(mdl));
		if (mdl[0] == '\0')
			strcopy(mdl, sizeof(mdl), DEFAULT_NUKE_MODEL);
		PrecacheModel(mdl, true);

		DispatchKeyValue(visual, "model", mdl);
		DispatchKeyValue(visual, "solid", "0");
		DispatchKeyValue(visual, "targetname", "sandbox_nuke_visual");
		DispatchKeyValueVector(visual, "origin", endPos);
		DispatchSpawn(visual);
		if (HasEntProp(visual, Prop_Send, "m_flModelScale"))
			SetEntPropFloat(visual, Prop_Send, "m_flModelScale", g_cvNukeScale.FloatValue);

		SetVariantString("!activator");
		AcceptEntityInput(visual, "SetParent", physHull);
		if (LibraryExists("dimensions"))
			Dim_TagEntityToClient(visual, client);
	}

	int dim = LibraryExists("dimensions") ? Dim_GetClientDimension(client) : 1;
	if (LibraryExists("dimensions"))
		Dim_TagEntityToClient(physHull, client);

	SDKHook(physHull, SDKHook_TraceAttack, Hook_NukeTraceAttack);
	SDKHook(physHull, SDKHook_OnTakeDamage, Hook_NukeTakeDamage);

	g_Nukes[slot].active = true;
	g_Nukes[slot].physRef = EntIndexToEntRef(physHull);
	g_Nukes[slot].visualRef = (visual != -1) ? EntIndexToEntRef(visual) : INVALID_ENT_REFERENCE;
	g_Nukes[slot].ownerUserId = GetClientUserId(client);
	g_Nukes[slot].dim = dim;
	g_Nukes[slot].hp = g_cvNukeHP.FloatValue;
	g_Nukes[slot].warnedUnstable = false;
	g_Nukes[slot].armed = false;
	g_Nukes[slot].countdown = 0;
	g_Nukes[slot].armingClientUserId = 0;
	g_Nukes[slot].chainPending = false;

	if (!isAdmin)
		g_fNextNukeTime[client] = now + g_cvCooldown.FloatValue;

	return Plugin_Handled;
}

public bool TraceFilter_IgnorePlayer(int entity, int contentsMask, int client)
{
	return (entity != client);
}

// =========================================================================
// E / +use Arming & Unstable Gunshot Trigger
// =========================================================================

public Action Command_ArmNuke(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!TryArmNearbyNuke(client))
		PrintToChat(client, "%s Move closer to an unarmed nuke to arm it!", NUKE_TAG);

	return Plugin_Handled;
}

public Action Listener_VoiceMenu(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client) || argc < 2)
		return Plugin_Continue;

	char arg1[4], arg2[4];
	GetCmdArg(1, arg1, sizeof(arg1));
	GetCmdArg(2, arg2, sizeof(arg2));
	if (arg1[0] == '0' && arg2[0] == '0')
	{
		if (TryArmNearbyNuke(client))
			return Plugin_Handled;
	}
	return Plugin_Continue;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return Plugin_Continue;

	int prev = g_iPrevButtons[client];
	g_iPrevButtons[client] = buttons;

	if (!IsPlayerAlive(client))
		return Plugin_Continue;

	if ((buttons & IN_USE) && !(prev & IN_USE))
	{
		TryArmNearbyNuke(client);
	}

	return Plugin_Continue;
}

bool TryArmNearbyNuke(int client)
{
	float pPos[3], nPos[3];
	GetClientAbsOrigin(client, pPos);

	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (!g_Nukes[i].active || g_Nukes[i].armed)
			continue;

		int ent = EntRefToEntIndex(g_Nukes[i].physRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			ClearNukeSlot(i);
			continue;
		}

		if (!IsClientInDimension(client, g_Nukes[i].dim))
			continue;

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", nPos);
		if (GetVectorDistance(pPos, nPos) <= 165.0)
		{
			ArmNuke(i, client);
			return true;
		}
	}
	return false;
}

void ArmNuke(int slot, int client)
{
	g_Nukes[slot].armed = true;
	g_Nukes[slot].countdown = 10;
	g_Nukes[slot].armingClientUserId = GetClientUserId(client);

	int vis = EntRefToEntIndex(g_Nukes[slot].visualRef);
	if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
	{
		SetEntityRenderMode(vis, RENDER_TRANSCOLOR);
		SetEntityRenderColor(vis, 255, 70, 40, 255);
	}

	EmitSoundToDim(g_Nukes[slot].dim, SOUND_ALARM, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 0.95, 100);
	ShowNukeAnnotation(slot, "NUKE ARMED — 10s!");
}

public Action Hook_NukeTraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &ammotype, int hitbox, int hitgroup)
{
	int slot = FindNukeSlotByEnt(victim);
	if (slot == -1)
		return Plugin_Continue;

	if (GetEntProp(victim, Prop_Data, "m_takedamage") != 2)
		SetEntProp(victim, Prop_Data, "m_takedamage", 2);

	return Plugin_Continue;
}

public Action Hook_NukeTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	int slot = FindNukeSlotByEnt(victim);
	if (slot == -1)
		return Plugin_Continue;

	// TF2Sandbox /del uses env_entity_dissolver (DMG_DISSOLVE) — disarm and delete cleanly instead of detonating!
	if ((damagetype & DMG_DISSOLVE) != 0)
	{
		ClearNukeSlot(slot);
		return Plugin_Continue;
	}
	if (inflictor > MaxClients && IsValidEntity(inflictor))
	{
		char infClass[48];
		GetEntityClassname(inflictor, infClass, sizeof(infClass));
		if (StrEqual(infClass, "env_entity_dissolver", false))
		{
			ClearNukeSlot(slot);
			return Plugin_Continue;
		}
	}

	if (attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker))
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	if (!IsClientInDimension(attacker, g_Nukes[slot].dim))
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	float sparkDir[3] = { 0.0, 0.0, 1.0 };
	TE_SetupSparks(damagePosition, sparkDir, 8, 2);
	TE_SendToDim(g_Nukes[slot].dim);
	EmitSoundToDim(g_Nukes[slot].dim, SOUND_RICOCHET, victim, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.9, GetRandomInt(95, 115));

	g_Nukes[slot].hp -= damage;

	if (!g_Nukes[slot].warnedUnstable && g_Nukes[slot].hp <= (g_cvNukeHP.FloatValue * 0.5) && g_Nukes[slot].hp > 0.0)
	{
		g_Nukes[slot].warnedUnstable = true;
		int vis = EntRefToEntIndex(g_Nukes[slot].visualRef);
		if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
		{
			SetEntityRenderMode(vis, RENDER_TRANSCOLOR);
			SetEntityRenderColor(vis, 255, 140, 30, 255);
		}
		ShowNukeAnnotation(slot, "UNSTABLE NUKE!");
	}

	if (g_Nukes[slot].hp <= 0.0)
	{
		DetonateNuke(slot, attacker);
	}

	damage = 0.0;
	return Plugin_Handled;
}

public Action Timer_NukeTick(Handle timer)
{
	float now = GetGameTime();

	// 1. Refresh persistent nuclear fallout haze & embers for 20s after detonation (survives respawns!)
	if (now < g_fFalloutUntil)
	{
		SendDimFade(g_iFalloutDim, 600, 1500, 0x0001, 175, 72, 20, 82);
		// Occasional smoke puff at ground zero
		float puffPos[3];
		puffPos[0] = g_fFalloutOrigin[0] + GetRandomFloat(-180.0, 180.0);
		puffPos[1] = g_fFalloutOrigin[1] + GetRandomFloat(-180.0, 180.0);
		puffPos[2] = g_fFalloutOrigin[2] + 20.0;
		SpawnTempParticle(puffPos, "fluidSmokeExpl_ring_mvm", 3.5, g_iFalloutDim);
	}

	// 2. Tick armed nuke countdowns
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (!g_Nukes[i].active)
			continue;

		int phys = EntRefToEntIndex(g_Nukes[i].physRef);
		if (phys == INVALID_ENT_REFERENCE || !IsValidEntity(phys))
		{
			ClearNukeSlot(i);
			continue;
		}

		if (!g_Nukes[i].armed)
			continue;

		g_Nukes[i].countdown--;
		if (g_Nukes[i].countdown <= 0)
		{
			int detonator = GetClientOfUserId(g_Nukes[i].armingClientUserId);
			if (detonator <= 0 || !IsClientInGame(detonator))
				detonator = GetClientOfUserId(g_Nukes[i].ownerUserId);
			DetonateNuke(i, detonator);
			continue;
		}

		int vis = EntRefToEntIndex(g_Nukes[i].visualRef);
		if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
		{
			if (g_Nukes[i].countdown % 2 == 0)
				SetEntityRenderColor(vis, 255, 35, 15, 255);
			else
				SetEntityRenderColor(vis, 255, 225, 45, 255);
		}

		int pitch = 100 + ((10 - g_Nukes[i].countdown) * 10);
		EmitSoundToDim(g_Nukes[i].dim, SOUND_BEEP, phys, SNDCHAN_AUTO, SNDLEVEL_TRAFFIC, 1.0, pitch);

		char msg[48];
		FormatEx(msg, sizeof(msg), "NUKE ARMED — %ds!", g_Nukes[i].countdown);
		ShowNukeAnnotation(i, msg);

		if (g_Nukes[i].countdown <= 5)
			PrintCenterTextDim(g_Nukes[i].dim, "NUKE DETONATION IN %d...", g_Nukes[i].countdown);
	}

	return Plugin_Continue;
}

// =========================================================================
// Full G-Bombs Detonation Sequence
// =========================================================================

void DetonateNuke(int slot, int detonator)
{
	int phys = EntRefToEntIndex(g_Nukes[slot].physRef);
	if (phys == INVALID_ENT_REFERENCE || !IsValidEntity(phys))
	{
		ClearNukeSlot(slot);
		return;
	}

	float pos[3];
	GetEntPropVector(phys, Prop_Send, "m_vecOrigin", pos);
	int dim = g_Nukes[slot].dim;
	int detUid = (detonator > 0 && detonator <= MaxClients && IsClientInGame(detonator)) ? GetClientUserId(detonator) : 0;

	// Remove bomb immediately
	ClearNukeSlot(slot);

	// Chain-detonate any other active nuke in the same dimension
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (!g_Nukes[i].active || g_Nukes[i].chainPending || g_Nukes[i].dim != dim)
			continue;

		int otherPhys = EntRefToEntIndex(g_Nukes[i].physRef);
		if (otherPhys == INVALID_ENT_REFERENCE || !IsValidEntity(otherPhys))
		{
			ClearNukeSlot(i);
			continue;
		}

		float otherPos[3];
		GetEntPropVector(otherPhys, Prop_Send, "m_vecOrigin", otherPos);
		float dist = GetVectorDistance(pos, otherPos);
		float delay = ClampFloat(0.25 + (dist / 4000.0) * 0.50, 0.25, 0.75);

		g_Nukes[i].chainPending = true;

		int otherVis = EntRefToEntIndex(g_Nukes[i].visualRef);
		if (otherVis != INVALID_ENT_REFERENCE && IsValidEntity(otherVis))
		{
			SetEntityRenderMode(otherVis, RENDER_TRANSCOLOR);
			SetEntityRenderColor(otherVis, 255, 70, 40, 255);
		}
		ShowNukeAnnotation(i, "CHAIN REACTION!");

		DataPack dp;
		CreateDataTimer(delay, Timer_ChainDetonateNuke, dp, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
		dp.WriteCell(i);
		dp.WriteCell(g_Nukes[i].physRef);
		dp.WriteCell(detUid);
	}

	// Arm 25s persistent nuclear fallout state (survives player respawns!)
	g_iFalloutDim = dim;
	g_fFalloutOrigin = pos;
	g_fFalloutUntil = GetGameTime() + 26.0;
	if (GetFeatureStatus(FeatureType_Native, "Atmosphere_SetDimTemp") == FeatureStatus_Available)
		Atmosphere_SetDimTemp(dim, 7, 26.0); // Preset 7 = Nuclear Fallout fog

	// 1. Blinding White Nuclear Flash (0.45s dramatic lead-in BEFORE shockwave kills you!)
	SendDimFade(dim, 2200, 900, 0x0001, 255, 250, 230, 255);

	// 2. Massive Stacked Map-Wide Earthquake (dimension-isolated)
	TriggerNukeShake(dim, pos, 25.0, 50.0, 9.0, 16000.0);

	// 3. Layered Nuclear Boom Audio
	EmitSoundToDim(dim, SOUND_EXPLODE_1, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 1.0, 75);
	EmitSoundToDim(dim, SOUND_EXPLODE_2, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 1.0, 85);
	EmitSoundToDim(dim, SOUND_EXPLODE_3, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 1.0, 68);

	// 4. GIGANTIC Ground Zero Payload-Finale Fireball + Blinding Sun Sprite + Towering Mushroom Smokestacks!
	SpawnTempParticle(pos, "cinefx_goldrush", 14.0, dim);
	SpawnTempParticle(pos, "mvm_hatch_destroy", 12.0, dim);
	SpawnFireballSprite(pos, 48.0, 255, 210, 120, 4.5, dim);

	// Outer base fireball ring (6 giant explosions in a 320 HU ring)
	for (int i = 0; i < 6; i++)
	{
		float ang = (float(i) / 6.0) * 6.283185;
		float rPos[3];
		rPos[0] = pos[0] + Cosine(ang) * 320.0;
		rPos[1] = pos[1] + Sine(ang) * 320.0;
		rPos[2] = pos[2] + 60.0;
		SpawnTempParticle(rPos, "mvm_hatch_destroy", 10.0, dim);
	}

	// Sky-scraping 2600-HU-tall Nuclear Mushroom Cloud Stem + Cap (visible from the other side of the map!)
	SpawnMushroomSmokestack(pos, 18.0, 2600, 480, 220, 900, 110, 255, 130, 40, dim);  // Glowing fiery inner stem
	float capBase[3];
	capBase = pos;
	capBase[2] += 180.0;
	SpawnMushroomSmokestack(capBase, 22.0, 3200, 360, 420, 1800, 320, 55, 48, 42, dim); // Massive dark billowing mushroom cloud

	// Huge ground-level shockwave rings (clamped to Source's 4096 max radius)
	SendDimRing(dim, pos, 80.0, 4000.0, 255, 220, 110, 1.8, 110.0);
	SendDimRing(dim, pos, 40.0, 3200.0, 255, 110, 20, 2.2, 85.0);

	// Spawn 10 roaring scorching crater fires across a 480 HU blast zone for 25s!
	SpawnCraterFires(pos, 25.0, dim);

	// 5. Staged Rising Mushroom Cap Explosions + 4 Map-Wide Devastating Shockwaves!
	ScheduleNukeStage(0.45, pos, dim, detUid, 1);
	ScheduleNukeStage(0.95, pos, dim, detUid, 2);
	ScheduleNukeStage(1.55, pos, dim, detUid, 3);
	ScheduleNukeStage(2.20, pos, dim, detUid, 4);
}

public Action Timer_ChainDetonateNuke(Handle timer, DataPack dp)
{
	dp.Reset();
	int slot = dp.ReadCell();
	int expectedRef = dp.ReadCell();
	int detUid = dp.ReadCell();

	if (slot < 0 || slot >= MAX_ACTIVE_NUKES || !g_Nukes[slot].active || g_Nukes[slot].physRef != expectedRef)
		return Plugin_Stop;

	int detonator = (detUid > 0) ? GetClientOfUserId(detUid) : 0;
	if (detonator <= 0 || detonator > MaxClients || !IsClientInGame(detonator))
		detonator = GetClientOfUserId(g_Nukes[slot].ownerUserId);

	DetonateNuke(slot, detonator);
	return Plugin_Stop;
}

void SpawnFireballSprite(const float pos[3], float scale, int r, int g, int b, float life, int dim = 0)
{
	int spr = CreateEntityByName("env_sprite");
	if (spr == -1)
		return;

	char scaleStr[16], colorStr[24];
	FloatToString(scale, scaleStr, sizeof(scaleStr));
	FormatEx(colorStr, sizeof(colorStr), "%d %d %d", r, g, b);

	float sPos[3];
	sPos = pos;
	sPos[2] += 180.0;

	DispatchKeyValueVector(spr, "origin", sPos);
	DispatchKeyValue(spr, "model", "materials/sprites/glow01.vmt");
	DispatchKeyValue(spr, "rendermode", "5"); // Additive glow
	DispatchKeyValue(spr, "renderamt", "255");
	DispatchKeyValue(spr, "rendercolor", colorStr);
	DispatchKeyValue(spr, "scale", scaleStr);
	DispatchSpawn(spr);
	AcceptEntityInput(spr, "ShowSprite");
	if (dim > 0 && LibraryExists("dimensions"))
		Dim_SetEntityDimension(spr, dim);

	CreateTimer(life, Timer_KillEntRef, EntIndexToEntRef(spr), TIMER_FLAG_NO_MAPCHANGE);
}

void SpawnMushroomSmokestack(const float pos[3], float burnTime, int jetLength, int speed, int startSize, int endSize, int spread, int r, int g, int b, int dim = 0)
{
	int stack = CreateEntityByName("env_smokestack");
	if (stack == -1)
		return;

	char buf[32];
	DispatchKeyValueVector(stack, "origin", pos);
	DispatchKeyValue(stack, "SmokeMaterial", "particle/particle_smokegrenade1.vmt");
	DispatchKeyValue(stack, "InitialState", "1");
	DispatchKeyValue(stack, "Rate", "28");
	IntToString(speed, buf, sizeof(buf));     DispatchKeyValue(stack, "Speed", buf);
	IntToString(jetLength, buf, sizeof(buf)); DispatchKeyValue(stack, "JetLength", buf);
	IntToString(startSize, buf, sizeof(buf)); DispatchKeyValue(stack, "StartSize", buf);
	IntToString(endSize, buf, sizeof(buf));   DispatchKeyValue(stack, "EndSize", buf);
	IntToString(spread, buf, sizeof(buf));    DispatchKeyValue(stack, "SpreadSpeed", buf);
	DispatchKeyValue(stack, "BaseSpread", "160");
	DispatchKeyValue(stack, "Twist", "20");
	DispatchKeyValue(stack, "Roll", "25");
	DispatchKeyValue(stack, "renderamt", "245");
	FormatEx(buf, sizeof(buf), "%d %d %d", r, g, b);
	DispatchKeyValue(stack, "rendercolor", buf);
	DispatchSpawn(stack);
	ActivateEntity(stack);
	AcceptEntityInput(stack, "TurnOn");
	if (dim > 0 && LibraryExists("dimensions"))
		Dim_SetEntityDimension(stack, dim);

	// Turn off emitter after burnTime, then kill entity once particles dissipate
	CreateTimer(burnTime, Timer_StopSmokestack, EntIndexToEntRef(stack), TIMER_FLAG_NO_MAPCHANGE);
	CreateTimer(burnTime + 10.0, Timer_KillEntRef, EntIndexToEntRef(stack), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_StopSmokestack(Handle timer, int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "TurnOff");
	return Plugin_Stop;
}

void SpawnCraterFires(const float origin[3], float life, int dim = 0)
{
	for (int i = 0; i < 10; i++)
	{
		float angle = (float(i) / 10.0) * 6.283185;
		float fPos[3];
		fPos[0] = origin[0] + Cosine(angle) * GetRandomFloat(90.0, 480.0);
		fPos[1] = origin[1] + Sine(angle) * GetRandomFloat(90.0, 480.0);
		fPos[2] = origin[2] + 8.0;

		int fire = CreateEntityByName("env_fire");
		if (fire != -1)
		{
			DispatchKeyValueVector(fire, "origin", fPos);
			DispatchKeyValue(fire, "firesize", "220");
			DispatchKeyValue(fire, "fireattack", "1");
			DispatchKeyValue(fire, "firetype", "0");
			DispatchKeyValue(fire, "damagescale", "0.5");
			DispatchKeyValue(fire, "spawnflags", "13"); // infinite + start on + smoke
			DispatchSpawn(fire);
			ActivateEntity(fire);
			AcceptEntityInput(fire, "StartFire");
			if (dim > 0 && LibraryExists("dimensions"))
				Dim_SetEntityDimension(fire, dim);
			CreateTimer(life, Timer_KillEntRef, EntIndexToEntRef(fire), TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

void ScheduleNukeStage(float delay, const float pos[3], int dim, int detUid, int stage)
{
	DataPack pack = new DataPack();
	pack.WriteFloat(pos[0]);
	pack.WriteFloat(pos[1]);
	pack.WriteFloat(pos[2]);
	pack.WriteCell(dim);
	pack.WriteCell(detUid);
	pack.WriteCell(stage);
	CreateTimer(delay, Timer_NukeStage, pack, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_NukeStage(Handle timer, DataPack pack)
{
	pack.Reset();
	float pos[3];
	pos[0] = pack.ReadFloat();
	pos[1] = pack.ReadFloat();
	pos[2] = pack.ReadFloat();
	int dim = pack.ReadCell();
	int detUid = pack.ReadCell();
	int stage = pack.ReadCell();
	delete pack;

	int attacker = GetClientOfUserId(detUid);

	if (stage == 1)
	{
		// Massive rising stem fireball + inner devastation shockwave (2400 HU)
		float stemPos[3];
		stemPos = pos;
		stemPos[2] += 480.0;
		SpawnTempParticle(stemPos, "cinefx_goldrush", 12.0, dim);
		SpawnTempParticle(stemPos, "explosionTrail_seeds_mvm", 10.0, dim);
		SpawnFireballSprite(stemPos, 42.0, 255, 140, 40, 4.0, dim);
		SendDimRing(dim, pos, 300.0, 4000.0, 255, 100, 20, 1.8, 120.0);
		ApplyNukeShockwave(pos, dim, attacker, 2400.0);
	}
	else if (stage == 2)
	{
		// Giant 1100-HU-high mushroom cap bloom (6-point fireball ring) + mid shockwave (5500 HU)
		float capPos[3];
		capPos = pos;
		capPos[2] += 1100.0;
		SpawnTempParticle(capPos, "cinefx_goldrush", 14.0, dim);
		SpawnFireballSprite(capPos, 50.0, 255, 160, 50, 5.0, dim);
		for (int i = 0; i < 6; i++)
		{
			float ang = (float(i) / 6.0) * 6.283185;
			float cPos[3];
			cPos[0] = capPos[0] + Cosine(ang) * 480.0;
			cPos[1] = capPos[1] + Sine(ang) * 480.0;
			cPos[2] = capPos[2];
			SpawnTempParticle(cPos, "mvm_hatch_destroy", 12.0, dim);
		}
		SendDimRing(dim, capPos, 200.0, 3200.0, 255, 165, 50, 2.5, 120.0);
		ApplyNukeShockwave(pos, dim, attacker, 5500.0);
	}
	else if (stage == 3)
	{
		// Towering 1750-HU mushroom crown + map-wide kill & unfreeze wave
		float crownPos[3];
		crownPos = pos;
		crownPos[2] += 1750.0;
		SpawnTempParticle(crownPos, "cinefx_goldrush", 14.0, dim);
		SendDimRing(dim, crownPos, 250.0, 4000.0, 255, 120, 30, 2.8, 100.0);
		ApplyNukeShockwave(pos, dim, attacker, 24000.0);
	}
	else if (stage == 4)
	{
		EmitSoundToDim(dim, SOUND_WIND, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 0.9, 75);
	}

	return Plugin_Stop;
}

void ApplyNukeShockwave(const float origin[3], int dim, int attacker, float radius)
{
	float pPos[3], push[3];

	// 1. Blast & yeet burning ragdolls of all living players in this dimension within radius
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		if (!IsClientInDimension(i, dim))
			continue;

		GetClientAbsOrigin(i, pPos);
		float dist = GetVectorDistance(origin, pPos);
		if (dist > radius)
			continue;

		// Respect Godmode, Friendly Mode, and native DAMAGE_NO protection!
		bool isGod = (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(i));
		bool isFriendly = (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(i));
		if (isGod || isFriendly || GetEntProp(i, Prop_Data, "m_takedamage") == 0)
			continue;

		MakeVectorFromPoints(origin, pPos, push);
		push[2] = 0.0;
		if (GetVectorLength(push) < 1.0)
		{
			push[0] = 1.0; push[1] = 0.0;
		}
		NormalizeVector(push, push);
		ScaleVector(push, 2200.0);
		push[2] = 950.0;

		// Queue massive burning ragdoll launch on death!
		g_bPendingNukeRagdoll[i] = true;
		g_fPendingNukePush[i] = push;

		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
		TF2_IgnitePlayer(i, (attacker > 0 && IsClientInGame(attacker)) ? attacker : i);

		int dmgAttacker = (attacker > 0 && IsClientInGame(attacker)) ? attacker : 0;
		// Friendly-fire off blocks teammate SDKHooks_TakeDamage — attribute teammate nuke kills to world (0)
		// so everyone in the blast radius actually dies instead of surviving on the same team!
		if (dmgAttacker > 0 && dmgAttacker != i && GetClientTeam(dmgAttacker) == GetClientTeam(i))
			dmgAttacker = 0;

		// No DMG_ALWAYSGIB so the player becomes a screaming, burning ragdoll flying across the map!
		SDKHooks_TakeDamage(i, dmgAttacker, dmgAttacker, 99999.0, DMG_BURN | DMG_CLUB);
		if (IsPlayerAlive(i))
			SDKHooks_TakeDamage(i, 0, 0, 99999.0, DMG_BURN | DMG_GENERIC);
	}

	// 2. Unfreeze & fling ALL physics props/vehicles AND shatter player-built static/Blueprint props!
	bool hasVPhys  = (GetFeatureStatus(FeatureType_Native, "Phys_IsPhysicsObject") == FeatureStatus_Available);
	bool hasSetVel = (GetFeatureStatus(FeatureType_Native, "Phys_SetVelocity") == FeatureStatus_Available);
	bool hasOwner  = (GetFeatureStatus(FeatureType_Native, "Build_ReturnEntityOwner") == FeatureStatus_Available);
	bool hasCounts = (GetFeatureStatus(FeatureType_Native, "Build_AddToPropCount") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "Build_RemoveFromPropCount") == FeatureStatus_Available);

	char cls[48];

	// Collect dynamic props to shatter first so killing/spawning doesn't disturb iteration
	int dynTargets[48];
	int dynCount = 0;

	for (int ent = MaxClients + 1; ent < 2048; ent++)
	{
		if (!IsValidEntity(ent))
			continue;

		GetEntityClassname(ent, cls, sizeof(cls));
		bool isPhys = (StrContains(cls, "prop_physics", false) == 0 || StrContains(cls, "prop_vehicle", false) == 0);
		bool isDyn  = (!isPhys && StrContains(cls, "prop_dynamic", false) == 0);
		if (!isPhys && !isDyn)
			continue;

		if (LibraryExists("dimensions"))
		{
			int eDim = Dim_GetEntityDimension(ent);
			if (eDim > 0 && eDim != dim)
				continue;
		}

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pPos);
		float dist = GetVectorDistance(origin, pPos);
		if (dist > radius || dist > 8000.0)
			continue;

		if (isPhys)
		{
			bool isVPhysObj = (hasVPhys && Phys_IsPhysicsObject(ent));
			bool wasFrozen = (isVPhysObj && !Phys_IsGravityEnabled(ent));
			if (StrContains(cls, "prop_physics", false) == 0)
				SetEntityMoveType(ent, isVPhysObj ? MOVETYPE_VPHYSICS : MOVETYPE_FLYGRAVITY);

			AcceptEntityInput(ent, "EnableMotion");
			AcceptEntityInput(ent, "Wake");
			if (isVPhysObj)
			{
				Phys_EnableCollisions(ent, true);
				Phys_EnableGravity(ent, true);
				Phys_EnableDrag(ent, true);
				Phys_EnableMotion(ent, true);
				Phys_Wake(ent);
			}
			if (wasFrozen && hasOwner && hasCounts)
			{
				int pOwner = Build_ReturnEntityOwner(ent);
				if (pOwner > 0 && pOwner <= MaxClients && IsClientInGame(pOwner))
				{
					Build_RemoveFromPropCount(pOwner, false);
					Build_AddToPropCount(pOwner, true);
				}
			}

			MakeVectorFromPoints(origin, pPos, push);
			if (GetVectorLength(push) < 1.0)
			{
				push[0] = 1.0; push[1] = 0.0; push[2] = 0.4;
			}
			NormalizeVector(push, push);
			float strength = 2800.0 * (1.0 - (dist / 9000.0));
			if (strength < 650.0)
				strength = 650.0;
			ScaleVector(push, strength);
			push[2] += 850.0;

			float spin[3];
			spin[0] = GetRandomFloat(-360.0, 360.0);
			spin[1] = GetRandomFloat(-360.0, 360.0);
			spin[2] = GetRandomFloat(-360.0, 360.0);

			if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(ent))
			{
				ForgePhys_Wake(ent);
				ForgePhys_SetVelocityInstantaneous(ent, push, spin);
			}
			else
			{
				if (isVPhysObj && hasSetVel)
					Phys_SetVelocity(ent, push, spin, true);
				TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, push);
			}
		}
		else if (isDyn && hasOwner && dynCount < 48 && dist <= 5500.0)
		{
			int propOwner = Build_ReturnEntityOwner(ent);
			if (propOwner > 0)
			{
				dynTargets[dynCount++] = ent;
			}
		}
	}

	// Shatter collected player-built Blueprint / Static props into flying debris
	for (int d = 0; d < dynCount; d++)
	{
		int ent = dynTargets[d];
		if (!IsValidEntity(ent))
			continue;

		int propOwner = Build_ReturnEntityOwner(ent);
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pPos);
		float dist = GetVectorDistance(origin, pPos);

		char mdl[PLATFORM_MAX_PATH];
		GetEntPropString(ent, Prop_Data, "m_ModelName", mdl, sizeof(mdl));
		if (mdl[0] == '\0')
			continue;

		float ang[3];
		GetEntPropVector(ent, Prop_Data, "m_angRotation", ang);
		int skin = HasEntProp(ent, Prop_Send, "m_nSkin") ? GetEntProp(ent, Prop_Send, "m_nSkin") : 0;
		float scale = HasEntProp(ent, Prop_Send, "m_flModelScale") ? GetEntPropFloat(ent, Prop_Send, "m_flModelScale") : 1.0;
		int cr = 255, cg = 255, cb = 255, ca = 255;
		GetEntityRenderColor(ent, cr, cg, cb, ca);

		AcceptEntityInput(ent, "Kill");

		int debris = CreateEntityByName("prop_physics_override");
		if (debris == -1)
			continue;

		DispatchKeyValue(debris, "model", mdl);
		DispatchKeyValueVector(debris, "origin", pPos);
		DispatchKeyValueVector(debris, "angles", ang);
		DispatchSpawn(debris);
		if (HasEntProp(debris, Prop_Send, "m_nSkin"))
			SetEntProp(debris, Prop_Send, "m_nSkin", skin);
		if (HasEntProp(debris, Prop_Send, "m_flModelScale") && scale > 0.0 && scale != 1.0)
			SetEntPropFloat(debris, Prop_Send, "m_flModelScale", scale);
		SetEntityRenderColor(debris, cr, cg, cb, ca);

		if (LibraryExists("dimensions"))
			Dim_SetEntityDimension(debris, dim);

		MakeVectorFromPoints(origin, pPos, push);
		if (GetVectorLength(push) < 1.0)
		{
			push[0] = 1.0; push[1] = 0.0; push[2] = 0.5;
		}
		NormalizeVector(push, push);
		float strength = 2400.0 * (1.0 - (dist / 6000.0));
		if (strength < 650.0)
			strength = 650.0;
		ScaleVector(push, strength);
		push[2] += 850.0;

		float spin[3];
		spin[0] = GetRandomFloat(-360.0, 360.0);
		spin[1] = GetRandomFloat(-360.0, 360.0);
		spin[2] = GetRandomFloat(-360.0, 360.0);

		if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(debris))
		{
			ForgePhys_Wake(debris);
			ForgePhys_SetVelocityInstantaneous(debris, push, spin);
		}
		else if (hasVPhys && Phys_IsPhysicsObject(debris))
		{
			if (hasSetVel)
				Phys_SetVelocity(debris, push, spin, true);
			TeleportEntity(debris, NULL_VECTOR, NULL_VECTOR, push);
		}
		else
		{
			SetEntityMoveType(debris, MOVETYPE_FLYGRAVITY);
			TeleportEntity(debris, NULL_VECTOR, NULL_VECTOR, push);
		}

		if (hasCounts && propOwner > 0 && propOwner <= MaxClients && IsClientInGame(propOwner))
		{
			// Only decrement the destroyed static prop; temporary 18s debris shouldn't consume player quota
			Build_RemoveFromPropCount(propOwner, false);
		}

		CreateTimer(18.0, Timer_KillEntRef, EntIndexToEntRef(debris), TIMER_FLAG_NO_MAPCHANGE);
	}
}

// =========================================================================
// Visual & Audio Helpers (Dimension-Isolated)
// =========================================================================

void SpawnTempParticle(const float pos[3], const char[] effectName, float life, int dim = 0)
{
	int p = CreateEntityByName("info_particle_system");
	if (p == -1)
		return;

	DispatchKeyValueVector(p, "origin", pos);
	DispatchKeyValue(p, "effect_name", effectName);
	DispatchSpawn(p);
	ActivateEntity(p);
	AcceptEntityInput(p, "Start");
	if (dim > 0 && LibraryExists("dimensions"))
		Dim_SetEntityDimension(p, dim);

	CreateTimer(life, Timer_KillEntRef, EntIndexToEntRef(p), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_KillEntRef(Handle timer, int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	return Plugin_Stop;
}

void TriggerNukeShake(int dim, const float pos[3], float amplitude, float freq, float duration, float radius)
{
	float pPos[3];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsClientInDimension(i, dim))
			continue;

		GetClientAbsOrigin(i, pPos);
		if (GetVectorDistance(pos, pPos) > radius)
			continue;

		Handle msg = StartMessageOne("Shake", i);
		if (msg != null)
		{
			BfWriteByte(msg, 0); // SHAKE_START
			BfWriteFloat(msg, amplitude);
			BfWriteFloat(msg, freq);
			BfWriteFloat(msg, duration);
			EndMessage();
		}
	}
}

void ShowNukeAnnotation(int slot, const char[] text)
{
	int ent = EntRefToEntIndex(g_Nukes[slot].physRef);
	if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		return;

	int bitfield = 0;
	for (int i = 1; i <= MaxClients && i < 32; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDimension(i, g_Nukes[slot].dim))
			bitfield |= (1 << i);
	}
	if (bitfield == 0)
		return;

	float pos[3];
	GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
	pos[2] += 54.0;

	Event ev = CreateEvent("show_annotation");
	if (ev != null)
	{
		ev.SetInt("id", NUKE_ANNOT_BASE + slot);
		ev.SetInt("follow_entindex", ent);
		ev.SetFloat("worldPosX", pos[0]);
		ev.SetFloat("worldPosY", pos[1]);
		ev.SetFloat("worldPosZ", pos[2]);
		ev.SetFloat("worldNormalX", 0.0);
		ev.SetFloat("worldNormalY", 0.0);
		ev.SetFloat("worldNormalZ", 1.0);
		ev.SetFloat("lifetime", 2.0);
		ev.SetString("text", text);
		ev.SetString("play_sound", "misc/null.wav");
		ev.SetBool("show_distance", true);
		ev.SetBool("show_effect", false);
		ev.SetInt("visibilityBitfield", bitfield);
		ev.Fire();
	}
}

void HideNukeAnnotation(int slot)
{
	Event ev = CreateEvent("hide_annotation");
	if (ev != null)
	{
		ev.SetInt("id", NUKE_ANNOT_BASE + slot);
		ev.Fire();
	}
}

void SendClientFade(int client, int duration, int hold, int flags, int r, int g, int b, int a)
{
	Handle msg = StartMessageOne("Fade", client);
	if (msg != null)
	{
		BfWriteShort(msg, duration);
		BfWriteShort(msg, hold);
		BfWriteShort(msg, flags);
		BfWriteByte(msg, r);
		BfWriteByte(msg, g);
		BfWriteByte(msg, b);
		BfWriteByte(msg, a);
		EndMessage();
	}
}

void SendDimFade(int dim, int duration, int hold, int flags, int r, int g, int b, int a)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsClientInDimension(i, dim))
			continue;
		SendClientFade(i, duration, hold, flags, r, g, b, a);
	}
}

void SendDimRing(int dim, const float pos[3], float startR, float endR, int r, int g, int b, float life, float width)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 235;
	TE_SetupBeamRingPoint(pos, startR, endR, g_iBeamSprite, g_iHaloSprite, 0, 15, life, width, 0.0, color, 10, 0);
	TE_SendToDim(dim);
}

void TE_SendToDim(int dim)
{
	int clients[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDimension(i, dim))
			clients[count++] = i;
	}
	if (count > 0)
		TE_Send(clients, count);
}

void EmitSoundToDim(int dim, const char[] sample, int entity, int channel, int level, float volume, int pitch)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDimension(i, dim))
		{
			EmitSoundToClient(i, sample, entity, channel, level, SND_NOFLAGS, volume, pitch);
		}
	}
}

void PrintCenterTextDim(int dim, const char[] fmt, any ...)
{
	char msg[128];
	VFormat(msg, sizeof(msg), fmt, 3);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDimension(i, dim))
			PrintCenterText(i, "%s", msg);
	}
}
