#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>
#include <server_core>

#undef REQUIRE_PLUGIN
#include <adminmenu>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "0.3.4"
#define CORE_TAG "\x04[ServerCore]\x01"
#define HP_PREFIX "\x04[HP]\x01"

enum CoreMenuActionKind
{
	CoreMenu_God = 0,
	CoreMenu_Buddha = 1,
	CoreMenu_HP = 2
};

public Plugin myinfo =
{
	name = "TF2 Server Core",
	author = "Monkedas",
	description = "Central mode/map resolver, grapple & x10 policy/voting, god/buddha, /hp, admin menu entries, and shared natives/forwards",
	version = PLUGIN_VERSION,
	url = ""
};

char g_sActiveMode[64] = "none";
char g_sCurrentMap[PLATFORM_MAX_PATH] = "";

bool g_bGrappleHardBlocked = false;
bool g_bGrappleAllowedByRule = true;
bool g_bGrappleEnabled = false;
bool g_bGrappleVoteInProgress = false;

bool g_bX10Enabled = false;
bool g_bX10VoteInProgress = false;

bool g_bRandomizerEnabled = false;
bool g_bRandomizerVoteInProgress = false;

bool g_bGodMode[MAXPLAYERS + 1];
bool g_bBuddhaMode[MAXPLAYERS + 1];
bool g_bFriendlyMode[MAXPLAYERS + 1];
bool g_bRobotMode[MAXPLAYERS + 1];
bool g_bGhostMode[MAXPLAYERS + 1];
bool g_bRainbowMode[MAXPLAYERS + 1];
bool g_bRegenMode[MAXPLAYERS + 1];

float g_fLastFriendlyToggle[MAXPLAYERS + 1];
float g_fLastRespawnMe[MAXPLAYERS + 1];
float g_fLastYeet[MAXPLAYERS + 1];
float g_fLastSpawnBounceNotice[MAXPLAYERS + 1];
int g_iRainbowStep[MAXPLAYERS + 1];
int g_iVoicePitch[MAXPLAYERS + 1];

int g_iMenuTargetUserId[MAXPLAYERS + 1];
CoreMenuActionKind g_eMenuKind[MAXPLAYERS + 1];

float g_fLastGrappleVoteTime = -999.0;
float g_fLastX10VoteTime = -999.0;
float g_fLastX10CreditTime = -999.0;
float g_fLastRandomizerVoteTime = -999.0;

int g_iGrappleVotesYes = 0;
int g_iGrappleVotesNo = 0;
int g_iX10VotesYes = 0;
int g_iX10VotesNo = 0;
int g_iRandomizerVotesYes = 0;
int g_iRandomizerVotesNo = 0;

TopMenu g_hAdminMenu = null;

ConVar g_cvGrappleHookEnable;
ConVar g_cvDefaultAllowGrapple;
ConVar g_cvGrappleVoteEnabled;
ConVar g_cvGrappleVoteCooldown;
ConVar g_cvGrappleVoteMinPlayers;
ConVar g_cvGrappleVotePassRatio;
ConVar g_cvGrappleVoteDuration;

ConVar g_cvX10Enable;
ConVar g_cvX10VoteEnabled;
ConVar g_cvX10VoteCooldown;
ConVar g_cvX10VoteMinPlayers;
ConVar g_cvX10VotePassRatio;
ConVar g_cvX10VoteDuration;
ConVar g_cvX10CreditInterval;

ConVar g_cvRandomizerEnable;
ConVar g_cvRandomizerVoteEnabled;
ConVar g_cvRandomizerVoteCooldown;
ConVar g_cvRandomizerVoteMinPlayers;
ConVar g_cvRandomizerVotePassRatio;
ConVar g_cvRandomizerVoteDuration;
ConVar g_cvLowPopThreshold;
ConVar g_cvVoiceSpam;
ConVar g_cvMaxVoiceDelay;

bool g_bLowPopFreedomActive = false;
int g_iNextSpeakTimeOffset = -1;

GlobalForward g_fwdOnModeChanged;
GlobalForward g_fwdOnGrappleStateChanged;
GlobalForward g_fwdOnLowPopChanged;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("Core_GetActiveMode", Native_GetActiveMode);
	CreateNative("Core_IsGrappleAllowed", Native_IsGrappleAllowed);
	CreateNative("Core_IsGrappleEnabled", Native_IsGrappleEnabled);
	CreateNative("Core_IsLowPopActive", Native_IsLowPopActive);

	g_fwdOnModeChanged = CreateGlobalForward("Core_OnModeChanged", ET_Ignore, Param_String, Param_String, Param_String);
	g_fwdOnGrappleStateChanged = CreateGlobalForward("Core_OnGrappleStateChanged", ET_Ignore, Param_Cell, Param_Cell);
	g_fwdOnLowPopChanged = CreateGlobalForward("Core_OnLowPopChanged", ET_Ignore, Param_Cell);

	RegPluginLibrary("server_core");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	CreateConVar("sm_servercore_version", PLUGIN_VERSION, "TF2 Server Core version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	g_cvDefaultAllowGrapple   = CreateConVar("sm_core_grapple_default_allow", "1", "Allow grappling by default when not hard-blocked by mode/map (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvGrappleVoteEnabled    = CreateConVar("sm_core_grapple_vote_enable", "1", "Allow players to vote to toggle grapple hooks when not hard-blocked (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvGrappleVoteCooldown   = CreateConVar("sm_core_grapple_vote_cooldown", "60.0", "Cooldown in seconds between grapple votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvGrappleVoteMinPlayers = CreateConVar("sm_core_grapple_vote_minplayers", "1", "Minimum human players required to start a grapple vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvGrappleVotePassRatio  = CreateConVar("sm_core_grapple_vote_ratio", "0.60", "Fraction of votes needed to pass a grapple vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvGrappleVoteDuration   = CreateConVar("sm_core_grapple_vote_duration", "15", "Seconds a grapple vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);

	g_cvX10VoteEnabled      = CreateConVar("sm_core_x10_vote_enable", "1", "Allow players to vote to toggle x10 (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvX10VoteCooldown     = CreateConVar("sm_core_x10_vote_cooldown", "90.0", "Cooldown in seconds between x10 votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvX10VoteMinPlayers   = CreateConVar("sm_core_x10_vote_minplayers", "1", "Minimum human players required to start an x10 vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvX10VotePassRatio    = CreateConVar("sm_core_x10_vote_ratio", "0.60", "Fraction of votes needed to pass an x10 vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvX10VoteDuration     = CreateConVar("sm_core_x10_vote_duration", "15", "Seconds an x10 vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);
	g_cvX10CreditInterval   = CreateConVar("sm_core_x10_credit_interval", "600.0", "Minimum seconds between x10 developer credit chat messages (0 = block)", FCVAR_NOTIFY, true, 0.0, false);

	g_cvRandomizerVoteEnabled    = CreateConVar("sm_core_randomizer_vote_enable", "1", "Allow players to vote to toggle Randomizer (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvRandomizerVoteCooldown   = CreateConVar("sm_core_randomizer_vote_cooldown", "90.0", "Cooldown in seconds between Randomizer votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvRandomizerVoteMinPlayers = CreateConVar("sm_core_randomizer_vote_minplayers", "1", "Minimum human players required to start a Randomizer vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvRandomizerVotePassRatio  = CreateConVar("sm_core_randomizer_vote_ratio", "0.60", "Fraction of votes needed to pass a Randomizer vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvRandomizerVoteDuration   = CreateConVar("sm_core_randomizer_vote_duration", "15", "Seconds a Randomizer vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);
	g_cvLowPopThreshold     = CreateConVar("sm_core_lowpop_threshold", "3", "Enable low-pop freedom (public sandbox/vehicles) when human players < threshold (0 = disabled)", FCVAR_NOTIFY, true, 0.0, true, 32.0);
	g_cvVoiceSpam           = CreateConVar("sm_core_voicespam", "1", "Allow players to spam voice commands (voicemenu) without cooldown (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvVoiceSpam.AddChangeHook(OnVoiceSpamChanged);

	g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	g_cvX10Enable = FindConVar("tf2x10_enabled");
	g_cvRandomizerEnable = FindConVar("randomizer_enabled");
	g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	ApplyVoiceSpamSetting();

	RegConsoleCmd("sm_votegrapple", Command_VoteGrapple, "Vote to toggle grappling hooks on or off");
	RegConsoleCmd("sm_votex10", Command_VoteX10, "Vote to toggle x10 on or off");
	RegConsoleCmd("sm_voterandomizer", Command_VoteRandomizer, "Vote to toggle Randomizer on or off");
	RegConsoleCmd("sm_commands", Command_Help, "Open the categorized server commands menu");
	RegConsoleCmd("sm_cmds", Command_Help, "Open the categorized server commands menu");
	RegConsoleCmd("sm_pitch", Command_VoicePitch, "Set your character voice pitch (25-255, 100 = normal): sm_pitch [value|reset]");
	RegConsoleCmd("sm_voicepitch", Command_VoicePitch, "Set your character voice pitch (25-255, 100 = normal): sm_voicepitch [value|reset]");
	AddCommandListener(CommandListener_Help, "sm_help");
	AddCommandListener(CommandListener_Voicemenu, "voicemenu");
	AddNormalSoundHook(Hook_NormalSound);

	// Self-fun & folded utility commands (mode-gated)
	RegConsoleCmd("sm_friendly", Command_Friendly, "Toggle Friendly Mode (no damage dealt or taken)");
	RegConsoleCmd("sm_robot", Command_Robot, "Toggle MvM Robot model");
	RegConsoleCmd("sm_robotize", Command_Robot, "Toggle MvM Robot model");
	RegConsoleCmd("sm_ghost", Command_Ghost, "Toggle Halloween Ghost mode");
	RegConsoleCmd("sm_spooky", Command_Ghost, "Toggle Halloween Ghost mode");
	RegConsoleCmd("sm_rainbow", Command_Rainbow, "Toggle rainbow player glow/color");
	RegConsoleCmd("sm_disco", Command_Rainbow, "Toggle rainbow player glow/color");
	RegConsoleCmd("sm_regen", Command_Regen, "Toggle passive health regeneration");
	RegConsoleCmd("sm_civilian", Command_Civilian, "Enter Civilian (A-pose) by stripping weapons");
	RegConsoleCmd("sm_stripme", Command_StripMe, "Strip all your weapons");
	RegConsoleCmd("sm_fireme", Command_FireMe, "Ignite yourself briefly");
	RegConsoleCmd("sm_stunme", Command_StunMe, "Bonk-stun yourself briefly");
	RegConsoleCmd("sm_scareme", Command_ScareMe, "Ghost-scare yourself briefly");
	RegConsoleCmd("sm_yeet", Command_Yeet, "Launch yourself forward into the air");
	RegConsoleCmd("sm_respawnme", Command_RespawnMe, "Respawn yourself immediately");
	RegConsoleCmd("sm_class", Command_Class, "Switch class in-place: sm_class <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy>");

	CreateTimer(0.25, Timer_FunEffectsTick, _, TIMER_REPEAT);

	RegAdminCmd("sm_grapple", Command_AdminGrapple, ADMFLAG_GENERIC, "Toggle or set grappling hooks: sm_grapple [0|1|toggle]");
	RegAdminCmd("sm_x10", Command_AdminX10, ADMFLAG_GENERIC, "Toggle or set x10: sm_x10 [0|1|toggle]");
	RegAdminCmd("sm_randomizer", Command_AdminRandomizer, ADMFLAG_GENERIC, "Toggle or set Randomizer: sm_randomizer [0|1|toggle]");
	RegConsoleCmd("sm_god", Command_God, "Toggle or set god mode on self or target(s): sm_god [target] [0|1|toggle]");
	RegConsoleCmd("sm_buddha", Command_Buddha, "Toggle or set buddha mode on self or target(s): sm_buddha [target] [0|1|toggle]");
	RegAdminCmd("sm_hp", Command_HP, ADMFLAG_GENERIC, "Give or set player health: sm_hp <target> <amount> [seconds] [exact=0|1]");
	RegAdminCmd("sm_corestatus", Command_CoreStatus, ADMFLAG_GENERIC, "Show active mode, map, grapple, and x10 status");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("post_inventory_application", Event_PostInventoryApplication, EventHookMode_Post);

	HookRespawnRooms();

	UserMsg sayText2 = GetUserMessageId("SayText2");
	if (sayText2 != INVALID_MESSAGE_ID)
	{
		HookUserMessage(sayText2, UserMsg_SayText2, true);
	}

	TopMenu topmenu;
	if (LibraryExists("adminmenu") && ((topmenu = GetAdminTopMenu()) != null))
	{
		OnAdminMenuReady(topmenu);
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientFunStates(i);
		g_iMenuTargetUserId[i] = 0;
		if (IsValidHumanOrBot(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
		}
	}

	RefreshModeAndRules(false);
}

public void OnAdminMenuReady(Handle aTopMenu)
{
	TopMenu topmenu = TopMenu.FromHandle(aTopMenu);
	if (topmenu == g_hAdminMenu)
		return;

	g_hAdminMenu = topmenu;

	TopMenuObject playerCommands = g_hAdminMenu.FindCategory(ADMINMENU_PLAYERCOMMANDS);
	if (playerCommands != INVALID_TOPMENUOBJECT)
	{
		g_hAdminMenu.AddItem("sm_god", AdminMenuHandler_TopItem, playerCommands, "sm_god", ADMFLAG_GENERIC);
		g_hAdminMenu.AddItem("sm_buddha", AdminMenuHandler_TopItem, playerCommands, "sm_buddha", ADMFLAG_GENERIC);
		g_hAdminMenu.AddItem("sm_hp", AdminMenuHandler_TopItem, playerCommands, "sm_hp", ADMFLAG_GENERIC);
	}
}

public void AdminMenuHandler_TopItem(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength)
{
	if (action == TopMenuAction_DisplayOption)
	{
		char info[32];
		topmenu.GetObjName(object_id, info, sizeof(info));
		if (StrEqual(info, "sm_god"))
			FormatEx(buffer, maxlength, "God Mode");
		else if (StrEqual(info, "sm_buddha"))
			FormatEx(buffer, maxlength, "Buddha Mode");
		else if (StrEqual(info, "sm_hp"))
			FormatEx(buffer, maxlength, "Give / Set HP");
	}
	else if (action == TopMenuAction_SelectOption)
	{
		char info[32];
		topmenu.GetObjName(object_id, info, sizeof(info));

		if (StrEqual(info, "sm_god"))
			g_eMenuKind[param] = CoreMenu_God;
		else if (StrEqual(info, "sm_buddha"))
			g_eMenuKind[param] = CoreMenu_Buddha;
		else if (StrEqual(info, "sm_hp"))
			g_eMenuKind[param] = CoreMenu_HP;

		DisplayCoreTargetMenu(param);
	}
}

void DisplayCoreTargetMenu(int admin)
{
	Menu menu = new Menu(MenuHandler_CoreTarget);
	menu.ExitBackButton = true;

	switch (g_eMenuKind[admin])
	{
		case CoreMenu_God:    menu.SetTitle("God Mode — Select Target");
		case CoreMenu_Buddha: menu.SetTitle("Buddha Mode — Select Target");
		case CoreMenu_HP:     menu.SetTitle("Give / Set HP — Select Target");
	}

	menu.AddItem("@me", "Self (@me)");
	menu.AddItem("@all", "All Alive Players (@all)");
	menu.AddItem("@red", "Alive RED Team (@red)");
	menu.AddItem("@blue", "Alive BLU Team (@blue)");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;

		char uidStr[16], label[MAX_NAME_LENGTH + 32];
		IntToString(GetClientUserId(i), uidStr, sizeof(uidStr));
		FormatEx(label, sizeof(label), "%N (%d HP)", i, GetClientHealth(i));
		menu.AddItem(uidStr, label);
	}

	menu.Display(admin, 30);
}

public int MenuHandler_CoreTarget(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[32];
		menu.GetItem(param2, info, sizeof(info));

		if (info[0] == '@')
		{
			g_iMenuTargetUserId[param1] = 0;
			if (g_eMenuKind[param1] == CoreMenu_HP)
				DisplayCoreHPActionMenu(param1, info);
			else
				DisplayCoreToggleActionMenu(param1, info);
		}
		else
		{
			int uid = StringToInt(info);
			int target = GetClientOfUserId(uid);
			if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			{
				ReplyToCommand(param1, "[SM] Target is no longer available or alive.");
				DisplayCoreTargetMenu(param1);
				return 0;
			}

			g_iMenuTargetUserId[param1] = uid;
			char targetArg[16];
			FormatEx(targetArg, sizeof(targetArg), "#%d", uid);
			if (g_eMenuKind[param1] == CoreMenu_HP)
				DisplayCoreHPActionMenu(param1, targetArg);
			else
				DisplayCoreToggleActionMenu(param1, targetArg);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_hAdminMenu != null)
			g_hAdminMenu.Display(param1, TopMenuPosition_LastCategory);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayCoreToggleActionMenu(int admin, const char[] targetArg)
{
	Menu menu = new Menu(MenuHandler_ToggleAction);
	menu.ExitBackButton = true;
	menu.SetTitle("%s — %s", (g_eMenuKind[admin] == CoreMenu_God) ? "God Mode" : "Buddha Mode", targetArg);

	char cmdYes[64], cmdNo[64], cmdTog[64];
	FormatEx(cmdYes, sizeof(cmdYes), "%s|%s|1", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");
	FormatEx(cmdNo, sizeof(cmdNo), "%s|%s|0", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");
	FormatEx(cmdTog, sizeof(cmdTog), "%s|%s|toggle", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");

	menu.AddItem(cmdTog, "Toggle");
	menu.AddItem(cmdYes, "Enable (ON)");
	menu.AddItem(cmdNo, "Disable (OFF)");

	menu.Display(admin, 30);
}

public int MenuHandler_ToggleAction(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64], parts[3][24];
		menu.GetItem(param2, info, sizeof(info));
		ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

		if (StrEqual(parts[1], "god"))
			ApplyGodToPattern(param1, parts[0], parts[2]);
		else
			ApplyBuddhaToPattern(param1, parts[0], parts[2]);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayCoreTargetMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayCoreHPActionMenu(int admin, const char[] targetArg)
{
	Menu menu = new Menu(MenuHandler_HPAction);
	menu.ExitBackButton = true;
	menu.SetTitle("Give / Set HP — %s", targetArg);

	char a1[64], a2[64], a3[64], a4[64], s1[64], s2[64];
	FormatEx(a1, sizeof(a1), "%s|100|0|0", targetArg);
	FormatEx(a2, sizeof(a2), "%s|250|0|0", targetArg);
	FormatEx(a3, sizeof(a3), "%s|500|0|0", targetArg);
	FormatEx(a4, sizeof(a4), "%s|500|15.0|0", targetArg);
	FormatEx(s1, sizeof(s1), "%s|500|0|1", targetArg);
	FormatEx(s2, sizeof(s2), "%s|1000|0|1", targetArg);

	menu.AddItem(a1, "+100 HP");
	menu.AddItem(a2, "+250 HP");
	menu.AddItem(a3, "+500 HP");
	menu.AddItem(a4, "+500 HP for 15s");
	menu.AddItem(s1, "Set HP to 500");
	menu.AddItem(s2, "Set HP to 1000");

	menu.Display(admin, 30);
}

public int MenuHandler_HPAction(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64], parts[4][24];
		menu.GetItem(param2, info, sizeof(info));
		ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

		ApplyHPToPattern(param1, parts[0], StringToInt(parts[1]), StringToFloat(parts[2]), StringToInt(parts[3]) != 0);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayCoreTargetMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public void OnMapStart()
{
	g_bGrappleVoteInProgress = false;
	g_iGrappleVotesYes = 0;
	g_iGrappleVotesNo = 0;

	g_bX10VoteInProgress = false;
	g_iX10VotesYes = 0;
	g_iX10VotesNo = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_bGodMode[i] = false;
		g_bBuddhaMode[i] = false;
	}

	HookRespawnRooms();
	RefreshModeAndRules(true);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (StrEqual(classname, "func_respawnroom", false))
	{
		SDKHook(entity, SDKHook_StartTouch, Hook_RespawnRoomTouch);
		SDKHook(entity, SDKHook_Touch, Hook_RespawnRoomTouch);
	}
}

public void OnConfigsExecuted()
{
	if (g_cvGrappleHookEnable == null)
	{
		g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	}
	if (g_cvX10Enable == null)
	{
		g_cvX10Enable = FindConVar("tf2x10_enabled");
	}
	if (g_cvMaxVoiceDelay == null)
	{
		g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	}
	ApplyVoiceSpamSetting();

	HookRespawnRooms();
	RefreshModeAndRules(true);
}

public void OnClientPutInServer(int client)
{
	g_bGodMode[client] = false;
	g_bBuddhaMode[client] = false;
	g_iMenuTargetUserId[client] = 0;
	g_iVoicePitch[client] = 100;
	if (IsValidHumanOrBot(client))
	{
		SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	}
	EvaluateLowPopFreedom(true);
}

public void OnClientDisconnect(int client)
{
	g_bGodMode[client] = false;
	g_bBuddhaMode[client] = false;
	ResetClientFunStates(client);
	g_fLastFriendlyToggle[client] = 0.0;
	g_fLastRespawnMe[client] = 0.0;
	g_fLastYeet[client] = 0.0;
	g_fLastSpawnBounceNotice[client] = 0.0;
	g_iMenuTargetUserId[client] = 0;
	g_iVoicePitch[client] = 100;

	RequestFrame(Frame_EvaluateLowPop);
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
		return Plugin_Continue;

	if (g_bFriendlyMode[victim] || (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker) && g_bFriendlyMode[attacker]))
	{
		damage = 0.0;
		return Plugin_Changed;
	}

	if (g_bGodMode[victim])
	{
		damage = 0.0;
		return Plugin_Changed;
	}

	if (g_bBuddhaMode[victim])
	{
		int hp = GetClientHealth(victim);
		if (hp <= 1 || float(hp) - damage <= 1.0)
		{
			SetEntityHealth(victim, 1);
			damage = 0.0;
			return Plugin_Changed;
		}
	}

	return Plugin_Continue;
}

public Action UserMsg_SayText2(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init)
{
	char msgName[64], param1[128], param2[128];
	msg.ReadByte();
	msg.ReadByte();
	msg.ReadString(msgName, sizeof(msgName));
	msg.ReadString(param1, sizeof(param1));
	msg.ReadString(param2, sizeof(param2));

	if (IsX10CreditSpam(param1) || IsX10CreditSpam(param2))
	{
		if (g_cvX10CreditInterval.FloatValue <= 0.0)
		{
			return Plugin_Handled;
		}
		float now = GetGameTime();
		if (now - g_fLastX10CreditTime < g_cvX10CreditInterval.FloatValue)
		{
			return Plugin_Handled;
		}
		g_fLastX10CreditTime = now;
	}

	return Plugin_Continue;
}

bool IsX10CreditSpam(const char[] text)
{
	if (text[0] == '\0')
		return false;

	return (StrContains(text, "TF2x10", false) != -1 &&
		(StrContains(text, "created by", false) != -1 ||
		 StrContains(text, "developed by", false) != -1 ||
		 StrContains(text, "author", false) != -1 ||
		 StrContains(text, "credits", false) != -1));
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidHumanOrBot(client))
	{
		EnforceGrappleConVar();
		EnforceX10ConVar();
	}
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
	{
		ResetClientFunStates(client);
	}
}

public void Event_PostInventoryApplication(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidHumanOrBot(client))
	{
		EnforceGrappleConVar();
		EnforceX10ConVar();
	}
}

void RefreshModeAndRules(bool fireModeForward)
{
	char prevMode[64];
	strcopy(prevMode, sizeof(prevMode), g_sActiveMode);

	GetCurrentMap(g_sCurrentMap, sizeof(g_sCurrentMap));
	ResolveActiveMode(g_sActiveMode, sizeof(g_sActiveMode), g_sCurrentMap);

	bool prevAllowed = g_bGrappleAllowedByRule;
	bool prevHardBlocked = g_bGrappleHardBlocked;
	bool prevEnabled = g_bGrappleEnabled;

	EvaluateGrappleRules(g_sActiveMode, g_sCurrentMap, g_bGrappleHardBlocked, g_bGrappleAllowedByRule);

	if (g_bGrappleHardBlocked)
	{
		g_bGrappleEnabled = false;
	}
	else if (fireModeForward || !StrEqual(prevMode, g_sActiveMode, false) || prevAllowed != g_bGrappleAllowedByRule || prevHardBlocked != g_bGrappleHardBlocked)
	{
		g_bGrappleEnabled = g_bGrappleAllowedByRule;
	}

	bool defaultX10 = IsExplicitX10Context(g_sActiveMode, g_sCurrentMap);
	if (fireModeForward || !StrEqual(prevMode, g_sActiveMode, false))
	{
		g_bX10Enabled = defaultX10;
		g_bRandomizerEnabled = false;
	}

	EnforceGrappleConVar();
	EnforceX10ConVar();
	EnforceRandomizerConVar();
	EvaluateLowPopFreedom(false);

	if (fireModeForward && !StrEqual(prevMode, g_sActiveMode, false))
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			ResetClientFunStates(i);
		}

		Call_StartForward(g_fwdOnModeChanged);
		Call_PushString(prevMode);
		Call_PushString(g_sActiveMode);
		Call_PushString(g_sCurrentMap);
		Call_Finish();
	}

	if (prevAllowed != g_bGrappleAllowedByRule || prevEnabled != g_bGrappleEnabled)
	{
		Call_StartForward(g_fwdOnGrappleStateChanged);
		Call_PushCell((!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0);
		Call_PushCell(g_bGrappleEnabled ? 1 : 0);
		Call_Finish();
	}
}

bool IsBossContext(const char[] mode, const char[] mapName)
{
	return (StrEqual(mode, "boss", false) || StrContains(mapName, "boss_", false) == 0);
}

bool IsExplicitX10Context(const char[] mode, const char[] mapName)
{
	if (IsBossContext(mode, mapName))
		return false;

	if (StrEqual(mode, "sandbox", false) || StrEqual(mode, "sbox", false))
		return false;

	if (StrEqual(mode, "x10", false) || StrEqual(mode, "tf2x10", false))
		return true;

	if (StrContains(mapName, "x10_", false) == 0 || StrContains(mapName, "_x10", false) != -1)
		return true;

	return false;
}

void ResolveActiveMode(char[] outMode, int maxlen, const char[] mapName)
{
	char statePath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statePath, sizeof(statePath), "data/multimode_state.cfg");

	if (FileExists(statePath))
	{
		KeyValues kv = new KeyValues("MultiModeState");
		if (kv.ImportFromFile(statePath))
		{
			char active[64], pending[64];
			kv.GetString("active_mode", active, sizeof(active), "");
			kv.GetString("pending_mode", pending, sizeof(pending), "");
			delete kv;

			if (pending[0] != '\0' && !StrEqual(pending, "none", false))
			{
				strcopy(outMode, maxlen, pending);
				return;
			}
			if (active[0] != '\0' && !StrEqual(active, "none", false))
			{
				strcopy(outMode, maxlen, active);
				return;
			}
		}
		else
		{
			delete kv;
		}
	}

	if (StrContains(mapName, "boss_", false) == 0)
		strcopy(outMode, maxlen, "boss");
	else if (StrContains(mapName, "vsh_", false) == 0 || StrContains(mapName, "arena_", false) == 0)
		strcopy(outMode, maxlen, "vsh");
	else if (StrContains(mapName, "ph_", false) == 0 || StrContains(mapName, "prophunt_", false) == 0)
		strcopy(outMode, maxlen, "prophunt");
	else if (StrContains(mapName, "jb_", false) == 0 || StrContains(mapName, "jail_", false) == 0 || StrContains(mapName, "ba_", false) == 0)
		strcopy(outMode, maxlen, "jailbreak");
	else if (StrContains(mapName, "dr_", false) == 0 || StrContains(mapName, "deathrun_", false) == 0)
		strcopy(outMode, maxlen, "deathrun");
	else if (StrContains(mapName, "trade_", false) == 0)
		strcopy(outMode, maxlen, "trade");
	else
		strcopy(outMode, maxlen, "none");
}

void EvaluateGrappleRules(const char[] mode, const char[] mapName, bool &hardBlocked, bool &allowedByDefault)
{
	hardBlocked = false;
	allowedByDefault = g_cvDefaultAllowGrapple.BoolValue;

	if (IsBossContext(mode, mapName) ||
		StrEqual(mode, "vsh", false) ||
		StrEqual(mode, "ff2", false) ||
		StrEqual(mode, "prophunt", false) ||
		StrEqual(mode, "ph", false) ||
		StrEqual(mode, "jailbreak", false) ||
		StrEqual(mode, "jb", false) ||
		StrEqual(mode, "deathrun", false) ||
		StrEqual(mode, "dr", false))
	{
		hardBlocked = true;
		allowedByDefault = false;
		return;
	}

	if (StrContains(mapName, "vsh_", false) == 0 ||
		StrContains(mapName, "ph_", false) == 0 ||
		StrContains(mapName, "prophunt_", false) == 0 ||
		StrContains(mapName, "jb_", false) == 0 ||
		StrContains(mapName, "jail_", false) == 0 ||
		StrContains(mapName, "ba_", false) == 0 ||
		StrContains(mapName, "dr_", false) == 0 ||
		StrContains(mapName, "deathrun_", false) == 0)
	{
		hardBlocked = true;
		allowedByDefault = false;
		return;
	}

	if (StrEqual(mode, "sandbox", false) ||
		StrEqual(mode, "sbox", false) ||
		StrEqual(mode, "trade", false) ||
		StrEqual(mode, "x10", false) ||
		StrEqual(mode, "tf2x10", false))
	{
		hardBlocked = false;
		allowedByDefault = true;
	}
}

void SetGrappleState(bool enabled, bool announce = false)
{
	if (g_bGrappleHardBlocked)
	{
		enabled = false;
	}

	bool changed = (g_bGrappleEnabled != enabled);
	g_bGrappleEnabled = enabled;
	EnforceGrappleConVar();

	if (changed)
	{
		Call_StartForward(g_fwdOnGrappleStateChanged);
		Call_PushCell((!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0);
		Call_PushCell(g_bGrappleEnabled ? 1 : 0);
		Call_Finish();
	}

	if (announce)
	{
		PrintToChatAll("%s Grappling hooks are now \x03%s\x01.", CORE_TAG, g_bGrappleEnabled ? "ENABLED" : "DISABLED");
	}
}

void EnforceGrappleConVar()
{
	if (g_cvGrappleHookEnable == null)
	{
		g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	}

	if (g_cvGrappleHookEnable != null)
	{
		int desired = (g_bGrappleEnabled && !g_bGrappleHardBlocked) ? 1 : 0;
		if (g_cvGrappleHookEnable.IntValue != desired)
		{
			g_cvGrappleHookEnable.IntValue = desired;
		}
	}
}

void SetX10State(bool enabled, bool announce = false)
{
	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		enabled = false;
	}

	g_bX10Enabled = enabled;
	EnforceX10ConVar();

	if (announce)
	{
		PrintToChatAll("%s TF2x10 is now \x03%s\x01.", CORE_TAG, g_bX10Enabled ? "ENABLED" : "DISABLED");
	}
}

bool IsRandomizerBlockedMode(const char[] mode, const char[] mapName)
{
	return (
		IsBossContext(mode, mapName) ||
		StrEqual(mode, "deathrun", false) ||
		StrEqual(mode, "prophunt", false) ||
		StrEqual(mode, "dodgeball", false) ||
		StrEqual(mode, "jailbreak", false) ||
		StrEqual(mode, "vsh", false)
	);
}

void SetRandomizerState(bool enabled, bool announce = false)
{
	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		enabled = false;
	}

	g_bRandomizerEnabled = enabled;
	EnforceRandomizerConVar();

	if (announce)
	{
		PrintToChatAll("%s Randomizer is now \x03%s\x01.", CORE_TAG, g_bRandomizerEnabled ? "ENABLED" : "DISABLED");
	}
}

void EnforceRandomizerConVar()
{
	if (g_cvRandomizerEnable == null)
	{
		g_cvRandomizerEnable = FindConVar("randomizer_enabled");
	}

	if (g_cvRandomizerEnable != null)
	{
		int desired = g_bRandomizerEnabled ? 1 : 0;
		if (g_cvRandomizerEnable.IntValue != desired)
		{
			g_cvRandomizerEnable.IntValue = desired;
		}
	}
}

void EnforceX10ConVar()
{
	if (g_cvX10Enable == null)
	{
		g_cvX10Enable = FindConVar("tf2x10_enabled");
	}
	if (g_cvMaxVoiceDelay == null)
	{
		g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	}
	ApplyVoiceSpamSetting();

	if (g_cvX10Enable != null)
	{
		int desired = g_bX10Enabled ? 1 : 0;
		if (g_cvX10Enable.IntValue != desired)
		{
			g_cvX10Enable.IntValue = desired;
		}
	}
}

public Action Command_AdminGrapple(int client, int args)
{
	if (g_bGrappleHardBlocked)
	{
		ReplyToCommand(client, "[ServerCore] Grappling hooks are hard-blocked on mode '%s' / map '%s'.", g_sActiveMode, g_sCurrentMap);
		return Plugin_Handled;
	}

	bool nextState = !g_bGrappleEnabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetGrappleState(nextState, true);
	ShowActivity2(client, "[ServerCore] ", "%s grappling hooks.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_AdminX10(int client, int args)
{
	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		ReplyToCommand(client, "[ServerCore] TF2x10 is disabled during Boss Fight mode/maps.");
		return Plugin_Handled;
	}

	bool nextState = !g_bX10Enabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetX10State(nextState, true);
	ShowActivity2(client, "[ServerCore] ", "%s x10 mode.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_AdminRandomizer(int client, int args)
{
	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		ReplyToCommand(client, "[ServerCore] Randomizer is disabled during mode '%s'.", g_sActiveMode);
		return Plugin_Handled;
	}

	bool nextState = !g_bRandomizerEnabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetRandomizerState(nextState, true);
	ShowActivity2(client, "[ServerCore] ", "%s Randomizer.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_VoteRandomizer(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		PrintToChat(client, "%s Randomizer votes are disabled during this gamemode.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!g_cvRandomizerVoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s Randomizer votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (g_bRandomizerVoteInProgress)
	{
		PrintToChat(client, "%s A Randomizer vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastRandomizerVoteTime;
	if (elapsed < g_cvRandomizerVoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another Randomizer vote.", CORE_TAG, g_cvRandomizerVoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvRandomizerVoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start a Randomizer vote.", CORE_TAG, g_cvRandomizerVoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bRandomizerVoteInProgress = true;
	g_fLastRandomizerVoteTime = GetGameTime();
	g_iRandomizerVotesYes = 0;
	g_iRandomizerVotesNo = 0;

	bool targetState = !g_bRandomizerEnabled;
	Menu vote = new Menu(MenuHandler_RandomizerVote);
	vote.SetTitle(targetState ? "Enable Randomizer?" : "Disable Randomizer?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable Randomizer" : "Yes — Disable Randomizer");
	vote.AddItem("no", "No — Keep Current");
	vote.DisplayVoteToAll(g_cvRandomizerVoteDuration.IntValue);

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 Randomizer.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_RandomizerVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bRandomizerVoteInProgress = false;
		bool targetState = !g_bRandomizerEnabled;

		int totalVotes = g_iRandomizerVotesYes + g_iRandomizerVotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvRandomizerVotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iRandomizerVotesYes >= needed && g_iRandomizerVotesYes > 0)
			SetRandomizerState(targetState, true);
		else
			PrintToChatAll("%s Randomizer vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iRandomizerVotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iRandomizerVotesYes++;
		else g_iRandomizerVotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bRandomizerVoteInProgress = false;
		PrintToChatAll("%s Randomizer vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_VoteGrapple(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!g_cvGrappleVoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s Grapple hook votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (g_bGrappleHardBlocked)
	{
		PrintToChat(client, "%s Grappling hooks are not allowed in \x03%s\x01.", CORE_TAG, g_sActiveMode);
		return Plugin_Handled;
	}

	if (g_bGrappleVoteInProgress)
	{
		PrintToChat(client, "%s A grapple vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastGrappleVoteTime;
	if (elapsed < g_cvGrappleVoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another grapple vote.", CORE_TAG, g_cvGrappleVoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvGrappleVoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start a grapple vote.", CORE_TAG, g_cvGrappleVoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bGrappleVoteInProgress = true;
	g_fLastGrappleVoteTime = GetGameTime();
	g_iGrappleVotesYes = 0;
	g_iGrappleVotesNo = 0;

	bool targetState = !g_bGrappleEnabled;
	Menu vote = new Menu(MenuHandler_GrappleVote);
	vote.SetTitle(targetState ? "Enable Grappling Hooks?" : "Disable Grappling Hooks?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable Grapple" : "Yes — Disable Grapple");
	vote.AddItem("no", "No — Keep Current");
	vote.DisplayVoteToAll(g_cvGrappleVoteDuration.IntValue);

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 grappling hooks.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_GrappleVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bGrappleVoteInProgress = false;
		bool targetState = !g_bGrappleEnabled;

		int totalVotes = g_iGrappleVotesYes + g_iGrappleVotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvGrappleVotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iGrappleVotesYes >= needed && g_iGrappleVotesYes > 0)
			SetGrappleState(targetState, true);
		else
			PrintToChatAll("%s Grapple vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iGrappleVotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
		g_iGrappleVotesYes = 0;
		g_iGrappleVotesNo = 0;
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iGrappleVotesYes++;
		else g_iGrappleVotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bGrappleVoteInProgress = false;
		PrintToChatAll("%s Grapple vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_VoteX10(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		PrintToChat(client, "%s X10 votes are disabled during Boss Fight mode/maps.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!g_cvX10VoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s X10 votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (g_bX10VoteInProgress)
	{
		PrintToChat(client, "%s An x10 vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastX10VoteTime;
	if (elapsed < g_cvX10VoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another x10 vote.", CORE_TAG, g_cvX10VoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvX10VoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start an x10 vote.", CORE_TAG, g_cvX10VoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bX10VoteInProgress = true;
	g_fLastX10VoteTime = GetGameTime();
	g_iX10VotesYes = 0;
	g_iX10VotesNo = 0;

	bool targetState = !g_bX10Enabled;
	Menu vote = new Menu(MenuHandler_X10Vote);
	vote.SetTitle(targetState ? "Enable TF2x10?" : "Disable TF2x10?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable X10" : "Yes — Disable X10");
	vote.AddItem("no", "No — Keep Current");
	vote.DisplayVoteToAll(g_cvX10VoteDuration.IntValue);

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 TF2x10.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_X10Vote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bX10VoteInProgress = false;
		bool targetState = !g_bX10Enabled;

		int totalVotes = g_iX10VotesYes + g_iX10VotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvX10VotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iX10VotesYes >= needed && g_iX10VotesYes > 0)
			SetX10State(targetState, true);
		else
			PrintToChatAll("%s X10 vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iX10VotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
		g_iX10VotesYes = 0;
		g_iX10VotesNo = 0;
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iX10VotesYes++;
		else g_iX10VotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bX10VoteInProgress = false;
		PrintToChatAll("%s X10 vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

bool ResolveTargetArgOrSelf(int admin, int args, char[] outTargetArg, int targetMaxlen, char[] outStateArg, int stateMaxlen, const char[] defaultState = "toggle")
{
	strcopy(outStateArg, stateMaxlen, defaultState);

	if (args <= 0)
	{
		if (admin <= 0 || !IsValidHumanOrBot(admin))
		{
			ReplyToCommand(admin, "[SM] Specify a target when running from console.");
			return false;
		}
		FormatEx(outTargetArg, targetMaxlen, "#%d", GetClientUserId(admin));
		return true;
	}

	char arg1[MAX_TARGET_LENGTH];
	GetCmdArg(1, arg1, sizeof(arg1));

	// Allow /god on, /god off, /god toggle, /god 1, /god 0 to apply directly to self
	if (args == 1 && IsToggleOrBoolKeyword(arg1))
	{
		if (admin <= 0 || !IsValidHumanOrBot(admin))
		{
			ReplyToCommand(admin, "[SM] Specify a target when running from console.");
			return false;
		}
		FormatEx(outTargetArg, targetMaxlen, "#%d", GetClientUserId(admin));
		strcopy(outStateArg, stateMaxlen, arg1);
		return true;
	}

	strcopy(outTargetArg, targetMaxlen, arg1);
	if (args >= 2)
	{
		GetCmdArg(2, outStateArg, stateMaxlen);
	}
	return true;
}

bool IsToggleOrBoolKeyword(const char[] s)
{
	return (StrEqual(s, "0", false) ||
		StrEqual(s, "1", false) ||
		StrEqual(s, "on", false) ||
		StrEqual(s, "off", false) ||
		StrEqual(s, "toggle", false));
}

void ApplyGodToPattern(int admin, const char[] targetArg, const char[] stateArg)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	int modeOverride = -1;
	if (StrEqual(stateArg, "1", false) || StrEqual(stateArg, "on", false))
		modeOverride = 1;
	else if (StrEqual(stateArg, "0", false) || StrEqual(stateArg, "off", false))
		modeOverride = 0;

	int changed = 0;
	bool lastState = false;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		bool next = (modeOverride == -1) ? !g_bGodMode[target] : (modeOverride == 1);
		g_bGodMode[target] = next;
		if (next)
		{
			g_bBuddhaMode[target] = false;
		}
		lastState = next;
		changed++;
	}

	if (changed <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (changed == 1 && modeOverride == -1)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] Set god mode to %s for %t.", lastState ? "ON" : "OFF", targetName);
		else ReplyToCommand(admin, "[SM] Set god mode to %s for %s.", lastState ? "ON" : "OFF", targetName);
	}
	else
	{
		char stateLabel[16];
		strcopy(stateLabel, sizeof(stateLabel), (modeOverride == 1) ? "ON" : ((modeOverride == 0) ? "OFF" : "TOGGLED"));
		if (tnIsMl) ReplyToCommand(admin, "[SM] God mode %s for %t.", stateLabel, targetName);
		else ReplyToCommand(admin, "[SM] God mode %s for %s.", stateLabel, targetName);
	}
}

void ApplyBuddhaToPattern(int admin, const char[] targetArg, const char[] stateArg)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	int modeOverride = -1;
	if (StrEqual(stateArg, "1", false) || StrEqual(stateArg, "on", false))
		modeOverride = 1;
	else if (StrEqual(stateArg, "0", false) || StrEqual(stateArg, "off", false))
		modeOverride = 0;

	int changed = 0;
	bool lastState = false;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		bool next = (modeOverride == -1) ? !g_bBuddhaMode[target] : (modeOverride == 1);
		g_bBuddhaMode[target] = next;
		if (next)
		{
			g_bGodMode[target] = false;
		}
		lastState = next;
		changed++;
	}

	if (changed <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (changed == 1 && modeOverride == -1)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] Set buddha mode to %s for %t.", lastState ? "ON" : "OFF", targetName);
		else ReplyToCommand(admin, "[SM] Set buddha mode to %s for %s.", lastState ? "ON" : "OFF", targetName);
	}
	else
	{
		char stateLabel[16];
		strcopy(stateLabel, sizeof(stateLabel), (modeOverride == 1) ? "ON" : ((modeOverride == 0) ? "OFF" : "TOGGLED"));
		if (tnIsMl) ReplyToCommand(admin, "[SM] Buddha mode %s for %t.", stateLabel, targetName);
		else ReplyToCommand(admin, "[SM] Buddha mode %s for %s.", stateLabel, targetName);
	}
}

void ApplyHPToPattern(int admin, const char[] targetArg, int amount, float duration, bool exact)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	int appliedCount = 0;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		int oldHp = GetClientHealth(target);
		int newHp = exact ? amount : (oldHp + amount);
		if (newHp < 1)
			newHp = 1;

		SetEntityHealth(target, newHp);
		appliedCount++;

		if (duration > 0.0)
		{
			DataPack pack;
			CreateDataTimer(duration, Timer_RestoreHP, pack, TIMER_FLAG_NO_MAPCHANGE);
			pack.WriteCell(GetClientUserId(target));
			pack.WriteCell(oldHp);
			pack.WriteCell(newHp);
		}
	}

	if (appliedCount <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (duration > 0.0)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] %s %d HP for %t (%.1fs).", exact ? "Set" : "Gave", amount, targetName, duration);
		else ReplyToCommand(admin, "[SM] %s %d HP for %s (%.1fs).", exact ? "Set" : "Gave", amount, targetName, duration);
	}
	else
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] %s %d HP for %t.", exact ? "Set" : "Gave", amount, targetName);
		else ReplyToCommand(admin, "[SM] %s %d HP for %s.", exact ? "Set" : "Gave", amount, targetName);
	}
}

public Action Command_God(int client, int args)
{
	if (args == 0 && g_bLowPopFreedomActive && IsValidHumanOrBot(client))
	{
		ApplyGodToPattern(client, "@me", "toggle");
		return Plugin_Handled;
	}

	if (client > 0 && !CheckCommandAccess(client, "sm_god", ADMFLAG_ROOT))
	{
		ReplyToCommand(client, "%s God mode is only available to admins or during low-pop (< %d players).", CORE_TAG, g_cvLowPopThreshold.IntValue);
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], stateArg[16];
	if (!ResolveTargetArgOrSelf(client, args, targetArg, sizeof(targetArg), stateArg, sizeof(stateArg), "toggle"))
		return Plugin_Handled;

	ApplyGodToPattern(client, targetArg, stateArg);
	return Plugin_Handled;
}

public Action Command_Buddha(int client, int args)
{
	if (args == 0 && g_bLowPopFreedomActive && IsValidHumanOrBot(client))
	{
		ApplyBuddhaToPattern(client, "@me", "toggle");
		return Plugin_Handled;
	}

	if (client > 0 && !CheckCommandAccess(client, "sm_buddha", ADMFLAG_ROOT))
	{
		ReplyToCommand(client, "%s Buddha mode is only available to admins or during low-pop (< %d players).", CORE_TAG, g_cvLowPopThreshold.IntValue);
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], stateArg[16];
	if (!ResolveTargetArgOrSelf(client, args, targetArg, sizeof(targetArg), stateArg, sizeof(stateArg), "toggle"))
		return Plugin_Handled;

	ApplyBuddhaToPattern(client, targetArg, stateArg);
	return Plugin_Handled;
}

public Action Command_HP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[SM] Usage: sm_hp <target> <amount> [seconds] [exact=0|1]");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], amtArg[16], durArg[16], exactArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));

	int amount = StringToInt(amtArg);
	if (amount == 0)
	{
		ReplyToCommand(client, "[SM] Amount must be non-zero.");
		return Plugin_Handled;
	}

	float duration = 0.0;
	if (args >= 3)
	{
		GetCmdArg(3, durArg, sizeof(durArg));
		duration = StringToFloat(durArg);
		if (duration < 0.0)
			duration = 0.0;
	}

	bool exact = false;
	if (args >= 4)
	{
		GetCmdArg(4, exactArg, sizeof(exactArg));
		exact = (StringToInt(exactArg) != 0);
	}

	ApplyHPToPattern(client, targetArg, amount, duration, exact);
	return Plugin_Handled;
}

public Action Timer_RestoreHP(Handle timer, DataPack pack)
{
	pack.Reset();
	int userid = pack.ReadCell();
	int oldHp = pack.ReadCell();
	int appliedHp = pack.ReadCell();

	int client = GetClientOfUserId(userid);
	if (!IsValidHumanOrBot(client) || !IsPlayerAlive(client))
		return Plugin_Stop;

	int currentHp = GetClientHealth(client);
	int maxHp = GetEntProp(client, Prop_Data, "m_iMaxHealth");

	int restoreHp = oldHp;
	if (currentHp > maxHp && currentHp <= appliedHp)
	{
		restoreHp = (oldHp > maxHp) ? maxHp : oldHp;
		SetEntityHealth(client, restoreHp);
		PrintToChat(client, "%s Temporary bonus HP wore off (HP: \x03%d\x01).", HP_PREFIX, restoreHp);
	}
	else if (currentHp == appliedHp)
	{
		if (restoreHp > maxHp && maxHp > 0)
			restoreHp = maxHp;
		SetEntityHealth(client, restoreHp);
		PrintToChat(client, "%s Temporary HP wore off (HP: \x03%d\x01).", HP_PREFIX, restoreHp);
	}

	return Plugin_Stop;
}

void HookRespawnRooms()
{
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_respawnroom")) != -1)
	{
		SDKHook(ent, SDKHook_StartTouch, Hook_RespawnRoomTouch);
		SDKHook(ent, SDKHook_Touch, Hook_RespawnRoomTouch);
	}
}

public Action Hook_RespawnRoomTouch(int room, int other)
{
	if (!IsValidHumanOrBot(other) || !IsPlayerAlive(other))
		return Plugin_Continue;

	if (GetEntityMoveType(other) != MOVETYPE_NOCLIP)
		return Plugin_Continue;

	int roomTeam = GetEntProp(room, Prop_Data, "m_iTeamNum");
	int clientTeam = GetClientTeam(other);
	if (roomTeam > 1 && clientTeam > 1 && roomTeam != clientTeam)
	{
		float mins[3], maxs[3], roomOrigin[3], roomCenter[3], clientPos[3], pushDir[3], newPos[3], vel[3];
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);
		GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", roomOrigin);
		roomCenter[0] = roomOrigin[0] + (mins[0] + maxs[0]) * 0.5;
		roomCenter[1] = roomOrigin[1] + (mins[1] + maxs[1]) * 0.5;
		roomCenter[2] = roomOrigin[2] + (mins[2] + maxs[2]) * 0.5;

		GetClientAbsOrigin(other, clientPos);
		SubtractVectors(clientPos, roomCenter, pushDir);
		pushDir[2] = 0.0;
		if (GetVectorLength(pushDir, true) < 1.0)
		{
			pushDir[0] = 1.0;
			pushDir[1] = 0.0;
		}
		NormalizeVector(pushDir, pushDir);

		newPos[0] = clientPos[0] + pushDir[0] * 48.0;
		newPos[1] = clientPos[1] + pushDir[1] * 48.0;
		newPos[2] = clientPos[2];
		vel[0] = pushDir[0] * 400.0;
		vel[1] = pushDir[1] * 400.0;
		vel[2] = 0.0;
		TeleportEntity(other, newPos, NULL_VECTOR, vel);

		float now = GetGameTime();
		if (now - g_fLastSpawnBounceNotice[other] >= 0.75)
		{
			g_fLastSpawnBounceNotice[other] = now;
			PrintToChat(other, "%s You cannot noclip into enemy spawn rooms.", CORE_TAG);
		}
	}

	return Plugin_Continue;
}

public void Frame_EvaluateLowPop()
{
	EvaluateLowPopFreedom(true);
}

void EvaluateLowPopFreedom(bool announce)
{
	int threshold = (g_cvLowPopThreshold != null) ? g_cvLowPopThreshold.IntValue : 0;
	int humans = CountHumanPlayers();
	bool isSandboxMode = StrEqual(g_sActiveMode, "sandbox", false);
	bool shouldEnable = (threshold > 0 && humans > 0 && humans < threshold && !IsRestrictedFunMode());

	ConVar cvSbox = FindConVar("sbox_enable");
	if (isSandboxMode && cvSbox != null && cvSbox.IntValue != 2)
	{
		cvSbox.SetInt(2);
	}

	if (shouldEnable == g_bLowPopFreedomActive)
		return;

	g_bLowPopFreedomActive = shouldEnable;

	ConVar cvVeh = FindConVar("sm_vehicle_public");

	if (shouldEnable)
	{
		if (cvSbox != null) cvSbox.SetInt(2);
		if (cvVeh != null) cvVeh.SetInt(1);
		if (announce)
			PrintToChatAll("%s Low-pop freedom \x03ENABLED\x01 (< %d players): Sandbox & vehicles unlocked!", CORE_TAG, threshold);
	}
	else
	{
		if (!isSandboxMode && cvSbox != null) cvSbox.SetInt(1);
		if (cvVeh != null) cvVeh.SetInt(0);
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsValidHumanOrBot(i))
			{
				if (!CheckCommandAccess(i, "sm_god", ADMFLAG_ROOT))
					g_bGodMode[i] = false;
				if (!CheckCommandAccess(i, "sm_buddha", ADMFLAG_ROOT))
					g_bBuddhaMode[i] = false;
			}
		}
		if (announce && humans >= threshold && threshold > 0)
			PrintToChatAll("%s Low-pop freedom \x03DISABLED\x01 (%d+ players): restored standard permissions.", CORE_TAG, threshold);
	}

	Call_StartForward(g_fwdOnLowPopChanged);
	Call_PushCell(shouldEnable ? 1 : 0);
	Call_Finish();
}

public void OnVoiceSpamChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	ApplyVoiceSpamSetting();
}

void ApplyVoiceSpamSetting()
{
	if (g_cvMaxVoiceDelay == null)
		return;

	if (g_cvVoiceSpam != null && g_cvVoiceSpam.BoolValue)
	{
		g_cvMaxVoiceDelay.SetBounds(ConVarBound_Lower, false);
		g_cvMaxVoiceDelay.SetFloat(-1.0);
	}
	else
	{
		g_cvMaxVoiceDelay.SetBounds(ConVarBound_Lower, true, 0.1);
		g_cvMaxVoiceDelay.SetFloat(0.5);
	}
}

public Action CommandListener_Voicemenu(int client, const char[] command, int argc)
{
	if (g_cvVoiceSpam == null || !g_cvVoiceSpam.BoolValue)
		return Plugin_Continue;

	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	if (g_iNextSpeakTimeOffset == -1)
		g_iNextSpeakTimeOffset = FindDataMapInfo(client, "m_flNextSpeakTime");

	if (g_iNextSpeakTimeOffset != -1)
		SetEntDataFloat(client, g_iNextSpeakTimeOffset, 0.0);

	return Plugin_Continue;
}

bool IsHelpVIP(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return (GetAdminFlag(admin, Admin_Reservation) || GetAdminFlag(admin, Admin_Custom1) || GetAdminFlag(admin, Admin_Generic) || GetAdminFlag(admin, Admin_Ban) || GetAdminFlag(admin, Admin_Root));
}

bool IsHelpAdmin(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return (GetAdminFlag(admin, Admin_Generic) || GetAdminFlag(admin, Admin_Kick) || GetAdminFlag(admin, Admin_Ban) || GetAdminFlag(admin, Admin_Slay) || GetAdminFlag(admin, Admin_Root));
}

bool IsHelpRoot(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return GetAdminFlag(admin, Admin_Root);
}

public Action CommandListener_Help(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	DisplayHelpMainMenu(client);
	return Plugin_Stop;
}

public Action Command_Help(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayHelpMainMenu(client);
	return Plugin_Handled;
}

void DisplayHelpMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_HelpMain);
	menu.SetTitle("Server Commands (/help)");
	menu.AddItem("regular", "Regular Player Commands");

	if (IsHelpVIP(client))
		menu.AddItem("vip", "VIP Commands");
	if (IsHelpAdmin(client))
		menu.AddItem("admin", "Admin Commands");
	if (IsHelpRoot(client))
		menu.AddItem("root", "Root Commands");

	menu.Display(client, 30);
}

public int MenuHandler_HelpMain(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		DisplayHelpCategoryMenu(param1, info);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayHelpCategoryMenu(int client, const char[] category)
{
	Menu menu = new Menu(MenuHandler_HelpCategory);
	menu.ExitBackButton = true;

	if (StrEqual(category, "regular"))
	{
		menu.SetTitle("Regular Player Commands");
		menu.AddItem("", "!style / !colors - Name, chat, tag, trail & footprint menu", ITEMDRAW_DISABLED);
		menu.AddItem("", "!trail / !footprints - Player trails & Halloween footprints", ITEMDRAW_DISABLED);
		menu.AddItem("", "!pitch [25-255] - Character voice pitch menu / custom value", ITEMDRAW_DISABLED);
		menu.AddItem("", "!model / !models - Stock TF2 player models", ITEMDRAW_DISABLED);
		menu.AddItem("", "!hats / !cosmetics - Customize cosmetics (Unusuals, Paints, Spells)", ITEMDRAW_DISABLED);
		menu.AddItem("", "!weapons / !wep - Customize weapons (War Paints, Australium, Killstreaks)", ITEMDRAW_DISABLED);
		menu.AddItem("", "!taunt / !taunts - Play any TF2 taunt", ITEMDRAW_DISABLED);
		menu.AddItem("", "!tp / !fp - Thirdperson / Firstperson toggle", ITEMDRAW_DISABLED);
		menu.AddItem("", "!rtd - Roll The Dice (when enabled in mode)", ITEMDRAW_DISABLED);
		menu.AddItem("", "!friendly - Toggle Friendly Mode (no damage)", ITEMDRAW_DISABLED);
		menu.AddItem("", "!robot / !ghost / !rainbow / !regen - Fun toggles", ITEMDRAW_DISABLED);
		menu.AddItem("", "!civilian / !stripme / !fireme / !stunme / !scareme / !yeet", ITEMDRAW_DISABLED);
		menu.AddItem("", "!respawnme / !class <name> - Self respawn & class switch", ITEMDRAW_DISABLED);
		menu.AddItem("", "!rtv / !mode / !nextmode - Gamemode & map voting", ITEMDRAW_DISABLED);
		menu.AddItem("", "!votegrapple / !votex10 / !voterandomizer - Vote grapple, x10, or Randomizer", ITEMDRAW_DISABLED);
		menu.AddItem("", "!bhop - Auto-bunnyhop toggle (when enabled)", ITEMDRAW_DISABLED);
		menu.AddItem("", "!calladmin <reason> - Alert server admins on Discord", ITEMDRAW_DISABLED);
		menu.AddItem("", "Low-Pop (<3 players) / Sandbox: !build, !fly, !resupply, !vehicle, !resizeme, !aiame", ITEMDRAW_DISABLED);
	}
	else if (StrEqual(category, "vip") && IsHelpVIP(client))
	{
		menu.SetTitle("VIP Commands");
		menu.AddItem("", "!tag <text|clear> - Set personal chat tag", ITEMDRAW_DISABLED);
		menu.AddItem("", "!tagcolor / !tagmenu - Customize personal tag color & mode", ITEMDRAW_DISABLED);
	}
	else if (StrEqual(category, "admin") && IsHelpAdmin(client))
	{
		menu.SetTitle("Admin Commands");
		menu.AddItem("", "!admin - Open SourceMod Admin Menu", ITEMDRAW_DISABLED);
		menu.AddItem("", "!hp / !givehp / !sethp <target> <amt> - Give or set HP", ITEMDRAW_DISABLED);
		menu.AddItem("", "!grapple [0|1|toggle] - Toggle grappling hooks", ITEMDRAW_DISABLED);
		menu.AddItem("", "!x10 [0|1|toggle] / !randomizer [0|1|toggle] - Toggle x10 or Randomizer", ITEMDRAW_DISABLED);
		menu.AddItem("", "!mode - Switch gamemode via menu", ITEMDRAW_DISABLED);
		menu.AddItem("", "!kick / !ban / !slay / !slap / !mute / !gag - Moderation", ITEMDRAW_DISABLED);
		menu.AddItem("", "!resizeme / !resizemyhead / !resizemytorso / !resizemyhands", ITEMDRAW_DISABLED);
		menu.AddItem("", "!corestatus - Show active mode, map, grapple & x10", ITEMDRAW_DISABLED);
	}
	else if (StrEqual(category, "root") && IsHelpRoot(client))
	{
		menu.SetTitle("Root Commands");
		menu.AddItem("", "!setmode <mode> [map] / !votemode - Force mode or vote", ITEMDRAW_DISABLED);
		menu.AddItem("", "!bossforce / !bossroll / !bossspawn / !bosskill / !bossphase - Boss tools", ITEMDRAW_DISABLED);
		menu.AddItem("", "!god / !buddha [target] - God/Buddha mode", ITEMDRAW_DISABLED);
		menu.AddItem("", "!aia <target> <0|1> - Advanced Infinite Ammo", ITEMDRAW_DISABLED);
		menu.AddItem("", "!bring / !goto / !noclip - Teleport & noclip", ITEMDRAW_DISABLED);
		menu.AddItem("", "!bots / !puppets / !kickbots - Bot testing tools", ITEMDRAW_DISABLED);
		menu.AddItem("", "!vehicle_remove / !vehicle_removeall / !cvar / !rcon / !discord_test", ITEMDRAW_DISABLED);
	}

	menu.Display(client, 30);
}

public int MenuHandler_HelpCategory(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayHelpMainMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Hook_NormalSound(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (entity > 0 && entity <= MaxClients && IsClientInGame(entity) && g_iVoicePitch[entity] != 100)
	{
		if (channel == SNDCHAN_VOICE || StrContains(sample, "vo/", false) == 0)
		{
			pitch = g_iVoicePitch[entity];
			flags |= SND_CHANGEPITCH;
			return Plugin_Changed;
		}
	}
	return Plugin_Continue;
}

public Action Command_VoicePitch(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	if (args == 0)
	{
		DisplayVoicePitchMenu(client);
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	if (StrEqual(arg, "reset", false) || StrEqual(arg, "off", false) || StrEqual(arg, "default", false))
	{
		g_iVoicePitch[client] = 100;
		PrintToChat(client, "%s Voice pitch reset to \x03100\x01 (normal).", CORE_TAG);
		return Plugin_Handled;
	}

	int val = StringToInt(arg);
	if (val < 25) val = 25;
	if (val > 255) val = 255;

	g_iVoicePitch[client] = val;
	PrintToChat(client, "%s Voice pitch set to \x03%d\x01 (25-255, 100 = normal).", CORE_TAG, val);
	return Plugin_Handled;
}

void DisplayVoicePitchMenu(int client)
{
	Menu menu = new Menu(MenuHandler_VoicePitch);
	menu.SetTitle("Voice Pitch (Current: %d)\nTip: !pitch <25-255>", g_iVoicePitch[client]);
	menu.AddItem("25",  "25 - Ultra Deep");
	menu.AddItem("50",  "50 - Deep");
	menu.AddItem("75",  "75 - Low");
	menu.AddItem("100", "100 - Normal (Reset)");
	menu.AddItem("135", "135 - High");
	menu.AddItem("180", "180 - Chipmunk");
	menu.AddItem("255", "255 - Max Squeak");
	menu.Display(client, 30);
}

public int MenuHandler_VoicePitch(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		int val = StringToInt(info);
		g_iVoicePitch[param1] = val;
		PrintToChat(param1, "%s Voice pitch set to \x03%d\x01.", CORE_TAG, val);
		DisplayVoicePitchMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_CoreStatus(int client, int args)
{
	int grappleCvar = (g_cvGrappleHookEnable != null) ? g_cvGrappleHookEnable.IntValue : -1;
	int x10Cvar = (g_cvX10Enable != null) ? g_cvX10Enable.IntValue : -1;
	ReplyToCommand(client, "[ServerCore] Mode: %s | Map: %s | Grapple: %s (cvar %d) | X10: %s (cvar %d)",
		g_sActiveMode,
		g_sCurrentMap,
		g_bGrappleEnabled ? "on" : "off",
		grappleCvar,
		g_bX10Enabled ? "on" : "off",
		x10Cvar);
	return Plugin_Handled;
}

int CountHumanPlayers()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
			count++;
	}
	return count;
}

bool IsValidHumanOrBot(int client)
{
	return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsClientSourceTV(client) && !IsClientReplay(client));
}

void ResetClientFunStates(int client)
{
	g_bGodMode[client] = false;
	g_bBuddhaMode[client] = false;
	g_bFriendlyMode[client] = false;
	g_bRegenMode[client] = false;
	g_iRainbowStep[client] = 0;

	if (IsClientInGame(client))
	{
		if (g_bRobotMode[client])
		{
			SetVariantString("");
			AcceptEntityInput(client, "SetCustomModel");
		}
		if (g_bGhostMode[client])
		{
			TF2_RemoveCondition(client, TFCond_HalloweenGhostMode);
		}
		if (g_bRainbowMode[client] || g_bFriendlyMode[client])
		{
			SetEntityRenderMode(client, RENDER_NORMAL);
			SetEntityRenderColor(client, 255, 255, 255, 255);
		}
	}

	g_bRobotMode[client] = false;
	g_bGhostMode[client] = false;
	g_bRainbowMode[client] = false;
}

bool IsRestrictedFunMode()
{
	return (IsBossContext(g_sActiveMode, g_sCurrentMap)
		|| StrEqual(g_sActiveMode, "deathrun", false)
		|| StrEqual(g_sActiveMode, "prophunt", false)
		|| StrEqual(g_sActiveMode, "dodgeball", false)
		|| StrEqual(g_sActiveMode, "jailbreak", false)
		|| StrEqual(g_sActiveMode, "vsh", false));
}

bool CanRunSelfFunCommand(int client, bool allowCosmeticInRestricted = false, bool requireAlive = true)
{
	if (!IsValidHumanOrBot(client))
		return false;

	if (requireAlive && !IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use that command.", CORE_TAG);
		return false;
	}

	if (!allowCosmeticInRestricted && IsRestrictedFunMode())
	{
		PrintToChat(client, "%s That command is disabled during \x03%s\x01.", CORE_TAG, g_sActiveMode);
		return false;
	}

	return true;
}

public Action Timer_FunEffectsTick(Handle timer)
{
	static int s_tick = 0;
	s_tick++;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;

		if (g_bRainbowMode[i])
		{
			static const int colors[][3] =
			{
				{255, 60, 60},
				{255, 165, 0},
				{255, 255, 60},
				{60, 255, 60},
				{60, 255, 255},
				{80, 120, 255},
				{220, 80, 255}
			};
			int idx = g_iRainbowStep[i] % sizeof(colors);
			SetEntityRenderMode(i, RENDER_TRANSCOLOR);
			SetEntityRenderColor(i, colors[idx][0], colors[idx][1], colors[idx][2], 255);
			g_iRainbowStep[i]++;
		}

		if (g_bRegenMode[i] && (s_tick % 2 == 0))
		{
			int maxHp = GetEntProp(i, Prop_Data, "m_iMaxHealth");
			int hp = GetClientHealth(i);
			if (hp < maxHp)
			{
				int nextHp = hp + 5;
				if (nextHp > maxHp)
					nextHp = maxHp;
				SetEntityHealth(i, nextHp);
			}
		}
	}

	return Plugin_Continue;
}

public Action Command_Friendly(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now - g_fLastFriendlyToggle[client] < 5.0)
	{
		PrintToChat(client, "%s Please wait %.1fs before toggling Friendly Mode again.", CORE_TAG, 5.0 - (now - g_fLastFriendlyToggle[client]));
		return Plugin_Handled;
	}

	g_fLastFriendlyToggle[client] = now;
	g_bFriendlyMode[client] = !g_bFriendlyMode[client];

	if (g_bFriendlyMode[client])
	{
		SetEntityRenderMode(client, RENDER_TRANSCOLOR);
		SetEntityRenderColor(client, 150, 255, 150, 255);
	}
	else if (!g_bRainbowMode[client])
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}

	PrintToChat(client, "%s Friendly Mode \x03%s\x01 (you cannot deal or take damage).", CORE_TAG, g_bFriendlyMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Robot(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRobotMode[client] = !g_bRobotMode[client];
	if (g_bRobotMode[client])
	{
		char model[PLATFORM_MAX_PATH];
		switch (TF2_GetPlayerClass(client))
		{
			case TFClass_Scout:    strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
			case TFClass_Soldier:  strcopy(model, sizeof(model), "models/bots/soldier/bot_soldier.mdl");
			case TFClass_Pyro:     strcopy(model, sizeof(model), "models/bots/pyro/bot_pyro.mdl");
			case TFClass_DemoMan:  strcopy(model, sizeof(model), "models/bots/demo/bot_demo.mdl");
			case TFClass_Heavy:    strcopy(model, sizeof(model), "models/bots/heavy/bot_heavy.mdl");
			case TFClass_Engineer: strcopy(model, sizeof(model), "models/bots/engineer/bot_engineer.mdl");
			case TFClass_Medic:    strcopy(model, sizeof(model), "models/bots/medic/bot_medic.mdl");
			case TFClass_Sniper:   strcopy(model, sizeof(model), "models/bots/sniper/bot_sniper.mdl");
			case TFClass_Spy:      strcopy(model, sizeof(model), "models/bots/spy/bot_spy.mdl");
			default:               strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
		}
		SetVariantString(model);
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 1);
	}
	else
	{
		SetVariantString("");
		AcceptEntityInput(client, "SetCustomModel");
	}

	PrintToChat(client, "%s Robot mode \x03%s\x01.", CORE_TAG, g_bRobotMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Ghost(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bGhostMode[client] = !g_bGhostMode[client];
	if (g_bGhostMode[client])
		TF2_AddCondition(client, TFCond_HalloweenGhostMode, TFCondDuration_Infinite);
	else
		TF2_RemoveCondition(client, TFCond_HalloweenGhostMode);

	PrintToChat(client, "%s Spooky Ghost mode \x03%s\x01.", CORE_TAG, g_bGhostMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Rainbow(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRainbowMode[client] = !g_bRainbowMode[client];
	if (!g_bRainbowMode[client])
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}

	PrintToChat(client, "%s Rainbow glow \x03%s\x01.", CORE_TAG, g_bRainbowMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Regen(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bRegenMode[client] = !g_bRegenMode[client];
	PrintToChat(client, "%s Passive HP regen \x03%s\x01.", CORE_TAG, g_bRegenMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Civilian(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s You are now a \x03Civilian\x01 (A-pose).", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StripMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s Stripped all weapons.", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_FireMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_IgnitePlayer(client, client, 5.0);
	PrintToChat(client, "%s You set yourself on fire!", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StunMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_SMALLBONK, 0);
	PrintToChat(client, "%s Stunned yourself for \x03%.1fs\x01.", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_ScareMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_GHOSTSCARE, 0);
	PrintToChat(client, "%s Spooked yourself for \x03%.1fs\x01!", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_Yeet(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now - g_fLastYeet[client] < 3.0)
	{
		PrintToChat(client, "%s Yeet cooldown: %.1fs.", CORE_TAG, 3.0 - (now - g_fLastYeet[client]));
		return Plugin_Handled;
	}

	g_fLastYeet[client] = now;
	float ang[3], fwd[3], vel[3];
	GetClientEyeAngles(client, ang);
	GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
	vel[0] = fwd[0] * 750.0;
	vel[1] = fwd[1] * 750.0;
	vel[2] = 450.0;
	TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vel);
	PrintToChat(client, "%s YEET!", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_RespawnMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, false))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now - g_fLastRespawnMe[client] < 2.0)
	{
		PrintToChat(client, "%s Respawn cooldown: %.1fs.", CORE_TAG, 2.0 - (now - g_fLastRespawnMe[client]));
		return Plugin_Handled;
	}

	g_fLastRespawnMe[client] = now;
	TF2_RespawnPlayer(client);
	return Plugin_Handled;
}

public Action Command_Class(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!class <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy>\x01", CORE_TAG);
		return Plugin_Handled;
	}

	char arg[32];
	GetCmdArg(1, arg, sizeof(arg));
	TFClassType cls = TFClass_Unknown;

	if (StrContains(arg, "scout", false) == 0) cls = TFClass_Scout;
	else if (StrContains(arg, "sol", false) == 0) cls = TFClass_Soldier;
	else if (StrContains(arg, "pyro", false) == 0) cls = TFClass_Pyro;
	else if (StrContains(arg, "demo", false) == 0) cls = TFClass_DemoMan;
	else if (StrContains(arg, "heav", false) == 0) cls = TFClass_Heavy;
	else if (StrContains(arg, "eng", false) == 0) cls = TFClass_Engineer;
	else if (StrContains(arg, "med", false) == 0) cls = TFClass_Medic;
	else if (StrContains(arg, "snip", false) == 0) cls = TFClass_Sniper;
	else if (StrContains(arg, "spy", false) == 0) cls = TFClass_Spy;

	if (cls == TFClass_Unknown)
	{
		PrintToChat(client, "%s Unknown class '%s'.", CORE_TAG, arg);
		return Plugin_Handled;
	}

	TF2_SetPlayerClass(client, cls, false, true);
	TF2_RegeneratePlayer(client);
	PrintToChat(client, "%s Switched class to \x03%s\x01.", CORE_TAG, arg);
	return Plugin_Handled;
}

public int Native_GetActiveMode(Handle plugin, int numParams)
{
	int maxlen = GetNativeCell(2);
	SetNativeString(1, g_sActiveMode, maxlen);
	return 1;
}

public int Native_IsGrappleAllowed(Handle plugin, int numParams)
{
	return (!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0;
}

public int Native_IsGrappleEnabled(Handle plugin, int numParams)
{
	return g_bGrappleEnabled ? 1 : 0;
}

public int Native_IsLowPopActive(Handle plugin, int numParams)
{
	return g_bLowPopFreedomActive ? 1 : 0;
}