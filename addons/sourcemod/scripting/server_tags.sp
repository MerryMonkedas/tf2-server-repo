#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <tf2_stocks>
#include <server_styles>

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#tryinclude <ccprocessor>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "0.3.0"
#define TAGS_PREFIX "\x04[Styles]\x01"

enum StyleTargetKind
{
	TargetKind_Name = 0,
	TargetKind_Chat = 1
};

bool g_bHasServerCore = false;
bool g_bHasCCP = false;

StylePreset g_NameStyle[MAXPLAYERS + 1];
StylePreset g_ChatStyle[MAXPLAYERS + 1];
bool g_bShowRoleTag[MAXPLAYERS + 1];
bool g_bShowVipTag[MAXPLAYERS + 1];

Cookie g_hCookieNameMode;
Cookie g_hCookieNameHexA;
Cookie g_hCookieNameHexB;
Cookie g_hCookieChatMode;
Cookie g_hCookieChatHexA;
Cookie g_hCookieChatHexB;
Cookie g_hCookieRoleTag;
Cookie g_hCookieVipTag;

public Plugin myinfo =
{
	name = "TF2 Server Styles & Tag Menu",
	author = "Dylan & Assistant",
	description = "Compact hex name/chat color menu with live chat previews, mode/role tags, ClientPrefs persistence, and ccprocessor integration",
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

	g_hCookieNameMode = RegClientCookie("st_name_mode", "Player name style mode", CookieAccess_Protected);
	g_hCookieNameHexA = RegClientCookie("st_name_hexa", "Player name primary hex", CookieAccess_Protected);
	g_hCookieNameHexB = RegClientCookie("st_name_hexb", "Player name secondary hex", CookieAccess_Protected);
	g_hCookieChatMode = RegClientCookie("st_chat_mode", "Player chat style mode", CookieAccess_Protected);
	g_hCookieChatHexA = RegClientCookie("st_chat_hexa", "Player chat primary hex", CookieAccess_Protected);
	g_hCookieChatHexB = RegClientCookie("st_chat_hexb", "Player chat secondary hex", CookieAccess_Protected);
	g_hCookieRoleTag  = RegClientCookie("st_show_roletag", "Show gamemode/team/role tag", CookieAccess_Protected);
	g_hCookieVipTag   = RegClientCookie("st_show_viptag", "Show VIP/staff tag", CookieAccess_Protected);

	RegConsoleCmd("sm_style", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_styles", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_colors", Command_MainStyleMenu, "Open the name/chat style and tag menu");
	RegConsoleCmd("sm_namecolor", Command_NameColorMenu, "Open the name color picker");
	RegConsoleCmd("sm_chatcolor", Command_ChatColorMenu, "Open the chat text color picker");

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

public void OnClientDisconnect(int client)
{
	ResetClientDefaults(client);
}

void ResetClientDefaults(int client)
{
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
}

StyleMode NormalizeSupportedMode(StyleMode rawMode)
{
	if (rawMode == StyleMode_SolidHex)
	{
		return StyleMode_SolidHex;
	}
	return StyleMode_Default;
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

	DisplayTargetStylePicker(client, TargetKind_Name);
	return Plugin_Handled;
}

public Action Command_ChatColorMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayTargetStylePicker(client, TargetKind_Chat);
	return Plugin_Handled;
}

void DisplayMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Main);
	menu.SetTitle("Name & Chat Colors\nName: %s | Chat: %s\n(Selections preview live in chat)\n ",
		g_NameStyle[client].name, g_ChatStyle[client].name);

	menu.AddItem("name_picker", "Name Color...");
	menu.AddItem("chat_picker", "Chat Text Color...");

	char roleLine[64], vipLine[64];
	FormatEx(roleLine, sizeof(roleLine), "Mode/Team/Role Tag: %s", g_bShowRoleTag[client] ? "ON" : "OFF");
	FormatEx(vipLine, sizeof(vipLine), "VIP/Staff Tag: %s", g_bShowVipTag[client] ? "ON" : "OFF");

	menu.AddItem("toggle_role", roleLine);
	menu.AddItem("toggle_vip", vipLine);
	menu.AddItem("preview", "Send Live Chat Preview");
	menu.AddItem("reset_all", "Reset Both to Default");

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
			DisplayTargetStylePicker(param1, TargetKind_Name);
		}
		else if (StrEqual(info, "chat_picker"))
		{
			DisplayTargetStylePicker(param1, TargetKind_Chat);
		}
		else if (StrEqual(info, "toggle_role"))
		{
			g_bShowRoleTag[param1] = !g_bShowRoleTag[param1];
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s Mode/Team/Role tag is now \x03%s\x01.", TAGS_PREFIX, g_bShowRoleTag[param1] ? "ENABLED" : "DISABLED");
			DisplayMainMenu(param1);
		}
		else if (StrEqual(info, "toggle_vip"))
		{
			g_bShowVipTag[param1] = !g_bShowVipTag[param1];
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s VIP/Staff tag is now \x03%s\x01.", TAGS_PREFIX, g_bShowVipTag[param1] ? "ENABLED" : "DISABLED");
			DisplayMainMenu(param1);
		}
		else if (StrEqual(info, "preview"))
		{
			SendLivePreview(param1, "Forest Green live chat preview!");
			DisplayMainMenu(param1);
		}
		else if (StrEqual(info, "reset_all"))
		{
			ResetClientDefaults(param1);
			SaveClientStyleCookies(param1);
			PrintToChat(param1, "%s Reset name and chat colors to Default.", TAGS_PREFIX);
			DisplayMainMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayTargetStylePicker(int client, StyleTargetKind kind)
{
	Menu menu = new Menu(MenuHandler_TargetPicker);
	menu.ExitBackButton = true;
	menu.SetTitle("%s Color Picker\nPick a solid color:\n ", (kind == TargetKind_Name) ? "Name" : "Chat Text");

	char tagPrefix[8];
	strcopy(tagPrefix, sizeof(tagPrefix), (kind == TargetKind_Name) ? "N:" : "C:");

	char itemInfo[48], itemLabel[96];
	FormatEx(itemInfo, sizeof(itemInfo), "%sdefault", tagPrefix);
	menu.AddItem(itemInfo, "Default (Standard TF2)");

	int count = Style_GetPaletteCount();
	for (int i = 0; i < count; i++)
	{
		char colorName[32], colorHex[STYLES_HEX_LEN];
		if (!Style_GetPaletteEntry(i, colorName, sizeof(colorName), colorHex, sizeof(colorHex)))
			continue;

		FormatEx(itemInfo, sizeof(itemInfo), "%ssolid:%s:%s", tagPrefix, colorHex, colorName);
		FormatEx(itemLabel, sizeof(itemLabel), "%s (#%s)", colorName, colorHex);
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

		StyleTargetKind kind = (info[0] == 'N') ? TargetKind_Name : TargetKind_Chat;
		char payload[60];
		strcopy(payload, sizeof(payload), info[2]);

		StylePreset chosen;
		chosen.mode = StyleMode_Default;
		strcopy(chosen.hexA, sizeof(chosen.hexA), "FFFFFF");
		strcopy(chosen.hexB, sizeof(chosen.hexB), "FFFFFF");
		strcopy(chosen.name, sizeof(chosen.name), "Default");

		if (StrContains(payload, "solid:") == 0)
		{
			char parts[3][36];
			ExplodeString(payload, ":", parts, sizeof(parts), sizeof(parts[]));
			chosen.mode = StyleMode_SolidHex;
			Style_SanitizeHex(parts[1], chosen.hexA, sizeof(chosen.hexA), "FFFFFF");
			strcopy(chosen.hexB, sizeof(chosen.hexB), chosen.hexA);
			strcopy(chosen.name, sizeof(chosen.name), parts[2][0] != '\0' ? parts[2] : chosen.hexA);
		}

		if (kind == TargetKind_Name)
		{
			g_NameStyle[param1] = chosen;
		}
		else
		{
			g_ChatStyle[param1] = chosen;
		}

		SaveClientStyleCookies(param1);
		SendLivePreview(param1, (kind == TargetKind_Name) ? "Name color updated!" : "Chat text color updated!");
		DisplayTargetStylePicker(param1, kind);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayMainMenu(param1);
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
	if (!g_bShowVipTag[client] || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return;

	if (GetAdminFlag(admin, Admin_Root) || GetAdminFlag(admin, Admin_Ban))
	{
		strcopy(out, maxlen, "\x07FF5C33[STAFF]\x01");
	}
	else if (GetAdminFlag(admin, Admin_Reservation) || GetAdminFlag(admin, Admin_Custom1))
	{
		strcopy(out, maxlen, "\x07FFD700[VIP]\x01");
	}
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

	char vipTag[64] = "";
	GetVipTagForClient(client, vipTag, sizeof(vipTag));

	char roleTag[64] = "";
	if (g_bShowRoleTag[client])
	{
		char activeMode[64];
		ResolveCurrentModeName(activeMode, sizeof(activeMode));
		Style_GetModeRoleTag(client, activeMode, roleTag, sizeof(roleTag), false, false);
	}

	Style_FormatChatLine(vipTag, roleTag, styledName, styledMsg, out, maxlen);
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
		char vipTag[PREFIX_LENGTH], roleTag[PREFIX_LENGTH];
		GetVipTagForClient(sender, vipTag, sizeof(vipTag));

		if (g_bShowRoleTag[sender])
		{
			char activeMode[64];
			ResolveCurrentModeName(activeMode, sizeof(activeMode));
			Style_GetModeRoleTag(sender, activeMode, roleTag, sizeof(roleTag), false, false);
		}

		if (vipTag[0] != '\0' || roleTag[0] != '\0')
		{
			char combined[PREFIX_LENGTH];
			FormatEx(combined, sizeof(combined), "%s%s%s",
				vipTag,
				(vipTag[0] != '\0' && roleTag[0] != '\0') ? " " : "",
				roleTag);

			if (value[0] != '\0')
			{
				Format(value, size, "%s %s", combined, value);
			}
			else
			{
				strcopy(value, size, combined);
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