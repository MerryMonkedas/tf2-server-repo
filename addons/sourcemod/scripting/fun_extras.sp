#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#tryinclude <forge_economy>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox native so spawned Jump Pads can be moved with the Physics Gun
native bool Build_RegisterEntityOwner(int entity_index, int client_index, bool Doll = false, bool Phys = false);

#define PLUGIN_VERSION "1.0.0"
#define FUN_TAG "\x07FFAA00[Fun Extras]\x01"

#define MAX_JUMP_PADS 32
#define MAX_PADS_REGULAR 2
#define MAX_PADS_VIP 5

#define JUMPPAD_MODEL "models/props_gameplay/cap_point_base.mdl"
#define JUMPPAD_SOUND "weapons/bumper_car_jump.wav"
#define MULTIJUMP_SOUND "player/pl_scout_jump1.wav"
#define AFK_ANNOT_BASE_ID 77000
#define AFK_TAG "\x0733CCFF[AFK]\x01"

// =========================================================================
// Data Structures
// =========================================================================

enum struct HomingEntry
{
	int entRef;
	int ownerUserId;
	int ownerTeam;
	float createdAt;
}

enum struct JumpPadEntry
{
	bool active;
	int entRef;
	int ownerUserId;
	float origin[3];
	float launchVel[3];
}

enum RagdollMode
{
	Ragdoll_Normal = 0,
	Ragdoll_Yeet5x,
	Ragdoll_MegaYeet15x,
	Ragdoll_SpaceProgram,
	Ragdoll_MoonGravity
}

enum KillEffectType
{
	KillFX_Off = 0,
	KillFX_CombineDissolve,
	KillFX_HeavyDissolve,
	KillFX_CoreDissolve,
	KillFX_GoldStatue,
	KillFX_IceStatue
}

// =========================================================================
// Globals
// =========================================================================

ConVar g_cvEnabled;

// Cookies
Cookie g_hCookieMultiJump = null;
Cookie g_hCookieKS = null;
Cookie g_hCookieRagdoll = null;
Cookie g_hCookieKillEffect = null;

// Per-client state
bool g_bHoming[MAXPLAYERS + 1];
int g_iMultiJumpMax[MAXPLAYERS + 1]; // 0 = off, >0 = extra jumps, -1 = unlimited
int g_iAirJumpsUsed[MAXPLAYERS + 1];
int g_iLastButtons[MAXPLAYERS + 1];

int g_iKsTier[MAXPLAYERS + 1];       // 0..999 killstreak count

RagdollMode g_RagdollMode[MAXPLAYERS + 1];
RagdollMode g_PendingRagdollMode[MAXPLAYERS + 1];
float g_fPendingRagdollDir[MAXPLAYERS + 1][3];

KillEffectType g_KillEffect[MAXPLAYERS + 1];
float g_fNextAirstrike[MAXPLAYERS + 1];

float g_fNextPadBounce[MAXPLAYERS + 1];

bool g_bIsAfk[MAXPLAYERS + 1];
char g_sAfkReason[MAXPLAYERS + 1][48];

// World lists
ArrayList g_aHomingProjectiles = null;
JumpPadEntry g_JumpPads[MAX_JUMP_PADS];
Handle g_hPadTimer = null;
Handle g_hAfkTimer = null;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "Fun Extras Pack",
	author = "Monkedas Server",
	description = "Homing projectiles, Multi-Jump, Pro Killstreaks, Yeet Ragdolls, Jump Pads, Kill Effects, Airstrike, and Floating AFK",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("FunExtras_IsClientAFK", Native_FunExtras_IsClientAFK);
	RegPluginLibrary("fun_extras");

	MarkNativeAsOptional("Build_RegisterEntityOwner");
	MarkNativeAsOptional("Core_IsFriendlyMode");
	MarkNativeAsOptional("Core_IsGodMode");
	return APLRes_Success;
}

public int Native_FunExtras_IsClientAFK(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return 0;
	return g_bIsAfk[client] ? 1 : 0;
}

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_funextras_enabled", "1", "Enable Fun Extras Pack (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	// Commands
	RegConsoleCmd("sm_homing", Command_Homing, "Toggle homing projectiles (VIP/Admin; Admins: !homing [target] [0|1|toggle])");
	RegConsoleCmd("sm_multijump", Command_MultiJump, "Configure multi-jump count");
	RegConsoleCmd("sm_mj", Command_MultiJump, "Configure multi-jump count");
	RegConsoleCmd("sm_ks", Command_Killstreak, "Set your killstreak counter: /ks <amount>");
	RegConsoleCmd("sm_killstreak", Command_Killstreak, "Set your killstreak counter: /ks <amount>");
	RegConsoleCmd("sm_ragdoll", Command_Ragdoll, "Configure Yeet Ragdoll physics");
	RegConsoleCmd("sm_jumppad", Command_JumpPad, "Spawn a booster jump pad");
	RegConsoleCmd("sm_pad", Command_JumpPad, "Spawn a booster jump pad");
	RegConsoleCmd("sm_clearpads", Command_ClearPads, "Remove your spawned jump pads");
	RegConsoleCmd("sm_afk", Command_Afk, "Toggle floating AFK status above your head: /afk [reason]");
	RegConsoleCmd("sm_killeffect", Command_KillEffect, "Choose your Sci-Fi / Statue ragdoll kill effect");
	RegConsoleCmd("sm_dissolve", Command_KillEffect, "Choose your Sci-Fi / Statue ragdoll kill effect");
	RegConsoleCmd("sm_airstrike", Command_Airstrike, "Call in a Tactical Airstrike Beacon (VIP/Admin/Low-Pop)");

	// Cookies
	g_hCookieMultiJump = RegClientCookie("fun_multijump", "Saved Multi-Jump count", CookieAccess_Public);
	g_hCookieKS = RegClientCookie("fun_ks_prefs", "Saved Pro Killstreak sheen:effect:tier", CookieAccess_Public);
	g_hCookieRagdoll = RegClientCookie("fun_ragdoll_mode", "Saved Yeet Ragdoll mode", CookieAccess_Public);
	g_hCookieKillEffect = RegClientCookie("sm_l4d2_killeffect", "Preferred ragdoll kill effect (0-5)", CookieAccess_Public);

	// Events
	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Pre);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_aHomingProjectiles = new ArrayList(sizeof(HomingEntry));

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientState(i);
		if (IsClientInGame(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_FunOnTakeDamage);
			if (!IsFakeClient(i) && AreClientCookiesCached(i))
			{
				LoadClientCookies(i);
			}
		}
	}

	// Support hot-reloading mid-map without needing a map change
	g_hPadTimer = CreateTimer(0.1, Timer_JumpPadTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hAfkTimer = CreateTimer(4.0, Timer_RefreshAfkAnnotations, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bIsAfk[i])
			ClearClientAfk(i, false);
	}
	ClearAllJumpPads();
	delete g_hPadTimer;
	delete g_hAfkTimer;
	delete g_aHomingProjectiles;
}

public void OnMapStart()
{
	PrecacheModel(JUMPPAD_MODEL, true);
	PrecacheSound(JUMPPAD_SOUND, true);
	PrecacheSound(MULTIJUMP_SOUND, true);
	PrecacheSound("ambient/energy/zap1.wav", true);
	PrecacheSound("ambient/explosions/explode_1.wav", true);
	PrecacheSound("ambient/alarms/klaxon1.wav", true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laser.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	for (int i = 1; i <= MAXPLAYERS; i++)
		g_fNextAirstrike[i] = 0.0;

	if (g_aHomingProjectiles != null)
		g_aHomingProjectiles.Clear();

	ClearAllJumpPads();

	delete g_hPadTimer;
	g_hPadTimer = CreateTimer(0.1, Timer_JumpPadTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	delete g_hAfkTimer;
	g_hAfkTimer = CreateTimer(4.0, Timer_RefreshAfkAnnotations, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	if (g_aHomingProjectiles != null)
		g_aHomingProjectiles.Clear();
	ClearAllJumpPads();
	g_hPadTimer = null;
	g_hAfkTimer = null;
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_FunOnTakeDamage);
}

public void OnClientCookiesCached(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	LoadClientCookies(client);
	if (IsClientInGame(client) && IsPlayerAlive(client))
	{
		ApplyKillstreakToClient(client);
	}
}

public void OnClientDisconnect(int client)
{
	if (g_bIsAfk[client])
		HideAfkAnnotation(client);
	ClearClientJumpPads(client);
	ResetClientState(client);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreGameplayToysAllowed())
	{
		ClearAllJumpPads();
		for (int i = 1; i <= MaxClients; i++)
		{
			g_bHoming[i] = false;
		}
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllJumpPads();
	if (g_aHomingProjectiles != null)
		g_aHomingProjectiles.Clear();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
	{
		g_iAirJumpsUsed[client] = 0;
		if (g_bIsAfk[client] && IsClientInGame(client))
		{
			SetEntityRenderMode(client, RENDER_TRANSCOLOR);
			SetEntityRenderColor(client, 180, 210, 255, 165);
			ShowAfkAnnotation(client);
		}
	}
}

public void Event_PostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_iKsTier[client] > 0)
	{
		RequestFrame(Frame_ApplyKillstreak, GetClientUserId(client));
	}
}

public void Frame_ApplyKillstreak(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
	{
		ApplyKillstreakToClient(client);
	}
}

// =========================================================================
// Helpers & Gating
// =========================================================================

void ResetClientState(int client)
{
	g_bHoming[client] = false;
	g_iMultiJumpMax[client] = 0;
	g_iAirJumpsUsed[client] = 0;
	g_iLastButtons[client] = 0;
	g_iKsTier[client] = 0;
	g_RagdollMode[client] = Ragdoll_Normal;
	g_PendingRagdollMode[client] = Ragdoll_Normal;
	g_KillEffect[client] = KillFX_Off;
	g_fNextAirstrike[client] = 0.0;
	g_fNextPadBounce[client] = 0.0;
	g_bIsAfk[client] = false;
	g_sAfkReason[client][0] = '\0';
}

void LoadClientCookies(int client)
{
	char val[32];

	if (g_hCookieMultiJump != null)
	{
		val[0] = '\0';
		GetClientCookie(client, g_hCookieMultiJump, val, sizeof(val));
		int mj = StringToInt(val);
		if (mj == -1 && !IsVipOrAdmin(client))
			mj = 5;
		if (mj < -1 || mj > 10)
			mj = 0;
		g_iMultiJumpMax[client] = mj;
	}

	if (g_hCookieKS != null)
	{
		val[0] = '\0';
		GetClientCookie(client, g_hCookieKS, val, sizeof(val));
		if (val[0] != '\0')
		{
			int tier = 0;
			if (StrContains(val, ":") != -1)
			{
				char parts[3][12];
				if (ExplodeString(val, ":", parts, 3, sizeof(parts[])) == 3)
					tier = StringToInt(parts[2]);
			}
			else
			{
				tier = StringToInt(val);
			}
			if (tier < 0) tier = 0;
			if (tier > 999) tier = 999;
			g_iKsTier[client] = tier;
		}
	}

	if (g_hCookieRagdoll != null)
	{
		val[0] = '\0';
		GetClientCookie(client, g_hCookieRagdoll, val, sizeof(val));
		int rm = StringToInt(val);
		if (rm < 0 || rm > view_as<int>(Ragdoll_MoonGravity))
			rm = 0;
		g_RagdollMode[client] = view_as<RagdollMode>(rm);
	}

	if (g_hCookieKillEffect != null)
	{
		val[0] = '\0';
		GetClientCookie(client, g_hCookieKillEffect, val, sizeof(val));
		int fx = StringToInt(val);
		if (fx < 0 || fx > view_as<int>(KillFX_IceStatue))
			fx = 0;
		g_KillEffect[client] = view_as<KillEffectType>(fx);
	}
}

void SaveKsCookie(int client)
{
	if (g_hCookieKS == null || !AreClientCookiesCached(client))
		return;
	char buf[16];
	IntToString(g_iKsTier[client], buf, sizeof(buf));
	SetClientCookie(client, g_hCookieKS, buf);
}

bool IsRestrictedMode()
{
	if (!LibraryExists("server_core"))
		return false;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return (StrEqual(mode, "deathrun", false)
		|| StrEqual(mode, "prophunt", false)
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "dodgeball", false)
		|| StrEqual(mode, "jailbreak", false)
		|| StrEqual(mode, "microtf2", false)
		|| StrEqual(mode, "zi", false)
		|| StrEqual(mode, "smashbros", false)
		|| StrEqual(mode, "bowling", false)
		|| StrEqual(mode, "surf", false));
}

bool AreGameplayToysAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;
	return !IsRestrictedMode();
}

bool IsSandboxOrLowPop()
{
	if (!LibraryExists("server_core"))
		return true;

	if (Core_IsLowPopActive())
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	return (StrEqual(mode, "sandbox", false) || StrEqual(mode, "trade", false) || StrEqual(mode, "idle", false));
}

bool IsVipOrAdmin(int client)
{
	// Gameplay-altering perks are Admin-only (VIP is 100% cosmetic-only)
	return CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
}

// =========================================================================
// 1. Homing Projectiles (!homing)
// =========================================================================

public Action Command_Homing(int client, int args)
{
	bool isAdmin = (client == 0 || CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));

	if (client > 0 && !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreGameplayToysAllowed())
	{
		ReplyToCommand(client, "[Fun] Homing Projectiles are disabled in this gamemode.");
		return Plugin_Handled;
	}

	if (!isAdmin)
	{
		PrintToChat(client, "%s Homing Projectiles is restricted to \x03Admins\x01.", FUN_TAG);
		return Plugin_Handled;
	}

	// Admin targeting: !homing <target> [0|1|on|off|toggle]
	if (isAdmin && args >= 1)
	{
		char targetArg[64];
		GetCmdArg(1, targetArg, sizeof(targetArg));

		int mode = -1; // -1 = toggle, 0 = off, 1 = on
		if (args >= 2)
		{
			char stateArg[16];
			GetCmdArg(2, stateArg, sizeof(stateArg));
			if (StrEqual(stateArg, "1") || StrEqual(stateArg, "on", false) || StrEqual(stateArg, "true", false))
				mode = 1;
			else if (StrEqual(stateArg, "0") || StrEqual(stateArg, "off", false) || StrEqual(stateArg, "false", false))
				mode = 0;
		}
		else if (client > 0 && (StrEqual(targetArg, "1") || StrEqual(targetArg, "on", false) || StrEqual(targetArg, "0") || StrEqual(targetArg, "off", false)))
		{
			g_bHoming[client] = (StrEqual(targetArg, "1") || StrEqual(targetArg, "on", false));
			PrintToChat(client, "%s Homing Projectiles: %s", FUN_TAG, g_bHoming[client] ? "\x0700FF66ENABLED\x01" : "\x07FF5555DISABLED\x01");
			return Plugin_Handled;
		}

		char targetName[MAX_TARGET_LENGTH];
		int targetList[MAXPLAYERS];
		bool tnIsMl;
		int count = ProcessTargetString(targetArg, client, targetList, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
		if (count <= 0)
		{
			ReplyToTargetError(client, count);
			return Plugin_Handled;
		}

		bool lastState = false;
		for (int i = 0; i < count; i++)
		{
			int target = targetList[i];
			if (!IsClientInGame(target))
				continue;
			bool next = (mode == -1) ? !g_bHoming[target] : (mode == 1);
			g_bHoming[target] = next;
			lastState = next;
			if (target != client)
				PrintToChat(target, "%s An admin %s your Homing Projectiles.", FUN_TAG, next ? "\x0700FF66ENABLED\x01" : "\x07FF5555DISABLED\x01");
		}

		if (mode == -1 && count > 1)
			ReplyToCommand(client, "[Fun] Toggled Homing Projectiles for %s (%d players).", targetName, count);
		else
			ReplyToCommand(client, "[Fun] Homing Projectiles %s for %s.", lastState ? "ENABLED" : "DISABLED", targetName);
		return Plugin_Handled;
	}

	if (client <= 0)
	{
		ReplyToCommand(client, "[Fun] Usage: sm_homing <target> [0|1|toggle]");
		return Plugin_Handled;
	}

	g_bHoming[client] = !g_bHoming[client];
	PrintToChat(client, "%s Homing Projectiles: %s", FUN_TAG, g_bHoming[client] ? "\x0700FF66ENABLED\x01" : "\x07FF5555DISABLED\x01");
	return Plugin_Handled;
}

static bool IsHomingClassname(const char[] classname)
{
	return (StrEqual(classname, "tf_projectile_rocket")
		|| StrEqual(classname, "tf_projectile_sentryrocket")
		|| StrEqual(classname, "tf_projectile_flare")
		|| StrEqual(classname, "tf_projectile_arrow")
		|| StrEqual(classname, "tf_projectile_energy_ball")
		|| StrEqual(classname, "tf_projectile_energy_ring")
		|| StrEqual(classname, "tf_projectile_healing_bolt")
		|| StrEqual(classname, "tf_projectile_pipe"));
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients || !g_cvEnabled.BoolValue)
		return;

	if (StrEqual(classname, "tf_ragdoll"))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_RagdollSpawnPost);
		return;
	}

	if (AreGameplayToysAllowed() && IsHomingClassname(classname))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
	}
}

public void Hook_ProjectileSpawnPost(int entity)
{
	if (!IsValidEntity(entity) || g_aHomingProjectiles == null)
		return;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(entity, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hThrower");

	if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner) || !g_bHoming[owner])
		return;

	HomingEntry entry;
	entry.entRef = EntIndexToEntRef(entity);
	entry.ownerUserId = GetClientUserId(owner);
	entry.ownerTeam = GetClientTeam(owner);
	entry.createdAt = GetGameTime();
	g_aHomingProjectiles.PushArray(entry);
}

public void OnGameFrame()
{
	if (g_aHomingProjectiles == null || g_aHomingProjectiles.Length == 0)
		return;

	if (!AreGameplayToysAllowed())
	{
		g_aHomingProjectiles.Clear();
		return;
	}

	float now = GetGameTime();
	HomingEntry entry;

	for (int i = g_aHomingProjectiles.Length - 1; i >= 0; i--)
	{
		g_aHomingProjectiles.GetArray(i, entry);
		int ent = EntRefToEntIndex(entry.entRef);

		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent) || (now - entry.createdAt) > 10.0)
		{
			g_aHomingProjectiles.Erase(i);
			continue;
		}

		float projPos[3], projVel[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", projPos);
		GetEntPropVector(ent, Prop_Data, "m_vecAbsVelocity", projVel);

		float speed = GetVectorLength(projVel);
		if (speed < 50.0)
			continue;
		if (speed > 2600.0)
			speed = 2600.0;

		int target = FindHomingTarget(ent, projPos, entry.ownerTeam, 1800.0);
		if (target <= 0)
			continue;

		float targetPos[3];
		GetClientAbsOrigin(target, targetPos);
		targetPos[2] += 42.0;

		float desiredDir[3], curDir[3], newDir[3];
		MakeVectorFromPoints(projPos, targetPos, desiredDir);
		NormalizeVector(desiredDir, desiredDir);

		curDir = projVel;
		NormalizeVector(curDir, curDir);

		// Smooth turn rate (0.14 per tick)
		const float turn = 0.14;
		newDir[0] = curDir[0] + (desiredDir[0] - curDir[0]) * turn;
		newDir[1] = curDir[1] + (desiredDir[1] - curDir[1]) * turn;
		newDir[2] = curDir[2] + (desiredDir[2] - curDir[2]) * turn;
		NormalizeVector(newDir, newDir);

		float newVel[3], newAng[3];
		newVel[0] = newDir[0] * speed;
		newVel[1] = newDir[1] * speed;
		newVel[2] = newDir[2] * speed;
		GetVectorAngles(newDir, newAng);

		TeleportEntity(ent, NULL_VECTOR, newAng, newVel);
	}
}

int FindHomingTarget(int projEnt, const float origin[3], int ownerTeam, float maxDist)
{
	int best = -1;
	float bestDistSq = maxDist * maxDist;
	float targetPos[3];
	bool hasCore = LibraryExists("server_core");
	bool hasFriendly = hasCore && (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available);
	bool hasGod = hasCore && (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		int team = GetClientTeam(i);
		if (team < 2 || team == ownerTeam)
			continue;
		if (TF2_IsPlayerInCondition(i, TFCond_Cloaked) || TF2_IsPlayerInCondition(i, TFCond_Ubercharged))
			continue;
		if (g_bIsAfk[i] || GetEntProp(i, Prop_Data, "m_takedamage") == 0)
			continue;
		if (hasFriendly && Core_IsFriendlyMode(i))
			continue;
		if (hasGod && Core_IsGodMode(i))
			continue;
		if (!Dim_IsSameDimension(i, projEnt))
			continue;

		GetClientAbsOrigin(i, targetPos);
		targetPos[2] += 42.0;

		float distSq = GetVectorDistance(origin, targetPos, true);
		if (distSq >= bestDistSq)
			continue;

		Handle tr = TR_TraceRayFilterEx(origin, targetPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		bool hitWorld = TR_DidHit(tr);
		delete tr;

		if (!hitWorld)
		{
			bestDistSq = distSq;
			best = i;
		}
	}
	return best;
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}

// =========================================================================
// 2. Multi-Jump (!multijump / !mj)
// =========================================================================

public Action Command_MultiJump(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreGameplayToysAllowed())
	{
		PrintToChat(client, "%s Multi-Jump is disabled in this gamemode.", FUN_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		int count = StringToInt(arg);
		if (StrEqual(arg, "off", false) || count <= 0)
			SetClientMultiJump(client, 0);
		else if (StrEqual(arg, "inf", false) || StrEqual(arg, "unlimited", false))
			SetClientMultiJump(client, IsVipOrAdmin(client) ? -1 : 10);
		else
		{
			if (count > 10) count = 10;
			SetClientMultiJump(client, count);
		}
		return Plugin_Handled;
	}

	DisplayMultiJumpMenu(client);
	return Plugin_Handled;
}

void DisplayMultiJumpMenu(int client)
{
	Menu menu = new Menu(Handler_MultiJumpMenu);
	char curLabel[32];
	if (g_iMultiJumpMax[client] == -1)
		strcopy(curLabel, sizeof(curLabel), "Unlimited");
	else if (g_iMultiJumpMax[client] == 0)
		strcopy(curLabel, sizeof(curLabel), "Off");
	else
		FormatEx(curLabel, sizeof(curLabel), "+%d Extra", g_iMultiJumpMax[client]);

	menu.SetTitle("Multi-Jump (Extra Air Jumps)\nCurrent: %s", curLabel);

	menu.AddItem("0", g_iMultiJumpMax[client] == 0 ? "[X] Off" : "Off");
	menu.AddItem("2", g_iMultiJumpMax[client] == 2 ? "[X] 2 Extra Jumps" : "2 Extra Jumps");
	menu.AddItem("3", g_iMultiJumpMax[client] == 3 ? "[X] 3 Extra Jumps" : "3 Extra Jumps");
	menu.AddItem("5", g_iMultiJumpMax[client] == 5 ? "[X] 5 Extra Jumps" : "5 Extra Jumps");
	menu.AddItem("10", g_iMultiJumpMax[client] == 10 ? "[X] 10 Extra Jumps" : "10 Extra Jumps");
	if (IsVipOrAdmin(client))
	{
		menu.AddItem("-1", g_iMultiJumpMax[client] == -1 ? "[X] Unlimited (Admin)" : "Unlimited (Admin)");
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_MultiJumpMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		SetClientMultiJump(client, StringToInt(info));
	}
	return 0;
}

void SetClientMultiJump(int client, int count)
{
	g_iMultiJumpMax[client] = count;
	if (g_hCookieMultiJump != null && AreClientCookiesCached(client))
	{
		char buf[8];
		IntToString(count, buf, sizeof(buf));
		SetClientCookie(client, g_hCookieMultiJump, buf);
	}

	if (count == 0)
		PrintToChat(client, "%s Multi-Jump: \x07FF5555OFF\x01", FUN_TAG);
	else if (count == -1)
		PrintToChat(client, "%s Multi-Jump: \x0700FF66Unlimited\x01", FUN_TAG);
	else
		PrintToChat(client, "%s Multi-Jump: \x0700FF66+%d extra air jumps\x01", FUN_TAG, count);
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int prevButtons = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	if (g_iMultiJumpMax[client] == 0 || !AreGameplayToysAllowed())
		return Plugin_Continue;

	int flags = GetEntityFlags(client);
	MoveType mt = GetEntityMoveType(client);
	int water = GetEntProp(client, Prop_Send, "m_nWaterLevel");

	if ((flags & FL_ONGROUND) || mt == MOVETYPE_LADDER || mt == MOVETYPE_NOCLIP || water >= 2)
	{
		g_iAirJumpsUsed[client] = 0;
		return Plugin_Continue;
	}

	// Rising edge of IN_JUMP while airborne
	if ((buttons & IN_JUMP) && !(prevButtons & IN_JUMP))
	{
		// Let Scout use his natural double jump first
		if (TF2_GetPlayerClass(client) == TFClass_Scout && GetEntProp(client, Prop_Send, "m_iAirDash") < 1)
			return Plugin_Continue;

		if (g_iMultiJumpMax[client] == -1 || g_iAirJumpsUsed[client] < g_iMultiJumpMax[client])
		{
			g_iAirJumpsUsed[client]++;
			float curVel[3];
			GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
			curVel[2] = 310.0;
			TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, curVel);
			EmitSoundToClient(client, MULTIJUMP_SOUND, client, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.45);
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// 3. Killstreak Counter (!ks <amount>)
// =========================================================================

public Action Command_Killstreak(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x07FFD700/ks <amount>\x01 (0-999, e.g. /ks 10). Current: \x07FFD700%d\x01. (Use \x07FFD700/loadout\x01 for sheens & killstreakers!)", FUN_TAG, g_iKsTier[client]);
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	int amount = StringToInt(arg);
	if (amount < 0) amount = 0;
	if (amount > 999) amount = 999;

	g_iKsTier[client] = amount;
	SaveKsCookie(client);
	ApplyKillstreakToClient(client);

	if (amount == 0)
		PrintToChat(client, "%s Killstreak counter reset to \x07FFD7000\x01.", FUN_TAG);
	else
		PrintToChat(client, "%s Killstreak set to \x07FFD700%d\x01!", FUN_TAG, amount);

	return Plugin_Handled;
}

void ApplyKillstreakToClient(int client)
{
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int tier = g_iKsTier[client];
	for (int s = 0; s < 4; s++)
	{
		SetEntProp(client, Prop_Send, "m_nStreaks", tier, _, s);
	}
}

// =========================================================================
// 4. Yeet Ragdolls (!ragdoll)
// =========================================================================

public Action Command_Ragdoll(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	Menu menu = new Menu(Handler_RagdollMenu);
	menu.SetTitle("Yeet Ragdoll Physics\nApplies to players you frag (and your own deaths):");
	menu.AddItem("0", g_RagdollMode[client] == Ragdoll_Normal ? "[X] Normal" : "Normal");
	menu.AddItem("1", g_RagdollMode[client] == Ragdoll_Yeet5x ? "[X] Yeet (5x Launch)" : "Yeet (5x Launch)");
	menu.AddItem("2", g_RagdollMode[client] == Ragdoll_MegaYeet15x ? "[X] Mega Yeet (15x Launch)" : "Mega Yeet (15x Launch)");
	menu.AddItem("3", g_RagdollMode[client] == Ragdoll_SpaceProgram ? "[X] Space Program (Straight Up)" : "Space Program (Straight Up)");
	menu.AddItem("4", g_RagdollMode[client] == Ragdoll_MoonGravity ? "[X] Moon Gravity (Floaty)" : "Moon Gravity (Floaty)");
	menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

public int Handler_RagdollMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		int mode = StringToInt(info);
		g_RagdollMode[client] = view_as<RagdollMode>(mode);

		if (g_hCookieRagdoll != null && AreClientCookiesCached(client))
			SetClientCookie(client, g_hCookieRagdoll, info);

		static const char modeNames[][] = { "Normal", "Yeet 5x", "Mega Yeet 15x", "Space Program", "Moon Gravity" };
		PrintToChat(client, "%s Ragdoll physics set to \x07FFD700%s\x01.", FUN_TAG, modeNames[mode]);
	}
	return 0;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));

	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
		return;

	// Trigger Sci-Fi / Statue Kill Effect if attacker has one enabled
	if (g_cvEnabled.BoolValue && attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker))
	{
		KillEffectType fx = g_KillEffect[attacker];
		if (fx != KillFX_Off)
		{
			float deathPos[3];
			GetClientAbsOrigin(victim, deathPos);

			DataPack pack = new DataPack();
			pack.WriteCell(event.GetInt("userid"));
			pack.WriteCell(view_as<int>(fx));
			pack.WriteCell(GetClientTeam(victim));
			pack.WriteCell(view_as<int>(TF2_GetPlayerClass(victim)));
			pack.WriteFloat(deathPos[0]);
			pack.WriteFloat(deathPos[1]);
			pack.WriteFloat(deathPos[2]);
			RequestFrame(Frame_ApplyKillEffectRagdoll, pack);
		}
	}

	RagdollMode mode = Ragdoll_Normal;
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && g_RagdollMode[attacker] != Ragdoll_Normal)
		mode = g_RagdollMode[attacker];
	else if (g_RagdollMode[victim] != Ragdoll_Normal)
		mode = g_RagdollMode[victim];

	g_PendingRagdollMode[victim] = mode;
	if (mode == Ragdoll_Normal)
		return;

	float vPos[3], aPos[3], dir[3];
	GetClientAbsOrigin(victim, vPos);
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker))
	{
		GetClientAbsOrigin(attacker, aPos);
		MakeVectorFromPoints(aPos, vPos, dir);
	}
	else
	{
		float ang[3];
		GetClientEyeAngles(victim, ang);
		GetAngleVectors(ang, dir, NULL_VECTOR, NULL_VECTOR);
	}

	dir[2] = 0.0;
	if (GetVectorLength(dir) < 0.01)
	{
		dir[0] = 1.0;
		dir[1] = 0.0;
	}
	NormalizeVector(dir, dir);
	g_fPendingRagdollDir[victim] = dir;
}

public void Hook_RagdollSpawnPost(int entity)
{
	if (!IsValidEntity(entity))
		return;

	int victim = -1;
	if (HasEntProp(entity, Prop_Send, "m_hPlayer"))
		victim = GetEntPropEnt(entity, Prop_Send, "m_hPlayer");
	else if (HasEntProp(entity, Prop_Send, "m_iPlayerIndex"))
		victim = GetEntProp(entity, Prop_Send, "m_iPlayerIndex");
	if (victim <= 0 || victim > MaxClients)
		return;

	RagdollMode mode = g_PendingRagdollMode[victim];
	g_PendingRagdollMode[victim] = Ragdoll_Normal;

	float dir[3];
	if (mode == Ragdoll_Normal && IsClientInGame(victim) && g_RagdollMode[victim] != Ragdoll_Normal)
	{
		// Fallback when tf_ragdoll spawns before player_death (e.g., killbind / suicide)
		mode = g_RagdollMode[victim];
		float ang[3];
		GetClientEyeAngles(victim, ang);
		GetAngleVectors(ang, dir, NULL_VECTOR, NULL_VECTOR);
		dir[2] = 0.0;
		if (GetVectorLength(dir) < 0.01)
		{
			dir[0] = 1.0;
			dir[1] = 0.0;
		}
		NormalizeVector(dir, dir);
	}
	else
	{
		dir = g_fPendingRagdollDir[victim];
	}

	if (mode == Ragdoll_Normal)
		return;

	// Don't override Golden or Ice statues from Extra Toys
	if (GetEntProp(entity, Prop_Send, "m_bGoldRagdoll") || GetEntProp(entity, Prop_Send, "m_bIceRagdoll"))
		return;

	float force[3], initVel[3];

	switch (mode)
	{
		case Ragdoll_Yeet5x:
		{
			force[0] = dir[0] * 18000.0;
			force[1] = dir[1] * 18000.0;
			force[2] = 9000.0;
			initVel[0] = dir[0] * 900.0;
			initVel[1] = dir[1] * 900.0;
			initVel[2] = 450.0;
		}
		case Ragdoll_MegaYeet15x:
		{
			force[0] = dir[0] * 60000.0;
			force[1] = dir[1] * 60000.0;
			force[2] = 28000.0;
			initVel[0] = dir[0] * 2400.0;
			initVel[1] = dir[1] * 2400.0;
			initVel[2] = 1100.0;
		}
		case Ragdoll_SpaceProgram:
		{
			force[0] = dir[0] * 4000.0;
			force[1] = dir[1] * 4000.0;
			force[2] = 80000.0;
			initVel[0] = dir[0] * 250.0;
			initVel[1] = dir[1] * 250.0;
			initVel[2] = 2800.0;
		}
		case Ragdoll_MoonGravity:
		{
			force[0] = dir[0] * 1500.0;
			force[1] = dir[1] * 1500.0;
			force[2] = 3500.0;
			initVel[0] = dir[0] * 120.0;
			initVel[1] = dir[1] * 120.0;
			initVel[2] = 320.0;
		}
	}

	SetEntPropVector(entity, Prop_Send, "m_vecForce", force);
	SetEntPropVector(entity, Prop_Send, "m_vecInitialVelocity", initVel);
}

// =========================================================================
// 5. Spawnable Jump Pads (!jumppad / !pad / !clearpads)
// =========================================================================

public Action Command_JumpPad(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreGameplayToysAllowed())
	{
		PrintToChat(client, "%s Jump Pads are disabled in this gamemode.", FUN_TAG);
		return Plugin_Handled;
	}

	if (!IsSandboxOrLowPop() && !IsVipOrAdmin(client))
	{
		PrintToChat(client, "%s Jump Pads are available in Sandbox, Trade, or for Admins.", FUN_TAG);
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_JumpPadMenu);
	int owned = CountClientJumpPads(client);
	int cap = IsVipOrAdmin(client) ? MAX_PADS_VIP : MAX_PADS_REGULAR;
	menu.SetTitle("Spawn Jump Pad (%d/%d active)\nAim at the floor where you want it:", owned, cap);
	menu.AddItem("med", "Medium Vertical Pad (650 Up)");
	menu.AddItem("high", "High Vertical Pad (1050 Up)");
	menu.AddItem("super", "Super Launch Pad (1500 Up)");
	menu.AddItem("fwd", "Forward Booster Pad (Aim Direction)");
	menu.AddItem("clear", "Clear My Jump Pads");
	menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

public Action Command_ClearPads(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	int removed = ClearClientJumpPads(client);
	PrintToChat(client, "%s Removed %d jump pad(s).", FUN_TAG, removed);
	return Plugin_Handled;
}

public int Handler_JumpPadMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client) || !IsPlayerAlive(client))
			return 0;

		char info[16];
		menu.GetItem(item, info, sizeof(info));

		if (StrEqual(info, "clear"))
		{
			int removed = ClearClientJumpPads(client);
			PrintToChat(client, "%s Removed %d jump pad(s).", FUN_TAG, removed);
			return 0;
		}

		float launchVel[3];
		if (StrEqual(info, "med"))
		{
			launchVel[2] = 650.0;
		}
		else if (StrEqual(info, "high"))
		{
			launchVel[2] = 1050.0;
		}
		else if (StrEqual(info, "super"))
		{
			launchVel[2] = 1500.0;
		}
		else if (StrEqual(info, "fwd"))
		{
			float ang[3], fwd[3];
			GetClientEyeAngles(client, ang);
			GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
			fwd[2] = 0.0;
			NormalizeVector(fwd, fwd);
			launchVel[0] = fwd[0] * 1100.0;
			launchVel[1] = fwd[1] * 1100.0;
			launchVel[2] = 520.0;
		}

		SpawnJumpPadAtAim(client, launchVel);
	}
	return 0;
}

void SpawnJumpPadAtAim(int client, const float launchVel[3])
{
	int cap = IsVipOrAdmin(client) ? MAX_PADS_VIP : MAX_PADS_REGULAR;
	if (CountClientJumpPads(client) >= cap)
	{
		PrintToChat(client, "%s You already have %d/%d jump pads active. Use !clearpads first.", FUN_TAG, cap, cap);
		return;
	}

	int slot = -1;
	for (int i = 0; i < MAX_JUMP_PADS; i++)
	{
		if (!g_JumpPads[i].active)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
	{
		PrintToChat(client, "%s Server jump pad limit reached (%d).", FUN_TAG, MAX_JUMP_PADS);
		return;
	}

	float eyePos[3], eyeAng[3], endPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnoreClient, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		PrintToChat(client, "%s Aim at a nearby floor surface to place a jump pad.", FUN_TAG);
		return;
	}
	TR_GetEndPosition(endPos, tr);
	delete tr;

	if (GetVectorDistance(eyePos, endPos) > 600.0)
	{
		PrintToChat(client, "%s Target spot is too far away (max 600 HU).", FUN_TAG);
		return;
	}

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", JUMPPAD_MODEL);
	DispatchKeyValue(prop, "targetname", "Jump Pad");
	DispatchKeyValue(prop, "solid", "6");
	DispatchSpawn(prop);
	ActivateEntity(prop);
	SetEntPropFloat(prop, Prop_Send, "m_flModelScale", 0.55);

	Dim_TagEntityToClient(prop, client);
	TeleportEntity(prop, endPos, NULL_VECTOR, NULL_VECTOR);

	if (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available)
	{
		Build_RegisterEntityOwner(prop, client, false, false);
	}

	SetEntityRenderMode(prop, RENDER_TRANSCOLOR);
	SetEntityRenderColor(prop, 0, 220, 255, 255);

	g_JumpPads[slot].active = true;
	g_JumpPads[slot].entRef = EntIndexToEntRef(prop);
	g_JumpPads[slot].ownerUserId = GetClientUserId(client);
	g_JumpPads[slot].origin = endPos;
	g_JumpPads[slot].launchVel = launchVel;

	PrintToChat(client, "%s Jump Pad spawned! Step on it to launch (moveable with Physics Gun).", FUN_TAG);
}

public bool TraceFilter_IgnoreClient(int entity, int contentsMask, int client)
{
	return (entity != client);
}

int CountClientJumpPads(int client)
{
	int uid = GetClientUserId(client);
	int count = 0;
	for (int i = 0; i < MAX_JUMP_PADS; i++)
	{
		if (g_JumpPads[i].active && g_JumpPads[i].ownerUserId == uid)
			count++;
	}
	return count;
}

int ClearClientJumpPads(int client)
{
	int uid = GetClientUserId(client);
	int removed = 0;
	for (int i = 0; i < MAX_JUMP_PADS; i++)
	{
		if (g_JumpPads[i].active && g_JumpPads[i].ownerUserId == uid)
		{
			DestroyJumpPadSlot(i);
			removed++;
		}
	}
	return removed;
}

void ClearAllJumpPads()
{
	for (int i = 0; i < MAX_JUMP_PADS; i++)
	{
		if (g_JumpPads[i].active)
			DestroyJumpPadSlot(i);
	}
}

void DestroyJumpPadSlot(int slot)
{
	int ent = EntRefToEntIndex(g_JumpPads[slot].entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");

	g_JumpPads[slot].active = false;
	g_JumpPads[slot].entRef = INVALID_ENT_REFERENCE;
	g_JumpPads[slot].ownerUserId = 0;
}

public Action Timer_JumpPadTick(Handle timer)
{
	if (!AreGameplayToysAllowed())
		return Plugin_Continue;

	float now = GetGameTime();
	float pPos[3];

	for (int i = 0; i < MAX_JUMP_PADS; i++)
	{
		if (!g_JumpPads[i].active)
			continue;

		int ent = EntRefToEntIndex(g_JumpPads[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			g_JumpPads[i].active = false;
			continue;
		}

		// Sync live origin so Jump Pads moved with the Physics Gun launch from their new position
		float padPos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", padPos);
		g_JumpPads[i].origin = padPos;

		// Pause launching while actively grabbed by a Physics Gun
		if (HasEntProp(ent, Prop_Send, "moveparent") && GetEntPropEnt(ent, Prop_Send, "moveparent") != -1)
			continue;

		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || !IsPlayerAlive(c) || now < g_fNextPadBounce[c])
				continue;
			if (!Dim_IsSameDimension(c, ent))
				continue;

			GetClientAbsOrigin(c, pPos);
			float dx = pPos[0] - g_JumpPads[i].origin[0];
			float dy = pPos[1] - g_JumpPads[i].origin[1];
			float dz = pPos[2] - g_JumpPads[i].origin[2];

			if ((dx * dx + dy * dy) <= (46.0 * 46.0) && dz >= -16.0 && dz <= 48.0)
			{
				g_fNextPadBounce[c] = now + 0.55;
				float curVel[3], finalVel[3];
				GetEntPropVector(c, Prop_Data, "m_vecVelocity", curVel);

				finalVel[0] = (g_JumpPads[i].launchVel[0] != 0.0) ? g_JumpPads[i].launchVel[0] : curVel[0];
				finalVel[1] = (g_JumpPads[i].launchVel[1] != 0.0) ? g_JumpPads[i].launchVel[1] : curVel[1];
				finalVel[2] = g_JumpPads[i].launchVel[2];

				TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, finalVel);

				int dimClients[MAXPLAYERS];
				int dimCount = 0;
				for (int p = 1; p <= MaxClients; p++)
				{
					if (IsClientInGame(p) && !IsFakeClient(p) && Dim_IsSameDimension(p, ent))
						dimClients[dimCount++] = p;
				}
				if (dimCount > 0)
				{
					EmitSound(dimClients, dimCount, JUMPPAD_SOUND, ent, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85);
					if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
					{
						int color[4] = { 0, 220, 255, 220 };
						float ringPos[3];
						ringPos = g_JumpPads[i].origin;
						ringPos[2] += 8.0;
						TE_SetupBeamRingPoint(ringPos, 16.0, 96.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.35, 6.0, 0.0, color, 10, 0);
						TE_Send(dimClients, dimCount);
					}
				}
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// 6. Floating AFK Status (!afk [reason])
// =========================================================================

public Action Command_Afk(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	char reason[48];
	reason[0] = '\0';
	if (args >= 1)
	{
		GetCmdArgString(reason, sizeof(reason));
		TrimString(reason);
		StripQuotes(reason);
	}

	// If already AFK and no new reason passed, toggle AFK OFF
	if (g_bIsAfk[client] && reason[0] == '\0')
	{
		ClearClientAfk(client, true);
		return Plugin_Handled;
	}

	// Enable AFK (or update custom reason live)
	g_bIsAfk[client] = true;
	strcopy(g_sAfkReason[client], sizeof(g_sAfkReason[]), reason);

	if (IsPlayerAlive(client))
	{
		SetEntityRenderMode(client, RENDER_TRANSCOLOR);
		SetEntityRenderColor(client, 180, 210, 255, 165);
		ShowAfkAnnotation(client);
	}

	if (reason[0] != '\0')
		PrintToChatAll("%s \x03%N\x01 is now AFK (\x07FFD700%s\x01).", AFK_TAG, client, reason);
	else
		PrintToChatAll("%s \x03%N\x01 is now AFK.", AFK_TAG, client);

	PrintToChat(client, "%s Type \x07FFD700/afk\x01 again when you return.", AFK_TAG);
	return Plugin_Handled;
}

void ClearClientAfk(int client, bool announce)
{
	g_bIsAfk[client] = false;
	g_sAfkReason[client][0] = '\0';
	HideAfkAnnotation(client);

	if (IsClientInGame(client))
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
		if (announce)
			PrintToChatAll("%s \x03%N\x01 is back!", AFK_TAG, client);
	}
}

void ShowAfkAnnotation(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	// Ensure refresh timer is running even after mid-map plugin reloads
	if (g_hAfkTimer == null)
		g_hAfkTimer = CreateTimer(4.0, Timer_RefreshAfkAnnotations, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	int bitfield = 0;
	for (int i = 1; i <= MaxClients && i < 32; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && Dim_IsSameDimension(i, client))
			bitfield |= (1 << i);
	}
	if (bitfield == 0)
		return;

	float pos[3];
	GetClientAbsOrigin(client, pos);
	pos[2] += 85.0;

	char text[64];
	if (g_sAfkReason[client][0] != '\0')
		FormatEx(text, sizeof(text), "AFK: %s", g_sAfkReason[client]);
	else
		strcopy(text, sizeof(text), "AFK");

	Event ev = CreateEvent("show_annotation");
	if (ev != null)
	{
		ev.SetInt("id", AFK_ANNOT_BASE_ID + client);
		ev.SetInt("follow_entindex", client);
		ev.SetFloat("worldPosX", pos[0]);
		ev.SetFloat("worldPosY", pos[1]);
		ev.SetFloat("worldPosZ", pos[2]);
		ev.SetFloat("worldNormalX", 0.0);
		ev.SetFloat("worldNormalY", 0.0);
		ev.SetFloat("worldNormalZ", 1.0);
		ev.SetFloat("lifetime", 5.5);
		ev.SetString("text", text);
		ev.SetString("play_sound", "misc/null.wav");
		ev.SetBool("show_distance", false);
		ev.SetBool("show_effect", false);
		ev.SetInt("visibilityBitfield", bitfield);
		ev.Fire();
	}
}

void HideAfkAnnotation(int client)
{
	Event ev = CreateEvent("hide_annotation");
	if (ev != null)
	{
		ev.SetInt("id", AFK_ANNOT_BASE_ID + client);
		ev.Fire();
	}
}

public Action Timer_RefreshAfkAnnotations(Handle timer)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bIsAfk[i] && IsClientInGame(i) && IsPlayerAlive(i))
		{
			ShowAfkAnnotation(i);
		}
	}
	return Plugin_Continue;
}

public Action Hook_FunOnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (!g_cvEnabled.BoolValue)
		return Plugin_Continue;

	// 1. In Sandbox/Trade/Low-Pop, AFK players cannot take or deal damage (prevents spawn-farming & godmode abuse)
	if (IsSandboxOrLowPop())
	{
		if (victim > 0 && victim <= MaxClients && g_bIsAfk[victim])
		{
			damage = 0.0;
			return Plugin_Handled;
		}
		if (attacker > 0 && attacker <= MaxClients && g_bIsAfk[attacker])
		{
			damage = 0.0;
			return Plugin_Handled;
		}
	}

	// 2. Prevent gibbing on lethal blast hits when attacker has a Kill Effect active so ragdoll/statue spawns cleanly
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker) && IsClientInGame(victim))
	{
		if (g_KillEffect[attacker] != KillFX_Off && (damage * 3.2) >= float(GetClientHealth(victim)))
		{
			if (damagetype & (DMG_BLAST | DMG_ALWAYSGIB))
			{
				damagetype &= ~(DMG_BLAST | DMG_ALWAYSGIB);
				damagetype |= DMG_GENERIC;
				return Plugin_Changed;
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// 7. Sci-Fi & Statue Kill Effects (!killeffect / !dissolve)
// =========================================================================

int GetKillEffectPrice(int fx)
{
	switch (fx)
	{
		case 1, 2, 3: return 250;
		case 4:       return 500; // Golden Statue (Saxxy)
		case 5:       return 400; // Ice Statue (Spy-cicle)
	}
	return 0;
}

bool g_bKillFxReturnToShop[MAXPLAYERS + 1];

public Action Command_KillEffect(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!g_cvEnabled.BoolValue)
	{
		PrintToChat(client, "%s Kill Effects are currently disabled.", FUN_TAG);
		return Plugin_Handled;
	}

	g_bKillFxReturnToShop[client] = false;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "shop", false))
			g_bKillFxReturnToShop[client] = true;
	}

	Menu menu = new Menu(Handler_KillEffectMenu);
	#if defined _forge_economy_included
	bool hasEcon = LibraryExists("forge_economy");
	if (hasEcon)
		menu.SetTitle("Kill Effects (Credits: %d)\nCurrent: %s", Forge_GetCredits(client), GetKillEffectName(g_KillEffect[client]));
	else
		menu.SetTitle("Kill Effects (Current: %s)", GetKillEffectName(g_KillEffect[client]));
	#else
	menu.SetTitle("Kill Effects (Current: %s)", GetKillEffectName(g_KillEffect[client]));
	#endif

	static const char labels[6][32] = {
		"Off (Default Ragdoll)",
		"Combine Energy Dissolve",
		"Heavy Lightning Dissolve",
		"Core Vortex Dissolve",
		"Golden Statue (Saxxy)",
		"Ice Statue (Spy-cicle)"
	};

	char idStr[4], line[64];
	for (int i = 0; i < 6; i++)
	{
		IntToString(i, idStr, sizeof(idStr));
		bool equipped = (view_as<int>(g_KillEffect[client]) == i);
		#if defined _forge_economy_included
		bool owned = true;
		int price = GetKillEffectPrice(i);
		if (hasEcon && price > 0)
		{
			char uKey[16];
			FormatEx(uKey, sizeof(uKey), "kfx_%d", i);
			owned = Forge_HasUnlock(client, uKey);
		}
		if (equipped)
			FormatEx(line, sizeof(line), "[X] %s", labels[i]);
		else if (owned)
			strcopy(line, sizeof(line), labels[i]);
		else
			FormatEx(line, sizeof(line), "[Buy - %d cr] %s", price, labels[i]);
		#else
		FormatEx(line, sizeof(line), "%s%s", equipped ? "[X] " : "", labels[i]);
		#endif
		menu.AddItem(idStr, line);
	}
	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_KillEffectMenu(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (IsClientInGame(param1))
		{
			bool backToShop = g_bKillFxReturnToShop[param1];
			g_bKillFxReturnToShop[param1] = false;
			FakeClientCommand(param1, backToShop ? "sm_shop" : "sm_hub");
		}
		return 0;
	}

	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		int fx = StringToInt(info);
		if (fx < 0 || fx > view_as<int>(KillFX_IceStatue))
			fx = 0;

		#if defined _forge_economy_included
		int price = GetKillEffectPrice(fx);
		if (price > 0 && LibraryExists("forge_economy"))
		{
			char uKey[16];
			FormatEx(uKey, sizeof(uKey), "kfx_%d", fx);
			if (!Forge_HasUnlock(param1, uKey))
			{
				if (!Forge_BuyUnlock(param1, uKey, price, GetKillEffectName(view_as<KillEffectType>(fx))))
				{
					Command_KillEffect(param1, 0);
					return 0;
				}
			}
		}
		#endif

		g_KillEffect[param1] = view_as<KillEffectType>(fx);
		if (g_hCookieKillEffect != null && AreClientCookiesCached(param1))
			SetClientCookie(param1, g_hCookieKillEffect, info);

		PrintToChat(param1, "%s Kill Effect set to \x03%s\x01.", FUN_TAG, GetKillEffectName(g_KillEffect[param1]));
	}
	return 0;
}

char[] GetKillEffectName(KillEffectType fx)
{
	char name[32];
	switch (fx)
	{
		case KillFX_CombineDissolve: strcopy(name, sizeof(name), "Combine Dissolve");
		case KillFX_HeavyDissolve:   strcopy(name, sizeof(name), "Heavy Lightning");
		case KillFX_CoreDissolve:    strcopy(name, sizeof(name), "Core Vortex");
		case KillFX_GoldStatue:      strcopy(name, sizeof(name), "Golden Statue");
		case KillFX_IceStatue:       strcopy(name, sizeof(name), "Ice Statue");
		default:                     strcopy(name, sizeof(name), "Off");
	}
	return name;
}

void EmitRingInDim(int refClient, const float origin[3], float startR, float endR, int r, int g, int b, float life = 0.6)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int clients[MAXPLAYERS];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (refClient > 0 && IsClientInGame(refClient) && !Dim_IsSameDimension(i, refClient))
			continue;
		clients[count++] = i;
	}
	if (count <= 0)
		return;

	float pos[3];
	pos[0] = origin[0];
	pos[1] = origin[1];
	pos[2] = origin[2] + 16.0;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 220;
	TE_SetupBeamRingPoint(pos, startR, endR, g_iBeamSprite, g_iHaloSprite, 0, 15, life, 6.0, 0.0, color, 8, 0);
	TE_Send(clients, count);
}

public void Frame_ApplyKillEffectRagdoll(DataPack pack)
{
	pack.Reset();
	int victimUserId = pack.ReadCell();
	KillEffectType fx = view_as<KillEffectType>(pack.ReadCell());
	int team = pack.ReadCell();
	int cls = pack.ReadCell();
	float deathPos[3];
	deathPos[0] = pack.ReadFloat();
	deathPos[1] = pack.ReadFloat();
	deathPos[2] = pack.ReadFloat();
	delete pack;

	int victim = GetClientOfUserId(victimUserId);
	if (victim <= 0 || !IsClientInGame(victim))
		return;

	int oldRag = GetEntPropEnt(victim, Prop_Send, "m_hRagdoll");
	if (oldRag > MaxClients && IsValidEntity(oldRag))
	{
		AcceptEntityInput(oldRag, "Kill");
	}

	int ragdoll = CreateEntityByName("tf_ragdoll");
	if (ragdoll == -1)
		return;

	SetEntPropVector(ragdoll, Prop_Send, "m_vecRagdollOrigin", deathPos);
	if (HasEntProp(ragdoll, Prop_Send, "m_hPlayer"))
		SetEntPropEnt(ragdoll, Prop_Send, "m_hPlayer", victim);
	else if (HasEntProp(ragdoll, Prop_Send, "m_iPlayerIndex"))
		SetEntProp(ragdoll, Prop_Send, "m_iPlayerIndex", victim);
	SetEntProp(ragdoll, Prop_Send, "m_iTeam", team);
	SetEntProp(ragdoll, Prop_Send, "m_iClass", cls);
	SetEntProp(ragdoll, Prop_Send, "m_bGib", 0);
	SetEntProp(ragdoll, Prop_Send, "m_bBurning", 0);
	SetEntProp(ragdoll, Prop_Send, "m_bGoldRagdoll", (fx == KillFX_GoldStatue) ? 1 : 0);
	SetEntProp(ragdoll, Prop_Send, "m_bIceRagdoll", (fx == KillFX_IceStatue) ? 1 : 0);
	DispatchSpawn(ragdoll);
	ActivateEntity(ragdoll);

	if (fx == KillFX_CombineDissolve || fx == KillFX_HeavyDissolve || fx == KillFX_CoreDissolve)
	{
		ApplyDissolverToRagdoll(victim, ragdoll, fx, deathPos);
	}
	else
	{
		if (fx == KillFX_GoldStatue)
			EmitRingInDim(victim, deathPos, 10.0, 90.0, 255, 215, 40, 0.5);
		else
			EmitRingInDim(victim, deathPos, 10.0, 90.0, 120, 220, 255, 0.5);
	}
}

void ApplyDissolverToRagdoll(int victim, int ragdoll, KillEffectType fx, const float rPos[3])
{
	if (ragdoll <= MaxClients || !IsValidEntity(ragdoll))
		return;

	EmitRingInDim(victim, rPos, 10.0, 95.0, 80, 210, 255, 0.5);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && Dim_IsSameDimension(i, victim))
			EmitSoundToClient(i, "ambient/energy/zap1.wav", ragdoll, SNDCHAN_AUTO, 80);
	}

	int dissolver = CreateEntityByName("env_entity_dissolver");
	if (dissolver == -1)
		return;

	char dType[4];
	if (fx == KillFX_CombineDissolve)      strcopy(dType, sizeof(dType), "0");
	else if (fx == KillFX_HeavyDissolve)   strcopy(dType, sizeof(dType), "1");
	else                                   strcopy(dType, sizeof(dType), "3");

	char targetName[32];
	FormatEx(targetName, sizeof(targetName), "fun_rag_%d", ragdoll);
	DispatchKeyValue(ragdoll, "targetname", targetName);

	DispatchKeyValue(dissolver, "dissolvetype", dType);
	DispatchKeyValue(dissolver, "magnitude", "15");
	DispatchKeyValue(dissolver, "target", targetName);
	DispatchSpawn(dissolver);
	AcceptEntityInput(dissolver, "Dissolve");
	AcceptEntityInput(dissolver, "Kill");
}

// =========================================================================
// 8. Tactical Airstrike Beacon (!airstrike)
// =========================================================================

bool IsPointNearSpawnRoom(const float pos[3])
{
	const float SPAWN_PAD = 180.0;
	const float SPAWN_PT_RADIUS = 320.0;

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

public Action Command_Airstrike(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreGameplayToysAllowed())
	{
		PrintToChat(client, "%s Airstrikes are disabled in this gamemode.", FUN_TAG);
		return Plugin_Handled;
	}

	bool isLowPop = (LibraryExists("server_core") && Core_IsLowPopActive());
	if (!IsVipOrAdmin(client) && !isLowPop)
	{
		PrintToChat(client, "%s !airstrike is restricted to Admins (or low-pop Sandbox/Trade).", FUN_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextAirstrike[client] && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Airstrike on cooldown (%.0fs remaining).", FUN_TAG, g_fNextAirstrike[client] - now);
		return Plugin_Handled;
	}

	float eyePos[3], eyeAng[3], targetPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	TR_TraceRayFilter(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnoreClient, client);
	if (!TR_DidHit())
	{
		PrintToChat(client, "%s Look at a valid ground location to mark the airstrike.", FUN_TAG);
		return Plugin_Handled;
	}
	TR_GetEndPosition(targetPos);
	if (GetVectorDistance(eyePos, targetPos) > 1600.0)
	{
		float dir[3];
		MakeVectorFromPoints(eyePos, targetPos, dir);
		NormalizeVector(dir, dir);
		ScaleVector(dir, 1600.0);
		AddVectors(eyePos, dir, targetPos);
	}

	if (IsPointNearSpawnRoom(targetPos))
	{
		PrintToChat(client, "%s You cannot call an Airstrike inside or near a spawn room.", FUN_TAG);
		return Plugin_Handled;
	}

	float fwd[3];
	eyeAng[0] = 0.0;
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	g_fNextAirstrike[client] = now + 55.0;

	// Dimension-isolated beacon laser, klaxon warning, and chat alert
	float skyPos[3];
	skyPos[0] = targetPos[0];
	skyPos[1] = targetPos[1];
	skyPos[2] = targetPos[2] + 600.0;

	int dimClients[MAXPLAYERS];
	int dimCount = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && Dim_IsSameDimension(i, client))
		{
			dimClients[dimCount++] = i;
			PrintToChat(i, "%s \x07FF3333AIRSTRIKE INCOMING!\x01 Called in by \x03%N\x01 — take cover!", FUN_TAG, client);
			EmitSoundToClient(i, "ambient/alarms/klaxon1.wav", SOUND_FROM_WORLD, SNDCHAN_AUTO, SNDLEVEL_GUNFIRE, SND_NOFLAGS, 1.0, SNDPITCH_NORMAL, -1, targetPos);
		}
	}

	if (g_iBeamSprite != -1 && g_iHaloSprite != -1 && dimCount > 0)
	{
		int color[4] = { 255, 40, 40, 255 };
		if (GetClientTeam(client) == 3)
		{
			color[0] = 40; color[1] = 140; color[2] = 255;
		}
		TE_SetupBeamPoints(targetPos, skyPos, g_iBeamSprite, g_iHaloSprite, 0, 15, 2.8, 12.0, 12.0, 1, 0.0, color, 10);
		TE_Send(dimClients, dimCount);
	}

	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(GetClientTeam(client));
	pack.WriteCell(0);
	pack.WriteFloat(targetPos[0]);
	pack.WriteFloat(targetPos[1]);
	pack.WriteFloat(targetPos[2]);
	pack.WriteFloat(fwd[0]);
	pack.WriteFloat(fwd[1]);

	CreateTimer(2.8, Timer_AirstrikeBarrage, pack, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Handled;
}

public Action Timer_AirstrikeBarrage(Handle timer, DataPack pack)
{
	pack.Reset();
	int userId = pack.ReadCell();
	int team = pack.ReadCell();
	int step = pack.ReadCell();
	float basePos[3], fwd[3];
	basePos[0] = pack.ReadFloat();
	basePos[1] = pack.ReadFloat();
	basePos[2] = pack.ReadFloat();
	fwd[0] = pack.ReadFloat();
	fwd[1] = pack.ReadFloat();
	fwd[2] = 0.0;
	delete pack;

	if (!AreGameplayToysAllowed())
		return Plugin_Stop;

	int attacker = GetClientOfUserId(userId);
	if (attacker <= 0 || !IsClientInGame(attacker))
		attacker = 0;

	float offset = -240.0 + (float(step) * 80.0);
	float strikePos[3];
	strikePos[0] = basePos[0] + (fwd[0] * offset) + GetRandomFloat(-35.0, 35.0);
	strikePos[1] = basePos[1] + (fwd[1] * offset) + GetRandomFloat(-35.0, 35.0);
	strikePos[2] = basePos[2] + 12.0;

	EmitRingInDim(attacker, strikePos, 15.0, 210.0, 255, 130, 30, 0.55);
	for (int s = 1; s <= MaxClients; s++)
	{
		if (IsClientInGame(s) && !IsFakeClient(s) && (attacker == 0 || Dim_IsSameDimension(s, attacker)))
		{
			EmitSoundToClient(s, "ambient/explosions/explode_1.wav", SOUND_FROM_WORLD, SNDCHAN_AUTO, SNDLEVEL_GUNFIRE, SND_NOFLAGS, 1.0, SNDPITCH_NORMAL, -1, strikePos);
		}
	}

	int explosion = CreateEntityByName("env_explosion");
	if (explosion != -1)
	{
		DispatchKeyValueVector(explosion, "origin", strikePos);
		DispatchKeyValue(explosion, "iMagnitude", "0");
		DispatchKeyValue(explosion, "iRadiusOverride", "180");
		DispatchSpawn(explosion);
		AcceptEntityInput(explosion, "Explode");
		AcceptEntityInput(explosion, "Kill");
	}

	bool hasCore = LibraryExists("server_core");
	bool hasFriendly = hasCore && (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available);
	bool hasGod = hasCore && (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		if (attacker > 0 && !Dim_IsSameDimension(i, attacker))
			continue;
		if (i != attacker && GetClientTeam(i) == team)
			continue;
		if (g_bIsAfk[i] || GetEntProp(i, Prop_Data, "m_takedamage") == 0 || TF2_IsPlayerInCondition(i, TFCond_Ubercharged))
			continue;
		if (hasFriendly && Core_IsFriendlyMode(i))
			continue;
		if (hasGod && Core_IsGodMode(i))
			continue;

		float pPos[3];
		GetClientAbsOrigin(i, pPos);
		if (i != attacker && IsPointNearSpawnRoom(pPos))
			continue;

		float dist = GetVectorDistance(strikePos, pPos);
		if (dist <= 190.0)
		{
			float dmg = 195.0 * (1.0 - (dist / 240.0));
			if (dmg < 45.0)
				dmg = 45.0;
			SDKHooks_TakeDamage(i, attacker, attacker, dmg, DMG_BLAST);

			float push[3];
			MakeVectorFromPoints(strikePos, pPos, push);
			NormalizeVector(push, push);
			ScaleVector(push, 360.0);
			push[2] = 260.0;
			TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
		}
	}

	if (step < 6)
	{
		DataPack nextPack = new DataPack();
		nextPack.WriteCell(userId);
		nextPack.WriteCell(team);
		nextPack.WriteCell(step + 1);
		nextPack.WriteFloat(basePos[0]);
		nextPack.WriteFloat(basePos[1]);
		nextPack.WriteFloat(basePos[2]);
		nextPack.WriteFloat(fwd[0]);
		nextPack.WriteFloat(fwd[1]);
		CreateTimer(0.2, Timer_AirstrikeBarrage, nextPack, TIMER_FLAG_NO_MAPCHANGE);
	}

	return Plugin_Stop;
}
