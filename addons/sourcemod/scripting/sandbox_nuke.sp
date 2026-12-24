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
#define REQUIRE_PLUGIN

// Optional TF2Sandbox prop-ownership registration so Physics Gun can haul the nuke
native bool Build_RegisterEntityOwner(int entity, int client, bool doll = false, bool phys = false);

#define PLUGIN_VERSION "1.0.0"
#define NUKE_TAG "\x07FF5500[Nuke]\x01"
#define MAX_ACTIVE_NUKES 2
#define NUKE_ANNOT_BASE 88000

#define DEFAULT_NUKE_MODEL "models/props_td/atom_bomb.mdl"
#define SOUND_ALARM "mvm/mvm_bomb_warning.wav"
#define SOUND_BEEP "buttons/blip1.wav"
#define SOUND_EXPLODE_1 "mvm/mvm_bomb_explode.wav"
#define SOUND_EXPLODE_2 "ambient/explosions/citadel_end_explosion2.wav"
#define SOUND_RICOCHET "physics/metal/metal_solid_impact_bullet1.wav"

enum struct NukeEntry
{
	bool active;
	int entRef;
	int ownerUserId;
	int dim;
	float hp;
	bool warnedUnstable;
	bool armed;
	int countdown;
	int armingClientUserId;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvPublicAllowed;
ConVar g_cvCooldown;
ConVar g_cvNukeModel;
ConVar g_cvNukeHP;

// State
NukeEntry g_Nukes[MAX_ACTIVE_NUKES];
float g_fNextNukeTime[MAXPLAYERS + 1];
int g_iPrevButtons[MAXPLAYERS + 1];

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
	description = "Heavy physical atomic bomb: +use to arm countdown, shoot to prematurely detonate, mushroom cloud + map-wide shockwave",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_RegisterEntityOwner");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled       = CreateConVar("sm_nuke_enabled", "1", "Enable Sandbox Physical Nuke (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvPublicAllowed = CreateConVar("sm_nuke_public", "1", "Allow regular players to spawn nukes in Sandbox/Low-Pop (0=VIP/Admin only, 1=everyone)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCooldown      = CreateConVar("sm_nuke_cooldown", "90.0", "Cooldown in seconds between nuke spawns for non-admins", FCVAR_NONE, true, 5.0, true, 600.0);
	g_cvNukeModel     = CreateConVar("sm_nuke_model", DEFAULT_NUKE_MODEL, "Model path for the physical nuke prop");
	g_cvNukeHP        = CreateConVar("sm_nuke_hp", "250.0", "Damage required to prematurely detonate an unarmed nuke", FCVAR_NONE, true, 50.0, true, 5000.0);

	RegConsoleCmd("sm_nuke", Command_SpawnNuke, "Spawn a heavy physical nuclear bomb (Sandbox / Low-Pop)");
	RegConsoleCmd("sm_armnuke", Command_ArmNuke, "Arm a nearby physical nuclear bomb");
	RegAdminCmd("sm_clearnukes", Command_ClearNukes, ADMFLAG_SLAY, "Remove all active physical nukes");

	AddCommandListener(Listener_VoiceMenu, "voicemenu");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	ClearAllNukes();
	g_hTickTimer = CreateTimer(1.0, Timer_NukeCountdownTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllNukes();
	delete g_hTickTimer;
}

public void OnMapStart()
{
	char mdl[PLATFORM_MAX_PATH];
	g_cvNukeModel.GetString(mdl, sizeof(mdl));
	if (mdl[0] == '\0')
		strcopy(mdl, sizeof(mdl), DEFAULT_NUKE_MODEL);

	PrecacheModel(mdl, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound(SOUND_ALARM, true);
	PrecacheSound(SOUND_BEEP, true);
	PrecacheSound(SOUND_EXPLODE_1, true);
	PrecacheSound(SOUND_EXPLODE_2, true);
	PrecacheSound(SOUND_RICOCHET, true);

	ClearAllNukes();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(1.0, Timer_NukeCountdownTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllNukes();
	g_hTickTimer = null;
}

public void OnClientDisconnect(int client)
{
	g_fNextNukeTime[client] = 0.0;
	g_iPrevButtons[client] = 0;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreNukesAllowed())
		ClearAllNukes();
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllNukes();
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

	int ent = EntRefToEntIndex(g_Nukes[idx].entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");

	g_Nukes[idx].active = false;
	g_Nukes[idx].entRef = INVALID_ENT_REFERENCE;
	g_Nukes[idx].ownerUserId = 0;
	g_Nukes[idx].dim = 1;
	g_Nukes[idx].hp = 0.0;
	g_Nukes[idx].warnedUnstable = false;
	g_Nukes[idx].armed = false;
	g_Nukes[idx].countdown = 0;
	g_Nukes[idx].armingClientUserId = 0;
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
		if (g_Nukes[i].active && g_Nukes[i].entRef == ref)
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
	ReplyToCommand(client, "[Nuke] Cleared all active physical nukes.");
	return Plugin_Handled;
}

public Action Command_SpawnNuke(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreNukesAllowed())
	{
		PrintToChat(client, "%s Physical Nukes are only available in Sandbox, Trade, Idle, or Low-Pop Freedom.", NUKE_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	bool isVip = CheckCommandAccess(client, "sm_nuke_vip", ADMFLAG_RESERVATION, true);
	if (!isAdmin && !isVip && !g_cvPublicAllowed.BoolValue)
	{
		PrintToChat(client, "%s Physical Nukes are currently restricted to VIP & Admins.", NUKE_TAG);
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
			int existing = EntRefToEntIndex(g_Nukes[i].entRef);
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
		endPos[2] = eyePos[2] + 16.0;
	}
	else
	{
		endPos[2] += 36.0;
	}

	int nuke = CreateEntityByName("prop_physics_override");
	if (nuke == -1)
		return Plugin_Handled;

	char mdl[PLATFORM_MAX_PATH];
	g_cvNukeModel.GetString(mdl, sizeof(mdl));
	if (mdl[0] == '\0')
		strcopy(mdl, sizeof(mdl), DEFAULT_NUKE_MODEL);
	PrecacheModel(mdl, true);

	DispatchKeyValue(nuke, "model", mdl);
	DispatchKeyValue(nuke, "massScale", "8.0");
	DispatchKeyValue(nuke, "physdamagescale", "0.0");
	DispatchKeyValue(nuke, "health", "999999");
	DispatchKeyValue(nuke, "targetname", "sandbox_nuke_bomb");
	DispatchKeyValueVector(nuke, "origin", endPos);
	DispatchSpawn(nuke);

	// Register with TF2Sandbox so the owner can haul it with the Physics Gun!
	if (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available)
	{
		Build_RegisterEntityOwner(nuke, client, false, true);
	}

	// Set DAMAGE_YES AFTER Build_RegisterEntityOwner so Sandbox cannot disable damage on the nuke!
	SetEntProp(nuke, Prop_Data, "m_takedamage", 2);
	SetEntProp(nuke, Prop_Data, "m_iHealth", 999999);

	int dim = LibraryExists("dimensions") ? Dim_GetClientDimension(client) : 1;
	Dim_TagEntityToClient(nuke, client);

	SDKHook(nuke, SDKHook_TraceAttack, Hook_NukeTraceAttack);
	SDKHook(nuke, SDKHook_OnTakeDamage, Hook_NukeTakeDamage);

	g_Nukes[slot].active = true;
	g_Nukes[slot].entRef = EntIndexToEntRef(nuke);
	g_Nukes[slot].ownerUserId = GetClientUserId(client);
	g_Nukes[slot].dim = dim;
	g_Nukes[slot].hp = g_cvNukeHP.FloatValue;
	g_Nukes[slot].warnedUnstable = false;
	g_Nukes[slot].armed = false;
	g_Nukes[slot].countdown = 0;
	g_Nukes[slot].armingClientUserId = 0;

	if (!isAdmin)
		g_fNextNukeTime[client] = now + g_cvCooldown.FloatValue;

	PrintToChatDim(dim, "%s \x03%N\x01 dropped a \x07FF5500Nuclear Bomb\x01! Press \x07FFD700E (+use)\x01 near it to arm, or shoot it to blow it up!", NUKE_TAG, client);
	return Plugin_Handled;
}

public bool TraceFilter_IgnorePlayer(int entity, int contentsMask, int client)
{
	return (entity != client);
}

// =========================================================================
// +use Arming & Unstable Gunshot Trigger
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

	// In TF2, the E key sends "voicemenu 0 0" (MEDIC!) by default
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

	// Rising edge of +use (if player has +use bound)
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

		int ent = EntRefToEntIndex(g_Nukes[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			ClearNukeSlot(i);
			continue;
		}

		if (!IsClientInDimension(client, g_Nukes[i].dim))
			continue;

		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", nPos);
		if (GetVectorDistance(pPos, nPos) <= 155.0)
		{
			ArmNuke(i, client);
			return true;
		}
	}
	return false;
}

public Action Hook_NukeTraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &ammotype, int hitbox, int hitgroup)
{
	int slot = FindNukeSlotByEnt(victim);
	if (slot == -1)
		return Plugin_Continue;

	// Ensure DAMAGE_YES is always active so OnTakeDamage fires for bullets, melee, and explosives
	if (GetEntProp(victim, Prop_Data, "m_takedamage") != 2)
		SetEntProp(victim, Prop_Data, "m_takedamage", 2);

	return Plugin_Continue;
}

void ArmNuke(int slot, int client)
{
	g_Nukes[slot].armed = true;
	g_Nukes[slot].countdown = 10;
	g_Nukes[slot].armingClientUserId = GetClientUserId(client);

	int ent = EntRefToEntIndex(g_Nukes[slot].entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
	{
		SetEntityRenderMode(ent, RENDER_TRANSCOLOR);
		SetEntityRenderColor(ent, 255, 70, 40, 255);
	}

	EmitSoundToDim(g_Nukes[slot].dim, SOUND_ALARM, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 0.9, 100);
	PrintToChatDim(g_Nukes[slot].dim, "%s \x03%N\x01 \x07FF2222ARMED THE NUKE!\x01 Detonation in \x07FFD70010 seconds\x01!", NUKE_TAG, client);
	ShowNukeAnnotation(slot, "NUKE ARMED — 10s!");
}

public Action Hook_NukeTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	int slot = FindNukeSlotByEnt(victim);
	if (slot == -1)
		return Plugin_Continue;

	// Ignore cross-dimension damage or non-player crush damage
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

	float nPos[3];
	GetEntPropVector(victim, Prop_Send, "m_vecOrigin", nPos);

	float sparkDir[3] = { 0.0, 0.0, 1.0 };
	TE_SetupSparks(damagePosition, sparkDir, 6, 2);
	TE_SendToDim(g_Nukes[slot].dim);
	EmitSoundToDim(g_Nukes[slot].dim, SOUND_RICOCHET, victim, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.85, GetRandomInt(95, 115));

	// Already armed — shooting it speeds up instability!
	g_Nukes[slot].hp -= damage;

	if (!g_Nukes[slot].warnedUnstable && g_Nukes[slot].hp <= (g_cvNukeHP.FloatValue * 0.5) && g_Nukes[slot].hp > 0.0)
	{
		g_Nukes[slot].warnedUnstable = true;
		SetEntityRenderMode(victim, RENDER_TRANSCOLOR);
		SetEntityRenderColor(victim, 255, 150, 40, 255);
		PrintToChatDim(g_Nukes[slot].dim, "%s \x07FFAA00WARNING:\x01 The nuke is unstable! Keep shooting and it WILL detonate!", NUKE_TAG);
		ShowNukeAnnotation(slot, "UNSTABLE NUKE!");
	}

	if (g_Nukes[slot].hp <= 0.0)
	{
		PrintToChatDim(g_Nukes[slot].dim, "%s \x03%N\x01 shot the nuke until it went \x07FF2222CRITICAL\x01!", NUKE_TAG, attacker);
		DetonateNuke(slot, attacker);
	}

	// Keep engine from destroying the prop prematurely before our detonation runs
	damage = 0.0;
	return Plugin_Handled;
}

public Action Timer_NukeCountdownTick(Handle timer)
{
	for (int i = 0; i < MAX_ACTIVE_NUKES; i++)
	{
		if (!g_Nukes[i].active)
			continue;

		int ent = EntRefToEntIndex(g_Nukes[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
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

		// Flash red/yellow & ramp beep pitch
		if (g_Nukes[i].countdown % 2 == 0)
			SetEntityRenderColor(ent, 255, 40, 20, 255);
		else
			SetEntityRenderColor(ent, 255, 220, 40, 255);

		int pitch = 100 + ((10 - g_Nukes[i].countdown) * 10);
		EmitSoundToDim(g_Nukes[i].dim, SOUND_BEEP, ent, SNDCHAN_AUTO, SNDLEVEL_TRAFFIC, 1.0, pitch);

		char msg[48];
		FormatEx(msg, sizeof(msg), "NUKE ARMED — %ds!", g_Nukes[i].countdown);
		ShowNukeAnnotation(i, msg);

		if (g_Nukes[i].countdown <= 5)
		{
			PrintCenterTextDim(g_Nukes[i].dim, "NUKE DETONATION IN %d...", g_Nukes[i].countdown);
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// Full G-Bombs Detonation Sequence (Flash, Mushroom Cloud, Shockwave, Fallout)
// =========================================================================

void DetonateNuke(int slot, int detonator)
{
	int ent = EntRefToEntIndex(g_Nukes[slot].entRef);
	if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
	{
		ClearNukeSlot(slot);
		return;
	}

	float pos[3];
	GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
	int dim = g_Nukes[slot].dim;
	int detUid = (detonator > 0 && detonator <= MaxClients && IsClientInGame(detonator)) ? GetClientUserId(detonator) : 0;

	// Remove bomb prop immediately
	ClearNukeSlot(slot);

	// 1. Blinding White Nuclear Flash
	SendDimFade(dim, 2600, 900, 0x0001, 255, 250, 235, 255);

	// 2. Massive Earthquake
	TriggerNukeShake(pos, 16.0, 45.0, 6.5, 6500.0);

	// 3. Thunderous Explosion Audio
	EmitSoundToDim(dim, SOUND_EXPLODE_1, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 1.0, 85);
	EmitSoundToDim(dim, SOUND_EXPLODE_2, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, 1.0, 95);

	// 4. Ground Zero Fireball + Expanding Ring
	SpawnTempParticle(pos, "mvm_hatch_destroy", 8.0);
	SpawnTempParticle(pos, "fluidSmokeExpl_ring_mvm", 8.0);
	SpawnTempParticle(pos, "ExplosionCore_MidAir", 5.0);
	SendDimRing(dim, pos, 40.0, 2600.0, 255, 190, 80, 1.4, 24.0);

	// 5. Staged Rising Mushroom Cloud + Expanding Kill Shockwaves + Scorched Fallout
	ScheduleNukeStage(0.15, pos, dim, detUid, 1);
	ScheduleNukeStage(0.55, pos, dim, detUid, 2);
	ScheduleNukeStage(1.05, pos, dim, detUid, 3);
	ScheduleNukeStage(2.60, pos, dim, detUid, 4);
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
		// Rising stem + inner vaporization shockwave (1200 HU)
		float stemPos[3];
		stemPos = pos;
		stemPos[2] += 180.0;
		SpawnTempParticle(stemPos, "ExplosionCore_MidAir", 6.0);
		SpawnTempParticle(stemPos, "explosionTrail_seeds_mvm", 6.0);
		SendDimRing(dim, pos, 200.0, 3200.0, 255, 110, 25, 1.2, 18.0);
		ApplyNukeShockwave(pos, dim, attacker, 1400.0);
	}
	else if (stage == 2)
	{
		// Mid-stem + mushroom cap bloom + wide shockwave (2800 HU)
		float capPos[3];
		capPos = pos;
		capPos[2] += 420.0;
		SpawnTempParticle(capPos, "mvm_hatch_destroy", 8.0);
		SpawnTempParticle(capPos, "fluidSmokeExpl_ring_mvm", 8.0);
		SendDimRing(dim, capPos, 80.0, 1400.0, 255, 160, 50, 1.6, 28.0);
		ApplyNukeShockwave(pos, dim, attacker, 3000.0);
	}
	else if (stage == 3)
	{
		// High mushroom cap crown + map-wide kill wave
		float crownPos[3];
		crownPos = pos;
		crownPos[2] += 650.0;
		SpawnTempParticle(crownPos, "ExplosionCore_MidAir", 7.0);
		SpawnTempParticle(crownPos, "fluidSmokeExpl_ring_mvm", 8.0);
		ApplyNukeShockwave(pos, dim, attacker, 16000.0);
	}
	else if (stage == 4)
	{
		// Scorched orange nuclear fallout haze (fades cleanly after ~8s)
		SendDimFade(dim, 4000, 4500, 0x0001, 175, 70, 18, 70);
		PrintToChatDim(dim, "%s The area has been \x07FF5500scorched\x01 by nuclear fallout!", NUKE_TAG);
	}

	return Plugin_Stop;
}

void ApplyNukeShockwave(const float origin[3], int dim, int attacker, float radius)
{
	float pPos[3], push[3];

	// 1. Vaporize / launch all living players in this dimension within radius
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

		MakeVectorFromPoints(origin, pPos, push);
		if (GetVectorLength(push) < 1.0)
		{
			push[0] = 1.0; push[1] = 0.0; push[2] = 0.5;
		}
		NormalizeVector(push, push);
		ScaleVector(push, 1600.0);
		push[2] = 650.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);

		// Ignite & kill (bypassing normal HP so everyone gets wiped in the blast)
		TF2_IgnitePlayer(i, (attacker > 0 && IsClientInGame(attacker)) ? attacker : i);
		if (GetEntProp(i, Prop_Data, "m_takedamage") == 0)
			SetEntProp(i, Prop_Data, "m_takedamage", 2);

		int dmgAttacker = (attacker > 0 && IsClientInGame(attacker)) ? attacker : 0;
		SDKHooks_TakeDamage(i, dmgAttacker, dmgAttacker, 99999.0, DMG_BLAST | DMG_BURN | DMG_ALWAYSGIB);
	}

	// 2. Violently fling physics props & vehicles in this dimension
	static const char physClasses[][] = { "prop_physics", "prop_physics_override", "prop_vehicle_driveable" };
	for (int c = 0; c < sizeof(physClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, physClasses[c])) != -1)
		{
			if (ent <= MaxClients || ent >= 2048)
				continue;
			if (LibraryExists("dimensions"))
			{
				int eDim = Dim_GetEntityDimension(ent);
				if (eDim > 0 && eDim != dim)
					continue;
			}

			GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pPos);
			float dist = GetVectorDistance(origin, pPos);
			if (dist > radius || dist > 3200.0)
				continue;

			MakeVectorFromPoints(origin, pPos, push);
			if (GetVectorLength(push) < 1.0)
				continue;
			NormalizeVector(push, push);
			float strength = 1400.0 * (1.0 - (dist / 3600.0));
			if (strength < 300.0)
				strength = 300.0;
			ScaleVector(push, strength);
			push[2] += 420.0;
			TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, push);
		}
	}
}

// =========================================================================
// Visual & Audio Helpers (Dimension-Isolated)
// =========================================================================

void SpawnTempParticle(const float pos[3], const char[] effectName, float life)
{
	int p = CreateEntityByName("info_particle_system");
	if (p == -1)
		return;

	DispatchKeyValueVector(p, "origin", pos);
	DispatchKeyValue(p, "effect_name", effectName);
	DispatchSpawn(p);
	ActivateEntity(p);
	AcceptEntityInput(p, "Start");

	CreateTimer(life, Timer_KillEntRef, EntIndexToEntRef(p), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_KillEntRef(Handle timer, int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	return Plugin_Stop;
}

void TriggerNukeShake(const float pos[3], float amplitude, float freq, float duration, float radius)
{
	int shake = CreateEntityByName("env_shake");
	if (shake == -1)
		return;

	char buf[16];
	DispatchKeyValueVector(shake, "origin", pos);
	FloatToString(amplitude, buf, sizeof(buf)); DispatchKeyValue(shake, "amplitude", buf);
	FloatToString(freq, buf, sizeof(buf));      DispatchKeyValue(shake, "frequency", buf);
	FloatToString(duration, buf, sizeof(buf));  DispatchKeyValue(shake, "duration", buf);
	FloatToString(radius, buf, sizeof(buf));    DispatchKeyValue(shake, "radius", buf);
	DispatchKeyValue(shake, "spawnflags", "1"); // SF_SHAKE_EVERYONE
	DispatchSpawn(shake);
	AcceptEntityInput(shake, "StartShake");
	CreateTimer(duration + 0.5, Timer_KillEntRef, EntIndexToEntRef(shake), TIMER_FLAG_NO_MAPCHANGE);
}

void ShowNukeAnnotation(int slot, const char[] text)
{
	int ent = EntRefToEntIndex(g_Nukes[slot].entRef);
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
	pos[2] += 48.0;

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

void SendDimFade(int dim, int duration, int hold, int flags, int r, int g, int b, int a)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsClientInDimension(i, dim))
			continue;

		Handle msg = StartMessageOne("Fade", i);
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
}

void SendDimRing(int dim, const float pos[3], float startR, float endR, int r, int g, int b, float life, float width)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 230;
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

void PrintToChatDim(int dim, const char[] fmt, any ...)
{
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 3);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDimension(i, dim))
			PrintToChat(i, "%s", msg);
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
