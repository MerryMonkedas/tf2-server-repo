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
#define PORTAL_TAG "\x0700CCFF[Portal]\x01"

#define PORTAL_BLUE   0
#define PORTAL_ORANGE 1

#define PORTAL_MODEL_PATH     "models/portals/portal.mdl"
#define PORTALGUN_VM_PATH     "models/weapons/v_portalgun.mdl"
#define PORTALGUN_WM_PATH     "models/weapons/c_models/c_revolver/c_revolver.mdl"

#define WEAPON_SLOT           1
#define EF_BONEMERGE          (1 << 0)
#define EF_NODRAW             (1 << 5)
#define EF_BONEMERGE_FASTCULL (1 << 7)

static const int g_iPortalGunWeaponIndex = 1071;
static const int g_iPortalGunQuality     = 1;
static const int g_iPortalGunLevel       = 98 - 128; // unique from ToolGun (99-128)

#define SND_SHOOT_BLUE   "portalmod_gun/weapons/portalgun/portalgun_shoot_blue1.mp3"
#define SND_SHOOT_ORANGE "portalmod_gun/weapons/portalgun/portalgun_shoot_red1.mp3"
#define SND_OPEN_1       "portalmod_gun/weapons/portalgun/portal_open1.mp3"
#define SND_OPEN_2       "portalmod_gun/weapons/portalgun/portal_open2.mp3"
#define SND_FIZZLE       "portalmod_gun/weapons/portalgun/portal_fizzle2.mp3"
#define SND_INVALID      "portalmod_gun/weapons/portalgun/portal_invalid_surface3.mp3"
#define SND_ENTER_1      "portalmod_gun/player/portal_enter1.mp3"
#define SND_ENTER_2      "portalmod_gun/player/portal_enter2.mp3"
#define SND_EXIT_1       "portalmod_gun/player/portal_exit1.mp3"
#define SND_EXIT_2       "portalmod_gun/player/portal_exit2.mp3"

// Stock TF2 fallback sounds when portalmod files aren't uploaded yet
#define FALLBACK_SHOOT   "weapons/cow_mangler_main_shot.wav"
#define FALLBACK_OPEN    "weapons/teleporter_ready.wav"
#define FALLBACK_FIZZLE  "weapons/teleporter_explode.wav"
#define FALLBACK_INVALID "buttons/button10.wav"
#define FALLBACK_TELE    "weapons/teleporter_send.wav"

static const char g_sPortalDownloads[][] =
{
	"models/portals/portal.mdl",
	"models/portals/portal.vvd",
	"models/portals/portal.dx80.vtx",
	"models/portals/portal.dx90.vtx",
	"models/portals/portal.sw.vtx",
	"materials/models/portals/portal_1.vmt",
	"materials/models/portals/portal_1.vtf",
	"materials/models/portals/portal_2.vmt",
	"materials/models/portals/portal_2.vtf",
	"materials/models/portals/portal_3.vmt",
	"materials/models/portals/portal_3.vtf",
	"materials/models/portals/portal_4.vmt",
	"materials/models/portals/portal_4.vtf",
	"models/weapons/v_portalgun.mdl",
	"models/weapons/v_portalgun.vvd",
	"models/weapons/v_portalgun.dx80.vtx",
	"models/weapons/v_portalgun.dx90.vtx",
	"models/weapons/v_portalgun.sw.vtx",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun.vmt",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun2.vmt",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun2.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_exponent.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_glass.vmt",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_glass.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_lightwarp.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_mask.vtf",
	"materials/models/weapons/v_models/v_portalgun/v_portalgun_normal.vtf",
	"sound/portalmod_gun/player/portal_enter1.mp3",
	"sound/portalmod_gun/player/portal_enter2.mp3",
	"sound/portalmod_gun/player/portal_exit1.mp3",
	"sound/portalmod_gun/player/portal_exit2.mp3",
	"sound/portalmod_gun/weapons/portalgun/portalgun_powerup1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portalgun_shoot_blue1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portalgun_shoot_red1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_ambient_loop1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_close1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_close2.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_fizzle2.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_invalid_surface3.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_open1.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_open2.mp3",
	"sound/portalmod_gun/weapons/portalgun/portal_open3.mp3"
};

enum struct PortalSlot
{
	bool active;
	int propRef;
	float pos[3];
	float normal[3];
	float angles[3];
	int dim;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvMaxRange;

// Asset availability flags
bool g_bHasPortalModel = false;
bool g_bHasPortalSounds = false;
int g_iPortalGunVM = -1;
int g_iPortalGunWM = -1;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// State
PortalSlot g_Portals[MAXPLAYERS + 1][2];
int g_iClientVMRef[MAXPLAYERS + 1];
int g_iPrevButtons[MAXPLAYERS + 1];
float g_fNextShot[MAXPLAYERS + 1];
float g_fEntTeleCD[2049];
float g_fNextRingFX = 0.0;

Handle g_hSdkEquipWearable = null;
Handle g_hPortalHud = null;
Handle g_hTickTimer = null;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Momentum-Preserving Portal Gun",
	author = "Monkedas Server",
	description = "Fire Blue & Orange momentum-preserving portals on walls, floors, and ceilings for players, projectiles, and physics props (!portal)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_GetEntityDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled  = CreateConVar("sm_portalgun_enabled", "1", "Enable Sandbox Portal Gun (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvMaxRange = CreateConVar("sm_portalgun_range", "3200.0", "Maximum portal firing distance in Hammer units", FCVAR_NONE, true, 400.0, true, 10000.0);

	RegConsoleCmd("sm_portal", Command_PortalGun, "Equip/holster the Portal Gun (!portal clear to close portals)");
	RegConsoleCmd("sm_portalgun", Command_PortalGun, "Equip/holster the Portal Gun (!portal clear to close portals)");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_hPortalHud = CreateHudSynchronizer();
	ResetAllState();
	g_hTickTimer = CreateTimer(0.05, Timer_PortalTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllPortals();
	for (int i = 1; i <= MaxClients; i++)
		RemovePortalVM(i);
	delete g_hTickTimer;
	delete g_hPortalHud;
}

public void OnMapStart()
{
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	g_iPortalGunWM = PrecacheModel(PORTALGUN_WM_PATH, true);

	PrecacheSound(FALLBACK_SHOOT, true);
	PrecacheSound(FALLBACK_OPEN, true);
	PrecacheSound(FALLBACK_FIZZLE, true);
	PrecacheSound(FALLBACK_INVALID, true);
	PrecacheSound(FALLBACK_TELE, true);

	// Register custom portalmod downloads & precache if uploaded to server
	g_bHasPortalModel = FileExists(PORTAL_MODEL_PATH, true);
	g_bHasPortalSounds = FileExists("sound/" ... SND_SHOOT_BLUE, true);
	g_iPortalGunVM = -1;

	for (int i = 0; i < sizeof(g_sPortalDownloads); i++)
	{
		if (FileExists(g_sPortalDownloads[i], true))
			AddFileToDownloadsTable(g_sPortalDownloads[i]);
	}

	if (g_bHasPortalModel)
		PrecacheModel(PORTAL_MODEL_PATH, true);
	if (FileExists(PORTALGUN_VM_PATH, true))
		g_iPortalGunVM = PrecacheModel(PORTALGUN_VM_PATH, true);

	if (g_bHasPortalSounds)
	{
		PrecacheSound(SND_SHOOT_BLUE, true);
		PrecacheSound(SND_SHOOT_ORANGE, true);
		PrecacheSound(SND_OPEN_1, true);
		PrecacheSound(SND_OPEN_2, true);
		PrecacheSound(SND_FIZZLE, true);
		PrecacheSound(SND_INVALID, true);
		PrecacheSound(SND_ENTER_1, true);
		PrecacheSound(SND_ENTER_2, true);
		PrecacheSound(SND_EXIT_1, true);
		PrecacheSound(SND_EXIT_2, true);
	}

	ResetAllState();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.05, Timer_PortalTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllPortals();
	g_hTickTimer = null;
}

public void OnClientDisconnect(int client)
{
	ClearClientPortals(client, false);
	RemovePortalVM(client);
	g_iPrevButtons[client] = 0;
	g_fNextShot[client] = 0.0;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!ArePortalsAllowed())
	{
		ClearAllPortals();
		for (int i = 1; i <= MaxClients; i++)
			RemovePortalVM(i);
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllPortals();
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		RemovePortalVM(client);
}

// =========================================================================
// Helpers
// =========================================================================

bool ArePortalsAllowed()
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

bool IsEntInDim(int ent, int dim)
{
	if (!LibraryExists("dimensions") || dim <= 0)
		return true;

	if (ent > 0 && ent <= MaxClients)
		return (Dim_GetClientDimension(ent) == dim);

	if (IsValidEntity(ent))
	{
		int eDim = Dim_GetEntityDimension(ent);
		return (eDim <= 0 || eDim == dim);
	}
	return false;
}

void ResetAllState()
{
	g_fNextRingFX = 0.0;
	for (int e = 0; e < sizeof(g_fEntTeleCD); e++)
		g_fEntTeleCD[e] = 0.0;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iClientVMRef[i] = INVALID_ENT_REFERENCE;
		g_iPrevButtons[i] = 0;
		g_fNextShot[i] = 0.0;
		for (int p = 0; p < 2; p++)
		{
			g_Portals[i][p].active = false;
			g_Portals[i][p].propRef = INVALID_ENT_REFERENCE;
			g_Portals[i][p].dim = 1;
		}
	}
}

void ClearPortalSlot(int owner, int which)
{
	if (!g_Portals[owner][which].active)
		return;

	int prop = EntRefToEntIndex(g_Portals[owner][which].propRef);
	if (prop != INVALID_ENT_REFERENCE && prop > MaxClients && IsValidEntity(prop))
		AcceptEntityInput(prop, "Kill");

	g_Portals[owner][which].active = false;
	g_Portals[owner][which].propRef = INVALID_ENT_REFERENCE;
}

void ClearClientPortals(int owner, bool playSound)
{
	bool hadAny = (g_Portals[owner][0].active || g_Portals[owner][1].active);
	ClearPortalSlot(owner, 0);
	ClearPortalSlot(owner, 1);

	if (playSound && hadAny && IsClientInGame(owner) && !IsFakeClient(owner))
	{
		EmitSoundToClient(owner, g_bHasPortalSounds ? SND_FIZZLE : FALLBACK_FIZZLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 100);
	}
}

void ClearAllPortals()
{
	for (int i = 1; i <= MaxClients; i++)
		ClearClientPortals(i, false);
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

bool IsPortalGun(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return false;

	if (!HasEntProp(entity, Prop_Send, "m_iItemDefinitionIndex")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityQuality")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityLevel"))
		return false;

	return (GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex") == g_iPortalGunWeaponIndex
		&& GetEntProp(entity, Prop_Send, "m_iEntityQuality") == g_iPortalGunQuality
		&& GetEntProp(entity, Prop_Send, "m_iEntityLevel") == g_iPortalGunLevel);
}

bool IsHoldingPortalGun(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return false;

	int slotWep = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	return (slotWep > MaxClients && slotWep == activeWep && IsPortalGun(activeWep));
}

// =========================================================================
// Command & Slot 2 Portal Gun Weapon (!portal / !portalgun)
// =========================================================================

public Action Command_PortalGun(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	if (!ArePortalsAllowed())
	{
		PrintToChat(client, "%s Portal Gun is only available in Sandbox and Trade.", PORTAL_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "clear", false) || StrEqual(arg, "close", false) || StrEqual(arg, "off", false))
		{
			ClearClientPortals(client, true);
			PrintToChat(client, "%s Closed your active portals.", PORTAL_TAG);
			return Plugin_Handled;
		}
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to equip the Portal Gun.", PORTAL_TAG);
		return Plugin_Handled;
	}

	EquipPortalGunWeapon(client);
	return Plugin_Handled;
}

void EquipPortalGunWeapon(int client)
{
	int weapon = CreateEntityByName("tf_weapon_builder");
	if (weapon == -1)
		return;

	SetEntityModel(weapon, PORTALGUN_WM_PATH);
	SetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex", g_iPortalGunWeaponIndex);
	SetEntProp(weapon, Prop_Send, "m_bInitialized", 1);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityQuality", true), g_iPortalGunQuality);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityLevel", true), g_iPortalGunLevel);
	SetEntProp(weapon, Prop_Send, "m_iEntityQuality", g_iPortalGunQuality);
	SetEntProp(weapon, Prop_Send, "m_iEntityLevel", g_iPortalGunLevel);
	SetEntProp(weapon, Prop_Send, "m_iObjectType", 3);
	SetEntProp(weapon, Prop_Data, "m_iSubType", 3);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 0);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 1);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 2);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 1, _, 3);
	SetEntProp(weapon, Prop_Send, "m_nSkin", 1);
	if (g_iPortalGunWM > 0)
	{
		SetEntProp(weapon, Prop_Send, "m_iWorldModelIndex", g_iPortalGunWM);
		SetEntProp(weapon, Prop_Send, "m_nModelIndexOverrides", g_iPortalGunWM, _, 0);
	}
	SetEntProp(weapon, Prop_Send, "m_nSequence", 2);

	TF2_RemoveWeaponSlot(client, WEAPON_SLOT);
	DispatchSpawn(weapon);
	EquipPlayerWeapon(client, weapon);
	SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);

	EquipPortalVM(client);
	PrintToChat(client, "%s Equipped \x0700CCFFPortal Gun\x01 in Slot 2! \x03LMB\x01 = Blue | \x03RMB\x01 = Orange | \x03R\x01 = Clear Portals", PORTAL_TAG);
}

void EquipPortalVM(int client)
{
	if (g_iPortalGunVM <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	// Hide stock weapon viewmodel
	int stockVM = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
	if (stockVM > MaxClients && IsValidEntity(stockVM))
		SetEntProp(stockVM, Prop_Send, "m_fEffects", GetEntProp(stockVM, Prop_Send, "m_fEffects") | EF_NODRAW);

	int existing = EntRefToEntIndex(g_iClientVMRef[client]);
	if (existing != INVALID_ENT_REFERENCE && IsValidEntity(existing))
		return;

	if (g_hSdkEquipWearable == null)
	{
		Handle hGameConf = LoadGameConfigFile("tf2items.randomizer");
		if (hGameConf != null)
		{
			StartPrepSDKCall(SDKCall_Player);
			PrepSDKCall_SetFromConf(hGameConf, SDKConf_Virtual, "CTFPlayer::EquipWearable");
			PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
			g_hSdkEquipWearable = EndPrepSDKCall();
			delete hGameConf;
		}
	}

	if (g_hSdkEquipWearable == null)
		return;

	int vm = CreateEntityByName("tf_wearable_vm");
	if (vm == -1)
		return;

	SetEntProp(vm, Prop_Send, "m_nModelIndex", g_iPortalGunVM);
	SetEntProp(vm, Prop_Send, "m_fEffects", EF_BONEMERGE | EF_BONEMERGE_FASTCULL);
	SetEntProp(vm, Prop_Send, "m_iTeamNum", GetClientTeam(client));
	SetEntProp(vm, Prop_Send, "m_usSolidFlags", 4);
	SetEntProp(vm, Prop_Send, "m_CollisionGroup", 11);
	DispatchSpawn(vm);
	ActivateEntity(vm);
	SDKCall(g_hSdkEquipWearable, client, vm);

	g_iClientVMRef[client] = EntIndexToEntRef(vm);
}

void RemovePortalVM(int client)
{
	int vm = EntRefToEntIndex(g_iClientVMRef[client]);
	if (vm != INVALID_ENT_REFERENCE && vm > MaxClients && IsValidEntity(vm))
		AcceptEntityInput(vm, "Kill");
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;

	if (IsClientInGame(client))
	{
		int stockVM = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
		if (stockVM > MaxClients && IsValidEntity(stockVM))
			SetEntProp(stockVM, Prop_Send, "m_fEffects", GetEntProp(stockVM, Prop_Send, "m_fEffects") & ~EF_NODRAW);
	}
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return Plugin_Continue;

	int prev = g_iPrevButtons[client];
	g_iPrevButtons[client] = buttons;

	bool holding = (ArePortalsAllowed() && IsHoldingPortalGun(client));

	if (!holding)
	{
		if (EntRefToEntIndex(g_iClientVMRef[client]) != INVALID_ENT_REFERENCE)
		{
			RemovePortalVM(client);
			if (g_hPortalHud != null)
				ClearSyncHud(client, g_hPortalHud);
		}
		return Plugin_Continue;
	}

	// Ensure custom Portal Gun viewmodel is active & stock VM stays hidden
	if (g_iPortalGunVM > 0)
	{
		if (EntRefToEntIndex(g_iClientVMRef[client]) == INVALID_ENT_REFERENCE)
			EquipPortalVM(client);

		int stockVM = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
		if (stockVM > MaxClients && IsValidEntity(stockVM))
		{
			int fx = GetEntProp(stockVM, Prop_Send, "m_fEffects");
			if (!(fx & EF_NODRAW))
				SetEntProp(stockVM, Prop_Send, "m_fEffects", fx | EF_NODRAW);
		}
	}

	float now = GetGameTime();
	SuppressWeapons(client, now + 0.4);

	if (now >= g_fNextShot[client])
	{
		if ((buttons & IN_ATTACK) && !(prev & IN_ATTACK))
		{
			g_fNextShot[client] = now + 0.30;
			FirePortal(client, PORTAL_BLUE);
		}
		else if ((buttons & IN_ATTACK2) && !(prev & IN_ATTACK2))
		{
			g_fNextShot[client] = now + 0.30;
			FirePortal(client, PORTAL_ORANGE);
		}
		else if ((buttons & IN_RELOAD) && !(prev & IN_RELOAD))
		{
			g_fNextShot[client] = now + 0.35;
			ClearClientPortals(client, true);
			PrintToChat(client, "%s Fizzled your active portals.", PORTAL_TAG);
		}
	}

	buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_RELOAD);
	return Plugin_Changed;
}

public bool TraceFilter_PortalShot(int entity, int contentsMask, any client)
{
	return (entity == 0 || (entity > MaxClients && entity != client));
}

bool IsPointInSpawnRoom(const float pos[3], const float normal[3])
{
	float testPt[3], farPt[3];
	testPt[0] = pos[0] + normal[0] * 24.0;
	testPt[1] = pos[1] + normal[1] * 24.0;
	testPt[2] = pos[2] + normal[2] * 24.0;
	farPt[0]  = pos[0] + normal[0] * 56.0;
	farPt[1]  = pos[1] + normal[1] * 56.0;
	farPt[2]  = pos[2] + normal[2] * 56.0;

	// 1. Check widened bounding boxes of ALL func_respawnroom brushes (ally + enemy)
	int room = -1;
	float origin[3], mins[3], maxs[3];
	while ((room = FindEntityByClassname(room, "func_respawnroom")) != -1)
	{
		if (!IsValidEntity(room))
			continue;

		GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", origin);
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);

		float minX = origin[0] + mins[0] - 220.0;
		float maxX = origin[0] + maxs[0] + 220.0;
		float minY = origin[1] + mins[1] - 220.0;
		float maxY = origin[1] + maxs[1] + 220.0;
		float minZ = origin[2] + mins[2] - 120.0;
		float maxZ = origin[2] + maxs[2] + 120.0;

		bool hitSurface = (pos[0] >= minX && pos[0] <= maxX && pos[1] >= minY && pos[1] <= maxY && pos[2] >= minZ && pos[2] <= maxZ);
		bool hitExit    = (testPt[0] >= minX && testPt[0] <= maxX && testPt[1] >= minY && testPt[1] <= maxY && testPt[2] >= minZ && testPt[2] <= maxZ);
		bool hitFar     = (farPt[0] >= minX && farPt[0] <= maxX && farPt[1] >= minY && farPt[1] <= maxY && farPt[2] >= minZ && farPt[2] <= maxZ);
		if (hitSurface || hitExit || hitFar)
			return true;
	}

	// 2. Also check proximity to ALL info_player_teamspawn entities (covers spawn rooms with small/missing func_respawnroom)
	int sp = -1;
	float spPos[3];
	while ((sp = FindEntityByClassname(sp, "info_player_teamspawn")) != -1)
	{
		if (!IsValidEntity(sp))
			continue;

		GetEntPropVector(sp, Prop_Data, "m_vecAbsOrigin", spPos);
		if (GetVectorDistance(pos, spPos) <= 360.0 || GetVectorDistance(testPt, spPos) <= 360.0)
			return true;
	}

	return false;
}

void FirePortal(int client, int which)
{
	float eyePos[3], eyeAng[3], endPos[3], normal[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID_BRUSHONLY, RayType_Infinite, TraceFilter_PortalShot, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		EmitSoundToClient(client, g_bHasPortalSounds ? SND_INVALID : FALLBACK_INVALID, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 100);
		return;
	}

	TR_GetEndPosition(endPos, tr);
	TR_GetPlaneNormal(tr, normal);
	int surfFlags = TR_GetSurfaceFlags(tr);
	delete tr;

	float exitPos[3];
	exitPos[0] = endPos[0] + normal[0] * 24.0;
	exitPos[1] = endPos[1] + normal[1] * 24.0;
	exitPos[2] = endPos[2] + normal[2] * 24.0;

	if ((surfFlags & (SURF_SKY | SURF_SKY2D | SURF_NODRAW)) != 0
		|| GetVectorDistance(eyePos, endPos) > g_cvMaxRange.FloatValue
		|| TR_PointOutsideWorld(eyePos)
		|| TR_PointOutsideWorld(endPos)
		|| TR_PointOutsideWorld(exitPos)
		|| (TR_GetPointContents(exitPos) & CONTENTS_SOLID) != 0)
	{
		EmitSoundToClient(client, g_bHasPortalSounds ? SND_INVALID : FALLBACK_INVALID, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 100);
		return;
	}

	if (IsPointInSpawnRoom(endPos, normal))
	{
		EmitSoundToClient(client, g_bHasPortalSounds ? SND_INVALID : FALLBACK_INVALID, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 100);
		PrintCenterText(client, "Cannot place portals inside spawn rooms!");
		return;
	}

	int dim = GetClientDimSafe(client);

	// Prevent placing both portals directly on top of each other
	int other = (which == PORTAL_BLUE) ? PORTAL_ORANGE : PORTAL_BLUE;
	if (g_Portals[client][other].active && g_Portals[client][other].dim == dim)
	{
		if (GetVectorDistance(endPos, g_Portals[client][other].pos) < 76.0)
		{
			EmitSoundToClient(client, g_bHasPortalSounds ? SND_INVALID : FALLBACK_INVALID, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 100);
			return;
		}
	}

	// Shot laser beam + audio
	if (g_iBeamSprite != -1)
	{
		int beamCol[4];
		if (which == PORTAL_BLUE)
		{
			beamCol[0] = 40; beamCol[1] = 175; beamCol[2] = 255; beamCol[3] = 240;
		}
		else
		{
			beamCol[0] = 255; beamCol[1] = 130; beamCol[2] = 25; beamCol[3] = 240;
		}
		float startPos[3];
		startPos = eyePos;
		startPos[2] -= 6.0;
		TE_SetupBeamPoints(startPos, endPos, g_iBeamSprite, 0, 0, 0, 0.22, 4.0, 2.0, 1, 0.0, beamCol, 0);
		TE_SendToDim(dim);
	}

	char shootSnd[PLATFORM_MAX_PATH];
	if (which == PORTAL_BLUE)
		strcopy(shootSnd, sizeof(shootSnd), g_bHasPortalSounds ? SND_SHOOT_BLUE : FALLBACK_SHOOT);
	else
		strcopy(shootSnd, sizeof(shootSnd), g_bHasPortalSounds ? SND_SHOOT_ORANGE : FALLBACK_SHOOT);
	EmitSoundToDim(dim, shootSnd, client, SNDLEVEL_NORMAL, 0.85, 100);

	// Replace old portal of this color
	ClearPortalSlot(client, which);

	float pPos[3], pAng[3];
	pPos[0] = endPos[0] + normal[0] * 3.0;
	pPos[1] = endPos[1] + normal[1] * 3.0;
	pPos[2] = endPos[2] + normal[2] * 3.0;
	GetVectorAngles(normal, pAng);

	int propRef = INVALID_ENT_REFERENCE;
	if (g_bHasPortalModel)
	{
		int prop = CreateEntityByName("prop_dynamic_override");
		if (prop != -1)
		{
			DispatchKeyValue(prop, "model", PORTAL_MODEL_PATH);
			DispatchKeyValue(prop, "solid", "0");
			DispatchKeyValue(prop, "disableshadows", "1");
			DispatchKeyValueVector(prop, "origin", pPos);
			DispatchKeyValueVector(prop, "angles", pAng);
			DispatchSpawn(prop);
			ActivateEntity(prop);
			SetEntProp(prop, Prop_Send, "m_nSkin", (which == PORTAL_BLUE) ? 0 : 1);
			Dim_TagEntityToClient(prop, client);
			propRef = EntIndexToEntRef(prop);
		}
	}

	g_Portals[client][which].active = true;
	g_Portals[client][which].propRef = propRef;
	g_Portals[client][which].pos = pPos;
	g_Portals[client][which].normal = normal;
	g_Portals[client][which].angles = pAng;
	g_Portals[client][which].dim = dim;

	char openSnd[PLATFORM_MAX_PATH];
	if (g_bHasPortalSounds)
		strcopy(openSnd, sizeof(openSnd), GetRandomInt(0, 1) ? SND_OPEN_1 : SND_OPEN_2);
	else
		strcopy(openSnd, sizeof(openSnd), FALLBACK_OPEN);
	EmitAmbientToDim(dim, openSnd, pPos, 0.85);
	DrawPortalRingFX(pPos, which, dim);
}

// =========================================================================
// Portal Teleportation Tick (Players, Projectiles & Physics Props!)
// =========================================================================

public Action Timer_PortalTick(Handle timer)
{
	if (!ArePortalsAllowed())
		return Plugin_Continue;

	float now = GetGameTime();
	bool drawRings = (now >= g_fNextRingFX);
	if (drawRings)
		g_fNextRingFX = now + 0.35;

	// Update Portal Gun HUD for players holding it in Slot 2
	if (g_hPortalHud != null && drawRings)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || IsFakeClient(i) || !IsHoldingPortalGun(i))
				continue;

			SetHudTextParams(-1.0, 0.80, 0.45, 95, 225, 255, 255, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(i, g_hPortalHud, "[PORTAL GUN]  LMB: Blue  |  RMB: Orange  |  R: Clear Portals");
		}
	}

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!IsClientInGame(owner))
			continue;

		// Draw glowing rings on active portals
		if (drawRings)
		{
			for (int p = 0; p < 2; p++)
			{
				if (g_Portals[owner][p].active)
					DrawPortalRingFX(g_Portals[owner][p].pos, p, g_Portals[owner][p].dim);
			}
		}

		// Both portals must be active and in the same dimension to link!
		if (!g_Portals[owner][PORTAL_BLUE].active || !g_Portals[owner][PORTAL_ORANGE].active)
			continue;
		if (g_Portals[owner][PORTAL_BLUE].dim != g_Portals[owner][PORTAL_ORANGE].dim)
			continue;

		int dim = g_Portals[owner][PORTAL_BLUE].dim;

		// 1. Check Players
		float pPos[3];
		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || !IsPlayerAlive(c) || now < g_fEntTeleCD[c])
				continue;
			if (!IsEntInDim(c, dim))
				continue;

			GetClientAbsOrigin(c, pPos);
			pPos[2] += 36.0;

			for (int entry = 0; entry < 2; entry++)
			{
				if (GetVectorDistance(pPos, g_Portals[owner][entry].pos) <= 54.0)
				{
					int exitIdx = (entry == PORTAL_BLUE) ? PORTAL_ORANGE : PORTAL_BLUE;
					TeleportPlayerThroughPortal(c, owner, entry, exitIdx, now);
					break;
				}
			}
		}

		// 2. Check Projectiles (rockets, pipes, flares, arrows, stickies)
		int proj = -1;
		float entPos[3];
		while ((proj = FindEntityByClassname(proj, "tf_projectile_*")) != -1)
		{
			if (!IsValidEntity(proj) || proj >= sizeof(g_fEntTeleCD) || now < g_fEntTeleCD[proj])
				continue;
			if (!IsEntInDim(proj, dim))
				continue;

			GetEntPropVector(proj, Prop_Send, "m_vecOrigin", entPos);
			for (int entry = 0; entry < 2; entry++)
			{
				if (GetVectorDistance(entPos, g_Portals[owner][entry].pos) <= 62.0)
				{
					int exitIdx = (entry == PORTAL_BLUE) ? PORTAL_ORANGE : PORTAL_BLUE;
					TeleportProjectileThroughPortal(proj, owner, exitIdx, now);
					break;
				}
			}
		}

		// 3. Check Physics Props (including armed nukes & contraption props!)
		bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsPhysicsObject") == FeatureStatus_Available);
		int prop = -1;
		while ((prop = FindEntityByClassname(prop, "prop_physics*")) != -1)
		{
			if (!IsValidEntity(prop) || prop >= sizeof(g_fEntTeleCD) || now < g_fEntTeleCD[prop])
				continue;
			if (!IsEntInDim(prop, dim))
				continue;
			if (hasVPhys && Phys_IsPhysicsObject(prop) && !Phys_IsMotionEnabled(prop))
				continue;

			GetEntPropVector(prop, Prop_Send, "m_vecOrigin", entPos);
			for (int entry = 0; entry < 2; entry++)
			{
				if (GetVectorDistance(entPos, g_Portals[owner][entry].pos) <= 62.0)
				{
					int exitIdx = (entry == PORTAL_BLUE) ? PORTAL_ORANGE : PORTAL_BLUE;
					TeleportPropThroughPortal(prop, owner, exitIdx, now, hasVPhys);
					break;
				}
			}
		}
	}

	return Plugin_Continue;
}

void TeleportPlayerThroughPortal(int client, int owner, int entryIdx, int exitIdx, float now)
{
	g_fEntTeleCD[client] = now + 0.35;

	float inVel[3], outPos[3], outVel[3], outAng[3];
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", inVel);
	GetClientEyeAngles(client, outAng);

	float speed = GetVectorLength(inVel);
	if (speed < 340.0) speed = 340.0;
	if (speed > 2600.0) speed = 2600.0;

	float exNorm[3];
	exNorm = g_Portals[owner][exitIdx].normal;

	// Floor exit boost so players cleanly pop upward out of floor portals
	if (exNorm[2] > 0.70 && speed < 520.0)
		speed = 520.0;

	outVel[0] = exNorm[0] * speed;
	outVel[1] = exNorm[1] * speed;
	outVel[2] = exNorm[2] * speed;

	// Offset safely out from the exit wall/floor/ceiling
	float pushOut = (FloatAbs(exNorm[2]) > 0.70) ? 46.0 : 50.0;
	outPos[0] = g_Portals[owner][exitIdx].pos[0] + exNorm[0] * pushOut;
	outPos[1] = g_Portals[owner][exitIdx].pos[1] + exNorm[1] * pushOut;
	outPos[2] = g_Portals[owner][exitIdx].pos[2] + exNorm[2] * pushOut - ((exNorm[2] < -0.70) ? 72.0 : 28.0);

	// Align horizontal yaw to face out of wall portals
	if (FloatAbs(exNorm[2]) < 0.70)
	{
		float normAng[3];
		GetVectorAngles(exNorm, normAng);
		outAng[1] = normAng[1];
	}

	TeleportEntity(client, outPos, outAng, outVel);

	int dim = g_Portals[owner][exitIdx].dim;
	char enterSnd[PLATFORM_MAX_PATH], exitSnd[PLATFORM_MAX_PATH];
	if (g_bHasPortalSounds)
	{
		strcopy(enterSnd, sizeof(enterSnd), GetRandomInt(0, 1) ? SND_ENTER_1 : SND_ENTER_2);
		strcopy(exitSnd, sizeof(exitSnd), GetRandomInt(0, 1) ? SND_EXIT_1 : SND_EXIT_2);
	}
	else
	{
		strcopy(enterSnd, sizeof(enterSnd), FALLBACK_TELE);
		strcopy(exitSnd, sizeof(exitSnd), FALLBACK_TELE);
	}
	EmitAmbientToDim(dim, enterSnd, g_Portals[owner][entryIdx].pos, 0.75);
	EmitAmbientToDim(dim, exitSnd, outPos, 0.85);

	// Brief color flash matching exit portal
	if (!IsFakeClient(client))
	{
		Handle msg = StartMessageOne("Fade", client);
		if (msg != null)
		{
			BfWriteShort(msg, 180);
			BfWriteShort(msg, 30);
			BfWriteShort(msg, 0x0001);
			BfWriteByte(msg, (exitIdx == PORTAL_BLUE) ? 40 : 255);
			BfWriteByte(msg, (exitIdx == PORTAL_BLUE) ? 180 : 135);
			BfWriteByte(msg, (exitIdx == PORTAL_BLUE) ? 255 : 30);
			BfWriteByte(msg, 75);
			EndMessage();
		}
	}
}

void TeleportProjectileThroughPortal(int proj, int owner, int exitIdx, float now)
{
	g_fEntTeleCD[proj] = now + 0.25;

	float inVel[3], outPos[3], outVel[3], outAng[3];
	GetEntPropVector(proj, Prop_Data, "m_vecAbsVelocity", inVel);
	float speed = GetVectorLength(inVel);
	if (speed < 500.0) speed = 500.0;
	if (speed > 2800.0) speed = 2800.0;

	float exNorm[3];
	exNorm = g_Portals[owner][exitIdx].normal;

	outPos[0] = g_Portals[owner][exitIdx].pos[0] + exNorm[0] * 38.0;
	outPos[1] = g_Portals[owner][exitIdx].pos[1] + exNorm[1] * 38.0;
	outPos[2] = g_Portals[owner][exitIdx].pos[2] + exNorm[2] * 38.0;

	outVel[0] = exNorm[0] * speed;
	outVel[1] = exNorm[1] * speed;
	outVel[2] = exNorm[2] * speed;
	GetVectorAngles(outVel, outAng);

	TeleportEntity(proj, outPos, outAng, outVel);

	int dim = g_Portals[owner][exitIdx].dim;
	EmitAmbientToDim(dim, g_bHasPortalSounds ? SND_EXIT_1 : FALLBACK_TELE, outPos, 0.70);
}

void TeleportPropThroughPortal(int prop, int owner, int exitIdx, float now, bool hasVPhys)
{
	g_fEntTeleCD[prop] = now + 0.35;

	float inVel[3], outPos[3], outVel[3];
	GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", inVel);
	float speed = GetVectorLength(inVel);
	if (speed < 380.0) speed = 380.0;
	if (speed > 2200.0) speed = 2200.0;

	float exNorm[3];
	exNorm = g_Portals[owner][exitIdx].normal;

	outPos[0] = g_Portals[owner][exitIdx].pos[0] + exNorm[0] * 46.0;
	outPos[1] = g_Portals[owner][exitIdx].pos[1] + exNorm[1] * 46.0;
	outPos[2] = g_Portals[owner][exitIdx].pos[2] + exNorm[2] * 46.0;

	outVel[0] = exNorm[0] * speed;
	outVel[1] = exNorm[1] * speed;
	outVel[2] = exNorm[2] * speed;

	TeleportEntity(prop, outPos, NULL_VECTOR, outVel);
	if (hasVPhys && Phys_IsPhysicsObject(prop))
	{
		Phys_Wake(prop);
	}
	// Preserve kinetic energy & impart dynamic exit spin via native ForgePhys C++ API (or VScript fallback)
	float spinMag = speed * 0.16;
	if (spinMag > 340.0) spinMag = 340.0;
	float spin[3];
	spin[0] = GetRandomFloat(-spinMag, spinMag);
	spin[1] = GetRandomFloat(spinMag * 0.5, spinMag);
	spin[2] = GetRandomFloat(-spinMag * 0.6, spinMag * 0.6);

	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(prop))
	{
		ForgePhys_Wake(prop);
		ForgePhys_SetVelocityInstantaneous(prop, outVel, spin);
	}
	else
	{
		char pCode[128];
		FormatEx(pCode, sizeof(pCode), "self.ApplyLocalAngularVelocityImpulse(Vector(%.1f, %.1f, %.1f))",
			spin[0], spin[1], spin[2]);
		SetVariantString(pCode);
		AcceptEntityInput(prop, "RunScriptCode");
	}

	int dim = g_Portals[owner][exitIdx].dim;
	EmitAmbientToDim(dim, g_bHasPortalSounds ? SND_EXIT_2 : FALLBACK_TELE, outPos, 0.70);
}

// =========================================================================
// Visual & Audio Helpers
// =========================================================================

void DrawPortalRingFX(const float pos[3], int which, int dim)
{
	// Skip horizontal beam ring when custom portal.mdl is active (avoids flat ring cutting through wall portals)
	if (g_bHasPortalModel)
		return;

	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int col[4];
	if (which == PORTAL_BLUE)
	{
		col[0] = 30; col[1] = 170; col[2] = 255; col[3] = 220;
	}
	else
	{
		col[0] = 255; col[1] = 125; col[2] = 20; col[3] = 220;
	}

	TE_SetupBeamRingPoint(pos, 52.0, 64.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.42, 6.0, 0.0, col, 10, 0);
	TE_SendToDim(dim);
}

void TE_SendToDim(int dim)
{
	int clients[MAXPLAYERS + 1], count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsEntInDim(i, dim))
			clients[count++] = i;
	}
	if (count > 0)
		TE_Send(clients, count);
}

void EmitSoundToDim(int dim, const char[] sample, int entity, int level, float volume, int pitch)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsEntInDim(i, dim))
			EmitSoundToClient(i, sample, entity, SNDCHAN_AUTO, level, SND_NOFLAGS, volume, pitch);
	}
}

void EmitAmbientToDim(int dim, const char[] sample, const float pos[3], float volume)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsEntInDim(i, dim))
			EmitSoundToClient(i, sample, SOUND_FROM_WORLD, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, volume, SNDPITCH_NORMAL, -1, pos);
	}
}
