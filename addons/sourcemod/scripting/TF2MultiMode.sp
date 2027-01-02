#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <nextmap>

#define PLUGIN_VERSION "1.1.0"

#define FFADE_IN        0x0001
#define FFADE_OUT       0x0002
#define FFADE_PURGE     0x0010

public Plugin myinfo =
{
	name = "TF2 Multi-Mode Manager & Tiered Vote",
	author = "Monkedas",
	description = "UMC-inspired two-stage Gamemode -> Map voting, plugin/cfg isolation, Sandbox layer control, and 1/100 Boss Fight event for SM 1.13+",
	version = PLUGIN_VERSION,
	url = ""
};

enum struct GamemodeInfo
{
	char id[64];
	char name[64];
	char description[128];
	char cfg[PLATFORM_MAX_PATH];
	char plugins[1024];
	char prefixes[128];
	bool enabled;
	bool adminOnly;
	bool sandboxPublic;
	bool funToysPublic;
	int cooldown;
	int mapsInVote;
	int minPlayers;
	ArrayList mapNames;
	ArrayList mapDisplays;
}

ArrayList g_Modes;
ArrayList g_LoadedModePlugins;
ArrayList g_ModeHistory;

char g_sActiveMode[64] = "sandbox";
char g_sPendingMode[64] = "";
char g_sPendingMap[PLATFORM_MAX_PATH] = "";

bool g_bVoteInProgress = false;
bool g_bVoteCompletedThisMap = false;
bool g_bRtvChangePending = false;
bool g_bManualChangePending = false;
bool g_bBossEventPending = false;
bool g_bRtvVoted[MAXPLAYERS + 1];
int g_iRtvVotes = 0;
char g_sNomMode[MAXPLAYERS + 1][64];
char g_sNomMap[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
int g_iNomMenuMode[MAXPLAYERS + 1];
int g_iStage1WinningMode = -1;
int g_iRoundsPlayed = 0;
int g_iExtendsUsed = 0;

ConVar g_cvDefaultMode;
ConVar g_cvRtvNeeded;
ConVar g_cvRtvMinPlayers;
ConVar g_cvRtvInitialDelay;
ConVar g_cvEndVoteTime;
ConVar g_cvVoteDuration;
ConVar g_cvBossChance;
ConVar g_cvBossDelay;
ConVar g_cvExtendTime;
ConVar g_cvExtendMax;

bool g_bBotCheatsPendingRestore = false;
int g_iOrigSvCheats = 0;
int g_iOrigSvCheatsFlags = 0;
int g_iOrigBotCmdFlags = INVALID_FCVAR_FLAGS;

public void OnPluginStart()
{
	CreateConVar("sm_multimode_version", PLUGIN_VERSION, "TF2 Multi-Mode Manager version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvDefaultMode = CreateConVar("sm_multimode_default", "sandbox", "Default gamemode ID on cold server boot");
	g_cvRtvNeeded = CreateConVar("sm_multimode_rtv_needed", "0.60", "Fraction of players needed to pass RTV (0.05 - 1.0)", _, true, 0.05, true, 1.0);
	g_cvRtvMinPlayers = CreateConVar("sm_multimode_rtv_minplayers", "1", "Minimum human players required for RTV", _, true, 0.0);
	g_cvRtvInitialDelay = CreateConVar("sm_multimode_rtv_delay", "15.0", "Seconds after map start before RTV is allowed", _, true, 0.0);
	g_cvEndVoteTime = CreateConVar("sm_multimode_endvote_time", "180.0", "Seconds before map timelimit to start end-of-map vote (0 = disabled)", _, true, 0.0);
	g_cvVoteDuration = CreateConVar("sm_multimode_vote_duration", "20", "Seconds each vote stage stays open", _, true, 5.0, true, 60.0);
	g_cvBossChance = CreateConVar("sm_multimode_boss_chance", "0.01", "Chance to trigger rare Boss Fight event instead of voting (0.01 = 1/100)", _, true, 0.0, true, 1.0);
	g_cvBossDelay = CreateConVar("sm_multimode_boss_delay", "4.0", "Seconds to show BOSS FIGHT INCOMING fade before changing map", _, true, 1.0, true, 30.0);
	g_cvExtendTime = CreateConVar("sm_multimode_extend_time", "15", "Minutes added to mp_timelimit when Extend Map wins", _, true, 1.0, true, 120.0);
	g_cvExtendMax = CreateConVar("sm_multimode_extend_max", "3", "Maximum map extensions per map (0 = unlimited)", _, true, 0.0);

	g_Modes = new ArrayList(sizeof(GamemodeInfo));
	g_LoadedModePlugins = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	g_ModeHistory = new ArrayList(ByteCountToCells(64));

	RegConsoleCmd("sm_rtv", Command_RTV, "Vote to rock the vote (Gamemode -> Map)");
	RegConsoleCmd("sm_unrtv", Command_UnRTV, "Retract your Rock The Vote");
	RegConsoleCmd("sm_nominate", Command_Nominate, "Nominate a gamemode or map for the next vote: sm_nominate [search|clear]");
	RegConsoleCmd("sm_nom", Command_Nominate, "Nominate a gamemode or map for the next vote: sm_nom [search|clear]");
	RegConsoleCmd("sm_mode", Command_Modes, "View available gamemodes and current mode (Admins can click to switch)");
	RegConsoleCmd("sm_modes", Command_Modes, "View available gamemodes and current mode (Admins can click to switch)");
	RegConsoleCmd("sm_nextmode", Command_NextMode, "Show current mode, next mode, and next map");

	RegAdminCmd("sm_votemode", Command_ForceVote, ADMFLAG_VOTE | ADMFLAG_CHANGEMAP, "Force a two-stage Gamemode -> Map vote");
	RegAdminCmd("sm_votemapmode", Command_VoteMapForMode, ADMFLAG_VOTE | ADMFLAG_CHANGEMAP, "Start a MultiMode map vote for the current or chosen gamemode: sm_votemapmode [mode_id]");
	RegAdminCmd("sm_mmvotemap", Command_VoteMapForMode, ADMFLAG_VOTE | ADMFLAG_CHANGEMAP, "Start a MultiMode map vote for the current or chosen gamemode: sm_mmvotemap [mode_id]");
	RegConsoleCmd("sm_voteextend", Command_VoteExtend, "Start a vote to extend the current map time");
	RegAdminCmd("sm_setmode", Command_SetMode, ADMFLAG_ROOT, "Switch gamemode: sm_setmode <mode_id> [map]");
	RegAdminCmd("sm_bossroll", Command_BossRoll, ADMFLAG_ROOT, "Roll rare Boss Fight event (pass 1 to force): sm_bossroll [1]");
	RegAdminCmd("sm_bossforce", Command_BossForce, ADMFLAG_ROOT, "Force Boss Fight event immediately: sm_bossforce [map]");
	RegAdminCmd("sm_sboxtoggle", Command_SboxToggle, ADMFLAG_ROOT, "Toggle public Sandbox on the current map");
	RegAdminCmd("sm_multimode_reload", Command_ReloadConfig, ADMFLAG_ROOT, "Reload gamemodes.cfg");
	RegAdminCmd("sm_bots", Command_SpawnTFBots, ADMFLAG_ROOT, "Spawn AI TFBots for testing: sm_bots [count] [red|blue]");
	RegAdminCmd("sm_puppets", Command_SpawnPuppetBots, ADMFLAG_ROOT, "Spawn puppet bots (works without .nav): sm_puppets [count] [red|blue]");
	RegAdminCmd("sm_kickbots", Command_KickBots, ADMFLAG_ROOT, "Kick all AI and puppet bots");
	RegAdminCmd("sm_botcmd", Command_BotCmd, ADMFLAG_ROOT, "Make bots run a command: sm_botcmd <@bots|red|blue|name> <cmd>");

	AddCommandListener(CommandListener_Say, "say");
	AddCommandListener(CommandListener_Say, "say_team");

	HookEvent("teamplay_round_win", Event_RoundWin);
	HookEvent("arena_win_panel", Event_RoundWin);
	HookEvent("teamplay_game_over", Event_GameOver);
	HookEvent("tf_game_over", Event_GameOver);

	LoadGamemodesConfig();
	LoadStateFile();
}

public void OnMapStart()
{
	g_bVoteInProgress = false;
	g_bVoteCompletedThisMap = false;
	g_bRtvChangePending = false;
	g_bManualChangePending = false;
	g_bBossEventPending = false;
	g_iExtendsUsed = 0;
	g_iStage1WinningMode = -1;
	g_iRoundsPlayed = 0;
	g_iRtvVotes = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bRtvVoted[i] = false;
		g_sNomMode[i][0] = '\0';
		g_sNomMap[i][0] = '\0';
		g_iNomMenuMode[i] = -1;
	}

	LoadGamemodesConfig();
}

public void OnConfigsExecuted()
{
	bool explicitTransition = false;

	if (g_sPendingMode[0] != '\0')
	{
		if (g_sActiveMode[0] != '\0')
		{
			PushModeHistory(g_sActiveMode);
		}
		strcopy(g_sActiveMode, sizeof(g_sActiveMode), g_sPendingMode);
		g_sPendingMode[0] = '\0';
		g_sPendingMap[0] = '\0';
		explicitTransition = true;
		SaveStateFile();
	}

	int modeIdx = FindModeIndex(g_sActiveMode);
	if (modeIdx == -1)
	{
		char defMode[64];
		g_cvDefaultMode.GetString(defMode, sizeof(defMode));
		modeIdx = FindModeIndex(defMode);
		if (modeIdx != -1)
		{
			strcopy(g_sActiveMode, sizeof(g_sActiveMode), defMode);
		}
	}

	if (!explicitTransition)
	{
		char currentMap[PLATFORM_MAX_PATH];
		GetCurrentMap(currentMap, sizeof(currentMap));

		bool activeOwnsMap = (modeIdx != -1 && ModeContainsMap(modeIdx, currentMap));
		if (!activeOwnsMap)
		{
			int detectedIdx = FindModeIndexByMap(currentMap);
			if (detectedIdx != -1)
			{
				GamemodeInfo detected;
				g_Modes.GetArray(detectedIdx, detected, sizeof(detected));
				strcopy(g_sActiveMode, sizeof(g_sActiveMode), detected.id);
				modeIdx = detectedIdx;
				SaveStateFile();
			}
			else
			{
				modeIdx = -1;
			}
		}
	}

	UnloadActiveModePlugins();

	ServerCommand("exec gamemodes/base_reset.cfg");
	ServerExecute();

	if (modeIdx != -1)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(modeIdx, mode, sizeof(mode));

		LoadModePlugins(mode.plugins);

		if (mode.cfg[0] != '\0')
		{
			char cfgPath[PLATFORM_MAX_PATH];
			Format(cfgPath, sizeof(cfgPath), "cfg/%s", mode.cfg);
			if (FileExists(cfgPath))
			{
				ServerCommand("exec %s", mode.cfg);
				ServerExecute();

				// On cold server boot (e.g. 4am restart), re-apply mode cfg 1.5s later so late-loading plugins/server.cfg never leave base_reset.cfg cvars (like sm_bhop_enabled 0) stuck!
				DataPack dp;
				CreateDataTimer(1.5, Timer_ReapplyModeCfg, dp, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
				dp.WriteString(mode.cfg);
			}
		}

		ConVar cvSbox = FindConVar("sbox_enable");
		if (cvSbox != null)
		{
			cvSbox.IntValue = mode.sandboxPublic ? 2 : 1;
		}

		ConVar cvAiaAll = FindConVar("sm_aia_all");
		ConVar cvAiaAdmin = FindConVar("sm_aia_adminonly");
		if (cvAiaAll != null && cvAiaAdmin != null)
		{
			cvAiaAll.IntValue = mode.funToysPublic ? 1 : 0;
			cvAiaAdmin.IntValue = mode.funToysPublic ? 0 : 1;
		}
	}
	else
	{
		strcopy(g_sActiveMode, sizeof(g_sActiveMode), "none");
		ConVar cvSbox = FindConVar("sbox_enable");
		if (cvSbox != null)
		{
			cvSbox.IntValue = 1;
		}
	}

	if (g_cvEndVoteTime.FloatValue > 0.0)
	{
		CreateTimer(15.0, Timer_CheckEndMapVote, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_ReapplyModeCfg(Handle timer, DataPack dp)
{
	dp.Reset();
	char cfg[PLATFORM_MAX_PATH];
	dp.ReadString(cfg, sizeof(cfg));
	if (cfg[0] != '\0')
	{
		ServerCommand("exec %s", cfg);
		ServerExecute();
	}
	return Plugin_Stop;
}

public void OnClientDisconnect(int client)
{
	if (g_bRtvVoted[client])
	{
		g_bRtvVoted[client] = false;
		g_iRtvVotes = (g_iRtvVotes > 0) ? (g_iRtvVotes - 1) : 0;
	}
	g_sNomMode[client][0] = '\0';
	g_sNomMap[client][0] = '\0';
	g_iNomMenuMode[client] = -1;
}

public void OnClientPostAdminCheck(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	CreateTimer(4.5, Timer_AnnounceModeToClient, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_AnnounceModeToClient(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Stop;

	int modeIdx = FindActiveModeIndex();
	if (modeIdx != -1)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(modeIdx, mode, sizeof(mode));
		PrintToChat(client, "\x04[MultiMode]\x01 Mode: \x03%s\x01 — Type \x03!hub\x01 for features or \x03!rtv\x01 to switch modes!", mode.name);
	}
	else
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Type \x03!hub\x01 for features or \x03!rtv\x01 to switch modes!");
	}
	return Plugin_Stop;
}

public Action CommandListener_Say(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	char text[96];
	GetCmdArgString(text, sizeof(text));
	StripQuotes(text);
	TrimString(text);

	if (StrEqual(text, "rtv", false) || StrEqual(text, "rockthevote", false))
	{
		Command_RTV(client, 0);
	}
	else if (StrEqual(text, "unrtv", false))
	{
		Command_UnRTV(client, 0);
	}
	else if (StrEqual(text, "nominate", false) || StrEqual(text, "nom", false))
	{
		Command_Nominate(client, 0);
	}
	else if (StrContains(text, "nominate ", false) == 0)
	{
		char q[64];
		strcopy(q, sizeof(q), text[9]);
		TrimString(q);
		HandleNominateQuery(client, q);
	}
	else if (StrContains(text, "nom ", false) == 0)
	{
		char q[64];
		strcopy(q, sizeof(q), text[4]);
		TrimString(q);
		HandleNominateQuery(client, q);
	}
	else if (StrEqual(text, "modes", false))
	{
		Command_Modes(client, 0);
	}
	else if (StrEqual(text, "nextmode", false))
	{
		Command_NextMode(client, 0);
	}
	return Plugin_Continue;
}

public Action Command_RTV(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_bVoteInProgress || g_bBossEventPending)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 A gamemode/map vote or event is already in progress.");
		return Plugin_Handled;
	}

	if (g_bVoteCompletedThisMap || g_bRtvChangePending)
	{
		char nextModeName[64], nextMapDisp[PLATFORM_MAX_PATH];
		GetModeDisplayName(g_sPendingMode, nextModeName, sizeof(nextModeName));
		GetModeMapDisplayName(g_sPendingMode, g_sPendingMap, nextMapDisp, sizeof(nextMapDisp));
		PrintToChat(client, "\x04[MultiMode]\x01 Next mode is already chosen: \x03%s\x01 (%s).", nextModeName, nextMapDisp);
		return Plugin_Handled;
	}

	float remaining = g_cvRtvInitialDelay.FloatValue - GetGameTime();
	if (remaining > 0.0)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Rock The Vote will be available in \x03%d\x01 second(s).", RoundToCeil(remaining));
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvRtvMinPlayers.IntValue)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 At least %d player(s) required for RTV.", g_cvRtvMinPlayers.IntValue);
		return Plugin_Handled;
	}

	if (g_bRtvVoted[client])
	{
		int needed = CalculateRtvNeeded(humans);
		PrintToChat(client, "\x04[MultiMode]\x01 You already voted to RTV (%d/%d needed).", g_iRtvVotes, needed);
		return Plugin_Handled;
	}

	g_bRtvVoted[client] = true;
	g_iRtvVotes++;
	int needed = CalculateRtvNeeded(humans);
	PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 wants to Rock The Vote! (%d/%d votes — type \x03!rtv\x01 to vote!)", client, g_iRtvVotes, needed);

	if (g_iRtvVotes >= needed)
	{
		g_bRtvChangePending = true;
		PrintToChatAll("\x04[MultiMode]\x01 RTV passed! Starting Gamemode -> Map vote...");
		StartGamemodeVote();
	}

	return Plugin_Handled;
}

public Action Command_UnRTV(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_bVoteInProgress || g_bVoteCompletedThisMap || g_bRtvChangePending)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Too late to retract your RTV — voting has already started or finished.");
		return Plugin_Handled;
	}

	if (!g_bRtvVoted[client])
	{
		PrintToChat(client, "\x04[MultiMode]\x01 You haven't voted to RTV yet.");
		return Plugin_Handled;
	}

	g_bRtvVoted[client] = false;
	g_iRtvVotes = (g_iRtvVotes > 0) ? (g_iRtvVotes - 1) : 0;
	int needed = CalculateRtvNeeded(CountHumanPlayers());
	PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 retracted their RTV vote. (%d/%d votes)", client, g_iRtvVotes, needed);
	return Plugin_Handled;
}

public Action Command_Modes(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_setmode", ADMFLAG_ROOT);
	int humans = CountHumanPlayers();
	bool canFreeSwitch = isAdmin || (humans <= 2);

	Menu menu = new Menu(MenuHandler_ModesInfo);
	char curName[64];
	GetModeDisplayName(g_sActiveMode, curName, sizeof(curName));
	if (isAdmin)
	{
		menu.SetTitle("Server Gamemodes (Click to Switch)\nActive: %s\n ", curName);
	}
	else if (canFreeSwitch)
	{
		menu.SetTitle("Server Gamemodes (Free Switch — %d Player%s Online)\nActive: %s\n ", humans, (humans == 1) ? "" : "s", curName);
	}
	else
	{
		menu.SetTitle("Server Gamemodes (Click to Nominate)\nActive: %s | Use !rtv to vote!\n ", curName);
	}

	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (!mode.enabled && !(isAdmin && mode.adminOnly))
			continue;

		bool blockedMinPlayers = (!isAdmin && mode.minPlayers > 0 && humans < mode.minPlayers);
		char line[160];
		if (mode.adminOnly)
		{
			Format(line, sizeof(line), "[ADMIN TEST] %s (%d maps)%s", mode.name, mode.mapNames.Length, StrEqual(mode.id, g_sActiveMode, false) ? " [ACTIVE]" : "");
		}
		else if (blockedMinPlayers)
		{
			Format(line, sizeof(line), "%s (%d maps) [Needs %d+ Players]", mode.name, mode.mapNames.Length, mode.minPlayers);
		}
		else
		{
			Format(line, sizeof(line), "%s (%d maps)%s", mode.name, mode.mapNames.Length, StrEqual(mode.id, g_sActiveMode, false) ? " [ACTIVE]" : "");
		}

		int style = (mode.mapNames.Length > 0 && !blockedMinPlayers) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED;
		menu.AddItem(mode.id, line, style);
	}

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

public int MenuHandler_ModesInfo(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char modeId[64];
		menu.GetItem(param2, modeId, sizeof(modeId));
		int modeIdx = FindModeIndex(modeId);
		if (modeIdx == -1)
			return 0;

		GamemodeInfo mode;
		g_Modes.GetArray(modeIdx, mode, sizeof(mode));
		if (mode.mapNames.Length == 0)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 Mode \x03%s\x01 has no valid maps installed.", mode.name);
			return 0;
		}

		bool isAdmin = CheckCommandAccess(param1, "sm_setmode", ADMFLAG_ROOT);
		int humans = CountHumanPlayers();
		if (mode.adminOnly && !isAdmin)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 \x03%s\x01 is currently restricted to Admins for testing.", mode.name);
			return 0;
		}
		if (!isAdmin && mode.minPlayers > 0 && humans < mode.minPlayers)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 \x03%s\x01 requires at least \x03%d players\x01 (currently %d online).", mode.name, mode.minPlayers, humans);
			return 0;
		}

		bool canFreeSwitch = isAdmin || (humans <= 2);
		if (!canFreeSwitch)
		{
			if (mode.description[0] != '\0')
				PrintToChat(param1, "\x04[MultiMode]\x01 \x03%s\x01: %s", mode.name, mode.description);
			ShowNominateMapMenu(param1, modeIdx);
			return 0;
		}

		Menu mapMenu = new Menu(MenuHandler_AdminSelectMap);
		mapMenu.SetTitle("Switch to %s — Pick Map\n ", mode.name);
		mapMenu.ExitBackButton = true;
		for (int i = 0; i < mode.mapNames.Length; i++)
		{
			char mapName[PLATFORM_MAX_PATH], dispName[PLATFORM_MAX_PATH], info[PLATFORM_MAX_PATH + 72];
			mode.mapNames.GetString(i, mapName, sizeof(mapName));
			mode.mapDisplays.GetString(i, dispName, sizeof(dispName));
			Format(info, sizeof(info), "%s|%s", mode.id, mapName);
			mapMenu.AddItem(info, dispName);
		}
		mapMenu.ExitButton = true;
		mapMenu.Display(param1, MENU_TIME_FOREVER);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public int MenuHandler_AdminSelectMap(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		bool isAdmin = CheckCommandAccess(param1, "sm_setmode", ADMFLAG_ROOT);
		int humans = CountHumanPlayers();
		if (!isAdmin && humans > 2)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 More than 2 players are online — use \x03!rtv\x01 to vote for a map change!");
			return 0;
		}

		if (g_bManualChangePending)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 A map change is already in progress!");
			return 0;
		}

		char info[PLATFORM_MAX_PATH + 72];
		menu.GetItem(param2, info, sizeof(info));

		int sep = StrContains(info, "|");
		if (sep <= 0)
			return 0;

		char modeId[64], mapName[PLATFORM_MAX_PATH];
		strcopy(modeId, (sep + 1 < sizeof(modeId)) ? (sep + 1) : sizeof(modeId), info);
		strcopy(mapName, sizeof(mapName), info[sep + 1]);

		int modeIdx = FindModeIndex(modeId);
		if (modeIdx == -1 || !IsMapValid(mapName))
			return 0;

		GamemodeInfo mode;
		g_Modes.GetArray(modeIdx, mode, sizeof(mode));

		if (mode.adminOnly && !isAdmin)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 \x03%s\x01 is currently restricted to Admins for testing.", mode.name);
			return 0;
		}
		if (!isAdmin && mode.minPlayers > 0 && humans < mode.minPlayers)
		{
			PrintToChat(param1, "\x04[MultiMode]\x01 \x03%s\x01 requires at least \x03%d players\x01 (currently %d online).", mode.name, mode.minPlayers, humans);
			return 0;
		}

		g_bManualChangePending = true;
		strcopy(g_sPendingMode, sizeof(g_sPendingMode), mode.id);
		strcopy(g_sPendingMap, sizeof(g_sPendingMap), mapName);
		SaveStateFile();
		SetNextMap(mapName);

		if (isAdmin)
		{
			ShowActivity2(param1, "[MultiMode] ", "switched mode to %s (%s) — changing in 5s.", mode.name, mapName);
			PrintToChatAll("\x04[MultiMode]\x01 Switching to \x03%s\x01 on \x03%s\x01 in \x035 seconds\x01!", mode.name, mapName);
		}
		else
		{
			PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 switched mode to \x03%s\x01 on \x03%s\x01 — changing in \x035 seconds\x01!", param1, mode.name, mapName);
		}
		PrintCenterTextAll("Changing to %s (%s) in 5 seconds!", mode.name, mapName);
		CreateTimer(5.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		Command_Modes(param1, 0);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_NextMode(int client, int args)
{
	char curName[64];
	GetModeDisplayName(g_sActiveMode, curName, sizeof(curName));

	if (g_sPendingMode[0] != '\0')
	{
		char nextName[64];
		GetModeDisplayName(g_sPendingMode, nextName, sizeof(nextName));
		char nextMapDisp[PLATFORM_MAX_PATH];
		GetModeMapDisplayName(g_sPendingMode, g_sPendingMap, nextMapDisp, sizeof(nextMapDisp));
		ReplyToCommand(client, "[MultiMode] Current: %s | Next: %s — %s", curName, nextName, nextMapDisp);
	}
	else
	{
		ReplyToCommand(client, "[MultiMode] Current: %s | Next mode not voted yet (use !nominate or !rtv).", curName);
	}
	return Plugin_Handled;
}

public Action Command_ForceVote(int client, int args)
{
	if (g_bVoteInProgress || g_bBossEventPending)
	{
		ReplyToCommand(client, "[MultiMode] A vote or Boss Fight event is already in progress.");
		return Plugin_Handled;
	}

	g_bRtvChangePending = true;
	ShowActivity2(client, "[MultiMode] ", "started a Gamemode -> Map vote.");
	StartGamemodeVote();
	return Plugin_Handled;
}

public Action Command_VoteMapForMode(int client, int args)
{
	if (g_bVoteInProgress || g_bBossEventPending || IsVoteInProgress())
	{
		ReplyToCommand(client, "[MultiMode] A vote or Boss Fight event is already in progress.");
		return Plugin_Handled;
	}

	int modeIdx = -1;
	if (args >= 1)
	{
		char modeArg[64];
		GetCmdArg(1, modeArg, sizeof(modeArg));
		modeIdx = FindModeIndex(modeArg);
		if (modeIdx == -1)
		{
			ReplyToCommand(client, "[MultiMode] Unknown gamemode '%s'. Use !modes to see valid mode IDs.", modeArg);
			return Plugin_Handled;
		}
	}
	else
	{
		modeIdx = FindActiveModeIndex();
		if (modeIdx == -1 && g_Modes.Length > 0)
			modeIdx = 0;
	}

	if (modeIdx == -1)
	{
		ReplyToCommand(client, "[MultiMode] No valid gamemode found.");
		return Plugin_Handled;
	}

	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));
	if (mode.mapNames.Length == 0)
	{
		ReplyToCommand(client, "[MultiMode] Gamemode '%s' has no valid maps configured.", mode.name);
		return Plugin_Handled;
	}

	g_bRtvChangePending = true;
	ShowActivity2(client, "[MultiMode] ", "started a %s Map vote.", mode.name);
	StartMapVoteForMode(modeIdx);
	return Plugin_Handled;
}

float g_fNextExtendVoteTime = 0.0;

public Action Command_VoteExtend(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!CanExtendMap())
	{
		PrintToChat(client, "\x04[MultiMode]\x01 This map cannot be extended any further.");
		return Plugin_Handled;
	}

	if (g_bVoteInProgress || g_bBossEventPending || IsVoteInProgress())
	{
		PrintToChat(client, "\x04[MultiMode]\x01 A vote is already in progress.");
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextExtendVoteTime && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Extend vote cooldown: %.0fs remaining.", g_fNextExtendVoteTime - now);
		return Plugin_Handled;
	}

	g_fNextExtendVoteTime = now + 90.0;
	Menu vote = new Menu(MenuHandler_ExtendVote);
	vote.SetTitle("Extend current map by +%d minutes?", g_cvExtendTime.IntValue);
	vote.AddItem("yes", "Yes, Extend Map");
	vote.AddItem("no", "No");
	vote.ExitButton = false;
	vote.DisplayVoteToAll(15);

	PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 started a vote to extend the current map by \x03+%d min\x01!", client, g_cvExtendTime.IntValue);
	return Plugin_Handled;
}

public int MenuHandler_ExtendVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_VoteEnd)
	{
		char info[8];
		int votes = 0, total = 0;
		menu.GetItem(param1, info, sizeof(info));
		GetMenuVoteInfo(param2, votes, total);

		float ratio = (total > 0) ? (float(votes) / float(total)) : 0.0;
		if (StrEqual(info, "yes") && ratio >= 0.60)
		{
			ExtendCurrentMap();
		}
		else
		{
			PrintToChatAll("\x04[MultiMode]\x01 Map extend vote failed (need 60%% Yes).");
		}
	}
	return 0;
}

public Action Command_SetMode(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[MultiMode] Usage: sm_setmode <mode_id> [map]");
		return Plugin_Handled;
	}

	char modeId[64], mapArg[PLATFORM_MAX_PATH];
	GetCmdArg(1, modeId, sizeof(modeId));
	int modeIdx = FindModeIndex(modeId);
	if (modeIdx == -1)
	{
		ReplyToCommand(client, "[MultiMode] Unknown gamemode '%s'.", modeId);
		return Plugin_Handled;
	}

	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));

	if (args >= 2)
	{
		GetCmdArg(2, mapArg, sizeof(mapArg));
	}
	else if (mode.mapNames.Length > 0)
	{
		mode.mapNames.GetString(0, mapArg, sizeof(mapArg));
	}
	else
	{
		ReplyToCommand(client, "[MultiMode] Mode '%s' has no valid maps configured.", mode.name);
		return Plugin_Handled;
	}

	if (!IsMapValid(mapArg))
	{
		ReplyToCommand(client, "[MultiMode] Map '%s' is invalid or not installed.", mapArg);
		return Plugin_Handled;
	}

	strcopy(g_sPendingMode, sizeof(g_sPendingMode), mode.id);
	strcopy(g_sPendingMap, sizeof(g_sPendingMap), mapArg);
	SaveStateFile();
	SetNextMap(mapArg);

	ShowActivity2(client, "[MultiMode] ", "switched mode to %s (%s) — changing in 5s.", mode.name, mapArg);
	PrintToChatAll("\x04[MultiMode]\x01 Switching to \x03%s\x01 on \x03%s\x01 in \x035 seconds\x01!", mode.name, mapArg);
	PrintCenterTextAll("Changing to %s (%s) in 5 seconds!", mode.name, mapArg);
	CreateTimer(5.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Handled;
}

public Action Command_BossRoll(int client, int args)
{
	bool force = false;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		force = (StrEqual(arg, "1", false) || StrEqual(arg, "force", false) || StrEqual(arg, "true", false));
	}

	if (TryTriggerBossFightEvent(force, ""))
	{
		ReplyToCommand(client, "[MultiMode] Boss Fight event triggered -> %s", g_sPendingMap);
	}
	else
	{
		ReplyToCommand(client, "[MultiMode] Boss Fight roll missed (chance: %.2f%%).", g_cvBossChance.FloatValue * 100.0);
	}
	return Plugin_Handled;
}

public Action Command_BossForce(int client, int args)
{
	char mapArg[PLATFORM_MAX_PATH];
	mapArg[0] = '\0';
	if (args >= 1)
	{
		GetCmdArg(1, mapArg, sizeof(mapArg));
	}

	if (TryTriggerBossFightEvent(true, mapArg))
	{
		ReplyToCommand(client, "[MultiMode] Forcing Boss Fight event -> %s", g_sPendingMap);
	}
	else
	{
		ReplyToCommand(client, "[MultiMode] Boss mode has no valid maps in gamemodes.cfg.");
	}
	return Plugin_Handled;
}

bool TryTriggerBossFightEvent(bool force, const char[] specificMap)
{
	if (g_bBossEventPending)
		return true;

	int bossIdx = FindModeIndex("boss");
	if (bossIdx == -1)
		return false;

	GamemodeInfo bossMode;
	g_Modes.GetArray(bossIdx, bossMode, sizeof(bossMode));
	if (!bossMode.enabled || bossMode.mapNames.Length == 0)
		return false;

	if (!force && GetURandomFloat() >= g_cvBossChance.FloatValue)
		return false;

	char chosenMap[PLATFORM_MAX_PATH];
	if (specificMap[0] != '\0' && IsMapValid(specificMap))
	{
		strcopy(chosenMap, sizeof(chosenMap), specificMap);
	}
	else
	{
		int pick = GetRandomInt(0, bossMode.mapNames.Length - 1);
		bossMode.mapNames.GetString(pick, chosenMap, sizeof(chosenMap));
	}

	g_bBossEventPending = true;
	g_bVoteCompletedThisMap = true;
	strcopy(g_sPendingMode, sizeof(g_sPendingMode), bossMode.id);
	strcopy(g_sPendingMap, sizeof(g_sPendingMap), chosenMap);
	SaveStateFile();
	SetNextMap(chosenMap);

	SendRedFadeAll(600, 2200, 150);
	PrintCenterTextAll("BOSS FIGHT INCOMING");
	PrintToChatAll("\x04[MultiMode]\x01 \x07FF2222BOSS FIGHT INCOMING!\x01 Switching to \x07FFCC00%s\x01...", chosenMap);

	CreateTimer(1.0, Timer_BossBannerPulse, _, TIMER_FLAG_NO_MAPCHANGE);
	CreateTimer(g_cvBossDelay.FloatValue, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
	return true;
}

public Action Timer_BossBannerPulse(Handle timer)
{
	if (!g_bBossEventPending)
		return Plugin_Stop;

	PrintCenterTextAll("BOSS FIGHT INCOMING");
	return Plugin_Stop;
}

stock void SendRedFadeAll(int durationMs, int holdMs, int alpha)
{
	Handle msg = StartMessageAll("Fade", USERMSG_RELIABLE | USERMSG_BLOCKHOOKS);
	if (msg == null)
		return;

	BfWrite bf = UserMessageToBfWrite(msg);
	bf.WriteShort(durationMs);
	bf.WriteShort(holdMs);
	bf.WriteShort(FFADE_OUT | FFADE_PURGE);
	bf.WriteByte(255);
	bf.WriteByte(0);
	bf.WriteByte(0);
	bf.WriteByte(alpha);
	EndMessage();
}

public Action Command_SboxToggle(int client, int args)
{
	ConVar cvSbox = FindConVar("sbox_enable");
	if (cvSbox == null)
	{
		ReplyToCommand(client, "[MultiMode] TF2Sandbox (sbox_enable) is not loaded.");
		return Plugin_Handled;
	}

	int newVal = (cvSbox.IntValue == 2) ? 1 : 2;
	cvSbox.IntValue = newVal;
	PrintToChatAll("\x04[MultiMode]\x01 Public Sandbox is now \x03%s\x01 for this map.", (newVal == 2) ? "ENABLED for everyone" : "ADMIN-ONLY");
	return Plugin_Handled;
}

public Action Command_ReloadConfig(int client, int args)
{
	LoadGamemodesConfig();
	ReplyToCommand(client, "[MultiMode] Reloaded gamemodes.cfg (%d modes).", g_Modes.Length);
	return Plugin_Handled;
}

static int ClampBotSpawnCount(int requested)
{
	if (requested < 1)
		requested = 1;
	if (requested > 20)
		requested = 20;

	int freeSlots = MaxClients - GetClientCount(false);
	if (freeSlots < 0)
		freeSlots = 0;
	if (requested > freeSlots)
		requested = freeSlots;

	return requested;
}

public Action Command_SpawnTFBots(int client, int args)
{
	int count = 4;
	char teamArg[16] = "";

	if (args >= 1)
	{
		char arg1[16];
		GetCmdArg(1, arg1, sizeof(arg1));
		if (StrEqual(arg1, "red", false) || StrEqual(arg1, "blue", false) || StrEqual(arg1, "blu", false))
		{
			strcopy(teamArg, sizeof(teamArg), StrEqual(arg1, "red", false) ? "red" : "blue");
		}
		else
		{
			count = StringToInt(arg1);
		}
	}

	if (args >= 2)
	{
		char arg2[16];
		GetCmdArg(2, arg2, sizeof(arg2));
		if (StrEqual(arg2, "red", false))
			strcopy(teamArg, sizeof(teamArg), "red");
		else if (StrEqual(arg2, "blue", false) || StrEqual(arg2, "blu", false))
			strcopy(teamArg, sizeof(teamArg), "blue");
	}

	count = ClampBotSpawnCount(count);
	if (count <= 0)
	{
		ReplyToCommand(client, "[MultiMode] Server is full — no free slots for bots.");
		return Plugin_Handled;
	}

	ServerCommand("tf_bot_quota 0");
	ServerCommand("tf_bot_join_after_player 0");
	if (teamArg[0] != '\0')
	{
		ServerCommand("tf_bot_add %d %s", count, teamArg);
		ReplyToCommand(client, "[MultiMode] Spawning %d AI TFBot(s) on %s.", count, teamArg);
	}
	else
	{
		ServerCommand("tf_bot_add %d", count);
		ReplyToCommand(client, "[MultiMode] Spawning %d AI TFBot(s).", count);
	}
	return Plugin_Handled;
}

public Action Command_SpawnPuppetBots(int client, int args)
{
	static const char sClasses[][] = {
		"scout", "soldier", "pyro", "demoman", "heavyweapons",
		"engineer", "medic", "sniper", "spy"
	};

	int count = 4;
	char teamArg[16] = "";

	if (args >= 1)
	{
		char arg1[16];
		GetCmdArg(1, arg1, sizeof(arg1));
		if (StrEqual(arg1, "red", false) || StrEqual(arg1, "blue", false) || StrEqual(arg1, "blu", false))
		{
			strcopy(teamArg, sizeof(teamArg), StrEqual(arg1, "red", false) ? "red" : "blue");
		}
		else
		{
			count = StringToInt(arg1);
		}
	}

	if (args >= 2)
	{
		char arg2[16];
		GetCmdArg(2, arg2, sizeof(arg2));
		if (StrEqual(arg2, "red", false))
			strcopy(teamArg, sizeof(teamArg), "red");
		else if (StrEqual(arg2, "blue", false) || StrEqual(arg2, "blu", false))
			strcopy(teamArg, sizeof(teamArg), "blue");
	}

	count = ClampBotSpawnCount(count);
	if (count <= 0)
	{
		ReplyToCommand(client, "[MultiMode] Server is full — no free slots for puppet bots.");
		return Plugin_Handled;
	}

	ConVar cvCheats = FindConVar("sv_cheats");
	if (!g_bBotCheatsPendingRestore)
	{
		if (cvCheats != null)
		{
			g_iOrigSvCheats = cvCheats.IntValue;
			g_iOrigSvCheatsFlags = cvCheats.Flags;
		}
		g_iOrigBotCmdFlags = GetCommandFlags("bot");
		g_bBotCheatsPendingRestore = true;
	}

	if (cvCheats != null)
	{
		cvCheats.Flags = g_iOrigSvCheatsFlags & ~FCVAR_NOTIFY;
		cvCheats.IntValue = 1;
	}

	if (g_iOrigBotCmdFlags != INVALID_FCVAR_FLAGS)
	{
		SetCommandFlags("bot", g_iOrigBotCmdFlags & ~FCVAR_CHEAT);
	}

	for (int i = 0; i < count; i++)
	{
		char team[8];
		if (teamArg[0] != '\0')
		{
			strcopy(team, sizeof(team), teamArg);
		}
		else
		{
			strcopy(team, sizeof(team), (i % 2 == 0) ? "red" : "blue");
		}

		int cls = GetRandomInt(0, sizeof(sClasses) - 1);
		ServerCommand("bot -team %s -class %s", team, sClasses[cls]);
	}

	CreateTimer(0.2, Timer_RestoreBotCheats, _, TIMER_FLAG_NO_MAPCHANGE);

	if (teamArg[0] != '\0')
		ReplyToCommand(client, "[MultiMode] Spawning %d puppet bot(s) on %s.", count, teamArg);
	else
		ReplyToCommand(client, "[MultiMode] Spawning %d puppet bot(s) across RED/BLU.", count);

	return Plugin_Handled;
}

public Action Timer_RestoreBotCheats(Handle timer)
{
	if (!g_bBotCheatsPendingRestore)
		return Plugin_Stop;

	if (g_iOrigBotCmdFlags != INVALID_FCVAR_FLAGS)
	{
		SetCommandFlags("bot", g_iOrigBotCmdFlags);
	}

	ConVar cvCheats = FindConVar("sv_cheats");
	if (cvCheats != null)
	{
		cvCheats.IntValue = g_iOrigSvCheats;
		cvCheats.Flags = g_iOrigSvCheatsFlags;
	}

	g_bBotCheatsPendingRestore = false;
	return Plugin_Stop;
}

public void OnMapEnd()
{
	if (g_bBotCheatsPendingRestore)
		Timer_RestoreBotCheats(null);
}

public void OnPluginEnd()
{
	if (g_bBotCheatsPendingRestore)
		Timer_RestoreBotCheats(null);
}

public Action Command_KickBots(int client, int args)
{
	ServerCommand("tf_bot_quota 0");
	ServerCommand("tf_bot_kick all");

	int kicked = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i) && IsFakeClient(i) && !IsClientSourceTV(i) && !IsClientReplay(i))
		{
			KickClient(i, "Test bot removed");
			kicked++;
		}
	}

	ReplyToCommand(client, "[MultiMode] Kicked %d bot(s).", kicked);
	return Plugin_Handled;
}

public Action Command_BotCmd(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[MultiMode] Usage: sm_botcmd <@bots|red|blue|name> <command>");
		return Plugin_Handled;
	}

	char target[64], fullArgs[256];
	GetCmdArg(1, target, sizeof(target));
	GetCmdArgString(fullArgs, sizeof(fullArgs));

	int idx = 0;
	while (fullArgs[idx] == ' ' || fullArgs[idx] == '\t')
		idx++;
	if (fullArgs[idx] == '"')
	{
		idx++;
		while (fullArgs[idx] != '\0' && fullArgs[idx] != '"')
			idx++;
		if (fullArgs[idx] == '"')
			idx++;
	}
	else
	{
		while (fullArgs[idx] != '\0' && fullArgs[idx] != ' ' && fullArgs[idx] != '\t')
			idx++;
	}
	while (fullArgs[idx] == ' ' || fullArgs[idx] == '\t')
		idx++;

	char cmdStr[256];
	strcopy(cmdStr, sizeof(cmdStr), fullArgs[idx]);
	TrimString(cmdStr);
	StripQuotes(cmdStr);
	TrimString(cmdStr);
	if (cmdStr[0] == '\0')
	{
		ReplyToCommand(client, "[MultiMode] Missing command to run on bots.");
		return Plugin_Handled;
	}

	bool isChatTrigger = (cmdStr[0] == '!' || cmdStr[0] == '/');
	bool matchAll = (StrEqual(target, "@bots", false) || StrEqual(target, "@all", false) || StrEqual(target, "all", false));
	bool matchRed = (StrEqual(target, "red", false) || StrEqual(target, "@red", false));
	bool matchBlue = (StrEqual(target, "blue", false) || StrEqual(target, "blu", false) || StrEqual(target, "@blue", false) || StrEqual(target, "@blu", false));

	int matched = 0;
	char botName[MAX_NAME_LENGTH];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsFakeClient(i) || IsClientSourceTV(i) || IsClientReplay(i))
			continue;

		bool ok = false;
		if (matchAll)
		{
			ok = true;
		}
		else if (matchRed)
		{
			ok = (GetClientTeam(i) == 2);
		}
		else if (matchBlue)
		{
			ok = (GetClientTeam(i) == 3);
		}
		else
		{
			GetClientName(i, botName, sizeof(botName));
			ok = (StrContains(botName, target, false) != -1);
		}

		if (ok)
		{
			if (isChatTrigger)
				FakeClientCommand(i, "say %s", cmdStr);
			else
				FakeClientCommand(i, "%s", cmdStr);
			matched++;
		}
	}

	ReplyToCommand(client, "[MultiMode] Ran '%s' on %d bot(s).", cmdStr, matched);
	return Plugin_Handled;
}

public Action Timer_CheckEndMapVote(Handle timer)
{
	if (g_bVoteInProgress || g_bBossEventPending)
		return Plugin_Continue;

	int timeLeft = 0;
	if (!GetMapTimeLeft(timeLeft))
		return Plugin_Continue;

	// If a vote already completed on a non-round map (Sandbox/Trade/Surf/Idle) and timelimit hit 0,
	// TF2 waits forever for a round end — force the map change cleanly!
	if (g_bVoteCompletedThisMap)
	{
		if (!g_bRtvChangePending && timeLeft <= 1 && g_sPendingMap[0] != '\0' && IsMapValid(g_sPendingMap) && !IsRoundBasedActiveMode())
		{
			g_bRtvChangePending = true;
			PrintToChatAll("\x04[MultiMode]\x01 Map time expired — changing to \x03%s\x01 in 5 seconds!", g_sPendingMap);
			CreateTimer(5.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
		}
		return Plugin_Continue;
	}

	if (timeLeft > 0 && timeLeft <= RoundToNearest(g_cvEndVoteTime.FloatValue))
	{
		PrintToChatAll("\x04[MultiMode]\x01 Map time running low — starting next Gamemode -> Map vote!");
		StartGamemodeVote();
	}
	return Plugin_Continue;
}

public void Event_RoundWin(Event event, const char[] name, bool dontBroadcast)
{
	// Deduplicate arena_win_panel + teamplay_round_win firing together on Arena/PropHunt/VSH/Dodgeball
	static float s_fLastRoundWinTime = -10.0;
	float now = GetGameTime();
	if (now - s_fLastRoundWinTime < 1.0 && now >= s_fLastRoundWinTime)
		return;
	s_fLastRoundWinTime = now;

	g_iRoundsPlayed++;

	if (g_bRtvChangePending && g_sPendingMap[0] != '\0' && IsMapValid(g_sPendingMap))
	{
		CreateTimer(3.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
		return;
	}

	if (!g_bVoteInProgress && !g_bVoteCompletedThisMap && !g_bBossEventPending)
	{
		ConVar cvMaxRounds = FindConVar("mp_maxrounds");
		if (cvMaxRounds != null && cvMaxRounds.IntValue > 1 && g_iRoundsPlayed >= (cvMaxRounds.IntValue - 1))
		{
			PrintToChatAll("\x04[MultiMode]\x01 Final round approaching — starting next Gamemode -> Map vote!");
			StartGamemodeVote();
		}
	}
}

public void Event_GameOver(Event event, const char[] name, bool dontBroadcast)
{
	if (g_sPendingMap[0] != '\0' && IsMapValid(g_sPendingMap))
	{
		SetNextMap(g_sPendingMap);
	}
}

public Action Timer_ExecutePendingLevelChange(Handle timer)
{
	g_bBossEventPending = false;
	if (g_sPendingMap[0] != '\0' && IsMapValid(g_sPendingMap))
	{
		ForceChangeLevel(g_sPendingMap, "TF2MultiMode round-end transition");
	}
	return Plugin_Stop;
}

void StartGamemodeVote()
{
	if (g_bVoteInProgress || g_bBossEventPending)
		return;

	if (TryTriggerBossFightEvent(false, ""))
		return;

	int humans = CountHumanPlayers();
	ArrayList candidates = new ArrayList();
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (!mode.enabled || mode.mapNames.Length == 0)
			continue;
		if (mode.minPlayers > 0 && humans < mode.minPlayers)
			continue;
		if (!IsModeOnCooldown(mode))
			candidates.Push(i);
	}

	if (candidates.Length == 0)
	{
		for (int i = 0; i < g_Modes.Length; i++)
		{
			GamemodeInfo mode;
			g_Modes.GetArray(i, mode, sizeof(mode));
			if (mode.enabled && mode.mapNames.Length > 0 && (mode.minPlayers <= 0 || humans >= mode.minPlayers))
				candidates.Push(i);
		}
	}

	if (candidates.Length == 0)
	{
		delete candidates;
		PrintToChatAll("\x04[MultiMode]\x01 No enabled gamemodes with valid maps found!");
		g_bRtvChangePending = false;
		return;
	}

	if (candidates.Length == 1)
	{
		int onlyIdx = candidates.Get(0);
		delete candidates;
		StartMapVoteForMode(onlyIdx);
		return;
	}

	if (IsVoteInProgress())
	{
		delete candidates;
		g_bRtvChangePending = false;
		return;
	}

	g_bVoteInProgress = true;
	Menu vote = new Menu(MenuHandler_Stage1Vote);
	vote.SetTitle("Stage 1/2: Vote Next Gamemode");
	vote.ExitButton = false;

	int activeIdx = FindActiveModeIndex();
	if (activeIdx != -1)
	{
		if (CanExtendMap())
		{
			char extLabel[64];
			FormatEx(extLabel, sizeof(extLabel), "Extend Current Map (+%d min)", g_cvExtendTime.IntValue);
			vote.AddItem("__extend_map__", extLabel);
		}

		GamemodeInfo activeMode;
		g_Modes.GetArray(activeIdx, activeMode, sizeof(activeMode));
		if (activeMode.enabled && activeMode.mapNames.Length > 0)
		{
			char modeLabel[96];
			FormatEx(modeLabel, sizeof(modeLabel), "Extend Current Gamemode (%s)", activeMode.name);
			vote.AddItem("__extend_mode__", modeLabel);
		}
	}

	// Place nominated gamemodes first so they are highlighted and prioritized
	ArrayList ordered = new ArrayList();
	for (int i = 0; i < candidates.Length; i++)
	{
		int idx = candidates.Get(i);
		GamemodeInfo mode;
		g_Modes.GetArray(idx, mode, sizeof(mode));
		if (CountModeNominations(mode.id) > 0)
			ordered.Push(idx);
	}
	for (int i = 0; i < candidates.Length; i++)
	{
		int idx = candidates.Get(i);
		if (ordered.FindValue(idx) == -1)
			ordered.Push(idx);
	}

	for (int i = 0; i < ordered.Length; i++)
	{
		int idx = ordered.Get(i);
		GamemodeInfo mode;
		g_Modes.GetArray(idx, mode, sizeof(mode));
		char info[16], label[96];
		IntToString(idx, info, sizeof(info));
		int nomCount = CountModeNominations(mode.id);
		if (nomCount > 1)
			FormatEx(label, sizeof(label), "%s (%d Noms)", mode.name, nomCount);
		else if (nomCount == 1)
			FormatEx(label, sizeof(label), "%s (Nominated)", mode.name);
		else
			strcopy(label, sizeof(label), mode.name);
		vote.AddItem(info, label);
	}
	delete ordered;
	delete candidates;

	if (!vote.DisplayVoteToAll(g_cvVoteDuration.IntValue))
	{
		delete vote;
		g_bVoteInProgress = false;
	}
}

public int MenuHandler_Stage1Vote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		char info[32];
		menu.GetItem(param1, info, sizeof(info));

		if (StrEqual(info, "__extend_map__"))
		{
			ExtendCurrentMap();
			return 0;
		}

		if (StrEqual(info, "__extend_mode__"))
		{
			int activeIdx = FindActiveModeIndex();
			if (activeIdx != -1)
			{
				g_iStage1WinningMode = activeIdx;
				GamemodeInfo activeMode;
				g_Modes.GetArray(activeIdx, activeMode, sizeof(activeMode));
				PrintToChatAll("\x04[MultiMode]\x01 Extending \x03%s\x01! Voting next map...", activeMode.name);
				CreateTimer(1.5, Timer_StartStage2Vote, _, TIMER_FLAG_NO_MAPCHANGE);
				return 0;
			}
		}

		g_iStage1WinningMode = StringToInt(info);
		if (g_iStage1WinningMode < 0 || g_iStage1WinningMode >= g_Modes.Length)
		{
			g_bVoteInProgress = false;
			return 0;
		}

		GamemodeInfo mode;
		g_Modes.GetArray(g_iStage1WinningMode, mode, sizeof(mode));
		PrintToChatAll("\x04[MultiMode]\x01 Stage 1 winner: \x03%s\x01! Voting map next...", mode.name);

		CreateTimer(1.5, Timer_StartStage2Vote, _, TIMER_FLAG_NO_MAPCHANGE);
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bVoteInProgress = false;
		g_bRtvChangePending = false;
		g_iRtvVotes = 0;
		for (int i = 1; i <= MaxClients; i++) g_bRtvVoted[i] = false;
		PrintToChatAll("\x04[MultiMode]\x01 Gamemode vote cancelled (no votes cast).");
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Timer_StartStage2Vote(Handle timer)
{
	if (g_iStage1WinningMode >= 0 && g_iStage1WinningMode < g_Modes.Length)
	{
		g_bVoteInProgress = false;
		StartMapVoteForMode(g_iStage1WinningMode);
	}
	else
	{
		g_bVoteInProgress = false;
	}
	return Plugin_Stop;
}

void StartMapVoteForMode(int modeIdx)
{
	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));

	char currentMap[PLATFORM_MAX_PATH];
	GetCurrentMap(currentMap, sizeof(currentMap));

	ArrayList mapIndices = new ArrayList();
	for (int i = 0; i < mode.mapNames.Length; i++)
	{
		char m[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(i, m, sizeof(m));
		if (mode.mapNames.Length > 1 && StrEqual(m, currentMap, false))
			continue;
		mapIndices.Push(i);
	}

	if (mapIndices.Length == 0 && mode.mapNames.Length > 0)
	{
		mapIndices.Push(0);
	}

	if (mapIndices.Length == 1)
	{
		int onlyMapIdx = mapIndices.Get(0);
		delete mapIndices;
		char mapName[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(onlyMapIdx, mapName, sizeof(mapName));
		FinalizeVoteSelection(mode, mapName);
		return;
	}

	for (int i = mapIndices.Length - 1; i > 0; i--)
	{
		int j = GetRandomInt(0, i);
		int tmp = mapIndices.Get(i);
		mapIndices.Set(i, mapIndices.Get(j));
		mapIndices.Set(j, tmp);
	}

	if (IsVoteInProgress())
	{
		delete mapIndices;
		g_bRtvChangePending = false;
		return;
	}

	g_bVoteInProgress = true;
	g_iStage1WinningMode = modeIdx;
	Menu vote = new Menu(MenuHandler_Stage2Vote);
	vote.SetTitle("Stage 2/2: Vote Map (%s)", mode.name);
	vote.ExitButton = false;

	if (modeIdx == FindActiveModeIndex() && CanExtendMap())
	{
		char extLabel[64];
		FormatEx(extLabel, sizeof(extLabel), "Extend Current Map (+%d min)", g_cvExtendTime.IntValue);
		vote.AddItem("__extend_map__", extLabel);
	}

	int maxItems = (mode.mapsInVote > 0) ? mode.mapsInVote : 5;
	ArrayList chosen = new ArrayList();

	// Guarantee nominated maps for this gamemode appear first in the Stage 2 vote
	for (int i = 0; i < mapIndices.Length && chosen.Length < maxItems; i++)
	{
		int idx = mapIndices.Get(i);
		char mapName[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(idx, mapName, sizeof(mapName));
		if (CountMapNominations(mode.id, mapName) > 0)
			chosen.Push(idx);
	}
	for (int i = 0; i < mapIndices.Length && chosen.Length < maxItems; i++)
	{
		int idx = mapIndices.Get(i);
		if (chosen.FindValue(idx) == -1)
			chosen.Push(idx);
	}

	for (int i = 0; i < chosen.Length; i++)
	{
		int idx = chosen.Get(i);
		char mapName[PLATFORM_MAX_PATH], dispName[PLATFORM_MAX_PATH], label[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(idx, mapName, sizeof(mapName));
		mode.mapDisplays.GetString(idx, dispName, sizeof(dispName));
		int nomCount = CountMapNominations(mode.id, mapName);
		if (nomCount > 1)
			FormatEx(label, sizeof(label), "%s (%d Noms)", dispName, nomCount);
		else if (nomCount == 1)
			FormatEx(label, sizeof(label), "%s (Nominated)", dispName);
		else
			strcopy(label, sizeof(label), dispName);
		vote.AddItem(mapName, label);
	}
	delete chosen;
	delete mapIndices;

	if (!vote.DisplayVoteToAll(g_cvVoteDuration.IntValue))
	{
		delete vote;
		g_bVoteInProgress = false;
	}
}

public int MenuHandler_Stage2Vote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bVoteInProgress = false;
		char mapName[PLATFORM_MAX_PATH];
		menu.GetItem(param1, mapName, sizeof(mapName));

		if (StrEqual(mapName, "__extend_map__"))
		{
			ExtendCurrentMap();
			return 0;
		}

		if (g_iStage1WinningMode < 0 || g_iStage1WinningMode >= g_Modes.Length)
			return 0;

		GamemodeInfo mode;
		g_Modes.GetArray(g_iStage1WinningMode, mode, sizeof(mode));
		FinalizeVoteSelection(mode, mapName);
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bVoteInProgress = false;
		g_bRtvChangePending = false;
		g_iRtvVotes = 0;
		for (int i = 1; i <= MaxClients; i++) g_bRtvVoted[i] = false;
		PrintToChatAll("\x04[MultiMode]\x01 Map vote cancelled (no votes cast).");
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

bool IsRoundBasedActiveMode()
{
	// Sandbox, Trade, Surf, and Idle maps don't have real rounds (even if a dummy/paused team_round_timer exists)
	if (StrEqual(g_sActiveMode, "sandbox", false)
		|| StrEqual(g_sActiveMode, "trade", false)
		|| StrEqual(g_sActiveMode, "surf", false)
		|| StrEqual(g_sActiveMode, "idle", false))
	{
		return false;
	}

	int timerEnt = -1;
	while ((timerEnt = FindEntityByClassname(timerEnt, "team_round_timer")) != -1)
	{
		if (HasEntProp(timerEnt, Prop_Send, "m_bIsDisabled") && GetEntProp(timerEnt, Prop_Send, "m_bIsDisabled") != 0)
			continue;
		if (HasEntProp(timerEnt, Prop_Send, "m_bTimerPaused") && GetEntProp(timerEnt, Prop_Send, "m_bTimerPaused") != 0)
			continue;
		return true;
	}
	return false;
}

void FinalizeVoteSelection(const GamemodeInfo mode, const char[] mapName)
{
	g_bVoteCompletedThisMap = true;
	strcopy(g_sPendingMode, sizeof(g_sPendingMode), mode.id);
	strcopy(g_sPendingMap, sizeof(g_sPendingMap), mapName);
	SaveStateFile();
	SetNextMap(mapName);

	bool roundBased = IsRoundBasedActiveMode();

	if (g_bRtvChangePending)
	{
		if (roundBased)
		{
			PrintToChatAll("\x04[MultiMode]\x01 Next: \x03%s\x01 on \x03%s\x01 — changing at round end!", mode.name, mapName);
		}
		else
		{
			PrintToChatAll("\x04[MultiMode]\x01 Next: \x03%s\x01 on \x03%s\x01 — changing in 5 seconds!", mode.name, mapName);
			CreateTimer(5.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
		}
	}
	else
	{
		int timeLeft = 0;
		if (!roundBased && GetMapTimeLeft(timeLeft) && timeLeft <= 1)
		{
			g_bRtvChangePending = true;
			PrintToChatAll("\x04[MultiMode]\x01 Next: \x03%s\x01 on \x03%s\x01 — time expired, changing in 5 seconds!", mode.name, mapName);
			CreateTimer(5.0, Timer_ExecutePendingLevelChange, _, TIMER_FLAG_NO_MAPCHANGE);
		}
		else
		{
			PrintToChatAll("\x04[MultiMode]\x01 Next: \x03%s\x01 on \x03%s\x01 (%s).", mode.name, mapName, roundBased ? "at round/map end" : "when map time expires");
		}
	}
}

void LoadGamemodesConfig()
{
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo oldMode;
		g_Modes.GetArray(i, oldMode, sizeof(oldMode));
		delete oldMode.mapNames;
		delete oldMode.mapDisplays;
	}
	g_Modes.Clear();

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "configs/gamemodes.cfg");
	if (!FileExists(path))
	{
		LogError("Missing configs/gamemodes.cfg");
		return;
	}

	KeyValues kv = new KeyValues("Gamemodes");
	if (!kv.ImportFromFile(path))
	{
		delete kv;
		LogError("Failed to parse configs/gamemodes.cfg");
		return;
	}

	if (kv.GotoFirstSubKey())
	{
		do
		{
			GamemodeInfo mode;
			kv.GetSectionName(mode.id, sizeof(mode.id));
			mode.enabled = (kv.GetNum("enabled", 1) != 0);
			mode.adminOnly = (kv.GetNum("admin_only", 0) != 0);
			kv.GetString("name", mode.name, sizeof(mode.name), mode.id);
			kv.GetString("description", mode.description, sizeof(mode.description), "");
			kv.GetString("cfg", mode.cfg, sizeof(mode.cfg), "");
			kv.GetString("plugins", mode.plugins, sizeof(mode.plugins), "");
			kv.GetString("prefixes", mode.prefixes, sizeof(mode.prefixes), "");
			mode.sandboxPublic = (kv.GetNum("sandbox_public", 0) != 0);
			mode.funToysPublic = (kv.GetNum("fun_toys_public", 0) != 0);
			mode.cooldown = kv.GetNum("cooldown", 1);
			mode.mapsInVote = kv.GetNum("maps_invote", 5);
			mode.minPlayers = kv.GetNum("min_players", 0);
			mode.mapNames = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
			mode.mapDisplays = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));

			if (kv.JumpToKey("maps"))
			{
				if (kv.GotoFirstSubKey(false))
				{
					do
					{
						char mapName[PLATFORM_MAX_PATH], dispName[PLATFORM_MAX_PATH];
						kv.GetSectionName(mapName, sizeof(mapName));
						kv.GetString(NULL_STRING, dispName, sizeof(dispName), mapName);
						if (IsMapValid(mapName))
						{
							mode.mapNames.PushString(mapName);
							mode.mapDisplays.PushString(dispName);
						}
					}
					while (kv.GotoNextKey(false));
					kv.GoBack();
				}
				kv.GoBack();
			}

			if (mode.prefixes[0] != '\0')
			{
				DiscoverMapsByPrefixes(mode);
			}

			g_Modes.PushArray(mode, sizeof(mode));
		}
		while (kv.GotoNextKey());
	}

	delete kv;
}

void DiscoverMapsByPrefixes(GamemodeInfo mode)
{
	char prefixList[16][32];
	int numPrefixes = ExplodeString(mode.prefixes, ";", prefixList, sizeof(prefixList), sizeof(prefixList[]));

	DirectoryListing dir = OpenDirectory("maps");
	if (dir == null)
		return;

	char entry[PLATFORM_MAX_PATH];
	FileType type;
	while (dir.GetNext(entry, sizeof(entry), type))
	{
		if (type != FileType_File)
			continue;
		int len = strlen(entry);
		if (len <= 4 || !StrEqual(entry[len - 4], ".bsp", false))
			continue;

		entry[len - 4] = '\0';
		for (int p = 0; p < numPrefixes; p++)
		{
			TrimString(prefixList[p]);
			if (prefixList[p][0] == '\0')
				continue;
			if (StrContains(entry, prefixList[p], false) == 0 && IsMapValid(entry) && mode.mapNames.FindString(entry) == -1)
			{
				mode.mapNames.PushString(entry);
				mode.mapDisplays.PushString(entry);
				break;
			}
		}
	}
	delete dir;
}

void NormalizeSlashes(char[] path)
{
	ReplaceString(path, PLATFORM_MAX_PATH, "\\", "/");
}

bool FindLoadedModePluginExactName(const char[] targetNormalized, char[] exactOut, int maxlen)
{
	Handle iter = GetPluginIterator();
	while (MorePlugins(iter))
	{
		Handle pl = ReadPlugin(iter);
		char fname[PLATFORM_MAX_PATH], norm[PLATFORM_MAX_PATH];
		GetPluginFilename(pl, fname, sizeof(fname));
		strcopy(norm, sizeof(norm), fname);
		NormalizeSlashes(norm);
		if (StrEqual(norm, targetNormalized, false))
		{
			strcopy(exactOut, maxlen, fname);
			delete iter;
			return true;
		}
	}
	delete iter;
	return false;
}

void UnloadActiveModePlugins()
{
	for (int i = g_LoadedModePlugins.Length - 1; i >= 0; i--)
	{
		char pluginPath[PLATFORM_MAX_PATH], exactName[PLATFORM_MAX_PATH];
		g_LoadedModePlugins.GetString(i, pluginPath, sizeof(pluginPath));
		if (pluginPath[0] == '\0')
			continue;

		NormalizeSlashes(pluginPath);
		if (FindLoadedModePluginExactName(pluginPath, exactName, sizeof(exactName)))
		{
			ServerCommand("sm plugins unload \"%s\"", exactName);
			ServerExecute();
		}
	}
	if (g_LoadedModePlugins.Length > 0)
	{
		g_LoadedModePlugins.Clear();
	}

	ArrayList leftovers = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	Handle iter = GetPluginIterator();
	while (MorePlugins(iter))
	{
		Handle pl = ReadPlugin(iter);
		char fname[PLATFORM_MAX_PATH], norm[PLATFORM_MAX_PATH];
		GetPluginFilename(pl, fname, sizeof(fname));
		strcopy(norm, sizeof(norm), fname);
		NormalizeSlashes(norm);
		if (StrContains(norm, "disabled/modes/", false) == 0)
		{
			leftovers.PushString(fname);
		}
	}
	delete iter;

	for (int i = leftovers.Length - 1; i >= 0; i--)
	{
		char exactName[PLATFORM_MAX_PATH];
		leftovers.GetString(i, exactName, sizeof(exactName));
		ServerCommand("sm plugins unload \"%s\"", exactName);
		ServerExecute();
	}
	delete leftovers;
}

void LoadModePlugins(const char[] pluginsStr)
{
	if (pluginsStr[0] == '\0')
		return;

	char list[24][PLATFORM_MAX_PATH];
	int count = ExplodeString(pluginsStr, ";", list, sizeof(list), sizeof(list[]));
	for (int i = 0; i < count; i++)
	{
		TrimString(list[i]);
		if (list[i][0] == '\0')
			continue;

		char fullPath[PLATFORM_MAX_PATH];
		BuildPath(Path_SM, fullPath, sizeof(fullPath), "plugins/%s", list[i]);
		if (FileExists(fullPath))
		{
			ServerCommand("sm plugins load %s", list[i]);
			ServerExecute();
			g_LoadedModePlugins.PushString(list[i]);
		}
		else
		{
			LogError("Mode plugin not found: %s", fullPath);
		}
	}
}

int FindModeIndex(const char[] modeId)
{
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (StrEqual(mode.id, modeId, false))
			return i;
	}
	return -1;
}

void GetModeDisplayName(const char[] modeId, char[] out, int maxlen)
{
	int idx = FindModeIndex(modeId);
	if (idx != -1)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(idx, mode, sizeof(mode));
		strcopy(out, maxlen, mode.name);
	}
	else
	{
		strcopy(out, maxlen, modeId);
	}
}

bool ModeContainsMap(int modeIdx, const char[] mapName)
{
	if (modeIdx < 0 || modeIdx >= g_Modes.Length)
		return false;

	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));
	for (int i = 0; i < mode.mapNames.Length; i++)
	{
		char m[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(i, m, sizeof(m));
		if (StrEqual(m, mapName, false))
			return true;
	}
	return false;
}

int FindModeIndexByMap(const char[] mapName)
{
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (!mode.enabled)
			continue;
		if (ModeContainsMap(i, mapName))
			return i;
	}
	return -1;
}

void PushModeHistory(const char[] modeId)
{
	if (g_ModeHistory.Length == 0)
	{
		g_ModeHistory.PushString(modeId);
	}
	else
	{
		g_ModeHistory.ShiftUp(0);
		g_ModeHistory.SetString(0, modeId);
	}
	while (g_ModeHistory.Length > 8)
	{
		g_ModeHistory.Erase(g_ModeHistory.Length - 1);
	}
}

bool IsModeOnCooldown(const GamemodeInfo mode)
{
	if (mode.cooldown <= 0)
		return false;

	if (StrEqual(mode.id, g_sActiveMode, false))
		return true;

	for (int i = 0; i < (mode.cooldown - 1) && i < g_ModeHistory.Length; i++)
	{
		char pastId[64];
		g_ModeHistory.GetString(i, pastId, sizeof(pastId));
		if (StrEqual(pastId, mode.id, false))
			return true;
	}
	return false;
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

int CalculateRtvNeeded(int humans)
{
	int needed = RoundToCeil(float(humans) * g_cvRtvNeeded.FloatValue);
	return (needed < 1) ? 1 : needed;
}

void SaveStateFile()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/multimode_state.cfg");

	KeyValues kv = new KeyValues("MultiModeState");
	kv.SetString("active_mode", g_sActiveMode);
	kv.SetString("pending_mode", g_sPendingMode);
	kv.SetString("pending_map", g_sPendingMap);
	kv.ExportToFile(path);
	delete kv;
}

void LoadStateFile()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/multimode_state.cfg");
	if (!FileExists(path))
		return;

	KeyValues kv = new KeyValues("MultiModeState");
	if (kv.ImportFromFile(path))
	{
		kv.GetString("active_mode", g_sActiveMode, sizeof(g_sActiveMode), "sandbox");
		kv.GetString("pending_mode", g_sPendingMode, sizeof(g_sPendingMode), "");
		kv.GetString("pending_map", g_sPendingMap, sizeof(g_sPendingMap), "");
	}
	delete kv;
}

int FindActiveModeIndex()
{
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (StrEqual(mode.id, g_sActiveMode, false))
			return i;
	}
	return -1;
}

bool CanExtendMap()
{
	return (g_cvExtendMax.IntValue == 0 || g_iExtendsUsed < g_cvExtendMax.IntValue);
}

void ExtendCurrentMap()
{
	g_bVoteInProgress = false;
	g_bRtvChangePending = false;
	g_bVoteCompletedThisMap = false;
	g_iRtvVotes = 0;
	for (int i = 1; i <= MaxClients; i++) g_bRtvVoted[i] = false;

	g_iExtendsUsed++;
	int addMins = g_cvExtendTime.IntValue;

	ConVar cvTimeLimit = FindConVar("mp_timelimit");
	if (cvTimeLimit != null)
	{
		int current = cvTimeLimit.IntValue;
		cvTimeLimit.SetInt((current > 0 ? current : 0) + addMins);
	}

	ConVar cvMaxRounds = FindConVar("mp_maxrounds");
	if (cvMaxRounds != null && cvMaxRounds.IntValue > 0)
	{
		cvMaxRounds.SetInt(cvMaxRounds.IntValue + 2);
	}

	PrintToChatAll("\x04[MultiMode]\x01 Extending current map by \x03%d minutes\x01!", addMins);
}

void GetModeMapDisplayName(const char[] modeId, const char[] mapName, char[] out, int maxlen)
{
	strcopy(out, maxlen, mapName);
	int modeIdx = FindModeIndex(modeId);
	if (modeIdx == -1)
		return;

	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));
	for (int i = 0; i < mode.mapNames.Length; i++)
	{
		char m[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(i, m, sizeof(m));
		if (StrEqual(m, mapName, false))
		{
			mode.mapDisplays.GetString(i, out, maxlen);
			return;
		}
	}
}

// =========================================================================
// Tiered Gamemode & Map Nominations (!nominate / !nom)
// =========================================================================

int CountModeNominations(const char[] modeId)
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && g_sNomMode[i][0] != '\0' && StrEqual(g_sNomMode[i], modeId, false))
			count++;
	}
	return count;
}

int CountMapNominations(const char[] modeId, const char[] mapName)
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i)
			&& g_sNomMode[i][0] != '\0' && StrEqual(g_sNomMode[i], modeId, false)
			&& g_sNomMap[i][0] != '\0' && StrEqual(g_sNomMap[i], mapName, false))
		{
			count++;
		}
	}
	return count;
}

public Action Command_Nominate(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_bVoteInProgress || g_bVoteCompletedThisMap || g_bBossEventPending)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Voting is already in progress or completed for this map.");
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char query[64];
		GetCmdArgString(query, sizeof(query));
		StripQuotes(query);
		TrimString(query);
		HandleNominateQuery(client, query);
		return Plugin_Handled;
	}

	ShowNominateModeMenu(client);
	return Plugin_Handled;
}

void HandleNominateQuery(int client, const char[] query)
{
	if (g_bVoteInProgress || g_bVoteCompletedThisMap || g_bBossEventPending)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Voting is already in progress or completed for this map.");
		return;
	}

	if (query[0] == '\0')
	{
		ShowNominateModeMenu(client);
		return;
	}

	if (StrEqual(query, "clear", false) || StrEqual(query, "off", false) || StrEqual(query, "cancel", false))
	{
		if (g_sNomMode[client][0] == '\0')
		{
			PrintToChat(client, "\x04[MultiMode]\x01 You do not have an active nomination.");
		}
		else
		{
			g_sNomMode[client][0] = '\0';
			g_sNomMap[client][0] = '\0';
			PrintToChat(client, "\x04[MultiMode]\x01 Cleared your nomination.");
		}
		return;
	}

	// Direct gamemode match opens that mode's map menu immediately
	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (!mode.enabled || mode.mapNames.Length == 0)
			continue;

		if (StrEqual(mode.id, query, false) || StrEqual(mode.name, query, false))
		{
			ShowNominateMapMenu(client, i);
			return;
		}
	}

	// Otherwise search maps across all enabled gamemodes
	ShowNominateSearchMenu(client, query);
}

void ShowNominateModeMenu(int client)
{
	Menu menu = new Menu(MenuHandler_NomMode);
	if (g_sNomMode[client][0] != '\0')
	{
		char nomModeName[64], nomMapDisp[PLATFORM_MAX_PATH];
		GetModeDisplayName(g_sNomMode[client], nomModeName, sizeof(nomModeName));
		if (g_sNomMap[client][0] != '\0')
		{
			GetModeMapDisplayName(g_sNomMode[client], g_sNomMap[client], nomMapDisp, sizeof(nomMapDisp));
			menu.SetTitle("Nominate Gamemode -> Map\nYour Nom: %s\n ", nomMapDisp);
		}
		else
		{
			menu.SetTitle("Nominate Gamemode -> Map\nYour Nom: %s (Any Map)\n ", nomModeName);
		}
		menu.AddItem("__clear__", "Clear My Nomination");
	}
	else
	{
		menu.SetTitle("Nominate Gamemode -> Map\n(Tip: !nominate <search> to filter maps)\n ");
	}

	for (int i = 0; i < g_Modes.Length; i++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(i, mode, sizeof(mode));
		if (!mode.enabled || mode.mapNames.Length == 0)
			continue;

		char info[16], label[96];
		IntToString(i, info, sizeof(info));
		int nomCount = CountModeNominations(mode.id);
		if (nomCount > 0)
			FormatEx(label, sizeof(label), "%s (%d Noms)", mode.name, nomCount);
		else
			strcopy(label, sizeof(label), mode.name);

		menu.AddItem(info, label);
	}

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_NomMode(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[32];
	menu.GetItem(param2, info, sizeof(info));

	if (StrEqual(info, "__clear__"))
	{
		g_sNomMode[client][0] = '\0';
		g_sNomMap[client][0] = '\0';
		PrintToChat(client, "\x04[MultiMode]\x01 Cleared your nomination.");
		return 0;
	}

	int modeIdx = StringToInt(info);
	if (modeIdx >= 0 && modeIdx < g_Modes.Length)
		ShowNominateMapMenu(client, modeIdx);

	return 0;
}

void ShowNominateMapMenu(int client, int modeIdx)
{
	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));
	if (!mode.enabled || mode.mapNames.Length == 0)
		return;

	g_iNomMenuMode[client] = modeIdx;

	char currentMap[PLATFORM_MAX_PATH];
	GetCurrentMap(currentMap, sizeof(currentMap));

	Menu menu = new Menu(MenuHandler_NomMap);
	menu.SetTitle("Nominate Map (%s)\n ", mode.name);
	menu.AddItem("__mode_only__", "[Nominate Gamemode Only (Any Map)]");

	for (int i = 0; i < mode.mapNames.Length; i++)
	{
		char mapName[PLATFORM_MAX_PATH], dispName[PLATFORM_MAX_PATH], label[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(i, mapName, sizeof(mapName));
		mode.mapDisplays.GetString(i, dispName, sizeof(dispName));

		bool isCurrent = (mode.mapNames.Length > 1 && StrEqual(mapName, currentMap, false));
		int nomCount = CountMapNominations(mode.id, mapName);

		if (isCurrent)
			FormatEx(label, sizeof(label), "%s [Current Map]", dispName);
		else if (nomCount > 0)
			FormatEx(label, sizeof(label), "%s (%d Noms)", dispName, nomCount);
		else
			strcopy(label, sizeof(label), dispName);

		menu.AddItem(mapName, label, isCurrent ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_NomMap(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack && IsClientInGame(client))
	{
		ShowNominateModeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	int modeIdx = g_iNomMenuMode[client];
	if (modeIdx < 0 || modeIdx >= g_Modes.Length)
		return 0;

	char info[PLATFORM_MAX_PATH];
	menu.GetItem(param2, info, sizeof(info));

	if (StrEqual(info, "__mode_only__"))
		ApplyClientNomination(client, modeIdx, "");
	else
		ApplyClientNomination(client, modeIdx, info);

	return 0;
}

void ShowNominateSearchMenu(int client, const char[] query)
{
	char currentMap[PLATFORM_MAX_PATH];
	GetCurrentMap(currentMap, sizeof(currentMap));

	Menu menu = new Menu(MenuHandler_NomSearch);
	menu.SetTitle("Nominate Search: \"%s\"\n ", query);

	int matchCount = 0;
	int lastModeIdx = -1;
	char lastMapName[PLATFORM_MAX_PATH];

	for (int m = 0; m < g_Modes.Length; m++)
	{
		GamemodeInfo mode;
		g_Modes.GetArray(m, mode, sizeof(mode));
		if (!mode.enabled || mode.mapNames.Length == 0)
			continue;

		for (int i = 0; i < mode.mapNames.Length; i++)
		{
			char mapName[PLATFORM_MAX_PATH], dispName[PLATFORM_MAX_PATH];
			mode.mapNames.GetString(i, mapName, sizeof(mapName));
			mode.mapDisplays.GetString(i, dispName, sizeof(dispName));

			if (StrContains(mapName, query, false) == -1 && StrContains(dispName, query, false) == -1)
				continue;

			bool isCurrent = (mode.mapNames.Length > 1 && StrEqual(mapName, currentMap, false));
			char itemInfo[PLATFORM_MAX_PATH + 16], label[PLATFORM_MAX_PATH + 64];
			FormatEx(itemInfo, sizeof(itemInfo), "%d|%s", m, mapName);

			int nomCount = CountMapNominations(mode.id, mapName);
			if (isCurrent)
				FormatEx(label, sizeof(label), "%s [%s] (Current)", dispName, mode.name);
			else if (nomCount > 0)
				FormatEx(label, sizeof(label), "%s [%s] (%d Noms)", dispName, mode.name, nomCount);
			else
				FormatEx(label, sizeof(label), "%s [%s]", dispName, mode.name);

			menu.AddItem(itemInfo, label, isCurrent ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
			if (!isCurrent)
			{
				matchCount++;
				lastModeIdx = m;
				strcopy(lastMapName, sizeof(lastMapName), mapName);
			}
		}
	}

	if (menu.ItemCount == 0)
	{
		delete menu;
		PrintToChat(client, "\x04[MultiMode]\x01 No gamemode or map matched \x03%s\x01. Opening full menu...", query);
		ShowNominateModeMenu(client);
		return;
	}

	if (matchCount == 1 && menu.ItemCount == 1 && lastModeIdx != -1)
	{
		delete menu;
		ApplyClientNomination(client, lastModeIdx, lastMapName);
		return;
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_NomSearch(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack && IsClientInGame(client))
	{
		ShowNominateModeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[PLATFORM_MAX_PATH + 16];
	menu.GetItem(param2, info, sizeof(info));

	int sep = StrContains(info, "|");
	if (sep <= 0)
		return 0;

	info[sep] = '\0';
	int modeIdx = StringToInt(info);
	if (modeIdx >= 0 && modeIdx < g_Modes.Length)
		ApplyClientNomination(client, modeIdx, info[sep + 1]);

	return 0;
}

void ApplyClientNomination(int client, int modeIdx, const char[] mapName)
{
	if (g_bVoteInProgress || g_bVoteCompletedThisMap || g_bBossEventPending)
	{
		PrintToChat(client, "\x04[MultiMode]\x01 Voting is already in progress or completed for this map.");
		return;
	}

	GamemodeInfo mode;
	g_Modes.GetArray(modeIdx, mode, sizeof(mode));

	strcopy(g_sNomMode[client], sizeof(g_sNomMode[]), mode.id);
	strcopy(g_sNomMap[client], sizeof(g_sNomMap[]), mapName);

	if (mapName[0] == '\0')
	{
		PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 nominated gamemode \x03%s\x01!", client, mode.name);
		return;
	}

	char dispName[PLATFORM_MAX_PATH];
	strcopy(dispName, sizeof(dispName), mapName);
	for (int i = 0; i < mode.mapNames.Length; i++)
	{
		char m[PLATFORM_MAX_PATH];
		mode.mapNames.GetString(i, m, sizeof(m));
		if (StrEqual(m, mapName, false))
		{
			mode.mapDisplays.GetString(i, dispName, sizeof(dispName));
			break;
		}
	}

	if (StrContains(dispName, "(") != -1)
		PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 nominated \x03%s\x01!", client, dispName);
	else
		PrintToChatAll("\x04[MultiMode]\x01 \x03%N\x01 nominated \x03%s\x01 (\x03%s\x01)!", client, dispName, mode.name);
}