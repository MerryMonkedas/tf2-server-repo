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
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "2.0.0"
#define CANNON_TAG "\x07FF8800[Prop Cannon]\x01"

#define WEAPON_SLOT           1
#define CANNON_WEAPON_INDEX   735
#define CANNON_WEAPON_QUALITY 10
#define CANNON_WEAPON_LEVEL   88
#define EF_BONEMERGE          (1 << 0)
#define EF_NODRAW             (1 << 5)
#define EF_BONEMERGE_FASTCULL (1 << 7)

#define MODEL_BLACKBOX        "models/weapons/c_models/c_blackbox/c_blackbox.mdl"

#define MAX_ACTIVE_PROPS      24
#define MAX_PROPS_PER_PLAYER  6

enum PropAmmoType
{
	Ammo_Off = 0,
	Ammo_Barrel,
	Ammo_ConcretePipe,
	Ammo_PropaneMissile,
	Ammo_SpytechTV,
	Ammo_MedkitBomb,
	Ammo_Random,
	Ammo_Count
}

static const char g_sAmmoNames[Ammo_Count][] =
{
	"Off",
	"Explosive Oil Drum",
	"Concrete Pipe (Wrecking Ball)",
	"Propane Rocket Tank",
	"Flying Spytech TV (Zapper)",
	"Surprise Medkit Bomb",
	"Random Chaos (Every Shot!)"
};

static const char g_sAmmoModels[Ammo_Count][] =
{
	"",
	"models/props_2fort/oildrum.mdl",
	"models/props_farm/concrete_pipe001.mdl",
	"models/props_2fort/propane_tank_tall01.mdl",
	"models/props_spytech/tv001.mdl",
	"models/items/medkit_large.mdl",
	""
};

#define SOUND_FIRE_HEAVY   "weapons/grenade_launcher_shoot.wav"
#define SOUND_FIRE_ROCKET  "weapons/rpg_shoot.wav"
#define SOUND_FIRE_BOING   "weapons/bumper_car_horn1.wav"
#define SOUND_EXPLODE      "ambient/explosions/explode_4.wav"
#define SOUND_ZAP          "ambient/energy/zap1.wav"
#define SOUND_SMASH        "physics/metal/metal_barrel_impact_hard6.wav"
#define SOUND_CYCLE        "buttons/button14.wav"

enum struct FiredPropEntry
{
	bool active;
	int entRef;
	int ownerUserId;
	int dim;
	PropAmmoType ammoType;
	float spawnedAt;
	float expiresAt;
	bool detonated;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvCooldown;
ConVar g_cvPropLifetime;

// Per-client state
PropAmmoType g_ClientAmmo[MAXPLAYERS + 1];
int g_iClientVMRef[MAXPLAYERS + 1];
float g_fNextFireTime[MAXPLAYERS + 1];
int g_iLastButtons[MAXPLAYERS + 1];

// Active fired props
FiredPropEntry g_FiredProps[MAX_ACTIVE_PROPS];
Handle g_hTickTimer = null;
Handle g_hHudSync = null;
Handle g_hSdkEquipWearable = null;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
int g_iBlackBoxModel = -1;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Prop Cannon",
	author = "Monkedas Server",
	description = "Dedicated Slot 2 Black Box Prop Cannon (!propcannon / !pc) firing 6 stock-TF2 physics props",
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
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled      = CreateConVar("sm_propcannon_enabled", "1", "Enable Sandbox Prop Cannon (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCooldown     = CreateConVar("sm_propcannon_cooldown", "1.70", "Fire cooldown in seconds for regular players", FCVAR_NONE, true, 0.2, true, 10.0);
	g_cvPropLifetime = CreateConVar("sm_propcannon_lifetime", "5.5", "Seconds before fired cannon props auto-despawn", FCVAR_NONE, true, 2.0, true, 15.0);

	RegConsoleCmd("sm_propcannon", Command_PropCannon, "Equip the Prop Cannon: !propcannon [barrel|pipe|propane|ball|tv|medkit|random]");
	RegConsoleCmd("sm_pc",         Command_PropCannon, "Equip the Prop Cannon: !pc [barrel|pipe|propane|ball|tv|medkit|random]");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_hHudSync = CreateHudSynchronizer();

	for (int i = 1; i <= MAXPLAYERS; i++)
		ResetClient(i);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_OnTakeDamage, Hook_PlayerTakeDamage);
	}
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		g_FiredProps[i].active = false;
		g_FiredProps[i].entRef = INVALID_ENT_REFERENCE;
	}

	g_hTickTimer = CreateTimer(0.15, Timer_CannonTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllFiredProps();
	for (int i = 1; i <= MaxClients; i++)
		RemoveCannonVM(i);
	delete g_hTickTimer;
	delete g_hHudSync;
}

public void OnMapStart()
{
	g_iBlackBoxModel = PrecacheModel(MODEL_BLACKBOX, true);

	for (int a = 1; a < view_as<int>(Ammo_Random); a++)
	{
		if (g_sAmmoModels[a][0] != '\0')
			PrecacheModel(g_sAmmoModels[a], true);
	}

	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound(SOUND_FIRE_HEAVY, true);
	PrecacheSound(SOUND_FIRE_ROCKET, true);
	PrecacheSound(SOUND_FIRE_BOING, true);
	PrecacheSound(SOUND_EXPLODE, true);
	PrecacheSound(SOUND_ZAP, true);
	PrecacheSound(SOUND_SMASH, true);
	PrecacheSound(SOUND_CYCLE, true);

	ClearAllFiredProps();

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.15, Timer_CannonTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllFiredProps();
	g_hTickTimer = null;
}

public void OnClientPutInServer(int client)
{
	ResetClient(client);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_PlayerTakeDamage);
}

public Action Hook_PlayerTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (victim <= 0 || victim > MaxClients)
		return Plugin_Continue;

	// Block native Havok VPhysics crush/impact damage from Prop Cannon props against allies, /friendly, /god, or spawn rooms
	int checkEnt = (inflictor > MaxClients && IsValidEntity(inflictor)) ? inflictor : ((attacker > MaxClients && IsValidEntity(attacker)) ? attacker : -1);
	if (checkEnt != -1)
	{
		int ref = EntIndexToEntRef(checkEnt);
		for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
		{
			if (g_FiredProps[i].active && g_FiredProps[i].entRef == ref)
			{
				int owner = GetClientOfUserId(g_FiredProps[i].ownerUserId);
				if (!CanCannonHurtVictim(owner, victim))
				{
					damage = 0.0;
					return Plugin_Handled;
				}
				break;
			}
		}
	}
	return Plugin_Continue;
}

public void OnClientDisconnect(int client)
{
	ClearClientFiredProps(client);
	RemoveCannonVM(client);
	ResetClient(client);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreCannonAllowed())
	{
		ClearAllFiredProps();
		for (int i = 1; i <= MaxClients; i++)
			RemoveCannonVM(i);
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllFiredProps();
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		RemoveCannonVM(client);
}

// =========================================================================
// Helpers, Weapon Identity & Viewmodel
// =========================================================================

void ResetClient(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;
	g_ClientAmmo[client] = Ammo_Barrel;
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
	g_fNextFireTime[client] = 0.0;
	g_iLastButtons[client] = 0;
}

bool AreCannonAllowed()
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

bool IsVipOrAdmin(int client)
{
	// Gameplay cooldown perks are Admin-only (VIP is 100% cosmetic-only)
	return CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
}

int GetClientDimSafe(int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return 1;
	return Dim_GetClientDimension(client);
}

bool IsClientInDim(int client, int dim)
{
	if (!LibraryExists("dimensions") || dim <= 0)
		return true;
	return (Dim_GetClientDimension(client) == dim);
}

bool IsPropCannonWeapon(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return false;

	if (!HasEntProp(entity, Prop_Send, "m_iItemDefinitionIndex")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityQuality")
		|| !HasEntProp(entity, Prop_Send, "m_iEntityLevel"))
		return false;

	return (GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex") == CANNON_WEAPON_INDEX
		&& GetEntProp(entity, Prop_Send, "m_iEntityQuality") == CANNON_WEAPON_QUALITY
		&& GetEntProp(entity, Prop_Send, "m_iEntityLevel") == CANNON_WEAPON_LEVEL);
}

bool IsHoldingPropCannon(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return false;

	int slotWep = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	return (slotWep > MaxClients && slotWep == activeWep && IsPropCannonWeapon(activeWep));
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

void EquipPropCannonWeapon(int client)
{
	int weapon = CreateEntityByName("tf_weapon_builder");
	if (weapon == -1)
		return;

	SetEntityModel(weapon, MODEL_BLACKBOX);
	SetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex", CANNON_WEAPON_INDEX);
	SetEntProp(weapon, Prop_Send, "m_bInitialized", 1);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityQuality", true), CANNON_WEAPON_QUALITY);
	SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityLevel", true), CANNON_WEAPON_LEVEL);
	SetEntProp(weapon, Prop_Send, "m_iEntityQuality", CANNON_WEAPON_QUALITY);
	SetEntProp(weapon, Prop_Send, "m_iEntityLevel", CANNON_WEAPON_LEVEL);
	SetEntProp(weapon, Prop_Send, "m_iObjectType", 3);
	SetEntProp(weapon, Prop_Data, "m_iSubType", 3);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 0);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 1);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 2);
	SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 1, _, 3);
	if (g_iBlackBoxModel > 0)
	{
		SetEntProp(weapon, Prop_Send, "m_iWorldModelIndex", g_iBlackBoxModel);
		SetEntProp(weapon, Prop_Send, "m_nModelIndexOverrides", g_iBlackBoxModel, _, 0);
	}
	SetEntProp(weapon, Prop_Send, "m_nSequence", 2);

	TF2_RemoveWeaponSlot(client, WEAPON_SLOT);
	DispatchSpawn(weapon);
	EquipPlayerWeapon(client, weapon);
	SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);

	if (g_ClientAmmo[client] == Ammo_Off)
		g_ClientAmmo[client] = Ammo_Barrel;

	EquipCannonVM(client);
	PrintToChat(client, "%s Equipped \x07FF8800Prop Cannon\x01 (Secondary)! \x03LMB\x01 = Fire | \x03RMB\x01 = Next Ammo | \x03R\x01 = Ammo Menu", CANNON_TAG);
}

void EquipCannonVM(int client)
{
	if (g_iBlackBoxModel <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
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

	SetEntProp(vm, Prop_Send, "m_nModelIndex", g_iBlackBoxModel);
	SetEntProp(vm, Prop_Send, "m_fEffects", EF_BONEMERGE | EF_BONEMERGE_FASTCULL);
	SetEntProp(vm, Prop_Send, "m_iTeamNum", GetClientTeam(client));
	SetEntProp(vm, Prop_Send, "m_usSolidFlags", 4);
	SetEntProp(vm, Prop_Send, "m_CollisionGroup", 11);
	DispatchSpawn(vm);
	ActivateEntity(vm);
	SDKCall(g_hSdkEquipWearable, client, vm);
	g_iClientVMRef[client] = EntIndexToEntRef(vm);
}

void RemoveCannonVM(int client)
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

void ClearFiredPropSlot(int idx)
{
	if (!g_FiredProps[idx].active)
		return;

	int ent = EntRefToEntIndex(g_FiredProps[idx].entRef);
	if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");

	g_FiredProps[idx].active = false;
	g_FiredProps[idx].entRef = INVALID_ENT_REFERENCE;
	g_FiredProps[idx].ownerUserId = 0;
	g_FiredProps[idx].detonated = false;
}

void ClearClientFiredProps(int client)
{
	int uid = GetClientUserId(client);
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		if (g_FiredProps[i].active && g_FiredProps[i].ownerUserId == uid)
			ClearFiredPropSlot(i);
	}
}

void ClearAllFiredProps()
{
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
		ClearFiredPropSlot(i);
}

int FindFreePropSlotForClient(int client)
{
	int uid = GetClientUserId(client);
	int ownedCount = 0;
	int oldestOwnedIdx = -1;
	float oldestOwnedTime = 999999999.0;

	int freeIdx = -1;
	int oldestGlobalIdx = -1;
	float oldestGlobalTime = 999999999.0;

	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		if (!g_FiredProps[i].active)
		{
			if (freeIdx == -1)
				freeIdx = i;
			continue;
		}

		int ent = EntRefToEntIndex(g_FiredProps[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			g_FiredProps[i].active = false;
			if (freeIdx == -1)
				freeIdx = i;
			continue;
		}

		if (g_FiredProps[i].spawnedAt < oldestGlobalTime)
		{
			oldestGlobalTime = g_FiredProps[i].spawnedAt;
			oldestGlobalIdx = i;
		}

		if (g_FiredProps[i].ownerUserId == uid)
		{
			ownedCount++;
			if (g_FiredProps[i].spawnedAt < oldestOwnedTime)
			{
				oldestOwnedTime = g_FiredProps[i].spawnedAt;
				oldestOwnedIdx = i;
			}
		}
	}

	if (ownedCount >= MAX_PROPS_PER_PLAYER && oldestOwnedIdx != -1)
	{
		ClearFiredPropSlot(oldestOwnedIdx);
		return oldestOwnedIdx;
	}

	if (freeIdx != -1)
		return freeIdx;

	if (oldestGlobalIdx != -1)
	{
		ClearFiredPropSlot(oldestGlobalIdx);
		return oldestGlobalIdx;
	}

	return -1;
}

// =========================================================================
// Commands & Ammo Menu (!propcannon / !pc)
// =========================================================================

public Action Command_PropCannon(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	if (!AreCannonAllowed())
	{
		PrintToChat(client, "%s Prop Cannon is only available in Sandbox and Trade.", CANNON_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to equip the Prop Cannon.", CANNON_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));

		if (StrContains(arg, "barrel", false) != -1)        g_ClientAmmo[client] = Ammo_Barrel;
		else if (StrContains(arg, "pipe", false) != -1)     g_ClientAmmo[client] = Ammo_ConcretePipe;
		else if (StrContains(arg, "propane", false) != -1 || StrContains(arg, "rocket", false) != -1)
			g_ClientAmmo[client] = Ammo_PropaneMissile;
		else if (StrContains(arg, "tv", false) != -1)       g_ClientAmmo[client] = Ammo_SpytechTV;
		else if (StrContains(arg, "med", false) != -1 || StrContains(arg, "bomb", false) != -1)
			g_ClientAmmo[client] = Ammo_MedkitBomb;
		else if (StrContains(arg, "rand", false) != -1)     g_ClientAmmo[client] = Ammo_Random;
	}

	EquipPropCannonWeapon(client);
	return Plugin_Handled;
}

void ShowPropCannonMenu(int client)
{
	Menu menu = new Menu(Handler_PropCannonMenu);
	menu.SetTitle("Prop Cannon Ammo\nCurrent: %s\n ", g_sAmmoNames[g_ClientAmmo[client]]);

	char idxStr[8], label[80];
	for (int a = 1; a < view_as<int>(Ammo_Count); a++)
	{
		IntToString(a, idxStr, sizeof(idxStr));
		if (view_as<int>(g_ClientAmmo[client]) == a)
			FormatEx(label, sizeof(label), "[X] %s", g_sAmmoNames[a]);
		else
			strcopy(label, sizeof(label), g_sAmmoNames[a]);
		menu.AddItem(idxStr, label);
	}

	menu.ExitButton = true;
	menu.Display(client, 20);
}

public int Handler_PropCannonMenu(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || !AreCannonAllowed())
		return 0;

	char info[16];
	menu.GetItem(param2, info, sizeof(info));

	int picked = StringToInt(info);
	if (picked >= 1 && picked < view_as<int>(Ammo_Count))
	{
		g_ClientAmmo[client] = view_as<PropAmmoType>(picked);
		EmitSoundToClient(client, SOUND_CYCLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.7, 115);
		PrintToChat(client, "%s Loaded \x07FFCC00%s\x01!", CANNON_TAG, g_sAmmoNames[picked]);
	}

	return 0;
}

// =========================================================================
// Input Listener (Only active while holding the Slot 2 Black Box Prop Cannon)
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int prev = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	if (!AreCannonAllowed() || !IsHoldingPropCannon(client))
		return Plugin_Continue;

	SuppressWeapons(client, GetGameTime() + 0.25);

	bool pressedLmb = ((buttons & IN_ATTACK) && !(prev & IN_ATTACK));
	bool pressedRmb = ((buttons & IN_ATTACK2) && !(prev & IN_ATTACK2));
	bool pressedRel = ((buttons & IN_RELOAD) && !(prev & IN_RELOAD));

	if (pressedLmb)
	{
		TryFirePropCannon(client, g_ClientAmmo[client]);
	}
	else if (pressedRmb)
	{
		int next = view_as<int>(g_ClientAmmo[client]) + 1;
		if (next >= view_as<int>(Ammo_Count))
			next = 1;
		g_ClientAmmo[client] = view_as<PropAmmoType>(next);
		EmitSoundToClient(client, SOUND_CYCLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.7, 115);
	}
	else if (pressedRel)
	{
		ShowPropCannonMenu(client);
	}

	buttons &= ~(IN_ATTACK | IN_ATTACK2);
	return Plugin_Changed;
}

// =========================================================================
// Launching & Impact Physics
// =========================================================================

void TryFirePropCannon(int client, PropAmmoType ammo)
{
	float now = GetGameTime();
	if (now < g_fNextFireTime[client])
		return;

	float cd = IsVipOrAdmin(client) ? (g_cvCooldown.FloatValue * 0.55) : g_cvCooldown.FloatValue;
	g_fNextFireTime[client] = now + cd;

	if (ammo == Ammo_Off)
		ammo = Ammo_Barrel;
	if (ammo == Ammo_Random)
		ammo = view_as<PropAmmoType>(GetRandomInt(view_as<int>(Ammo_Barrel), view_as<int>(Ammo_MedkitBomb)));

	int slot = FindFreePropSlotForClient(client);
	if (slot == -1)
		return;

	float eyePos[3], eyeAng[3], fwd[3], right[3], spawnPos[3], launchVel[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, right, NULL_VECTOR);

	// Fire from the right side (matching the Black Box barrel) with extra clearance for the large Concrete Pipe
	float fwdOffset   = (ammo == Ammo_ConcretePipe) ? 96.0 : 62.0;
	float rightOffset = (ammo == Ammo_ConcretePipe) ? 42.0 : 22.0;
	spawnPos[0] = eyePos[0] + fwd[0] * fwdOffset + right[0] * rightOffset;
	spawnPos[1] = eyePos[1] + fwd[1] * fwdOffset + right[1] * rightOffset;
	spawnPos[2] = eyePos[2] + fwd[2] * fwdOffset + right[2] * rightOffset - 6.0;

	int prop = CreateEntityByName("prop_physics_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", g_sAmmoModels[ammo]);
	DispatchKeyValue(prop, "targetname", "propcannon_shot");
	DispatchKeyValueVector(prop, "origin", spawnPos);
	DispatchKeyValueVector(prop, "angles", eyeAng);

	float speed = 1650.0;
	float scale = 1.0;

	switch (ammo)
	{
		case Ammo_Barrel:
		{
			speed = 1750.0;
			scale = 1.0;
			DispatchKeyValue(prop, "overridescript", "mass,65.0");
			DispatchKeyValue(prop, "massScale", "1.2");
		}
		case Ammo_ConcretePipe:
		{
			speed = 1350.0;
			scale = 0.55;
			DispatchKeyValue(prop, "overridescript", "mass,120.0");
			DispatchKeyValue(prop, "massScale", "3.0");
		}
		case Ammo_PropaneMissile:
		{
			speed = 2350.0;
			scale = 0.65;
			DispatchKeyValue(prop, "overridescript", "mass,45.0");
			DispatchKeyValue(prop, "massScale", "0.8");
		}
		case Ammo_SpytechTV:
		{
			speed = 1750.0;
			scale = 1.0;
			DispatchKeyValue(prop, "massScale", "1.2");
		}
		case Ammo_MedkitBomb:
		{
			speed = 1600.0;
			scale = 1.45;
			DispatchKeyValue(prop, "massScale", "1.0");
		}
	}

	DispatchSpawn(prop);
	ActivateEntity(prop);
	SetEntPropEnt(prop, Prop_Send, "m_hOwnerEntity", client);

	if (scale != 1.0 && HasEntProp(prop, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(prop, Prop_Send, "m_flModelScale", scale);

	SetEntityRenderMode(prop, RENDER_TRANSCOLOR);
	switch (ammo)
	{
		case Ammo_Barrel:         SetEntityRenderColor(prop, 255, 85, 40, 255);
		case Ammo_PropaneMissile: SetEntityRenderColor(prop, 255, 190, 40, 255);
		case Ammo_SpytechTV:      SetEntityRenderColor(prop, 90, 210, 255, 255);
		case Ammo_MedkitBomb:     SetEntityRenderColor(prop, 120, 255, 140, 255);
	}

	int dim = GetClientDimSafe(client);
	if (LibraryExists("dimensions"))
		Dim_TagEntityToClient(prop, client);

	if (ammo == Ammo_Barrel || ammo == Ammo_PropaneMissile)
		IgniteEntity(prop, g_cvPropLifetime.FloatValue);

	launchVel[0] = fwd[0] * speed;
	launchVel[1] = fwd[1] * speed;
	launchVel[2] = fwd[2] * speed + 110.0;

	AcceptEntityInput(prop, "Wake");
	TeleportEntity(prop, spawnPos, eyeAng, launchVel);

	// Real Havok 3D tumbling spin via native TF2 VScript (zero vtable risk!)
	float spinX = 0.0, spinY = 0.0, spinZ = 0.0;
	switch (ammo)
	{
		case Ammo_PropaneMissile:
		{
			// Fast aerodynamic rifle-spin along barrel axis
			spinX = 560.0;
			spinY = GetRandomFloat(-55.0, 55.0);
			spinZ = GetRandomFloat(-55.0, 55.0);
		}
		case Ammo_ConcretePipe:
		{
			// Heavy end-over-end rolling momentum
			spinX = GetRandomFloat(-160.0, 160.0);
			spinY = GetRandomFloat(140.0, 240.0);
			spinZ = GetRandomFloat(-120.0, 120.0);
		}
		default:
		{
			// Lively chaotic tumble for Barrels, Spytech TVs & Giant Medkits
			spinX = GetRandomFloat(-360.0, 360.0);
			spinY = GetRandomFloat(220.0, 420.0);
			spinZ = GetRandomFloat(-260.0, 260.0);
		}
	}
	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetVelocityInstantaneous") == FeatureStatus_Available && ForgePhys_IsValid(prop))
	{
		float fSpin[3];
		fSpin[0] = spinX; fSpin[1] = spinY; fSpin[2] = spinZ;
		ForgePhys_Wake(prop);
		ForgePhys_SetVelocityInstantaneous(prop, launchVel, fSpin);
	}
	else
	{
		char spinCode[128];
		FormatEx(spinCode, sizeof(spinCode), "self.ApplyLocalAngularVelocityImpulse(Vector(%.1f, %.1f, %.1f))", spinX, spinY, spinZ);
		SetVariantString(spinCode);
		AcceptEntityInput(prop, "RunScriptCode");
	}

	g_FiredProps[slot].active = true;
	g_FiredProps[slot].entRef = EntIndexToEntRef(prop);
	g_FiredProps[slot].ownerUserId = GetClientUserId(client);
	g_FiredProps[slot].dim = dim;
	g_FiredProps[slot].ammoType = ammo;
	g_FiredProps[slot].spawnedAt = now;
	g_FiredProps[slot].expiresAt = now + g_cvPropLifetime.FloatValue;
	g_FiredProps[slot].detonated = false;

	SDKHook(prop, SDKHook_StartTouch, Hook_CannonPropTouch);

	if (ammo == Ammo_PropaneMissile)
		EmitSoundToDim(dim, SOUND_FIRE_ROCKET, client, 0.8, GetRandomInt(95, 115));
	else
		EmitSoundToDim(dim, SOUND_FIRE_HEAVY, client, 0.75, GetRandomInt(90, 110));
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

bool CanCannonHurtVictim(int owner, int victim)
{
	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim) || !IsPlayerAlive(victim))
		return false;

	if (GetEntProp(victim, Prop_Data, "m_takedamage") == 0)
		return false;

	if (LibraryExists("server_core"))
	{
		if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(victim))
			return false;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(victim))
			return false;
	}

	// Never hurt or fling teammates (friendly fire disabled)
	if (owner > 0 && owner <= MaxClients && IsClientInGame(owner) && victim != owner && GetClientTeam(owner) == GetClientTeam(victim))
		return false;

	// Never hurt or fling players inside their spawn room (e.g. bigcity_winter)
	if (victim != owner && IsClientInSpawnRoom(victim))
		return false;

	return true;
}

int ResolveCannonDamageAttacker(int owner, int victim)
{
	if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner))
		return 0;
	if (owner != victim && GetClientTeam(owner) == GetClientTeam(victim))
		return 0;
	return owner;
}

public Action Hook_CannonPropTouch(int prop, int other)
{
	int ref = EntIndexToEntRef(prop);
	int slot = -1;
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		if (g_FiredProps[i].active && g_FiredProps[i].entRef == ref)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1 || g_FiredProps[slot].detonated)
		return Plugin_Continue;

	int owner = GetClientOfUserId(g_FiredProps[slot].ownerUserId);
	if (other == owner && (GetGameTime() - g_FiredProps[slot].spawnedAt) < 0.25)
		return Plugin_Continue;

	float pos[3];
	GetEntPropVector(prop, Prop_Send, "m_vecOrigin", pos);
	int dim = g_FiredProps[slot].dim;
	PropAmmoType ammo = g_FiredProps[slot].ammoType;

	switch (ammo)
	{
		case Ammo_Barrel, Ammo_PropaneMissile, Ammo_MedkitBomb:
		{
			g_FiredProps[slot].detonated = true;
			float blastRad = (ammo == Ammo_PropaneMissile) ? 260.0 : 230.0;
			float maxDmg   = (ammo == Ammo_MedkitBomb) ? 65.0 : 85.0;
			float kbForce  = (ammo == Ammo_MedkitBomb) ? 950.0 : 720.0;

			TriggerPropBlast(pos, owner, dim, blastRad, maxDmg, kbForce, (ammo != Ammo_MedkitBomb));
			ClearFiredPropSlot(slot);
		}
		case Ammo_SpytechTV:
		{
			if (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && IsClientInDim(other, dim))
			{
				if (!CanCannonHurtVictim(owner, other))
					return Plugin_Continue;
				g_FiredProps[slot].detonated = true;
				EmitSoundToDim(dim, SOUND_ZAP, prop, 0.9, GetRandomInt(95, 120));
				DrawRingInDim(dim, pos, 160.0, 80, 210, 255);
				SDKHooks_TakeDamage(other, prop, ResolveCannonDamageAttacker(owner, other), 55.0, DMG_SHOCK);
				TF2_StunPlayer(other, 2.0, 0.4, TF_STUNFLAGS_SMALLBONK, (owner > 0) ? owner : 0);
				ClearFiredPropSlot(slot);
			}
		}
		case Ammo_ConcretePipe:
		{
			if (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && IsClientInDim(other, dim))
			{
				if (!CanCannonHurtVictim(owner, other))
					return Plugin_Continue;
				float vel[3];
				GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", vel);
				if (GetVectorLength(vel) > 280.0)
				{
					EmitSoundToDim(dim, SOUND_SMASH, prop, 0.9, GetRandomInt(85, 105));
					SDKHooks_TakeDamage(other, prop, ResolveCannonDamageAttacker(owner, other), 75.0, DMG_CRUSH);
					float push[3];
					NormalizeVector(vel, push);
					ScaleVector(push, 850.0);
					push[2] = 420.0;
					TeleportEntity(other, NULL_VECTOR, NULL_VECTOR, push);
				}
			}
		}
	}

	return Plugin_Continue;
}

void TriggerPropBlast(const float pos[3], int owner, int dim, float radius, float maxDmg, float kbForce, bool ignite)
{
	EmitSoundToDim(dim, SOUND_EXPLODE, SOUND_FROM_PLAYER, 0.75, GetRandomInt(88, 112));

	int exp = CreateEntityByName("env_explosion");
	if (exp != -1)
	{
		DispatchKeyValueVector(exp, "origin", pos);
		DispatchKeyValue(exp, "iMagnitude", "0");
		DispatchKeyValue(exp, "iRadiusOverride", "220");
		DispatchSpawn(exp);
		AcceptEntityInput(exp, "Explode");
		AcceptEntityInput(exp, "Kill");
	}

	int physExp = CreateEntityByName("env_physexplosion");
	if (physExp != -1)
	{
		DispatchKeyValue(physExp, "magnitude", "380");
		DispatchKeyValue(physExp, "radius", "280");
		DispatchKeyValue(physExp, "spawnflags", "1");
		DispatchSpawn(physExp);
		TeleportEntity(physExp, pos, NULL_VECTOR, NULL_VECTOR);
		AcceptEntityInput(physExp, "Explode");
		AcceptEntityInput(physExp, "Kill");
	}

	if (ignite)
		DrawRingInDim(dim, pos, radius, 255, 110, 25);
	else
		DrawRingInDim(dim, pos, radius, 110, 255, 130);

	float pPos[3], push[3];

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim))
			continue;
		if (!CanCannonHurtVictim(owner, i))
			continue;

		GetClientAbsOrigin(i, pPos);
		float dist = GetVectorDistance(pPos, pos);
		if (dist > radius)
			continue;

		SubtractVectors(pPos, pos, push);
		if (GetVectorLength(push) < 1.0) { push[0] = 0.0; push[1] = 0.0; push[2] = 1.0; }
		NormalizeVector(push, push);
		ScaleVector(push, kbForce);
		push[2] = 420.0;

		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);

		float dmg = maxDmg * (1.0 - (dist / (radius * 1.25)));
		if (dmg < 20.0) dmg = 20.0;
		SDKHooks_TakeDamage(i, 0, ResolveCannonDamageAttacker(owner, i), dmg, DMG_BLAST | (ignite ? DMG_BURN : 0));
		if (ignite && i != owner)
			TF2_IgnitePlayer(i, (owner > 0) ? owner : i, 2.5);
	}
}

// =========================================================================
// Shared Tick: Viewmodel Sync, Live HUD, and Prop Auto-Cleanup
// =========================================================================

public Action Timer_CannonTick(Handle timer)
{
	float now = GetGameTime();

	// 1. Cleanup expired props
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		if (!g_FiredProps[i].active)
			continue;

		int ent = EntRefToEntIndex(g_FiredProps[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent) || now >= g_FiredProps[i].expiresAt)
		{
			ClearFiredPropSlot(i);
		}
	}

	// 2. Sync Black Box viewmodel & HUD while holding Prop Cannon
	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || IsFakeClient(c))
			continue;

		if (AreCannonAllowed() && IsHoldingPropCannon(c))
		{
			EquipCannonVM(c);
			if (g_hHudSync != null)
			{
				SetHudTextParams(0.65, 0.45, 0.25, 255, 170, 40, 255, 0, 0.0, 0.0, 0.0);
				ShowSyncHudText(c, g_hHudSync,
					"--------------------------------\n     Prop Cannon\n     Ammo: %s\n--------------------------------\n[MOUSE1] Fire Prop\n[MOUSE2] Next Ammo\n[RELOAD] Ammo Menu",
					g_sAmmoNames[g_ClientAmmo[c]]);
			}
		}
		else if (g_iClientVMRef[c] != INVALID_ENT_REFERENCE)
		{
			RemoveCannonVM(c);
		}
	}

	return Plugin_Continue;
}

void DrawRingInDim(int dim, const float pos[3], float radius, int r, int g, int b)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int clients[MAXPLAYERS + 1], cnt = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			clients[cnt++] = i;
	}
	if (cnt == 0)
		return;

	int col[4];
	col[0] = r; col[1] = g; col[2] = b; col[3] = 230;
	TE_SetupBeamRingPoint(pos, 16.0, radius, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.5, 14.0, 0.0, col, 10, 0);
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
