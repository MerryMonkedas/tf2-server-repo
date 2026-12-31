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

#define PLUGIN_VERSION "1.0.0"
#define GG_TAG "\x07FF8811[Gravity Gun]\x01"

#define WEAPON_SLOT        1
#define GG_WEAPON_INDEX    735
#define GG_WEAPON_QUALITY  10
#define GG_WEAPON_LEVEL    89
#define EF_BONEMERGE          (1 << 0)
#define EF_NODRAW             (1 << 5)
#define EF_BONEMERGE_FASTCULL (1 << 7)

// Reuses the existing orange HL2 Gravity Gun viewmodel & Physics Gun worldmodel (zero extra FastDL!)
#define MODEL_GG_VM        "models/weapons/v_physcannon.mdl"
#define MODEL_GG_WM        "models/tf2sandbox/w_physicsgun.mdl"
#define SPRITE_BEAM        "materials/sprites/physbeam.vmt"
#define SPRITE_HALO        "materials/sprites/halo01.vmt"

#define SOUND_PICKUP       "weapons/physcannon/physcannon_pickup.wav"
#define SOUND_DROP         "weapons/physcannon/physcannon_drop.wav"
#define SOUND_PUNT         "weapons/physcannon/superphys_launch1.wav"
#define SOUND_DRYFIRE      "weapons/physcannon/physcannon_dryfire.wav"
#define SOUND_CRUSH        "physics/metal/metal_barrel_impact_hard6.wav"

#define MAX_GRAB_RANGE     650.0
#define HOLD_DISTANCE      105.0
#define MAX_PUNTED_TRACK   24

enum struct PuntedPropEntry
{
	bool active;
	int entRef;
	int ownerUserId;
	int dim;
	float expiresAt;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvPuntForce;

// Per-client state
int g_iClientVMRef[MAXPLAYERS + 1];
int g_iHeldEntRef[MAXPLAYERS + 1];
bool g_bHeldIsProjectile[MAXPLAYERS + 1];
char g_sHeldLabel[MAXPLAYERS + 1][48];
int g_iLastButtons[MAXPLAYERS + 1];
float g_fNextPuntTime[MAXPLAYERS + 1];

// Lethal punted-prop tracker
PuntedPropEntry g_PuntedProps[MAX_PUNTED_TRACK];

Handle g_hHudSync = null;
Handle g_hTickTimer = null;
Handle g_hSdkEquipWearable = null;
int g_iActiveHeldCount = 0;
int g_iModelVM = -1;
int g_iModelWM = -1;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox HL2 Gravity Gun",
	author = "Monkedas Server",
	description = "Half-Life 2 Gravity Gun (!gravgun / !gg) — grab/levitate props & catch projectiles, punt them at lethal speed",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Core_IsFriendlyMode");
	MarkNativeAsOptional("Core_IsGodMode");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_GetEntityDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	MarkNativeAsOptional("Phys_IsPhysicsObject");
	MarkNativeAsOptional("Phys_IsMotionEnabled");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled   = CreateConVar("sm_gravgun_enabled", "1", "Enable HL2 Gravity Gun (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvPuntForce = CreateConVar("sm_gravgun_puntforce", "1450.0", "Punt launch speed in HU/s", FCVAR_NONE, true, 600.0, true, 3000.0);

	RegConsoleCmd("sm_gravgun", Command_GravGun, "Equip the HL2 Gravity Gun in Slot 2");
	RegConsoleCmd("sm_gg",      Command_GravGun, "Equip the HL2 Gravity Gun in Slot 2");
	RegConsoleCmd("sm_gravitygun", Command_GravGun, "Equip the HL2 Gravity Gun in Slot 2");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_hHudSync = CreateHudSynchronizer();
	ResetAllState();
	g_hTickTimer = CreateTimer(0.10, Timer_GravGunTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		ReleaseHeldEntity(i, false);
		RemoveGravGunVM(i);
	}
	delete g_hTickTimer;
	delete g_hHudSync;
}

public void OnMapStart()
{
	g_iModelVM = FileExists(MODEL_GG_VM, true) ? PrecacheModel(MODEL_GG_VM, true) : -1;
	g_iModelWM = FileExists(MODEL_GG_WM, true) ? PrecacheModel(MODEL_GG_WM, true) : -1;
	g_iBeamSprite = PrecacheModel(SPRITE_BEAM, true);
	g_iHaloSprite = PrecacheModel(SPRITE_HALO, true);

	PrecacheSound(SOUND_PICKUP, true);
	PrecacheSound(SOUND_DROP, true);
	PrecacheSound(SOUND_PUNT, true);
	PrecacheSound(SOUND_DRYFIRE, true);
	PrecacheSound(SOUND_CRUSH, true);

	ResetAllState();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.10, Timer_GravGunTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ResetAllState();
	g_hTickTimer = null;
}

public void OnClientPutInServer(int client)
{
	ResetClient(client);
}

public void OnClientDisconnect(int client)
{
	ReleaseHeldEntity(client, false);
	RemoveGravGunVM(client);
	ResetClient(client);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreGravGunAllowed())
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			ReleaseHeldEntity(i, false);
			RemoveGravGunVM(i);
		}
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ResetAllState();
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
	{
		ReleaseHeldEntity(client, false);
		RemoveGravGunVM(client);
	}
}

// =========================================================================
// Helpers & State
// =========================================================================

void ResetClient(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
	g_iHeldEntRef[client] = INVALID_ENT_REFERENCE;
	g_bHeldIsProjectile[client] = false;
	g_sHeldLabel[client][0] = '\0';
	g_iLastButtons[client] = 0;
	g_fNextPuntTime[client] = 0.0;
}

void ResetAllState()
{
	g_iActiveHeldCount = 0;
	for (int i = 1; i <= MAXPLAYERS; i++)
		ResetClient(i);
	for (int p = 0; p < MAX_PUNTED_TRACK; p++)
	{
		g_PuntedProps[p].active = false;
		g_PuntedProps[p].entRef = INVALID_ENT_REFERENCE;
	}
}

bool AreGravGunAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (!LibraryExists("server_core"))
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return (StrEqual(mode, "sandbox", false)
		|| StrEqual(mode, "trade", false)
		|| StrEqual(mode, "idle", false));
}

int GetClientDimSafe(int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return 1;
	return Dim_GetClientDimension(client);
}

bool IsEntInClientDim(int client, int ent)
{
	if (!LibraryExists("dimensions"))
		return true;
	int cDim = Dim_GetClientDimension(client);
	int eDim = Dim_GetEntityDimension(ent);
	if (eDim <= 0)
		return true;
	return (cDim == eDim);
}

bool IsClientInDim(int client, int dim)
{
	if (!LibraryExists("dimensions") || dim <= 0)
		return true;
	return (Dim_GetClientDimension(client) == dim);
}

bool IsClientInSpawnRoom(int client)
{
	float pos[3];
	GetClientAbsOrigin(client, pos);
	pos[2] += 36.0;

	const float SPAWN_PAD = 64.0;
	const float SPAWN_PT_RADIUS = 260.0;

	int room = -1;
	while ((room = FindEntityByClassname(room, "func_respawnroom")) != -1)
	{
		float mins[3], maxs[3], origin[3];
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);
		GetEntPropVector(room, Prop_Send, "m_vecOrigin", origin);

		if (pos[0] >= origin[0] + mins[0] - SPAWN_PAD && pos[0] <= origin[0] + maxs[0] + SPAWN_PAD
			&& pos[1] >= origin[1] + mins[1] - SPAWN_PAD && pos[1] <= origin[1] + maxs[1] + SPAWN_PAD
			&& pos[2] >= origin[2] + mins[2] - SPAWN_PAD && pos[2] <= origin[2] + maxs[2] + SPAWN_PAD)
		{
			return true;
		}
	}

	int spawn = -1;
	while ((spawn = FindEntityByClassname(spawn, "info_player_teamspawn")) != -1)
	{
		if (GetEntProp(spawn, Prop_Data, "m_bDisabled"))
			continue;

		float sPos[3];
		GetEntPropVector(spawn, Prop_Send, "m_vecOrigin", sPos);
		if (GetVectorDistance(pos, sPos) <= SPAWN_PT_RADIUS)
			return true;
	}

	return false;
}

bool IsClientProtectedFromGravGun(int client)
{
	if (GetEntProp(client, Prop_Data, "m_takedamage") == 0)
		return true;

	if (LibraryExists("server_core"))
	{
		if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(client))
			return true;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(client))
			return true;
	}

	if (IsClientInSpawnRoom(client))
		return true;

	return false;
}

float ClampFloat(float v, float lo, float hi)
{
	if (v < lo) return lo;
	if (v > hi) return hi;
	return v;
}

bool IsGrabbableProjectile(const char[] cls)
{
	return (StrEqual(cls, "tf_projectile_rocket", false)
		|| StrEqual(cls, "tf_projectile_pipe", false)
		|| StrEqual(cls, "tf_projectile_pipe_remote", false)
		|| StrEqual(cls, "tf_projectile_flare", false)
		|| StrEqual(cls, "tf_projectile_arrow", false)
		|| StrEqual(cls, "tf_projectile_energy_ball", false)
		|| StrEqual(cls, "tf_projectile_jar", false)
		|| StrEqual(cls, "tf_projectile_cleaver", false)
		|| StrEqual(cls, "tf_projectile_stun_ball", false)
		|| StrEqual(cls, "tf_projectile_ball_ornament", false)
		|| StrEqual(cls, "tf_projectile_healing_bolt", false));
}

bool IsGrabbableProp(int ent, const char[] cls)
{
	if (StrContains(cls, "prop_physics", false) != 0 && StrContains(cls, "prop_vehicle", false) != 0)
		return false;

	// Do not steal frozen props or props held by another player's Physics Gun
	if (HasEntProp(ent, Prop_Send, "moveparent") && GetEntPropEnt(ent, Prop_Send, "moveparent") != -1)
		return false;

	if (GetFeatureStatus(FeatureType_Native, "Phys_IsMotionEnabled") == FeatureStatus_Available)
	{
		if (!Phys_IsPhysicsObject(ent) || !Phys_IsMotionEnabled(ent))
			return false;
	}

	return true;
}

bool IsGravGunWeapon(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return false;

	if (!HasEntProp(entity, Prop_Send, "m_iItemDefinitionIndex")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityQuality")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityLevel"))
		return false;

	return (GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex") == GG_WEAPON_INDEX
		&& GetEntProp(entity, Prop_Send, "m_iEntityQuality") == GG_WEAPON_QUALITY
		&& GetEntProp(entity, Prop_Send, "m_iEntityLevel") == GG_WEAPON_LEVEL);
}

bool IsHoldingGravGun(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return false;

	int slotWep = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	return (slotWep > MaxClients && slotWep == activeWep && IsGravGunWeapon(activeWep));
}

void SuppressWeapons(int client, float untilTime)
{
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	SetEntPropFloat(client, Prop_Send, "m_flNextAttack", untilTime);
	int wep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (wep > MaxClients && IsValidEntity(wep))
	{
		if (HasEntProp(wep, Prop_Send, "m_flNextPrimaryAttack"))
			SetEntPropFloat(wep, Prop_Send, "m_flNextPrimaryAttack", untilTime);
		if (HasEntProp(wep, Prop_Send, "m_flNextSecondaryAttack"))
			SetEntPropFloat(wep, Prop_Send, "m_flNextSecondaryAttack", untilTime);
	}
}

// =========================================================================
// Command & Slot 2 Orange HL2 Gravity Gun Weapon (!gravgun / !gg)
// =========================================================================

public Action Command_GravGun(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	if (!AreGravGunAllowed())
	{
		PrintToChat(client, "%s Gravity Gun is only available in Sandbox and Trade.", GG_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to equip the Gravity Gun.", GG_TAG);
		return Plugin_Handled;
	}

	EquipGravGunWeapon(client);
	return Plugin_Handled;
}

void EquipGravGunWeapon(int client)
{
	ReleaseHeldEntity(client, false);

	int weapon = CreateEntityByName("tf_weapon_builder");
	if (weapon == -1)
		return;

	if (g_iModelWM > 0)
		SetEntityModel(weapon, MODEL_GG_WM);

	SetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex", GG_WEAPON_INDEX);
	SetEntProp(weapon, Prop_Send, "m_bInitialized", 1);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityQuality", true), GG_WEAPON_QUALITY);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityLevel", true), GG_WEAPON_LEVEL);
	SetEntProp(weapon, Prop_Send, "m_iEntityQuality", GG_WEAPON_QUALITY);
	SetEntProp(weapon, Prop_Send, "m_iEntityLevel", GG_WEAPON_LEVEL);
	SetEntProp(weapon, Prop_Send, "m_iObjectType", 3);
	SetEntProp(weapon, Prop_Data, "m_iSubType", 3);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 0);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 1);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 2);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 1, _, 3);

	if (g_iModelWM > 0)
	{
		SetEntProp(weapon, Prop_Send, "m_iWorldModelIndex", g_iModelWM);
		SetEntProp(weapon, Prop_Send, "m_nModelIndexOverrides", g_iModelWM, _, 0);
	}

	// Orange HL2 Gravity Gun tint on the Physics Gun worldmodel
	SetEntityRenderMode(weapon, RENDER_TRANSCOLOR);
	SetEntityRenderColor(weapon, 255, 130, 15, 255);
	SetEntProp(weapon, Prop_Send, "m_nSequence", 2);

	TF2_RemoveWeaponSlot(client, WEAPON_SLOT);
	DispatchSpawn(weapon);
	EquipPlayerWeapon(client, weapon);
	SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);

	EquipGravGunVM(client);
	PrintToChat(client, "%s Equipped \x07FF8811HL2 Gravity Gun\x01 in Slot 2! \x03RMB\x01 = Grab/Catch | \x03LMB\x01 = Punt!", GG_TAG);
}

void EquipGravGunVM(int client)
{
	if (g_iModelVM <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int stockVM = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
	if (stockVM > MaxClients && IsValidEntity(stockVM))
		SetEntProp(stockVM, Prop_Send, "m_fEffects", GetEntProp(stockVM, Prop_Send, "m_fEffects") | EF_NODRAW);

	int existing = EntRefToEntIndex(g_iClientVMRef[client]);
	if (existing != INVALID_ENT_REFERENCE && IsValidEntity(existing))
		return;

	if (g_hSdkEquipWearable == null)
	{
		static const char gamedataFiles[][] = { "tf2items.randomizer", "randomizer", "microtf2" };
		static const char offsetNames[][]   = { "CTFPlayer::EquipWearable", "CBasePlayer::EquipWearable", "CBasePlayer::EquipWearable" };
		for (int i = 0; i < sizeof(gamedataFiles); i++)
		{
			GameData gd = new GameData(gamedataFiles[i]);
			if (gd == null)
				continue;
			StartPrepSDKCall(SDKCall_Player);
			if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, offsetNames[i]))
			{
				PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
				g_hSdkEquipWearable = EndPrepSDKCall();
				delete gd;
				if (g_hSdkEquipWearable != null)
					break;
			}
			else
			{
				delete gd;
			}
		}
	}

	if (g_hSdkEquipWearable == null)
		return;

	int vm = CreateEntityByName("tf_wearable_vm");
	if (vm == -1)
		return;

	SetEntProp(vm, Prop_Send, "m_nModelIndex", g_iModelVM);
	SetEntProp(vm, Prop_Send, "m_fEffects", EF_BONEMERGE | EF_BONEMERGE_FASTCULL);
	SetEntProp(vm, Prop_Send, "m_iTeamNum", GetClientTeam(client));
	SetEntProp(vm, Prop_Send, "m_usSolidFlags", 4);
	SetEntProp(vm, Prop_Send, "m_CollisionGroup", 11);
	SetEntityRenderMode(vm, RENDER_TRANSCOLOR);
	SetEntityRenderColor(vm, 255, 130, 15, 255);
	DispatchSpawn(vm);
	ActivateEntity(vm);
	SDKCall(g_hSdkEquipWearable, client, vm);
	g_iClientVMRef[client] = EntIndexToEntRef(vm);
}

void RemoveGravGunVM(int client)
{
	if (client <= 0 || client > MaxClients)
		return;

	int vm = EntRefToEntIndex(g_iClientVMRef[client]);
	if (vm != INVALID_ENT_REFERENCE && vm > MaxClients && IsValidEntity(vm))
		AcceptEntityInput(vm, "Kill");
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;

	if (IsClientInGame(client) && IsPlayerAlive(client))
	{
		int stockVM = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
		if (stockVM > MaxClients && IsValidEntity(stockVM))
			SetEntProp(stockVM, Prop_Send, "m_fEffects", GetEntProp(stockVM, Prop_Send, "m_fEffects") & ~EF_NODRAW);
	}
}

// =========================================================================
// Grab / Catch / Punt Logic
// =========================================================================

public bool TraceFilter_IgnoreClient(int entity, int contentsMask, int client)
{
	return (entity != client);
}

void TryGrabOrDrop(int client)
{
	int curHeld = EntRefToEntIndex(g_iHeldEntRef[client]);
	if (curHeld != INVALID_ENT_REFERENCE && IsValidEntity(curHeld))
	{
		ReleaseHeldEntity(client, true);
		return;
	}

	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

	// 1. First check for catchable projectiles in a generous cone in front of the player!
	int bestProj = -1;
	float bestProjDist = 420.0;
	char cls[64];
	float entPos[3], toEnt[3];

	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "tf_projectile_*")) != -1)
	{
		if (!IsValidEntity(ent))
			continue;
		GetEntityClassname(ent, cls, sizeof(cls));
		if (!IsGrabbableProjectile(cls) || !IsEntInClientDim(client, ent))
			continue;

		GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", entPos);
		float dist = GetVectorDistance(eyePos, entPos);
		if (dist > bestProjDist)
			continue;

		SubtractVectors(entPos, eyePos, toEnt);
		NormalizeVector(toEnt, toEnt);
		if (GetVectorDotProduct(fwd, toEnt) >= 0.72)
		{
			bestProjDist = dist;
			bestProj = ent;
		}
	}

	if (bestProj != -1)
	{
		g_iHeldEntRef[client] = EntIndexToEntRef(bestProj);
		g_iActiveHeldCount++;
		g_bHeldIsProjectile[client] = true;
		strcopy(g_sHeldLabel[client], sizeof(g_sHeldLabel[]), "Caught Projectile");
		EmitSoundToDim(GetClientDimSafe(client), SOUND_PICKUP, client, 0.85, 110);
		return;
	}

	// 2. Raytrace for a physics prop directly under crosshair
	int target = -1;
	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnoreClient, client);
	if (TR_DidHit(tr))
	{
		int hit = TR_GetEntityIndex(tr);
		float hitPos[3];
		TR_GetEndPosition(hitPos, tr);
		if (hit > MaxClients && IsValidEntity(hit) && GetVectorDistance(eyePos, hitPos) <= MAX_GRAB_RANGE && IsEntInClientDim(client, hit))
		{
			GetEntityClassname(hit, cls, sizeof(cls));
			if (IsGrabbableProp(hit, cls))
				target = hit;
		}
	}
	delete tr;

	if (target == -1)
	{
		EmitSoundToClient(client, SOUND_DRYFIRE, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.65, 100);
		return;
	}

	// Don't steal a prop another Gravity Gun player is already holding
	int tgtRef = EntIndexToEntRef(target);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i != client && g_iHeldEntRef[i] == tgtRef)
		{
			EmitSoundToClient(client, SOUND_DRYFIRE, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.65, 100);
			return;
		}
	}

	AcceptEntityInput(target, "Wake");
	SetVariantString("self.SetPhysAngularVelocity(Vector(0, 0, 0))");
	AcceptEntityInput(target, "RunScriptCode");
	g_iHeldEntRef[client] = tgtRef;
	g_iActiveHeldCount++;
	g_bHeldIsProjectile[client] = false;
	strcopy(g_sHeldLabel[client], sizeof(g_sHeldLabel[]), "Physics Prop");
	EmitSoundToDim(GetClientDimSafe(client), SOUND_PICKUP, client, 0.85, 100);
}

void ReleaseHeldEntity(int client, bool playSound)
{
	int ent = EntRefToEntIndex(g_iHeldEntRef[client]);
	if (g_iHeldEntRef[client] != INVALID_ENT_REFERENCE && g_iActiveHeldCount > 0)
		g_iActiveHeldCount--;
	g_iHeldEntRef[client] = INVALID_ENT_REFERENCE;
	g_bHeldIsProjectile[client] = false;
	g_sHeldLabel[client][0] = '\0';

	if (playSound && client > 0 && IsClientInGame(client))
		EmitSoundToDim(GetClientDimSafe(client), SOUND_DROP, client, 0.75, 100);

	if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Wake");
}

void TryPunt(int client)
{
	float now = GetGameTime();
	if (now < g_fNextPuntTime[client])
		return;
	g_fNextPuntTime[client] = now + 0.50;

	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

	float puntSpeed = g_cvPuntForce.FloatValue;
	int dim = GetClientDimSafe(client);

	// Case A: Punt currently held prop or caught projectile!
	int held = EntRefToEntIndex(g_iHeldEntRef[client]);
	if (held != INVALID_ENT_REFERENCE && held > MaxClients && IsValidEntity(held))
	{
		bool isProj = g_bHeldIsProjectile[client];
		if (g_iActiveHeldCount > 0) g_iActiveHeldCount--;
		g_iHeldEntRef[client] = INVALID_ENT_REFERENCE;
		g_bHeldIsProjectile[client] = false;
		g_sHeldLabel[client][0] = '\0';

		float launchVel[3];
		if (isProj)
		{
			// Flip projectile ownership & team to the punter and fire it back!
			int team = GetClientTeam(client);
			if (HasEntProp(held, Prop_Send, "m_iTeamNum"))
				SetEntProp(held, Prop_Send, "m_iTeamNum", team);
			if (HasEntProp(held, Prop_Send, "m_hOwnerEntity"))
				SetEntPropEnt(held, Prop_Send, "m_hOwnerEntity", client);
			if (HasEntProp(held, Prop_Send, "m_hThrower"))
				SetEntPropEnt(held, Prop_Send, "m_hThrower", client);

			launchVel[0] = fwd[0] * 1850.0;
			launchVel[1] = fwd[1] * 1850.0;
			launchVel[2] = fwd[2] * 1850.0;
			TeleportEntity(held, NULL_VECTOR, eyeAng, launchVel);
		}
		else
		{
			AcceptEntityInput(held, "Wake");
			launchVel[0] = fwd[0] * puntSpeed;
			launchVel[1] = fwd[1] * puntSpeed;
			launchVel[2] = fwd[2] * puntSpeed + 160.0;

			float spin[3];
			spin[0] = GetRandomFloat(-380.0, 380.0);
			spin[1] = GetRandomFloat(240.0, 460.0);
			spin[2] = GetRandomFloat(-280.0, 280.0);

			if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(held))
			{
				ForgePhys_Wake(held);
				ForgePhys_SetVelocityInstantaneous(held, launchVel, spin);
			}
			else
			{
				TeleportEntity(held, NULL_VECTOR, NULL_VECTOR, launchVel);
				char spinCode[128];
				FormatEx(spinCode, sizeof(spinCode), "self.ApplyLocalAngularVelocityImpulse(Vector(%.1f, %.1f, %.1f))",
					spin[0], spin[1], spin[2]);
				SetVariantString(spinCode);
				AcceptEntityInput(held, "RunScriptCode");
			}

			TrackLethalPuntedProp(held, client, dim);
		}

		float fxPos[3];
		fxPos[0] = eyePos[0] + fwd[0] * 60.0;
		fxPos[1] = eyePos[1] + fwd[1] * 60.0;
		fxPos[2] = eyePos[2] + fwd[2] * 60.0;
		DrawPuntRing(dim, fxPos);
		EmitSoundToDim(dim, SOUND_PUNT, client, 0.9, GetRandomInt(95, 112));
		return;
	}

	// Case B: Direct zero-point shockwave punt in a 360 HU cone in front of you!
	bool hitAnything = false;
	static const char puntPatterns[][] = { "tf_projectile_*", "prop_physics*", "prop_vehicle*" };
	char cls[64];
	float entPos[3], toEnt[3], launchVel[3];

	for (int pat = 0; pat < sizeof(puntPatterns); pat++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, puntPatterns[pat])) != -1)
		{
			if (!IsValidEntity(ent) || !IsEntInClientDim(client, ent))
				continue;

			GetEntityClassname(ent, cls, sizeof(cls));
			bool isProj = (pat == 0 && IsGrabbableProjectile(cls));
			bool isProp = (pat > 0 && IsGrabbableProp(ent, cls));
			if (!isProj && !isProp)
				continue;

			GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", entPos);
			if (GetVectorDistance(eyePos, entPos) > 360.0)
				continue;

			SubtractVectors(entPos, eyePos, toEnt);
			NormalizeVector(toEnt, toEnt);
			if (GetVectorDotProduct(fwd, toEnt) < 0.65)
				continue;

			hitAnything = true;
			if (isProj)
			{
				int team = GetClientTeam(client);
				if (HasEntProp(ent, Prop_Send, "m_iTeamNum"))
					SetEntProp(ent, Prop_Send, "m_iTeamNum", team);
				if (HasEntProp(ent, Prop_Send, "m_hOwnerEntity"))
					SetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity", client);
				launchVel[0] = fwd[0] * 1850.0;
				launchVel[1] = fwd[1] * 1850.0;
				launchVel[2] = fwd[2] * 1850.0;
				TeleportEntity(ent, NULL_VECTOR, eyeAng, launchVel);
			}
			else
			{
				AcceptEntityInput(ent, "Wake");
				launchVel[0] = fwd[0] * (puntSpeed * 0.92);
				launchVel[1] = fwd[1] * (puntSpeed * 0.92);
				launchVel[2] = fwd[2] * (puntSpeed * 0.92) + 210.0;

				float spin[3];
				spin[0] = GetRandomFloat(-320.0, 320.0);
				spin[1] = GetRandomFloat(200.0, 400.0);
				spin[2] = GetRandomFloat(-240.0, 240.0);

				if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(ent))
				{
					ForgePhys_Wake(ent);
					ForgePhys_SetVelocityInstantaneous(ent, launchVel, spin);
				}
				else
				{
					TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, launchVel);
					char spinCode[128];
					FormatEx(spinCode, sizeof(spinCode), "self.ApplyLocalAngularVelocityImpulse(Vector(%.1f, %.1f, %.1f))",
						spin[0], spin[1], spin[2]);
					SetVariantString(spinCode);
					AcceptEntityInput(ent, "RunScriptCode");
				}

				TrackLethalPuntedProp(ent, client, dim);
			}
		}
	}

	// Also shove nearby enemy players in the cone like a mega airblast!
	int myTeam = GetClientTeam(client);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim))
			continue;
		if (GetClientTeam(i) == myTeam || IsClientProtectedFromGravGun(i))
			continue;

		GetClientAbsOrigin(i, entPos);
		entPos[2] += 36.0;
		if (GetVectorDistance(eyePos, entPos) > 300.0)
			continue;

		SubtractVectors(entPos, eyePos, toEnt);
		NormalizeVector(toEnt, toEnt);
		if (GetVectorDotProduct(fwd, toEnt) < 0.70)
			continue;

		hitAnything = true;
		launchVel[0] = fwd[0] * 920.0;
		launchVel[1] = fwd[1] * 920.0;
		launchVel[2] = 380.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, launchVel);
	}

	if (hitAnything)
	{
		float fxPos[3];
		fxPos[0] = eyePos[0] + fwd[0] * 70.0;
		fxPos[1] = eyePos[1] + fwd[1] * 70.0;
		fxPos[2] = eyePos[2] + fwd[2] * 70.0;
		DrawPuntRing(dim, fxPos);
		EmitSoundToDim(dim, SOUND_PUNT, client, 0.9, GetRandomInt(95, 112));
	}
	else
	{
		EmitSoundToClient(client, SOUND_DRYFIRE, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.65, 100);
	}
}

void TrackLethalPuntedProp(int prop, int owner, int dim)
{
	int ref = EntIndexToEntRef(prop);
	int slot = -1;
	float oldestTime = 999999999.0;
	int oldestSlot = 0;

	for (int i = 0; i < MAX_PUNTED_TRACK; i++)
	{
		if (g_PuntedProps[i].active && g_PuntedProps[i].entRef == ref)
		{
			slot = i;
			break;
		}
		if (!g_PuntedProps[i].active && slot == -1)
		{
			slot = i;
		}
		if (g_PuntedProps[i].expiresAt < oldestTime)
		{
			oldestTime = g_PuntedProps[i].expiresAt;
			oldestSlot = i;
		}
	}

	if (slot == -1)
		slot = oldestSlot;

	g_PuntedProps[slot].active = true;
	g_PuntedProps[slot].entRef = ref;
	g_PuntedProps[slot].ownerUserId = GetClientUserId(owner);
	g_PuntedProps[slot].dim = dim;
	g_PuntedProps[slot].expiresAt = GetGameTime() + 3.0;

	SDKUnhook(prop, SDKHook_StartTouch, Hook_PuntedPropTouch);
	SDKHook(prop, SDKHook_StartTouch, Hook_PuntedPropTouch);
}

public Action Hook_PuntedPropTouch(int prop, int other)
{
	if (other <= 0 || other > MaxClients || !IsClientInGame(other) || !IsPlayerAlive(other))
		return Plugin_Continue;

	int ref = EntIndexToEntRef(prop);
	int slot = -1;
	for (int i = 0; i < MAX_PUNTED_TRACK; i++)
	{
		if (g_PuntedProps[i].active && g_PuntedProps[i].entRef == ref)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Continue;

	if (GetGameTime() > g_PuntedProps[slot].expiresAt)
	{
		g_PuntedProps[slot].active = false;
		return Plugin_Continue;
	}

	int owner = GetClientOfUserId(g_PuntedProps[slot].ownerUserId);
	if (other == owner || !IsClientInDim(other, g_PuntedProps[slot].dim))
		return Plugin_Continue;
	if (owner > 0 && IsClientInGame(owner) && GetClientTeam(other) == GetClientTeam(owner))
		return Plugin_Continue;
	if (IsClientProtectedFromGravGun(other))
		return Plugin_Continue;

	float vel[3];
	GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", vel);
	float spd = GetVectorLength(vel);
	if (spd < 350.0)
		return Plugin_Continue;

	float dmg = ClampFloat((spd - 250.0) * 0.085, 35.0, 145.0);
	SDKHooks_TakeDamage(other, prop, (owner > 0) ? owner : 0, dmg, DMG_CRUSH);

	float push[3];
	NormalizeVector(vel, push);
	ScaleVector(push, 820.0);
	push[2] = 400.0;
	TeleportEntity(other, NULL_VECTOR, NULL_VECTOR, push);
	EmitSoundToDim(g_PuntedProps[slot].dim, SOUND_CRUSH, prop, 0.9, GetRandomInt(90, 110));

	g_PuntedProps[slot].active = false;
	return Plugin_Continue;
}

// =========================================================================
// Input, 66.7 Hz Levitation & 10 Hz HUD / Beam / Cleanup
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int prev = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	if (!AreGravGunAllowed() || !IsHoldingGravGun(client))
		return Plugin_Continue;

	SuppressWeapons(client, GetGameTime() + 0.25);

	bool pressedLmb = ((buttons & IN_ATTACK) && !(prev & IN_ATTACK));
	bool pressedRmb = ((buttons & IN_ATTACK2) && !(prev & IN_ATTACK2));

	if (pressedLmb)
		TryPunt(client);
	else if (pressedRmb)
		TryGrabOrDrop(client);

	buttons &= ~(IN_ATTACK | IN_ATTACK2);
	return Plugin_Changed;
}

public void OnGameFrame()
{
	if (g_iActiveHeldCount <= 0 || !AreGravGunAllowed())
		return;

	float eyePos[3], eyeAng[3], fwd[3], holdPos[3], entPos[3], err[3], moveVel[3];
	int stillHeld = 0;

	for (int c = 1; c <= MaxClients; c++)
	{
		if (g_iHeldEntRef[c] == INVALID_ENT_REFERENCE)
			continue;

		if (!IsClientInGame(c) || !IsPlayerAlive(c) || !IsHoldingGravGun(c))
		{
			ReleaseHeldEntity(c, false);
			continue;
		}

		int ent = EntRefToEntIndex(g_iHeldEntRef[c]);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			g_iHeldEntRef[c] = INVALID_ENT_REFERENCE;
			g_bHeldIsProjectile[c] = false;
			g_sHeldLabel[c][0] = '\0';
			continue;
		}
		stillHeld++;

		GetClientEyePosition(c, eyePos);
		GetClientEyeAngles(c, eyeAng);
		GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

		holdPos[0] = eyePos[0] + fwd[0] * HOLD_DISTANCE;
		holdPos[1] = eyePos[1] + fwd[1] * HOLD_DISTANCE;
		holdPos[2] = eyePos[2] + fwd[2] * HOLD_DISTANCE - 6.0;

		if (g_bHeldIsProjectile[c])
		{
			float zeroVel[3] = { 0.0, 0.0, 0.0 };
			TeleportEntity(ent, holdPos, eyeAng, zeroVel);
		}
		else
		{
			GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", entPos);
			SubtractVectors(holdPos, entPos, err);
			if (GetVectorLength(err) > 720.0)
			{
				// Lost line-of-sight / teleported away
				ReleaseHeldEntity(c, true);
				continue;
			}

			AcceptEntityInput(ent, "Wake");
			moveVel[0] = ClampFloat(err[0] * 9.0, -650.0, 650.0);
			moveVel[1] = ClampFloat(err[1] * 9.0, -650.0, 650.0);
			moveVel[2] = ClampFloat(err[2] * 9.0, -650.0, 650.0);
			TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, moveVel);
		}
	}
	g_iActiveHeldCount = stillHeld;
}

public Action Timer_GravGunTick(Handle timer)
{
	float now = GetGameTime();

	for (int p = 0; p < MAX_PUNTED_TRACK; p++)
	{
		if (g_PuntedProps[p].active && now >= g_PuntedProps[p].expiresAt)
			g_PuntedProps[p].active = false;
	}

	float eyePos[3], eyeAng[3], fwd[3], right[3], startPos[3], entPos[3];

	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || IsFakeClient(c))
			continue;

		if (AreGravGunAllowed() && IsHoldingGravGun(c))
		{
			EquipGravGunVM(c);

			int held = EntRefToEntIndex(g_iHeldEntRef[c]);
			bool isHolding = (held != INVALID_ENT_REFERENCE && IsValidEntity(held));

			if (isHolding && g_iBeamSprite != -1)
			{
				GetClientEyePosition(c, eyePos);
				GetClientEyeAngles(c, eyeAng);
				GetAngleVectors(eyeAng, fwd, right, NULL_VECTOR);
				startPos[0] = eyePos[0] + fwd[0] * 26.0 + right[0] * 8.0;
				startPos[1] = eyePos[1] + fwd[1] * 26.0 + right[1] * 8.0;
				startPos[2] = eyePos[2] + fwd[2] * 26.0 - 8.0;
				GetEntPropVector(held, Prop_Data, "m_vecAbsOrigin", entPos);

				int col[4] = { 255, 130, 15, 220 };
				TE_SetupBeamPoints(startPos, entPos, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.14, 3.5, 2.0, 1, 1.5, col, 10);
				TE_SendToDim(GetClientDimSafe(c));
			}

			if (g_hHudSync != null)
			{
				SetHudTextParams(0.65, 0.45, 0.20, 255, 140, 25, 255, 0, 0.0, 0.0, 0.0);
				if (isHolding)
				{
					ShowSyncHudText(c, g_hHudSync,
						"--------------------------------\n     HL2 Gravity Gun\n     Holding: %s\n--------------------------------\n[MOUSE1] LETHAL PUNT!\n[MOUSE2] Drop",
						g_sHeldLabel[c]);
				}
				else
				{
					ShowSyncHudText(c, g_hHudSync,
						"--------------------------------\n     HL2 Gravity Gun\n     Status: Ready\n--------------------------------\n[MOUSE1] Shockwave Punt\n[MOUSE2] Grab Prop / Catch Projectile");
				}
			}
		}
		else if (g_iClientVMRef[c] != INVALID_ENT_REFERENCE)
		{
			RemoveGravGunVM(c);
		}
	}

	return Plugin_Continue;
}

void DrawPuntRing(int dim, const float pos[3])
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int col[4] = { 255, 135, 20, 235 };
	TE_SetupBeamRingPoint(pos, 12.0, 160.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.30, 10.0, 0.0, col, 10, 0);
	TE_SendToDim(dim);
}

void TE_SendToDim(int dim)
{
	int clients[MAXPLAYERS + 1], cnt = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			clients[cnt++] = i;
	}
	if (cnt > 0)
		TE_Send(clients, cnt);
}

void EmitSoundToDim(int dim, const char[] sample, int entity, float volume, int pitch)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			EmitSoundToClient(i, sample, entity, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, volume, pitch);
	}
}
