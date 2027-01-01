#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <tf2_stocks>
#include <server_styles>

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#tryinclude <ccprocessor>
#tryinclude <tf2attributes>
#tryinclude <dimensions>
#tryinclude <forge_economy>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "0.4.4"
#define TAGS_PREFIX "\x04[Styles]\x01"

enum StyleTargetKind
{
	TargetKind_Name = 0,
	TargetKind_Chat = 1,
	TargetKind_Tag  = 2
};

enum TagDisplayMode
{
	TagMode_RoleOnly   = 0,
	TagMode_CustomOnly = 1,
	TagMode_Both       = 2,
	TagMode_Off        = 3
};

bool g_bHasServerCore = false;
bool g_bHasCCP = false;
bool g_bAdminChecked[MAXPLAYERS + 1];

StylePreset g_NameStyle[MAXPLAYERS + 1];
StylePreset g_ChatStyle[MAXPLAYERS + 1];
bool g_bShowRoleTag[MAXPLAYERS + 1];
bool g_bShowVipTag[MAXPLAYERS + 1];

char g_sCustomTag[MAXPLAYERS + 1][24];
char g_sCustomTagHex[MAXPLAYERS + 1][STYLES_HEX_LEN];
TagDisplayMode g_iTagDisplayMode[MAXPLAYERS + 1];

Cookie g_hCookieNameMode;
Cookie g_hCookieNameHexA;
Cookie g_hCookieNameHexB;
Cookie g_hCookieChatMode;
Cookie g_hCookieChatHexA;
Cookie g_hCookieChatHexB;
Cookie g_hCookieRoleTag;
Cookie g_hCookieVipTag;
Cookie g_hCookieCustomTag;
Cookie g_hCookieCustomTagHex;
Cookie g_hCookieTagMode;
Cookie g_hCookieFootprint;
Cookie g_hCookieTrail;

int g_iFootprintId[MAXPLAYERS + 1];
int g_iTrailId[MAXPLAYERS + 1];
int g_iTrailEntRef[MAXPLAYERS + 1] = { INVALID_ENT_REFERENCE, ... };

enum struct FootprintOption
{
	int id;
	char label[32];
}

static FootprintOption g_Footprints[] =
{
	{ 0,        "Off (Default)" },
	{ 1,        "Team Spirit" },
	{ 2,        "Headless Horseshoes" },
	{ 13595446, "Rotten Orange" },
	{ 3100495,  "Corpse Gray" },
	{ 5322826,  "Violent Violet" },
	{ 8208497,  "Bruised Purple" },
	{ 8421376,  "Gangreen (Green)" }
};

enum struct TrailOption
{
	char label[24];
	int rgba[4];
}

static TrailOption g_Trails[] =
{
	{ "Off (Default)", { 0,   0,   0,   0   } },
	{ "Team Color",    { 0,   0,   0,   200 } },
	{ "White",         { 255, 255, 255, 200 } },
	{ "Red",           { 255, 60,  60,  210 } },
	{ "Gold",          { 255, 215, 0,   210 } },
	{ "Lime",          { 50,  205, 50,  210 } },
	{ "Cyan",          { 0,   191, 255, 210 } },
	{ "Royal Blue",    { 65,  105, 225, 210 } },
	{ "Violet",        { 138, 43,  226, 210 } },
	{ "Hot Pink",      { 255, 105, 180, 210 } }
};

static const char g_sBlockedTagWords[][] =
{
	"admin",
	"administrator",
	"owner",
	"co-owner",
	"coowner",
	"staff",
	"mod",
	"moderator",
	"dev",
	"developer",
	"valve",
	"console",
	"server",
	"system",
	"root",
	"vip",
	"donor",
	"founder",
	"manager",
	"helper",
	"support"
};

public Plugin myinfo =
{
	name = "TF2 Server Styles & Tag Menu",
	author = "Dylan & Assistant",
	description = "100-color family-grouped hex menu, VIP+ personal tags, staff policy, impersonation filter, and ccprocessor integration",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	#if defined _server_core_included
	MarkNativeAsOptional("Core_GetActiveMode");
	#endif

	#if defined _ccprocessor_included
	MarkNativeAsOptional("cc_get_APIKey");
	MarkNativeAsOptional("cc_is_APIEqual");
	MarkNativeAsOptional("cc_drop_palette");
	MarkNativeAsOptional("ccp_replaceColors");
	MarkNativeAsOptional("ccp_SkipColors");
	MarkNativeAsOptional("ccp_ChangeMode");
	MarkNativeAsOptional("ccp_GetMessageID");
	MarkNativeAsOptional("ccp_Translate");
	MarkNativeAsOptional("ccp_StartNewMessage");
	MarkNativeAsOptional("ccp_RebuildMessage");
	MarkNativeAsOptional("ccp_RenderEngineCtx");
	MarkNativeAsOptional("ccp_EndMessage");
	MarkNativeAsOptional("ccp_EngineMsgRequest");
	#endif

	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_servertags_version", PLUGIN_VERSION, "TF2 Server Styles & Tag Menu version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	g_hCookieNameMode     = RegClientCookie("st_name_mode", "Player name style mode", CookieAccess_Protected);
	g_hCookieNameHexA     = RegClientCookie("st_name_hexa", "Player name primary hex", CookieAccess_Protected);
	g_hCookieNameHexB     = RegClientCookie("st_name_hexb", "Player name secondary hex", CookieAccess_Protected);
	g_hCookieChatMode     = RegClientCookie("st_chat_mode", "Player chat style mode", CookieAccess_Protected);
	g_hCookieChatHexA     = RegClientCookie("st_chat_hexa", "Player chat primary hex", CookieAccess_Protected);
	g_hCookieChatHexB     = RegClientCookie("st_chat_hexb", "Player chat secondary hex", CookieAccess_Protected);
	g_hCookieRoleTag      = RegClientCookie("st_show_roletag", "Show gamemode/team/role tag", CookieAccess_Protected);
	g_hCookieVipTag       = RegClientCookie("st_show_viptag", "Show VIP/staff tag", CookieAccess_Protected);
	g_hCookieCustomTag    = RegClientCookie("st_custom_tag", "Player custom chat tag", CookieAccess_Protected);
	g_hCookieCustomTagHex = RegClientCookie("st_custom_tag_hex", "Player custom chat tag hex", CookieAccess_Protected);
	g_hCookieTagMode      = RegClientCookie("st_tag_mode", "Tag display mode", CookieAccess_Protected);
	g_hCookieFootprint    = RegClientCookie("st_footprint_id", "Player Halloween footprint ID", CookieAccess_Protected);
	g_hCookieTrail        = RegClientCookie("st_trail_id", "Player beam trail preset", CookieAccess_Protected);

	// Main Style Menu (US + UK + intuitive aliases)
	RegConsoleCmd("sm_style", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_styles", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_stylemenu", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_stylesmenu", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_color", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_colors", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_colour", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_colours", Command_MainStyleMenu, "Open the name/chat style and tag menu");

	// Name Color Menu
	RegConsoleCmd("sm_namecolor", Command_NameColorMenu, "Open the name color picker");
	RegConsoleCmd("sm_namecolour", Command_NameColorMenu, "Open the name color picker");
	RegConsoleCmd("sm_namecolors", Command_NameColorMenu, "Open the name color picker");
	RegConsoleCmd("sm_namecolours", Command_NameColorMenu, "Open the name color picker");

	// Chat Text Color Menu
	RegConsoleCmd("sm_chatcolor", Command_ChatColorMenu, "Open the chat text color picker");
	RegConsoleCmd("sm_chatcolour", Command_ChatColorMenu, "Open the chat text color picker");
	RegConsoleCmd("sm_chatcolors", Command_ChatColorMenu, "Open the chat text color picker");
	RegConsoleCmd("sm_chatcolours", Command_ChatColorMenu, "Open the chat text color picker");
	RegConsoleCmd("sm_textcolor", Command_ChatColorMenu, "Open the chat text color picker");
	RegConsoleCmd("sm_textcolour", Command_ChatColorMenu, "Open the chat text color picker");

	// Personal Tag & Tag Color Commands (VIP+ gated inside handlers for friendly feedback)
	RegConsoleCmd("sm_tag", Command_SetCustomTag, "Set your personal chat tag (VIP+ only)");
	RegConsoleCmd("sm_tags", Command_TagMenu, "Open the personal tag & staff policy menu");
	RegConsoleCmd("sm_tagmenu", Command_TagMenu, "Open the personal tag & staff policy menu");
	RegConsoleCmd("sm_customtag", Command_SetCustomTag, "Set your personal chat tag (VIP+ only)");
	RegConsoleCmd("sm_tagcolor", Command_TagColorMenu, "Open the personal tag color picker (VIP+ only)");
	RegConsoleCmd("sm_tagcolour", Command_TagColorMenu, "Open the personal tag color picker (VIP+ only)");
	RegConsoleCmd("sm_tagcolors", Command_TagColorMenu, "Open the personal tag color picker (VIP+ only)");
	RegConsoleCmd("sm_tagcolours", Command_TagColorMenu, "Open the personal tag color picker (VIP+ only)");

	// Swatch preview command
	RegConsoleCmd("sm_swatches", Command_ShowSwatches, "Print sample color swatches in chat");
	RegConsoleCmd("sm_swatch", Command_ShowSwatches, "Print sample color swatches in chat");
	RegConsoleCmd("sm_palette", Command_ShowSwatches, "Print sample color swatches in chat");

	// Footprints & Trails
	RegConsoleCmd("sm_footprints", Command_FootprintsMenu, "Open the Halloween footprints picker");
	RegConsoleCmd("sm_footprint", Command_FootprintsMenu, "Open the Halloween footprints picker");
	RegConsoleCmd("sm_trail", Command_TrailsMenu, "Open the player trail picker");
	RegConsoleCmd("sm_trails", Command_TrailsMenu, "Open the player trail picker");

	HookEvent("player_spawn", Event_StylePlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_StylePlayerDeath, EventHookMode_Post);
	HookEvent("post_inventory_application", Event_StylePlayerSpawn, EventHookMode_Post);

	#if defined _server_core_included
	g_bHasServerCore = LibraryExists("server_core");
	#endif

	#if defined _ccprocessor_included
	g_bHasCCP = LibraryExists("ccprocessor");
	#endif

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientDefaults(i);
		if (IsClientInGame(i) && AreClientCookiesCached(i))
		{
			LoadClientStyleCookies(i);
		}
	}
}

public void OnAllPluginsLoaded()
{
	#if defined _ccprocessor_included
	g_bHasCCP = LibraryExists("ccprocessor");
	if (g_bHasCCP && GetFeatureStatus(FeatureType_Native, "cc_is_APIEqual") == FeatureStatus_Available)
	{
		if (!cc_is_APIEqual(API_KEY))
		{
			LogError("[server_tags] ccprocessor API_KEY mismatch (expected %d).", API_KEY);
		}
	}
	#endif
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "server_core", false))
	{
		g_bHasServerCore = true;
	}
	else if (StrEqual(name, "ccprocessor", false))
	{
		g_bHasCCP = true;
	}
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "server_core", false))
	{
		g_bHasServerCore = false;
	}
	else if (StrEqual(name, "ccprocessor", false))
	{
		g_bHasCCP = false;
	}
}

public void OnClientPutInServer(int client)
{
	ResetClientDefaults(client);
	if (AreClientCookiesCached(client))
	{
		LoadClientStyleCookies(client);
	}
}

public void OnClientCookiesCached(int client)
{
	if (IsClientInGame(client))
	{
		LoadClientStyleCookies(client);
	}
}

public void OnClientPostAdminCheck(int client)
{
	g_bAdminChecked[client] = true;
	if (IsClientInGame(client) && AreClientCookiesCached(client))
	{
		LoadClientStyleCookies(client);
	}
}

public void OnClientDisconnect(int client)
{
	DestroyClientTrail(client);
	ResetClientDefaults(client);
}

void ResetClientDefaults(int client)
{
	g_bAdminChecked[client] = false;
	strcopy(g_NameStyle[client].name, sizeof(g_NameStyle[].name), "Default");
	g_NameStyle[client].mode = StyleMode_Default;
	strcopy(g_NameStyle[client].hexA, sizeof(g_NameStyle[].hexA), "FFFFFF");
	strcopy(g_NameStyle[client].hexB, sizeof(g_NameStyle[].hexB), "FFFFFF");

	strcopy(g_ChatStyle[client].name, sizeof(g_ChatStyle[].name), "Default");
	g_ChatStyle[client].mode = StyleMode_Default;
	strcopy(g_ChatStyle[client].hexA, sizeof(g_ChatStyle[].hexA), "FFFFFF");
	strcopy(g_ChatStyle[client].hexB, sizeof(g_ChatStyle[].hexB), "FFFFFF");

	g_bShowRoleTag[client] = true;
	g_bShowVipTag[client] = true;

	g_sCustomTag[client][0] = '\0';
	strcopy(g_sCustomTagHex[client], sizeof(g_sCustomTagHex[]), "FFD700");
	g_iTagDisplayMode[client] = TagMode_RoleOnly;
	g_iFootprintId[client] = 0;
	g_iTrailId[client] = 0;
}

public void OnMapStart()
{
	PrecacheModel("materials/sprites/laserbeam.vmt", true);
}

StyleMode NormalizeSupportedMode(StyleMode rawMode)
{
	if (rawMode == StyleMode_SolidHex)
	{
		return StyleMode_SolidHex;
	}
	return StyleMode_Default;
}

bool IsStaffClient(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;

	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;

	return (GetAdminFlag(admin, Admin_Root) || GetAdminFlag(admin, Admin_Ban));
}

bool CanUseCustomTag(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;

	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;

	return (GetAdminFlag(admin, Admin_Root)
		|| GetAdminFlag(admin, Admin_Ban)
		|| GetAdminFlag(admin, Admin_Reservation)
		|| GetAdminFlag(admin, Admin_Custom1));
}

bool IsTagImpersonation(const char[] tag, int client)
{
	if (IsStaffClient(client))
		return false;

	char lower[32];
	strcopy(lower, sizeof(lower), tag);
	for (int i = 0; lower[i] != '\0'; i++)
	{
		lower[i] = CharToLower(lower[i]);
	}

	for (int i = 0; i < sizeof(g_sBlockedTagWords); i++)
	{
		if (StrContains(lower, g_sBlockedTagWords[i], false) != -1)
		{
			return true;
		}
	}
	return false;
}

void LoadClientStyleCookies(int client)
{
	if (!IsClientInGame(client) || IsFakeClient(client))
		return;

	char buf[32];

	GetClientCookie(client, g_hCookieNameMode, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		g_NameStyle[client].mode = NormalizeSupportedMode(view_as<StyleMode>(StringToInt(buf)));
		GetClientCookie(client, g_hCookieNameHexA, g_NameStyle[client].hexA, sizeof(g_NameStyle[].hexA));
		Style_SanitizeHex(g_NameStyle[client].hexA, g_NameStyle[client].hexA, sizeof(g_NameStyle[].hexA), "FFFFFF");
		strcopy(g_NameStyle[client].hexB, sizeof(g_NameStyle[].hexB), g_NameStyle[client].hexA);
		FormatPresetLabel(g_NameStyle[client]);
	}

	GetClientCookie(client, g_hCookieChatMode, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		g_ChatStyle[client].mode = NormalizeSupportedMode(view_as<StyleMode>(StringToInt(buf)));
		GetClientCookie(client, g_hCookieChatHexA, g_ChatStyle[client].hexA, sizeof(g_ChatStyle[].hexA));
		Style_SanitizeHex(g_ChatStyle[client].hexA, g_ChatStyle[client].hexA, sizeof(g_ChatStyle[].hexA), "FFFFFF");
		strcopy(g_ChatStyle[client].hexB, sizeof(g_ChatStyle[].hexB), g_ChatStyle[client].hexA);
		FormatPresetLabel(g_ChatStyle[client]);
	}

	GetClientCookie(client, g_hCookieRoleTag, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		g_bShowRoleTag[client] = (StringToInt(buf) != 0);
	}

	GetClientCookie(client, g_hCookieVipTag, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		g_bShowVipTag[client] = (StringToInt(buf) != 0);
	}

	GetClientCookie(client, g_hCookieCustomTag, g_sCustomTag[client], sizeof(g_sCustomTag[]));
	if (g_sCustomTag[client][0] != '\0' && g_bAdminChecked[client] && (!CanUseCustomTag(client) || IsTagImpersonation(g_sCustomTag[client], client)))
	{
		g_sCustomTag[client][0] = '\0';
	}

	GetClientCookie(client, g_hCookieCustomTagHex, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		Style_SanitizeHex(buf, g_sCustomTagHex[client], sizeof(g_sCustomTagHex[]), "FFD700");
	}

	GetClientCookie(client, g_hCookieTagMode, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		int rawMode = StringToInt(buf);
		if (rawMode >= 0 && rawMode <= 3)
		{
			g_iTagDisplayMode[client] = view_as<TagDisplayMode>(rawMode);
		}
	}

	if (g_bAdminChecked[client] && !CanUseCustomTag(client) && (g_iTagDisplayMode[client] == TagMode_CustomOnly || g_iTagDisplayMode[client] == TagMode_Both))
	{
		g_iTagDisplayMode[client] = TagMode_RoleOnly;
	}

	g_hCookieFootprint.Get(client, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		g_iFootprintId[client] = StringToInt(buf);
	}

	g_hCookieTrail.Get(client, buf, sizeof(buf));
	if (buf[0] != '\0')
	{
		int tid = StringToInt(buf);
		if (tid >= 0 && tid < sizeof(g_Trails))
			g_iTrailId[client] = tid;
	}

	ApplyClientFootprint(client);
	ApplyClientTrail(client);
}

void SaveClientStyleCookies(int client)
{
	if (!IsClientInGame(client) || IsFakeClient(client) || !AreClientCookiesCached(client))
		return;

	char intBuf[8];
	IntToString(view_as<int>(NormalizeSupportedMode(g_NameStyle[client].mode)), intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieNameMode, intBuf);
	SetClientCookie(client, g_hCookieNameHexA, g_NameStyle[client].hexA);
	SetClientCookie(client, g_hCookieNameHexB, g_NameStyle[client].hexA);

	IntToString(view_as<int>(NormalizeSupportedMode(g_ChatStyle[client].mode)), intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieChatMode, intBuf);
	SetClientCookie(client, g_hCookieChatHexA, g_ChatStyle[client].hexA);
	SetClientCookie(client, g_hCookieChatHexB, g_ChatStyle[client].hexA);

	IntToString(g_bShowRoleTag[client] ? 1 : 0, intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieRoleTag, intBuf);

	IntToString(g_bShowVipTag[client] ? 1 : 0, intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieVipTag, intBuf);

	SetClientCookie(client, g_hCookieCustomTag, g_sCustomTag[client]);
	SetClientCookie(client, g_hCookieCustomTagHex, g_sCustomTagHex[client]);
	IntToString(view_as<int>(g_iTagDisplayMode[client]), intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieTagMode, intBuf);

	IntToString(g_iFootprintId[client], intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieFootprint, intBuf);

	IntToString(g_iTrailId[client], intBuf, sizeof(intBuf));
	SetClientCookie(client, g_hCookieTrail, intBuf);
}

void FormatPresetLabel(StylePreset preset)
{
	if (NormalizeSupportedMode(preset.mode) == StyleMode_SolidHex)
	{
		FormatEx(preset.name, sizeof(preset.name), "Hex #%s", preset.hexA);
	}
	else
	{
		strcopy(preset.name, sizeof(preset.name), "Default");
	}
}

public Action Command_MainStyleMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayMainMenu(client);
	return Plugin_Handled;
}

public Action Command_NameColorMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayFamilyMenu(client, TargetKind_Name);
	return Plugin_Handled;
}

public Action Command_ChatColorMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayFamilyMenu(client, TargetKind_Chat);
	return Plugin_Handled;
}

public Action Command_TagColorMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!CanUseCustomTag(client))
	{
		PrintToChat(client, "%s Personal tag colors are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	DisplayFamilyMenu(client, TargetKind_Tag);
	return Plugin_Handled;
}

public Action Command_TagMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayTagMenu(client);
	return Plugin_Handled;
}

public Action Command_ShowSwatches(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	PrintToChat(client, "%s \x07FF3B30Red \x07FF7F50Coral \x07FFA500Orange \x07FFD700Gold \x0732CD32Lime \x0700FA9AMint \x0700BFFFDeepSky", TAGS_PREFIX);
	PrintToChat(client, "%s \x074169E1Royal \x078A2BE2Violet \x07FF69B4HotPink \x07E0E0E0Silver \x07808080Slate \x07FFFFFFWhite", TAGS_PREFIX);
	return Plugin_Handled;
}

public Action Command_SetCustomTag(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!CanUseCustomTag(client))
	{
		PrintToChat(client, "%s Personal tags are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!tag <text|clear>\x01 (max 16 chars) or open \x03!tagmenu\x01.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	char input[64];
	GetCmdArgString(input, sizeof(input));
	StripQuotes(input);
	TrimString(input);

	if (StrEqual(input, "clear", false) || StrEqual(input, "off", false) || StrEqual(input, "none", false))
	{
		g_sCustomTag[client][0] = '\0';
		g_iTagDisplayMode[client] = TagMode_RoleOnly;
		SaveClientStyleCookies(client);
		PrintToChat(client, "%s Cleared personal tag; reverted to role/staff tag.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	// Strip raw control bytes and bracket/brace characters to prevent injection/spoofing
	char clean[24];
	int j = 0;
	for (int i = 0; input[i] != '\0' && j < sizeof(clean) - 1; i++)
	{
		int c = view_as<int>(input[i]);
		if (c >= 0x20 && c != 0x7F && input[i] != '{' && input[i] != '}' && input[i] != '[' && input[i] != ']')
		{
			clean[j++] = input[i];
		}
	}
	clean[j] = '\0';
	TrimString(clean);

	if (clean[0] == '\0')
	{
		PrintToChat(client, "%s Tag cannot be empty after removing invalid characters.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	if (strlen(clean) > 16)
	{
		clean[16] = '\0';
	}

	if (IsTagImpersonation(clean, client))
	{
		PrintToChat(client, "%s That tag contains a reserved/staff word and is blocked.", TAGS_PREFIX);
		return Plugin_Handled;
	}

	strcopy(g_sCustomTag[client], sizeof(g_sCustomTag[]), clean);
	if (g_iTagDisplayMode[client] == TagMode_RoleOnly || g_iTagDisplayMode[client] == TagMode_Off)
	{
		g_iTagDisplayMode[client] = TagMode_CustomOnly;
	}

	SaveClientStyleCookies(client);
	PrintToChat(client, "%s Personal tag set to \x07%s[%s]\x01.", TAGS_PREFIX, g_sCustomTagHex[client], g_sCustomTag[client]);
	SendLivePreview(client, "Personal tag updated!");
	return Plugin_Handled;
}

void GetTagDisplayModeLabel(TagDisplayMode mode, char[] out, int maxlen)
{
	switch (mode)
	{
		case TagMode_RoleOnly:   strcopy(out, maxlen, "Staff/VIP Only");
		case TagMode_CustomOnly: strcopy(out, maxlen, "Personal Tag Only");
		case TagMode_Both:       strcopy(out, maxlen, "Both (Staff/VIP + Personal)");
		case TagMode_Off:        strcopy(out, maxlen, "Off");
		default:                 strcopy(out, maxlen, "Staff/VIP Only");
	}
}

void DisplayMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Main);
	bool canCustom = CanUseCustomTag(client);

	if (canCustom)
	{
		char tagModeLabel[48];
		GetTagDisplayModeLabel(g_iTagDisplayMode[client], tagModeLabel, sizeof(tagModeLabel));
		menu.SetTitle("Name, Chat & Tag Styles\nName: %s | Chat: %s\nTag Mode: %s\n ",
			g_NameStyle[client].name, g_ChatStyle[client].name, tagModeLabel);
	}
	else
	{
		menu.SetTitle("Name & Chat Styles\nName: %s | Chat: %s\n ",
			g_NameStyle[client].name, g_ChatStyle[client].name);
	}

	menu.AddItem("name_picker", "Name Color... (/namecolour)");
	menu.AddItem("chat_picker", "Chat Text Color... (/chatcolour)");
	if (canCustom)
	{
		menu.AddItem("tag_picker", "Personal Tag Color... (/tagcolour)");
		menu.AddItem("tag_menu", "Personal Tag Settings...");
	}
	menu.AddItem("footprints", "Halloween Footprints... (/footprints)");
	menu.AddItem("trails", "Player Trail... (/trail)");
	menu.AddItem("swatches", "Print Color Swatches in Chat");
	menu.AddItem("preview", "Send Live Chat Preview");
	menu.AddItem("reset_all", "Reset All to Default");

	menu.ExitBackButton = true;
	menu.Display(client, 30);
}

public int MenuHandler_Main(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[32];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "name_picker"))
		{
			DisplayFamilyMenu(param1, TargetKind_Name);
		}
		else if (StrEqual(info, "chat_picker"))
		{
			DisplayFamilyMenu(param1, TargetKind_Chat);
		}
		else if (StrEqual(info, "tag_picker"))
		{
			if (!CanUseCustomTag(param1))
			{
				PrintToChat(param1, "%s Personal tag colors are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
				DisplayMainMenu(param1);
				return 0;
			}
			DisplayFamilyMenu(param1, TargetKind_Tag);
		}
		else if (StrEqual(info, "tag_menu"))
		{
			DisplayTagMenu(param1);
		}
		else if (StrEqual(info, "footprints"))
		{
			DisplayFootprintsMenu(param1);
		}
		else if (StrEqual(info, "trails"))
		{
			DisplayTrailsMenu(param1);
		}
		else if (StrEqual(info, "swatches"))
		{
			Command_ShowSwatches(param1, 0);
			DisplayMainMenu(param1);
		}
		else if (StrEqual(info, "preview"))
		{
			SendLivePreview(param1, "Live style preview!");
			DisplayMainMenu(param1);
		}
		else if (StrEqual(info, "reset_all"))
		{
			bool wasAdminChecked = g_bAdminChecked[param1];
			ResetClientDefaults(param1);
			g_bAdminChecked[param1] = wasAdminChecked;
			DestroyClientTrail(param1);
			ApplyClientFootprint(param1);
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s Reset all name, chat, and tag styles to Default.", TAGS_PREFIX);
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (IsClientInGame(param1))
			FakeClientCommand(param1, "sm_hub");
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayTagMenu(int client)
{
	bool canCustom = CanUseCustomTag(client);
	if (!canCustom)
	{
		PrintToChat(client, "%s Personal chat tags are a \x07FFD700VIP\x01 cosmetic perk.", TAGS_PREFIX);
		DisplayMainMenu(client);
		return;
	}

	Menu menu = new Menu(MenuHandler_TagMenu);
	menu.ExitBackButton = true;

	char tagModeLabel[48], currentTag[32];
	GetTagDisplayModeLabel(g_iTagDisplayMode[client], tagModeLabel, sizeof(tagModeLabel));
	FormatEx(currentTag, sizeof(currentTag), "%s", (g_sCustomTag[client][0] != '\0') ? g_sCustomTag[client] : "(none)");

	menu.SetTitle("Personal Tag Settings\nCustom Tag: [%s] (#%s)\nDisplay Mode: %s\n ",
		currentTag, g_sCustomTagHex[client], tagModeLabel);

	char vipLine[64], modeLine[64];
	FormatEx(modeLine, sizeof(modeLine), "Cycle Display Mode: %s", tagModeLabel);
	FormatEx(vipLine, sizeof(vipLine), "Show VIP/Staff Badge: %s", g_bShowVipTag[client] ? "ON" : "OFF");

	menu.AddItem("cycle_mode", modeLine);
	menu.AddItem("tag_color", "Change Personal Tag Color...");
	menu.AddItem("toggle_vip", vipLine);
	menu.AddItem("how_to", "How to set tag (!tag <text>)");
	menu.AddItem("clear_tag", "Clear Personal Tag");

	menu.Display(client, 30);
}

public int MenuHandler_TagMenu(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[32];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "cycle_mode"))
		{
			bool canCustom = CanUseCustomTag(param1);
			int next = (view_as<int>(g_iTagDisplayMode[param1]) + 1) % 4;
			TagDisplayMode nextMode = view_as<TagDisplayMode>(next);

			if (!canCustom && (nextMode == TagMode_CustomOnly || nextMode == TagMode_Both))
			{
				nextMode = TagMode_Off;
			}

			g_iTagDisplayMode[param1] = nextMode;
			SaveClientStyleCookies(param1);
			char label[48];
			GetTagDisplayModeLabel(g_iTagDisplayMode[param1], label, sizeof(label));
			PrintToChat(param1, "%s Tag display mode: \x03%s\x01.", TAGS_PREFIX, label);
			SendLivePreview(param1, "Tag display mode updated!");
			DisplayTagMenu(param1);
		}
		else if (StrEqual(info, "tag_color"))
		{
			if (!CanUseCustomTag(param1))
			{
				PrintToChat(param1, "%s Personal tag colors are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
				DisplayTagMenu(param1);
				return 0;
			}
			DisplayFamilyMenu(param1, TargetKind_Tag);
		}
		else if (StrEqual(info, "toggle_role"))
		{
			g_bShowRoleTag[param1] = !g_bShowRoleTag[param1];
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s Gamemode/Role tag is now \x03%s\x01.", TAGS_PREFIX, g_bShowRoleTag[param1] ? "ENABLED" : "DISABLED");
			DisplayTagMenu(param1);
		}
		else if (StrEqual(info, "toggle_vip"))
		{
			g_bShowVipTag[param1] = !g_bShowVipTag[param1];
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s VIP/Staff tag is now \x03%s\x01.", TAGS_PREFIX, g_bShowVipTag[param1] ? "ENABLED" : "DISABLED");
			DisplayTagMenu(param1);
		}
		else if (StrEqual(info, "how_to"))
		{
			if (CanUseCustomTag(param1))
			{
				PrintToChat(param1, "%s Type \x03!tag MyTag\x01 in chat to set your personal tag (max 16 chars).", TAGS_PREFIX);
			}
			else
			{
				PrintToChat(param1, "%s Personal tags are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
			}
			DisplayTagMenu(param1);
		}
		else if (StrEqual(info, "clear_tag"))
		{
			g_sCustomTag[param1][0] = '\0';
			g_iTagDisplayMode[param1] = TagMode_RoleOnly;
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s Cleared personal tag.", TAGS_PREFIX);
			DisplayTagMenu(param1);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_bTagReturnToShop[param1])
		{
			g_bTagReturnToShop[param1] = false;
			FakeClientCommand(param1, "sm_shop");
		}
		else
		{
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayFamilyMenu(int client, StyleTargetKind kind)
{
	if (kind == TargetKind_Tag && !CanUseCustomTag(client))
	{
		PrintToChat(client, "%s Personal tag colors are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
		return;
	}

	Menu menu = new Menu(MenuHandler_FamilyPicker);
	menu.ExitBackButton = true;

	char kindTitle[24], tagPrefix[4];
	if (kind == TargetKind_Name)
	{
		strcopy(kindTitle, sizeof(kindTitle), "Name");
		strcopy(tagPrefix, sizeof(tagPrefix), "N");
	}
	else if (kind == TargetKind_Chat)
	{
		strcopy(kindTitle, sizeof(kindTitle), "Chat Text");
		strcopy(tagPrefix, sizeof(tagPrefix), "C");
	}
	else
	{
		strcopy(kindTitle, sizeof(kindTitle), "Personal Tag");
		strcopy(tagPrefix, sizeof(tagPrefix), "T");
	}

	menu.SetTitle("%s Color — Choose a Family\n ", kindTitle);

	char info[32];
	FormatEx(info, sizeof(info), "%s:default", tagPrefix);
	menu.AddItem(info, "Default (Reset)");

	int famCount = Style_GetFamilyCount();
	for (int i = 0; i < famCount; i++)
	{
		char famName[32];
		if (!Style_GetFamilyName(i, famName, sizeof(famName)))
			continue;

		FormatEx(info, sizeof(info), "%s:fam:%d", tagPrefix, i);
		menu.AddItem(info, famName);
	}

	menu.Display(client, 30);
}

public int MenuHandler_FamilyPicker(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[48];
		menu.GetItem(param2, info, sizeof(info));

		StyleTargetKind kind = (info[0] == 'N') ? TargetKind_Name : (info[0] == 'C' ? TargetKind_Chat : TargetKind_Tag);

		if (StrContains(info[2], "default") == 0)
		{
			if (kind == TargetKind_Name)
			{
				g_NameStyle[param1].mode = StyleMode_Default;
				strcopy(g_NameStyle[param1].hexA, sizeof(g_NameStyle[].hexA), "FFFFFF");
				strcopy(g_NameStyle[param1].hexB, sizeof(g_NameStyle[].hexB), "FFFFFF");
				strcopy(g_NameStyle[param1].name, sizeof(g_NameStyle[].name), "Default");
			}
			else if (kind == TargetKind_Chat)
			{
				g_ChatStyle[param1].mode = StyleMode_Default;
				strcopy(g_ChatStyle[param1].hexA, sizeof(g_ChatStyle[].hexA), "FFFFFF");
				strcopy(g_ChatStyle[param1].hexB, sizeof(g_ChatStyle[].hexB), "FFFFFF");
				strcopy(g_ChatStyle[param1].name, sizeof(g_ChatStyle[].name), "Default");
			}
			else if (CanUseCustomTag(param1))
			{
				strcopy(g_sCustomTagHex[param1], sizeof(g_sCustomTagHex[]), "FFD700");
			}
			SaveClientStyleCookies(param1);
			SendLivePreview(param1, "Reset to default color!");
			DisplayFamilyMenu(param1, kind);
		}
		else if (StrContains(info[2], "fam:") == 0)
		{
			int familyIdx = StringToInt(info[6]);
			DisplayFamilyColorsMenu(param1, kind, familyIdx);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_bTagReturnToShop[param1])
		{
			g_bTagReturnToShop[param1] = false;
			FakeClientCommand(param1, "sm_shop");
		}
		else
		{
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayFamilyColorsMenu(int client, StyleTargetKind kind, int familyIdx)
{
	char famName[32];
	Style_GetFamilyName(familyIdx, famName, sizeof(famName));

	Menu menu = new Menu(MenuHandler_TargetPicker);
	menu.ExitBackButton = true;

	char tagPrefix[4];
	strcopy(tagPrefix, sizeof(tagPrefix), (kind == TargetKind_Name) ? "N" : (kind == TargetKind_Chat ? "C" : "T"));

	menu.SetTitle("%s Color — %s\nPick a solid color:\n ",
		(kind == TargetKind_Name) ? "Name" : (kind == TargetKind_Chat ? "Chat Text" : "Tag"), famName);

	int count = Style_GetPaletteCount();
	char itemInfo[64], itemLabel[96];
	for (int i = 0; i < count; i++)
	{
		if (Style_GetPaletteFamilyIndex(i) != familyIdx)
			continue;

		char colorName[32], colorHex[STYLES_HEX_LEN];
		if (!Style_GetPaletteEntry(i, colorName, sizeof(colorName), colorHex, sizeof(colorHex)))
			continue;

		char safeHex[STYLES_HEX_LEN];
		Style_SanitizeHex(colorHex, safeHex, sizeof(safeHex), "FFFFFF");

		FormatEx(itemInfo, sizeof(itemInfo), "%s:%d:%s:%s", tagPrefix, familyIdx, safeHex, colorName);
		FormatEx(itemLabel, sizeof(itemLabel), "%s (#%s)", colorName, safeHex);
		menu.AddItem(itemInfo, itemLabel);
	}

	menu.Display(client, 30);
}

public int MenuHandler_TargetPicker(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64];
		menu.GetItem(param2, info, sizeof(info));

		char parts[4][36];
		ExplodeString(info, ":", parts, sizeof(parts), sizeof(parts[]));

		StyleTargetKind kind = (parts[0][0] == 'N') ? TargetKind_Name : (parts[0][0] == 'C' ? TargetKind_Chat : TargetKind_Tag);
		int familyIdx = StringToInt(parts[1]);
		char safeHex[STYLES_HEX_LEN];
		Style_SanitizeHex(parts[2], safeHex, sizeof(safeHex), "FFFFFF");

		if (kind == TargetKind_Tag)
		{
			if (!CanUseCustomTag(param1))
			{
				PrintToChat(param1, "%s Personal tag colors are restricted to \x03VIP and above\x01.", TAGS_PREFIX);
				DisplayMainMenu(param1);
				return 0;
			}
			strcopy(g_sCustomTagHex[param1], sizeof(g_sCustomTagHex[]), safeHex);
		}
		else
		{
			StylePreset chosen;
			chosen.mode = StyleMode_SolidHex;
			strcopy(chosen.hexA, sizeof(chosen.hexA), safeHex);
			strcopy(chosen.hexB, sizeof(chosen.hexB), safeHex);
			strcopy(chosen.name, sizeof(chosen.name), parts[3][0] != '\0' ? parts[3] : safeHex);

			if (kind == TargetKind_Name)
			{
				g_NameStyle[param1] = chosen;
			}
			else
			{
				g_ChatStyle[param1] = chosen;
			}
		}

		SaveClientStyleCookies(param1);
		SendLivePreview(param1, (kind == TargetKind_Name) ? "Name color updated!" : (kind == TargetKind_Chat ? "Chat text color updated!" : "Tag color updated!"));
		DisplayFamilyColorsMenu(param1, kind, familyIdx);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_bTagReturnToShop[param1])
		{
			g_bTagReturnToShop[param1] = false;
			FakeClientCommand(param1, "sm_shop");
		}
		else
		{
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void SendLivePreview(int client, const char[] sampleMessage)
{
	char rendered[STYLES_MAX_CHAT_BYTES];
	BuildFormattedChatLine(client, sampleMessage, rendered, sizeof(rendered));
	PrintToChat(client, "%s \x01Preview: %s", TAGS_PREFIX, rendered);
}

void GetVipTagForClient(int client, char[] out, int maxlen)
{
	out[0] = '\0';
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	if (g_bShowVipTag[client])
	{
		AdminId admin = GetUserAdmin(client);
		if (admin != INVALID_ADMIN_ID)
		{
			if (GetAdminFlag(admin, Admin_Root) || GetAdminFlag(admin, Admin_Ban))
			{
				strcopy(out, maxlen, "\x07FF5C33[STAFF]\x01");
			}
			else if (GetAdminFlag(admin, Admin_Reservation) || GetAdminFlag(admin, Admin_Custom1))
			{
				strcopy(out, maxlen, "\x07FFD700[VIP]\x01");
			}
		}
	}

	#if defined _forge_economy_included
	// Show [FORGE] Steam Group badge if no higher Staff/VIP badge is already displayed (keeps chat to 1 clean badge)
	if (out[0] == '\0' && LibraryExists("forge_economy") && Forge_IsGroupTagEnabled(client))
	{
		strcopy(out, maxlen, "\x07FFAA00[FORGE]\x01");
	}
	#endif
}

bool IsVisualCosmeticBlockedMode()
{
	char mode[64];
	ResolveCurrentModeName(mode, sizeof(mode));
	return (StrEqual(mode, "prophunt", false)
		|| StrEqual(mode, "deathrun", false)
		|| StrEqual(mode, "boss", false)
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "dodgeball", false)
		|| StrEqual(mode, "microtf2", false)
		|| StrEqual(mode, "zi", false)
		|| StrEqual(mode, "smashbros", false)
		|| StrEqual(mode, "bowling", false)
		|| StrEqual(mode, "surf", false));
}

void ApplyClientFootprint(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	bool vanished = false;
	#if defined _server_core_included
	if (LibraryExists("server_core") && GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available)
		vanished = Core_IsClientVanished(client);
	#endif

	bool clear = (g_iFootprintId[client] <= 0 || IsVisualCosmeticBlockedMode() || vanished);

	#if defined _tf2attributes_included
	if (LibraryExists("tf2attributes") && GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetByDefIndex") == FeatureStatus_Available)
	{
		// Clean up legacy mistaken defindex 1006 (Halloween voice modulation) if present.
		TF2Attrib_RemoveByDefIndex(client, 1006);

		if (clear)
			TF2Attrib_RemoveByDefIndex(client, 1005);
		else
			TF2Attrib_SetByDefIndex(client, 1005, float(g_iFootprintId[client]));
		TF2Attrib_ClearCache(client);
	}
	#endif
}

void DestroyClientTrail(int client)
{
	int ent = EntRefToEntIndex(g_iTrailEntRef[client]);
	if (ent > MaxClients && IsValidEntity(ent))
	{
		AcceptEntityInput(ent, "Kill");
	}
	g_iTrailEntRef[client] = INVALID_ENT_REFERENCE;
}

void ApplyClientTrail(int client)
{
	DestroyClientTrail(client);

	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int tid = g_iTrailId[client];
	if (tid <= 0 || tid >= sizeof(g_Trails) || IsVisualCosmeticBlockedMode())
		return;

	int ent = CreateEntityByName("env_spritetrail");
	if (ent == -1)
		return;

	int rgba[4];
	rgba = g_Trails[tid].rgba;
	if (tid == 1)
	{
		if (GetClientTeam(client) == 2)      { rgba[0] = 255; rgba[1] = 65;  rgba[2] = 65; }
		else if (GetClientTeam(client) == 3) { rgba[0] = 65;  rgba[1] = 140; rgba[2] = 255; }
		else                                 { rgba[0] = 220; rgba[1] = 220; rgba[2] = 220; }
	}

	char colorStr[24];
	FormatEx(colorStr, sizeof(colorStr), "%d %d %d", rgba[0], rgba[1], rgba[2]);

	DispatchKeyValue(ent, "spritename", "materials/sprites/laserbeam.vmt");
	DispatchKeyValue(ent, "rendermode", "5");
	DispatchKeyValue(ent, "rendercolor", colorStr);
	DispatchKeyValue(ent, "renderamt", "210");
	DispatchKeyValue(ent, "lifetime", "0.9");
	DispatchKeyValue(ent, "startwidth", "6.0");
	DispatchKeyValue(ent, "endwidth", "1.5");
	DispatchSpawn(ent);

	float pos[3];
	GetClientAbsOrigin(client, pos);
	pos[2] += 8.0; // Attach at feet/ankles instead of head
	TeleportEntity(ent, pos, NULL_VECTOR, NULL_VECTOR);

	SetVariantString("!activator");
	AcceptEntityInput(ent, "SetParent", client);

	#if defined _dimensions_included
	if (LibraryExists("dimensions"))
		Dim_TagEntityToClient(ent, client);
	#endif

	SDKHook(ent, SDKHook_SetTransmit, Hook_TrailSetTransmit);
	g_iTrailEntRef[client] = EntIndexToEntRef(ent);
}

public Action Hook_TrailSetTransmit(int entity, int client)
{
	int owner = GetEntPropEnt(entity, Prop_Data, "m_hMoveParent");
	if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
	{
		// Hide trail when Spy is cloaked or disguised, or when admin is in Stealth Vanish
		if (TF2_IsPlayerInCondition(owner, TFCond_Cloaked) || TF2_IsPlayerInCondition(owner, TFCond_Disguised))
		{
			if (client != owner)
				return Plugin_Handled;
		}
		#if defined _server_core_included
		if (LibraryExists("server_core") && GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available && Core_IsClientVanished(owner))
		{
			if (client != owner)
				return Plugin_Handled;
		}
		#endif
		#if defined _dimensions_included
		if (LibraryExists("dimensions") && !Dim_IsSameDimension(client, owner))
			return Plugin_Handled;
		#endif
	}
	return Plugin_Continue;
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
		DestroyClientTrail(i);
}

public void Event_StylePlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client))
	{
		ApplyClientFootprint(client);
		ApplyClientTrail(client);
	}
}

public void Event_StylePlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
	{
		DestroyClientTrail(client);
	}
}

#if defined _server_core_included
public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			ApplyClientFootprint(i);
			ApplyClientTrail(i);
		}
	}
}

public void Core_OnClientVanishChanged(int client, bool vanished)
{
	if (client > 0 && client <= MaxClients && IsClientInGame(client) && IsPlayerAlive(client))
	{
		ApplyClientFootprint(client);
		if (vanished)
			DestroyClientTrail(client);
		else
			ApplyClientTrail(client);
	}
}
#endif

bool g_bTagReturnToShop[MAXPLAYERS + 1];

public Action Command_FootprintsMenu(int client, int args)
{
	if (client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		g_bTagReturnToShop[client] = false;
		if (args >= 1)
		{
			char arg[16];
			GetCmdArg(1, arg, sizeof(arg));
			if (StrEqual(arg, "shop", false))
				g_bTagReturnToShop[client] = true;
		}
		DisplayFootprintsMenu(client);
	}
	return Plugin_Handled;
}

public Action Command_TrailsMenu(int client, int args)
{
	if (client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		g_bTagReturnToShop[client] = false;
		if (args >= 1)
		{
			char arg[16];
			GetCmdArg(1, arg, sizeof(arg));
			if (StrEqual(arg, "shop", false))
				g_bTagReturnToShop[client] = true;
		}
		DisplayTrailsMenu(client);
	}
	return Plugin_Handled;
}

void DisplayFootprintsMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Footprints);
	#if defined _forge_economy_included
	bool hasEcon = LibraryExists("forge_economy");
	if (hasEcon)
		menu.SetTitle("Halloween Footprints (Credits: %d)", Forge_GetCredits(client));
	else
		menu.SetTitle("Halloween Footprints");
	#else
	menu.SetTitle("Halloween Footprints");
	#endif
	menu.ExitBackButton = true;
	for (int i = 0; i < sizeof(g_Footprints); i++)
	{
		char idStr[16], line[64];
		IntToString(g_Footprints[i].id, idStr, sizeof(idStr));
		bool equipped = (g_iFootprintId[client] == g_Footprints[i].id);
		#if defined _forge_economy_included
		bool owned = true;
		if (hasEcon && g_Footprints[i].id > 0)
		{
			char uKey[32];
			FormatEx(uKey, sizeof(uKey), "fp_%d", g_Footprints[i].id);
			owned = Forge_HasUnlock(client, uKey);
		}
		if (equipped)
			FormatEx(line, sizeof(line), "[X] %s", g_Footprints[i].label);
		else if (owned)
			strcopy(line, sizeof(line), g_Footprints[i].label);
		else
			FormatEx(line, sizeof(line), "[Buy - 200 cr] %s", g_Footprints[i].label);
		#else
		FormatEx(line, sizeof(line), "%s%s", equipped ? "[X] " : "", g_Footprints[i].label);
		#endif
		menu.AddItem(idStr, line);
	}
	menu.Display(client, 30);
}

public int MenuHandler_Footprints(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		int fpId = StringToInt(info);

		char fpLabel[32] = "Off";
		for (int i = 0; i < sizeof(g_Footprints); i++)
		{
			if (g_Footprints[i].id == fpId)
			{
				strcopy(fpLabel, sizeof(fpLabel), g_Footprints[i].label);
				break;
			}
		}

		#if defined _forge_economy_included
		if (fpId > 0 && LibraryExists("forge_economy"))
		{
			char uKey[32];
			FormatEx(uKey, sizeof(uKey), "fp_%d", fpId);
			if (!Forge_HasUnlock(param1, uKey))
			{
				char buyName[64];
				FormatEx(buyName, sizeof(buyName), "%s Footprints", fpLabel);
				if (!Forge_BuyUnlock(param1, uKey, 200, buyName))
				{
					DisplayFootprintsMenu(param1);
					return 0;
				}
			}
		}
		#endif

		g_iFootprintId[param1] = fpId;
		SaveClientStyleCookies(param1);
		ApplyClientFootprint(param1);
		PrintToChat(param1, "%s Footprints set to \x03%s\x01.", TAGS_PREFIX, fpLabel);
		DisplayFootprintsMenu(param1);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_bTagReturnToShop[param1])
		{
			g_bTagReturnToShop[param1] = false;
			FakeClientCommand(param1, "sm_shop");
		}
		else
		{
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayTrailsMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Trails);
	#if defined _forge_economy_included
	bool hasEcon = LibraryExists("forge_economy");
	if (hasEcon)
		menu.SetTitle("Player Trails (Credits: %d)", Forge_GetCredits(client));
	else
		menu.SetTitle("Player Trail");
	#else
	menu.SetTitle("Player Trail");
	#endif
	menu.ExitBackButton = true;
	for (int i = 0; i < sizeof(g_Trails); i++)
	{
		char idStr[8], line[64];
		IntToString(i, idStr, sizeof(idStr));
		bool equipped = (g_iTrailId[client] == i);
		#if defined _forge_economy_included
		bool owned = true;
		if (hasEcon && i >= 2) // 0=Off and 1=Team Color are free for everyone!
		{
			char uKey[32];
			FormatEx(uKey, sizeof(uKey), "trail_%d", i);
			owned = Forge_HasUnlock(client, uKey);
		}
		if (equipped)
			FormatEx(line, sizeof(line), "[X] %s", g_Trails[i].label);
		else if (owned)
			strcopy(line, sizeof(line), g_Trails[i].label);
		else
			FormatEx(line, sizeof(line), "[Buy - 150 cr] %s", g_Trails[i].label);
		#else
		FormatEx(line, sizeof(line), "%s%s", equipped ? "[X] " : "", g_Trails[i].label);
		#endif
		menu.AddItem(idStr, line);
	}
	menu.Display(client, 30);
}

public int MenuHandler_Trails(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		int tid = StringToInt(info);
		if (tid < 0 || tid >= sizeof(g_Trails))
			return 0;

		#if defined _forge_economy_included
		if (tid >= 2 && LibraryExists("forge_economy"))
		{
			char uKey[32];
			FormatEx(uKey, sizeof(uKey), "trail_%d", tid);
			if (!Forge_HasUnlock(param1, uKey))
			{
				char buyName[64];
				FormatEx(buyName, sizeof(buyName), "%s Trail", g_Trails[tid].label);
				if (!Forge_BuyUnlock(param1, uKey, 150, buyName))
				{
					DisplayTrailsMenu(param1);
					return 0;
				}
			}
		}
		#endif

		g_iTrailId[param1] = tid;
		SaveClientStyleCookies(param1);
		ApplyClientTrail(param1);
		PrintToChat(param1, "%s Player trail set to \x03%s\x01.", TAGS_PREFIX, g_Trails[tid].label);
		DisplayTrailsMenu(param1);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_bTagReturnToShop[param1])
		{
			g_bTagReturnToShop[param1] = false;
			FakeClientCommand(param1, "sm_shop");
		}
		else
		{
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void ResolveCurrentModeName(char[] out, int maxlen)
{
	#if defined _server_core_included
	if (g_bHasServerCore && GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		Core_GetActiveMode(out, maxlen);
		return;
	}
	#endif

	char statePath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statePath, sizeof(statePath), "data/multimode_state.cfg");
	if (FileExists(statePath))
	{
		KeyValues kv = new KeyValues("MultiModeState");
		if (kv.ImportFromFile(statePath))
		{
			kv.GetString("active_mode", out, maxlen, "none");
			delete kv;
			return;
		}
		delete kv;
	}

	strcopy(out, maxlen, "none");
}

void BuildCombinedPrefix(int client, char[] out, int maxlen)
{
	out[0] = '\0';

	if (g_iTagDisplayMode[client] == TagMode_Off)
		return;

	char roleAndVip[64] = "";
	GetVipTagForClient(client, roleAndVip, sizeof(roleAndVip));

	if (g_bShowRoleTag[client])
	{
		char activeMode[64], modeTag[64];
		ResolveCurrentModeName(activeMode, sizeof(activeMode));
		Style_GetModeRoleTag(client, activeMode, modeTag, sizeof(modeTag), false, false);
		if (modeTag[0] != '\0')
		{
			if (roleAndVip[0] != '\0')
			{
				Format(roleAndVip, sizeof(roleAndVip), "%s %s", roleAndVip, modeTag);
			}
			else
			{
				strcopy(roleAndVip, sizeof(roleAndVip), modeTag);
			}
		}
	}

	bool canCustom = CanUseCustomTag(client);
	char customTag[64] = "";
	if (canCustom && g_sCustomTag[client][0] != '\0')
	{
		char safeHex[STYLES_HEX_LEN];
		Style_SanitizeHex(g_sCustomTagHex[client], safeHex, sizeof(safeHex), "FFD700");
		FormatEx(customTag, sizeof(customTag), "\x07%s[%s]\x01", safeHex, g_sCustomTag[client]);
	}
	else
	{
		#if defined _forge_economy_included
		if (LibraryExists("forge_economy"))
		{
			char forgeTitle[32];
			Forge_GetTitle(client, forgeTitle, sizeof(forgeTitle));
			if (forgeTitle[0] != '\0' && !StrEqual(forgeTitle, "Newcomer", false))
			{
				int lvl = Forge_GetLevel(client);
				char tierHex[8];
				if (lvl >= 100)      strcopy(tierHex, sizeof(tierHex), "FF6E1E");
				else if (lvl >= 75)  strcopy(tierHex, sizeof(tierHex), "B96EFF");
				else if (lvl >= 50)  strcopy(tierHex, sizeof(tierHex), "FFD728");
				else if (lvl >= 35)  strcopy(tierHex, sizeof(tierHex), "5AE1FF");
				else if (lvl >= 20)  strcopy(tierHex, sizeof(tierHex), "FFC33C");
				else if (lvl >= 10)  strcopy(tierHex, sizeof(tierHex), "C8D7E6");
				else if (lvl >= 5)   strcopy(tierHex, sizeof(tierHex), "E1914B");
				else                 strcopy(tierHex, sizeof(tierHex), "55DDFF");
				FormatEx(customTag, sizeof(customTag), "\x07%s[%s]\x01", tierHex, forgeTitle);
			}
		}
		#endif
	}

	if (g_iTagDisplayMode[client] == TagMode_CustomOnly && customTag[0] != '\0')
	{
		strcopy(out, maxlen, customTag);
	}
	else if (roleAndVip[0] != '\0' && customTag[0] != '\0')
	{
		FormatEx(out, maxlen, "%s %s", roleAndVip, customTag);
	}
	else if (roleAndVip[0] != '\0')
	{
		strcopy(out, maxlen, roleAndVip);
	}
	else if (customTag[0] != '\0')
	{
		strcopy(out, maxlen, customTag);
	}
}

void BuildFormattedChatLine(int client, const char[] rawMessage, char[] out, int maxlen)
{
	char playerName[MAX_NAME_LENGTH];
	GetClientName(client, playerName, sizeof(playerName));

	char styledName[192], styledMsg[192];
	if (NormalizeSupportedMode(g_NameStyle[client].mode) == StyleMode_Default)
	{
		FormatEx(styledName, sizeof(styledName), "\x03%s\x01", playerName);
	}
	else
	{
		Style_ApplyHex(g_NameStyle[client].hexA, playerName, styledName, sizeof(styledName));
	}

	if (NormalizeSupportedMode(g_ChatStyle[client].mode) == StyleMode_Default)
	{
		strcopy(styledMsg, sizeof(styledMsg), rawMessage);
	}
	else
	{
		Style_ApplyHex(g_ChatStyle[client].hexA, rawMessage, styledMsg, sizeof(styledMsg));
	}

	char prefix[64];
	BuildCombinedPrefix(client, prefix, sizeof(prefix));

	Style_FormatChatLine(prefix, "", styledName, styledMsg, out, maxlen);
}

#if defined _ccprocessor_included
public Processing cc_proc_OnRebuildString(const int[] props, int part, ArrayList params, int &level, char[] value, int size)
{
	if (!g_bHasCCP || params == null || params.Length < 4)
		return Proc_Continue;

	int sender = SENDER_INDEX(props[1]);
	if (sender <= 0 || sender > MaxClients || !IsClientInGame(sender) || IsFakeClient(sender))
		return Proc_Continue;

	if (part == BIND_PREFIX)
	{
		char prefix[PREFIX_LENGTH];
		BuildCombinedPrefix(sender, prefix, sizeof(prefix));

		if (prefix[0] != '\0')
		{
			if (value[0] != '\0')
			{
				Format(value, size, "%s %s ", prefix, value);
			}
			else
			{
				Format(value, size, "%s ", prefix);
			}
			level = 1;
			return Proc_Change;
		}
	}
	else if (part == BIND_NAME && NormalizeSupportedMode(g_NameStyle[sender].mode) == StyleMode_SolidHex)
	{
		char playerName[MAX_NAME_LENGTH];
		GetClientName(sender, playerName, sizeof(playerName));
		Style_ApplyHex(g_NameStyle[sender].hexA, playerName, value, size);
		level = 1;
		return Proc_Change;
	}
	else if (part == BIND_MSG && NormalizeSupportedMode(g_ChatStyle[sender].mode) == StyleMode_SolidHex)
	{
		char rawMsg[MESSAGE_LENGTH];
		params.GetString(3, rawMsg, sizeof(rawMsg));
		Style_ApplyHex(g_ChatStyle[sender].hexA, rawMsg, value, size);
		level = 1;
		return Proc_Change;
	}

	return Proc_Continue;
}
#endif