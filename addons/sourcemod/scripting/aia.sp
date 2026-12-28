#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2_stocks>
#include <sdkhooks>

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "2.0.0"
#define AIA_TICK_INTERVAL 0.1

bool g_bLateLoad = false;
bool g_bIsMvM = false;
bool g_bWaitingForPlayers = false;
bool g_bInfiniteAmmoToggle = false;

// Cached ConVar handles & values
ConVar g_cvAllInfiniteAmmo;
ConVar g_cvAdminOnly;
ConVar g_cvBots;
ConVar g_cvRoundWin;
ConVar g_cvWaitingForPlayers;
ConVar g_cvChat;
ConVar g_cvLog;
ConVar g_cvAmmoOnly;
ConVar g_cvExtraStuff;
ConVar g_cvDisabledWeapons;
ConVar g_cvMvM;
ConVar g_cvFriendlyInfiniteAmmo;
ConVar g_cvNonAdminAmmoOnly;
ConVar g_cvNonAdminProjLimit;

bool g_bAllInfiniteAmmo = false;
int  g_iAdminOnly = 1;
bool g_bBots = true;
bool g_bRoundWin = false;
bool g_bWaitingForPlayersCvar = false;
bool g_bChat = true;
bool g_bLog = true;
bool g_bAmmoOnly = false;
bool g_bExtraStuff = true;
bool g_bMvMCash = false;
bool g_bFriendlyInfiniteAmmo = true;
bool g_bNonAdminAmmoOnly = true;
int  g_iNonAdminProjLimit = 24;

ArrayList g_hDisabledWeapons = null;

// Per-client state
bool  g_bInfiniteAmmo[MAXPLAYERS + 1];
bool  g_bFlipAmmoOnly[MAXPLAYERS + 1];
bool  g_bWasFriendly[MAXPLAYERS + 1];
int   g_iClientWeapons[MAXPLAYERS + 1][3]; // EntRefs
int   g_iClientSentryRef[MAXPLAYERS + 1];  // EntRef
int   g_iClientSpellbookRef[MAXPLAYERS + 1]; // EntRef
float g_fNextTick[MAXPLAYERS + 1];

// Per-client non-admin projectile flood limiter (1-second sliding window)
float g_fProjWindowStart[MAXPLAYERS + 1];
int   g_iProjWindowCount[MAXPLAYERS + 1];
float g_fLastProjWarn[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "Advanced Infinite Ammo",
	author = "Tylerst, Chdata & Monkedas",
	description = "Modernized infinite ammo/meters with Friendly Mode, Low-Pop safety, and War Paint support",
	version = PLUGIN_VERSION,
	url = "https://forums.alliedmods.net/showthread.php?t=190562"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	g_bLateLoad = late;
	if (GetEngineVersion() != Engine_TF2)
	{
		Format(error, err_max, "This plugin only works for Team Fortress 2");
		return APLRes_Failure;
	}
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_aia_version", PLUGIN_VERSION, "Advanced Infinite Ammo", FCVAR_SPONLY | FCVAR_REPLICATED | FCVAR_NOTIFY | FCVAR_DONTRECORD);
	LoadTranslations("common.phrases");

	g_cvAllInfiniteAmmo = CreateConVar("sm_aia_all", "0", "Advanced Infinite Ammo for everyone", 0, true, 0.0, true, 1.0);
	g_cvAdminOnly = CreateConVar("sm_aia_adminonly", "1", "0 = Everyone, 1 = Admin Only (plus Low-Pop/Friendly self-safe mode), 2 = Admin Only for globals but commands work on non-admins", 0, true, 0.0, true, 2.0);
	g_cvBots = CreateConVar("sm_aia_bots", "1", "Advanced Infinite Ammo will work for bots", 0, true, 0.0, true, 1.0);
	g_cvRoundWin = CreateConVar("sm_aia_roundwin", "0", "Advanced Infinite Ammo for everyone on round win", 0, true, 0.0, true, 1.0);
	g_cvWaitingForPlayers = CreateConVar("sm_aia_waitingforplayers", "0", "Advanced Infinite Ammo for everyone during waiting for players phase", 0, true, 0.0, true, 1.0);
	g_cvChat = CreateConVar("sm_aia_chat", "1", "Show Advanced Infinite Ammo changes in chat (1 = all, 0 = activator only)", 0, true, 0.0, true, 1.0);
	g_cvLog = CreateConVar("sm_aia_log", "1", "Log Advanced Infinite Ammo commands", 0, true, 0.0, true, 1.0);
	g_cvAmmoOnly = CreateConVar("sm_aia_ammoonly", "0", "0 = Infinite Clip and Ammo, 1 = Infinite Reserve Ammo only (must still reload)", 0, true, 0.0, true, 1.0);
	g_cvExtraStuff = CreateConVar("sm_aia_extrastuff", "1", "Give infinite non-ammo meters (uber, shield charge, rage, bonk, cloak, etc.)", 0, true, 0.0, true, 1.0);
	g_cvDisabledWeapons = CreateConVar("sm_aia_disabledweapons", "", "Weapon item definition indexes to exclude, separated by semicolons");
	g_cvMvM = CreateConVar("sm_aia_mvmcash", "0", "Whether to refill a player's MvM cash", 0, true, 0.0, true, 1.0);
	g_cvFriendlyInfiniteAmmo = CreateConVar("sm_aia_friendly", "1", "Automatically give safe ammo-only infinite ammo to Friendly Mode players (0 = disabled, 1 = enabled)", 0, true, 0.0, true, 1.0);
	g_cvNonAdminAmmoOnly = CreateConVar("sm_aia_nonadmin_ammoonly", "1", "Force non-admin Low-Pop/Friendly AIA to reserve-ammo-only (must reload clip to prevent firespeed crash spam)", 0, true, 0.0, true, 1.0);
	g_cvNonAdminProjLimit = CreateConVar("sm_aia_nonadmin_proj_limit", "24", "Max projectiles per second for non-admin AIA users (0 = unlimited)", 0, true, 0.0, true, 60.0);

	g_hDisabledWeapons = new ArrayList();

	g_cvAllInfiniteAmmo.AddChangeHook(CvarChange_AllInfiniteAmmo);
	g_cvAdminOnly.AddChangeHook(CvarChange_AdminOnly);
	g_cvBots.AddChangeHook(CvarChange_Bots);
	g_cvRoundWin.AddChangeHook(CvarChange_Cache);
	g_cvWaitingForPlayers.AddChangeHook(CvarChange_WaitingForPlayers);
	g_cvChat.AddChangeHook(CvarChange_Cache);
	g_cvLog.AddChangeHook(CvarChange_Cache);
	g_cvAmmoOnly.AddChangeHook(CvarChange_ResetAll);
	g_cvExtraStuff.AddChangeHook(CvarChange_ResetAll);
	g_cvDisabledWeapons.AddChangeHook(CvarChange_DisabledWeapons);
	g_cvMvM.AddChangeHook(CvarChange_ResetAll);
	g_cvFriendlyInfiniteAmmo.AddChangeHook(CvarChange_Cache);
	g_cvNonAdminAmmoOnly.AddChangeHook(CvarChange_Cache);
	g_cvNonAdminProjLimit.AddChangeHook(CvarChange_Cache);

	RegConsoleCmd("sm_aia", Command_SetAIA, "Give Advanced Infinite Ammo - Usage: sm_aia [target] [1/0]");
	RegAdminCmd("sm_aia2", Command_SetAIATimed, ADMFLAG_SLAY, "Give timed Advanced Infinite Ammo - Usage: sm_aia2 <target> <seconds>");
	RegAdminCmd("sm_aia3", Command_SetAIAAlternate, ADMFLAG_SLAY, "Give alternate-mode Advanced Infinite Ammo - Usage: sm_aia3 <target> [1/0]");
	RegAdminCmd("sm_aia4", Command_SetAIATimedAlternate, ADMFLAG_SLAY, "Give timed alternate-mode Advanced Infinite Ammo - Usage: sm_aia4 <target> <seconds>");
	RegAdminCmd("sm_advanced_infinite_ammo", Command_SetAIA, ADMFLAG_SLAY, "Give Advanced Infinite Ammo - Usage: sm_advanced_infinite_ammo <target> [1/0]");
	RegAdminCmd("sm_advanced_infinite_ammo_timed", Command_SetAIATimed, ADMFLAG_SLAY, "Give timed Advanced Infinite Ammo - Usage: sm_advanced_infinite_ammo_timed <target> <seconds>");
	RegConsoleCmd("sm_aiame", Command_SetAIASelf, "Toggle Advanced Infinite Ammo on yourself (admins or low-pop)");
	RegConsoleCmd("sm_ammo", Command_SetAIASelf, "Toggle Advanced Infinite Ammo on yourself (admins or low-pop)");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("teamplay_round_win", Event_RoundEnd, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_ArenaRoundStart, EventHookMode_PostNoCopy);
	HookEvent("mvm_begin_wave", Event_MVMWaveStart, EventHookMode_PostNoCopy);
	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);
	HookEvent("player_builtobject", Event_PlayerBuiltObject, EventHookMode_Post);

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientState(i);
	}

	if (g_bLateLoad)
	{
		RefreshMapState();
		for (int client = 1; client <= MaxClients; client++)
		{
			if (IsValidClient(client, false))
			{
				HookClient(client);
				if (IsPlayerAlive(client))
				{
					CacheClientWeapons(client);
				}
			}
		}
	}

	AutoExecConfig(true, "AdvancedInfiniteAmmo");
}

public void OnMapStart()
{
	RefreshMapState();
}

public void OnConfigsExecuted()
{
	CacheConVars();
	RebuildDisabledWeaponsList();

	if (g_bLateLoad && g_bAllInfiniteAmmo)
	{
		ApplyGlobalInfiniteAmmo();
	}
}

public void OnPluginEnd()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsValidClient(client) && (g_bInfiniteAmmo[client] || g_bWasFriendly[client] || g_bInfiniteAmmoToggle))
		{
			ResetAmmo(client);
		}
	}
}

public void OnClientPutInServer(int client)
{
	ResetClientState(client);
	if (IsValidClient(client, false))
	{
		HookClient(client);
	}
}

public void OnClientPostAdminCheck(int client)
{
	g_bFlipAmmoOnly[client] = false;
	if (g_bAllInfiniteAmmo)
	{
		if (g_iAdminOnly == 1 || g_iAdminOnly == 2)
		{
			g_bInfiniteAmmo[client] = IsAIAAdmin(client);
		}
		else
		{
			g_bInfiniteAmmo[client] = true;
		}
	}
	else
	{
		g_bInfiniteAmmo[client] = false;
	}
}

public void OnClientDisconnect(int client)
{
	ResetClientState(client);
}

void ResetClientState(int client)
{
	g_bInfiniteAmmo[client] = false;
	g_bFlipAmmoOnly[client] = false;
	g_bWasFriendly[client] = false;
	g_iClientWeapons[client][0] = INVALID_ENT_REFERENCE;
	g_iClientWeapons[client][1] = INVALID_ENT_REFERENCE;
	g_iClientWeapons[client][2] = INVALID_ENT_REFERENCE;
	g_iClientSentryRef[client] = INVALID_ENT_REFERENCE;
	g_iClientSpellbookRef[client] = INVALID_ENT_REFERENCE;
	g_fNextTick[client] = 0.0;
	g_fProjWindowStart[client] = 0.0;
	g_iProjWindowCount[client] = 0;
	g_fLastProjWarn[client] = 0.0;
}

void HookClient(int client)
{
	SDKHook(client, SDKHook_PreThink, SDKHooks_OnPreThink);
	SDKHook(client, SDKHook_WeaponEquipPost, SDKHooks_OnWeaponEquipPost);
	SDKHook(client, SDKHook_OnTakeDamage, SDKHooks_OnTakeDamage);
}

void RefreshMapState()
{
	int ent = FindEntityByClassname(-1, "tf_logic_mann_vs_machine");
	g_bIsMvM = (ent > MaxClients && IsValidEntity(ent));
	g_bWaitingForPlayers = false;
	g_bInfiniteAmmoToggle = false;
}

void CacheConVars()
{
	g_bAllInfiniteAmmo = g_cvAllInfiniteAmmo.BoolValue;
	g_iAdminOnly = g_cvAdminOnly.IntValue;
	g_bBots = g_cvBots.BoolValue;
	g_bRoundWin = g_cvRoundWin.BoolValue;
	g_bWaitingForPlayersCvar = g_cvWaitingForPlayers.BoolValue;
	g_bChat = g_cvChat.BoolValue;
	g_bLog = g_cvLog.BoolValue;
	g_bAmmoOnly = g_cvAmmoOnly.BoolValue;
	g_bExtraStuff = g_cvExtraStuff.BoolValue;
	g_bMvMCash = g_cvMvM.BoolValue;
	g_bFriendlyInfiniteAmmo = g_cvFriendlyInfiniteAmmo.BoolValue;
	g_bNonAdminAmmoOnly = g_cvNonAdminAmmoOnly.BoolValue;
	g_iNonAdminProjLimit = g_cvNonAdminProjLimit.IntValue;
}

void RebuildDisabledWeaponsList()
{
	g_hDisabledWeapons.Clear();

	char buffer[1024];
	g_cvDisabledWeapons.GetString(buffer, sizeof(buffer));
	TrimString(buffer);
	if (buffer[0] == '\0')
		return;

	char parts[128][12];
	int count = ExplodeString(buffer, ";", parts, sizeof(parts), sizeof(parts[]));
	for (int i = 0; i < count; i++)
	{
		TrimString(parts[i]);
		if (parts[i][0] != '\0')
		{
			g_hDisabledWeapons.Push(StringToInt(parts[i]));
		}
	}
}

void ApplyGlobalInfiniteAmmo()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsValidClient(client, false))
		{
			if (g_iAdminOnly == 1 || g_iAdminOnly == 2)
			{
				g_bInfiniteAmmo[client] = IsAIAAdmin(client);
			}
			else
			{
				g_bInfiniteAmmo[client] = true;
			}
		}
	}

	if (g_iAdminOnly == 1 || g_iAdminOnly == 2)
		PrintToChatAll("[SM] Advanced Infinite Ammo for admins enabled");
	else
		PrintToChatAll("[SM] Advanced Infinite Ammo for everyone enabled");
}

////////////////
//Cvar Changes//
////////////////

public void CvarChange_Cache(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
}

public void CvarChange_ResetAll(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsValidClient(client) && (g_bInfiniteAmmo[client] || g_bWasFriendly[client] || g_bInfiniteAmmoToggle))
		{
			ResetAmmo(client);
		}
	}
}

public void CvarChange_DisabledWeapons(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RebuildDisabledWeaponsList();
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsValidClient(client) && (g_bInfiniteAmmo[client] || g_bWasFriendly[client] || g_bInfiniteAmmoToggle))
		{
			ResetAmmo(client);
		}
	}
}

public void CvarChange_AllInfiniteAmmo(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
	if (g_bAllInfiniteAmmo)
	{
		ApplyGlobalInfiniteAmmo();
	}
	else
	{
		for (int client = 1; client <= MaxClients; client++)
		{
			g_bInfiniteAmmo[client] = false;
			if (IsValidClient(client))
			{
				ResetAmmo(client);
			}
		}
		PrintToChatAll("[SM] Advanced Infinite Ammo for everyone disabled");
	}
}

public void CvarChange_AdminOnly(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
	if (!g_bAllInfiniteAmmo)
		return;

	if (g_iAdminOnly == 0)
	{
		for (int client = 1; client <= MaxClients; client++)
		{
			if (IsValidClient(client, false))
				g_bInfiniteAmmo[client] = true;
		}
	}
	else
	{
		for (int client = 1; client <= MaxClients; client++)
		{
			if (IsValidClient(client, false) && !IsAIAAdmin(client))
			{
				g_bInfiniteAmmo[client] = false;
				ResetAmmo(client);
			}
		}
	}
}

public void CvarChange_Bots(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
	for (int client = 1; client <= MaxClients; client++)
	{
		if (!IsClientInGame(client) || !IsFakeClient(client))
			continue;

		if (g_bBots)
		{
			if (g_bAllInfiniteAmmo)
				g_bInfiniteAmmo[client] = true;
		}
		else
		{
			g_bInfiniteAmmo[client] = false;
			if (IsPlayerAlive(client))
			{
				ResetAmmo(client);
			}
		}
	}
}

public void CvarChange_WaitingForPlayers(ConVar convar, const char[] oldValue, const char[] newValue)
{
	CacheConVars();
	if (!g_bWaitingForPlayersCvar)
	{
		if (g_bWaitingForPlayers && !g_bAllInfiniteAmmo)
		{
			g_bInfiniteAmmoToggle = false;
			for (int client = 1; client <= MaxClients; client++)
			{
				if (IsValidClient(client))
					ResetAmmo(client);
			}
		}
	}
	else if (g_bWaitingForPlayers && !g_bAllInfiniteAmmo)
	{
		g_bInfiniteAmmoToggle = true;
	}
}

//////////////////////////
//ServerCore Integration//
//////////////////////////

bool IsLowPopActiveSafe()
{
	#if defined _server_core_included
	if (LibraryExists("server_core") && GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available)
	{
		return Core_IsLowPopActive();
	}
	#endif
	return false;
}

bool IsClientFriendlySafe(int client)
{
	#if defined _server_core_included
	if (LibraryExists("server_core") && GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available)
	{
		return Core_IsFriendlyMode(client);
	}
	#endif
	return false;
}

bool IsAIAAdmin(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;
	return CheckCommandAccess(client, "sm_aia_adminflag", ADMFLAG_SLAY);
}

public void Core_OnLowPopChanged(bool active)
{
	if (active)
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_bInfiniteAmmo[i] && !IsAIAAdmin(i))
		{
			g_bFlipAmmoOnly[i] = false;
			g_bInfiniteAmmo[i] = false;
			if (!IsClientFriendlySafe(i))
			{
				ResetAmmo(i);
			}
		}
	}
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (IsLowPopActiveSafe())
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_bInfiniteAmmo[i] && !IsAIAAdmin(i))
		{
			g_bFlipAmmoOnly[i] = false;
			g_bInfiniteAmmo[i] = false;
			if (!IsClientFriendlySafe(i))
			{
				ResetAmmo(i);
			}
		}
	}
}

////////////
//Commands//
////////////

public Action Command_SetAIASelf(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = IsAIAAdmin(client);
	bool allowed = isAdmin || IsLowPopActiveSafe();

	if (!allowed)
	{
		ReplyToCommand(client, "[SM] Self infinite ammo is only available to admins, Friendly Mode players, or in low-pop Sandbox/Trade.");
		return Plugin_Handled;
	}

	if (g_bInfiniteAmmo[client])
	{
		g_bFlipAmmoOnly[client] = false;
		g_bInfiniteAmmo[client] = false;
		ResetAmmo(client);
		ReplyToCommand(client, "[SM] Infinite Ammo disabled.");
	}
	else
	{
		g_bFlipAmmoOnly[client] = false;
		g_bInfiniteAmmo[client] = true;
		if (!isAdmin && g_bNonAdminAmmoOnly)
		{
			ReplyToCommand(client, "[SM] Infinite Reserve Ammo enabled (reloading still required in low-pop).");
		}
		else
		{
			ReplyToCommand(client, "[SM] Advanced Infinite Ammo enabled.");
		}
	}
	return Plugin_Handled;
}

public Action Command_SetAIA(int client, int args)
{
	if (args == 0)
	{
		return Command_SetAIASelf(client, args);
	}

	if (client > 0 && !IsAIAAdmin(client))
	{
		ReplyToCommand(client, "[SM] You do not have access to this command.");
		return Plugin_Handled;
	}

	return HandleAdminAIACommand(client, args, false);
}

public Action Command_SetAIAAlternate(int client, int args)
{
	if (args == 0)
	{
		if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		{
			ReplyToCommand(client, "[SM] Usage: sm_aia3 <target> [1/0]");
			return Plugin_Handled;
		}
		if (g_bInfiniteAmmo[client])
		{
			g_bFlipAmmoOnly[client] = false;
			g_bInfiniteAmmo[client] = false;
			ResetAmmo(client);
			if (g_bLog) LogAction(client, client, "\"%L\" Disabled Advanced Infinite Ammo for \"%L\"", client, client);
			if (g_bChat) ShowActivity2(client, "[SM] ", "Advanced Infinite Ammo for %N disabled", client);
			else ReplyToCommand(client, "[SM] Advanced Infinite Ammo for %N disabled", client);
		}
		else
		{
			g_bFlipAmmoOnly[client] = true;
			g_bInfiniteAmmo[client] = true;
			if (g_bLog) LogAction(client, client, "\"%L\" Enabled Advanced Infinite Ammo (alt) for \"%L\"", client, client);
			if (g_bChat) ShowActivity2(client, "[SM] ", "Advanced Infinite Ammo for %N enabled", client);
			else ReplyToCommand(client, "[SM] Advanced Infinite Ammo for %N enabled", client);
		}
		return Plugin_Handled;
	}

	return HandleAdminAIACommand(client, args, true);
}

Action HandleAdminAIACommand(int client, int args, bool alternate)
{
	if (args != 1 && args != 2)
	{
		ReplyToCommand(client, "[SM] Usage: %s <target> [1/0]", alternate ? "sm_aia3" : "sm_aia");
		return Plugin_Handled;
	}

	char strTarget[MAX_TARGET_LENGTH], target_name[MAX_TARGET_LENGTH];
	int target_list[MAXPLAYERS];
	bool tn_is_ml;
	GetCmdArg(1, strTarget, sizeof(strTarget));

	int filter = COMMAND_FILTER_CONNECTED | (args == 1 ? COMMAND_FILTER_NO_MULTI : 0);
	int target_count = ProcessTargetString(strTarget, client, target_list, MAXPLAYERS, filter, target_name, sizeof(target_name), tn_is_ml);
	if (target_count <= 0)
	{
		ReplyToTargetError(client, target_count);
		return Plugin_Handled;
	}

	if (client > 0 && (target_count > 1 || target_list[0] != client) && !CheckCommandAccess(client, "sm_aia_targetflag", ADMFLAG_SLAY))
	{
		ReplyToCommand(client, "[SM] You do not have access to targeting others.");
		return Plugin_Handled;
	}

	bool bEnable = false;
	if (args == 2)
	{
		char strOnOff[4];
		GetCmdArg(2, strOnOff, sizeof(strOnOff));
		bEnable = (StringToInt(strOnOff) != 0);
	}

	for (int i = 0; i < target_count; i++)
	{
		int target = target_list[i];
		bool nextState = (args == 1) ? !g_bInfiniteAmmo[target] : bEnable;
		g_bInfiniteAmmo[target] = nextState;
		g_bFlipAmmoOnly[target] = (alternate && nextState);
		bEnable = nextState;

		if (!nextState)
		{
			ResetAmmo(target);
		}
		if (g_bLog)
		{
			LogAction(client, target, "\"%L\" %sabled Advanced Infinite Ammo for \"%L\"", client, nextState ? "en" : "dis", target);
		}
	}

	if (g_bChat) ShowActivity2(client, "[SM] ", "Advanced Infinite Ammo for %s %sabled", target_name, bEnable ? "en" : "dis");
	else ReplyToCommand(client, "[SM] Advanced Infinite Ammo for %s %sabled", target_name, bEnable ? "en" : "dis");

	return Plugin_Handled;
}

public Action Command_SetAIATimed(int client, int args)
{
	return HandleAdminAIATimedCommand(client, args, false);
}

public Action Command_SetAIATimedAlternate(int client, int args)
{
	return HandleAdminAIATimedCommand(client, args, true);
}

Action HandleAdminAIATimedCommand(int client, int args, bool alternate)
{
	if (args != 2)
	{
		ReplyToCommand(client, "[SM] Usage: %s <target> <seconds>", alternate ? "sm_aia4" : "sm_aia2");
		return Plugin_Handled;
	}

	char strTarget[MAX_TARGET_LENGTH], strTime[16], target_name[MAX_TARGET_LENGTH];
	int target_list[MAXPLAYERS];
	bool tn_is_ml;

	GetCmdArg(1, strTarget, sizeof(strTarget));
	int target_count = ProcessTargetString(strTarget, client, target_list, MAXPLAYERS, COMMAND_FILTER_CONNECTED, target_name, sizeof(target_name), tn_is_ml);
	if (target_count <= 0)
	{
		ReplyToTargetError(client, target_count);
		return Plugin_Handled;
	}

	if (client > 0 && (target_count > 1 || target_list[0] != client) && !CheckCommandAccess(client, "sm_aia_targetflag", ADMFLAG_SLAY))
	{
		ReplyToCommand(client, "[SM] You do not have access to targeting others.");
		return Plugin_Handled;
	}

	GetCmdArg(2, strTime, sizeof(strTime));
	float duration = StringToFloat(strTime);
	if (duration <= 0.0)
	{
		ReplyToCommand(client, "[SM] Duration must be greater than 0.");
		return Plugin_Handled;
	}

	for (int i = 0; i < target_count; i++)
	{
		int target = target_list[i];
		g_bFlipAmmoOnly[target] = alternate;
		g_bInfiniteAmmo[target] = true;
		CreateTimer(duration, Timer_RemoveAIA, GetClientUserId(target), TIMER_FLAG_NO_MAPCHANGE);
		if (g_bLog)
		{
			LogAction(client, target, "\"%L\" enabled Advanced Infinite Ammo for \"%L\" for %.2f seconds", client, target, duration);
		}
	}

	if (g_bChat) ShowActivity2(client, "[SM] ", "Advanced Infinite Ammo enabled for %s for %.2f seconds", target_name, duration);
	else ReplyToCommand(client, "[SM] Advanced Infinite Ammo enabled for %s for %.2f seconds", target_name, duration);

	return Plugin_Handled;
}

public Action Timer_RemoveAIA(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Stop;

	g_bFlipAmmoOnly[client] = false;
	g_bInfiniteAmmo[client] = false;
	if (!IsClientFriendlySafe(client))
	{
		ResetAmmo(client);
	}
	return Plugin_Stop;
}

//////////
//Events//
//////////

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_bInfiniteAmmoToggle && !g_bWaitingForPlayers)
	{
		g_bInfiniteAmmoToggle = false;
		if (g_bChat) PrintToChatAll("[SM] Round Start - Advanced Infinite Ammo disabled");
	}
}

public void Event_MVMWaveStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_bInfiniteAmmoToggle && !g_bWaitingForPlayers)
	{
		g_bInfiniteAmmoToggle = false;
		if (g_bChat) PrintToChatAll("[SM] Round Start - Advanced Infinite Ammo disabled");
		for (int client = 1; client <= MaxClients; client++)
		{
			if (IsValidClient(client))
				ResetAmmo(client);
		}
	}
}

public void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bAllInfiniteAmmo && g_bRoundWin)
	{
		g_bInfiniteAmmoToggle = true;
		if (g_bChat) PrintToChatAll("[SM] Round Win - Advanced Infinite Ammo enabled");
	}
}

public void Event_ArenaRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	if (g_bInfiniteAmmoToggle && !g_bWaitingForPlayers)
	{
		g_bInfiniteAmmoToggle = false;
		if (g_bChat) PrintToChatAll("[SM] Round Start - Advanced Infinite Ammo disabled");
	}
}

public void Event_PostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidClient(client))
	{
		CacheClientWeapons(client);
	}
}

public void Event_PlayerBuiltObject(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	int obj = event.GetInt("index");
	if (client < 1 || client > MaxClients || !IsValidEntity(obj))
		return;

	char classname[32];
	GetEntityClassname(obj, classname, sizeof(classname));
	if (StrEqual(classname, "obj_sentrygun"))
	{
		g_iClientSentryRef[client] = EntIndexToEntRef(obj);
	}
}

////////////
//Forwards//
////////////

public void TF2_OnWaitingForPlayersStart()
{
	g_bWaitingForPlayers = true;
	if (!g_bAllInfiniteAmmo && g_bWaitingForPlayersCvar)
	{
		g_bInfiniteAmmoToggle = true;
		if (g_bChat) PrintToChatAll("[SM] Waiting For Players Started - Advanced Infinite Ammo enabled");
	}
}

public void TF2_OnWaitingForPlayersEnd()
{
	g_bWaitingForPlayers = false;
}

public void TF2_OnConditionRemoved(int client, TFCond condition)
{
	if (g_bExtraStuff && condition == TFCond_Charging && IsValidClient(client))
	{
		bool safeOnly;
		if (GetClientAIAState(client, safeOnly))
		{
			SetChargeMeter(client);
		}
	}
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients)
		return;

	if (StrEqual(classname, "tf_weapon_spellbook"))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_SpellbookSpawnPost);
		return;
	}

	if (g_iNonAdminProjLimit > 0 && strncmp(classname, "tf_projectile_", 14) == 0)
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
	}
}

public void Hook_SpellbookSpawnPost(int entity)
{
	if (!IsValidEntity(entity))
		return;

	int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if (owner >= 1 && owner <= MaxClients)
	{
		g_iClientSpellbookRef[owner] = EntIndexToEntRef(entity);
	}
}

public void Hook_ProjectileSpawnPost(int entity)
{
	if (!IsValidEntity(entity) || g_iNonAdminProjLimit <= 0)
		return;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
	{
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	}
	if ((owner < 1 || owner > MaxClients) && HasEntProp(entity, Prop_Send, "m_hThrower"))
	{
		owner = GetEntPropEnt(entity, Prop_Send, "m_hThrower");
	}

	if (owner < 1 || owner > MaxClients || !IsClientInGame(owner) || IsAIAAdmin(owner))
		return;

	bool safeOnly;
	if (!GetClientAIAState(owner, safeOnly))
		return;

	float now = GetGameTime();
	if (now - g_fProjWindowStart[owner] >= 1.0)
	{
		g_fProjWindowStart[owner] = now;
		g_iProjWindowCount[owner] = 0;
	}

	g_iProjWindowCount[owner]++;
	if (g_iProjWindowCount[owner] > g_iNonAdminProjLimit)
	{
		RemoveEntity(entity);
		if (now - g_fLastProjWarn[owner] >= 4.0)
		{
			g_fLastProjWarn[owner] = now;
			PrintHintText(owner, "Projectile spam throttled while Infinite Ammo is active.");
		}
	}
}

///////////////////
//Main Ammo Stuff//
///////////////////

void CacheClientWeapons(int client)
{
	int w0 = GetPlayerWeaponSlot(client, TFWeaponSlot_Primary);
	int w1 = GetPlayerWeaponSlot(client, TFWeaponSlot_Secondary);
	int w2 = GetPlayerWeaponSlot(client, TFWeaponSlot_Melee);
	g_iClientWeapons[client][0] = (w0 > MaxClients && IsValidEntity(w0)) ? EntIndexToEntRef(w0) : INVALID_ENT_REFERENCE;
	g_iClientWeapons[client][1] = (w1 > MaxClients && IsValidEntity(w1)) ? EntIndexToEntRef(w1) : INVALID_ENT_REFERENCE;
	g_iClientWeapons[client][2] = (w2 > MaxClients && IsValidEntity(w2)) ? EntIndexToEntRef(w2) : INVALID_ENT_REFERENCE;
}

public void SDKHooks_OnWeaponEquipPost(int client, int weapon)
{
	if (IsValidClient(client))
	{
		CacheClientWeapons(client);
	}
}

/**
 * Determines whether client currently has AIA active and whether it must run in
 * safe/ammo-only mode (for Friendly Mode or non-admin Low-Pop users).
 */
bool GetClientAIAState(int client, bool &safeOnly)
{
	safeOnly = false;
	bool isAdmin = IsAIAAdmin(client);
	bool isFriendly = g_bFriendlyInfiniteAmmo && IsClientFriendlySafe(client);

	// 1. Friendly Mode auto-AIA (always safe/ammo-only for non-admins so they can't bank crits/clip & exit Friendly)
	if (isFriendly)
	{
		if (!isAdmin)
		{
			safeOnly = true;
			return true;
		}
		// Admins who are Friendly still get AIA (safe if they didn't explicitly toggle full AIA)
		if (!g_bInfiniteAmmo[client] && !g_bInfiniteAmmoToggle)
		{
			safeOnly = true;
			return true;
		}
	}

	// 2. Non-admin Low-Pop self-toggle
	if (!isAdmin && g_bInfiniteAmmo[client] && IsLowPopActiveSafe())
	{
		safeOnly = g_bNonAdminAmmoOnly;
		return true;
	}

	// 3. Standard admin / global / command-granted AIA
	switch (g_iAdminOnly)
	{
		case 1:
		{
			if (isAdmin && (g_bInfiniteAmmo[client] || g_bInfiniteAmmoToggle))
				return true;
		}
		case 2:
		{
			if (g_bInfiniteAmmo[client] || (isAdmin && g_bInfiniteAmmoToggle))
			{
				if (!isAdmin) safeOnly = g_bNonAdminAmmoOnly;
				return true;
			}
		}
		default:
		{
			if (g_bInfiniteAmmo[client] || g_bInfiniteAmmoToggle)
			{
				if (!isAdmin) safeOnly = g_bNonAdminAmmoOnly;
				return true;
			}
		}
	}

	return false;
}

public void SDKHooks_OnPreThink(int client)
{
	if (!IsValidClient(client))
		return;

	// Immediate zero-tick-delay check when leaving Friendly Mode so players cannot
	// exit Friendly Mode with banked ammo/meters and instantly kill someone.
	bool isFriendlyNow = g_bFriendlyInfiniteAmmo && IsClientFriendlySafe(client);
	if (g_bWasFriendly[client] && !isFriendlyNow)
	{
		g_bWasFriendly[client] = false;
		bool dummySafe;
		if (!GetClientAIAState(client, dummySafe))
		{
			ResetAmmo(client);
			return;
		}
	}
	else if (isFriendlyNow)
	{
		g_bWasFriendly[client] = true;
	}

	float now = GetGameTime();
	if (now < g_fNextTick[client])
		return;

	g_fNextTick[client] = now + AIA_TICK_INTERVAL;

	bool safeOnly;
	if (!GetClientAIAState(client, safeOnly))
		return;

	for (int slot = 0; slot < 3; slot++)
	{
		int weapon = EntRefToEntIndex(g_iClientWeapons[client][slot]);
		if (weapon > MaxClients && IsValidEntity(weapon))
		{
			GiveInfiniteAmmo(client, weapon, safeOnly);
		}
	}

	if (TF2_GetPlayerClass(client) == TFClass_Engineer)
	{
		SetSentryAmmo(client);
		SetMetal(client);
	}

	if (g_bExtraStuff && TF2_GetPlayerClass(client) == TFClass_Spy)
	{
		SetCloak(client);
	}

	if (!safeOnly)
	{
		SetSpellUses(client, 1);
	}

	if (g_bIsMvM && g_bMvMCash && !safeOnly)
	{
		SetCash(client);
	}
}

public Action SDKHooks_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon,
	float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (damagecustom == TF_CUSTOM_BACKSTAB && IsValidClient(victim))
	{
		bool safeOnly;
		if (GetClientAIAState(victim, safeOnly) && !safeOnly && HasRazorback(victim))
		{
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

bool IsWeaponDisabled(int weaponIndex)
{
	return (g_hDisabledWeapons != null && g_hDisabledWeapons.FindValue(weaponIndex) != -1);
}

void GiveInfiniteAmmo(int client, int iWeapon, bool safeOnly)
{
	int iWeaponIndex = GetEntProp(iWeapon, Prop_Send, "m_iItemDefinitionIndex");
	if (IsWeaponDisabled(iWeaponIndex))
		return;

	bool bSetClip = safeOnly ? false : (g_bFlipAmmoOnly[client] ? g_bAmmoOnly : !g_bAmmoOnly);
	bool bExtraStuff = g_bExtraStuff && !safeOnly;

	switch (iWeaponIndex)
	{
		// Cow Mangler, Righteous Bison, Pomson 6000 (Energy weapons)
		case 441, 442, 588:
		{
			if (bSetClip)
				SetEnergyAmmo(iWeapon);
			return;
		}

		// Thermal Thruster (Jetpack)
		case 1179:
		{
			if (g_bExtraStuff)
				SetEntPropFloat(client, Prop_Send, "m_flItemChargeMeter", 100.0, 1);
			return;
		}

		// Gas Passer
		case 1180:
		{
			SetAmmo(client, iWeapon);
			if (g_bExtraStuff)
				SetEntPropFloat(client, Prop_Send, "m_flItemChargeMeter", 100.0, 1);
			return;
		}

		// Ullapool Caber
		case 307:
		{
			if (bExtraStuff)
				ResetCaber(iWeapon);
			return;
		}

		// Spy-cicle
		case 649:
		{
			if (g_bExtraStuff)
				SetEntPropFloat(iWeapon, Prop_Send, "m_flKnifeRegenerateDuration", 0.0);
			return;
		}

		// Beggar's Bazooka, Panic Attack
		case 730, 1153:
		{
			if (bSetClip && bExtraStuff && (GetClientButtons(client) & IN_ATTACK2))
				SetClip(iWeapon, 3);
			SetAmmo(client, iWeapon);
			return;
		}

		// Air Strike
		case 1104:
		{
			if (bExtraStuff) SetDecapitations(client);
			if (bSetClip) SetClip(iWeapon);
			else SetAmmo(client, iWeapon);
			return;
		}

		// Eyelander, HHHH, Nine Iron, Festive Eyelander
		case 132, 266, 482, 1082:
		{
			if (bExtraStuff) SetDecapitations(client);
			return;
		}

		// Bazaar Bargain
		case 402:
		{
			SetAmmo(client, iWeapon);
			if (bExtraStuff)
			{
				SetDecapitations(client);
				SetSniperRifleCharge(iWeapon);
			}
			return;
		}

		// Frontier Justice, Diamondback
		case 141, 525, 1004:
		{
			if (bSetClip) SetClip(iWeapon);
			else SetAmmo(client, iWeapon);
			if (bExtraStuff) SetRevengeCrits(client);
			return;
		}

		// Manmelter
		case 595:
		{
			if (bExtraStuff) SetRevengeCrits(client);
			return;
		}

		// Soda Popper, Baby Face's Blaster
		case 448, 772:
		{
			if (bSetClip) SetClip(iWeapon);
			else SetAmmo(client, iWeapon);
			if (g_bExtraStuff) SetHypeMeter(client);
			return;
		}

		// Phlogistinator
		case 594:
		{
			SetAmmo(client, iWeapon);
			if (bExtraStuff && GetRageMeter(client) <= 0.0) SetRageMeter(client);
			return;
		}

		// Cleaner's Carbine
		case 751:
		{
			if (bSetClip) SetClip(iWeapon);
			else SetAmmo(client, iWeapon);
			if (bExtraStuff) TF2_AddCondition(client, TFCond_CritOnKill, 3.0);
			return;
		}

		// Hitman's Heatmaker
		case 752:
		{
			SetAmmo(client, iWeapon);
			if (bExtraStuff)
			{
				SetSniperRifleCharge(iWeapon);
				if (GetRageMeter(client) <= 0.0) SetRageMeter(client);
			}
			return;
		}

		// Bonk! Atomic Punch, Crit-a-Cola, Festive Bonk!
		case 46, 163, 1145:
		{
			if (g_bExtraStuff)
			{
				SetAmmo(client, iWeapon);
				SetDrinkMeter(client);
				if (GetClientButtons(client) & IN_ATTACK2)
					TF2_RemoveCondition(client, TFCond_Bonked);
			}
			return;
		}
	}

	// Dynamic classname-based handling — automatically covers ALL War Paints (15000+),
	// Festive/Botkiller/Australium variants, and modern TF2 weapons.
	char classname[64];
	GetEntityClassname(iWeapon, classname, sizeof(classname));

	if (StrEqual(classname, "tf_weapon_medigun"))
	{
		if (bExtraStuff)
		{
			if (GetUberCharge(iWeapon) <= 0.0) SetUberCharge(iWeapon);
			if (GetRageMeter(client) <= 0.0) SetRageMeter(client);
		}
		return;
	}

	if (StrEqual(classname, "tf_weapon_buff_item"))
	{
		if (bExtraStuff && GetRageMeter(client) <= 0.0)
			SetRageMeter(client);
		return;
	}

	if (StrEqual(classname, "tf_weapon_sapper") || (StrEqual(classname, "tf_weapon_builder") && TF2_GetPlayerClass(client) == TFClass_Spy))
	{
		if (HasEntProp(iWeapon, Prop_Send, "m_flEffectBarRegenTime"))
			SetEntPropFloat(iWeapon, Prop_Send, "m_flEffectBarRegenTime", 0.1);
		return;
	}

	if (strncmp(classname, "tf_weapon_sniperrifle", 21) == 0)
	{
		SetAmmo(client, iWeapon);
		if (bExtraStuff)
			SetSniperRifleCharge(iWeapon);
		return;
	}

	if (StrEqual(classname, "tf_weapon_minigun"))
	{
		SetAmmo(client, iWeapon);
		if (bExtraStuff && GetRageMeter(client) <= 0.0)
			SetRageMeter(client);
		return;
	}

	// Generic clip & reserve ammo fallback (covers all shotguns, launchers, pistols,
	// flamethrowers, Dragon's Fury, Sandman/Wrap Assassin, lunchboxes, War Paints, etc.)
	bool hasAmmoType = (HasEntProp(iWeapon, Prop_Send, "m_iPrimaryAmmoType") && GetEntProp(iWeapon, Prop_Send, "m_iPrimaryAmmoType") != -1);
	bool hasClip = (HasEntProp(iWeapon, Prop_Data, "m_iClip1") && GetEntProp(iWeapon, Prop_Data, "m_iClip1") != -1);

	if (hasClip && bSetClip)
	{
		SetClip(iWeapon);
	}
	else if (hasAmmoType)
	{
		SetAmmo(client, iWeapon);
	}
}

void ResetAmmo(int client)
{
	if (!IsValidClient(client))
		return;

	SetRevengeCrits(client, 0);
	SetDecapitations(client, 0);
	int health = GetClientHealth(client);
	TF2_RegeneratePlayer(client);
	if (health > 0)
	{
		SetEntityHealth(client, health);
	}
}

//////////
//Stocks//
//////////

bool IsValidClient(int client, bool bCheckAlive = true)
{
	if (client < 1 || client > MaxClients) return false;
	if (!IsClientInGame(client)) return false;
	if (IsClientSourceTV(client) || IsClientReplay(client)) return false;
	if (!g_bBots && IsFakeClient(client)) return false;
	if (bCheckAlive) return IsPlayerAlive(client);
	return true;
}

void SetAmmo(int client, int iWeapon, int iAmmo = 200)
{
	if (g_bIsMvM)
		iAmmo = 600;
	int iAmmoType = GetEntProp(iWeapon, Prop_Send, "m_iPrimaryAmmoType");
	if (iAmmoType != -1)
	{
		SetEntProp(client, Prop_Data, "m_iAmmo", iAmmo, _, iAmmoType);
	}
}

void SetEnergyAmmo(int iWeapon, float flEnergyAmmo = 100.0)
{
	if (HasEntProp(iWeapon, Prop_Send, "m_flEnergy"))
		SetEntPropFloat(iWeapon, Prop_Send, "m_flEnergy", flEnergyAmmo);
}

void SetClip(int iWeapon, int iClip = 99)
{
	SetEntProp(iWeapon, Prop_Data, "m_iClip1", iClip);
}

void SetDrinkMeter(int client, float flDrinkMeter = 100.0)
{
	SetEntPropFloat(client, Prop_Send, "m_flEnergyDrinkMeter", flDrinkMeter);
}

void SetHypeMeter(int client, float flHypeMeter = 100.0)
{
	SetEntPropFloat(client, Prop_Send, "m_flHypeMeter", flHypeMeter);
}

float GetRageMeter(int client)
{
	return GetEntPropFloat(client, Prop_Send, "m_flRageMeter");
}

void SetRageMeter(int client, float flRage = 100.0)
{
	SetEntPropFloat(client, Prop_Send, "m_flRageMeter", flRage);
}

float GetUberCharge(int iWeapon)
{
	return GetEntPropFloat(iWeapon, Prop_Send, "m_flChargeLevel");
}

void SetUberCharge(int iWeapon, float flUberCharge = 1.00)
{
	SetEntPropFloat(iWeapon, Prop_Send, "m_flChargeLevel", flUberCharge);
}

void SetChargeMeter(int client, float flChargeMeter = 100.0)
{
	SetEntPropFloat(client, Prop_Send, "m_flChargeMeter", flChargeMeter);
}

void SetSniperRifleCharge(int iWeapon, float flCharge = 150.0)
{
	if (HasEntProp(iWeapon, Prop_Send, "m_flChargedDamage"))
		SetEntPropFloat(iWeapon, Prop_Send, "m_flChargedDamage", flCharge);
}

void SetRevengeCrits(int client, int iAmount = 99)
{
	SetEntProp(client, Prop_Send, "m_iRevengeCrits", iAmount);
}

void SetDecapitations(int client, int iAmount = 99)
{
	SetEntProp(client, Prop_Send, "m_iDecapitations", iAmount);
}

void ResetCaber(int iWeapon)
{
	SetEntProp(iWeapon, Prop_Send, "m_bBroken", 0);
	SetEntProp(iWeapon, Prop_Send, "m_iDetonated", 0);
}

void SetSentryAmmo(int client, int iLevel1Ammo = 150, int iLevel2Ammo = 200, int iLevel3Ammo = 200, int iLevel3Rockets = 20)
{
	int sentry = EntRefToEntIndex(g_iClientSentryRef[client]);
	if (sentry <= MaxClients || !IsValidEntity(sentry))
		return;

	if (GetEntPropEnt(sentry, Prop_Send, "m_hBuilder") != client)
	{
		g_iClientSentryRef[client] = INVALID_ENT_REFERENCE;
		return;
	}

	switch (GetEntProp(sentry, Prop_Send, "m_iUpgradeLevel"))
	{
		case 1: SetEntProp(sentry, Prop_Send, "m_iAmmoShells", iLevel1Ammo);
		case 2: SetEntProp(sentry, Prop_Send, "m_iAmmoShells", iLevel2Ammo);
		case 3:
		{
			SetEntProp(sentry, Prop_Send, "m_iAmmoShells", iLevel3Ammo);
			SetEntProp(sentry, Prop_Send, "m_iAmmoRockets", iLevel3Rockets);
		}
	}
}

void SetMetal(int client, int iMetal = 200)
{
	if (g_bIsMvM)
		iMetal = 600;
	SetEntProp(client, Prop_Data, "m_iAmmo", iMetal, 4, 3);
}

void SetCloak(int client, float flCloak = 100.0)
{
	SetEntPropFloat(client, Prop_Send, "m_flCloakMeter", flCloak);
}

void SetCash(int client, int iCash = 1600)
{
	SetEntProp(client, Prop_Send, "m_nCurrency", iCash);
}

bool HasRazorback(int client)
{
	int entity = -1;
	while ((entity = FindEntityByClassname(entity, "tf_wearable")) != INVALID_ENT_REFERENCE)
	{
		if (GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex") == 57 && GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity") == client)
		{
			return true;
		}
	}
	return false;
}

void SetSpellUses(int client, int iUses = 99)
{
	int ent = EntRefToEntIndex(g_iClientSpellbookRef[client]);
	if (ent <= MaxClients || !IsValidEntity(ent))
		return;

	if (GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") != client)
	{
		g_iClientSpellbookRef[client] = INVALID_ENT_REFERENCE;
		return;
	}

	if (IsWeaponDisabled(GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex")))
		return;

	if (GetClientButtons(client) & IN_RELOAD)
	{
		SetEntProp(ent, Prop_Send, "m_iSelectedSpellIndex", -1);
		SetEntProp(ent, Prop_Send, "m_iSpellCharges", 0);
	}
	int spellIdx = GetEntProp(ent, Prop_Send, "m_iSelectedSpellIndex");
	if (spellIdx >= 0 && spellIdx <= 11)
	{
		SetEntProp(ent, Prop_Send, "m_iSpellCharges", iUses);
	}
}
