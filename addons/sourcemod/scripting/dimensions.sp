#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <dhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox prop-ownership native (declared directly for newdecls cleanliness)
native int Build_ReturnEntityOwner(int entity);

#define PLUGIN_VERSION "2.0.0"
#define DIM_TAG "\x07AA66FF[Dimensions]\x01"
#define WARP_SOUND "misc/halloween/spell_teleport.wav"

#define MAX_PUBLIC_DIMS 4
#define PRIVATE_DIM_BASE 100
#define MAX_DIM_RULE_SLOTS (MAX_PUBLIC_DIMS + MAXPLAYERS + 2)
#define MAX_DIM_RIFTS 16
#define RIFT_DURATION 180.0
#define RECENT_PROJ_SLOTS 24
#define RECENT_DEATH_SLOTS 24

enum struct DimRules
{
	bool pvpDisabled;
	int gravityPreset;   // 0=Normal(1.0), 1=Moon(0.35), 2=Zero-G(0.12), 3=Heavy(1.75)
	bool locked;         // Private dim only: blocks new invites/rift entries
}

enum struct DimRift
{
	bool active;
	int ownerUserId;
	int srcDim;
	int destDim;
	float pos[3];
	float expiresAt;
	bool permanent;
}

static const float g_fGravMults[4] = { 1.0, 0.35, 0.12, 1.75 };
static const char g_sGravNames[4][] = {
	"Normal (1.0x)",
	"Moon (0.35x)",
	"Zero-G (0.12x)",
	"Heavy (1.75x)"
};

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
ConVar g_cvTempEntIsolation;
ConVar g_cvVoiceIsolation;

// Global Forward
GlobalForward g_hFwdClientDimChanged = null;

// State
int g_iPlayerDim[MAXPLAYERS + 1];
int g_iPeekDim[MAXPLAYERS + 1];      // Admin Ghost Peek (0 = off, >0 = observed dim)
float g_fNextRiftWarp[MAXPLAYERS + 1];
DimRules g_DimRules[MAX_DIM_RULE_SLOTS];
DimRift g_DimRifts[MAX_DIM_RIFTS];
int g_iActiveRiftCount = 0;
int g_iRiftBeamSprite = -1;
int g_iRiftHaloSprite = -1;
Handle g_hRiftTimer = null;

int g_iEntityDim[2049];              // 0 = shared world/map entity, >0 = dimension ID
bool g_bEntityIsOwnedEquip[2049];    // true for wearables/weapons that dynamically follow owner's dim
bool g_bEntityDimHooked[2049];       // prevents duplicate SDKHook_SetTransmit / OnTakeDamage stacking!
bool g_bEntityIsProj[2049];          // true for tf_projectile_* entities (for explosion origin tracking)
bool g_bAnyNonDefaultDim = false;    // fast-path guard for hot hooks (PassServerEntityFilter / Sound / TE)

// Voice chat isolation (respects admin mutes by tracking our own mute matrix)
bool g_bGlobalVoice[MAXPLAYERS + 1];
bool g_bDimVoiceMuted[MAXPLAYERS + 1][MAXPLAYERS + 1];

// TempEnt & Ambient Sound rebroadcast recursion guards + recent projectile/death caches
bool g_bRebroadcastingTE = false;
bool g_bReemittingAmbient = false;
float g_fLastClientShotTime[MAXPLAYERS + 1];
float g_fRecentProjPos[RECENT_PROJ_SLOTS][3];
int g_iRecentProjDim[RECENT_PROJ_SLOTS];
float g_fRecentProjTime[RECENT_PROJ_SLOTS];
int g_iRecentProjCursor = 0;

float g_fRecentDeathPos[RECENT_DEATH_SLOTS][3];
int g_iRecentDeathDim[RECENT_DEATH_SLOTS];
float g_fRecentDeathTime[RECENT_DEATH_SLOTS];
int g_iRecentDeathCursor = 0;

// Tracked entities whose C++ class re-sets FL_EDICT_ALWAYS (tf_ragdoll, tf_flame_manager, env_sniperdot, minigun, medigun)
ArrayList g_aStripAlwaysEnts = null;

static const char g_sHookedTempEnts[][] = {
	"Fire Bullets",
	"TFExplosion",
	"TFBlood",
	"TFParticleEffect",
	"EffectDispatch",
	"Blood Sprite",
	"Blood Stream",
	"Impact",
	"Armor Ricochet",
	"Dust",
	"physicsprop",
	"breakmodel",
	"World Decal",
	"Entity Decal",
	"Energy Splash",
	"Sparks",
	"Metal Sparks",
	"Dynamic Light",
	"BeamPoints",
	"BeamRingPoint",
	"BeamEnts",
	"BeamLaser",
	"BeamFollow",
	"GlowSprite",
	"Smoke"
};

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
	CreateNative("Dim_TagEntityToClient", Native_TagEntityToClient);
	CreateNative("Dim_IsSameDimension", Native_IsSameDimension);
	g_hFwdClientDimChanged = new GlobalForward("Dim_OnClientChanged", ET_Ignore, Param_Cell, Param_Cell, Param_Cell);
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

public int Native_TagEntityToClient(Handle plugin, int numParams)
{
	int entity = GetNativeCell(1);
	int client = GetNativeCell(2);
	if (client > 0 && client <= MaxClients && entity > MaxClients && entity < 2048 && IsValidEntity(entity))
	{
		TagAndHookPropDimension(entity, g_iPlayerDim[client]);
	}
	return 0;
}

public int Native_IsSameDimension(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int entity = GetNativeCell(2);
	if (client <= 0 || client > MaxClients)
		return true;
	int eDim = GetEntityDimensionFast(entity);
	if (eDim <= 0)
		return true;
	return (g_iPlayerDim[client] == eDim);
}

bool HasNativeDimTransmit()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgeNative_SetEntityDim") == FeatureStatus_Available);
}

void SyncNativeEntityDim(int entity, int dim)
{
	if (entity <= 0 || entity >= 2048)
		return;
	if (entity > MaxClients)
		g_iEntityDim[entity] = dim;
	if (HasNativeDimTransmit())
		ForgeNative_SetEntityDim(entity, dim);
}

void SyncNativeClientDim(int client, int dim)
{
	if (client <= 0 || client > MaxClients)
		return;
	g_iPlayerDim[client] = dim;
	if (HasNativeDimTransmit())
	{
		ForgeNative_SetClientDim(client, dim);
		ForgeNative_SetEntityDim(client, dim);
	}
}

void SyncNativePeekDim(int client, int peekDim)
{
	if (client <= 0 || client > MaxClients)
		return;
	g_iPeekDim[client] = peekDim;
	if (HasNativeDimTransmit())
		ForgeNative_SetClientPeekDim(client, peekDim);
}

void TagAndHookPropDimension(int entity, int dim)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	SyncNativeEntityDim(entity, dim);
	if (dim > 1)
		g_bAnyNonDefaultDim = true;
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
	g_cvTempEntIsolation = CreateConVar("sm_dimensions_te_isolation", "1", "Enable TempEnt visual/explosion/particle isolation across dimensions (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvVoiceIsolation = CreateConVar("sm_dimensions_voice_isolation", "1", "Enable microphone voice chat isolation across dimensions (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvVoiceIsolation.AddChangeHook(OnVoiceCvarChanged);

	RegConsoleCmd("sm_dim", Command_Dim, "Switch parallel dimensions: !dim [1-4 | private | settings | rift | bring | invite | accept | voice | list]");
	RegConsoleCmd("sm_dimension", Command_Dim, "Switch parallel dimensions");
	RegConsoleCmd("sm_dims", Command_Dim, "Switch parallel dimensions");

	AddNormalSoundHook(Hook_NormalSound);
	AddAmbientSoundHook(Hook_AmbientSound);
	for (int i = 0; i < sizeof(g_sHookedTempEnts); i++)
	{
		AddTempEntHook(g_sHookedTempEnts[i], Hook_TempEnt);
	}

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeathPre, EventHookMode_Pre);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);

	g_hHudSync = CreateHudSynchronizer();
	g_aStripAlwaysEnts = new ArrayList();
	SetupCollisionDetour();

	PrecacheSound(WARP_SOUND, true);
	g_iRiftBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iRiftHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	for (int i = 0; i <= 2048; i++)
	{
		g_iEntityDim[i] = 0;
		g_bEntityIsOwnedEquip[i] = false;
		g_bEntityDimHooked[i] = false;
		g_bEntityIsProj[i] = false;
	}

	for (int r = 0; r < RECENT_PROJ_SLOTS; r++)
	{
		g_iRecentProjDim[r] = 0;
		g_fRecentProjTime[r] = 0.0;
	}
	for (int r = 0; r < RECENT_DEATH_SLOTS; r++)
	{
		g_iRecentDeathDim[r] = 0;
		g_fRecentDeathTime[r] = 0.0;
	}

	ResetAllDimRulesAndRifts();

	for (int i = 1; i <= MaxClients; i++)
	{
		SyncNativeClientDim(i, 1);
		SyncNativePeekDim(i, 0);
		g_fNextRiftWarp[i] = 0.0;
		g_bGlobalVoice[i] = false;
		g_fLastClientShotTime[i] = 0.0;
		for (int j = 1; j <= MaxClients; j++)
			g_bDimVoiceMuted[i][j] = false;
		ClearPendingInvite(i);
		if (IsClientInGame(i))
		{
			HookClientEntities(i);
		}
	}

	// Re-tag any already-spawned player props/vehicles/items/bosses (supports hot-reloading mid-map)
	static const char scanClasses[][] = {
		"prop_dynamic*", "prop_physics*", "prop_door_rotating", "prop_vehicle*", "prop_ragdoll", "func_physbox", "obj_*",
		"tf_dropped_weapon", "tf_ammo_pack", "item_healthkit_*", "item_ammopack_*",
		"tf_glow", "env_beam", "beam", "info_particle_system", "env_sprite*", "light_dynamic",
		"headless_hatman", "eyeball_boss", "merasmus", "tf_zombie", "tank_boss"
	};
	for (int c = 0; c < sizeof(scanClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, scanClasses[c])) != -1)
		{
			if (ent <= MaxClients || ent >= 2048)
				continue;
			int dim = ResolveEntityDimensionFromOwners(ent);
			if (dim > 0)
				TagAndHookPropDimension(ent, dim);
		}
	}

	// Also hook any already-existing Sniper dots & Pyro flame managers on hot-reload
	static const char dynEquipClasses[][] = { "env_sniperdot", "tf_flame_manager", "tf_flame" };
	for (int c = 0; c < sizeof(dynEquipClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, dynEquipClasses[c])) != -1)
		{
			if (ent <= MaxClients || ent >= 2048)
				continue;
			g_bEntityIsOwnedEquip[ent] = true;
			if (!g_bEntityDimHooked[ent])
			{
				g_bEntityDimHooked[ent] = true;
				SDKHook(ent, SDKHook_SetTransmit, Hook_EquipSetTransmit);
			}
			TrackStripAlwaysEntity(ent);
		}
	}

	g_hHudTimer = CreateTimer(1.0, Timer_DimensionHud, _, TIMER_REPEAT);
	g_hRiftTimer = CreateTimer(0.20, Timer_RiftTick, _, TIMER_REPEAT);
}

public void OnPluginEnd()
{
	ClearAllDimensionVoiceMutes();
	RemoveNormalSoundHook(Hook_NormalSound);
	RemoveAmbientSoundHook(Hook_AmbientSound);
	for (int i = 0; i < sizeof(g_sHookedTempEnts); i++)
	{
		RemoveTempEntHook(g_sHookedTempEnts[i], Hook_TempEnt);
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
			SetEntityGravity(i, 1.0);
	}
	delete g_hHudTimer;
	delete g_hRiftTimer;
	delete g_hHudSync;
	delete g_aStripAlwaysEnts;
	delete g_hPassFilterDetour;
	delete g_hVPhysCollideDetour;
	delete g_hFwdClientDimChanged;
}

void TrackStripAlwaysEntity(int entity)
{
	if (g_aStripAlwaysEnts == null || entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;
	if (IsValidEdict(entity))
	{
		int flags = GetEdictFlags(entity);
		if (flags & FL_EDICT_ALWAYS)
			SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);
	}
	int ref = EntIndexToEntRef(entity);
	if (g_aStripAlwaysEnts.FindValue(ref) == -1)
		g_aStripAlwaysEnts.Push(ref);
}

void FlushStripAlwaysEntities()
{
	if (g_aStripAlwaysEnts == null)
		return;
	for (int i = g_aStripAlwaysEnts.Length - 1; i >= 0; i--)
	{
		int ent = EntRefToEntIndex(g_aStripAlwaysEnts.Get(i));
		if (ent == INVALID_ENT_REFERENCE || ent <= MaxClients || ent >= 2048 || !IsValidEntity(ent))
		{
			g_aStripAlwaysEnts.Erase(i);
			continue;
		}
		if (IsValidEdict(ent))
		{
			int flags = GetEdictFlags(ent);
			if (flags & FL_EDICT_ALWAYS)
				SetEdictFlags(ent, flags & ~FL_EDICT_ALWAYS);
		}
	}
}

public void OnMapStart()
{
	PrecacheSound(WARP_SOUND, true);
	g_iRiftBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iRiftHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	if (g_aStripAlwaysEnts != null)
		g_aStripAlwaysEnts.Clear();

	ResetAllDimRulesAndRifts();

	for (int i = 0; i <= 2048; i++)
	{
		g_iEntityDim[i] = 0;
		g_bEntityIsOwnedEquip[i] = false;
		g_bEntityDimHooked[i] = false;
		g_bEntityIsProj[i] = false;
	}
	for (int r = 0; r < RECENT_PROJ_SLOTS; r++)
	{
		g_iRecentProjDim[r] = 0;
		g_fRecentProjTime[r] = 0.0;
	}
	for (int r = 0; r < RECENT_DEATH_SLOTS; r++)
	{
		g_iRecentDeathDim[r] = 0;
		g_fRecentDeathTime[r] = 0.0;
	}
	if (HasNativeDimTransmit())
		ForgeNative_ResetTransmitState();

	for (int i = 1; i <= MaxClients; i++)
	{
		SyncNativeClientDim(i, 1);
		SyncNativePeekDim(i, 0);
		g_fNextRiftWarp[i] = 0.0;
		g_fLastClientShotTime[i] = 0.0;
		ClearPendingInvite(i);
		ResetPeaceTipState(i);
	}
	RecalcNonDefaultDimFlag();
	RefreshAllVoiceIsolation();
}

void ResetPeaceTipState(int client)
{
	g_iPvpDeathCount[client] = 0;
	g_fNextPeaceTip[client] = 0.0;
	g_iPeaceTipsShown[client] = 0;
	for (int k = 0; k < 3; k++)
		g_fPvpDeathTimes[client][k] = 0.0;
}

public Action Event_PlayerDeathPre(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	if (victim > 0 && victim <= MaxClients && IsClientInGame(victim))
	{
		float pos[3];
		GetClientAbsOrigin(victim, pos);
		int slot = g_iRecentDeathCursor;
		g_iRecentDeathCursor = (g_iRecentDeathCursor + 1) % RECENT_DEATH_SLOTS;
		g_fRecentDeathPos[slot] = pos;
		g_iRecentDeathDim[slot] = g_iPlayerDim[victim];
		g_fRecentDeathTime[slot] = GetGameTime();
	}
	return Plugin_Continue;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	// Immediately strip FL_EDICT_ALWAYS from any newly spawned tf_ragdoll before CheckTransmit runs
	if (g_bAnyNonDefaultDim)
		FlushStripAlwaysEntities();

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
	SyncNativeClientDim(client, 1);
	SyncNativePeekDim(client, 0);
	g_fNextRiftWarp[client] = 0.0;
	g_bGlobalVoice[client] = false;
	g_fLastClientShotTime[client] = 0.0;
	ResetDimRuleSlot(GetDimRuleSlot(PRIVATE_DIM_BASE + client));
	for (int j = 1; j <= MaxClients; j++)
	{
		g_bDimVoiceMuted[client][j] = false;
		g_bDimVoiceMuted[j][client] = false;
	}
	ClearPendingInvite(client);
	ResetPeaceTipState(client);
	HookClientEntities(client);
	RecalcNonDefaultDimFlag();
	RefreshVoiceIsolationForClient(client);
}

public void OnClientDisconnect(int client)
{
	int privDim = PRIVATE_DIM_BASE + client;
	SyncNativeClientDim(client, 1);
	SyncNativePeekDim(client, 0);
	g_fNextRiftWarp[client] = 0.0;
	g_bGlobalVoice[client] = false;
	g_fLastClientShotTime[client] = 0.0;
	ResetDimRuleSlot(GetDimRuleSlot(privDim));
	ClearRiftsOwnedByClient(client, privDim);
	for (int j = 1; j <= MaxClients; j++)
	{
		g_bDimVoiceMuted[client][j] = false;
		g_bDimVoiceMuted[j][client] = false;
	}
	ClearPendingInvite(client);

	// Return any guests who were inside this player's private dimension back to Main Hub
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i != client && IsClientInGame(i) && g_iPlayerDim[i] == privDim)
		{
			SetClientDimension(i, 1, true);
			PrintToChat(i, "%s Host disconnected — returned you to \x07AA66FFDimension 1 (Main Hub)\x01.", DIM_TAG);
		}
		if (IsClientInGame(i) && g_iPeekDim[i] == privDim)
		{
			SyncNativePeekDim(i, 0);
		}
	}

	RecalcNonDefaultDimFlag();
	RefreshAllVoiceIsolation();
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
	ApplyDimensionGravity(client);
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

	// Runs AFTER CTFPlayer::PostThink & ItemPostFrame (right before CheckTransmit), so disguised Spies,
	// glowing/resized players, AND tf_weapon_minigun / tf_weapon_medigun cannot re-enable FL_EDICT_ALWAYS!
	if (IsValidEdict(client))
	{
		int flags = GetEdictFlags(client);
		if (flags & FL_EDICT_ALWAYS)
			SetEdictFlags(client, flags & ~FL_EDICT_ALWAYS);
	}

	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (activeWep > MaxClients && activeWep < 2048 && IsValidEdict(activeWep))
	{
		int wFlags = GetEdictFlags(activeWep);
		if (wFlags & FL_EDICT_ALWAYS)
			SetEdictFlags(activeWep, wFlags & ~FL_EDICT_ALWAYS);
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
		if (IsValidEntity(entity))
		{
			int owner = ResolveEquipOwnerClient(entity);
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
	g_bEntityDimHooked[entity] = false;
	g_bEntityIsProj[entity] = false;

	if (StrContains(classname, "tf_wearable", false) == 0
		|| StrContains(classname, "tf_weapon_", false) == 0
		|| StrEqual(classname, "saxxy", false)
		|| StrEqual(classname, "env_sniperdot", false)
		|| StrEqual(classname, "tf_flame_manager", false)
		|| StrEqual(classname, "tf_flame", false))
	{
		g_bEntityIsOwnedEquip[entity] = true;
		g_bEntityDimHooked[entity] = true;
		SDKHook(entity, SDKHook_SetTransmit, Hook_EquipSetTransmit);
		if (StrEqual(classname, "env_sniperdot", false)
			|| StrEqual(classname, "tf_flame_manager", false)
			|| StrEqual(classname, "tf_flame", false)
			|| StrEqual(classname, "tf_weapon_minigun", false)
			|| StrEqual(classname, "tf_weapon_medigun", false))
		{
			TrackStripAlwaysEntity(entity);
		}
		return;
	}

	if (StrContains(classname, "tf_projectile_", false) == 0)
	{
		g_bEntityIsProj[entity] = true;
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
		return;
	}

	if (StrEqual(classname, "tf_ragdoll", false))
	{
		// CTFRagdoll sets FL_EDICT_ALWAYS and does NOT always fire SpawnPost before first transmit —
		// hook SetTransmit immediately in OnEntityCreated and track for FL_EDICT_ALWAYS stripping!
		g_bEntityDimHooked[entity] = true;
		SDKHook(entity, SDKHook_SetTransmit, Hook_RagdollSetTransmit);
		TrackStripAlwaysEntity(entity);
		return;
	}

	if (StrEqual(classname, "tf_dropped_weapon", false) || StrEqual(classname, "tf_ammo_pack", false))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_DeathDropSpawnPost);
		return;
	}

	if (StrContains(classname, "prop_dynamic", false) == 0
		|| StrContains(classname, "prop_physics", false) == 0
		|| StrEqual(classname, "prop_door_rotating", false)
		|| StrContains(classname, "prop_vehicle", false) == 0
		|| StrEqual(classname, "prop_ragdoll", false)
		|| StrEqual(classname, "func_physbox", false)
		|| StrContains(classname, "obj_", false) == 0
		|| StrContains(classname, "item_healthkit_", false) == 0
		|| StrContains(classname, "item_ammopack_", false) == 0
		|| StrEqual(classname, "tf_glow", false)
		|| StrEqual(classname, "env_beam", false)
		|| StrEqual(classname, "beam", false)
		|| StrEqual(classname, "info_particle_system", false)
		|| StrContains(classname, "env_sprite", false) == 0
		|| StrEqual(classname, "light_dynamic", false)
		|| StrEqual(classname, "headless_hatman", false)
		|| StrEqual(classname, "eyeball_boss", false)
		|| StrEqual(classname, "merasmus", false)
		|| StrEqual(classname, "tf_zombie", false)
		|| StrEqual(classname, "tank_boss", false))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_WorldPropSpawnPost);
	}
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < 2048)
	{
		if (g_bEntityIsProj[entity] && g_iEntityDim[entity] > 0 && IsValidEntity(entity) && HasEntProp(entity, Prop_Send, "m_vecOrigin"))
		{
			float pos[3];
			GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
			int slot = g_iRecentProjCursor;
			g_iRecentProjCursor = (g_iRecentProjCursor + 1) % RECENT_PROJ_SLOTS;
			g_fRecentProjPos[slot] = pos;
			g_iRecentProjDim[slot] = g_iEntityDim[entity];
			g_fRecentProjTime[slot] = GetGameTime();
		}

		int oldDim = g_iEntityDim[entity];
		SyncNativeEntityDim(entity, 0);
		g_bEntityIsOwnedEquip[entity] = false;
		g_bEntityDimHooked[entity] = false;
		g_bEntityIsProj[entity] = false;
		if (oldDim > 1)
			RecalcNonDefaultDimFlag();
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
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(entity, Prop_Send, "m_hLauncher"))
	{
		int launcher = GetEntPropEnt(entity, Prop_Send, "m_hLauncher");
		if (launcher > MaxClients && launcher < 2048 && IsValidEntity(launcher))
			owner = ResolvePropOwner(launcher);
	}

	if (owner > 0 && owner <= MaxClients)
	{
		SyncNativeEntityDim(entity, g_iPlayerDim[owner]);
		g_fLastClientShotTime[owner] = GetGameTime();
		if (!g_bEntityDimHooked[entity])
		{
			g_bEntityDimHooked[entity] = true;
			SDKHook(entity, SDKHook_SetTransmit, Hook_PropSetTransmit);
		}
	}
}

int FindRecentDeathDim(const float pos[3], float maxDist = 160.0, float maxAge = 0.35)
{
	float now = GetGameTime();
	int bestDim = 0;
	float bestDistSq = maxDist * maxDist;

	for (int r = 0; r < RECENT_DEATH_SLOTS; r++)
	{
		if (g_iRecentDeathDim[r] <= 0 || (now - g_fRecentDeathTime[r]) > maxAge)
			continue;
		float dSq = GetVectorDistance(pos, g_fRecentDeathPos[r], true);
		if (dSq < bestDistSq)
		{
			bestDistSq = dSq;
			bestDim = g_iRecentDeathDim[r];
		}
	}
	return bestDim;
}

public Action Hook_RagdollSetTransmit(int entity, int client)
{
	if (!g_bAnyNonDefaultDim)
		return Plugin_Continue;

	if (IsValidEdict(entity))
	{
		int flags = GetEdictFlags(entity);
		if (flags & FL_EDICT_ALWAYS)
			SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);
	}

	int dim = g_iEntityDim[entity];
	if (dim <= 0)
	{
		int victim = -1;
		if (HasEntProp(entity, Prop_Send, "m_hPlayer"))
			victim = GetEntPropEnt(entity, Prop_Send, "m_hPlayer");
		else if (HasEntProp(entity, Prop_Send, "m_iPlayerIndex"))
			victim = GetEntProp(entity, Prop_Send, "m_iPlayerIndex");
		if (victim > 0 && victim <= MaxClients)
			dim = g_iPlayerDim[victim];
		if (dim <= 0 && HasEntProp(entity, Prop_Send, "m_vecRagdollOrigin"))
		{
			float pos[3];
			GetEntPropVector(entity, Prop_Send, "m_vecRagdollOrigin", pos);
			dim = FindRecentDeathDim(pos, 220.0, 0.50);
		}
		if (dim > 0)
			SyncNativeEntityDim(entity, dim);
	}

	if (dim > 0 && dim != GetClientViewDim(client))
		return Plugin_Handled;

	return Plugin_Continue;
}

public void Hook_DeathDropSpawnPost(int entity)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	int dim = ResolveEntityDimensionFromOwners(entity);
	if (dim <= 0 && HasEntProp(entity, Prop_Send, "m_vecOrigin"))
	{
		float pos[3];
		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
		if (pos[0] != 0.0 || pos[1] != 0.0 || pos[2] != 0.0)
			dim = FindRecentDeathDim(pos);
	}

	if (dim > 0)
		TagAndHookPropDimension(entity, dim);
	else
		RequestFrame(Frame_ResolveDeathDropDimension, EntIndexToEntRef(entity));
}

public void Frame_ResolveDeathDropDimension(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE || entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;
	if (g_iEntityDim[entity] > 0)
		return;

	int dim = 0;
	int victim = -1;
	if (HasEntProp(entity, Prop_Send, "m_hPlayer"))
		victim = GetEntPropEnt(entity, Prop_Send, "m_hPlayer");
	else if (HasEntProp(entity, Prop_Send, "m_iPlayerIndex"))
		victim = GetEntProp(entity, Prop_Send, "m_iPlayerIndex");
	if (victim > 0 && victim <= MaxClients)
		dim = g_iPlayerDim[victim];
	if (dim <= 0)
		dim = ResolveEntityDimensionFromOwners(entity);
	if (dim <= 0 && HasEntProp(entity, Prop_Send, "m_vecOrigin"))
	{
		float pos[3];
		GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
		dim = FindRecentDeathDim(pos, 220.0, 0.50);
	}
	if (dim > 0)
		TagAndHookPropDimension(entity, dim);
}

public void Hook_WorldPropSpawnPost(int entity)
{
	if (entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	// Defer 1 frame so TF2Sandbox's Build_RegisterEntityOwner, tf_glow target & parent attachments are assigned
	RequestFrame(Frame_ResolvePropDimension, EntIndexToEntRef(entity));
}

public void Frame_ResolvePropDimension(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE || entity <= MaxClients || entity >= 2048 || !IsValidEntity(entity))
		return;

	// Respect explicit dimension already tagged via Dim_SetEntityDimension
	if (g_iEntityDim[entity] > 0)
		return;

	int dim = ResolveEntityDimensionFromOwners(entity);
	if (dim > 0)
	{
		TagAndHookPropDimension(entity, dim);
	}
}

int ResolveEntityDimensionFromOwners(int entity, int depth = 0)
{
	if (depth > 3 || entity <= 0 || entity >= 2048 || !IsValidEntity(entity))
		return 0;

	if (entity <= MaxClients)
		return g_iPlayerDim[entity];

	if (g_iEntityDim[entity] > 0)
		return g_iEntityDim[entity];

	int owner = ResolvePropOwner(entity);
	if (owner > 0 && owner <= MaxClients)
		return g_iPlayerDim[owner];

	// Follow parent / target / beam attachment chains (tf_glow -> prop, env_sprite -> rocket, beam -> player/prop)
	if (HasEntProp(entity, Prop_Send, "m_hTarget"))
	{
		int target = GetEntPropEnt(entity, Prop_Send, "m_hTarget");
		if (target > 0 && target != entity)
		{
			int d = ResolveEntityDimensionFromOwners(target, depth + 1);
			if (d > 0) return d;
		}
	}
	if (HasEntProp(entity, Prop_Data, "m_hMoveParent"))
	{
		int parent = GetEntPropEnt(entity, Prop_Data, "m_hMoveParent");
		if (parent > 0 && parent != entity)
		{
			int d = ResolveEntityDimensionFromOwners(parent, depth + 1);
			if (d > 0) return d;
		}
	}
	if (HasEntProp(entity, Prop_Send, "m_hAttachEntity"))
	{
		int attach = GetEntPropEnt(entity, Prop_Send, "m_hAttachEntity", 0);
		if (attach > 0 && attach != entity)
		{
			int d = ResolveEntityDimensionFromOwners(attach, depth + 1);
			if (d > 0) return d;
		}
	}

	return 0;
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

	if (HasEntProp(entity, Prop_Send, "m_hThrower"))
	{
		int thrower = GetEntPropEnt(entity, Prop_Send, "m_hThrower");
		if (thrower > 0 && thrower <= MaxClients)
			return thrower;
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

	// Strip FL_EDICT_ALWAYS from alive players AND their weapons (tf_weapon_minigun / tf_weapon_medigun)
	// so they can NEVER bypass SetTransmit or force-transmit their owner across dimensions!
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;

		if (IsValidEdict(i))
		{
			int flags = GetEdictFlags(i);
			if (flags & FL_EDICT_ALWAYS)
				SetEdictFlags(i, flags & ~FL_EDICT_ALWAYS);
		}

		for (int s = 0; s < 3; s++)
		{
			int wep = GetPlayerWeaponSlot(i, s);
			if (wep > MaxClients && wep < 2048 && IsValidEdict(wep))
			{
				int wFlags = GetEdictFlags(wep);
				if (wFlags & FL_EDICT_ALWAYS)
					SetEdictFlags(wep, wFlags & ~FL_EDICT_ALWAYS);
			}
		}
	}

	// Also strip FL_EDICT_ALWAYS from tracked ragdolls, Sniper dots & Pyro flame managers
	FlushStripAlwaysEntities();
}

int ResolveEquipOwnerClient(int entity)
{
	int owner = HasEntProp(entity, Prop_Send, "m_hOwnerEntity") ? GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity") : -1;
	if (owner > 0 && owner <= MaxClients)
		return owner;

	// tf_flame_manager / tf_flame may own via m_hOwnerEntity -> tf_weapon_flamethrower -> client, or m_hWeapon -> client
	if (owner > MaxClients && owner < 2048 && IsValidEntity(owner) && HasEntProp(owner, Prop_Send, "m_hOwnerEntity"))
	{
		int grandOwner = GetEntPropEnt(owner, Prop_Send, "m_hOwnerEntity");
		if (grandOwner > 0 && grandOwner <= MaxClients)
			return grandOwner;
	}

	if (HasEntProp(entity, Prop_Send, "m_hWeapon"))
	{
		int wep = GetEntPropEnt(entity, Prop_Send, "m_hWeapon");
		if (wep > MaxClients && wep < 2048 && IsValidEntity(wep) && HasEntProp(wep, Prop_Send, "m_hOwnerEntity"))
		{
			int wepOwner = GetEntPropEnt(wep, Prop_Send, "m_hOwnerEntity");
			if (wepOwner > 0 && wepOwner <= MaxClients)
				return wepOwner;
		}
	}

	if (HasEntProp(entity, Prop_Data, "m_hMoveParent"))
	{
		int parent = GetEntPropEnt(entity, Prop_Data, "m_hMoveParent");
		if (parent > 0 && parent <= MaxClients)
			return parent;
		if (parent > MaxClients && parent < 2048 && IsValidEntity(parent) && HasEntProp(parent, Prop_Send, "m_hOwnerEntity"))
		{
			int pOwner = GetEntPropEnt(parent, Prop_Send, "m_hOwnerEntity");
			if (pOwner > 0 && pOwner <= MaxClients)
				return pOwner;
		}
	}

	return -1;
}

public Action Hook_PlayerSetTransmit(int entity, int client)
{
	if (!g_bAnyNonDefaultDim || entity == client)
		return Plugin_Continue;

	int flags = GetEdictFlags(entity);
	if (flags & FL_EDICT_ALWAYS)
		SetEdictFlags(entity, flags & ~FL_EDICT_ALWAYS);

	if (g_iPlayerDim[entity] != GetClientViewDim(client))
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

	int owner = ResolveEquipOwnerClient(entity);
	if (owner > 0 && owner <= MaxClients && owner != client)
	{
		if (g_iPlayerDim[owner] != GetClientViewDim(client))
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
	if (dim > 0 && dim != GetClientViewDim(client))
		return Plugin_Handled;

	return Plugin_Continue;
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	// Per-dimension Peaceful (No PvP) enforcement (allows self-blast-jumping & NPC/boss fights)
	if (victim > 0 && victim <= MaxClients && attacker > 0 && attacker <= MaxClients && victim != attacker)
	{
		if (IsDimPvpDisabled(g_iPlayerDim[victim]))
		{
			damage = 0.0;
			return Plugin_Handled;
		}
	}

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
	if (victim > 0 && victim <= MaxClients && attacker > 0 && attacker <= MaxClients && victim != attacker)
	{
		if (IsDimPvpDisabled(g_iPlayerDim[victim]))
		{
			damage = 0.0;
			return Plugin_Handled;
		}
	}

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
	if (g_bReemittingAmbient || !g_bAnyNonDefaultDim || entity <= 0 || entity >= 2048)
		return Plugin_Continue;

	// Always allow SND_STOP so looping sounds never get stuck on players who just warped
	if ((flags & SND_STOP) != 0)
		return Plugin_Continue;

	int srcDim = GetEntityDimensionFast(entity);
	if (srcDim <= 0)
		return Plugin_Continue;

	bool changed = false;
	int outCount = 0;
	for (int i = 0; i < numClients; i++)
	{
		int target = clients[i];
		if (target > 0 && target <= MaxClients && GetClientViewDim(target) == srcDim)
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

public Action Hook_AmbientSound(char sample[PLATFORM_MAX_PATH], int &entity, float &volume, int &level, int &pitch, float pos[3], int &flags, float &delay)
{
	if (g_bReemittingAmbient || !g_bAnyNonDefaultDim || entity <= 0 || entity >= 2048)
		return Plugin_Continue;

	// Never block stop signals so looping sounds terminate cleanly across dimensions
	if ((flags & SND_STOP) != 0)
		return Plugin_Continue;

	int srcDim = GetEntityDimensionFast(entity);
	if (srcDim <= 0)
		return Plugin_Continue;

	int targets[MAXPLAYERS];
	int count = 0;
	bool hasOtherDim = false;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (GetClientViewDim(i) == srcDim)
			targets[count++] = i;
		else
			hasOtherDim = true;
	}

	if (!hasOtherDim)
		return Plugin_Continue;

	if (count > 0)
	{
		g_bReemittingAmbient = true;
		EmitSound(targets, count, sample, entity, SNDCHAN_STATIC, level, flags, volume, pitch, _, pos);
		g_bReemittingAmbient = false;
	}

	return Plugin_Stop;
}

// =========================================================================
// TempEnt Visual, Particle & Explosion Isolation (Dimensions 2.0)
// =========================================================================

int FindDimensionNearPoint(const float pos[3], bool allowPlayerFallback)
{
	float now = GetGameTime();
	int bestDim = 0;
	float bestDistSq = 160.0 * 160.0;

	// 1. Check recent projectile detonation cache (0.25s window)
	for (int r = 0; r < RECENT_PROJ_SLOTS; r++)
	{
		if (g_iRecentProjDim[r] <= 0 || (now - g_fRecentProjTime[r]) > 0.25)
			continue;
		float dSq = GetVectorDistance(pos, g_fRecentProjPos[r], true);
		if (dSq < bestDistSq)
		{
			bestDistSq = dSq;
			bestDim = g_iRecentProjDim[r];
		}
	}
	if (bestDim > 0)
		return bestDim;

	// 2. Check active tagged projectiles still alive at detonation instant
	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (!g_bEntityIsProj[e] || g_iEntityDim[e] <= 0 || !IsValidEntity(e))
			continue;
		if (!HasEntProp(e, Prop_Send, "m_vecOrigin"))
			continue;
		float ePos[3];
		GetEntPropVector(e, Prop_Send, "m_vecOrigin", ePos);
		float dSq = GetVectorDistance(pos, ePos, true);
		if (dSq < bestDistSq)
		{
			bestDistSq = dSq;
			bestDim = g_iEntityDim[e];
		}
	}
	if (bestDim > 0)
		return bestDim;

	// 2.5 Check recent player death cache (death blood/gore/gibs/effect splashes)
	int deathDim = FindRecentDeathDim(pos, 180.0, 0.35);
	if (deathDim > 0)
		return deathDim;

	if (!allowPlayerFallback)
		return 0;

	// 3. Fallback: nearest alive player within 220 HU (preferring a player who just fired within 0.18s)
	float pDistSq = 220.0 * 220.0;
	float recentShotDistSq = 320.0 * 320.0;
	int recentShotDim = 0;
	float cPos[3];

	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || !IsPlayerAlive(c))
			continue;
		GetClientAbsOrigin(c, cPos);
		cPos[2] += 36.0;
		float dSq = GetVectorDistance(pos, cPos, true);
		if ((now - g_fLastClientShotTime[c]) <= 0.18 && dSq < recentShotDistSq)
		{
			recentShotDistSq = dSq;
			recentShotDim = g_iPlayerDim[c];
		}
		if (dSq < pDistSq)
		{
			pDistSq = dSq;
			bestDim = g_iPlayerDim[c];
		}
	}

	if (recentShotDim > 0)
		return recentShotDim;
	if (bestDim > 0)
		return bestDim;

	// 4. Distant impact/ricochet fallback: if all players who fired in the last 0.15s share one dimension,
	// attribute long-range bullet impacts/dust/ricochets to that active combat dimension!
	int singleShooterDim = 0;
	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || (now - g_fLastClientShotTime[c]) > 0.15)
			continue;
		if (singleShooterDim == 0)
			singleShooterDim = g_iPlayerDim[c];
		else if (singleShooterDim != g_iPlayerDim[c])
			return 0; // Ambiguous: multiple dimensions firing simultaneously
	}
	return singleShooterDim;
}

bool TryReadTEOrigin(const char[] te_name, float pos[3])
{
	if (StrEqual(te_name, "EffectDispatch"))
	{
		// In TF2 DT_EffectData, coordinates are named m_vOrigin.x/.y/.z and m_vStart.x/.y/.z
		if (TE_IsValidProp("m_vOrigin.x") && TE_IsValidProp("m_vOrigin.y") && TE_IsValidProp("m_vOrigin.z"))
		{
			pos[0] = TE_ReadFloat("m_vOrigin.x");
			pos[1] = TE_ReadFloat("m_vOrigin.y");
			pos[2] = TE_ReadFloat("m_vOrigin.z");
			if (pos[0] != 0.0 || pos[1] != 0.0 || pos[2] != 0.0)
				return true;
		}
		if (TE_IsValidProp("m_vStart.x") && TE_IsValidProp("m_vStart.y") && TE_IsValidProp("m_vStart.z"))
		{
			pos[0] = TE_ReadFloat("m_vStart.x");
			pos[1] = TE_ReadFloat("m_vStart.y");
			pos[2] = TE_ReadFloat("m_vStart.z");
			if (pos[0] != 0.0 || pos[1] != 0.0 || pos[2] != 0.0)
				return true;
		}
		if (TE_IsValidProp("m_vOrigin[0]") && TE_IsValidProp("m_vOrigin[1]") && TE_IsValidProp("m_vOrigin[2]"))
		{
			pos[0] = TE_ReadFloat("m_vOrigin[0]");
			pos[1] = TE_ReadFloat("m_vOrigin[1]");
			pos[2] = TE_ReadFloat("m_vOrigin[2]");
			return true;
		}
		return false;
	}

	if (StrEqual(te_name, "BeamPoints") && TE_IsValidProp("m_vecStartPoint"))
	{
		TE_ReadVector("m_vecStartPoint", pos);
		return true;
	}
	if (StrEqual(te_name, "BeamRingPoint") && TE_IsValidProp("m_vecCenter"))
	{
		TE_ReadVector("m_vecCenter", pos);
		return true;
	}
	if ((StrEqual(te_name, "Energy Splash") || StrEqual(te_name, "Metal Sparks") || StrEqual(te_name, "Armor Ricochet")) && TE_IsValidProp("m_vecPos"))
	{
		TE_ReadVector("m_vecPos", pos);
		return true;
	}
	if ((StrEqual(te_name, "Sparks") || StrEqual(te_name, "Dust")) && TE_IsValidProp("m_vecOrigin[0]"))
	{
		TE_ReadVector("m_vecOrigin[0]", pos);
		return true;
	}
	if (TE_IsValidProp("m_vecOrigin[0]") && TE_IsValidProp("m_vecOrigin[1]") && TE_IsValidProp("m_vecOrigin[2]"))
	{
		pos[0] = TE_ReadFloat("m_vecOrigin[0]");
		pos[1] = TE_ReadFloat("m_vecOrigin[1]");
		pos[2] = TE_ReadFloat("m_vecOrigin[2]");
		return true;
	}
	if (TE_IsValidProp("m_vecOrigin"))
	{
		TE_ReadVector("m_vecOrigin", pos);
		return true;
	}
	return false;
}

int ResolveTempEntDimension(const char[] te_name)
{
	if (StrEqual(te_name, "Fire Bullets"))
	{
		if (TE_IsValidProp("m_iPlayer"))
		{
			int p = TE_ReadNum("m_iPlayer") + 1; // 0-indexed in TF2 CTEFireBullets
			if (p >= 1 && p <= MaxClients && IsClientInGame(p))
			{
				g_fLastClientShotTime[p] = GetGameTime();
				return g_iPlayerDim[p];
			}
		}
		return 0;
	}

	if (StrEqual(te_name, "TFBlood") || StrEqual(te_name, "TFParticleEffect") || StrEqual(te_name, "EffectDispatch"))
	{
		if (TE_IsValidProp("entindex"))
		{
			int ent = TE_ReadNum("entindex");
			if (ent > 0 && ent < 2048)
			{
				int dim = GetEntityDimensionFast(ent);
				if (dim > 0)
					return dim;
			}
		}
	}
	else if (StrEqual(te_name, "Entity Decal"))
	{
		if (TE_IsValidProp("m_nEntity"))
		{
			int ent = TE_ReadNum("m_nEntity");
			if (ent > 0 && ent < 2048)
				return GetEntityDimensionFast(ent);
		}
		return 0;
	}
	else if (StrEqual(te_name, "BeamFollow"))
	{
		if (TE_IsValidProp("m_iEntIndex"))
		{
			int ent = TE_ReadNum("m_iEntIndex") & 0x0FFF;
			if (ent > 0 && ent < 2048)
				return GetEntityDimensionFast(ent);
		}
		return 0;
	}
	else if (StrEqual(te_name, "BeamEnts") || StrEqual(te_name, "BeamLaser"))
	{
		if (TE_IsValidProp("m_nStartEntity"))
		{
			int ent = TE_ReadNum("m_nStartEntity") & 0x0FFF;
			int dim = GetEntityDimensionFast(ent);
			if (dim > 0) return dim;
		}
		if (TE_IsValidProp("m_nEndEntity"))
		{
			int ent = TE_ReadNum("m_nEndEntity") & 0x0FFF;
			int dim = GetEntityDimensionFast(ent);
			if (dim > 0) return dim;
		}
		return 0;
	}

	float pos[3];
	if (TryReadTEOrigin(te_name, pos))
	{
		return FindDimensionNearPoint(pos, true);
	}
	return 0;
}

void PackVec(DataPack dp, const float v[3])
{
	dp.WriteFloat(v[0]);
	dp.WriteFloat(v[1]);
	dp.WriteFloat(v[2]);
}

void UnpackVec(DataPack dp, float v[3])
{
	v[0] = dp.ReadFloat();
	v[1] = dp.ReadFloat();
	v[2] = dp.ReadFloat();
}

void SafeTEWriteNum(const char[] prop, int val)
{
	if (TE_IsValidProp(prop)) TE_WriteNum(prop, val);
}

void SafeTEWriteFloat(const char[] prop, float val)
{
	if (TE_IsValidProp(prop)) TE_WriteFloat(prop, val);
}

void SafeTEWriteVec(const char[] prop, const float v[3])
{
	if (TE_IsValidProp(prop)) TE_WriteVector(prop, v);
}

int SafeTEReadNum(const char[] prop)
{
	return TE_IsValidProp(prop) ? TE_ReadNum(prop) : 0;
}

float SafeTEReadFloat(const char[] prop)
{
	return TE_IsValidProp(prop) ? TE_ReadFloat(prop) : 0.0;
}

void SafeTEReadVec(const char[] prop, float v[3])
{
	if (TE_IsValidProp(prop)) TE_ReadVector(prop, v);
	else { v[0] = 0.0; v[1] = 0.0; v[2] = 0.0; }
}

public Action Hook_TempEnt(const char[] te_name, const int[] Players, int numClients, float delay)
{
	if (g_bRebroadcastingTE || !g_bAnyNonDefaultDim || !g_cvTempEntIsolation.BoolValue || numClients <= 0)
		return Plugin_Continue;

	int srcDim = ResolveTempEntDimension(te_name);
	if (srcDim <= 0)
		return Plugin_Continue;

	int filteredUserIds[MAXPLAYERS];
	int count = 0;
	for (int i = 0; i < numClients; i++)
	{
		int p = Players[i];
		if (p > 0 && p <= MaxClients && IsClientInGame(p) && GetClientViewDim(p) == srcDim)
		{
			filteredUserIds[count++] = GetClientUserId(p);
		}
	}

	// Fast path: all intended recipients are already in srcDim (e.g., already dimension-filtered by ToolGun/PhysGun)
	if (count == numClients)
		return Plugin_Continue;

	// Nobody in the recipient list belongs to srcDim — drop cleanly
	if (count == 0)
		return Plugin_Stop;

	// Mixed dimensions: pack properties & rebroadcast to filtered same-dimension recipients on the next frame
	DataPack dp = new DataPack();
	dp.WriteString(te_name);
	dp.WriteCell(srcDim);
	dp.WriteFloat(delay);
	dp.WriteCell(count);
	for (int i = 0; i < count; i++)
		dp.WriteCell(filteredUserIds[i]);

	float v1[3], v2[3];
	if (StrEqual(te_name, "Fire Bullets"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		PackVec(dp, v1);
		dp.WriteFloat(SafeTEReadFloat("m_vecAngles[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecAngles[1]"));
		dp.WriteCell(SafeTEReadNum("m_iWeaponID"));
		dp.WriteCell(SafeTEReadNum("m_iMode"));
		dp.WriteCell(SafeTEReadNum("m_iSeed"));
		dp.WriteCell(SafeTEReadNum("m_iPlayer"));
		dp.WriteFloat(SafeTEReadFloat("m_flSpread"));
		dp.WriteCell(SafeTEReadNum("m_bCritical"));
	}
	else if (StrEqual(te_name, "TFExplosion"))
	{
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[2]"));
		SafeTEReadVec("m_vecNormal", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("m_iWeaponID"));
		dp.WriteCell(SafeTEReadNum("entindex"));
		dp.WriteCell(SafeTEReadNum("m_nDefID"));
		dp.WriteCell(SafeTEReadNum("m_nSound"));
		dp.WriteCell(SafeTEReadNum("m_iCustomParticleIndex"));
	}
	else if (StrEqual(te_name, "TFBlood"))
	{
		if (TE_IsValidProp("m_vecOrigin"))
		{
			SafeTEReadVec("m_vecOrigin", v1);
			dp.WriteCell(1);
			PackVec(dp, v1);
		}
		else
		{
			dp.WriteCell(0);
			dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[0]"));
			dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[1]"));
			dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[2]"));
		}
		SafeTEReadVec("m_vecNormal", v2);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("entindex"));
	}
	else if (StrEqual(te_name, "Blood Sprite"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecDirection", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
		dp.WriteCell(SafeTEReadNum("m_nSize"));
		dp.WriteCell(SafeTEReadNum("m_nSprayModel"));
		dp.WriteCell(SafeTEReadNum("m_nDropModel"));
	}
	else if (StrEqual(te_name, "Blood Stream"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecDirection", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
		dp.WriteCell(SafeTEReadNum("m_nAmount"));
	}
	else if (StrEqual(te_name, "Impact"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecNormal", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_iType"));
		dp.WriteCell(SafeTEReadNum("ucFlags"));
	}
	else if (StrEqual(te_name, "EffectDispatch"))
	{
		dp.WriteFloat(TE_IsValidProp("m_vOrigin.x") ? TE_ReadFloat("m_vOrigin.x") : SafeTEReadFloat("m_vOrigin[0]"));
		dp.WriteFloat(TE_IsValidProp("m_vOrigin.y") ? TE_ReadFloat("m_vOrigin.y") : SafeTEReadFloat("m_vOrigin[1]"));
		dp.WriteFloat(TE_IsValidProp("m_vOrigin.z") ? TE_ReadFloat("m_vOrigin.z") : SafeTEReadFloat("m_vOrigin[2]"));
		dp.WriteFloat(TE_IsValidProp("m_vStart.x")  ? TE_ReadFloat("m_vStart.x")  : SafeTEReadFloat("m_vStart[0]"));
		dp.WriteFloat(TE_IsValidProp("m_vStart.y")  ? TE_ReadFloat("m_vStart.y")  : SafeTEReadFloat("m_vStart[1]"));
		dp.WriteFloat(TE_IsValidProp("m_vStart.z")  ? TE_ReadFloat("m_vStart.z")  : SafeTEReadFloat("m_vStart[2]"));
		SafeTEReadVec("m_vAngles", v1);
		SafeTEReadVec("m_vNormal", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_fFlags"));
		dp.WriteFloat(SafeTEReadFloat("m_flMagnitude"));
		dp.WriteFloat(SafeTEReadFloat("m_flScale"));
		dp.WriteCell(SafeTEReadNum("m_nAttachmentIndex"));
		dp.WriteCell(SafeTEReadNum("m_nSurfaceProp"));
		dp.WriteCell(SafeTEReadNum("m_iEffectName"));
		dp.WriteCell(SafeTEReadNum("m_nMaterial"));
		dp.WriteCell(SafeTEReadNum("m_nDamageType"));
		dp.WriteCell(SafeTEReadNum("m_nHitBox"));
		dp.WriteCell(SafeTEReadNum("entindex"));
		dp.WriteCell(SafeTEReadNum("m_nColor"));
		dp.WriteFloat(SafeTEReadFloat("m_flRadius"));
		dp.WriteCell(SafeTEReadNum("m_bCustomColors"));
		SafeTEReadVec("m_CustomColors.m_vecColor1", v1);
		SafeTEReadVec("m_CustomColors.m_vecColor2", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_bControlPoint1"));
		dp.WriteCell(SafeTEReadNum("m_ControlPoint1.m_eParticleAttachment"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[2]"));
	}
	else if (StrEqual(te_name, "TFParticleEffect"))
	{
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecOrigin[2]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecStart[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecStart[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_vecStart[2]"));
		SafeTEReadVec("m_vecAngles", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("m_iParticleSystemIndex"));
		dp.WriteCell(SafeTEReadNum("entindex"));
		dp.WriteCell(SafeTEReadNum("m_iAttachType"));
		dp.WriteCell(SafeTEReadNum("m_iAttachmentPointIndex"));
		dp.WriteCell(SafeTEReadNum("m_bResetParticles"));
		dp.WriteCell(SafeTEReadNum("m_bCustomColors"));
		SafeTEReadVec("m_vecColor1", v1);
		SafeTEReadVec("m_vecColor2", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_bControlPoint1"));
		dp.WriteCell(SafeTEReadNum("m_ControlPoint1.m_eParticleAttachment"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_ControlPoint1.m_vecOffset[2]"));
	}
	else if (StrEqual(te_name, "World Decal"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("m_nIndex"));
	}
	else if (StrEqual(te_name, "Entity Decal"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecStart", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_nEntity"));
		dp.WriteCell(SafeTEReadNum("m_nHitbox"));
		dp.WriteCell(SafeTEReadNum("m_nIndex"));
	}
	else if (StrEqual(te_name, "Energy Splash"))
	{
		SafeTEReadVec("m_vecPos", v1);
		SafeTEReadVec("m_vecDir", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_bExplosive"));
	}
	else if (StrEqual(te_name, "Metal Sparks") || StrEqual(te_name, "Armor Ricochet"))
	{
		SafeTEReadVec("m_vecPos", v1);
		SafeTEReadVec("m_vecDir", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
	}
	else if (StrEqual(te_name, "Dust"))
	{
		SafeTEReadVec("m_vecOrigin[0]", v1);
		SafeTEReadVec("m_vecDirection", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteFloat(SafeTEReadFloat("m_flSize"));
		dp.WriteFloat(SafeTEReadFloat("m_flSpeed"));
	}
	else if (StrEqual(te_name, "physicsprop"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecVelocity", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[2]"));
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nFlags"));
		dp.WriteCell(SafeTEReadNum("m_nSkin"));
		dp.WriteCell(SafeTEReadNum("m_nEffects"));
	}
	else if (StrEqual(te_name, "breakmodel"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		SafeTEReadVec("m_vecSize", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		SafeTEReadVec("m_vecVelocity", v1);
		PackVec(dp, v1);
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[0]"));
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[1]"));
		dp.WriteFloat(SafeTEReadFloat("m_angRotation[2]"));
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nRandomization"));
		dp.WriteCell(SafeTEReadNum("m_nCount"));
		dp.WriteFloat(SafeTEReadFloat("m_fTime"));
		dp.WriteCell(SafeTEReadNum("m_nFlags"));
	}
	else if (StrEqual(te_name, "Sparks"))
	{
		SafeTEReadVec("m_vecOrigin[0]", v1);
		SafeTEReadVec("m_vecDir", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_nMagnitude"));
		dp.WriteCell(SafeTEReadNum("m_nTrailLength"));
	}
	else if (StrEqual(te_name, "Dynamic Light"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("exponent"));
		dp.WriteFloat(SafeTEReadFloat("m_fRadius"));
		dp.WriteFloat(SafeTEReadFloat("m_fTime"));
		dp.WriteFloat(SafeTEReadFloat("m_fDecay"));
	}
	else if (StrEqual(te_name, "BeamPoints"))
	{
		SafeTEReadVec("m_vecStartPoint", v1);
		SafeTEReadVec("m_vecEndPoint", v2);
		PackVec(dp, v1);
		PackVec(dp, v2);
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nHaloIndex"));
		dp.WriteCell(SafeTEReadNum("m_nStartFrame"));
		dp.WriteCell(SafeTEReadNum("m_nFrameRate"));
		dp.WriteFloat(SafeTEReadFloat("m_fLife"));
		dp.WriteFloat(SafeTEReadFloat("m_fWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fEndWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fAmplitude"));
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
		dp.WriteCell(SafeTEReadNum("m_nSpeed"));
		dp.WriteCell(SafeTEReadNum("m_nFadeLength"));
		dp.WriteCell(SafeTEReadNum("m_nFlags"));
	}
	else if (StrEqual(te_name, "BeamRingPoint"))
	{
		SafeTEReadVec("m_vecCenter", v1);
		PackVec(dp, v1);
		dp.WriteFloat(SafeTEReadFloat("m_flStartRadius"));
		dp.WriteFloat(SafeTEReadFloat("m_flEndRadius"));
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nHaloIndex"));
		dp.WriteCell(SafeTEReadNum("m_nStartFrame"));
		dp.WriteCell(SafeTEReadNum("m_nFrameRate"));
		dp.WriteFloat(SafeTEReadFloat("m_fLife"));
		dp.WriteFloat(SafeTEReadFloat("m_fWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fEndWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fAmplitude"));
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
		dp.WriteCell(SafeTEReadNum("m_nSpeed"));
		dp.WriteCell(SafeTEReadNum("m_nFadeLength"));
		dp.WriteCell(SafeTEReadNum("m_nFlags"));
	}
	else if (StrEqual(te_name, "BeamEnts") || StrEqual(te_name, "BeamLaser"))
	{
		dp.WriteCell(SafeTEReadNum("m_nStartEntity"));
		dp.WriteCell(SafeTEReadNum("m_nEndEntity"));
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nHaloIndex"));
		dp.WriteCell(SafeTEReadNum("m_nStartFrame"));
		dp.WriteCell(SafeTEReadNum("m_nFrameRate"));
		dp.WriteFloat(SafeTEReadFloat("m_fLife"));
		dp.WriteFloat(SafeTEReadFloat("m_fWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fEndWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fAmplitude"));
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
		dp.WriteCell(SafeTEReadNum("m_nSpeed"));
		dp.WriteCell(SafeTEReadNum("m_nFadeLength"));
		dp.WriteCell(SafeTEReadNum("m_nFlags"));
	}
	else if (StrEqual(te_name, "BeamFollow"))
	{
		dp.WriteCell(SafeTEReadNum("m_iEntIndex"));
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteCell(SafeTEReadNum("m_nHaloIndex"));
		dp.WriteCell(SafeTEReadNum("m_nStartFrame"));
		dp.WriteCell(SafeTEReadNum("m_nFrameRate"));
		dp.WriteFloat(SafeTEReadFloat("m_fLife"));
		dp.WriteFloat(SafeTEReadFloat("m_fWidth"));
		dp.WriteFloat(SafeTEReadFloat("m_fEndWidth"));
		dp.WriteCell(SafeTEReadNum("m_nFadeLength"));
		dp.WriteCell(SafeTEReadNum("r"));
		dp.WriteCell(SafeTEReadNum("g"));
		dp.WriteCell(SafeTEReadNum("b"));
		dp.WriteCell(SafeTEReadNum("a"));
	}
	else if (StrEqual(te_name, "GlowSprite"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteFloat(SafeTEReadFloat("m_fScale"));
		dp.WriteFloat(SafeTEReadFloat("m_fLife"));
		dp.WriteCell(SafeTEReadNum("m_nBrightness"));
	}
	else if (StrEqual(te_name, "Smoke"))
	{
		SafeTEReadVec("m_vecOrigin", v1);
		PackVec(dp, v1);
		dp.WriteCell(SafeTEReadNum("m_nModelIndex"));
		dp.WriteFloat(SafeTEReadFloat("m_fScale"));
		dp.WriteCell(SafeTEReadNum("m_nFrameRate"));
	}

	RequestFrame(Frame_RebroadcastTempEnt, dp);
	return Plugin_Stop;
}

public void Frame_RebroadcastTempEnt(DataPack dp)
{
	dp.Reset();
	char te_name[32];
	dp.ReadString(te_name, sizeof(te_name));
	int srcDim = dp.ReadCell();
	float delay = dp.ReadFloat();
	int count = dp.ReadCell();

	int targets[MAXPLAYERS];
	int outCount = 0;
	for (int i = 0; i < count; i++)
	{
		int c = GetClientOfUserId(dp.ReadCell());
		if (c > 0 && c <= MaxClients && IsClientInGame(c) && GetClientViewDim(c) == srcDim)
		{
			targets[outCount++] = c;
		}
	}

	if (outCount <= 0)
	{
		delete dp;
		return;
	}

	g_bRebroadcastingTE = true;
	TE_Start(te_name);

	float v1[3], v2[3];
	if (StrEqual(te_name, "Fire Bullets"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteFloat("m_vecAngles[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecAngles[1]", dp.ReadFloat());
		SafeTEWriteNum("m_iWeaponID", dp.ReadCell());
		SafeTEWriteNum("m_iMode", dp.ReadCell());
		SafeTEWriteNum("m_iSeed", dp.ReadCell());
		SafeTEWriteNum("m_iPlayer", dp.ReadCell());
		SafeTEWriteFloat("m_flSpread", dp.ReadFloat());
		SafeTEWriteNum("m_bCritical", dp.ReadCell());
	}
	else if (StrEqual(te_name, "TFExplosion"))
	{
		SafeTEWriteFloat("m_vecOrigin[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecOrigin[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecOrigin[2]", dp.ReadFloat());
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecNormal", v1);
		SafeTEWriteNum("m_iWeaponID", dp.ReadCell());
		SafeTEWriteNum("entindex", dp.ReadCell());
		SafeTEWriteNum("m_nDefID", dp.ReadCell());
		SafeTEWriteNum("m_nSound", dp.ReadCell());
		SafeTEWriteNum("m_iCustomParticleIndex", dp.ReadCell());
	}
	else if (StrEqual(te_name, "TFBlood"))
	{
		if (dp.ReadCell() == 1)
		{
			UnpackVec(dp, v1);
			SafeTEWriteVec("m_vecOrigin", v1);
		}
		else
		{
			SafeTEWriteFloat("m_vecOrigin[0]", dp.ReadFloat());
			SafeTEWriteFloat("m_vecOrigin[1]", dp.ReadFloat());
			SafeTEWriteFloat("m_vecOrigin[2]", dp.ReadFloat());
		}
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecNormal", v2);
		SafeTEWriteNum("entindex", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Blood Sprite"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecDirection", v2);
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
		SafeTEWriteNum("m_nSize", dp.ReadCell());
		SafeTEWriteNum("m_nSprayModel", dp.ReadCell());
		SafeTEWriteNum("m_nDropModel", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Blood Stream"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecDirection", v2);
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
		SafeTEWriteNum("m_nAmount", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Impact"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecNormal", v2);
		SafeTEWriteNum("m_iType", dp.ReadCell());
		SafeTEWriteNum("ucFlags", dp.ReadCell());
	}
	else if (StrEqual(te_name, "EffectDispatch"))
	{
		float ox = dp.ReadFloat(), oy = dp.ReadFloat(), oz = dp.ReadFloat();
		float sx = dp.ReadFloat(), sy = dp.ReadFloat(), sz = dp.ReadFloat();
		if (TE_IsValidProp("m_vOrigin.x"))
		{
			TE_WriteFloat("m_vOrigin.x", ox);
			TE_WriteFloat("m_vOrigin.y", oy);
			TE_WriteFloat("m_vOrigin.z", oz);
		}
		else
		{
			SafeTEWriteFloat("m_vOrigin[0]", ox);
			SafeTEWriteFloat("m_vOrigin[1]", oy);
			SafeTEWriteFloat("m_vOrigin[2]", oz);
		}
		if (TE_IsValidProp("m_vStart.x"))
		{
			TE_WriteFloat("m_vStart.x", sx);
			TE_WriteFloat("m_vStart.y", sy);
			TE_WriteFloat("m_vStart.z", sz);
		}
		else
		{
			SafeTEWriteFloat("m_vStart[0]", sx);
			SafeTEWriteFloat("m_vStart[1]", sy);
			SafeTEWriteFloat("m_vStart[2]", sz);
		}
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vAngles", v1);
		SafeTEWriteVec("m_vNormal", v2);
		SafeTEWriteNum("m_fFlags", dp.ReadCell());
		SafeTEWriteFloat("m_flMagnitude", dp.ReadFloat());
		SafeTEWriteFloat("m_flScale", dp.ReadFloat());
		SafeTEWriteNum("m_nAttachmentIndex", dp.ReadCell());
		SafeTEWriteNum("m_nSurfaceProp", dp.ReadCell());
		SafeTEWriteNum("m_iEffectName", dp.ReadCell());
		SafeTEWriteNum("m_nMaterial", dp.ReadCell());
		SafeTEWriteNum("m_nDamageType", dp.ReadCell());
		SafeTEWriteNum("m_nHitBox", dp.ReadCell());
		SafeTEWriteNum("entindex", dp.ReadCell());
		SafeTEWriteNum("m_nColor", dp.ReadCell());
		SafeTEWriteFloat("m_flRadius", dp.ReadFloat());
		SafeTEWriteNum("m_bCustomColors", dp.ReadCell());
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_CustomColors.m_vecColor1", v1);
		SafeTEWriteVec("m_CustomColors.m_vecColor2", v2);
		SafeTEWriteNum("m_bControlPoint1", dp.ReadCell());
		SafeTEWriteNum("m_ControlPoint1.m_eParticleAttachment", dp.ReadCell());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[2]", dp.ReadFloat());
	}
	else if (StrEqual(te_name, "TFParticleEffect"))
	{
		SafeTEWriteFloat("m_vecOrigin[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecOrigin[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecOrigin[2]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecStart[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecStart[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_vecStart[2]", dp.ReadFloat());
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecAngles", v1);
		SafeTEWriteNum("m_iParticleSystemIndex", dp.ReadCell());
		SafeTEWriteNum("entindex", dp.ReadCell());
		SafeTEWriteNum("m_iAttachType", dp.ReadCell());
		SafeTEWriteNum("m_iAttachmentPointIndex", dp.ReadCell());
		SafeTEWriteNum("m_bResetParticles", dp.ReadCell());
		SafeTEWriteNum("m_bCustomColors", dp.ReadCell());
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecColor1", v1);
		SafeTEWriteVec("m_vecColor2", v2);
		SafeTEWriteNum("m_bControlPoint1", dp.ReadCell());
		SafeTEWriteNum("m_ControlPoint1.m_eParticleAttachment", dp.ReadCell());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_ControlPoint1.m_vecOffset[2]", dp.ReadFloat());
	}
	else if (StrEqual(te_name, "World Decal"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteNum("m_nIndex", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Entity Decal"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecStart", v2);
		SafeTEWriteNum("m_nEntity", dp.ReadCell());
		SafeTEWriteNum("m_nHitbox", dp.ReadCell());
		SafeTEWriteNum("m_nIndex", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Energy Splash"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecPos", v1);
		SafeTEWriteVec("m_vecDir", v2);
		SafeTEWriteNum("m_bExplosive", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Metal Sparks") || StrEqual(te_name, "Armor Ricochet"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecPos", v1);
		SafeTEWriteVec("m_vecDir", v2);
	}
	else if (StrEqual(te_name, "Dust"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin[0]", v1);
		SafeTEWriteVec("m_vecDirection", v2);
		SafeTEWriteFloat("m_flSize", dp.ReadFloat());
		SafeTEWriteFloat("m_flSpeed", dp.ReadFloat());
	}
	else if (StrEqual(te_name, "physicsprop"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecVelocity", v2);
		SafeTEWriteFloat("m_angRotation[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_angRotation[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_angRotation[2]", dp.ReadFloat());
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nFlags", dp.ReadCell());
		SafeTEWriteNum("m_nSkin", dp.ReadCell());
		SafeTEWriteNum("m_nEffects", dp.ReadCell());
	}
	else if (StrEqual(te_name, "breakmodel"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteVec("m_vecSize", v2);
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecVelocity", v1);
		SafeTEWriteFloat("m_angRotation[0]", dp.ReadFloat());
		SafeTEWriteFloat("m_angRotation[1]", dp.ReadFloat());
		SafeTEWriteFloat("m_angRotation[2]", dp.ReadFloat());
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nRandomization", dp.ReadCell());
		SafeTEWriteNum("m_nCount", dp.ReadCell());
		SafeTEWriteFloat("m_fTime", dp.ReadFloat());
		SafeTEWriteNum("m_nFlags", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Sparks"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecOrigin[0]", v1);
		SafeTEWriteVec("m_vecDir", v2);
		SafeTEWriteNum("m_nMagnitude", dp.ReadCell());
		SafeTEWriteNum("m_nTrailLength", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Dynamic Light"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("exponent", dp.ReadCell());
		SafeTEWriteFloat("m_fRadius", dp.ReadFloat());
		SafeTEWriteFloat("m_fTime", dp.ReadFloat());
		SafeTEWriteFloat("m_fDecay", dp.ReadFloat());
	}
	else if (StrEqual(te_name, "BeamPoints"))
	{
		UnpackVec(dp, v1);
		UnpackVec(dp, v2);
		SafeTEWriteVec("m_vecStartPoint", v1);
		SafeTEWriteVec("m_vecEndPoint", v2);
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nHaloIndex", dp.ReadCell());
		SafeTEWriteNum("m_nStartFrame", dp.ReadCell());
		SafeTEWriteNum("m_nFrameRate", dp.ReadCell());
		SafeTEWriteFloat("m_fLife", dp.ReadFloat());
		SafeTEWriteFloat("m_fWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fEndWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fAmplitude", dp.ReadFloat());
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
		SafeTEWriteNum("m_nSpeed", dp.ReadCell());
		SafeTEWriteNum("m_nFadeLength", dp.ReadCell());
		SafeTEWriteNum("m_nFlags", dp.ReadCell());
	}
	else if (StrEqual(te_name, "BeamRingPoint"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecCenter", v1);
		SafeTEWriteFloat("m_flStartRadius", dp.ReadFloat());
		SafeTEWriteFloat("m_flEndRadius", dp.ReadFloat());
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nHaloIndex", dp.ReadCell());
		SafeTEWriteNum("m_nStartFrame", dp.ReadCell());
		SafeTEWriteNum("m_nFrameRate", dp.ReadCell());
		SafeTEWriteFloat("m_fLife", dp.ReadFloat());
		SafeTEWriteFloat("m_fWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fEndWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fAmplitude", dp.ReadFloat());
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
		SafeTEWriteNum("m_nSpeed", dp.ReadCell());
		SafeTEWriteNum("m_nFadeLength", dp.ReadCell());
		SafeTEWriteNum("m_nFlags", dp.ReadCell());
	}
	else if (StrEqual(te_name, "BeamEnts") || StrEqual(te_name, "BeamLaser"))
	{
		SafeTEWriteNum("m_nStartEntity", dp.ReadCell());
		SafeTEWriteNum("m_nEndEntity", dp.ReadCell());
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nHaloIndex", dp.ReadCell());
		SafeTEWriteNum("m_nStartFrame", dp.ReadCell());
		SafeTEWriteNum("m_nFrameRate", dp.ReadCell());
		SafeTEWriteFloat("m_fLife", dp.ReadFloat());
		SafeTEWriteFloat("m_fWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fEndWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fAmplitude", dp.ReadFloat());
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
		SafeTEWriteNum("m_nSpeed", dp.ReadCell());
		SafeTEWriteNum("m_nFadeLength", dp.ReadCell());
		SafeTEWriteNum("m_nFlags", dp.ReadCell());
	}
	else if (StrEqual(te_name, "BeamFollow"))
	{
		SafeTEWriteNum("m_iEntIndex", dp.ReadCell());
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteNum("m_nHaloIndex", dp.ReadCell());
		SafeTEWriteNum("m_nStartFrame", dp.ReadCell());
		SafeTEWriteNum("m_nFrameRate", dp.ReadCell());
		SafeTEWriteFloat("m_fLife", dp.ReadFloat());
		SafeTEWriteFloat("m_fWidth", dp.ReadFloat());
		SafeTEWriteFloat("m_fEndWidth", dp.ReadFloat());
		SafeTEWriteNum("m_nFadeLength", dp.ReadCell());
		SafeTEWriteNum("r", dp.ReadCell());
		SafeTEWriteNum("g", dp.ReadCell());
		SafeTEWriteNum("b", dp.ReadCell());
		SafeTEWriteNum("a", dp.ReadCell());
	}
	else if (StrEqual(te_name, "GlowSprite"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteFloat("m_fScale", dp.ReadFloat());
		SafeTEWriteFloat("m_fLife", dp.ReadFloat());
		SafeTEWriteNum("m_nBrightness", dp.ReadCell());
	}
	else if (StrEqual(te_name, "Smoke"))
	{
		UnpackVec(dp, v1);
		SafeTEWriteVec("m_vecOrigin", v1);
		SafeTEWriteNum("m_nModelIndex", dp.ReadCell());
		SafeTEWriteFloat("m_fScale", dp.ReadFloat());
		SafeTEWriteNum("m_nFrameRate", dp.ReadCell());
	}

	TE_Send(targets, outCount, delay);
	g_bRebroadcastingTE = false;
	delete dp;
}

// =========================================================================
// Microphone Voice Chat Isolation (SetListenOverride — respects admin mutes)
// =========================================================================

public void OnVoiceCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RefreshAllVoiceIsolation();
}

void UpdateVoicePair(int listener, int speaker)
{
	if (listener == speaker || !IsClientInGame(listener) || !IsClientInGame(speaker) || IsFakeClient(listener) || IsFakeClient(speaker))
		return;

	bool shouldMute = (g_cvVoiceIsolation.BoolValue
		&& g_bAnyNonDefaultDim
		&& !g_bGlobalVoice[listener]
		&& g_iPlayerDim[listener] != g_iPlayerDim[speaker]);

	if (shouldMute)
	{
		if (!g_bDimVoiceMuted[listener][speaker])
		{
			SetListenOverride(listener, speaker, Listen_No);
			g_bDimVoiceMuted[listener][speaker] = true;
		}
	}
	else if (g_bDimVoiceMuted[listener][speaker])
	{
		SetListenOverride(listener, speaker, Listen_Default);
		g_bDimVoiceMuted[listener][speaker] = false;
	}
}

void RefreshVoiceIsolationForClient(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsClientInGame(i) || IsFakeClient(i))
			continue;
		UpdateVoicePair(client, i);
		UpdateVoicePair(i, client);
	}
}

void RefreshAllVoiceIsolation()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		for (int j = 1; j <= MaxClients; j++)
		{
			if (i == j || !IsClientInGame(j) || IsFakeClient(j))
				continue;
			UpdateVoicePair(i, j);
		}
	}
}

void ClearAllDimensionVoiceMutes()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		for (int j = 1; j <= MaxClients; j++)
		{
			if (i != j && g_bDimVoiceMuted[i][j] && IsClientInGame(j) && !IsFakeClient(j))
			{
				SetListenOverride(i, j, Listen_Default);
				g_bDimVoiceMuted[i][j] = false;
			}
		}
	}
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
		if (IsClientInGame(i) && (g_iPlayerDim[i] != 1 || g_iPeekDim[i] > 0))
		{
			g_bAnyNonDefaultDim = true;
			return;
		}
	}
	// Keep dimension isolation active whenever props/entities exist in non-Hub dimensions (e.g. Dim 2 or Private Dim),
	// so returning to Dim 1 never makes your Dim 2 / Private Dim props leak into Main Hub!
	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (g_iEntityDim[e] > 1)
		{
			g_bAnyNonDefaultDim = true;
			return;
		}
	}
}

int GetClientViewDim(int client)
{
	if (client <= 0 || client > MaxClients)
		return 1;
	return (g_iPeekDim[client] > 0) ? g_iPeekDim[client] : g_iPlayerDim[client];
}

int GetDimRuleSlot(int dim)
{
	if (dim >= 1 && dim <= MAX_PUBLIC_DIMS)
		return dim;
	if (dim > PRIVATE_DIM_BASE && dim <= PRIVATE_DIM_BASE + MAXPLAYERS)
		return MAX_PUBLIC_DIMS + (dim - PRIVATE_DIM_BASE);
	return 0;
}

void ResetDimRuleSlot(int slot)
{
	if (slot < 0 || slot >= MAX_DIM_RULE_SLOTS)
		return;
	g_DimRules[slot].pvpDisabled = false;
	g_DimRules[slot].gravityPreset = 0;
	g_DimRules[slot].locked = false;
}

void ResetAllDimRulesAndRifts()
{
	for (int s = 0; s < MAX_DIM_RULE_SLOTS; s++)
		ResetDimRuleSlot(s);

	for (int r = 0; r < MAX_DIM_RIFTS; r++)
	{
		g_DimRifts[r].active = false;
		g_DimRifts[r].ownerUserId = 0;
		g_DimRifts[r].srcDim = 0;
		g_DimRifts[r].destDim = 0;
		g_DimRifts[r].expiresAt = 0.0;
		g_DimRifts[r].permanent = false;
	}
	g_iActiveRiftCount = 0;
}

bool IsDimPvpDisabled(int dim)
{
	int slot = GetDimRuleSlot(dim);
	return (slot > 0 && g_DimRules[slot].pvpDisabled);
}

bool IsDimLocked(int dim)
{
	int slot = GetDimRuleSlot(dim);
	return (slot > 0 && g_DimRules[slot].locked);
}

float GetDimGravityMult(int dim)
{
	int slot = GetDimRuleSlot(dim);
	if (slot <= 0)
		return 1.0;
	int preset = g_DimRules[slot].gravityPreset;
	if (preset < 0 || preset >= sizeof(g_fGravMults))
		return 1.0;
	return g_fGravMults[preset];
}

void ApplyDimensionGravity(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	float mult = AreDimensionsAllowed() ? GetDimGravityMult(g_iPlayerDim[client]) : 1.0;
	SetEntityGravity(client, mult);
}

void ApplyDimensionGravityToAllInDim(int dim)
{
	float mult = GetDimGravityMult(dim);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_iPlayerDim[i] == dim)
			SetEntityGravity(i, mult);
	}
}

bool CanManageDimSettings(int client, int dim)
{
	if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		return true;
	return (dim > PRIVATE_DIM_BASE && dim == PRIVATE_DIM_BASE + client);
}

void ClearRiftsOwnedByClient(int client, int privDim)
{
	int uid = GetClientUserId(client);
	int count = 0;
	for (int r = 0; r < MAX_DIM_RIFTS; r++)
	{
		if (!g_DimRifts[r].active)
			continue;
		if (g_DimRifts[r].ownerUserId == uid || g_DimRifts[r].srcDim == privDim || g_DimRifts[r].destDim == privDim)
		{
			g_DimRifts[r].active = false;
			continue;
		}
		count++;
	}
	g_iActiveRiftCount = count;
}

void FireDimChangedForward(int client, int oldDim, int newDim)
{
	if (g_hFwdClientDimChanged == null || oldDim == newDim)
		return;

	Call_StartForward(g_hFwdClientDimChanged);
	Call_PushCell(client);
	Call_PushCell(oldDim);
	Call_PushCell(newDim);
	Call_Finish();
}

void ResetAllClientsToMainHub()
{
	ResetAllDimRulesAndRifts();
	for (int i = 1; i <= MaxClients; i++)
	{
		SyncNativePeekDim(i, 0);
		if (IsClientInGame(i))
			SetEntityGravity(i, 1.0);
		if (g_iPlayerDim[i] != 1)
		{
			int oldDim = g_iPlayerDim[i];
			SyncNativeClientDim(i, 1);
			if (IsClientInGame(i))
			{
				SyncClientEquipmentDimension(i, 1);
				PrintToChat(i, "%s Dimensions disabled for this gamemode — returned to Main Hub.", DIM_TAG);
				FireDimChangedForward(i, oldDim, 1);
			}
		}
	}
	g_bAnyNonDefaultDim = false;
	RefreshAllVoiceIsolation();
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

	int oldDim = g_iPlayerDim[client];
	SyncNativeClientDim(client, newDim);
	if (g_iPeekDim[client] > 0)
		SyncNativePeekDim(client, 0);
	SyncClientEquipmentDimension(client, newDim);
	ApplyDimensionGravity(client);
	RecalcNonDefaultDimFlag();
	RefreshVoiceIsolationForClient(client);
	FireDimChangedForward(client, oldDim, newDim);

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
	if (g_hHudSync == null)
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		if (g_iPeekDim[i] > 0)
		{
			char peekLabel[64];
			GetDimensionLabel(g_iPeekDim[i], peekLabel, sizeof(peekLabel));
			SetHudTextParams(0.02, 0.08, 1.2, 255, 200, 75, 255, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(i, g_hHudSync, "GHOST PEEK: %s\n(!dim peek off)", peekLabel);
			continue;
		}

		int dim = g_iPlayerDim[i];
		int slot = GetDimRuleSlot(dim);
		bool hasCustomRule = (slot > 0 && (g_DimRules[slot].pvpDisabled || g_DimRules[slot].gravityPreset != 0));
		if (dim == 1 && !hasCustomRule)
			continue;

		char label[64], ruleLine[96];
		GetDimensionLabel(dim, label, sizeof(label));
		ruleLine[0] = '\0';
		if (hasCustomRule)
		{
			if (g_DimRules[slot].pvpDisabled && g_DimRules[slot].gravityPreset != 0)
				FormatEx(ruleLine, sizeof(ruleLine), "\nPeaceful • %s", g_sGravNames[g_DimRules[slot].gravityPreset]);
			else if (g_DimRules[slot].pvpDisabled)
				strcopy(ruleLine, sizeof(ruleLine), "\nPeaceful (No PvP)");
			else
				FormatEx(ruleLine, sizeof(ruleLine), "\nGravity: %s", g_sGravNames[g_DimRules[slot].gravityPreset]);
		}

		SetHudTextParams(0.02, 0.08, 1.2, 185, 130, 255, 255, 0, 0.0, 0.0, 0.0);
		ShowSyncHudText(i, g_hHudSync, "%s%s\n(!dim to switch)", label, ruleLine);
	}

	return Plugin_Continue;
}

public Action Timer_RiftTick(Handle timer)
{
	if (g_iActiveRiftCount <= 0 || !AreDimensionsAllowed())
		return Plugin_Continue;

	float now = GetGameTime();
	int activeCount = 0;

	for (int r = 0; r < MAX_DIM_RIFTS; r++)
	{
		if (!g_DimRifts[r].active)
			continue;

		if (!g_DimRifts[r].permanent && now >= g_DimRifts[r].expiresAt)
		{
			g_DimRifts[r].active = false;
			continue;
		}
		activeCount++;

		int srcDim = g_DimRifts[r].srcDim;
		int destDim = g_DimRifts[r].destDim;
		float pos[3];
		pos = g_DimRifts[r].pos;

		// Build recipient list (viewers of srcDim, including Admin Ghost Peek)
		int viewers[MAXPLAYERS + 1];
		int vCount = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && GetClientViewDim(i) == srcDim)
				viewers[vCount++] = i;
		}

		// 0-edict tall 3D swirling purple/cyan TempEnt Rift Portal gateway!
		if (vCount > 0 && g_iRiftBeamSprite > 0)
		{
			float baseRing[3], midRing[3], topRing[3];
			baseRing = pos; baseRing[2] += 8.0;
			midRing  = pos; midRing[2]  += 42.0;
			topRing  = pos; topRing[2]  += 76.0;

			int colPurple[4] = { 175, 65, 255, 245 };
			int colCyan[4]   = { 65, 235, 255, 235 };

			// Stacked expanding/contracting portal rings (floor, waist, crown)
			TE_SetupBeamRingPoint(baseRing, 18.0, 64.0, g_iRiftBeamSprite, g_iRiftHaloSprite, 0, 15, 0.28, 3.5, 2.0, colPurple, 14, FBEAM_FADEOUT);
			TE_Send(viewers, vCount);

			TE_SetupBeamRingPoint(midRing, 58.0, 16.0, g_iRiftBeamSprite, g_iRiftHaloSprite, 0, 15, 0.28, 3.0, 1.5, colCyan, 18, FBEAM_FADEOUT);
			TE_Send(viewers, vCount);

			TE_SetupBeamRingPoint(topRing, 16.0, 56.0, g_iRiftBeamSprite, g_iRiftHaloSprite, 0, 15, 0.28, 2.8, 2.0, colPurple, 14, FBEAM_FADEOUT);
			TE_Send(viewers, vCount);

			// 4 rotating twisted vertical energy arcs forming a 3D portal vortex cylinder
			float phase = now * 3.2;
			for (int k = 0; k < 4; k++)
			{
				float a0 = phase + float(k) * 1.5707963;
				float a1 = a0 + 0.65;
				float pBot[3], pTop[3];
				pBot[0] = pos[0] + Cosine(a0) * 34.0;
				pBot[1] = pos[1] + Sine(a0)   * 34.0;
				pBot[2] = pos[2] + 4.0;

				pTop[0] = pos[0] + Cosine(a1) * 34.0;
				pTop[1] = pos[1] + Sine(a1)   * 34.0;
				pTop[2] = pos[2] + 84.0;

				int arcCol[4];
				arcCol = (k % 2 == 0) ? colPurple : colCyan;
				TE_SetupBeamPoints(pBot, pTop, g_iRiftBeamSprite, g_iRiftHaloSprite, 0, 15, 0.24, 2.8, 2.2, 0, 3.5, arcCol, 15);
				TE_Send(viewers, vCount);
			}

			TE_Start("Dynamic Light");
			TE_WriteVector("m_vecOrigin", midRing);
			TE_WriteNum("r", 155);
			TE_WriteNum("g", 70);
			TE_WriteNum("b", 255);
			TE_WriteNum("exponent", 5);
			TE_WriteFloat("m_fRadius", 170.0);
			TE_WriteFloat("m_fTime", 0.28);
			TE_WriteFloat("m_fDecay", 200.0);
			TE_Send(viewers, vCount);
		}

		// Warp any alive player in srcDim who walks into the rift
		for (int p = 1; p <= MaxClients; p++)
		{
			if (!IsClientInGame(p) || !IsPlayerAlive(p) || IsFakeClient(p))
				continue;
			if (g_iPlayerDim[p] != srcDim || now < g_fNextRiftWarp[p])
				continue;

			float pPos[3];
			GetClientAbsOrigin(p, pPos);
			if (GetVectorDistance(pPos, pos, true) <= (56.0 * 56.0))
			{
				g_fNextRiftWarp[p] = now + 3.0;
				if (destDim > PRIVATE_DIM_BASE && IsDimLocked(destDim) && destDim != PRIVATE_DIM_BASE + p
					&& !CheckCommandAccess(p, "sm_admin", ADMFLAG_GENERIC, true))
				{
					PrintToChat(p, "%s That private dimension is currently \x07FF5555Locked\x01.", DIM_TAG);
					continue;
				}
				SetClientDimension(p, destDim);
			}
		}
	}

	g_iActiveRiftCount = activeCount;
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
		if (StrEqual(arg1, "bring", false) || StrEqual(arg1, "bringprops", false))
		{
			BringClientPropsToCurrentDimension(client);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "settings", false) || StrEqual(arg1, "rules", false) || StrEqual(arg1, "config", false))
		{
			DisplayDimSettingsMenu(client);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "rift", false) || StrEqual(arg1, "portal", false))
		{
			if (args < 2)
			{
				DisplayRiftMenu(client);
				return Plugin_Handled;
			}
			char arg2[32];
			GetCmdArg(2, arg2, sizeof(arg2));
			if (StrEqual(arg2, "clear", false) || StrEqual(arg2, "off", false) || StrEqual(arg2, "remove", false))
			{
				int uid = GetClientUserId(client);
				int removed = 0, remaining = 0;
				for (int r = 0; r < MAX_DIM_RIFTS; r++)
				{
					if (!g_DimRifts[r].active) continue;
					if (g_DimRifts[r].ownerUserId == uid)
					{
						g_DimRifts[r].active = false;
						removed++;
					}
					else
					{
						remaining++;
					}
				}
				g_iActiveRiftCount = remaining;
				PrintToChat(client, "%s Cleared \x03%d\x01 active Rift Portal(s).", DIM_TAG, removed);
				return Plugin_Handled;
			}
			int destDim = 0;
			if (StrEqual(arg2, "private", false) || StrEqual(arg2, "priv", false))
				destDim = PRIVATE_DIM_BASE + client;
			else if (StrEqual(arg2, "hub", false) || StrEqual(arg2, "main", false))
				destDim = 1;
			else
				destDim = StringToInt(arg2);

			if ((destDim >= 1 && destDim <= MAX_PUBLIC_DIMS) || destDim == PRIVATE_DIM_BASE + client)
				SpawnRiftPortal(client, destDim);
			else
				PrintToChat(client, "%s Usage: \x03!dim rift <1-4 | private | clear>\x01", DIM_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "peek", false) && CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		{
			if (args < 2)
			{
				if (g_iPeekDim[client] > 0)
				{
					SyncNativePeekDim(client, 0);
					RecalcNonDefaultDimFlag();
					PrintToChat(client, "%s Admin Ghost Peek \x07FFAA33disabled\x01.", DIM_TAG);
				}
				else
				{
					PrintToChat(client, "%s Usage: \x03!dim peek <1-4 | player | off>\x01", DIM_TAG);
				}
				return Plugin_Handled;
			}
			char arg2[64];
			GetCmdArg(2, arg2, sizeof(arg2));
			if (StrEqual(arg2, "off", false) || StrEqual(arg2, "stop", false) || StrEqual(arg2, "0", false))
			{
				SyncNativePeekDim(client, 0);
				RecalcNonDefaultDimFlag();
				PrintToChat(client, "%s Admin Ghost Peek \x07FFAA33disabled\x01.", DIM_TAG);
				return Plugin_Handled;
			}
			int peekDim = StringToInt(arg2);
			if (peekDim < 1 || peekDim > MAX_PUBLIC_DIMS)
			{
				int target = FindTarget(client, arg2, true, false);
				if (target > 0)
					peekDim = g_iPlayerDim[target];
				else
					return Plugin_Handled;
			}
			if (peekDim == g_iPlayerDim[client])
			{
				SyncNativePeekDim(client, 0);
				RecalcNonDefaultDimFlag();
				PrintToChat(client, "%s You are already inside that dimension — Ghost Peek cleared.", DIM_TAG);
				return Plugin_Handled;
			}
			SyncNativePeekDim(client, peekDim);
			RecalcNonDefaultDimFlag();
			char pLabel[64];
			GetDimensionLabel(peekDim, pLabel, sizeof(pLabel));
			PrintToChat(client, "%s \x07FFD700Ghost Peeking\x01 \x07AA66FF%s\x01 (invisible & silent to them). Type \x03!dim peek off\x01 to exit.", DIM_TAG, pLabel);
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
		if (StrEqual(arg1, "debug", false) && CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		{
			int target = GetClientAimTarget(client, false);
			if (target > MaxClients && target < 2048 && IsValidEntity(target))
			{
				char cls[64];
				GetEntityClassname(target, cls, sizeof(cls));
				int owner = ResolvePropOwner(target);
				int eFlags = IsValidEdict(target) ? GetEdictFlags(target) : -1;
				PrintToChat(client, "%s Ent #%d (%s) | entDim=%d | yourDim=%d | owner=%d | hooked=%d | nonDef=%d | flags=0x%X",
					DIM_TAG, target, cls, g_iEntityDim[target], g_iPlayerDim[client], owner, g_bEntityDimHooked[target] ? 1 : 0, g_bAnyNonDefaultDim ? 1 : 0, eFlags);
			}
			else
			{
				PrintToChat(client, "%s yourDim=%d | nonDef=%d (aim at a prop and run !dim debug)", DIM_TAG, g_iPlayerDim[client], g_bAnyNonDefaultDim ? 1 : 0);
			}
			return Plugin_Handled;
		}
		if (StrEqual(arg1, "voice", false))
		{
			if (args >= 2)
			{
				char arg2[16];
				GetCmdArg(2, arg2, sizeof(arg2));
				if (StrEqual(arg2, "global", false) || StrEqual(arg2, "all", false) || StrEqual(arg2, "on", false))
					g_bGlobalVoice[client] = true;
				else if (StrEqual(arg2, "local", false) || StrEqual(arg2, "dim", false) || StrEqual(arg2, "off", false))
					g_bGlobalVoice[client] = false;
				else
					g_bGlobalVoice[client] = !g_bGlobalVoice[client];
			}
			else
			{
				g_bGlobalVoice[client] = !g_bGlobalVoice[client];
			}
			RefreshVoiceIsolationForClient(client);
			PrintToChat(client, "%s Voice chat mode set to \x07AA66FF%s\x01.", DIM_TAG, g_bGlobalVoice[client] ? "Global (hear all dimensions)" : "Dimension Only (isolated)");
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

	if (CanManageDimSettings(client, g_iPlayerDim[client]))
		menu.AddItem("settings", "Dimension Settings (PvP / Gravity / Lock / Wipe)");
	menu.AddItem("rift", "Open Cross-Dimension Rift Portal...");
	menu.AddItem("bring", "Bring My Props to This Dimension");
	menu.AddItem("invite", "Invite a Player to My Dimension...");
	if (g_iPendingInviteDim[client] > 0 && GetGameTime() <= g_fPendingInviteExpires[client])
		menu.AddItem("accept", "Accept Pending Dimension Invite!");

	FormatEx(line, sizeof(line), "Voice Chat: %s", g_bGlobalVoice[client] ? "Global (All Dims)" : "Dimension Only");
	menu.AddItem("voice", line);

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
		else if (StrEqual(info, "settings"))
			DisplayDimSettingsMenu(client);
		else if (StrEqual(info, "rift"))
			DisplayRiftMenu(client);
		else if (StrEqual(info, "bring"))
		{
			BringClientPropsToCurrentDimension(client);
			DisplayDimensionMenu(client);
		}
		else if (StrEqual(info, "invite"))
			DisplayInviteMenu(client);
		else if (StrEqual(info, "accept"))
			AcceptDimensionInvite(client);
		else if (StrEqual(info, "voice"))
		{
			g_bGlobalVoice[client] = !g_bGlobalVoice[client];
			RefreshVoiceIsolationForClient(client);
			PrintToChat(client, "%s Voice chat mode set to \x07AA66FF%s\x01.", DIM_TAG, g_bGlobalVoice[client] ? "Global (hear all dimensions)" : "Dimension Only (isolated)");
			DisplayDimensionMenu(client);
		}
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
	if (targetDim > PRIVATE_DIM_BASE && IsDimLocked(targetDim) && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s That private dimension is currently \x07FF5555Locked\x01.", DIM_TAG);
		return;
	}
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

void BringClientPropsToCurrentDimension(int client)
{
	int targetDim = g_iPlayerDim[client];
	int moved = 0;

	// Pass 1: move all directly-owned props/vehicles/buildings/doors into client's current dimension
	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (!IsValidEntity(e) || g_bEntityIsOwnedEquip[e] || g_bEntityIsProj[e])
			continue;

		int owner = ResolvePropOwner(e);
		if (owner == client)
		{
			if (g_iEntityDim[e] != targetDim)
			{
				TagAndHookPropDimension(e, targetDim);
				moved++;
			}
		}
	}

	// Pass 2: bring child visual/light/glow entities parented or targeted to the moved props
	if (moved > 0)
	{
		for (int e = MaxClients + 1; e < 2048; e++)
		{
			if (!IsValidEntity(e) || g_bEntityIsOwnedEquip[e] || g_bEntityIsProj[e] || g_iEntityDim[e] == targetDim)
				continue;

			int parent = HasEntProp(e, Prop_Data, "m_hMoveParent") ? GetEntPropEnt(e, Prop_Data, "m_hMoveParent") : -1;
			int target = HasEntProp(e, Prop_Send, "m_hTarget") ? GetEntPropEnt(e, Prop_Send, "m_hTarget") : -1;
			if ((parent > MaxClients && parent < 2048 && g_iEntityDim[parent] == targetDim && ResolvePropOwner(parent) == client)
				|| (target > MaxClients && target < 2048 && g_iEntityDim[target] == targetDim && ResolvePropOwner(target) == client))
			{
				TagAndHookPropDimension(e, targetDim);
			}
		}
	}

	RecalcNonDefaultDimFlag();

	char label[64];
	GetDimensionLabel(targetDim, label, sizeof(label));
	if (moved > 0)
		PrintToChat(client, "%s Brought \x03%d\x01 of your prop(s) into \x07AA66FF%s\x01!", DIM_TAG, moved, label);
	else
		PrintToChat(client, "%s All of your props are already in \x07AA66FF%s\x01 (or you have none spawned).", DIM_TAG, label);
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

// =========================================================================
// Dimensions 2.0: Pocket Universe Settings, Wipe, Kick & Physical Rift Portals
// =========================================================================

void DisplayDimSettingsMenu(int client)
{
	int dim = g_iPlayerDim[client];
	if (!CanManageDimSettings(client, dim))
	{
		PrintToChat(client, "%s Only Admins can edit Public Dimension settings. Type \x03!dim private\x01 to customize your own Private Dimension!", DIM_TAG);
		return;
	}

	int slot = GetDimRuleSlot(dim);
	if (slot <= 0)
		return;

	char label[64], line[96];
	GetDimensionLabel(dim, label, sizeof(label));

	Menu menu = new Menu(Handler_DimSettingsMenu);
	menu.SetTitle("Pocket Universe Settings\n%s", label);
	menu.ExitBackButton = true;

	FormatEx(line, sizeof(line), "PvP Mode: %s", g_DimRules[slot].pvpDisabled ? "Peaceful (No PvP)" : "Enabled");
	menu.AddItem("pvp", line);

	FormatEx(line, sizeof(line), "Gravity: %s", g_sGravNames[g_DimRules[slot].gravityPreset]);
	menu.AddItem("grav", line);

	menu.AddItem("weather", "Atmosphere / Weather (!weather)...");

	if (dim > PRIVATE_DIM_BASE)
	{
		FormatEx(line, sizeof(line), "Private Access: %s", g_DimRules[slot].locked ? "Locked" : "Invite Only");
		menu.AddItem("lock", line);
		menu.AddItem("kick", "Kick a Guest...");
		menu.AddItem("wipe", "Wipe All Props in This Dimension...");
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_DimSettingsMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		DisplayDimensionMenu(client);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client) || !AreDimensionsAllowed())
			return 0;

		int dim = g_iPlayerDim[client];
		if (!CanManageDimSettings(client, dim))
			return 0;

		int slot = GetDimRuleSlot(dim);
		if (slot <= 0)
			return 0;

		char info[16];
		menu.GetItem(item, info, sizeof(info));

		if (StrEqual(info, "pvp"))
		{
			g_DimRules[slot].pvpDisabled = !g_DimRules[slot].pvpDisabled;
			char label[64];
			GetDimensionLabel(dim, label, sizeof(label));
			for (int i = 1; i <= MaxClients; i++)
			{
				if (IsClientInGame(i) && g_iPlayerDim[i] == dim)
					PrintToChat(i, "%s \x07AA66FF%s\x01 PvP is now \x03%s\x01.", DIM_TAG, label, g_DimRules[slot].pvpDisabled ? "Peaceful (No PvP)" : "Enabled");
			}
			DisplayDimSettingsMenu(client);
		}
		else if (StrEqual(info, "grav"))
		{
			g_DimRules[slot].gravityPreset = (g_DimRules[slot].gravityPreset + 1) % sizeof(g_fGravMults);
			ApplyDimensionGravityToAllInDim(dim);
			for (int i = 1; i <= MaxClients; i++)
			{
				if (IsClientInGame(i) && g_iPlayerDim[i] == dim)
					PrintToChat(i, "%s Dimension gravity set to \x07AA66FF%s\x01.", DIM_TAG, g_sGravNames[g_DimRules[slot].gravityPreset]);
			}
			DisplayDimSettingsMenu(client);
		}
		else if (StrEqual(info, "weather"))
		{
			FakeClientCommand(client, "sm_weather dim");
		}
		else if (StrEqual(info, "lock") && dim > PRIVATE_DIM_BASE)
		{
			g_DimRules[slot].locked = !g_DimRules[slot].locked;
			PrintToChat(client, "%s Private dimension access is now \x03%s\x01.", DIM_TAG, g_DimRules[slot].locked ? "Locked" : "Invite Only");
			DisplayDimSettingsMenu(client);
		}
		else if (StrEqual(info, "kick") && dim > PRIVATE_DIM_BASE)
		{
			DisplayKickGuestMenu(client);
		}
		else if (StrEqual(info, "wipe") && dim > PRIVATE_DIM_BASE)
		{
			DisplayWipeConfirmMenu(client);
		}
	}
	return 0;
}

void DisplayKickGuestMenu(int client)
{
	int myPriv = PRIVATE_DIM_BASE + client;
	Menu menu = new Menu(Handler_KickGuestMenu);
	menu.SetTitle("Kick Guest from Your Private Dimension:");
	menu.ExitBackButton = true;

	int added = 0;
	char uidStr[12], name[64];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (g_iPlayerDim[i] != myPriv)
			continue;

		IntToString(GetClientUserId(i), uidStr, sizeof(uidStr));
		GetClientName(i, name, sizeof(name));
		menu.AddItem(uidStr, name);
		added++;
	}
	if (added == 0)
		menu.AddItem("", "(No guests currently in your dimension)", ITEMDRAW_DISABLED);

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_KickGuestMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		DisplayDimSettingsMenu(client);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		char uidStr[12];
		menu.GetItem(item, uidStr, sizeof(uidStr));
		int target = GetClientOfUserId(StringToInt(uidStr));
		if (target > 0 && IsClientInGame(target))
			KickFromPrivateDimension(client, target);
		DisplayDimSettingsMenu(client);
	}
	return 0;
}

void DisplayWipeConfirmMenu(int client)
{
	Menu menu = new Menu(Handler_WipeConfirmMenu);
	menu.SetTitle("Wipe ALL props inside this Private Dimension?\nThis cannot be undone!");
	menu.AddItem("no", "Cancel — Keep My Props");
	menu.AddItem("yes", "YES — Delete All Props in This Dimension");
	menu.Display(client, 15);
}

public int Handler_WipeConfirmMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		if (StrEqual(info, "yes"))
		{
			int dim = g_iPlayerDim[client];
			if (dim > PRIVATE_DIM_BASE && CanManageDimSettings(client, dim))
			{
				int wiped = 0;
				for (int e = MaxClients + 1; e < 2048; e++)
				{
					if (g_iEntityDim[e] != dim || g_bEntityIsOwnedEquip[e] || !IsValidEntity(e))
						continue;
					int owner = ResolvePropOwner(e);
					if (owner > 0)
					{
						SyncNativeEntityDim(e, 0);
						AcceptEntityInput(e, "Kill");
						wiped++;
					}
				}
				RecalcNonDefaultDimFlag();
				PrintToChat(client, "%s Wiped \x03%d\x01 prop(s) from your Private Dimension.", DIM_TAG, wiped);
			}
		}
		DisplayDimSettingsMenu(client);
	}
	return 0;
}

void DisplayRiftMenu(int client)
{
	Menu menu = new Menu(Handler_RiftMenu);
	menu.SetTitle("Open 0-Edict Rift Portal\nWalk through to warp dimensions:");
	menu.ExitBackButton = true;

	char key[16], line[96];
	for (int d = 1; d <= MAX_PUBLIC_DIMS; d++)
	{
		if (d == g_iPlayerDim[client])
			continue;
		IntToString(d, key, sizeof(key));
		FormatEx(line, sizeof(line), "Rift -> Dim %d (%s)", d, g_sPublicDimNames[d]);
		menu.AddItem(key, line);
	}
	if (g_iPlayerDim[client] != PRIVATE_DIM_BASE + client)
		menu.AddItem("private", "Rift -> My Private Dimension");
	menu.AddItem("clear", "Close My Active Rift Portal(s)");

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_RiftMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		DisplayDimensionMenu(client);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client) || !AreDimensionsAllowed())
			return 0;

		char info[16];
		menu.GetItem(item, info, sizeof(info));
		if (StrEqual(info, "clear"))
		{
			FakeClientCommand(client, "sm_dim rift clear");
		}
		else if (StrEqual(info, "private"))
		{
			SpawnRiftPortal(client, PRIVATE_DIM_BASE + client);
		}
		else
		{
			int dest = StringToInt(info);
			if (dest >= 1 && dest <= MAX_PUBLIC_DIMS)
				SpawnRiftPortal(client, dest);
		}
	}
	return 0;
}

void SpawnRiftPortal(int client, int destDim)
{
	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to open a Rift Portal.", DIM_TAG);
		return;
	}

	int srcDim = g_iPlayerDim[client];
	if (destDim == srcDim)
	{
		PrintToChat(client, "%s You are already in that dimension!", DIM_TAG);
		return;
	}

	// Place rift ~110 HU in front of the player (clamped by wall trace so it never spawns inside walls)
	float eyePos[3], eyeAng[3], fwd[3], targetPos[3], groundPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	eyeAng[0] = 0.0;
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	targetPos[0] = eyePos[0] + fwd[0] * 110.0;
	targetPos[1] = eyePos[1] + fwd[1] * 110.0;
	targetPos[2] = eyePos[2] - 24.0;

	Handle tr = TR_TraceRayFilterEx(eyePos, targetPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
	if (TR_DidHit(tr))
	{
		TR_GetEndPosition(targetPos, tr);
		targetPos[0] -= fwd[0] * 24.0;
		targetPos[1] -= fwd[1] * 24.0;
	}
	delete tr;

	// Drop onto floor smoothly
	groundPos = targetPos;
	groundPos[2] -= 128.0;
	Handle trDown = TR_TraceRayFilterEx(targetPos, groundPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
	if (TR_DidHit(trDown))
		TR_GetEndPosition(targetPos, trDown);
	delete trDown;

	// Replace this player's existing rift (non-admins get 1 active rift; admins can place multiple)
	int uid = GetClientUserId(client);
	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	int slot = -1;
	if (!isAdmin)
	{
		for (int r = 0; r < MAX_DIM_RIFTS; r++)
		{
			if (g_DimRifts[r].active && g_DimRifts[r].ownerUserId == uid)
			{
				slot = r;
				break;
			}
		}
	}
	if (slot == -1)
	{
		for (int r = 0; r < MAX_DIM_RIFTS; r++)
		{
			if (!g_DimRifts[r].active)
			{
				slot = r;
				break;
			}
		}
	}
	if (slot == -1)
	{
		PrintToChat(client, "%s Maximum active Rift Portals (%d) reached on this map.", DIM_TAG, MAX_DIM_RIFTS);
		return;
	}

	g_DimRifts[slot].active = true;
	g_DimRifts[slot].ownerUserId = uid;
	g_DimRifts[slot].srcDim = srcDim;
	g_DimRifts[slot].destDim = destDim;
	g_DimRifts[slot].pos = targetPos;
	g_DimRifts[slot].permanent = isAdmin;
	g_DimRifts[slot].expiresAt = GetGameTime() + RIFT_DURATION;

	int cnt = 0;
	for (int r = 0; r < MAX_DIM_RIFTS; r++)
	{
		if (g_DimRifts[r].active) cnt++;
	}
	g_iActiveRiftCount = cnt;

	EmitSoundToClient(client, WARP_SOUND, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 120);
	char destLabel[64];
	GetDimensionLabel(destDim, destLabel, sizeof(destLabel));
	PrintToChat(client, "%s Opened a swirling \x07AA66FFRift Portal\x01 to \x03%s\x01! Walk into it to warp (\x03!dim rift clear\x01 to close).", DIM_TAG, destLabel);
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}
