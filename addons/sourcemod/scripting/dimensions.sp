#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <dhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox prop-ownership native (declared directly for newdecls cleanliness)
native int Build_ReturnEntityOwner(int entity);

#define PLUGIN_VERSION "1.0.0"
#define DIM_TAG "\x07AA66FF[Dimensions]\x01"
#define WARP_SOUND "misc/halloween/spell_teleport.wav"

#define MAX_PUBLIC_DIMS 4
#define PRIVATE_DIM_BASE 100

static const char g_sPublicDimNames[MAX_PUBLIC_DIMS + 1][] = {
	"Shared",
	"Main Hub",
	"Quiet Build Zone",
	"Chaos & Boss Testing",
	"1v1 / Duel Zone"
};

// ConVars
ConVar g_cvEnabled;
ConVar g_cvCollisionDetour;
ConVar g_cvVPhysDetour;

// State
int g_iPlayerDim[MAXPLAYERS + 1];
int g_iEntityDim[2049];              // 0 = shared world/map entity, >0 = dimension ID
bool g_bEntityIsOwnedEquip[2049];    // true for wearables/weapons that dynamically follow owner's dim
bool g_bEntityDimHooked[2049];       // prevents duplicate SDKHook_SetTransmit / OnTakeDamage stacking!
bool g_bAnyNonDefaultDim = false;    // fast-path guard for hot hooks (PassServerEntityFilter / Sound)

// Private dimension invites: g_iPendingInviteDim[target] = dimId, g_iPendingInviteFrom[target] = userid
int g_iPendingInviteDim[MAXPLAYERS + 1];
int g_iPendingInviteFrom[MAXPLAYERS + 1];
float g_fPendingInviteExpires[MAXPLAYERS + 1];

// Main Hub PvP-chaos reminder (suggests !dim private / !friendly after 3 PvP deaths in 60s)
float g_fPvpDeathTimes[MAXPLAYERS + 1][3];
int g_iPvpDeathCount[MAXPLAYERS + 1];
float g_fNextPeaceTip[MAXPLAYERS + 1];
int g_iPeaceTipsShown[MAXPLAYERS + 1];

// DHooks
DynamicDetour g_hPassFilterDetour = null;
DynamicDetour g_hVPhysCollideDetour = null;

// HUD
Handle g_hHudSync = null;
Handle g_hHudTimer = null;

// =========================================================================
// Plugin Info & Optional Native Registration
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Parallel Dimensions",
	author = "Monkedas Server",
	description = "Per-client isolated parallel dimensions on the same map (SetTransmit + DHooks PassServerEntityFilter + Audio/Combat isolation)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_ReturnEntityOwner");
	CreateNative("Dim_GetClientDimension", Native_GetClientDimension);
	CreateNative("Dim_GetEntityDimension", Native_GetEntityDimension);
	CreateNative("Dim_SetClientDimension", Native_SetClientDimension);
	CreateNative("Dim_SetEntityDimension", Native_SetEntityDimension);
	RegPluginLibrary("dimensions");
	return APLRes_Success;
}

public int Native_GetClientDimension(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return 1;
	return g_iPlayerDim[client];
}

public int Native_GetEntityDimension(Handle plugin, int numParams)
{
	int ent = GetNativeCell(1);
	return GetEntityDimensionFast(ent);
}

public int Native_SetClientDimension(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int dim = GetNativeCell(2);
	bool silent = view_as<bool>(GetNativeCell(3));
	SetClientDimension(client, dim, silent);
	return 0;
}

public int Native_SetEntityDimension(Handle plugin, int numParams)
{
	int entity = GetNativeCell(1);
	int dim = GetNativeCell(2);
	if (entity > MaxClients && entity < 2048 && IsValidEntity(entity))
	{
		TagAndHookPropDimension(entity, dim);
	}
	return 0;
}

void TagAndHookPropDimension(int entity, int dim)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	g_iEntityDim[entity] = dim;
	if (dim > 0)
	{
		if (IsValidEdict(entity))
		{
			int flags = GetEdictFlags(entity);
			if (flags & FL_EDICT_ALWAYS)
				SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);
		}
		if (!g_bEntityDimHooked[entity])
		{
			g_bEntityDimHooked[entity] = true;
			SDKHook(entity, SDKHook_SetTransmit, Hook_PropSetTransmit);
			SDKHook(entity, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
		}
	}
}

// =========================================================================
// Lifecycle
// =========================================================================

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_dimensions_enabled", "1", "Enable Parallel Sandbox Dimensions (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCollisionDetour = CreateConVar("sm_dimensions_collision_detour", "1", "Enable PassServerEntityFilter collision isolation (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvVPhysDetour = CreateConVar("sm_dimensions_vphys_detour", "0", "Enable CCollisionEvent::ShouldCollide VPhysics detour (0=off/safe default, 1=on)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	RegConsoleCmd("sm_dim", Command_Dim, "Switch parallel dimensions: !dim [1-4 | private | invite <player> | accept | list]");
	RegConsoleCmd("sm_dimension", Command_Dim, "Switch parallel dimensions");
	RegConsoleCmd("sm_dims", Command_Dim, "Switch parallel dimensions");

	AddNormalSoundHook(Hook_NormalSound);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);

	g_hHudSync = CreateHudSynchronizer();
	SetupCollisionDetour();

	for (int i = 0; i <= 2048; i++)
	{
		g_iEntityDim[i] = 0;
		g_bEntityIsOwnedEquip[i] = false;
		g_bEntityDimHooked[i] = false;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iPlayerDim[i] = 1;
		ClearPendingInvite(i);
		if (IsClientInGame(i))
		{
			HookClientEntities(i);
		}
	}

	// Re-tag any already-spawned player props/vehicles (supports hot-reloading mid-map)
	static const char scanClasses[][] = { "prop_dynamic*", "prop_physics*", "prop_vehicle*", "prop_ragdoll", "func_physbox", "obj_*" };
	for (int c = 0; c < sizeof(scanClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, scanClasses[c])) != -1)
		{
			if (ent <= MaxClients || ent >= 2048)
				continue;
			int owner = ResolvePropOwner(ent);
			if (owner > 0 && owner <= MaxClients)
				TagAndHookPropDimension(ent, g_iPlayerDim[owner]);
		}
	}

	g_hHudTimer = CreateTimer(1.0, Timer_DimensionHud, _, TIMER_REPEAT);
}

public void OnPluginEnd()
{
	delete g_hHudTimer;
	delete g_hHudSync;
	delete g_hPassFilterDetour;
	delete g_hVPhysCollideDetour;
}

public void OnMapStart()
{
	PrecacheSound(WARP_SOUND, true);

	for (int i = 0; i <= 2048; i++)
	{
		g_iEntityDim[i] = 0;
		g_bEntityIsOwnedEquip[i] = false;
		g_bEntityDimHooked[i] = false;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		g_iPlayerDim[i] = 1;
		ClearPendingInvite(i);
		ResetPeaceTipState(i);
	}
	RecalcNonDefaultDimFlag();
}

void ResetPeaceTipState(int client)
{
	g_iPvpDeathCount[client] = 0;
	g_fNextPeaceTip[client] = 0.0;
	g_iPeaceTipsShown[client] = 0;
	for (int k = 0; k < 3; k++)
		g_fPvpDeathTimes[client][k] = 0.0;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnabled.BoolValue)
		return;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));

	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim) || IsFakeClient(victim))
		return;
	if (attacker <= 0 || attacker > MaxClients || attacker == victim)
		return;
	if (g_iPlayerDim[victim] != 1)
		return;
	if (g_iPeaceTipsShown[victim] >= 2)
		return;

	if (LibraryExists("server_core"))
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		if (!StrEqual(mode, "sandbox", false) && !StrEqual(mode, "trade", false) && !StrEqual(mode, "idle", false))
			return;
	}

	float now = GetGameTime();
	if (now < g_fNextPeaceTip[victim])
		return;

	if (g_iPvpDeathCount[victim] < 3)
	{
		g_fPvpDeathTimes[victim][g_iPvpDeathCount[victim]] = now;
		g_iPvpDeathCount[victim]++;
	}
	else
	{
		g_fPvpDeathTimes[victim][0] = g_fPvpDeathTimes[victim][1];
		g_fPvpDeathTimes[victim][1] = g_fPvpDeathTimes[victim][2];
		g_fPvpDeathTimes[victim][2] = now;
	}

	if (g_iPvpDeathCount[victim] >= 3 && (now - g_fPvpDeathTimes[victim][0]) <= 60.0)
	{
		g_iPvpDeathCount[victim] = 0;
		g_fNextPeaceTip[victim] = now + 300.0;
		g_iPeaceTipsShown[victim]++;
		PrintToChat(victim, "%s Getting caught in the chaos? Type \x03!dim private\x01 for a peaceful building dimension, or \x03!friendly\x01 to toggle passive mode!", DIM_TAG);
	}
}

public void OnClientPutInServer(int client)
{
	g_iPlayerDim[client] = 1;
	ClearPendingInvite(client);
	ResetPeaceTipState(client);
	HookClientEntities(client);
	RecalcNonDefaultDimFlag();
}

public void OnClientDisconnect(int client)
{
	int privDim = PRIVATE_DIM_BASE + client;
	g_iPlayerDim[client] = 1;
	ClearPendingInvite(client);

	// Return any guests who were inside this player's private dimension back to Main Hub
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i != client && IsClientInGame(i) && g_iPlayerDim[i] == privDim)
		{
			SetClientDimension(i, 1, true);
			PrintToChat(i, "%s Host disconnected — returned you to \x07AA66FFDimension 1 (Main Hub)\x01.", DIM_TAG);
		}
	}

	RecalcNonDefaultDimFlag();
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreDimensionsAllowed())
	{
		ResetAllClientsToMainHub();
	}
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	// Ensure newly granted weapons/wearables are hooked for SetTransmit
	RequestFrame(Frame_HookClientEquipment, GetClientUserId(client));
}

void SyncClientEquipmentDimension(int client, int dim)
{
	for (int slot = 0; slot <= 5; slot++)
	{
		int wep = GetPlayerWeaponSlot(client, slot);
		if (wep > MaxClients && wep < 2048 && IsValidEntity(wep))
		{
			g_bEntityIsOwnedEquip[wep] = true;
			g_iEntityDim[wep] = dim;
			if (!g_bEntityDimHooked[wep])
			{
				g_bEntityDimHooked[wep] = true;
				SDKHook(wep, SDKHook_SetTransmit, Hook_EquipSetTransmit);
			}
		}
	}

	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "tf_wearable*")) != -1)
	{
		if (ent > MaxClients && ent < 2048 && GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") == client)
		{
			g_bEntityIsOwnedEquip[ent] = true;
			g_iEntityDim[ent] = dim;
			if (!g_bEntityDimHooked[ent])
			{
				g_bEntityDimHooked[ent] = true;
				SDKHook(ent, SDKHook_SetTransmit, Hook_EquipSetTransmit);
			}
		}
	}
}

public void Frame_HookClientEquipment(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	SyncClientEquipmentDimension(client, g_iPlayerDim[client]);
}

void HookClientEntities(int client)
{
	SDKHook(client, SDKHook_SetTransmit, Hook_PlayerSetTransmit);
	SDKHook(client, SDKHook_PostThinkPost, Hook_PlayerPostThinkPost);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	SDKHook(client, SDKHook_TraceAttack, Hook_TraceAttack);
	RequestFrame(Frame_HookClientEquipment, GetClientUserId(client));
}

public void TF2_OnConditionAdded(int client, TFCond condition)
{
	if (!g_bAnyNonDefaultDim || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	if (condition == TFCond_Disguised || condition == TFCond_Disguising)
	{
		if (IsValidEdict(client))
		{
			int flags = GetEdictFlags(client);
			if (flags & FL_EDICT_ALWAYS)
				SetEdictFlags(client, flags & ~FL_EDICT_ALWAYS);
		}
		RequestFrame(Frame_HookClientEquipment, GetClientUserId(client));
	}
}

public void Hook_PlayerPostThinkPost(int client)
{
	if (!g_bAnyNonDefaultDim)
		return;

	// Runs AFTER CTFPlayer::PostThink (right before CheckTransmit), so disguised Spies (including
	// Your Eternal Reward) and glowing/resized players cannot re-enable FL_EDICT_ALWAYS to bypass SetTransmit.
	if (IsValidEdict(client))
	{
		int flags = GetEdictFlags(client);
		if (flags & FL_EDICT_ALWAYS)
			SetEdictFlags(client, flags & ~FL_EDICT_ALWAYS);
	}
}

// =========================================================================
// DHooks PassServerEntityFilter Detour (Zero-Extension Collision Isolation)
// =========================================================================

void SetupCollisionDetour()
{
	GameData gd = new GameData("dimensions");
	if (gd == null)
	{
		LogMessage("[Dimensions] gamedata/dimensions.txt not found — running without server collision detour.");
		return;
	}

	g_hPassFilterDetour = DynamicDetour.FromConf(gd, "PassServerEntityFilter");
	if (g_hPassFilterDetour != null)
	{
		if (g_hPassFilterDetour.Enable(Hook_Pre, Detour_PassServerEntityFilter))
		{
			LogMessage("[Dimensions] Enabled DHooks PassServerEntityFilter collision isolation!");
		}
		else
		{
			LogError("[Dimensions] Failed to enable PassServerEntityFilter detour.");
			delete g_hPassFilterDetour;
		}
	}

	if (g_cvVPhysDetour.BoolValue)
	{
		g_hVPhysCollideDetour = DynamicDetour.FromConf(gd, "CCollisionEvent::ShouldCollide");
		if (g_hVPhysCollideDetour != null)
		{
			if (g_hVPhysCollideDetour.Enable(Hook_Pre, Detour_VPhysShouldCollide))
			{
				LogMessage("[Dimensions] Enabled DHooks CCollisionEvent::ShouldCollide VPhysics isolation!");
			}
			else
			{
				LogError("[Dimensions] Failed to enable CCollisionEvent::ShouldCollide detour.");
				delete g_hVPhysCollideDetour;
			}
		}
	}
	else
	{
		LogMessage("[Dimensions] CCollisionEvent::ShouldCollide detour disabled (sm_dimensions_vphys_detour = 0) for 64-bit Havok stability.");
	}

	delete gd;
}

// Pure O(1) array-only lookup safe to call inside hot C++ collision detours (zero engine calls)
int GetEntityDimensionPure(int entity)
{
	if (entity <= 0 || entity >= 2048)
		return 0;
	if (entity <= MaxClients)
		return g_iPlayerDim[entity];
	return g_iEntityDim[entity];
}

public MRESReturn Detour_VPhysShouldCollide(DHookReturn hReturn, DHookParam hParams)
{
	if (!g_bAnyNonDefaultDim || !g_cvVPhysDetour.BoolValue)
		return MRES_Ignored;

	if (hParams.IsNull(3) || hParams.IsNull(4))
		return MRES_Ignored;

	int ent1 = hParams.Get(3);
	int ent2 = hParams.Get(4);

	if (ent1 <= 0 || ent1 >= 2048 || ent2 <= 0 || ent2 >= 2048)
		return MRES_Ignored;

	int d1 = GetEntityDimensionPure(ent1);
	int d2 = GetEntityDimensionPure(ent2);

	if (d1 > 0 && d2 > 0 && d1 != d2)
	{
		hReturn.Value = 0;
		return MRES_Supercede;
	}

	return MRES_Ignored;
}

public MRESReturn Detour_PassServerEntityFilter(DHookReturn hReturn, DHookParam hParams)
{
	// Ultra-fast O(1) exit when everyone is in Dimension 1 or detour is toggled off
	if (!g_bAnyNonDefaultDim || !g_cvCollisionDetour.BoolValue)
		return MRES_Ignored;

	if (hParams.IsNull(1) || hParams.IsNull(2))
		return MRES_Ignored;

	int ent1 = hParams.Get(1);
	int ent2 = hParams.Get(2);

	if (ent1 <= 0 || ent1 >= 2048 || ent2 <= 0 || ent2 >= 2048)
		return MRES_Ignored;

	int d1 = GetEntityDimensionPure(ent1);
	int d2 = GetEntityDimensionPure(ent2);

	if (d1 > 0 && d2 > 0 && d1 != d2)
	{
		hReturn.Value = false;
		return MRES_Supercede;
	}

	return MRES_Ignored;
}

// =========================================================================
// Entity Dimension Assignment & Cleanup
// =========================================================================

int GetEntityDimensionFast(int entity)
{
	if (entity <= 0 || entity >= 2048)
		return 0;

	if (entity <= MaxClients)
		return g_iPlayerDim[entity];

	if (g_bEntityIsOwnedEquip[entity])
	{
		if (IsValidEntity(entity) && HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		{
			int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
			if (owner > 0 && owner <= MaxClients)
				return g_iPlayerDim[owner];
		}
		return 0;
	}

	return g_iEntityDim[entity];
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients || entity >= 2048)
		return;

	g_iEntityDim[entity] = 0;
	g_bEntityIsOwnedEquip[entity] = false;

	if (StrContains(classname, "tf_wearable", false) == 0 || StrContains(classname, "tf_weapon_", false) == 0 || StrEqual(classname, "saxxy", false))
	{
		g_bEntityIsOwnedEquip[entity] = true;
		g_bEntityDimHooked[entity] = true;
		SDKHook(entity, SDKHook_SetTransmit, Hook_EquipSetTransmit);
		return;
	}

	if (StrContains(classname, "tf_projectile_", false) == 0)
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
		return;
	}

	if (StrContains(classname, "prop_dynamic", false) == 0
		|| StrContains(classname, "prop_physics", false) == 0
		|| StrContains(classname, "prop_vehicle", false) == 0
		|| StrEqual(classname, "prop_ragdoll", false)
		|| StrEqual(classname, "func_physbox", false)
		|| StrContains(classname, "obj_", false) == 0)
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_WorldPropSpawnPost);
	}
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < 2048)
	{
		g_iEntityDim[entity] = 0;
		g_bEntityIsOwnedEquip[entity] = false;
		g_bEntityDimHooked[entity] = false;
	}
}

public void Hook_ProjectileSpawnPost(int entity)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(entity, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hThrower");

	if (owner > 0 && owner <= MaxClients)
	{
		g_iEntityDim[entity] = g_iPlayerDim[owner];
		SDKHook(entity, SDKHook_SetTransmit, Hook_PropSetTransmit);
	}
}

public void Hook_WorldPropSpawnPost(int entity)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	// Defer 1 frame so TF2Sandbox's Build_RegisterEntityOwner has already registered the owner
	RequestFrame(Frame_ResolvePropDimension, EntIndexToEntRef(entity));
}

public void Frame_ResolvePropDimension(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE || entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	int owner = ResolvePropOwner(entity);
	if (owner > 0 && owner <= MaxClients)
	{
		TagAndHookPropDimension(entity, g_iPlayerDim[owner]);
	}
}

int ResolvePropOwner(int entity)
{
	if (GetFeatureStatus(FeatureType_Native, "Build_ReturnEntityOwner") == FeatureStatus_Available)
	{
		int sbOwner = Build_ReturnEntityOwner(entity);
		if (sbOwner > 0 && sbOwner <= MaxClients)
			return sbOwner;
	}

	if (HasEntProp(entity, Prop_Send, "m_hBuilder"))
	{
		int builder = GetEntPropEnt(entity, Prop_Send, "m_hBuilder");
		if (builder > 0 && builder <= MaxClients)
			return builder;
	}

	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
	{
		int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
		if (owner > 0 && owner <= MaxClients)
			return owner;
	}

	return -1;
}

// =========================================================================
// Visibility, Combat & Sound Isolation Hooks
// =========================================================================

public void OnGameFrame()
{
	if (!g_bAnyNonDefaultDim)
		return;

	// Strip FL_EDICT_ALWAYS from alive players so resized/glowing/noclipping players can NEVER bypass Hook_PlayerSetTransmit
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsValidEdict(i))
		{
			int flags = GetEdictFlags(i);
			if (flags & FL_EDICT_ALWAYS)
				SetEdictFlags(i, flags & ~FL_EDICT_ALWAYS);
		}
	}
}

public Action Hook_PlayerSetTransmit(int entity, int client)
{
	if (!g_bAnyNonDefaultDim || entity == client)
		return Plugin_Continue;

	int flags = GetEdictFlags(entity);
	if (flags & FL_EDICT_ALWAYS)
		SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);

	if (g_iPlayerDim[entity] != g_iPlayerDim[client])
		return Plugin_Handled;

	return Plugin_Continue;
}

public Action Hook_EquipSetTransmit(int entity, int client)
{
	if (!g_bAnyNonDefaultDim)
		return Plugin_Continue;

	int flags = GetEdictFlags(entity);
	if (flags & FL_EDICT_ALWAYS)
		SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);

	int owner = HasEntProp(entity, Prop_Send, "m_hOwnerEntity") ? GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity") : -1;
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(entity, Prop_Data, "m_hMoveParent"))
		owner = GetEntPropEnt(entity, Prop_Data, "m_hMoveParent");
	if (owner > 0 && owner <= MaxClients && owner != client)
	{
		if (g_iPlayerDim[owner] != g_iPlayerDim[client])
			return Plugin_Handled;
	}

	return Plugin_Continue;
}

public Action Hook_PropSetTransmit(int entity, int client)
{
	if (!g_bAnyNonDefaultDim)
		return Plugin_Continue;

	// Prevent FL_EDICT_ALWAYS from bypassing SetTransmit on vehicles/glowing props
	int flags = GetEdictFlags(entity);
	if (flags & FL_EDICT_ALWAYS)
		SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);

	int dim = g_iEntityDim[entity];
	if (dim > 0 && dim != g_iPlayerDim[client])
		return Plugin_Handled;

	return Plugin_Continue;
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (!g_bAnyNonDefaultDim)
		return Plugin_Continue;

	int vDim = GetEntityDimensionFast(victim);
	int aDim = GetEntityDimensionFast(attacker);
	if (aDim == 0 && inflictor > 0)
		aDim = GetEntityDimensionFast(inflictor);

	if (vDim > 0 && aDim > 0 && vDim != aDim)
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

public Action Hook_TraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &ammotype, int hitbox, int hitgroup)
{
	if (!g_bAnyNonDefaultDim)
		return Plugin_Continue;

	int vDim = GetEntityDimensionFast(victim);
	int aDim = GetEntityDimensionFast(attacker);
	if (aDim == 0 && inflictor > 0)
		aDim = GetEntityDimensionFast(inflictor);

	if (vDim > 0 && aDim > 0 && vDim != aDim)
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

public Action Hook_NormalSound(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (!g_bAnyNonDefaultDim || entity <= 0 || entity >= 2048)
		return Plugin_Continue;

	int srcDim = GetEntityDimensionFast(entity);
	if (srcDim <= 0)
		return Plugin_Continue;

	bool changed = false;
	int outCount = 0;
	for (int i = 0; i < numClients; i++)
	{
		int target = clients[i];
		if (target > 0 && target <= MaxClients && g_iPlayerDim[target] == srcDim)
		{
			clients[outCount++] = target;
		}
		else
		{
			changed = true;
		}
	}

	if (changed)
	{
		numClients = outCount;
		return (numClients > 0) ? Plugin_Changed : Plugin_Stop;
	}

	return Plugin_Continue;
}

// =========================================================================
// Helpers & Mode Gating
// =========================================================================

bool AreDimensionsAllowed()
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

void RecalcNonDefaultDimFlag()
{
	g_bAnyNonDefaultDim = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_iPlayerDim[i] != 1)
		{
			g_bAnyNonDefaultDim = true;
			return;
		}
	}
}

void ResetAllClientsToMainHub()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iPlayerDim[i] != 1)
		{
			g_iPlayerDim[i] = 1;
			if (IsClientInGame(i))
				PrintToChat(i, "%s Dimensions disabled for this gamemode — returned to Main Hub.", DIM_TAG);
		}
	}
	g_bAnyNonDefaultDim = false;
}

void ClearPendingInvite(int client)
{
	g_iPendingInviteDim[client] = 0;
	g_iPendingInviteFrom[client] = 0;
	g_fPendingInviteExpires[client] = 0.0;
}

void GetDimensionLabel(int dim, char[] buffer, int maxlen)
{
	if (dim >= 1 && dim <= MAX_PUBLIC_DIMS)
	{
		FormatEx(buffer, maxlen, "Dimension %d (%s)", dim, g_sPublicDimNames[dim]);
	}
	else if (dim > PRIVATE_DIM_BASE)
	{
		int host = dim - PRIVATE_DIM_BASE;
		if (host > 0 && host <= MaxClients && IsClientInGame(host))
			FormatEx(buffer, maxlen, "%N's Private Dimension", host);
		else
			FormatEx(buffer, maxlen, "Private Dimension #%d", host);
	}
	else
	{
		strcopy(buffer, maxlen, "Dimension 1 (Main Hub)");
	}
}

int CountPlayersInDimension(int dim)
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && g_iPlayerDim[i] == dim)
			count++;
	}
	return count;
}

void SetClientDimension(int client, int newDim, bool silent = false)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	if (g_iPlayerDim[client] == newDim)
	{
		if (!silent)
			PrintToChat(client, "%s You are already in that dimension.", DIM_TAG);
		return;
	}

	g_iPlayerDim[client] = newDim;
	SyncClientEquipmentDimension(client, newDim);
	RecalcNonDefaultDimFlag();

	// Subtle warp audio + brief purple screen flash
	EmitSoundToClient(client, WARP_SOUND, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7);
	SendWarpFade(client);

	if (!silent)
	{
		char label[64];
		GetDimensionLabel(newDim, label, sizeof(label));
		PrintToChat(client, "%s Warped to \x07AA66FF%s\x01!", DIM_TAG, label);
	}
}

void SendWarpFade(int client)
{
	Handle msg = StartMessageOne("Fade", client);
	if (msg != null)
	{
		BfWriteShort(msg, 220); // duration
		BfWriteShort(msg, 60);  // hold
		BfWriteShort(msg, 0x0001); // FFADE_IN
		BfWriteByte(msg, 120);  // R
		BfWriteByte(msg, 60);   // G
		BfWriteByte(msg, 220);  // B
		BfWriteByte(msg, 95);   // A
		EndMessage();
	}
}

public Action Timer_DimensionHud(Handle timer)
{
	if (!g_bAnyNonDefaultDim || g_hHudSync == null)
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		int dim = g_iPlayerDim[i];
		if (dim == 1)
			continue;

		char label[64];
		GetDimensionLabel(dim, label, sizeof(label));
		SetHudTextParams(0.02, 0.08, 1.2, 185, 130, 255, 255, 0, 0.0, 0.0, 0.0);
		ShowSyncHudText(i, g_hHudSync, "%s\n(!dim to switch)", label);
	}

	return Plugin_Continue;
}

// =========================================================================
// Commands & Menus (!dim)
// =========================================================================

public Action Command_Dim(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreDimensionsAllowed())
	{
		PrintToChat(client, "%s Parallel Dimensions are only available in Sandbox and Trade.", DIM_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg1[32];
		GetCmdArg(1, arg1, sizeof(arg1));

		if (StrEqual(arg1, "hub", false) || StrEqual(arg1, "main", false))
		{
			SetClientDimension(client, 1);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "private", false) || StrEqual(arg1, "priv", false))
		{
			SetClientDimension(client, PRIVATE_DIM_BASE + client);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "accept", false))
		{
			AcceptDimensionInvite(client);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "list", false))
		{
			PrintDimensionList(client);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "kick", false))
		{
			if (args < 2)
			{
				PrintToChat(client, "%s Usage: \x03!dim kick <player>\x01 (works in your private dimension).", DIM_TAG);
				return Plugin_Handled;
			}
			char targetArg[64];
			GetCmdArg(2, targetArg, sizeof(targetArg));
			int target = FindTarget(client, targetArg, true, false);
			if (target > 0)
				KickFromPrivateDimension(client, target);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "invite", false))
		{
			if (args < 2)
			{
				DisplayInviteMenu(client);
				return Plugin_Handled;
			}
			char targetArg[64];
			GetCmdArg(2, targetArg, sizeof(targetArg));
			int target = FindTarget(client, targetArg, true, false);
			if (target > 0)
				SendDimensionInvite(client, target);
			return Plugin_Handled;
		}

		int dimNum = StringToInt(arg1);
		if (dimNum >= 1 && dimNum <= MAX_PUBLIC_DIMS)
		{
			SetClientDimension(client, dimNum);
			return Plugin_Handled;
		}
	}

	DisplayDimensionMenu(client);
	return Plugin_Handled;
}

void DisplayDimensionMenu(int client)
{
	Menu menu = new Menu(Handler_DimMenu);
	char curLabel[64];
	GetDimensionLabel(g_iPlayerDim[client], curLabel, sizeof(curLabel));
	menu.SetTitle("Parallel Sandbox Dimensions\nCurrent: %s", curLabel);

	char key[16], line[96];
	for (int d = 1; d <= MAX_PUBLIC_DIMS; d++)
	{
		IntToString(d, key, sizeof(key));
		int cnt = CountPlayersInDimension(d);
		FormatEx(line, sizeof(line), "%sDim %d — %s (%d)",
			(g_iPlayerDim[client] == d) ? "[*] " : "", d, g_sPublicDimNames[d], cnt);
		menu.AddItem(key, line);
	}

	int myPriv = PRIVATE_DIM_BASE + client;
	FormatEx(line, sizeof(line), "%sMy Private Dimension (%d)",
		(g_iPlayerDim[client] == myPriv) ? "[*] " : "", CountPlayersInDimension(myPriv));
	menu.AddItem("private", line);

	menu.AddItem("invite", "Invite a Player to My Dimension...");
	if (g_iPendingInviteDim[client] > 0 && GetGameTime() <= g_fPendingInviteExpires[client])
		menu.AddItem("accept", "Accept Pending Dimension Invite!");

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_DimMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client) || !AreDimensionsAllowed())
			return 0;

		char info[16];
		menu.GetItem(item, info, sizeof(info));

		if (StrEqual(info, "private"))
			SetClientDimension(client, PRIVATE_DIM_BASE + client);
		else if (StrEqual(info, "invite"))
			DisplayInviteMenu(client);
		else if (StrEqual(info, "accept"))
			AcceptDimensionInvite(client);
		else
		{
			int dim = StringToInt(info);
			if (dim >= 1 && dim <= MAX_PUBLIC_DIMS)
				SetClientDimension(client, dim);
		}
	}
	return 0;
}

void DisplayInviteMenu(int client)
{
	Menu menu = new Menu(Handler_InviteMenu);
	menu.SetTitle("Invite Player to Your Dimension:");
	menu.ExitBackButton = true;

	int added = 0;
	char uidStr[12], name[64];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (g_iPlayerDim[i] == g_iPlayerDim[client])
			continue;

		IntToString(GetClientUserId(i), uidStr, sizeof(uidStr));
		GetClientName(i, name, sizeof(name));
		menu.AddItem(uidStr, name);
		added++;
	}

	if (added == 0)
		menu.AddItem("", "(No other players in different dimensions)", ITEMDRAW_DISABLED);

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_InviteMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		DisplayDimensionMenu(client);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		char uidStr[12];
		menu.GetItem(item, uidStr, sizeof(uidStr));
		int target = GetClientOfUserId(StringToInt(uidStr));
		if (target > 0 && IsClientInGame(target))
			SendDimensionInvite(client, target);
	}
	return 0;
}

void SendDimensionInvite(int host, int target)
{
	if (host == target || !IsClientInGame(target) || IsFakeClient(target))
		return;

	g_iPendingInviteDim[target] = g_iPlayerDim[host];
	g_iPendingInviteFrom[target] = GetClientUserId(host);
	g_fPendingInviteExpires[target] = GetGameTime() + 45.0;

	char label[64];
	GetDimensionLabel(g_iPlayerDim[host], label, sizeof(label));
	PrintToChat(host, "%s Invited \x03%N\x01 to \x07AA66FF%s\x01.", DIM_TAG, target, label);
	PrintToChat(target, "%s \x03%N\x01 invited you to \x07AA66FF%s\x01! Type \x07FFD700!dim accept\x01 within 45s to warp.", DIM_TAG, host, label);
}

void AcceptDimensionInvite(int client)
{
	if (g_iPendingInviteDim[client] <= 0 || GetGameTime() > g_fPendingInviteExpires[client])
	{
		ClearPendingInvite(client);
		PrintToChat(client, "%s You have no active dimension invite.", DIM_TAG);
		return;
	}

	int targetDim = g_iPendingInviteDim[client];
	ClearPendingInvite(client);
	SetClientDimension(client, targetDim);
}

void KickFromPrivateDimension(int host, int target)
{
	int myPriv = PRIVATE_DIM_BASE + host;
	if (g_iPlayerDim[host] != myPriv)
	{
		PrintToChat(host, "%s You must be inside your own private dimension (\x03!dim private\x01) to kick guests.", DIM_TAG);
		return;
	}
	if (target == host || !IsClientInGame(target))
		return;
	if (g_iPlayerDim[target] != myPriv)
	{
		PrintToChat(host, "%s \x03%N\x01 is not in your private dimension.", DIM_TAG, target);
		return;
	}

	SetClientDimension(target, 1, true);
	PrintToChat(host, "%s Removed \x03%N\x01 from your private dimension.", DIM_TAG, target);
	PrintToChat(target, "%s \x03%N\x01 returned you to \x07AA66FFDimension 1 (Main Hub)\x01.", DIM_TAG, host);
}

void PrintDimensionList(int client)
{
	PrintToChat(client, "%s Active Dimensions:", DIM_TAG);
	for (int d = 1; d <= MAX_PUBLIC_DIMS; d++)
	{
		PrintToChat(client, "  \x07AA66FFDim %d (%s):\x01 %d player(s)", d, g_sPublicDimNames[d], CountPlayersInDimension(d));
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_iPlayerDim[i] > PRIVATE_DIM_BASE && g_iPlayerDim[i] == PRIVATE_DIM_BASE + i)
		{
			PrintToChat(client, "  \x07AA66FF%N's Private Dim:\x01 %d player(s)", i, CountPlayersInDimension(g_iPlayerDim[i]));
		}
	}
}
