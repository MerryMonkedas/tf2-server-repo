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
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.2.0"
#define TOYS_TAG "\x0733CCFF[Extra Toys]\x01"

#define MAX_JUKEBOX_TRACKS 8

enum KillEffectType
{
	KillFX_Off = 0,
	KillFX_CombineDissolve,
	KillFX_HeavyDissolve,
	KillFX_CoreDissolve,
	KillFX_GoldStatue,
	KillFX_IceStatue
}

enum UpgradeAmmoType
{
	Ammo_None = 0,
	Ammo_Incendiary,
	Ammo_Explosive
}

enum struct AmmoBoxEntry
{
	int entRef;
	int ownerUserId;
	int team;
	UpgradeAmmoType ammoType;
	float expiresAt;
}

enum struct HealPropEntry
{
	int entRef;
	int ownerUserId;
	int team;
	float expiresAt;
}

enum struct JukeboxEntry
{
	int entRef;
	int trackIdx;
	float origin[3];
}

// ConVars
ConVar g_cvEnabled;

// Cookies
Handle g_hKillEffectCookie = null;

// Per-client state
KillEffectType g_KillEffect[MAXPLAYERS + 1];
KillEffectType g_PendingVictimKillFX[MAXPLAYERS + 1];
UpgradeAmmoType g_ClientAmmoType[MAXPLAYERS + 1];
int g_iClientAmmoShots[MAXPLAYERS + 1];
float g_fClientAmmoUntil[MAXPLAYERS + 1];
float g_fClientLastBlast[MAXPLAYERS + 1];
bool g_bInAmmoBlast = false;

float g_fNextAmmoBox[MAXPLAYERS + 1];
float g_fNextHealProp[MAXPLAYERS + 1];
float g_fNextAirstrike[MAXPLAYERS + 1];

AmmoBoxEntry g_AmmoBoxes[MAXPLAYERS + 1];
HealPropEntry g_HealProps[MAXPLAYERS + 1];
JukeboxEntry g_Jukeboxes[MAXPLAYERS + 1];

// Sprites & timers
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
Handle g_hWorldTickTimer = null;
bool g_bHasActiveBackProp = false;

static const char g_sJukeboxNames[MAX_JUKEBOX_TRACKS][] = {
	"Kazotsky Kick",
	"Conga!",
	"Mannrobics",
	"MvM Class Select",
	"Fortress Reel",
	"Bumper Car Go!",
	"Carousel of Curses",
	"Misfortune Teller"
};

static const char g_sJukeboxPaths[MAX_JUKEBOX_TRACKS][] = {
	"music/cossack_sandvich.wav",
	"music/conga_sketch_167bpm_01-04.wav",
	"music/mannrobics.wav",
	"music/mvm_class_select.wav",
	"music/fortress_reel_loop.wav",
	"music/bumper_car_go.wav",
	"music/carousel_of_curses.wav",
	"music/misfortune_teller.wav"
};

public Plugin myinfo =
{
	name        = "Extra Toys",
	author      = "TF2 Server Stack",
	description = "Zero-FastDL extra TF2 toys: Sci-Fi Kill Effects, Upgrade Ammo Boxes, Healing Beacon, Jukebox, and Airstrike Beacon",
	version     = PLUGIN_VERSION,
	url         = ""
};

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_l4d2_toys_enable", "1", "Enable Extra Toys (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	g_hKillEffectCookie = RegClientCookie("sm_l4d2_killeffect", "Preferred ragdoll kill effect (0-5)", CookieAccess_Public);

	RegConsoleCmd("sm_killeffect", Command_KillEffect, "Choose your Sci-Fi / Statue ragdoll kill effect");
	RegConsoleCmd("sm_dissolve",   Command_KillEffect, "Choose your Sci-Fi / Statue ragdoll kill effect");

	RegConsoleCmd("sm_ammobox",    Command_AmmoBox,    "Deploy an Incendiary or Explosive Upgrade Ammo Box");
	RegConsoleCmd("sm_incendiary", Command_Incendiary, "Deploy an Incendiary Upgrade Ammo Box");
	RegConsoleCmd("sm_explosive",  Command_Explosive,  "Deploy an Explosive Upgrade Ammo Box");

	RegConsoleCmd("sm_healprop",   Command_HealProp,   "Equip a wearable Healing Pack on your back");
	RegConsoleCmd("sm_healpack",   Command_HealProp,   "Equip a wearable Healing Pack on your back");
	RegConsoleCmd("sm_medpack",    Command_HealProp,   "Equip a wearable Healing Pack on your back");
	RegConsoleCmd("sm_gnome",      Command_HealProp,   "Equip a wearable Healing Pack on your back");

	RegConsoleCmd("sm_jukebox",    Command_Jukebox,    "Spawn an interactive TF2 Soundtrack Jukebox");
	RegConsoleCmd("sm_airstrike",  Command_Airstrike,  "Call in a Tactical Airstrike Beacon (VIP/Admin/Low-Pop)");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	ResetAllWorldEntities();

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, OnTakeDamagePre_KillEffect);
			SDKHook(i, SDKHook_OnTakeDamagePost, OnTakeDamagePost_UpgradeAmmo);
			if (AreClientCookiesCached(i))
				OnClientCookiesCached(i);
		}
	}
}

public void OnMapStart()
{
	PrecacheModel("models/items/ammopack_large.mdl", true);
	PrecacheModel("models/items/ammopack_small.mdl", true);
	PrecacheModel("models/items/medkit_large.mdl", true);
	PrecacheModel("models/props_spytech/tv001.mdl", true);

	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound("items/ammo_pickup.wav", true);
	PrecacheSound("items/smallmedkit1.wav", true);
	PrecacheSound("ambient/fire/ignite.wav", true);
	PrecacheSound("ambient/energy/zap1.wav", true);
	PrecacheSound("ambient/explosions/explode_1.wav", true);
	PrecacheSound("ambient/explosions/explode_4.wav", true);
	PrecacheSound("ambient/alarms/klaxon1.wav", true);

	for (int i = 0; i < MAX_JUKEBOX_TRACKS; i++)
		PrecacheSound(g_sJukeboxPaths[i], true);

	ResetAllWorldEntities();
	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		g_fNextAmmoBox[i] = 0.0;
		g_fNextHealProp[i] = 0.0;
		g_fNextAirstrike[i] = 0.0;
		ResetClientAmmo(i);
	}

	delete g_hWorldTickTimer;
	g_hWorldTickTimer = CreateTimer(0.5, Timer_WorldTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	delete g_hWorldTickTimer;
	ResetAllWorldEntities();
}

public void OnPluginEnd()
{
	delete g_hWorldTickTimer;
	ResetAllWorldEntities();
}

public void OnClientPutInServer(int client)
{
	g_KillEffect[client] = KillFX_Off;
	g_PendingVictimKillFX[client] = KillFX_Off;
	ResetClientAmmo(client);
	g_fNextAmmoBox[client] = 0.0;
	g_fNextHealProp[client] = 0.0;
	g_fNextAirstrike[client] = 0.0;
	SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamagePre_KillEffect);
	SDKHook(client, SDKHook_OnTakeDamagePost, OnTakeDamagePost_UpgradeAmmo);
}

public void OnClientCookiesCached(int client)
{
	if (g_hKillEffectCookie == null || IsFakeClient(client))
		return;

	char val[8];
	GetClientCookie(client, g_hKillEffectCookie, val, sizeof(val));
	int fx = StringToInt(val);
	if (fx < 0 || fx > view_as<int>(KillFX_IceStatue))
		fx = 0;
	g_KillEffect[client] = view_as<KillEffectType>(fx);
}

public void OnClientDisconnect(int client)
{
	ResetClientAmmo(client);
	DestroyClientAmmoBox(client);
	DestroyClientHealProp(client);
	DestroyClientJukebox(client);
	g_KillEffect[client] = KillFX_Off;
	g_PendingVictimKillFX[client] = KillFX_Off;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreTacticalToysAllowed())
	{
		ResetAllWorldEntities();
		for (int i = 1; i <= MaxClients; i++)
			ResetClientAmmo(i);
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ResetAllWorldEntities();
	for (int i = 1; i <= MaxClients; i++)
		ResetClientAmmo(i);
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		ResetClientAmmo(client);
}

// =========================================================================
// Helpers & Mode Gating
// =========================================================================

bool IsRestrictedCompetitiveMode()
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
		|| StrEqual(mode, "bowling", false));
}

bool AreTacticalToysAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;
	return !IsRestrictedCompetitiveMode();
}

bool IsLowPop()
{
	return (LibraryExists("server_core") && Core_IsLowPopActive());
}

bool IsVipOrAdmin(int client)
{
	return (CheckCommandAccess(client, "sm_l4d2_vip", ADMFLAG_RESERVATION, true)
		|| CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));
}

void ResetClientAmmo(int client)
{
	g_ClientAmmoType[client] = Ammo_None;
	g_iClientAmmoShots[client] = 0;
	g_fClientAmmoUntil[client] = 0.0;
	g_fClientLastBlast[client] = 0.0;
}

void ResetAllWorldEntities()
{
	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		DestroyClientAmmoBox(i);
		DestroyClientHealProp(i);
		DestroyClientJukebox(i);
	}
}

void EmitRing(const float origin[3], float startR, float endR, int r, int g, int b, float life = 0.6)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	float pos[3];
	pos[0] = origin[0];
	pos[1] = origin[1];
	pos[2] = origin[2] + 16.0;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 220;
	TE_SetupBeamRingPoint(pos, startR, endR, g_iBeamSprite, g_iHaloSprite, 0, 15, life, 6.0, 0.0, color, 8, 0);
	TE_SendToAll();
}

bool GetClientAimPoint(int client, float endPos[3], float maxDist = 240.0)
{
	float eyePos[3], eyeAng[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	TR_TraceRayFilter(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_NoPlayers, client);
	if (!TR_DidHit())
		return false;

	TR_GetEndPosition(endPos);
	if (maxDist > 0.0 && GetVectorDistance(eyePos, endPos) > maxDist)
	{
		float dir[3];
		MakeVectorFromPoints(eyePos, endPos, dir);
		NormalizeVector(dir, dir);
		ScaleVector(dir, maxDist);
		AddVectors(eyePos, dir, endPos);
	}
	return true;
}

public bool TraceFilter_NoPlayers(int entity, int contentsMask, any client)
{
	return (entity == 0 || entity > MaxClients);
}

// =========================================================================
// 1. Sci-Fi & Statue Kill Effects (!killeffect / !dissolve)
// =========================================================================

public Action Command_KillEffect(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!g_cvEnabled.BoolValue)
	{
		PrintToChat(client, "%s Extra Toys are currently disabled.", TOYS_TAG);
		return Plugin_Handled;
	}

	Menu menu = new Menu(MenuHandler_KillEffect);
	menu.SetTitle("Kill Effects (Current: %s)", GetKillEffectName(g_KillEffect[client]));
	menu.AddItem("0", "Off (Default Ragdoll)");
	menu.AddItem("1", "Combine Energy Dissolve");
	menu.AddItem("2", "Heavy Lightning Dissolve");
	menu.AddItem("3", "Core Vortex Dissolve");
	menu.AddItem("4", "Golden Statue (Saxxy)");
	menu.AddItem("5", "Ice Statue (Spy-cicle)");
	menu.Display(client, 20);
	return Plugin_Handled;
}

public int MenuHandler_KillEffect(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		int fx = StringToInt(info);
		if (fx < 0 || fx > view_as<int>(KillFX_IceStatue))
			fx = 0;

		g_KillEffect[param1] = view_as<KillEffectType>(fx);
		if (g_hKillEffectCookie != null && AreClientCookiesCached(param1))
			SetClientCookie(param1, g_hKillEffectCookie, info);

		PrintToChat(param1, "%s Kill Effect set to \x03%s\x01.", TOYS_TAG, GetKillEffectName(g_KillEffect[param1]));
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

public Action OnTakeDamagePre_KillEffect(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (!g_cvEnabled.BoolValue || attacker <= 0 || attacker > MaxClients || attacker == victim)
		return Plugin_Continue;
	if (!IsClientInGame(attacker) || !IsClientInGame(victim))
		return Plugin_Continue;

	KillEffectType fx = g_KillEffect[attacker];
	if (fx == KillFX_Off)
		return Plugin_Continue;

	// Account for crit/rampup (up to ~3.2x) so rockets/stickies don't gib the victim before our ragdoll effect spawns
	if ((damage * 3.2) >= float(GetClientHealth(victim)))
	{
		g_PendingVictimKillFX[victim] = fx;
		if (damagetype & (DMG_BLAST | DMG_ALWAYSGIB))
		{
			damagetype &= ~(DMG_BLAST | DMG_ALWAYSGIB);
			damagetype |= DMG_GENERIC;
			return Plugin_Changed;
		}
	}
	return Plugin_Continue;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnabled.BoolValue)
		return;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));

	if (victim > 0 && victim <= MaxClients)
	{
		ResetClientAmmo(victim);
		DestroyClientHealProp(victim);
		DestroyClientJukebox(victim);
	}

	if (attacker <= 0 || attacker > MaxClients || attacker == victim || !IsClientInGame(attacker))
		return;

	KillEffectType fx = g_KillEffect[attacker];
	if (fx == KillFX_Off)
		return;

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

	// Remove any stock ragdoll first so Golden/Ice Statue & Dissolve work cleanly on rockets, stickies, bullets & melee!
	int oldRag = GetEntPropEnt(victim, Prop_Send, "m_hRagdoll");
	if (oldRag > MaxClients && IsValidEntity(oldRag))
	{
		AcceptEntityInput(oldRag, "Kill");
	}

	int ragdoll = CreateEntityByName("tf_ragdoll");
	if (ragdoll == -1)
		return;

	SetEntPropVector(ragdoll, Prop_Send, "m_vecRagdollOrigin", deathPos);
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
		ApplyDissolverToRagdoll(ragdoll, fx, deathPos);
	}
	else
	{
		// Golden or Ice sparkle ring feedback
		if (fx == KillFX_GoldStatue)
			EmitRing(deathPos, 10.0, 90.0, 255, 215, 40, 0.5);
		else
			EmitRing(deathPos, 10.0, 90.0, 120, 220, 255, 0.5);
	}
}

void ApplyDissolverToRagdoll(int ragdoll, KillEffectType fx, const float rPos[3])
{
	if (ragdoll <= MaxClients || !IsValidEntity(ragdoll))
		return;

	EmitRing(rPos, 10.0, 95.0, 80, 210, 255, 0.5);
	EmitAmbientSound("ambient/energy/zap1.wav", rPos, ragdoll, 80);

	int dissolver = CreateEntityByName("env_entity_dissolver");
	if (dissolver == -1)
		return;

	char dType[4];
	if (fx == KillFX_CombineDissolve)      strcopy(dType, sizeof(dType), "0");
	else if (fx == KillFX_HeavyDissolve)   strcopy(dType, sizeof(dType), "1");
	else                                   strcopy(dType, sizeof(dType), "3");

	char targetName[32];
	FormatEx(targetName, sizeof(targetName), "l4d2_rag_%d", ragdoll);
	DispatchKeyValue(ragdoll, "targetname", targetName);

	DispatchKeyValue(dissolver, "dissolvetype", dType);
	DispatchKeyValue(dissolver, "magnitude", "15");
	DispatchKeyValue(dissolver, "target", targetName);
	DispatchSpawn(dissolver);
	AcceptEntityInput(dissolver, "Dissolve");
	AcceptEntityInput(dissolver, "Kill");
}

// =========================================================================
// 2. Tactical Upgrade Ammo Boxes (!ammobox / !incendiary / !explosive)
// =========================================================================

public Action Command_AmmoBox(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreTacticalToysAllowed())
	{
		PrintToChat(client, "%s Upgrade Ammo Boxes are disabled in this gamemode.", TOYS_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "incendiary", false) || StrEqual(arg, "fire", false))
		{
			DeployAmmoBox(client, Ammo_Incendiary);
			return Plugin_Handled;
		}
		if (StrEqual(arg, "explosive", false) || StrEqual(arg, "blast", false))
		{
			DeployAmmoBox(client, Ammo_Explosive);
			return Plugin_Handled;
		}
	}

	Menu menu = new Menu(MenuHandler_AmmoBox);
	menu.SetTitle("Deploy Upgrade Ammo Box");
	menu.AddItem("1", "Incendiary Rounds (Ignites enemies on hit)");
	menu.AddItem("2", "Explosive Rounds (Mini-blast + knockback)");
	menu.Display(client, 20);
	return Plugin_Handled;
}

public Action Command_Incendiary(int client, int args)
{
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
		DeployAmmoBox(client, Ammo_Incendiary);
	return Plugin_Handled;
}

public Action Command_Explosive(int client, int args)
{
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
		DeployAmmoBox(client, Ammo_Explosive);
	return Plugin_Handled;
}

public int MenuHandler_AmmoBox(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Select && IsClientInGame(param1) && IsPlayerAlive(param1))
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		DeployAmmoBox(param1, (StringToInt(info) == 2) ? Ammo_Explosive : Ammo_Incendiary);
	}
	return 0;
}

void DeployAmmoBox(int client, UpgradeAmmoType ammoType)
{
	if (!AreTacticalToysAllowed())
	{
		PrintToChat(client, "%s Upgrade Ammo Boxes are disabled in this gamemode.", TOYS_TAG);
		return;
	}

	float now = GetGameTime();
	if (now < g_fNextAmmoBox[client] && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Ammo Box on cooldown (%.0fs remaining).", TOYS_TAG, g_fNextAmmoBox[client] - now);
		return;
	}

	DestroyClientAmmoBox(client);

	float pos[3];
	if (!GetClientAimPoint(client, pos, 140.0))
		GetClientAbsOrigin(client, pos);
	pos[2] += 4.0;

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", "models/items/ammopack_large.mdl");
	DispatchKeyValue(prop, "solid", "0");
	DispatchKeyValueVector(prop, "origin", pos);
	DispatchSpawn(prop);
	Dim_TagEntityToClient(prop, client);

	if (ammoType == Ammo_Incendiary)
		SetEntityRenderColor(prop, 255, 110, 20, 255);
	else
		SetEntityRenderColor(prop, 255, 220, 40, 255);

	g_AmmoBoxes[client].entRef = EntIndexToEntRef(prop);
	g_AmmoBoxes[client].ownerUserId = GetClientUserId(client);
	g_AmmoBoxes[client].team = GetClientTeam(client);
	g_AmmoBoxes[client].ammoType = ammoType;
	g_AmmoBoxes[client].expiresAt = now + 35.0;

	g_fNextAmmoBox[client] = now + 40.0;

	// Immediately grant to deployer as well
	GrantClientUpgradeAmmo(client, ammoType);

	EmitAmbientSound("items/ammo_pickup.wav", pos, prop);
	PrintToChatAll("%s \x03%N\x01 deployed an \x07FFAA00%s Ammo Box\x01! Walk near it to load up.",
		TOYS_TAG, client, (ammoType == Ammo_Incendiary) ? "Incendiary" : "Explosive");
}

void GrantClientUpgradeAmmo(int client, UpgradeAmmoType ammoType)
{
	g_ClientAmmoType[client] = ammoType;
	g_iClientAmmoShots[client] = 12;
	g_fClientAmmoUntil[client] = GetGameTime() + 18.0;

	EmitSoundToClient(client, "items/ammo_pickup.wav");
	PrintToChat(client, "%s Loaded \x07FFAA0012 %s Rounds\x01 (18s)!",
		TOYS_TAG, (ammoType == Ammo_Incendiary) ? "Incendiary" : "Explosive");
}

void DestroyClientAmmoBox(int client)
{
	if (g_AmmoBoxes[client].entRef != 0 && g_AmmoBoxes[client].entRef != INVALID_ENT_REFERENCE)
	{
		int ent = EntRefToEntIndex(g_AmmoBoxes[client].entRef);
		if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}
	g_AmmoBoxes[client].entRef = INVALID_ENT_REFERENCE;
	g_AmmoBoxes[client].ammoType = Ammo_None;
	g_AmmoBoxes[client].expiresAt = 0.0;
}

public void OnTakeDamagePost_UpgradeAmmo(int victim, int attacker, int inflictor, float damage, int damagetype)
{
	if (!g_cvEnabled.BoolValue || attacker <= 0 || attacker > MaxClients || attacker == victim)
		return;
	if (!IsClientInGame(attacker) || !IsClientInGame(victim) || !IsPlayerAlive(victim))
		return;
	if (GetClientTeam(attacker) == GetClientTeam(victim))
		return;
	if (g_ClientAmmoType[attacker] == Ammo_None)
		return;

	float now = GetGameTime();
	if (now > g_fClientAmmoUntil[attacker] || g_iClientAmmoShots[attacker] <= 0)
	{
		ResetClientAmmo(attacker);
		return;
	}

	// Prevent recursive splash damage from our own explosive rounds (still works with rockets/pipes/melee/bullets!)
	if (g_bInAmmoBlast)
		return;
	if (now - g_fClientLastBlast[attacker] < 0.22)
		return;

	g_fClientLastBlast[attacker] = now;
	g_iClientAmmoShots[attacker]--;

	float vPos[3];
	GetClientAbsOrigin(victim, vPos);

	if (g_ClientAmmoType[attacker] == Ammo_Incendiary)
	{
		TF2_IgnitePlayer(victim, attacker);
		EmitRing(vPos, 10.0, 90.0, 255, 100, 20, 0.35);
		EmitAmbientSound("ambient/fire/ignite.wav", vPos, victim);
	}
	else if (g_ClientAmmoType[attacker] == Ammo_Explosive)
	{
		EmitRing(vPos, 10.0, 140.0, 255, 200, 40, 0.4);
		EmitAmbientSound("ambient/explosions/explode_4.wav", vPos, victim);

		g_bInAmmoBlast = true;
		int attackerTeam = GetClientTeam(attacker);
		for (int i = 1; i <= MaxClients; i++)
		{
			if (!IsClientInGame(i) || !IsPlayerAlive(i) || GetClientTeam(i) == attackerTeam)
				continue;
			if (!Dim_IsSameDimension(i, attacker))
				continue;
			float tPos[3];
			GetClientAbsOrigin(i, tPos);
			if (GetVectorDistance(vPos, tPos) <= 135.0)
			{
				SDKHooks_TakeDamage(i, attacker, attacker, 24.0, DMG_BLAST);
				float push[3];
				MakeVectorFromPoints(vPos, tPos, push);
				NormalizeVector(push, push);
				ScaleVector(push, 260.0);
				push[2] = 190.0;
				TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
			}
		}
		g_bInAmmoBlast = false;
	}

	if (g_iClientAmmoShots[attacker] <= 0)
	{
		PrintToChat(attacker, "%s Your upgraded rounds have run out.", TOYS_TAG);
		ResetClientAmmo(attacker);
	}
}

// =========================================================================
// 3. Portable Healing Prop / "Healing Gnome" (!healprop / !gnome)
// =========================================================================

void PositionPropBehindPlayerBack(int client, int prop, float backDist = 20.0, float heightOffset = 40.0, float scale = 1.0, bool setScale = false)
{
	float origin[3], ang[3], fwd[3], backPos[3];
	GetClientAbsOrigin(client, origin);
	GetClientAbsAngles(client, ang);
	ang[0] = 0.0;
	ang[2] = 0.0;

	GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
	backPos[0] = origin[0] - (fwd[0] * backDist);
	backPos[1] = origin[1] - (fwd[1] * backDist);
	backPos[2] = origin[2] + heightOffset;

	TeleportEntity(prop, backPos, ang, NULL_VECTOR);
	if (setScale && scale != 1.0 && HasEntProp(prop, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(prop, Prop_Send, "m_flModelScale", scale);
}

public void OnGameFrame()
{
	if (!g_bHasActiveBackProp)
		return;

	bool anyActive = false;

	for (int client = 1; client <= MaxClients; client++)
	{
		bool hasHeal = (g_HealProps[client].entRef != 0 && g_HealProps[client].entRef != INVALID_ENT_REFERENCE);
		bool hasJuke = (g_Jukeboxes[client].entRef != 0 && g_Jukeboxes[client].entRef != INVALID_ENT_REFERENCE);

		if (!hasHeal && !hasJuke)
			continue;

		if (!IsClientInGame(client) || !IsPlayerAlive(client))
		{
			if (hasHeal)
				DestroyClientHealProp(client);
			if (hasJuke)
				DestroyClientJukebox(client);
			continue;
		}

		if (hasHeal)
		{
			int ent = EntRefToEntIndex(g_HealProps[client].entRef);
			if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
			{
				g_HealProps[client].entRef = INVALID_ENT_REFERENCE;
			}
			else
			{
				PositionPropBehindPlayerBack(client, ent, 22.0, 40.0);
				anyActive = true;
			}
		}

		if (hasJuke)
		{
			int ent = EntRefToEntIndex(g_Jukeboxes[client].entRef);
			if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
			{
				g_Jukeboxes[client].entRef = INVALID_ENT_REFERENCE;
			}
			else
			{
				// Offset slightly higher if player is carrying both Heal Pack and Jukebox
				float hOff = hasHeal ? 58.0 : 44.0;
				PositionPropBehindPlayerBack(client, ent, 24.0, hOff);
				anyActive = true;
			}
		}
	}

	g_bHasActiveBackProp = anyActive;
}

public Action Command_HealProp(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreTacticalToysAllowed())
	{
		PrintToChat(client, "%s Portable Healing Props are disabled in this gamemode.", TOYS_TAG);
		return Plugin_Handled;
	}

	// Toggle off if already carrying one
	if (g_HealProps[client].entRef != 0 && g_HealProps[client].entRef != INVALID_ENT_REFERENCE
		&& EntRefToEntIndex(g_HealProps[client].entRef) != INVALID_ENT_REFERENCE)
	{
		DestroyClientHealProp(client);
		PrintToChat(client, "%s Healing Pack unequipped.", TOYS_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextHealProp[client] && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Healing Pack on cooldown (%.0fs remaining).", TOYS_TAG, g_fNextHealProp[client] - now);
		return Plugin_Handled;
	}

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return Plugin_Handled;

	DispatchKeyValue(prop, "model", "models/items/medkit_large.mdl");
	DispatchKeyValue(prop, "solid", "0");
	DispatchKeyValue(prop, "DisableBoneFollowers", "1");
	DispatchSpawn(prop);
	ActivateEntity(prop);
	SetEntProp(prop, Prop_Send, "m_nSolidType", 0);
	Dim_TagEntityToClient(prop, client);
	SetEntityRenderMode(prop, RENDER_TRANSCOLOR);
	SetEntityRenderColor(prop, 100, 255, 130, 255);

	// Track unparented behind the player's back (always visible in thirdperson, taunts, and to other players)
	PositionPropBehindPlayerBack(client, prop, 22.0, 40.0, 1.15, true);
	g_bHasActiveBackProp = true;

	float pos[3];
	GetClientAbsOrigin(client, pos);

	g_HealProps[client].entRef = EntIndexToEntRef(prop);
	g_HealProps[client].ownerUserId = GetClientUserId(client);
	g_HealProps[client].team = GetClientTeam(client);
	g_HealProps[client].expiresAt = now + 35.0;
	g_fNextHealProp[client] = now + 45.0;

	EmitAmbientSound("items/smallmedkit1.wav", pos, client);
	PrintToChatAll("%s \x03%N\x01 equipped a \x0766FF88Healing Pack\x01 (+6 HP/s aura on their back for 35s)!", TOYS_TAG, client);
	return Plugin_Handled;
}

void DestroyClientHealProp(int client)
{
	if (g_HealProps[client].entRef != 0 && g_HealProps[client].entRef != INVALID_ENT_REFERENCE)
	{
		int ent = EntRefToEntIndex(g_HealProps[client].entRef);
		if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}
	g_HealProps[client].entRef = INVALID_ENT_REFERENCE;
	g_HealProps[client].expiresAt = 0.0;
}

// =========================================================================
// 4. Interactive TF2 Jukebox (!jukebox)
// =========================================================================

public Action Command_Jukebox(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreTacticalToysAllowed())
	{
		PrintToChat(client, "%s Jukebox is disabled in this gamemode.", TOYS_TAG);
		return Plugin_Handled;
	}

	Menu menu = new Menu(MenuHandler_Jukebox);
	menu.SetTitle("TF2 Soundtrack Jukebox");
	for (int i = 0; i < MAX_JUKEBOX_TRACKS; i++)
	{
		char idxStr[8];
		IntToString(i, idxStr, sizeof(idxStr));
		menu.AddItem(idxStr, g_sJukeboxNames[i]);
	}
	menu.AddItem("stop", "Stop & Remove My Jukebox");
	menu.Display(client, 20);
	return Plugin_Handled;
}

public int MenuHandler_Jukebox(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	if (action == MenuAction_Select && IsClientInGame(param1))
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "stop"))
		{
			DestroyClientJukebox(param1);
			PrintToChat(param1, "%s Jukebox removed.", TOYS_TAG);
			return 0;
		}

		int track = StringToInt(info);
		if (track < 0 || track >= MAX_JUKEBOX_TRACKS)
			return 0;

		SpawnOrPlayJukebox(param1, track);
	}
	return 0;
}

void SpawnOrPlayJukebox(int client, int trackIdx)
{
	DestroyClientJukebox(client);

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", "models/props_spytech/tv001.mdl");
	DispatchKeyValue(prop, "solid", "0");
	DispatchKeyValue(prop, "DisableBoneFollowers", "1");
	DispatchSpawn(prop);
	ActivateEntity(prop);
	SetEntProp(prop, Prop_Send, "m_nSolidType", 0);
	Dim_TagEntityToClient(prop, client);
	SetEntityRenderMode(prop, RENDER_TRANSCOLOR);
	SetEntityRenderColor(prop, 90, 220, 255, 255);

	// Track unparented behind the player's back (always visible in thirdperson, taunts, and to other players)
	PositionPropBehindPlayerBack(client, prop, 24.0, 44.0, 0.7, true);
	g_bHasActiveBackProp = true;

	float pos[3];
	GetClientAbsOrigin(client, pos);

	g_Jukeboxes[client].entRef = EntIndexToEntRef(prop);
	g_Jukeboxes[client].trackIdx = trackIdx;
	g_Jukeboxes[client].origin[0] = pos[0];
	g_Jukeboxes[client].origin[1] = pos[1];
	g_Jukeboxes[client].origin[2] = pos[2];

	// Room-sized sound level (82 dB) emitted ONLY to players in the same dimension
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && Dim_IsSameDimension(i, client))
		{
			EmitSoundToClient(i, g_sJukeboxPaths[trackIdx], prop, SNDCHAN_STATIC, 82, SND_NOFLAGS, 1.0);
		}
	}
	EmitRing(pos, 12.0, 140.0, 80, 220, 255, 0.7);
	PrintToChatAll("%s \x03%N\x01 is carrying a \x03Jukebox\x01 playing \x03%s\x01!", TOYS_TAG, client, g_sJukeboxNames[trackIdx]);
}

void DestroyClientJukebox(int client)
{
	if (g_Jukeboxes[client].entRef != 0 && g_Jukeboxes[client].entRef != INVALID_ENT_REFERENCE)
	{
		int ent = EntRefToEntIndex(g_Jukeboxes[client].entRef);
		if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		{
			if (g_Jukeboxes[client].trackIdx >= 0 && g_Jukeboxes[client].trackIdx < MAX_JUKEBOX_TRACKS)
				StopSound(ent, SNDCHAN_STATIC, g_sJukeboxPaths[g_Jukeboxes[client].trackIdx]);
			AcceptEntityInput(ent, "Kill");
		}
	}
	g_Jukeboxes[client].entRef = INVALID_ENT_REFERENCE;
	g_Jukeboxes[client].trackIdx = -1;
}

// =========================================================================
// 5. Tactical Airstrike Beacon (!airstrike)
// =========================================================================

public Action Command_Airstrike(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!AreTacticalToysAllowed())
	{
		PrintToChat(client, "%s Airstrikes are disabled in this gamemode.", TOYS_TAG);
		return Plugin_Handled;
	}

	if (!IsVipOrAdmin(client) && !IsLowPop())
	{
		PrintToChat(client, "%s !airstrike is restricted to VIP/Admin (or low-pop Sandbox/Trade).", TOYS_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextAirstrike[client] && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Airstrike on cooldown (%.0fs remaining).", TOYS_TAG, g_fNextAirstrike[client] - now);
		return Plugin_Handled;
	}

	float targetPos[3];
	if (!GetClientAimPoint(client, targetPos, 1600.0))
	{
		PrintToChat(client, "%s Look at a valid ground location to mark the airstrike.", TOYS_TAG);
		return Plugin_Handled;
	}

	float eyeAng[3], fwd[3];
	GetClientEyeAngles(client, eyeAng);
	eyeAng[0] = 0.0;
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	g_fNextAirstrike[client] = now + 55.0;

	// Visual beacon laser from sky
	float skyPos[3];
	skyPos[0] = targetPos[0];
	skyPos[1] = targetPos[1];
	skyPos[2] = targetPos[2] + 600.0;

	if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
	{
		int color[4] = { 255, 40, 40, 255 };
		if (GetClientTeam(client) == 3)
		{
			color[0] = 40; color[1] = 140; color[2] = 255;
		}
		TE_SetupBeamPoints(targetPos, skyPos, g_iBeamSprite, g_iHaloSprite, 0, 15, 2.8, 12.0, 12.0, 1, 0.0, color, 10);
		TE_SendToAll();
	}

	EmitAmbientSound("ambient/alarms/klaxon1.wav", targetPos, SOUND_FROM_WORLD, SNDLEVEL_GUNFIRE);
	PrintToChatAll("%s \x07FF3333AIRSTRIKE INCOMING!\x01 Called in by \x03%N\x01 — take cover!", TOYS_TAG, client);

	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(GetClientTeam(client));
	pack.WriteCell(0); // strike index 0..6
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

	if (!AreTacticalToysAllowed())
		return Plugin_Stop;

	int attacker = GetClientOfUserId(userId);
	if (attacker <= 0 || !IsClientInGame(attacker))
		attacker = 0;

	// Sweep -240 to +240 HU along facing vector
	float offset = -240.0 + (float(step) * 80.0);
	float strikePos[3];
	strikePos[0] = basePos[0] + (fwd[0] * offset) + GetRandomFloat(-35.0, 35.0);
	strikePos[1] = basePos[1] + (fwd[1] * offset) + GetRandomFloat(-35.0, 35.0);
	strikePos[2] = basePos[2] + 12.0;

	// Visual blast + dimension-isolated sound
	EmitRing(strikePos, 15.0, 210.0, 255, 130, 30, 0.55);
	for (int s = 1; s <= MaxClients; s++)
	{
		if (IsClientInGame(s) && !IsFakeClient(s) && Dim_IsSameDimension(s, attacker))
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

	// Fair team-safe, godmode-safe, & dimension-isolated splash damage
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		if (!Dim_IsSameDimension(i, attacker))
			continue;
		if (i != attacker && GetClientTeam(i) == team)
			continue;
		if (GetEntProp(i, Prop_Data, "m_takedamage") == 0 || TF2_IsPlayerInCondition(i, TFCond_Ubercharged))
			continue;

		float pPos[3];
		GetClientAbsOrigin(i, pPos);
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

// =========================================================================
// Shared 0.5s World Tick (Ammo Box Pickups & Healing Prop Auras)
// =========================================================================

public Action Timer_WorldTick(Handle timer)
{
	static int s_tickCount = 0;
	s_tickCount++;
	float now = GetGameTime();

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		// 1. Upgrade Ammo Boxes
		if (g_AmmoBoxes[owner].entRef != 0 && g_AmmoBoxes[owner].entRef != INVALID_ENT_REFERENCE)
		{
			int ent = EntRefToEntIndex(g_AmmoBoxes[owner].entRef);
			if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent) || now >= g_AmmoBoxes[owner].expiresAt)
			{
				DestroyClientAmmoBox(owner);
			}
			else
			{
				float boxPos[3];
				GetEntPropVector(ent, Prop_Send, "m_vecOrigin", boxPos);

				if (s_tickCount % 4 == 0)
				{
					if (g_AmmoBoxes[owner].ammoType == Ammo_Incendiary)
						EmitRing(boxPos, 15.0, 95.0, 255, 110, 20, 0.7);
					else
						EmitRing(boxPos, 15.0, 95.0, 255, 220, 40, 0.7);
				}

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c) || GetClientTeam(c) != g_AmmoBoxes[owner].team)
						continue;
					if (!Dim_IsSameDimension(c, ent))
						continue;
					if (g_ClientAmmoType[c] == g_AmmoBoxes[owner].ammoType && g_iClientAmmoShots[c] >= 12)
						continue;

					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(boxPos, pPos) <= 85.0)
					{
						GrantClientUpgradeAmmo(c, g_AmmoBoxes[owner].ammoType);
					}
				}
			}
		}

		// 2. Carried Healing Packs (pulse every 1.0s around the carrier's live position)
		if ((s_tickCount % 2 == 0) && g_HealProps[owner].entRef != 0 && g_HealProps[owner].entRef != INVALID_ENT_REFERENCE)
		{
			int ent = EntRefToEntIndex(g_HealProps[owner].entRef);
			if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent) || !IsClientInGame(owner) || !IsPlayerAlive(owner) || now >= g_HealProps[owner].expiresAt)
			{
				DestroyClientHealProp(owner);
			}
			else
			{
				float hPos[3];
				GetClientAbsOrigin(owner, hPos);
				EmitRing(hPos, 20.0, 180.0, 90, 255, 130, 0.8);

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c) || GetClientTeam(c) != g_HealProps[owner].team)
						continue;
					if (!Dim_IsSameDimension(c, owner))
						continue;

					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(hPos, pPos) <= 180.0)
					{
						int hp = GetClientHealth(c);
						int maxHp = GetEntProp(c, Prop_Data, "m_iMaxHealth");
						if (hp < maxHp)
						{
							int nextHp = hp + 6;
							if (nextHp > maxHp)
								nextHp = maxHp;
							SetEntityHealth(c, nextHp);
						}
					}
				}
			}
		}
	}

	return Plugin_Continue;
}
