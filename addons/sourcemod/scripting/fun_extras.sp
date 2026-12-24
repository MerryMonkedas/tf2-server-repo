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
#include <tf2attributes>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox native so spawned Jump Pads can be moved with the Physics Gun
native bool Build_RegisterEntityOwner(int entity_index, int client_index, bool Doll = false, bool Phys = false);

#define PLUGIN_VERSION "1.0.0"
#define FUN_TAG "\x07FFAA00[Fun Extras]\x01"

#define MAX_JUMP_PADS 32
#define MAX_PADS_REGULAR 2
#define MAX_PADS_VIP 5

#define JUMPPAD_MODEL "models/buildables/teleporter_light.mdl"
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

// =========================================================================
// Soundboard Table (100% Stock TF2 Assets)
// =========================================================================

#define MAX_SFX_ITEMS 21

static const char g_sSfxCategory[MAX_SFX_ITEMS][] = {
	// Bosses & Announcer (0..6)
	"boss", "boss", "boss", "boss", "boss", "boss", "boss",
	// Class Classics (7..14)
	"class", "class", "class", "class", "class", "class", "class", "class",
	// Chaos & Memes (15..20)
	"meme", "meme", "meme", "meme", "meme", "meme"
};

static const char g_sSfxNames[MAX_SFX_ITEMS][] = {
	"Merasmus: BONUS DUCKS!",
	"Merasmus: I have come!",
	"Merasmus: Magic!",
	"Announcer: Overtime!",
	"Announcer: Victory!",
	"MvM: Giant Robot Siren",
	"Halloween: Spooky Boo!",
	"Engineer: Nope.",
	"Engineer: YEEEHAW!",
	"Heavy: Put Dispenser Here",
	"Heavy: Sandvich Nom",
	"Soldier: Screaming Eagles!",
	"Demoman: Ka-BOOM!",
	"Spy: Gentlemen / Laugh",
	"Scout: BONK!",
	"Bumper Car Horn",
	"Frying Pan Clang",
	"Critical Hit Impact",
	"MvM Tank Horn",
	"Halloween: Gargoyle Spawn",
	"Slot Machine Jackpot"
};

static const char g_sSfxPaths[MAX_SFX_ITEMS][] = {
	"vo/halloween_merasmus/sf14_merasmus_minigame_duckhunt_bonusducks_01.mp3",
	"vo/halloween_merasmus/sf12_appears04.mp3",
	"vo/halloween_merasmus/sf12_wheel_gravity01.mp3",
	"vo/announcer_overtime.mp3",
	"vo/announcer_victory.mp3",
	"mvm/mvm_warning.wav",
	"vo/halloween_boo1.mp3",
	"vo/engineer_no01.mp3",
	"vo/engineer_cheers07.mp3",
	"vo/heavy_needdispenser01.mp3",
	"vo/sandwicheat09.mp3",
	"vo/soldier_battlecry01.mp3",
	"vo/demoman_specialcompleted11.mp3",
	"vo/spy_laughlong01.mp3",
	"vo/scout_specialcompleted03.mp3",
	"weapons/bumper_car_horn1.wav",
	"weapons/pan/melee_frying_pan_01.wav",
	"player/crit_hit.wav",
	"mvm/mvm_tank_horn.wav",
	"ui/halloween_loot_found.wav",
	"misc/happy_birthday.wav"
};

// Killstreak tables
static const char g_sSheenNames[][] = {
	"Off",
	"Team Shine",
	"Deadly Daffodil",
	"Manndarin",
	"Mean Green",
	"Agonizing Emerald",
	"Villainous Violet",
	"Hot Rod"
};

static const int g_iEyeEffectIds[] = { 0, 2002, 2003, 2004, 2005, 2006, 2007, 2008 };
static const char g_sEyeEffectNames[][] = {
	"Off",
	"Fire Horns",
	"Cerebral Discharge",
	"Tornado",
	"Flames",
	"Singularity",
	"Incinerator",
	"Hypno-Beam"
};

// =========================================================================
// Globals
// =========================================================================

ConVar g_cvEnabled;

// Cookies
Cookie g_hCookieMultiJump = null;
Cookie g_hCookieKS = null;
Cookie g_hCookieRagdoll = null;
Cookie g_hCookieSfxMute = null;

// Per-client state
bool g_bHoming[MAXPLAYERS + 1];
int g_iMultiJumpMax[MAXPLAYERS + 1]; // 0 = off, >0 = extra jumps, -1 = unlimited
int g_iAirJumpsUsed[MAXPLAYERS + 1];
int g_iLastButtons[MAXPLAYERS + 1];

int g_iKsSheen[MAXPLAYERS + 1];      // 0..7
int g_iKsEyeEffect[MAXPLAYERS + 1];  // 0 or 2002..2008
int g_iKsTier[MAXPLAYERS + 1];       // 0, 5, 10, 20

RagdollMode g_RagdollMode[MAXPLAYERS + 1];
RagdollMode g_PendingRagdollMode[MAXPLAYERS + 1];
float g_fPendingRagdollDir[MAXPLAYERS + 1][3];

bool g_bSfxMuted[MAXPLAYERS + 1];
float g_fNextSfxTime[MAXPLAYERS + 1];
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
	description = "Homing projectiles, Multi-Jump, Pro Killstreaks, Yeet Ragdolls, Jump Pads, and Stock TF2 Soundboard",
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
	g_cvEnabled = CreateConVar("sm_funextras_enabled", "1", "Enable Fun Extras Pack (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	// Commands
	RegConsoleCmd("sm_homing", Command_Homing, "Toggle homing projectiles (Sandbox / Low-Pop / VIP)");
	RegConsoleCmd("sm_multijump", Command_MultiJump, "Configure multi-jump count");
	RegConsoleCmd("sm_mj", Command_MultiJump, "Configure multi-jump count");
	RegConsoleCmd("sm_ks", Command_Killstreak, "Configure Professional Killstreak effects & sheens");
	RegConsoleCmd("sm_sheen", Command_Killstreak, "Configure Professional Killstreak effects & sheens");
	RegConsoleCmd("sm_ragdoll", Command_Ragdoll, "Configure Yeet Ragdoll physics");
	RegConsoleCmd("sm_jumppad", Command_JumpPad, "Spawn a booster jump pad");
	RegConsoleCmd("sm_pad", Command_JumpPad, "Spawn a booster jump pad");
	RegConsoleCmd("sm_clearpads", Command_ClearPads, "Remove your spawned jump pads");
	RegConsoleCmd("sm_sfx", Command_Soundboard, "Open the Stock TF2 Soundboard");
	RegConsoleCmd("sm_vo", Command_Soundboard, "Open the Stock TF2 Soundboard");
	RegConsoleCmd("sm_soundboard", Command_Soundboard, "Open the Stock TF2 Soundboard");
	RegConsoleCmd("sm_mutesfx", Command_MuteSfx, "Mute/unmute soundboard audio for yourself");
	RegConsoleCmd("sm_afk", Command_Afk, "Toggle floating AFK status above your head: /afk [reason]");

	// Cookies
	g_hCookieMultiJump = RegClientCookie("fun_multijump", "Saved Multi-Jump count", CookieAccess_Public);
	g_hCookieKS = RegClientCookie("fun_ks_prefs", "Saved Pro Killstreak sheen:effect:tier", CookieAccess_Public);
	g_hCookieRagdoll = RegClientCookie("fun_ragdoll_mode", "Saved Yeet Ragdoll mode", CookieAccess_Public);
	g_hCookieSfxMute = RegClientCookie("fun_sfx_mute", "Saved Soundboard mute toggle", CookieAccess_Public);

	// Events
	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_aHomingProjectiles = new ArrayList(sizeof(HomingEntry));

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientState(i);
		if (IsClientInGame(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_AfkOnTakeDamage);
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
	g_iBeamSprite = PrecacheModel("materials/sprites/laser.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	for (int i = 0; i < MAX_SFX_ITEMS; i++)
	{
		PrecacheSound(g_sSfxPaths[i], true);
	}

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
	SDKHook(client, SDKHook_OnTakeDamage, Hook_AfkOnTakeDamage);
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

	if (g_iKsSheen[client] > 0 || g_iKsEyeEffect[client] > 0 || g_iKsTier[client] > 0)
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
	g_iKsSheen[client] = 0;
	g_iKsEyeEffect[client] = 0;
	g_iKsTier[client] = 0;
	g_RagdollMode[client] = Ragdoll_Normal;
	g_PendingRagdollMode[client] = Ragdoll_Normal;
	g_bSfxMuted[client] = false;
	g_fNextSfxTime[client] = 0.0;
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
			char parts[3][12];
			if (ExplodeString(val, ":", parts, 3, sizeof(parts[])) == 3)
			{
				int sheen = StringToInt(parts[0]);
				int eye = StringToInt(parts[1]);
				int tier = StringToInt(parts[2]);
				if (sheen >= 0 && sheen <= 7) g_iKsSheen[client] = sheen;
				if (eye == 0 || (eye >= 2002 && eye <= 2008)) g_iKsEyeEffect[client] = eye;
				if (tier == 0 || tier == 5 || tier == 10 || tier == 20) g_iKsTier[client] = tier;
			}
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

	if (g_hCookieSfxMute != null)
	{
		val[0] = '\0';
		GetClientCookie(client, g_hCookieSfxMute, val, sizeof(val));
		g_bSfxMuted[client] = (StringToInt(val) == 1);
	}
}

void SaveKsCookie(int client)
{
	if (g_hCookieKS == null || !AreClientCookiesCached(client))
		return;
	char buf[32];
	FormatEx(buf, sizeof(buf), "%d:%d:%d", g_iKsSheen[client], g_iKsEyeEffect[client], g_iKsTier[client]);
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
	return (CheckCommandAccess(client, "sm_funextras_vip", ADMFLAG_RESERVATION, true)
		|| CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));
}

// =========================================================================
// 1. Homing Projectiles (!homing)
// =========================================================================

public Action Command_Homing(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreGameplayToysAllowed())
	{
		PrintToChat(client, "%s Homing Projectiles are disabled in this gamemode.", FUN_TAG);
		return Plugin_Handled;
	}

	if (!IsSandboxOrLowPop() && !IsVipOrAdmin(client))
	{
		PrintToChat(client, "%s Homing Projectiles are available in Sandbox, Low-Pop Freedom, or for VIP/Admins.", FUN_TAG);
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

		int target = FindHomingTarget(projPos, entry.ownerTeam, 1800.0);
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

int FindHomingTarget(const float origin[3], int ownerTeam, float maxDist)
{
	int best = -1;
	float bestDistSq = maxDist * maxDist;
	float targetPos[3];

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		int team = GetClientTeam(i);
		if (team < 2 || team == ownerTeam)
			continue;
		if (TF2_IsPlayerInCondition(i, TFCond_Cloaked) || TF2_IsPlayerInCondition(i, TFCond_Ubercharged))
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
	menu.SetTitle("Multi-Jump (Extra Air Jumps)\nCurrent: %s",
		g_iMultiJumpMax[client] == -1 ? "Unlimited" : (g_iMultiJumpMax[client] == 0 ? "Off" : (g_iMultiJumpMax[client] == 1 ? "1 Extra" : "Active")));

	menu.AddItem("0", g_iMultiJumpMax[client] == 0 ? "[X] Off" : "Off");
	menu.AddItem("2", g_iMultiJumpMax[client] == 2 ? "[X] 2 Extra Jumps" : "2 Extra Jumps");
	menu.AddItem("3", g_iMultiJumpMax[client] == 3 ? "[X] 3 Extra Jumps" : "3 Extra Jumps");
	menu.AddItem("5", g_iMultiJumpMax[client] == 5 ? "[X] 5 Extra Jumps" : "5 Extra Jumps");
	menu.AddItem("10", g_iMultiJumpMax[client] == 10 ? "[X] 10 Extra Jumps" : "10 Extra Jumps");
	if (IsVipOrAdmin(client))
	{
		menu.AddItem("-1", g_iMultiJumpMax[client] == -1 ? "[X] Unlimited (VIP/Admin)" : "Unlimited (VIP/Admin)");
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
// 3. Professional Killstreak Effects & Sheens (!ks / !sheen)
// =========================================================================

public Action Command_Killstreak(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayKillstreakMainMenu(client);
	return Plugin_Handled;
}

void DisplayKillstreakMainMenu(int client)
{
	Menu menu = new Menu(Handler_KsMain);

	char eyeName[32];
	strcopy(eyeName, sizeof(eyeName), "Off");
	for (int i = 0; i < sizeof(g_iEyeEffectIds); i++)
	{
		if (g_iEyeEffectIds[i] == g_iKsEyeEffect[client])
		{
			strcopy(eyeName, sizeof(eyeName), g_sEyeEffectNames[i]);
			break;
		}
	}

	menu.SetTitle("Professional Killstreaks\nSheen: %s\nEye Effect: %s\nGlow Tier: %d Kills",
		g_sSheenNames[g_iKsSheen[client]], eyeName, g_iKsTier[client]);

	menu.AddItem("sheen", "1. Choose Weapon Sheen");
	menu.AddItem("eye", "2. Choose Pro Eye Effect");
	menu.AddItem("tier", "3. Choose Glow Tier (0 / 5 / 10 / 20)");
	menu.AddItem("reset", "Reset All Killstreak Effects");
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_KsMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(item, info, sizeof(info));

		if (StrEqual(info, "sheen"))
			DisplayKsSheenMenu(client);
		else if (StrEqual(info, "eye"))
			DisplayKsEyeMenu(client);
		else if (StrEqual(info, "tier"))
			DisplayKsTierMenu(client);
		else if (StrEqual(info, "reset"))
		{
			g_iKsSheen[client] = 0;
			g_iKsEyeEffect[client] = 0;
			g_iKsTier[client] = 0;
			SaveKsCookie(client);
			ApplyKillstreakToClient(client);
			PrintToChat(client, "%s Killstreak effects reset.", FUN_TAG);
			DisplayKillstreakMainMenu(client);
		}
	}
	return 0;
}

void DisplayKsSheenMenu(int client)
{
	Menu menu = new Menu(Handler_KsSheen);
	menu.SetTitle("Select Killstreak Sheen:");
	menu.ExitBackButton = true;
	char idx[8], label[48];
	for (int i = 0; i < sizeof(g_sSheenNames); i++)
	{
		IntToString(i, idx, sizeof(idx));
		FormatEx(label, sizeof(label), "%s%s", (g_iKsSheen[client] == i) ? "[X] " : "", g_sSheenNames[i]);
		menu.AddItem(idx, label);
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_KsSheen(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack) { DisplayKillstreakMainMenu(client); return 0; }
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		g_iKsSheen[client] = StringToInt(info);
		if (g_iKsSheen[client] > 0 && g_iKsTier[client] == 0)
			g_iKsTier[client] = 10;
		SaveKsCookie(client);
		ApplyKillstreakToClient(client);
		PrintToChat(client, "%s Killstreak Sheen set to \x07FFD700%s\x01.", FUN_TAG, g_sSheenNames[g_iKsSheen[client]]);
		DisplayKillstreakMainMenu(client);
	}
	return 0;
}

void DisplayKsEyeMenu(int client)
{
	Menu menu = new Menu(Handler_KsEye);
	menu.SetTitle("Select Pro Killstreak Eye Effect:");
	menu.ExitBackButton = true;
	char idx[8], label[48];
	for (int i = 0; i < sizeof(g_iEyeEffectIds); i++)
	{
		IntToString(g_iEyeEffectIds[i], idx, sizeof(idx));
		FormatEx(label, sizeof(label), "%s%s", (g_iKsEyeEffect[client] == g_iEyeEffectIds[i]) ? "[X] " : "", g_sEyeEffectNames[i]);
		menu.AddItem(idx, label);
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_KsEye(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack) { DisplayKillstreakMainMenu(client); return 0; }
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		g_iKsEyeEffect[client] = StringToInt(info);
		if (g_iKsEyeEffect[client] > 0 && g_iKsSheen[client] == 0)
			g_iKsSheen[client] = 1; // Team Shine default so eyes render
		if (g_iKsEyeEffect[client] > 0 && g_iKsTier[client] < 10)
			g_iKsTier[client] = 10;
		SaveKsCookie(client);
		ApplyKillstreakToClient(client);
		PrintToChat(client, "%s Pro Killstreak Eye Effect updated.", FUN_TAG);
		DisplayKillstreakMainMenu(client);
	}
	return 0;
}

void DisplayKsTierMenu(int client)
{
	Menu menu = new Menu(Handler_KsTier);
	menu.SetTitle("Select Killstreak Glow Tier:");
	menu.ExitBackButton = true;
	menu.AddItem("0", g_iKsTier[client] == 0 ? "[X] 0 (Natural Kills Only)" : "0 (Natural Kills Only)");
	menu.AddItem("5", g_iKsTier[client] == 5 ? "[X] 5 Kills (Subtle Glow)" : "5 Kills (Subtle Glow)");
	menu.AddItem("10", g_iKsTier[client] == 10 ? "[X] 10 Kills (Full Pro Glow)" : "10 Kills (Full Pro Glow)");
	menu.AddItem("20", g_iKsTier[client] == 20 ? "[X] 20 Kills (Max Intensity)" : "20 Kills (Max Intensity)");
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_KsTier(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack) { DisplayKillstreakMainMenu(client); return 0; }
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(item, info, sizeof(info));
		g_iKsTier[client] = StringToInt(info);
		SaveKsCookie(client);
		ApplyKillstreakToClient(client);
		PrintToChat(client, "%s Killstreak glow tier set to \x07FFD700%d\x01.", FUN_TAG, g_iKsTier[client]);
		DisplayKillstreakMainMenu(client);
	}
	return 0;
}

void ApplyKillstreakToClient(int client)
{
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int sheen = g_iKsSheen[client];
	int eye = g_iKsEyeEffect[client];
	int tier = g_iKsTier[client];

	if (LibraryExists("tf2attributes"))
	{
		for (int slot = 0; slot <= 2; slot++)
		{
			int wep = GetPlayerWeaponSlot(client, slot);
			if (wep <= MaxClients || !IsValidEntity(wep))
				continue;

			if (sheen == 0 && eye == 0)
			{
				TF2Attrib_RemoveByDefIndex(wep, 2025);
				TF2Attrib_RemoveByDefIndex(wep, 2014);
				TF2Attrib_RemoveByDefIndex(wep, 2013);
			}
			else
			{
				float ksTierVal = (eye > 0) ? 3.0 : 2.0;
				TF2Attrib_SetByDefIndex(wep, 2025, ksTierVal);
				if (sheen > 0)
					TF2Attrib_SetByDefIndex(wep, 2014, float(sheen));
				else
					TF2Attrib_RemoveByDefIndex(wep, 2014);

				if (eye > 0)
					TF2Attrib_SetByDefIndex(wep, 2013, float(eye));
				else
					TF2Attrib_RemoveByDefIndex(wep, 2013);
			}
		}
	}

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

	int victim = GetEntProp(entity, Prop_Send, "m_iPlayerIndex");
	if (victim <= 0 || victim > MaxClients)
		return;

	RagdollMode mode = g_PendingRagdollMode[victim];
	g_PendingRagdollMode[victim] = Ragdoll_Normal;
	if (mode == Ragdoll_Normal)
		return;

	// Don't override Golden or Ice statues from Extra Toys
	if (GetEntProp(entity, Prop_Send, "m_bGoldRagdoll") || GetEntProp(entity, Prop_Send, "m_bIceRagdoll"))
		return;

	float force[3], initVel[3];
	float dir[3];
	dir = g_fPendingRagdollDir[victim];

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
		PrintToChat(client, "%s Jump Pads are available in Sandbox, Low-Pop Freedom, or for VIP/Admins.", FUN_TAG);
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
	DispatchKeyValue(prop, "solid", "2");
	DispatchSpawn(prop);
	ActivateEntity(prop);

	// teleporter_light.mdl has no .phy hull, so SOLID_VPHYSICS (6) is non-solid.
	// Use SOLID_BBOX (2) with an explicit bounding box so Physics Gun raytraces hit it reliably.
	SetEntProp(prop, Prop_Send, "m_nSolidType", 2);
	SetEntProp(prop, Prop_Send, "m_usSolidFlags", 0);
	float mins[3] = { -24.0, -24.0, 0.0 };
	float maxs[3] = { 24.0, 24.0, 14.0 };
	SetEntPropVector(prop, Prop_Send, "m_vecMins", mins);
	SetEntPropVector(prop, Prop_Send, "m_vecMaxs", maxs);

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
		if (GetEntPropEnt(ent, Prop_Data, "m_hMoveParent") != -1)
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
				EmitSoundToAll(JUMPPAD_SOUND, ent, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85);

				if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
				{
					int color[4] = { 0, 220, 255, 220 };
					float ringPos[3];
					ringPos = g_JumpPads[i].origin;
					ringPos[2] += 8.0;
					TE_SetupBeamRingPoint(ringPos, 16.0, 96.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.35, 6.0, 0.0, color, 10, 0);
					TE_SendToAll();
				}
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// 6. Stock TF2 Soundboard (!vo / !sfx / !mutesfx)
// =========================================================================

public Action Command_MuteSfx(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	g_bSfxMuted[client] = !g_bSfxMuted[client];
	if (g_hCookieSfxMute != null && AreClientCookiesCached(client))
		SetClientCookie(client, g_hCookieSfxMute, g_bSfxMuted[client] ? "1" : "0");

	PrintToChat(client, "%s Soundboard audio is now %s for you.", FUN_TAG, g_bSfxMuted[client] ? "\x07FF5555MUTED\x01" : "\x0700FF66UNMUTED\x01");
	return Plugin_Handled;
}

public Action Command_Soundboard(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	DisplaySoundboardCategories(client);
	return Plugin_Handled;
}

void DisplaySoundboardCategories(int client)
{
	Menu menu = new Menu(Handler_SfxCategory);
	menu.SetTitle("TF2 Soundboard (!mutesfx to mute)\nAudio for you: %s", g_bSfxMuted[client] ? "Muted" : "Unmuted");
	menu.AddItem("boss", "Bosses & Announcer");
	menu.AddItem("class", "Class Classics");
	menu.AddItem("meme", "Chaos & Memes");
	menu.AddItem("mute", g_bSfxMuted[client] ? "Unmute Soundboard" : "Mute Soundboard");
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_SfxCategory(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(item, info, sizeof(info));

		if (StrEqual(info, "mute"))
		{
			Command_MuteSfx(client, 0);
			DisplaySoundboardCategories(client);
			return 0;
		}

		DisplaySoundboardList(client, info);
	}
	return 0;
}

void DisplaySoundboardList(int client, const char[] category)
{
	Menu menu = new Menu(Handler_SfxPlay);
	menu.SetTitle("TF2 Soundboard:");
	menu.ExitBackButton = true;

	char idx[8];
	for (int i = 0; i < MAX_SFX_ITEMS; i++)
	{
		if (StrEqual(g_sSfxCategory[i], category))
		{
			IntToString(i, idx, sizeof(idx));
			menu.AddItem(idx, g_sSfxNames[i]);
		}
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_SfxPlay(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		DisplaySoundboardCategories(client);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(client))
			return 0;

		bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
		float now = GetGameTime();
		if (!isAdmin && now < g_fNextSfxTime[client])
		{
			PrintToChat(client, "%s Soundboard cooldown: %.1fs remaining.", FUN_TAG, g_fNextSfxTime[client] - now);
			return 0;
		}

		char info[8];
		menu.GetItem(item, info, sizeof(info));
		int sfxIdx = StringToInt(info);
		if (sfxIdx < 0 || sfxIdx >= MAX_SFX_ITEMS)
			return 0;

		if (!isAdmin)
		{
			float cd = IsVipOrAdmin(client) ? 1.5 : 4.0;
			g_fNextSfxTime[client] = now + cd;
		}

		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || IsFakeClient(i) || g_bSfxMuted[i] || !Dim_IsSameDimension(i, client))
				continue;
			EmitSoundToClient(i, g_sSfxPaths[sfxIdx], client, SNDCHAN_AUTO, SNDLEVEL_TRAFFIC, SND_NOFLAGS, 0.85);
		}

		DisplaySoundboardList(client, g_sSfxCategory[sfxIdx]);
	}
	return 0;
}

// =========================================================================
// 7. Floating AFK Status (!afk [reason])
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
		if (IsClientInGame(i) && !IsFakeClient(i))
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

public Action Hook_AfkOnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (!g_cvEnabled.BoolValue || !IsSandboxOrLowPop())
		return Plugin_Continue;

	// In Sandbox/Trade/Low-Pop, AFK players cannot take or deal damage (prevents spawn-farming & godmode abuse)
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
	return Plugin_Continue;
}
