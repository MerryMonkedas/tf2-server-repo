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

#define PLUGIN_VERSION "1.0.0"
#define CANNON_TAG "\x07FF8800[Prop Cannon]\x01"

#define MAX_ACTIVE_PROPS      24
#define MAX_PROPS_PER_PLAYER  6

enum PropAmmoType
{
	Ammo_Off = 0,
	Ammo_Barrel,
	Ammo_ConcretePipe,
	Ammo_PropaneMissile,
	Ammo_MegaBall,
	Ammo_SpytechTV,
	Ammo_MedkitBomb,
	Ammo_Random,
	Ammo_Count
}

static const char g_sAmmoNames[Ammo_Count][] =
{
	"Off",
	"Explosive Barrel",
	"Concrete Pipe (Wrecking Ball)",
	"Propane Rocket Canister",
	"Mega Bouncy Ball",
	"Flying Spytech TV (Zapper)",
	"Surprise Medkit Bomb",
	"Random Chaos (Every Shot!)"
};

static const char g_sAmmoModels[Ammo_Count][] =
{
	"",
	"models/props_badlands/barrel01.mdl",
	"models/props_pipes/concrete_pipe001a.mdl",
	"models/props_junk/propanecanister001a.mdl",
	"models/props_gameplay/ball001.mdl",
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
bool g_bFireOnLeftClick[MAXPLAYERS + 1];
float g_fNextFireTime[MAXPLAYERS + 1];
int g_iLastButtons[MAXPLAYERS + 1];

// Active fired props
FiredPropEntry g_FiredProps[MAX_ACTIVE_PROPS];
Handle g_hCleanupTimer = null;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Prop Cannon",
	author = "Monkedas Server",
	description = "Fire high-velocity explosive, bouncy, and crushing stock-TF2 physics props (!propcannon / !pc)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled      = CreateConVar("sm_propcannon_enabled", "1", "Enable Sandbox Prop Cannon (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvCooldown     = CreateConVar("sm_propcannon_cooldown", "0.85", "Fire cooldown in seconds for regular players", FCVAR_NONE, true, 0.2, true, 10.0);
	g_cvPropLifetime = CreateConVar("sm_propcannon_lifetime", "5.5", "Seconds before fired cannon props auto-despawn", FCVAR_NONE, true, 2.0, true, 15.0);

	RegConsoleCmd("sm_propcannon", Command_PropCannon, "Open Prop Cannon menu or pick ammo: !propcannon [barrel|pipe|propane|ball|tv|medkit|random|off]");
	RegConsoleCmd("sm_pc",         Command_PropCannon, "Open Prop Cannon menu or pick ammo: !pc [barrel|pipe|propane|ball|tv|medkit|random|off]");
	RegConsoleCmd("sm_fireprop",   Command_FireProp,   "Fire one prop immediately from your Prop Cannon");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	for (int i = 1; i <= MAXPLAYERS; i++)
		ResetClient(i);
	for (int i = 0; i < MAX_ACTIVE_PROPS; i++)
	{
		g_FiredProps[i].active = false;
		g_FiredProps[i].entRef = INVALID_ENT_REFERENCE;
	}

	g_hCleanupTimer = CreateTimer(0.35, Timer_CleanupProps, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllFiredProps();
	delete g_hCleanupTimer;
}

public void OnMapStart()
{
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

	ClearAllFiredProps();

	delete g_hCleanupTimer;
	g_hCleanupTimer = CreateTimer(0.35, Timer_CleanupProps, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllFiredProps();
	g_hCleanupTimer = null;
}

public void OnClientPutInServer(int client)
{
	ResetClient(client);
}

public void OnClientDisconnect(int client)
{
	ClearClientFiredProps(client);
	ResetClient(client);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreCannonAllowed())
	{
		ClearAllFiredProps();
		for (int i = 1; i <= MaxClients; i++)
			g_ClientAmmo[i] = Ammo_Off;
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllFiredProps();
}

// =========================================================================
// Helpers & Mode Gating
// =========================================================================

void ResetClient(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;
	g_ClientAmmo[client] = Ammo_Off;
	g_bFireOnLeftClick[client] = true;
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
	return (CheckCommandAccess(client, "sm_propcannon_vip", ADMFLAG_RESERVATION, true)
		|| CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));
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

bool IsHoldingSandboxTool(int client)
{
	int wep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (wep <= MaxClients || !IsValidEntity(wep))
		return false;

	char cls[64];
	GetEntityClassname(wep, cls, sizeof(cls));
	return (StrEqual(cls, "tf_weapon_builder", false)
		|| StrEqual(cls, "tf_weapon_medigun", false)
		|| StrContains(cls, "tf_weapon_pda", false) == 0
		|| StrEqual(cls, "tf_weapon_sapper", false));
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
// Commands & Menu (!propcannon / !pc / !fireprop)
// =========================================================================

public Action Command_PropCannon(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreCannonAllowed())
	{
		PrintToChat(client, "%s Prop Cannon is only available in Sandbox and Trade.", CANNON_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));

		if (StrEqual(arg, "off", false) || StrEqual(arg, "stop", false) || StrEqual(arg, "0", false))
		{
			g_ClientAmmo[client] = Ammo_Off;
			PrintToChat(client, "%s Prop Cannon \x07FF5555OFF\x01.", CANNON_TAG);
			return Plugin_Handled;
		}
		else if (StrContains(arg, "barrel", false) != -1)   g_ClientAmmo[client] = Ammo_Barrel;
		else if (StrContains(arg, "pipe", false) != -1)     g_ClientAmmo[client] = Ammo_ConcretePipe;
		else if (StrContains(arg, "propane", false) != -1 || StrContains(arg, "rocket", false) != -1)
			g_ClientAmmo[client] = Ammo_PropaneMissile;
		else if (StrContains(arg, "ball", false) != -1)     g_ClientAmmo[client] = Ammo_MegaBall;
		else if (StrContains(arg, "tv", false) != -1)       g_ClientAmmo[client] = Ammo_SpytechTV;
		else if (StrContains(arg, "med", false) != -1 || StrContains(arg, "bomb", false) != -1)
			g_ClientAmmo[client] = Ammo_MedkitBomb;
		else if (StrContains(arg, "rand", false) != -1)     g_ClientAmmo[client] = Ammo_Random;
		else
		{
			ShowPropCannonMenu(client);
			return Plugin_Handled;
		}

		PrintToChat(client, "%s Ammo loaded: \x07FFCC00%s\x01! Left-Click (or Middle-Click / !fireprop) to fire!", CANNON_TAG, g_sAmmoNames[g_ClientAmmo[client]]);
		return Plugin_Handled;
	}

	ShowPropCannonMenu(client);
	return Plugin_Handled;
}

public Action Command_FireProp(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreCannonAllowed())
	{
		PrintToChat(client, "%s Prop Cannon is only available in Sandbox and Trade.", CANNON_TAG);
		return Plugin_Handled;
	}

	PropAmmoType ammo = (g_ClientAmmo[client] == Ammo_Off) ? Ammo_Barrel : g_ClientAmmo[client];
	TryFirePropCannon(client, ammo);
	return Plugin_Handled;
}

void ShowPropCannonMenu(int client)
{
	Menu menu = new Menu(Handler_PropCannonMenu);
	menu.SetTitle("Sandbox Prop Cannon (!pc)\nCurrent Ammo: %s\n(Middle-Click or Left-Click to fire!)\n ", g_sAmmoNames[g_ClientAmmo[client]]);

	menu.AddItem("toggle_lmb", g_bFireOnLeftClick[client] ? "[X] Fire on Left-Click (Auto-pauses on PhysGun/ToolGun)" : "[ ] Fire on Left-Click (Middle-Click / !fireprop only)");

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

	menu.AddItem("off", "Turn Off Prop Cannon");
	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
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

	if (StrEqual(info, "toggle_lmb"))
	{
		g_bFireOnLeftClick[client] = !g_bFireOnLeftClick[client];
		ShowPropCannonMenu(client);
		return 0;
	}

	if (StrEqual(info, "off"))
	{
		g_ClientAmmo[client] = Ammo_Off;
		PrintToChat(client, "%s Prop Cannon \x07FF5555OFF\x01.", CANNON_TAG);
		return 0;
	}

	int picked = StringToInt(info);
	if (picked >= 1 && picked < view_as<int>(Ammo_Count))
	{
		g_ClientAmmo[client] = view_as<PropAmmoType>(picked);
		PrintToChat(client, "%s Loaded \x07FFCC00%s\x01! %s",
			CANNON_TAG,
			g_sAmmoNames[picked],
			g_bFireOnLeftClick[client] ? "Left-Click or Middle-Click to fire!" : "Middle-Click or type !fireprop to fire!");
		ShowPropCannonMenu(client);
	}

	return 0;
}

// =========================================================================
// Input Listener (Left-Click / Middle-Click)
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int prev = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	if (g_ClientAmmo[client] == Ammo_Off || !AreCannonAllowed())
		return Plugin_Continue;

	bool pressedMid = ((buttons & IN_ATTACK3) && !(prev & IN_ATTACK3));
	bool pressedLmb = (g_bFireOnLeftClick[client] && (buttons & IN_ATTACK) && !(prev & IN_ATTACK) && !IsHoldingSandboxTool(client));

	if (pressedMid || pressedLmb)
	{
		TryFirePropCannon(client, g_ClientAmmo[client]);
	}

	return Plugin_Continue;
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

	if (ammo == Ammo_Random)
		ammo = view_as<PropAmmoType>(GetRandomInt(view_as<int>(Ammo_Barrel), view_as<int>(Ammo_MedkitBomb)));

	int slot = FindFreePropSlotForClient(client);
	if (slot == -1)
		return;

	float eyePos[3], eyeAng[3], fwd[3], spawnPos[3], launchVel[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

	spawnPos[0] = eyePos[0] + fwd[0] * 58.0;
	spawnPos[1] = eyePos[1] + fwd[1] * 58.0;
	spawnPos[2] = eyePos[2] + fwd[2] * 58.0 - 6.0;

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
			speed = 1650.0;
			scale = 1.05;
			DispatchKeyValue(prop, "massScale", "1.4");
		}
		case Ammo_ConcretePipe:
		{
			speed = 1350.0;
			scale = 0.75;
			DispatchKeyValue(prop, "massScale", "3.0");
		}
		case Ammo_PropaneMissile:
		{
			speed = 2350.0;
			scale = 1.25;
			DispatchKeyValue(prop, "massScale", "0.8");
		}
		case Ammo_MegaBall:
		{
			speed = 1900.0;
			scale = 1.7;
			DispatchKeyValue(prop, "massScale", "0.6");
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

	if (scale != 1.0 && HasEntProp(prop, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(prop, Prop_Send, "m_flModelScale", scale);

	SetEntityRenderMode(prop, RENDER_TRANSCOLOR);
	switch (ammo)
	{
		case Ammo_Barrel:         SetEntityRenderColor(prop, 255, 85, 40, 255);
		case Ammo_PropaneMissile: SetEntityRenderColor(prop, 255, 190, 40, 255);
		case Ammo_MegaBall:       SetEntityRenderColor(prop, GetRandomInt(70, 255), GetRandomInt(70, 255), GetRandomInt(70, 255), 255);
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

	g_FiredProps[slot].active = true;
	g_FiredProps[slot].entRef = EntIndexToEntRef(prop);
	g_FiredProps[slot].ownerUserId = GetClientUserId(client);
	g_FiredProps[slot].dim = dim;
	g_FiredProps[slot].ammoType = ammo;
	g_FiredProps[slot].spawnedAt = now;
	g_FiredProps[slot].expiresAt = now + g_cvPropLifetime.FloatValue;
	g_FiredProps[slot].detonated = false;

	SDKHook(prop, SDKHook_StartTouch, Hook_CannonPropTouch);

	// Firing sound
	if (ammo == Ammo_PropaneMissile)
		EmitSoundToDim(dim, SOUND_FIRE_ROCKET, client, 0.8, GetRandomInt(95, 115));
	else if (ammo == Ammo_MegaBall)
		EmitSoundToDim(dim, SOUND_FIRE_BOING, client, 0.85, GetRandomInt(95, 120));
	else
		EmitSoundToDim(dim, SOUND_FIRE_HEAVY, client, 0.75, GetRandomInt(90, 110));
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
	// Ignore immediate self-touch right after firing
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
				g_FiredProps[slot].detonated = true;
				EmitSoundToDim(dim, SOUND_ZAP, prop, 0.9, GetRandomInt(95, 120));
				DrawRingInDim(dim, pos, 160.0, 80, 210, 255);
				if (GetEntProp(other, Prop_Data, "m_takedamage") != 0)
					SDKHooks_TakeDamage(other, prop, (owner > 0) ? owner : 0, 55.0, DMG_SHOCK);
				TF2_StunPlayer(other, 2.0, 0.4, TF_STUNFLAGS_SMALLBONK, (owner > 0) ? owner : 0);
				ClearFiredPropSlot(slot);
			}
		}
		case Ammo_MegaBall:
		{
			if (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && IsClientInDim(other, dim))
			{
				float pPos[3], push[3];
				GetClientAbsOrigin(other, pPos);
				SubtractVectors(pPos, pos, push);
				NormalizeVector(push, push);
				ScaleVector(push, 1050.0);
				push[2] = 520.0;
				TeleportEntity(other, NULL_VECTOR, NULL_VECTOR, push);
				EmitSoundToDim(dim, SOUND_FIRE_BOING, prop, 0.85, GetRandomInt(100, 130));
			}
		}
		case Ammo_ConcretePipe:
		{
			if (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && IsClientInDim(other, dim))
			{
				float vel[3];
				GetEntPropVector(prop, Prop_Data, "m_vecAbsVelocity", vel);
				if (GetVectorLength(vel) > 280.0)
				{
					EmitSoundToDim(dim, SOUND_SMASH, prop, 0.9, GetRandomInt(85, 105));
					if (GetEntProp(other, Prop_Data, "m_takedamage") != 0)
						SDKHooks_TakeDamage(other, prop, (owner > 0) ? owner : 0, 75.0, DMG_CRUSH);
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

	// Physics impulse to knock over nearby contraptions & props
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
	int ownerTeam = (owner > 0 && IsClientInGame(owner)) ? GetClientTeam(owner) : 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim))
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

		// Respect team-safety (damage enemies or self only) and godmode
		if ((i == owner || ownerTeam == 0 || GetClientTeam(i) != ownerTeam) && GetEntProp(i, Prop_Data, "m_takedamage") != 0)
		{
			float dmg = maxDmg * (1.0 - (dist / (radius * 1.25)));
			if (dmg < 20.0) dmg = 20.0;
			SDKHooks_TakeDamage(i, 0, (owner > 0) ? owner : 0, dmg, DMG_BLAST | (ignite ? DMG_BURN : 0));
			if (ignite && i != owner)
				TF2_IgnitePlayer(i, (owner > 0) ? owner : i, 2.5);
		}
	}
}

public Action Timer_CleanupProps(Handle timer)
{
	float now = GetGameTime();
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
