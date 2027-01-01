#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2>
#include <tf2_stocks>
#include <forge_economy>

#undef REQUIRE_EXTENSIONS
#tryinclude <SteamWorks>
#tryinclude <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#tryinclude <dimensions>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.1.0"
#define FORGE_TAG "\x07FFAA00[The Forge]\x01"
#define SOUND_LEVELUP "misc/achievement_earned.wav"
#define OWNER_STEAMID2 "STEAM_0:0:3510396"
#define OWNER_DEV_TITLE "Forge Supreme"

#define QUOTE_UNLOCK_LEVEL 20

enum struct TitleUnlock
{
	int reqLevel;
	char label[32];
}

static TitleUnlock g_Titles[] =
{
	{ 1,   "Newcomer" },
	{ 3,   "Tinkerer" },
	{ 5,   "Scrap Builder" },
	{ 10,  "Prop Architect" },
	{ 15,  "Weapon Smith" },
	{ 20,  "Chaos Regular" },
	{ 30,  "Dimension Walker" },
	{ 40,  "Master Engineer" },
	{ 50,  "Australium Legend" },
	{ 75,  "Unusual Veteran" },
	{ 100, "Lord of The Forge" }
};

enum struct ShopTitleDef
{
	char key[24];
	char label[32];
	int price;
}

static ShopTitleDef g_ShopTitles[] =
{
	{ "title_spender",   "Big Spender",      300 },
	{ "title_hoarder",   "Prop Hoarder",     350 },
	{ "title_chaos",     "Chaos Architect",  450 },
	{ "title_cookies",   "Cookie Enjoyer",   500 },
	{ "title_phantom",   "Phantom Builder",  600 },
	{ "title_golden",    "Golden Forger",    750 },
	{ "title_wizard",    "Prop Wizard",      900 },
	{ "title_vphysics",  "VPhysics Master", 1050 },
	{ "title_architect", "The Architect",   1200 },
	{ "title_grand",     "Grand Forgemaster", 1800 }
};

// ConVars
ConVar g_cvSteamGroupId = null;
ConVar g_cvSteamGroupUrl = null;
ConVar g_cvCreditsPerMin = null;
ConVar g_cvXPPerMin = null;
ConVar g_cvDailyCredits = null;
ConVar g_cvDailyXP = null;
ConVar g_cvHoverEnabled = null;

// Database, HUD & Steam Group Cache
Database g_hDB = null;
Handle g_hHoverHud = null;
Handle g_hPlaytimeTimer = null;
Handle g_hHoverTimer = null;
Handle g_hStatusExportTimer = null;
StringMap g_hSteamGroupMembers = null;
float g_fLastGroupFetch = 0.0;
bool g_bGroupFetchInFlight = false;

// Per-client profile state
bool g_bLoaded[MAXPLAYERS + 1];
int g_iCredits[MAXPLAYERS + 1];
int g_iXP[MAXPLAYERS + 1];
int g_iLevel[MAXPLAYERS + 1];
int g_iPlaytimeMins[MAXPLAYERS + 1];
int g_iLastDaily[MAXPLAYERS + 1];
char g_sTitle[MAXPLAYERS + 1][32];
char g_sQuote[MAXPLAYERS + 1][64];
bool g_bInSteamGroup[MAXPLAYERS + 1];
bool g_bGroupTagEnabled[MAXPLAYERS + 1];
bool g_bHoverHudEnabled[MAXPLAYERS + 1];
StringMap g_hUnlocks[MAXPLAYERS + 1];

// Anti-farm throttles & idle tracking
float g_fLastBuildReward[MAXPLAYERS + 1];
float g_fLastKillVictim[MAXPLAYERS + 1][MAXPLAYERS + 1];
float g_fLastOrigin[MAXPLAYERS + 1][3];
float g_fLastAngles[MAXPLAYERS + 1][3];
bool g_bHasPosSample[MAXPLAYERS + 1];

native bool FunExtras_IsClientAFK(int client);

public Plugin myinfo =
{
	name = "The Forge — Credits, XP, Profiles & Steam Group",
	author = "The Forge Community",
	description = "Dual Credits & XP progression, level-unlocked titles, target hover-card profiles, custom quotes, and SteamWorks [FORGE] group tag",
	version = PLUGIN_VERSION,
	url = ""
};

// =========================================================================
// Natives & Lifecycle
// =========================================================================

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("Forge_GetCredits", Native_GetCredits);
	CreateNative("Forge_AddCredits", Native_AddCredits);
	CreateNative("Forge_SpendCredits", Native_SpendCredits);
	CreateNative("Forge_GetXP", Native_GetXP);
	CreateNative("Forge_AddXP", Native_AddXP);
	CreateNative("Forge_GetLevel", Native_GetLevel);
	CreateNative("Forge_HasSteamGroup", Native_HasSteamGroup);
	CreateNative("Forge_IsGroupTagEnabled", Native_IsGroupTagEnabled);
	CreateNative("Forge_GetTitle", Native_GetTitle);
	CreateNative("Forge_HasUnlock", Native_HasUnlock);
	CreateNative("Forge_BuyUnlock", Native_BuyUnlock);

	MarkNativeAsOptional("FunExtras_IsClientAFK");
	MarkNativeAsOptional("Core_IsClientVanished");
	MarkNativeAsOptional("Core_GetActiveMode");

	RegPluginLibrary("forge_economy");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("common.phrases");

	g_cvSteamGroupId  = CreateConVar("sm_forge_steamgroup_id", "44128933", "32-bit Steam Group Account ID for optional [FORGE] tag check (0 = disabled)", FCVAR_NOTIFY, true, 0.0);
	g_cvSteamGroupUrl = CreateConVar("sm_forge_steamgroup_url", "MonkedasMultiMode", "Steam Group vanity URL slug for reliable XML member list verification (empty = disable XML check)", FCVAR_NOTIFY);
	g_cvCreditsPerMin = CreateConVar("sm_forge_credits_per_min", "10", "Credits earned per active minute played", FCVAR_NONE, true, 0.0, true, 500.0);
	g_cvXPPerMin      = CreateConVar("sm_forge_xp_per_min", "5", "XP earned per active minute played", FCVAR_NONE, true, 0.0, true, 500.0);
	g_cvDailyCredits  = CreateConVar("sm_forge_daily_credits", "150", "Daily first-join bonus Credits", FCVAR_NONE, true, 0.0, true, 5000.0);
	g_cvDailyXP       = CreateConVar("sm_forge_daily_xp", "25", "Daily first-join bonus XP", FCVAR_NONE, true, 0.0, true, 5000.0);
	g_cvHoverEnabled  = CreateConVar("sm_forge_hover_hud", "1", "Enable target profile hover-card HUD (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	RegConsoleCmd("sm_profile", Command_Profile, "View your Forge profile, Level, XP, Credits, and Quote: !profile [player]");
	RegConsoleCmd("sm_rank", Command_Profile, "View your Forge profile and Level: !rank [player]");
	RegConsoleCmd("sm_level", Command_Profile, "View your Forge Level and XP progress");
	RegConsoleCmd("sm_credits", Command_Profile, "View your Forge Credits balance");
	RegConsoleCmd("sm_quote", Command_Quote, "Set your personal profile hover-card quote (Lv 20+): !quote <text|clear>");
	RegConsoleCmd("sm_titles", Command_Titles, "Choose a level-unlocked title for your profile");
	RegConsoleCmd("sm_title", Command_Titles, "Choose a level-unlocked title for your profile");
	RegConsoleCmd("sm_top", Command_Leaderboard, "View the Top 10 Forge players by Level & Credits");
	RegConsoleCmd("sm_leaderboard", Command_Leaderboard, "View the Top 10 Forge players by Level & Credits");
	RegConsoleCmd("sm_grouptag", Command_GroupTag, "Toggle your optional [FORGE] Steam Group tag");
	RegConsoleCmd("sm_profilehud", Command_ToggleHoverHud, "Toggle seeing player profile hover-cards when aiming at players");
	RegConsoleCmd("sm_shop", Command_ShopMenu, "Open The Forge Cosmetic Shop (!shop)");
	RegConsoleCmd("sm_store", Command_ShopMenu, "Open The Forge Cosmetic Shop (!store)");

	RegAdminCmd("sm_givecredits", Command_AdminGiveCredits, ADMFLAG_ROOT, "Give Credits to target(s): sm_givecredits <target> <amount>");
	RegAdminCmd("sm_givexp", Command_AdminGiveXP, ADMFLAG_ROOT, "Give XP to target(s): sm_givexp <target> <amount>");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_win", Event_RoundWin, EventHookMode_Post);
	AddCommandListener(Listener_SandboxBuild, "sm_spawnprop");
	AddCommandListener(Listener_SandboxBuild, "sm_build");

	g_hHoverHud = CreateHudSynchronizer();
	g_hSteamGroupMembers = new StringMap();

	for (int i = 1; i <= MAXPLAYERS; i++)
		ResetClientState(i);

	InitDatabase();
	FetchSteamGroupMembers(true);
	g_hStatusExportTimer = CreateTimer(10.0, Timer_ExportServerStatus, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	ExportServerStatusJson();
}

public void OnMapStart()
{
	PrecacheSound(SOUND_LEVELUP, true);

	delete g_hPlaytimeTimer;
	delete g_hHoverTimer;
	delete g_hStatusExportTimer;
	g_hPlaytimeTimer     = CreateTimer(60.0, Timer_PlaytimeReward, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hHoverTimer        = CreateTimer(0.20, Timer_UpdateHoverHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hStatusExportTimer = CreateTimer(10.0, Timer_ExportServerStatus, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	ExportServerStatusJson();
	FetchSteamGroupMembers(false);
}

public void OnMapEnd()
{
	g_hPlaytimeTimer = null;
	g_hHoverTimer = null;
	g_hStatusExportTimer = null;
}

bool IsForgeOwner(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return false;
	char sid[32];
	if (!GetClientAuthId(client, AuthId_Steam2, sid, sizeof(sid)))
		return false;
	return StrEqual(sid, OWNER_STEAMID2, false);
}

static void EscapeJsonStr(const char[] src, char[] dst, int maxlen)
{
	int out = 0;
	for (int i = 0; src[i] != '\0' && out < maxlen - 2; i++)
	{
		char c = src[i];
		if (c == '"' || c == '\\')
		{
			if (out + 2 >= maxlen) break;
			dst[out++] = '\\';
			dst[out++] = c;
		}
		else if (c >= 32)
		{
			dst[out++] = c;
		}
	}
	dst[out] = '\0';
}

public Action Timer_ExportServerStatus(Handle timer)
{
	ExportServerStatusJson();
	return Plugin_Continue;
}

void ExportServerStatusJson()
{
	char studioDir[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, studioDir, sizeof(studioDir), "data/forge_studio");
	if (!DirExists(studioDir))
		CreateDirectory(studioDir, 511);

	char mapName[64], modeName[32], safeMap[128], safeMode[64];
	GetCurrentMap(mapName, sizeof(mapName));
	strcopy(modeName, sizeof(modeName), "sandbox");
	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
		Core_GetActiveMode(modeName, sizeof(modeName));

	EscapeJsonStr(mapName, safeMap, sizeof(safeMap));
	EscapeJsonStr(modeName, safeMode, sizeof(safeMode));

	int edictsUsed = 0, edictsMax = 2048, edictsFree = 2048;
	float tickAvg = 15.0, tickMax = 15.0;
	int tickSpikes = 0, havokClamps = 0;
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_GetEdictStats") == FeatureStatus_Available)
		ForgeGuard_GetEdictStats(edictsUsed, edictsMax, edictsFree);
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_GetTickStats") == FeatureStatus_Available)
		ForgeGuard_GetTickStats(tickAvg, tickMax, tickSpikes, havokClamps);

	static char jsonBuf[8192];
	FormatEx(jsonBuf, sizeof(jsonBuf),
		"{\"map\":\"%s\",\"mode\":\"%s\",\"max_players\":%d,\"updated_at\":%d,\"edicts\":%d,\"tick_ms\":%.2f,\"players\":[",
		safeMap, safeMode, MaxClients, GetTime(), edictsUsed, tickAvg);

	bool first = true;
	char pName[MAX_NAME_LENGTH], safeName[128], safeTitle[64], entry[280];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available && Core_IsClientVanished(i))
			continue;

		GetClientName(i, pName, sizeof(pName));
		EscapeJsonStr(pName, safeName, sizeof(safeName));
		EscapeJsonStr(g_sTitle[i], safeTitle, sizeof(safeTitle));
		FormatEx(entry, sizeof(entry), "%s{\"name\":\"%s\",\"level\":%d,\"title\":\"%s\",\"team\":%d}",
			first ? "" : ",", safeName, g_iLevel[i], safeTitle, GetClientTeam(i));
		StrCat(jsonBuf, sizeof(jsonBuf), entry);
		first = false;
	}

	StrCat(jsonBuf, sizeof(jsonBuf), "]}");

	// Off-thread atomic write on idle vCore (0.00ms disk I/O on game thread!) with sync fallback
	if (GetFeatureStatus(FeatureType_Native, "ForgeAsync_WriteFile") == FeatureStatus_Available)
	{
		ForgeAsync_WriteFile("data/forge_studio/server_status.json", jsonBuf);
		return;
	}

	char statusPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statusPath, sizeof(statusPath), "data/forge_studio/server_status.json");
	File f = OpenFile(statusPath, "w");
	if (f != null)
	{
		f.WriteString(jsonBuf, false);
		delete f;
	}
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && g_bLoaded[i])
			SaveClientProfile(i);
	}
	for (int i = 1; i <= MAXPLAYERS; i++)
		delete g_hUnlocks[i];
	delete g_hSteamGroupMembers;
	delete g_hHoverHud;
	delete g_hDB;
}

void ResetClientState(int client)
{
	g_bLoaded[client] = false;
	g_iCredits[client] = 0;
	g_iXP[client] = 0;
	g_iLevel[client] = 1;
	g_iPlaytimeMins[client] = 0;
	g_iLastDaily[client] = 0;
	strcopy(g_sTitle[client], sizeof(g_sTitle[]), "Newcomer");
	g_sQuote[client][0] = '\0';
	g_bInSteamGroup[client] = false;
	g_bGroupTagEnabled[client] = true;
	g_bHoverHudEnabled[client] = true;
	delete g_hUnlocks[client];
	g_hUnlocks[client] = new StringMap();
	g_fLastBuildReward[client] = 0.0;
	g_bHasPosSample[client] = false;
	for (int j = 0; j < 3; j++)
	{
		g_fLastOrigin[client][j] = 0.0;
		g_fLastAngles[client][j] = 0.0;
	}
	for (int j = 0; j <= MAXPLAYERS; j++)
		g_fLastKillVictim[client][j] = 0.0;
}

public void OnClientPutInServer(int client)
{
	ResetClientState(client);
	if (client > 0 && client <= MaxClients && !IsFakeClient(client))
		ExportServerStatusJson();
}

public void OnClientPostAdminCheck(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	LoadClientProfile(client);
	CheckClientSteamGroup(client);
}

public void OnClientDisconnect(int client)
{
	if (client > 0 && client <= MaxClients && !IsFakeClient(client) && g_bLoaded[client])
		SaveClientProfile(client);
	ResetClientState(client);
	if (client > 0 && client <= MaxClients && !IsFakeClient(client))
		RequestFrame(Frame_RefreshServerStatus);
}

public void Frame_RefreshServerStatus()
{
	ExportServerStatusJson();
}

// =========================================================================
// SteamWorks Group Check (XML Member List + Legacy API Fallback)
// =========================================================================

void FetchSteamGroupMembers(bool force)
{
	if (g_bGroupFetchInFlight || g_cvSteamGroupUrl == null)
		return;

	char slug[64];
	g_cvSteamGroupUrl.GetString(slug, sizeof(slug));
	TrimString(slug);
	if (slug[0] == '\0')
		return;

	float now = GetEngineTime();
	float minInterval = force ? 30.0 : 600.0;
	if (g_fLastGroupFetch > 0.0 && (now - g_fLastGroupFetch) < minInterval)
		return;

	#if defined _SteamWorks_Included
	if (GetFeatureStatus(FeatureType_Native, "SteamWorks_CreateHTTPRequest") != FeatureStatus_Available)
		return;

	char url[192];
	FormatEx(url, sizeof(url), "https://steamcommunity.com/groups/%s/memberslistxml/?xml=1", slug);

	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodGET, url);
	if (req == null)
		return;

	g_bGroupFetchInFlight = true;
	g_fLastGroupFetch = now;
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 10);
	SteamWorks_SetHTTPCallbacks(req, HTTP_OnSteamGroupMembers);
	if (!SteamWorks_SendHTTPRequest(req))
	{
		delete req;
		g_bGroupFetchInFlight = false;
	}
	#endif
}

#if defined _SteamWorks_Included
public void HTTP_OnSteamGroupMembers(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode)
{
	g_bGroupFetchInFlight = false;

	if (bFailure || !bRequestSuccessful || eStatusCode != k_EHTTPStatusCode200OK)
	{
		LogError("[ForgeEconomy] Steam Group XML fetch failed (failure=%d, ok=%d, HTTP %d).",
			bFailure ? 1 : 0, bRequestSuccessful ? 1 : 0, view_as<int>(eStatusCode));
		delete hRequest;
		return;
	}

	int bodySize = 0;
	SteamWorks_GetHTTPResponseBodySize(hRequest, bodySize);
	if (bodySize <= 0 || bodySize > 524288)
	{
		LogError("[ForgeEconomy] Steam Group XML invalid bodySize=%d.", bodySize);
		delete hRequest;
		return;
	}

	char[] body = new char[bodySize + 1];
	SteamWorks_GetHTTPResponseBodyData(hRequest, body, bodySize);
	body[bodySize] = '\0';
	delete hRequest;

	if (g_hSteamGroupMembers == null)
		g_hSteamGroupMembers = new StringMap();

	int membersStart = StrContains(body, "<members>", false);
	if (membersStart == -1)
	{
		LogError("[ForgeEconomy] Steam Group XML response missing <members> block (size=%d).", bodySize);
		return;
	}

	g_hSteamGroupMembers.Clear();

	int pos = membersStart;
	int parsedCount = 0;
	char steam64[32];
	while (pos < bodySize)
	{
		int openRel = StrContains(body[pos], "<steamID64>", false);
		if (openRel == -1)
			break;

		int valStart = pos + openRel + 11; // strlen("<steamID64>")
		int closeRel = StrContains(body[valStart], "</steamID64>", false);
		if (closeRel == -1)
			break;

		if (closeRel > 0 && closeRel < sizeof(steam64))
		{
			strcopy(steam64, closeRel + 1, body[valStart]);
			TrimString(steam64);
			if (steam64[0] != '\0')
			{
				g_hSteamGroupMembers.SetValue(steam64, 1);
				parsedCount++;
			}
		}
		pos = valStart + closeRel + 12; // strlen("</steamID64>")
	}

	LogMessage("[ForgeEconomy] Synced %d Steam Group members.", parsedCount);

	// Immediately update all connected players against the fresh member list
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i))
		{
			if (GetClientAuthId(i, AuthId_SteamID64, steam64, sizeof(steam64)))
			{
				int dummy;
				if (g_hSteamGroupMembers.GetValue(steam64, dummy))
					g_bInSteamGroup[i] = true;
			}
		}
	}
}
#endif

void CheckClientSteamGroup(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	// 1. Instant O(1) lookup against cached Steam Group XML member list
	char steam64[32];
	if (g_hSteamGroupMembers != null && IsClientAuthorized(client)
		&& GetClientAuthId(client, AuthId_SteamID64, steam64, sizeof(steam64)))
	{
		int dummy;
		if (g_hSteamGroupMembers.GetValue(steam64, dummy))
		{
			g_bInSteamGroup[client] = true;
			return;
		}
	}

	// Ensure XML list is fetched / refreshed if stale
	FetchSteamGroupMembers(false);

	// 2. Fallback to legacy SteamWorks GameServer API
	int groupId = (g_cvSteamGroupId != null) ? g_cvSteamGroupId.IntValue : 0;
	if (groupId <= 0)
		return;

	#if defined _SteamWorks_Included
	if (GetFeatureStatus(FeatureType_Native, "SteamWorks_GetUserGroupStatus") == FeatureStatus_Available)
	{
		SteamWorks_GetUserGroupStatus(client, groupId);
	}
	#endif
}

#if defined _SteamWorks_Included
public int SteamWorks_OnClientGroupStatus(int authid, int groupAccountID, bool isMember, bool isOfficer)
{
	int targetGroup = (g_cvSteamGroupId != null) ? g_cvSteamGroupId.IntValue : 0;
	if (targetGroup <= 0 || groupAccountID != targetGroup)
		return 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		if (GetSteamAccountID(i) == authid)
		{
			if (isMember || isOfficer)
				g_bInSteamGroup[i] = true;
			break;
		}
	}
	return 0;
}
#endif

// =========================================================================
// Progression Math, Tiers & Rewards
// =========================================================================

int GetXPRequiredForNextLevel(int level)
{
	if (level < 1) level = 1;
	return 250 + (level - 1) * 100;
}

void GetRankTierName(int level, char[] out, int maxlen)
{
	if (level >= 100)      strcopy(out, maxlen, "Forge Master");
	else if (level >= 75)  strcopy(out, maxlen, "Unusual");
	else if (level >= 50)  strcopy(out, maxlen, "Australium");
	else if (level >= 35)  strcopy(out, maxlen, "Platinum");
	else if (level >= 20)  strcopy(out, maxlen, "Gold");
	else if (level >= 10)  strcopy(out, maxlen, "Silver");
	else if (level >= 5)   strcopy(out, maxlen, "Bronze");
	else                   strcopy(out, maxlen, "Scrap");
}

void GetRankTierColor(int level, int &r, int &g, int &b)
{
	if (level >= 100)      { r = 255; g = 110; b = 30;  } // Fiery Forge Master
	else if (level >= 75)  { r = 185; g = 110; b = 255; } // Unusual Purple
	else if (level >= 50)  { r = 255; g = 215; b = 40;  } // Australium Gold
	else if (level >= 35)  { r = 90;  g = 225; b = 255; } // Platinum Cyan
	else if (level >= 20)  { r = 255; g = 195; b = 60;  } // Gold
	else if (level >= 10)  { r = 200; g = 215; b = 230; } // Silver
	else if (level >= 5)   { r = 225; g = 145; b = 75;  } // Bronze
	else                   { r = 185; g = 185; b = 185; } // Scrap
}

void AwardCreditsInternal(int client, int amount, const char[] reason = "", bool silent = false)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || amount == 0)
		return;

	g_iCredits[client] += amount;
	if (g_iCredits[client] < 0)
		g_iCredits[client] = 0;

	if (!silent && reason[0] != '\0' && amount > 0)
	{
		PrintToChat(client, "%s +\x07FFD700%d Credits\x01 (%s) — Balance: \x07FFD700%d\x01", FORGE_TAG, amount, reason, g_iCredits[client]);
	}
}

void AwardXPInternal(int client, int amount, const char[] reason = "", bool silent = false)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || amount <= 0)
		return;

	g_iXP[client] += amount;
	int oldLevel = g_iLevel[client];

	while (g_iXP[client] >= GetXPRequiredForNextLevel(g_iLevel[client]))
	{
		g_iXP[client] -= GetXPRequiredForNextLevel(g_iLevel[client]);
		g_iLevel[client]++;
	}

	if (g_iLevel[client] > oldLevel)
	{
		char tier[32];
		GetRankTierName(g_iLevel[client], tier, sizeof(tier));
		PrintToChatAll("%s \x03%N\x01 leveled up to \x07FFD700Level %d (%s)\x01!", FORGE_TAG, client, g_iLevel[client], tier);
		EmitSoundToClient(client, SOUND_LEVELUP, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.45, 100);

		// Native Valve HudNotifyCustom toast banner (0 edicts, 0 FastDL!)
		Handle hToast = StartMessageOne("HudNotifyCustom", client);
		if (hToast != null)
		{
			char toastText[128];
			FormatEx(toastText, sizeof(toastText), "LEVEL UP! You reached Level %d (%s)", g_iLevel[client], tier);
			BfWriteString(hToast, toastText);
			BfWriteString(hToast, "ico_notify_golden_wrench");
			BfWriteByte(hToast, 0);
			EndMessage();
		}

		if (oldLevel < QUOTE_UNLOCK_LEVEL && g_iLevel[client] >= QUOTE_UNLOCK_LEVEL)
		{
			PrintToChat(client, "%s You unlocked \x03Custom Profile Quotes\x01! Type \x03!quote <your message>\x01 to set yours.", FORGE_TAG);
		}

		// Notify newly unlocked titles
		for (int i = 0; i < sizeof(g_Titles); i++)
		{
			if (g_Titles[i].reqLevel > oldLevel && g_Titles[i].reqLevel <= g_iLevel[client])
			{
				PrintToChat(client, "%s New Title unlocked: \x0733CCFF%s\x01! Type \x03!titles\x01 to equip it.", FORGE_TAG, g_Titles[i].label);
			}
		}

		SaveClientProfile(client);
	}
	else if (!silent && reason[0] != '\0')
	{
		PrintToChat(client, "%s +\x0755EEFF%d XP\x01 (%s)", FORGE_TAG, amount, reason);
	}
}

// =========================================================================
// Passive & Activity Reward Hooks
// =========================================================================

public Action Timer_PlaytimeReward(Handle timer)
{
	int cpm = (g_cvCreditsPerMin != null) ? g_cvCreditsPerMin.IntValue : 10;
	int xpm = (g_cvXPPerMin != null) ? g_cvXPPerMin.IntValue : 5;
	bool hasAfkNative = (GetFeatureStatus(FeatureType_Native, "FunExtras_IsClientAFK") == FeatureStatus_Available);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !g_bLoaded[i])
			continue;

		// Skip Unassigned (0) and Spectator (1)
		int team = GetClientTeam(i);
		if (team < 2)
		{
			g_bHasPosSample[i] = false;
			continue;
		}

		// Skip players marked /afk
		if (hasAfkNative && FunExtras_IsClientAFK(i))
			continue;

		// Skip players standing completely still (no movement or camera rotation for 60s)
		if (IsPlayerAlive(i))
		{
			float origin[3], angles[3];
			GetClientAbsOrigin(i, origin);
			GetClientEyeAngles(i, angles);

			bool idle = false;
			if (g_bHasPosSample[i]
				&& GetVectorDistance(origin, g_fLastOrigin[i]) < 8.0
				&& GetVectorDistance(angles, g_fLastAngles[i]) < 1.0)
			{
				idle = true;
			}

			g_fLastOrigin[i][0] = origin[0];
			g_fLastOrigin[i][1] = origin[1];
			g_fLastOrigin[i][2] = origin[2];
			g_fLastAngles[i][0] = angles[0];
			g_fLastAngles[i][1] = angles[1];
			g_fLastAngles[i][2] = angles[2];
			g_bHasPosSample[i] = true;

			if (idle)
				continue;
		}

		g_iPlaytimeMins[i]++;
		AwardCreditsInternal(i, cpm, "", true);
		AwardXPInternal(i, xpm, "", true);

		if (g_iPlaytimeMins[i] % 3 == 0)
			SaveClientProfile(i);
	}
	return Plugin_Continue;
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));

	if (attacker <= 0 || attacker > MaxClients || victim <= 0 || victim > MaxClients)
		return;
	if (attacker == victim || !IsClientInGame(attacker) || IsFakeClient(attacker) || !IsClientInGame(victim) || IsFakeClient(victim))
		return;
	if (!g_bLoaded[attacker])
		return;

	float now = GetGameTime();
	if (now < g_fLastKillVictim[attacker][victim] + 10.0)
		return;
	g_fLastKillVictim[attacker][victim] = now;

	AwardCreditsInternal(attacker, 5, "", true);
	AwardXPInternal(attacker, 10, "", true);
}

public void Event_RoundWin(Event event, const char[] name, bool dontBroadcast)
{
	int winTeam = event.GetInt("team");
	if (winTeam < 2)
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !g_bLoaded[i])
			continue;
		if (GetClientTeam(i) == winTeam)
		{
			AwardCreditsInternal(i, 25, "Round Win", false);
			AwardXPInternal(i, 30, "", true);
		}
	}
}

public Action Listener_SandboxBuild(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client) || !g_bLoaded[client])
		return Plugin_Continue;

	float now = GetGameTime();
	if (now < g_fLastBuildReward[client] + 20.0)
		return Plugin_Continue;

	g_fLastBuildReward[client] = now;
	AwardCreditsInternal(client, 8, "", true);
	AwardXPInternal(client, 12, "", true);
	return Plugin_Continue;
}

// =========================================================================
// Target Profile Hover-Card HUD (Dimension & Spy Safe!)
// =========================================================================

public Action Timer_UpdateHoverHud(Handle timer)
{
	if (g_cvHoverEnabled == null || !g_cvHoverEnabled.BoolValue || g_hHoverHud == null)
		return Plugin_Continue;

	bool hasDim = LibraryExists("dimensions");
	float eyePos[3], targetPos[3];

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !g_bHoverHudEnabled[i])
			continue;

		int target = GetClientAimTarget(i, true);
		if (target <= 0 || target > MaxClients || target == i || !IsClientInGame(target) || !IsPlayerAlive(target))
		{
			ClearSyncHud(i, g_hHoverHud);
			continue;
		}

		// Never reveal vanished admins via the name/level sightline HUD
		if (GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available && Core_IsClientVanished(target))
		{
			ClearSyncHud(i, g_hHoverHud);
			continue;
		}

		// Never leak players across Sandbox dimensions
		#if defined _dimensions_included
		if (hasDim && !Dim_IsSameDimension(i, target))
		{
			ClearSyncHud(i, g_hHoverHud);
			continue;
		}
		#endif

		// Never give away cloaked or disguised enemy Spies
		if (GetClientTeam(i) != GetClientTeam(target))
		{
			if (TF2_IsPlayerInCondition(target, TFCond_Cloaked) || TF2_IsPlayerInCondition(target, TFCond_Disguised))
			{
				ClearSyncHud(i, g_hHoverHud);
				continue;
			}
		}

		GetClientEyePosition(i, eyePos);
		GetClientAbsOrigin(target, targetPos);
		if (GetVectorDistance(eyePos, targetPos) > 1200.0)
		{
			ClearSyncHud(i, g_hHoverHud);
			continue;
		}

		char tName[MAX_NAME_LENGTH], tier[32], hudText[256];
		GetClientName(target, tName, sizeof(tName));
		int lvl = (g_iLevel[target] > 0) ? g_iLevel[target] : 1;
		GetRankTierName(lvl, tier, sizeof(tier));

		char titlePart[48];
		if (g_sTitle[target][0] != '\0')
			FormatEx(titlePart, sizeof(titlePart), " %s", g_sTitle[target]);
		else
			titlePart[0] = '\0';

		if (g_sQuote[target][0] != '\0')
		{
			FormatEx(hudText, sizeof(hudText), "%s\nLevel %d %s%s\n\"%s\"", tName, lvl, tier, titlePart, g_sQuote[target]);
		}
		else
		{
			FormatEx(hudText, sizeof(hudText), "%s\nLevel %d %s%s", tName, lvl, tier, titlePart);
		}

		int r, g, b;
		GetRankTierColor(lvl, r, g, b);
		// fadeIn = 0.0 and holdTime = 0.50 on a 0.20s timer eliminates any HUD blinking!
		SetHudTextParams(-1.0, 0.56, 0.50, r, g, b, 235, 0, 0.0, 0.0, 0.15);
		ShowSyncHudText(i, g_hHoverHud, "%s", hudText);
	}
	return Plugin_Continue;
}

// =========================================================================
// Player & Admin Commands
// =========================================================================

public Action Command_Profile(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	int target = client;
	if (args >= 1)
	{
		char arg[64];
		GetCmdArg(1, arg, sizeof(arg));
		int found = FindTarget(client, arg, true, false);
		if (found != -1)
			target = found;
	}

	char tier[32];
	GetRankTierName(g_iLevel[target], tier, sizeof(tier));
	int reqXP = GetXPRequiredForNextLevel(g_iLevel[target]);

	Panel panel = new Panel();
	char line[128];
	FormatEx(line, sizeof(line), "The Forge Profile — %N", target);
	panel.SetTitle(line);
	panel.DrawText(" ");
	FormatEx(line, sizeof(line), "Level: %d (%s)", g_iLevel[target], tier);
	panel.DrawText(line);
	FormatEx(line, sizeof(line), "XP: %d / %d", g_iXP[target], reqXP);
	panel.DrawText(line);
	FormatEx(line, sizeof(line), "Credits: %d", g_iCredits[target]);
	panel.DrawText(line);
	FormatEx(line, sizeof(line), "Title: %s", g_sTitle[target][0] != '\0' ? g_sTitle[target] : "None");
	panel.DrawText(line);
	bool targetCanQuote = (g_iLevel[target] >= QUOTE_UNLOCK_LEVEL
		|| CheckCommandAccess(target, "sm_admin", ADMFLAG_GENERIC, true)
		|| CheckCommandAccess(target, "sm_vip", ADMFLAG_RESERVATION, true));
	if (g_sQuote[target][0] != '\0')
		FormatEx(line, sizeof(line), "Quote: \"%s\"", g_sQuote[target]);
	else if (targetCanQuote)
		strcopy(line, sizeof(line), "Quote: (none — use !quote)");
	else
		FormatEx(line, sizeof(line), "Quote: Unlocks at Level %d", QUOTE_UNLOCK_LEVEL);
	panel.DrawText(line);
	FormatEx(line, sizeof(line), "Playtime: %dh %dm", g_iPlaytimeMins[target] / 60, g_iPlaytimeMins[target] % 60);
	panel.DrawText(line);
	if (g_bInSteamGroup[target])
		FormatEx(line, sizeof(line), "Steam Group [FORGE]: Member (%s)", g_bGroupTagEnabled[target] ? "Tag ON" : "Tag OFF");
	else
		strcopy(line, sizeof(line), "Steam Group [FORGE]: Not joined (!steam)");
	panel.DrawText(line);
	panel.DrawText(" ");
	panel.DrawItem("Close");
	panel.Send(client, Handler_ProfilePanel, 25);
	delete panel;
	return Plugin_Handled;
}

public int Handler_ProfilePanel(Menu menu, MenuAction action, int param1, int param2)
{
	return 0;
}

public Action Command_Quote(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool canQuote = (g_iLevel[client] >= QUOTE_UNLOCK_LEVEL
		|| CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true)
		|| CheckCommandAccess(client, "sm_vip", ADMFLAG_RESERVATION, true));

	if (!canQuote)
	{
		PrintToChat(client, "%s Custom quotes unlock at \x07FFD700Level %d\x01 (you are Level %d).", FORGE_TAG, QUOTE_UNLOCK_LEVEL, g_iLevel[client]);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!quote <your message|clear>\x01 (max 48 chars). Current: \"%s\"", FORGE_TAG, g_sQuote[client]);
		return Plugin_Handled;
	}

	char raw[128];
	GetCmdArgString(raw, sizeof(raw));
	TrimString(raw);
	StripQuotes(raw);

	if (StrEqual(raw, "clear", false) || StrEqual(raw, "off", false) || StrEqual(raw, "none", false))
	{
		g_sQuote[client][0] = '\0';
		SaveClientProfile(client);
		PrintToChat(client, "%s Cleared your profile quote.", FORGE_TAG);
		return Plugin_Handled;
	}

	ReplaceString(raw, sizeof(raw), "\n", " ");
	ReplaceString(raw, sizeof(raw), "\r", " ");
	ReplaceString(raw, sizeof(raw), "\"", "'");
	if (strlen(raw) > 48)
		raw[48] = '\0';

	strcopy(g_sQuote[client], sizeof(g_sQuote[]), raw);
	SaveClientProfile(client);
	PrintToChat(client, "%s Profile quote set to: \x07FFD700\"%s\"\x01", FORGE_TAG, g_sQuote[client]);
	return Plugin_Handled;
}

public Action Command_Titles(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	Menu menu = new Menu(Handler_TitlesMenu);
	menu.SetTitle("The Forge — Level Titles (Your Level: %d)\nEquipped: %s", g_iLevel[client], g_sTitle[client]);

	menu.AddItem("", StrEqual(g_sTitle[client], "") ? "[X] None" : "None (Hide Title)");

	char line[64];
	if (IsForgeOwner(client))
	{
		bool devEq = StrEqual(g_sTitle[client], OWNER_DEV_TITLE, false);
		FormatEx(line, sizeof(line), "%s★ %s (Exclusive Dev)", devEq ? "[X] " : "", OWNER_DEV_TITLE);
		menu.AddItem(OWNER_DEV_TITLE, line);
	}

	for (int i = 0; i < sizeof(g_Titles); i++)
	{
		bool unlocked = (g_iLevel[client] >= g_Titles[i].reqLevel);
		bool equipped = StrEqual(g_sTitle[client], g_Titles[i].label, false);
		if (equipped)
			FormatEx(line, sizeof(line), "[X] %s (Lv %d)", g_Titles[i].label, g_Titles[i].reqLevel);
		else if (unlocked)
			FormatEx(line, sizeof(line), "%s (Lv %d)", g_Titles[i].label, g_Titles[i].reqLevel);
		else
			FormatEx(line, sizeof(line), "[Locked - Lv %d] %s", g_Titles[i].reqLevel, g_Titles[i].label);

		menu.AddItem(g_Titles[i].label, line, unlocked ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	}

	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_TitlesMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			DisplayShopMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char title[32];
	menu.GetItem(item, title, sizeof(title));
	strcopy(g_sTitle[client], sizeof(g_sTitle[]), title);
	SaveClientProfile(client);
	PrintToChat(client, "%s Equipped title: \x0733CCFF%s\x01", FORGE_TAG, title[0] != '\0' ? title : "None");
	return 0;
}

public Action Command_GroupTag(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!g_bInSteamGroup[client])
		CheckClientSteamGroup(client);

	if (!g_bInSteamGroup[client])
	{
		FetchSteamGroupMembers(true);
		PrintToChat(client, "%s Checking Steam Group membership... Join via \x03!steam\x01 to unlock the optional \x07FFAA00[FORGE]\x01 tag (try \x03!grouptag\x01 again in a few seconds if you just joined)!", FORGE_TAG);
		return Plugin_Handled;
	}

	g_bGroupTagEnabled[client] = !g_bGroupTagEnabled[client];
	SaveClientProfile(client);
	PrintToChat(client, "%s Steam Group \x07FFAA00[FORGE]\x01 tag is now \x03%s\x01.", FORGE_TAG, g_bGroupTagEnabled[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_ToggleHoverHud(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bHoverHudEnabled[client] = !g_bHoverHudEnabled[client];
	PrintToChat(client, "%s Player profile hover-cards are now \x03%s\x01.", FORGE_TAG, g_bHoverHudEnabled[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Leaderboard(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_hDB == null)
	{
		PrintToChat(client, "%s Leaderboard is unavailable right now.", FORGE_TAG);
		return Plugin_Handled;
	}

	g_hDB.Query(SQL_OnLeaderboard,
		"SELECT name, level, credits FROM forge_profiles ORDER BY level DESC, xp DESC, credits DESC LIMIT 10;",
		GetClientUserId(client));
	return Plugin_Handled;
}

public void SQL_OnLeaderboard(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	Panel panel = new Panel();
	panel.SetTitle("The Forge — Top 10 Players");
	panel.DrawText(" ");

	int rank = 0;
	char pName[48], line[96];
	while (results.FetchRow())
	{
		rank++;
		results.FetchString(0, pName, sizeof(pName));
		int lvl = results.FetchInt(1);
		int cr = results.FetchInt(2);
		FormatEx(line, sizeof(line), "#%d %s — Lv %d (%d cr)", rank, pName, lvl, cr);
		panel.DrawText(line);
	}

	if (rank == 0)
		panel.DrawText("No profiles recorded yet.");

	panel.DrawText(" ");
	panel.DrawItem("Close");
	panel.Send(client, Handler_ProfilePanel, 25);
	delete panel;
}

public Action Command_AdminGiveCredits(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: sm_givecredits <target> <amount>");
		return Plugin_Handled;
	}

	char targetArg[64], amtArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));
	int amt = StringToInt(amtArg);

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		AwardCreditsInternal(targets[i], amt, "Admin Grant", false);
		SaveClientProfile(targets[i]);
	}
	ReplyToCommand(client, "[The Forge] Granted %d Credits to %s.", amt, targetName);
	return Plugin_Handled;
}

public Action Command_AdminGiveXP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: sm_givexp <target> <amount>");
		return Plugin_Handled;
	}

	char targetArg[64], amtArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));
	int amt = StringToInt(amtArg);

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		AwardXPInternal(targets[i], amt, "Admin Grant", false);
		SaveClientProfile(targets[i]);
	}
	ReplyToCommand(client, "[The Forge] Granted %d XP to %s.", amt, targetName);
	return Plugin_Handled;
}

// =========================================================================
// SQLite Persistence
// =========================================================================

void InitDatabase()
{
	Database.Connect(SQL_OnConnect, "storage-local");
}

public void SQL_OnConnect(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("[ForgeEconomy] SQLite connect failed: %s", error);
		return;
	}

	g_hDB = db;
	g_hDB.Query(SQL_OnGeneric,
		"CREATE TABLE IF NOT EXISTS forge_profiles ("
		... "steamid TEXT PRIMARY KEY, "
		... "name TEXT DEFAULT '', "
		... "credits INTEGER DEFAULT 0, "
		... "xp INTEGER DEFAULT 0, "
		... "level INTEGER DEFAULT 1, "
		... "title TEXT DEFAULT 'Newcomer', "
		... "quote TEXT DEFAULT '', "
		... "group_tag INTEGER DEFAULT 1, "
		... "playtime_mins INTEGER DEFAULT 0, "
		... "last_daily INTEGER DEFAULT 0"
		... ");");

	g_hDB.Query(SQL_OnGeneric,
		"CREATE TABLE IF NOT EXISTS forge_unlocks ("
		... "steamid TEXT NOT NULL, "
		... "item_key TEXT NOT NULL, "
		... "PRIMARY KEY(steamid, item_key)"
		... ");");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i) && !IsFakeClient(i))
		{
			LoadClientProfile(i);
			CheckClientSteamGroup(i);
		}
	}
}

public void SQL_OnGeneric(Database db, DBResultSet results, const char[] error, any data)
{
	if (error[0] != '\0')
		LogError("[ForgeEconomy] SQL error: %s", error);
}

void LoadClientProfile(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[256];
	FormatEx(query, sizeof(query),
		"SELECT credits, xp, level, title, quote, group_tag, playtime_mins, last_daily FROM forge_profiles WHERE steamid = '%s';",
		escSteam);
	g_hDB.Query(SQL_OnLoadProfile, query, GetClientUserId(client));

	char uQuery[256];
	FormatEx(uQuery, sizeof(uQuery), "SELECT item_key FROM forge_unlocks WHERE steamid = '%s';", escSteam);
	g_hDB.Query(SQL_OnLoadUnlocks, uQuery, GetClientUserId(client));
}

public void SQL_OnLoadUnlocks(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	if (g_hUnlocks[client] == null)
		g_hUnlocks[client] = new StringMap();
	g_hUnlocks[client].Clear();

	char key[64];
	while (results.FetchRow())
	{
		results.FetchString(0, key, sizeof(key));
		g_hUnlocks[client].SetValue(key, 1);
	}
}

public void SQL_OnLoadProfile(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	g_bLoaded[client] = true;
	if (results.FetchRow())
	{
		g_iCredits[client] = results.FetchInt(0);
		g_iXP[client] = results.FetchInt(1);
		g_iLevel[client] = results.FetchInt(2);
		if (g_iLevel[client] < 1) g_iLevel[client] = 1;
		results.FetchString(3, g_sTitle[client], sizeof(g_sTitle[]));
		results.FetchString(4, g_sQuote[client], sizeof(g_sQuote[]));
		g_bGroupTagEnabled[client] = (results.FetchInt(5) != 0);
		g_iPlaytimeMins[client] = results.FetchInt(6);
		g_iLastDaily[client] = results.FetchInt(7);
	}

	// Daily first-join bonus (every 20 hours)
	int nowTs = GetTime();
	if (nowTs - g_iLastDaily[client] >= 72000)
	{
		g_iLastDaily[client] = nowTs;
		int dc = (g_cvDailyCredits != null) ? g_cvDailyCredits.IntValue : 150;
		int dx = (g_cvDailyXP != null) ? g_cvDailyXP.IntValue : 100;
		if (dc > 0) AwardCreditsInternal(client, dc, "Daily Login Bonus", false);
		if (dx > 0) AwardXPInternal(client, dx, "", true);
		SaveClientProfile(client);
	}
}

void SaveClientProfile(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client) || !g_bLoaded[client])
		return;

	char steamId[32], name[MAX_NAME_LENGTH];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	GetClientName(client, name, sizeof(name));

	char escSteam[64], escName[128], escTitle[64], escQuote[128];
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));
	g_hDB.Escape(name, escName, sizeof(escName));
	g_hDB.Escape(g_sTitle[client], escTitle, sizeof(escTitle));
	g_hDB.Escape(g_sQuote[client], escQuote, sizeof(escQuote));

	char query[768];
	FormatEx(query, sizeof(query),
		"INSERT OR REPLACE INTO forge_profiles (steamid, name, credits, xp, level, title, quote, group_tag, playtime_mins, last_daily) "
		... "VALUES ('%s', '%s', %d, %d, %d, '%s', '%s', %d, %d, %d);",
		escSteam, escName, g_iCredits[client], g_iXP[client], g_iLevel[client],
		escTitle, escQuote, g_bGroupTagEnabled[client] ? 1 : 0, g_iPlaytimeMins[client], g_iLastDaily[client]);
	g_hDB.Query(SQL_OnGeneric, query);
}

// =========================================================================
// Native Implementations
// =========================================================================

public int Native_GetCredits(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return (client > 0 && client <= MaxClients) ? g_iCredits[client] : 0;
}

public int Native_AddCredits(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int amt = GetNativeCell(2);
	char reason[64];
	GetNativeString(3, reason, sizeof(reason));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !g_bLoaded[client])
		return false;
	AwardCreditsInternal(client, amt, reason, (reason[0] == '\0'));
	SaveClientProfile(client);
	return true;
}

public int Native_SpendCredits(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int amt = GetNativeCell(2);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !g_bLoaded[client] || amt < 0 || g_iCredits[client] < amt)
		return false;
	g_iCredits[client] -= amt;
	SaveClientProfile(client);
	return true;
}

public int Native_GetXP(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return (client > 0 && client <= MaxClients) ? g_iXP[client] : 0;
}

public int Native_AddXP(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int amt = GetNativeCell(2);
	char reason[64];
	GetNativeString(3, reason, sizeof(reason));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !g_bLoaded[client])
		return false;
	AwardXPInternal(client, amt, reason, (reason[0] == '\0'));
	SaveClientProfile(client);
	return true;
}

public int Native_GetLevel(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return (client > 0 && client <= MaxClients && g_iLevel[client] > 0) ? g_iLevel[client] : 1;
}

public int Native_HasSteamGroup(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return (client > 0 && client <= MaxClients && g_bInSteamGroup[client]);
}

public int Native_IsGroupTagEnabled(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	return (client > 0 && client <= MaxClients && g_bInSteamGroup[client] && g_bGroupTagEnabled[client]);
}

public int Native_GetTitle(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int maxlen = GetNativeCell(3);
	if (client > 0 && client <= MaxClients)
		SetNativeString(2, g_sTitle[client], maxlen);
	else
		SetNativeString(2, "", maxlen);
	return 1;
}

// =========================================================================
// Shared Cosmetic Unlock Store & Unified !shop Menu
// =========================================================================

bool ClientHasUnlockInternal(int client, const char[] itemKey)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;

	if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		return true;

	int dummy;
	return (g_hUnlocks[client] != null && g_hUnlocks[client].GetValue(itemKey, dummy));
}

int GetEffectiveCosmeticPrice(int client, int basePrice)
{
	if (basePrice <= 0)
		return 0;
	// Cosmetic-only VIP perk: 20% credit discount in !shop
	if (CheckCommandAccess(client, "sm_vip", ADMFLAG_RESERVATION, true))
		return RoundToFloor(float(basePrice) * 0.8);
	return basePrice;
}

bool ClientBuyUnlockInternal(int client, const char[] itemKey, int baseCost, const char[] displayName)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return false;

	if (ClientHasUnlockInternal(client, itemKey))
		return true;

	int cost = GetEffectiveCosmeticPrice(client, baseCost);
	if (g_iCredits[client] < cost)
	{
		PrintToChat(client, "%s Not enough Credits for \x03%s\x01! Need \x07FFD700%d\x01 (you have \x07FFD700%d\x01).",
			FORGE_TAG, displayName, cost, g_iCredits[client]);
		return false;
	}

	g_iCredits[client] -= cost;
	if (g_hUnlocks[client] == null)
		g_hUnlocks[client] = new StringMap();
	g_hUnlocks[client].SetValue(itemKey, 1);

	SaveClientProfile(client);
	if (g_hDB != null && IsClientAuthorized(client))
	{
		char steamId[32], escSteam[64], escKey[128], query[256];
		if (GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		{
			g_hDB.Escape(steamId, escSteam, sizeof(escSteam));
			g_hDB.Escape(itemKey, escKey, sizeof(escKey));
			FormatEx(query, sizeof(query), "INSERT OR IGNORE INTO forge_unlocks (steamid, item_key) VALUES ('%s', '%s');", escSteam, escKey);
			g_hDB.Query(SQL_OnGeneric, query);
		}
	}

	EmitSoundToClient(client, SOUND_LEVELUP, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.55, 115);
	PrintToChat(client, "%s Purchased \x0733CCFF%s\x01 for \x07FFD700%d Credits\x01! (Balance: \x07FFD700%d\x01)",
		FORGE_TAG, displayName, cost, g_iCredits[client]);
	return true;
}

public int Native_HasUnlock(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	char itemKey[64];
	GetNativeString(2, itemKey, sizeof(itemKey));
	return ClientHasUnlockInternal(client, itemKey);
}

public int Native_BuyUnlock(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	char itemKey[64], displayName[64];
	GetNativeString(2, itemKey, sizeof(itemKey));
	int cost = GetNativeCell(3);
	GetNativeString(4, displayName, sizeof(displayName));
	return ClientBuyUnlockInternal(client, itemKey, cost, displayName);
}

public Action Command_ShopMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayShopMainMenu(client);
	return Plugin_Handled;
}

void DisplayShopMainMenu(int client)
{
	Menu menu = new Menu(Handler_ShopMain);
	menu.SetTitle("The Forge Cosmetic Shop (!shop)\nYour Credits: %d | Level: %d\n ", g_iCredits[client], g_iLevel[client]);

	menu.AddItem("pets",       "Pet Companions (!pet)");
	menu.AddItem("trails",     "Premium Player Trails (!trail)");
	menu.AddItem("footprints", "Halloween Footprints (!footprints)");
	menu.AddItem("killeffect", "Ragdoll Kill Effects (!killeffect)");
	menu.AddItem("titles",     "Exclusive Shop Titles");
	menu.AddItem("free_titles","Free Level-Unlocked Titles (!titles)");

	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.Display(client, 45);
}

public int Handler_ShopMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			FakeClientCommand(client, "sm_hub");
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "pets"))
		FakeClientCommand(client, "sm_pet shop");
	else if (StrEqual(info, "trails"))
		FakeClientCommand(client, "sm_trail shop");
	else if (StrEqual(info, "footprints"))
		FakeClientCommand(client, "sm_footprints shop");
	else if (StrEqual(info, "killeffect"))
		FakeClientCommand(client, "sm_killeffect shop");
	else if (StrEqual(info, "titles"))
		DisplayShopTitlesMenu(client);
	else if (StrEqual(info, "free_titles"))
		Command_Titles(client, 0);

	return 0;
}

void DisplayShopTitlesMenu(int client)
{
	Menu menu = new Menu(Handler_ShopTitles);
	menu.SetTitle("Exclusive Shop Titles\nYour Credits: %d\n ", g_iCredits[client]);

	char line[96];
	for (int i = 0; i < sizeof(g_ShopTitles); i++)
	{
		bool owned = ClientHasUnlockInternal(client, g_ShopTitles[i].key);
		bool equipped = StrEqual(g_sTitle[client], g_ShopTitles[i].label, false);
		int price = GetEffectiveCosmeticPrice(client, g_ShopTitles[i].price);
		if (equipped)
			FormatEx(line, sizeof(line), "[X] %s (Equipped)", g_ShopTitles[i].label);
		else if (owned)
			FormatEx(line, sizeof(line), "%s (Owned — Equip)", g_ShopTitles[i].label);
		else
			FormatEx(line, sizeof(line), "[Buy - %d cr] %s", price, g_ShopTitles[i].label);

		char idxStr[8];
		IntToString(i, idxStr, sizeof(idxStr));
		menu.AddItem(idxStr, line);
	}

	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.Display(client, 45);
}

public int Handler_ShopTitles(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			DisplayShopMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char idxStr[8];
	menu.GetItem(item, idxStr, sizeof(idxStr));
	int idx = StringToInt(idxStr);
	if (idx < 0 || idx >= sizeof(g_ShopTitles))
		return 0;

	if (!ClientHasUnlockInternal(client, g_ShopTitles[idx].key))
	{
		if (!ClientBuyUnlockInternal(client, g_ShopTitles[idx].key, g_ShopTitles[idx].price, g_ShopTitles[idx].label))
		{
			DisplayShopTitlesMenu(client);
			return 0;
		}
	}

	strcopy(g_sTitle[client], sizeof(g_sTitle[]), g_ShopTitles[idx].label);
	SaveClientProfile(client);
	PrintToChat(client, "%s Equipped Shop Title: \x0733CCFF%s\x01!", FORGE_TAG, g_ShopTitles[idx].label);
	DisplayShopTitlesMenu(client);
	return 0;
}
