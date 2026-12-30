#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <SteamWorks>
#include <smjansson>

#undef REQUIRE_EXTENSIONS
#include <accelerator>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.1.0"
#define DISCORD_TAG "\x04[Discord]\x01"

ConVar g_cvWebhookAnticheat;
ConVar g_cvWebhookEvents;
ConVar g_cvWebhookAdmin;
ConVar g_cvWebhookChat;
ConVar g_cvWebhookBlueprints;
ConVar g_cvBotToken;
ConVar g_cvChatChannelId;
ConVar g_cvStatusChannelId;
ConVar g_cvStatusInterval;
ConVar g_cvServerIp;
ConVar g_cvJoinUrl;
ConVar g_cvChatPollInterval;
ConVar g_cvCallAdminCooldown;
ConVar g_cvFastDLVerify;
ConVar g_cvDownloadUrl;
ConVar g_cvHostname;

float g_fLastCallAdmin[MAXPLAYERS + 1];
float g_fLastChatRelay[MAXPLAYERS + 1];
char g_sCurrentMap[PLATFORM_MAX_PATH];
char g_sLastDiscordMsgId[32];
char g_sStatusMsgId[32];
bool g_bCheckedBz2 = false;
bool g_bPollInFlight = false;
bool g_bStatusInFlight = false;
float g_fLastStatusPush = -999.0;
bool g_bReportedCrashesThisBoot = false;

public Plugin myinfo =
{
	name        = "Server Discord Webhooks & FastDL Verifier",
	author      = "TF2 Server Stack",
	description = "SteamWorks+SMJansson Discord webhooks (StAC, Events, Admin Alerts), !calladmin, and FastDL verifier",
	version     = PLUGIN_VERSION,
	url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	// Native compatible with StAC-tf2's <discord> include
	CreateNative("Discord_SendMessage", Native_DiscordSendMessage);
	CreateNative("Discord_SendAnticheat", Native_SendAnticheat);
	CreateNative("Discord_SendEvent", Native_SendEvent);
	CreateNative("Discord_SendAdminAlert", Native_SendAdminAlert);
	CreateNative("Discord_SendBlueprint", Native_SendBlueprint);

	RegPluginLibrary("server_discord");
	RegPluginLibrary("discord");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvWebhookAnticheat  = CreateConVar("sm_discord_webhook_anticheat", "", "Discord webhook URL for #anticheat-logs (StAC)", FCVAR_PROTECTED);
	g_cvWebhookEvents     = CreateConVar("sm_discord_webhook_events", "", "Discord webhook URL for #server-events (Boss Fights, mode changes)", FCVAR_PROTECTED);
	g_cvWebhookAdmin      = CreateConVar("sm_discord_webhook_admin", "", "Discord webhook URL for #admin-alerts (!calladmin, FastDL warnings)", FCVAR_PROTECTED);
	g_cvWebhookChat       = CreateConVar("sm_discord_webhook_chat", "", "Discord webhook URL for TF2 -> Discord chat relay", FCVAR_PROTECTED);
	g_cvWebhookBlueprints = CreateConVar("sm_discord_webhook_blueprints", "", "Discord webhook URL for #sandbox-blueprints", FCVAR_PROTECTED);
	g_cvBotToken          = CreateConVar("sm_discord_bot_token", "", "Discord Bot Token for chat bridge & live status embed", FCVAR_PROTECTED);
	g_cvChatChannelId     = CreateConVar("sm_discord_chat_channel_id", "", "Discord Channel ID for Discord -> TF2 chat bridge polling", FCVAR_PROTECTED);
	g_cvStatusChannelId   = CreateConVar("sm_discord_status_channel_id", "", "Discord Channel ID for the self-updating live server status embed", FCVAR_PROTECTED);
	g_cvStatusInterval    = CreateConVar("sm_discord_status_interval", "30.0", "Seconds between live Discord status embed updates", FCVAR_NONE, true, 15.0, true, 300.0);
	g_cvServerIp          = CreateConVar("sm_discord_server_ip", "51.161.180.242:27015", "Public IP:Port displayed in the live Discord status embed", FCVAR_NONE);
	g_cvJoinUrl           = CreateConVar("sm_discord_join_url", "https://merrymonkedas.github.io/tf2-server-repo/join.html", "HTTPS redirect URL for the Discord 'Join Server' button (leave empty to hide)", FCVAR_NONE);
	g_cvChatPollInterval  = CreateConVar("sm_discord_chat_poll_interval", "5.0", "Seconds between Discord -> TF2 chat polls", FCVAR_NONE, true, 3.0, true, 30.0);
	g_cvCallAdminCooldown = CreateConVar("sm_discord_calladmin_cooldown", "60.0", "Cooldown in seconds between !calladmin requests per player", FCVAR_NONE, true, 5.0, false);
	g_cvFastDLVerify      = CreateConVar("sm_fastdl_verify", "1", "Verify current map exists on sv_downloadurl on map start (0 = Off, 1 = On)", FCVAR_NONE, true, 0.0, true, 1.0);

	g_cvDownloadUrl = FindConVar("sv_downloadurl");
	g_cvHostname    = FindConVar("hostname");

	RegConsoleCmd("sm_calladmin", Command_CallAdmin, "Alert server admins on Discord: sm_calladmin <reason>");
	RegConsoleCmd("sm_report", Command_CallAdmin, "Alert server admins on Discord: sm_report <reason>");
	RegAdminCmd("sm_discord_test", Command_TestWebhooks, ADMFLAG_ROOT, "Send a test message to all configured Discord webhooks");
	RegAdminCmd("sm_discord_status_refresh", Command_RefreshStatus, ADMFLAG_GENERIC, "Force refresh the live Discord server status embed");

	LoadSavedStatusMessageId();

	CreateTimer(g_cvChatPollInterval.FloatValue, Timer_PollDiscordChat, _, TIMER_REPEAT);
	CreateTimer(g_cvStatusInterval.FloatValue, Timer_UpdateLiveStatus, _, TIMER_REPEAT);
}

public void OnConfigsExecuted()
{
	// Load private webhook config if present on server (never committed to git)
	if (FileExists("cfg/sourcemod/server_webhooks.cfg"))
	{
		ServerCommand("exec sourcemod/server_webhooks.cfg");
	}
	if (!g_bReportedCrashesThisBoot)
	{
		CreateTimer(4.0, Timer_CheckAcceleratorCrashes, _, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public void OnClientPutInServer(int client)
{
	g_fLastCallAdmin[client] = -999.0;
	g_fLastChatRelay[client] = -999.0;
	if (!IsFakeClient(client))
		ScheduleLiveStatusUpdate(3.0);
}

public void OnClientDisconnect(int client)
{
	if (IsClientInGame(client) && !IsFakeClient(client))
		ScheduleLiveStatusUpdate(3.0);
}

public void OnClientSayCommand_Post(int client, const char[] command, const char[] sArgs)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (!StrEqual(command, "say", false))
		return;

	if (sArgs[0] == '\0' || sArgs[0] == '!' || sArgs[0] == '/')
		return;

	char url[512];
	g_cvWebhookChat.GetString(url, sizeof(url));
	TrimString(url);
	if (url[0] == '\0')
		return;

	float now = GetGameTime();
	if (now - g_fLastChatRelay[client] < 1.5)
		return;
	g_fLastChatRelay[client] = now;

	char cleanMsg[256], cleanName[128];
	strcopy(cleanMsg, sizeof(cleanMsg), sArgs);
	GetClientName(client, cleanName, sizeof(cleanName));
	SanitizeDiscordText(cleanMsg, sizeof(cleanMsg));
	SanitizeDiscordText(cleanName, sizeof(cleanName));

	char content[384];
	FormatEx(content, sizeof(content), "**[TF2] %s:** %s", cleanName, cleanMsg);

	Handle root = json_object();
	json_object_set_new(root, "content", json_string(content));
	Handle allowed = json_object();
	Handle parse = json_array();
	json_object_set_new(allowed, "parse", parse);
	json_object_set_new(root, "allowed_mentions", allowed);

	char body[1024];
	json_dump(root, body, sizeof(body), 0, true);
	delete root;
	SendRawDiscordJson(url, body);
}

void SanitizeDiscordText(char[] text, int maxlen)
{
	TrimString(text);
	ReplaceString(text, maxlen, "@everyone", "@\xE2\x80\x8Beveryone", false);
	ReplaceString(text, maxlen, "@here", "@\xE2\x80\x8Bhere", false);
	ReplaceString(text, maxlen, "<@", "<@\xE2\x80\x8B");
	ReplaceString(text, maxlen, "`", "'");
	ReplaceString(text, maxlen, "\n", " ");
	ReplaceString(text, maxlen, "\r", " ");
}

public Action Timer_PollDiscordChat(Handle timer)
{
	if (g_bPollInFlight || CountHumanPlayers() <= 0)
		return Plugin_Continue;

	char token[256], channelId[64];
	g_cvBotToken.GetString(token, sizeof(token));
	g_cvChatChannelId.GetString(channelId, sizeof(channelId));
	TrimString(token);
	TrimString(channelId);
	if (token[0] == '\0' || channelId[0] == '\0')
		return Plugin_Continue;

	char url[256];
	if (g_sLastDiscordMsgId[0] != '\0')
		FormatEx(url, sizeof(url), "https://discord.com/api/v10/channels/%s/messages?after=%s&limit=5", channelId, g_sLastDiscordMsgId);
	else
		FormatEx(url, sizeof(url), "https://discord.com/api/v10/channels/%s/messages?limit=1", channelId);

	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodGET, url);
	if (req == null)
		return Plugin_Continue;

	char authHeader[300];
	FormatEx(authHeader, sizeof(authHeader), "Bot %s", token);
	SteamWorks_SetHTTPRequestHeaderValue(req, "Authorization", authHeader);
	SteamWorks_SetHTTPRequestHeaderValue(req, "User-Agent", "DiscordBot (https://github.com/MerryMonkedas/tf2-server-repo, 1.0)");
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 10);
	SteamWorks_SetHTTPCallbacks(req, OnDiscordPollComplete);
	if (SteamWorks_SendHTTPRequest(req))
		g_bPollInFlight = true;
	else
		delete req;

	return Plugin_Continue;
}

public void OnDiscordPollComplete(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode)
{
	g_bPollInFlight = false;
	if (bFailure || !bRequestSuccessful || eStatusCode != k_EHTTPStatusCode200OK)
	{
		static float s_fLastPollErrLog = -999.0;
		float now = GetEngineTime();
		if (now - s_fLastPollErrLog >= 60.0)
		{
			s_fLastPollErrLog = now;
			LogError("[Discord] Chat poll failed (failure=%d, ok=%d, HTTP %d) — check bot token, channel ID, and Message Content Intent.",
				bFailure ? 1 : 0, bRequestSuccessful ? 1 : 0, view_as<int>(eStatusCode));
		}
		delete hRequest;
		return;
	}

	int bodySize = 0;
	SteamWorks_GetHTTPResponseBodySize(hRequest, bodySize);
	if (bodySize <= 2 || bodySize > 32768)
	{
		delete hRequest;
		return;
	}

	char[] body = new char[bodySize + 1];
	SteamWorks_GetHTTPResponseBodyData(hRequest, body, bodySize);
	body[bodySize] = '\0';
	delete hRequest;

	Handle arr = json_load(body);
	if (arr == null || !json_is_array(arr))
	{
		delete arr;
		return;
	}

	int count = json_array_size(arr);
	bool isFirstSeed = (g_sLastDiscordMsgId[0] == '\0');

	// Discord returns newest-first; iterate oldest-first to preserve chat order.
	for (int i = count - 1; i >= 0; i--)
	{
		Handle msg = json_array_get(arr, i);
		if (msg == null)
			continue;

		char msgId[32];
		json_object_get_string(msg, "id", msgId, sizeof(msgId));
		if (msgId[0] != '\0')
			strcopy(g_sLastDiscordMsgId, sizeof(g_sLastDiscordMsgId), msgId);

		if (!isFirstSeed)
		{
			// Skip webhook/bot messages safely (normal users omit "bot" and "webhook_id" keys)
			Handle hWebhook = json_object_get(msg, "webhook_id");
			bool isWebhook = (hWebhook != null && json_is_string(hWebhook));
			delete hWebhook;

			Handle author = json_object_get(msg, "author");
			bool isBot = false;
			if (author != null)
			{
				Handle hBot = json_object_get(author, "bot");
				isBot = (hBot != null && json_is_true(hBot));
				delete hBot;
			}

			if (!isWebhook && !isBot && author != null)
			{
				char authorName[64], content[192];
				authorName[0] = '\0';
				content[0] = '\0';
				json_object_get_string(author, "username", authorName, sizeof(authorName));
				json_object_get_string(msg, "content", content, sizeof(content));
				SanitizeDiscordText(authorName, sizeof(authorName));
				SanitizeDiscordText(content, sizeof(content));

				if (content[0] != '\0')
				{
					if (StrEqual(content, "!status", false))
					{
						PostQuickStatusToChatWebhook();
					}
					else
					{
						PrintToChatAll("\x075865F2[Discord]\x01 \x0700D4FF%s\x01: %s", authorName, content);
					}
				}
			}
			delete author;
		}
		delete msg;
	}
	delete arr;
}

public void OnMapStart()
{
	GetCurrentMap(g_sCurrentMap, sizeof(g_sCurrentMap));
	g_bCheckedBz2 = false;

	if (g_cvFastDLVerify.BoolValue)
	{
		// Delay slightly so server_webhooks.cfg has executed
		CreateTimer(5.0, Timer_VerifyFastDL, _, TIMER_FLAG_NO_MAPCHANGE);
	}

	ScheduleLiveStatusUpdate(6.0);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	ScheduleLiveStatusUpdate(2.5);
	if (StrEqual(newMode, "boss", false) || StrContains(mapName, "boss_", false) == 0)
	{
		char desc[256];
		FormatEx(desc, sizeof(desc), "**Map:** `%s`\n**Players Online:** %d", mapName, CountHumanPlayers());
		SendEmbedToConVar(g_cvWebhookEvents, "Rare Boss Fight Triggered!", desc, 0x9B59B6);
	}
	else if (oldMode[0] != '\0' && !StrEqual(oldMode, newMode, false) && CountHumanPlayers() > 0)
	{
		char desc[256];
		FormatEx(desc, sizeof(desc), "**Mode:** `%s` -> `%s`\n**Map:** `%s`\n**Players Online:** %d", oldMode, newMode, mapName, CountHumanPlayers());
		SendEmbedToConVar(g_cvWebhookEvents, "Gamemode Switched", desc, 0x3498DB);
	}
}

public Action Command_CallAdmin(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!calladmin <reason>\x01", DISCORD_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	float cd = g_cvCallAdminCooldown.FloatValue;
	if (now - g_fLastCallAdmin[client] < cd)
	{
		PrintToChat(client, "%s Please wait %.0fs before calling an admin again.", DISCORD_TAG, cd - (now - g_fLastCallAdmin[client]));
		return Plugin_Handled;
	}

	char reason[256];
	GetCmdArgString(reason, sizeof(reason));
	TrimString(reason);
	if (reason[0] == '\0')
	{
		PrintToChat(client, "%s Please provide a reason: \x03!calladmin <reason>\x01", DISCORD_TAG);
		return Plugin_Handled;
	}

	char steamId[64], mode[32];
	GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));
	if (LibraryExists("server_core"))
		Core_GetActiveMode(mode, sizeof(mode));
	else
		strcopy(mode, sizeof(mode), "unknown");

	char desc[512];
	FormatEx(desc, sizeof(desc), "**Player:** %N (`%s`)\n**Map:** `%s` (`%s`)\n**Reason:** %s", client, steamId, g_sCurrentMap, mode, reason);

	if (SendEmbedToConVar(g_cvWebhookAdmin, "Admin Call (!calladmin)", desc, 0xE67E22))
	{
		g_fLastCallAdmin[client] = now;
		PrintToChat(client, "%s Your message has been sent to the admins on Discord.", DISCORD_TAG);
	}
	else
	{
		PrintToChat(client, "%s Admin alerts are not configured right now.", DISCORD_TAG);
	}
	return Plugin_Handled;
}

public Action Command_TestWebhooks(int client, int args)
{
	int sent = 0;
	if (SendEmbedToConVar(g_cvWebhookAnticheat, "Webhook Test (#anticheat-logs)", "StAC-tf2 anticheat webhook is connected!", 0x2ECC71))
		sent++;
	if (SendEmbedToConVar(g_cvWebhookEvents, "Webhook Test (#server-events)", "Server events webhook is connected!", 0x3498DB))
		sent++;
	if (SendEmbedToConVar(g_cvWebhookAdmin, "Webhook Test (#admin-alerts)", "Admin alerts & FastDL verifier webhook is connected!", 0xF39C12))
		sent++;
	if (SendEmbedToConVar(g_cvWebhookBlueprints, "Webhook Test (#sandbox-blueprints)", "Sandbox Blueprints webhook is connected!", 0x1ABC9C))
		sent++;

	PushLiveStatusEmbed(true);
	ReplyToCommand(client, "[Discord] Sent test embeds to %d configured webhook(s) and refreshed live status.", sent);
	return Plugin_Handled;
}

public Action Command_RefreshStatus(int client, int args)
{
	PushLiveStatusEmbed(true);
	ReplyToCommand(client, "[Discord] Triggered live server status embed refresh.");
	return Plugin_Handled;
}

// =========================================================================
// Live Server Status Embed (Auto-Updating PATCH in-place)
// =========================================================================

void LoadSavedStatusMessageId()
{
	g_sStatusMsgId[0] = '\0';
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/discord_status_msg.txt");
	File f = OpenFile(path, "r");
	if (f == null)
		return;

	char line[64];
	if (f.ReadLine(line, sizeof(line)))
	{
		TrimString(line);
		strcopy(g_sStatusMsgId, sizeof(g_sStatusMsgId), line);
	}
	delete f;
}

void SaveStatusMessageId(const char[] msgId)
{
	strcopy(g_sStatusMsgId, sizeof(g_sStatusMsgId), msgId);
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/discord_status_msg.txt");
	File f = OpenFile(path, "w");
	if (f == null)
		return;

	f.WriteLine("%s", g_sStatusMsgId);
	delete f;
}

void ScheduleLiveStatusUpdate(float delay)
{
	CreateTimer(delay, Timer_DelayedStatusUpdate, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_DelayedStatusUpdate(Handle timer)
{
	PushLiveStatusEmbed(false);
	return Plugin_Stop;
}

public Action Timer_UpdateLiveStatus(Handle timer)
{
	PushLiveStatusEmbed(false);
	return Plugin_Continue;
}

void FormatActiveModeDisplay(char[] outBuf, int maxlen)
{
	char mode[32];
	mode[0] = '\0';
	if (LibraryExists("server_core"))
		Core_GetActiveMode(mode, sizeof(mode));

	if (StrEqual(mode, "sandbox", false))        strcopy(outBuf, maxlen, "TF2Sandbox");
	else if (StrEqual(mode, "dodgeball", false)) strcopy(outBuf, maxlen, "TF2 Dodgeball");
	else if (StrEqual(mode, "deathrun", false))  strcopy(outBuf, maxlen, "TF2 Deathrun");
	else if (StrEqual(mode, "prophunt", false))  strcopy(outBuf, maxlen, "TF2 Prop Hunt");
	else if (StrEqual(mode, "vsh", false))       strcopy(outBuf, maxlen, "Versus Saxton Hale");
	else if (StrEqual(mode, "jailbreak", false)) strcopy(outBuf, maxlen, "TF2 Jailbreak");
	else if (StrEqual(mode, "boss", false))      strcopy(outBuf, maxlen, "TF2 Boss Fight");
	else if (StrEqual(mode, "microtf2", false))  strcopy(outBuf, maxlen, "WarioWare TF2");
	else if (StrEqual(mode, "zi", false))        strcopy(outBuf, maxlen, "Zombie Infection");
	else if (StrEqual(mode, "smashbros", false)) strcopy(outBuf, maxlen, "Super Smash Bros");
	else if (StrEqual(mode, "bowling", false))   strcopy(outBuf, maxlen, "TF2 Bowling");
	else if (StrEqual(mode, "surf", false))      strcopy(outBuf, maxlen, "TF2 Surf");
	else if (StrEqual(mode, "x10", false))       strcopy(outBuf, maxlen, "TF2 x10");
	else                                         strcopy(outBuf, maxlen, "Casual / Multi-Mode");

	ConVar cvX10 = FindConVar("tf2x10_enabled");
	if (cvX10 != null && cvX10.BoolValue && !StrEqual(mode, "x10", false))
		StrCat(outBuf, maxlen, " [x10]");

	ConVar cvRand = FindConVar("randomizer_enabled");
	if (cvRand != null && cvRand.BoolValue)
		StrCat(outBuf, maxlen, " [Randomizer]");
}

void BuildLiveStatusPayload(char[] outJson, int maxlen)
{
	char hostname[128], modeDisp[64], serverIp[64];
	if (g_cvHostname != null)
		g_cvHostname.GetString(hostname, sizeof(hostname));
	else
		strcopy(hostname, sizeof(hostname), "TF2 Multi-Mode Server");

	FormatActiveModeDisplay(modeDisp, sizeof(modeDisp));
	g_cvServerIp.GetString(serverIp, sizeof(serverIp));
	TrimString(serverIp);

	int humans = CountHumanPlayers();
	char playersLine[32];
	FormatEx(playersLine, sizeof(playersLine), "%d / %d", humans, MaxClients);

	char playerNames[512];
	playerNames[0] = '\0';
	int listed = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		char pName[64];
		GetClientName(i, pName, sizeof(pName));
		SanitizeDiscordText(pName, sizeof(pName));
		if (listed > 0)
			StrCat(playerNames, sizeof(playerNames), ", ");
		StrCat(playerNames, sizeof(playerNames), pName);
		listed++;
		if (listed >= 16)
		{
			if (humans > listed)
			{
				char more[32];
				FormatEx(more, sizeof(more), " (+%d more)", humans - listed);
				StrCat(playerNames, sizeof(playerNames), more);
			}
			break;
		}
	}
	if (playerNames[0] == '\0')
		strcopy(playerNames, sizeof(playerNames), "*No players online — hop in!*");

	char mapField[128], connectField[192], updatedField[64];
	FormatEx(mapField, sizeof(mapField), "`%s`", g_sCurrentMap);
	FormatEx(connectField, sizeof(connectField), "```connect %s```", serverIp);
	FormatEx(updatedField, sizeof(updatedField), "<t:%d:R>", GetTime());

	Handle root = json_object();
	Handle embeds = json_array();
	Handle embed = json_object();
	Handle fields = json_array();
	Handle footer = json_object();

	json_object_set_new(embed, "title", json_string(hostname));
	json_object_set_new(embed, "color", json_integer((humans > 0) ? 0x2ECC71 : 0x3498DB));

	AddEmbedField(fields, "Status", (humans > 0) ? "Online (Active)" : "Online (Ready)", true);
	AddEmbedField(fields, "Gamemode", modeDisp, true);
	AddEmbedField(fields, "Players", playersLine, true);
	AddEmbedField(fields, "Current Map", mapField, true);
	AddEmbedField(fields, "Last Updated", updatedField, true);
	AddEmbedField(fields, "Online Players", playerNames, false);
	AddEmbedField(fields, "Console Connect", connectField, false);

	json_object_set_new(embed, "fields", fields);
	json_object_set_new(footer, "text", json_string("Auto-updates live • Type !status in chat bridge anytime"));
	json_object_set_new(embed, "footer", footer);
	json_array_append_new(embeds, embed);
	json_object_set_new(root, "embeds", embeds);

	// Real clickable Discord Link Buttons underneath the embed
	Handle components = json_array();
	Handle actionRow = json_object();
	Handle rowButtons = json_array();
	json_object_set_new(actionRow, "type", json_integer(1));

	char joinUrl[256];
	g_cvJoinUrl.GetString(joinUrl, sizeof(joinUrl));
	TrimString(joinUrl);
	if (StrContains(joinUrl, "https://", false) == 0 || StrContains(joinUrl, "http://", false) == 0)
	{
		Handle btnJoin = json_object();
		json_object_set_new(btnJoin, "type", json_integer(2));
		json_object_set_new(btnJoin, "style", json_integer(5)); // Link button
		json_object_set_new(btnJoin, "label", json_string("Join Server"));
		json_object_set_new(btnJoin, "url", json_string(joinUrl));
		json_array_append_new(rowButtons, btnJoin);
	}

	Handle btnGroup = json_object();
	json_object_set_new(btnGroup, "type", json_integer(2));
	json_object_set_new(btnGroup, "style", json_integer(5)); // Link button
	json_object_set_new(btnGroup, "label", json_string("Steam Group"));
	json_object_set_new(btnGroup, "url", json_string("https://steamcommunity.com/groups/MonkedasMultiMode"));
	json_array_append_new(rowButtons, btnGroup);

	json_object_set_new(actionRow, "components", rowButtons);
	json_array_append_new(components, actionRow);
	json_object_set_new(root, "components", components);

	json_dump(root, outJson, maxlen, 0, true);
	delete root;
}

void AddEmbedField(Handle fieldsArray, const char[] name, const char[] value, bool isInline)
{
	Handle f = json_object();
	json_object_set_new(f, "name", json_string(name));
	json_object_set_new(f, "value", json_string(value));
	json_object_set_new(f, "inline", json_boolean(isInline));
	json_array_append_new(fieldsArray, f);
}

void PostQuickStatusToChatWebhook()
{
	char url[512];
	g_cvWebhookChat.GetString(url, sizeof(url));
	TrimString(url);
	if (url[0] == '\0')
		return;

	char body[4096];
	BuildLiveStatusPayload(body, sizeof(body));
	SendRawDiscordJson(url, body);
}

void PushLiveStatusEmbed(bool force)
{
	if (g_bStatusInFlight)
		return;

	float now = GetEngineTime();
	if (!force && (now - g_fLastStatusPush) < 5.0)
		return;

	char token[256], channelId[64];
	g_cvBotToken.GetString(token, sizeof(token));
	g_cvStatusChannelId.GetString(channelId, sizeof(channelId));
	TrimString(token);
	TrimString(channelId);
	if (token[0] == '\0' || channelId[0] == '\0')
		return;

	char url[256];
	bool isPatch = (g_sStatusMsgId[0] != '\0');
	if (isPatch)
		FormatEx(url, sizeof(url), "https://discord.com/api/v10/channels/%s/messages/%s", channelId, g_sStatusMsgId);
	else
		FormatEx(url, sizeof(url), "https://discord.com/api/v10/channels/%s/messages", channelId);

	Handle req = SteamWorks_CreateHTTPRequest(isPatch ? k_EHTTPMethodPATCH : k_EHTTPMethodPOST, url);
	if (req == null)
		return;

	char body[4096];
	BuildLiveStatusPayload(body, sizeof(body));

	char authHeader[300];
	FormatEx(authHeader, sizeof(authHeader), "Bot %s", token);
	SteamWorks_SetHTTPRequestHeaderValue(req, "Authorization", authHeader);
	SteamWorks_SetHTTPRequestHeaderValue(req, "User-Agent", "DiscordBot (https://github.com/MerryMonkedas/tf2-server-repo, 1.1)");
	SteamWorks_SetHTTPRequestRawPostBody(req, "application/json", body, strlen(body));
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 15);
	SteamWorks_SetHTTPRequestContextValue(req, isPatch ? 1 : 0);
	SteamWorks_SetHTTPCallbacks(req, OnDiscordStatusUpdateComplete);

	if (SteamWorks_SendHTTPRequest(req))
	{
		g_bStatusInFlight = true;
		g_fLastStatusPush = now;
	}
	else
	{
		delete req;
	}
}

public void OnDiscordStatusUpdateComplete(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode, any wasPatch)
{
	g_bStatusInFlight = false;

	if (bFailure || !bRequestSuccessful)
	{
		delete hRequest;
		return;
	}

	// If someone deleted the pinned status message in Discord, clear saved ID so next tick posts a fresh one
	if (wasPatch && eStatusCode == k_EHTTPStatusCode404NotFound)
	{
		SaveStatusMessageId("");
		delete hRequest;
		return;
	}

	if (!wasPatch && (eStatusCode == k_EHTTPStatusCode200OK || eStatusCode == k_EHTTPStatusCode201Created))
	{
		int bodySize = 0;
		SteamWorks_GetHTTPResponseBodySize(hRequest, bodySize);
		if (bodySize > 2 && bodySize < 16384)
		{
			char[] resp = new char[bodySize + 1];
			SteamWorks_GetHTTPResponseBodyData(hRequest, resp, bodySize);
			resp[bodySize] = '\0';

			Handle obj = json_load(resp);
			if (obj != null && json_is_object(obj))
			{
				char msgId[32];
				json_object_get_string(obj, "id", msgId, sizeof(msgId));
				if (msgId[0] != '\0')
					SaveStatusMessageId(msgId);
			}
			delete obj;
		}
	}
	else if (eStatusCode != k_EHTTPStatusCode200OK && eStatusCode != k_EHTTPStatusCode201Created && eStatusCode != k_EHTTPStatusCode204NoContent)
	{
		LogError("[Discord] Live status embed %s failed (HTTP %d) — check sm_discord_status_channel_id & bot Send Messages permission.",
			wasPatch ? "PATCH" : "POST", view_as<int>(eStatusCode));
	}

	delete hRequest;
}

// =========================================================================
// FastDL Verifier
// =========================================================================

public Action Timer_VerifyFastDL(Handle timer)
{
	if (g_cvDownloadUrl == null)
		return Plugin_Stop;

	char baseUrl[256];
	g_cvDownloadUrl.GetString(baseUrl, sizeof(baseUrl));
	TrimString(baseUrl);
	if (baseUrl[0] == '\0')
		return Plugin_Stop;

	// Strip trailing slash
	int len = strlen(baseUrl);
	if (len > 0 && baseUrl[len - 1] == '/')
		baseUrl[len - 1] = '\0';

	// Check maps/<map>.bsp.bz2 first
	g_bCheckedBz2 = true;
	char checkUrl[512];
	FormatEx(checkUrl, sizeof(checkUrl), "%s/maps/%s.bsp.bz2", baseUrl, g_sCurrentMap);
	StartFastDLHeadRequest(checkUrl, false);
	return Plugin_Stop;
}

void StartFastDLHeadRequest(const char[] url, bool isFallbackBsp)
{
	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodHEAD, url);
	if (req == null)
		return;

	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 10);
	SteamWorks_SetHTTPRequestContextValue(req, isFallbackBsp ? 1 : 0);
	SteamWorks_SetHTTPCallbacks(req, OnFastDLHeadComplete);
	if (!SteamWorks_SendHTTPRequest(req))
		delete req;
}

public void OnFastDLHeadComplete(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode, any isFallbackBsp)
{
	delete hRequest;

	if (!bFailure && bRequestSuccessful && eStatusCode == k_EHTTPStatusCode200OK)
		return;

	if (!isFallbackBsp && g_bCheckedBz2)
	{
		// Try uncompressed .bsp as fallback before alerting
		char baseUrl[256];
		g_cvDownloadUrl.GetString(baseUrl, sizeof(baseUrl));
		TrimString(baseUrl);
		int len = strlen(baseUrl);
		if (len > 0 && baseUrl[len - 1] == '/')
			baseUrl[len - 1] = '\0';

		char checkUrl[512];
		FormatEx(checkUrl, sizeof(checkUrl), "%s/maps/%s.bsp", baseUrl, g_sCurrentMap);
		StartFastDLHeadRequest(checkUrl, true);
		return;
	}

	char logPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, logPath, sizeof(logPath), "logs/fastdl_missing.log");
	LogToFile(logPath, "Missing FastDL map asset: maps/%s.bsp(.bz2) (HTTP %d)", g_sCurrentMap, view_as<int>(eStatusCode));

	char desc[256];
	FormatEx(desc, sizeof(desc), "Map `maps/%s.bsp(.bz2)` was not found on FastDL (`HTTP %d`). Players without this map may fail to download it.", g_sCurrentMap, view_as<int>(eStatusCode));
	SendEmbedToConVar(g_cvWebhookAdmin, "FastDL Missing Map Asset", desc, 0xE74C3C);
}

// =========================================================================
// Natives & HTTP Delivery
// =========================================================================

public int Native_DiscordSendMessage(Handle plugin, int numParams)
{
	char webhookKey[64], payload[4096];
	GetNativeString(1, webhookKey, sizeof(webhookKey));
	GetNativeString(2, payload, sizeof(payload));

	ConVar target = g_cvWebhookAdmin;
	if (StrEqual(webhookKey, "stac", false) || StrEqual(webhookKey, "anticheat", false))
		target = g_cvWebhookAnticheat;
	else if (StrEqual(webhookKey, "events", false))
		target = g_cvWebhookEvents;

	char url[512];
	target.GetString(url, sizeof(url));
	TrimString(url);
	if (url[0] == '\0')
		return 0;

	// If payload is already raw JSON (e.g. StAC embed JSON), send directly; otherwise wrap as content
	TrimString(payload);
	if (payload[0] == '{')
	{
		SendRawDiscordJson(url, payload);
	}
	else
	{
		SendEmbedToConVar(target, "Server Notice", payload, 0x95A5A6);
	}
	return 1;
}

public int Native_SendAnticheat(Handle plugin, int numParams)
{
	char title[128], desc[1024];
	GetNativeString(1, title, sizeof(title));
	GetNativeString(2, desc, sizeof(desc));
	int color = GetNativeCell(3);
	return SendEmbedToConVar(g_cvWebhookAnticheat, title, desc, color) ? 1 : 0;
}

public int Native_SendEvent(Handle plugin, int numParams)
{
	char title[128], desc[1024];
	GetNativeString(1, title, sizeof(title));
	GetNativeString(2, desc, sizeof(desc));
	int color = GetNativeCell(3);
	return SendEmbedToConVar(g_cvWebhookEvents, title, desc, color) ? 1 : 0;
}

public int Native_SendAdminAlert(Handle plugin, int numParams)
{
	char title[128], desc[1024];
	GetNativeString(1, title, sizeof(title));
	GetNativeString(2, desc, sizeof(desc));
	int color = GetNativeCell(3);
	return SendEmbedToConVar(g_cvWebhookAdmin, title, desc, color) ? 1 : 0;
}

public int Native_SendBlueprint(Handle plugin, int numParams)
{
	char title[128], desc[1024];
	GetNativeString(1, title, sizeof(title));
	GetNativeString(2, desc, sizeof(desc));
	int color = GetNativeCell(3);
	return SendEmbedToConVar(g_cvWebhookBlueprints, title, desc, color) ? 1 : 0;
}

bool SendEmbedToConVar(ConVar cvUrl, const char[] title, const char[] description, int color)
{
	if (cvUrl == null)
		return false;

	char url[512];
	cvUrl.GetString(url, sizeof(url));
	TrimString(url);
	if (url[0] == '\0')
		return false;

	char hostname[128];
	if (g_cvHostname != null)
		g_cvHostname.GetString(hostname, sizeof(hostname));
	else
		strcopy(hostname, sizeof(hostname), "TF2 Server");

	Handle root = json_object();
	Handle embeds = json_array();
	Handle embed = json_object();
	Handle footer = json_object();

	json_object_set_new(embed, "title", json_string(title));
	json_object_set_new(embed, "description", json_string(description));
	json_object_set_new(embed, "color", json_integer(color));
	json_object_set_new(footer, "text", json_string(hostname));
	json_object_set_new(embed, "footer", footer);
	json_array_append_new(embeds, embed);
	json_object_set_new(root, "embeds", embeds);

	char body[4096];
	json_dump(root, body, sizeof(body), 0, true);
	delete root;

	SendRawDiscordJson(url, body);
	return true;
}

void SendRawDiscordJson(const char[] url, const char[] jsonBody)
{
	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodPOST, url);
	if (req == null)
		return;

	SteamWorks_SetHTTPRequestRawPostBody(req, "application/json", jsonBody, strlen(jsonBody));
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 15);
	SteamWorks_SetHTTPCallbacks(req, OnDiscordPostComplete);
	if (!SteamWorks_SendHTTPRequest(req))
		delete req;
}

public void OnDiscordPostComplete(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode)
{
	if (bFailure || !bRequestSuccessful || (eStatusCode != k_EHTTPStatusCode204NoContent && eStatusCode != k_EHTTPStatusCode200OK))
	{
		LogError("[Discord] Webhook POST failed (HTTP %d)", view_as<int>(eStatusCode));
	}
	delete hRequest;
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

// =========================================================================
// Accelerator Crash Report -> #admin-alerts Discord Webhook
// =========================================================================

public void Accelerator_OnDoneUploadingCrashes()
{
	if (!g_bReportedCrashesThisBoot)
	{
		CreateTimer(2.0, Timer_CheckAcceleratorCrashes, _, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_CheckAcceleratorCrashes(Handle timer)
{
	TryReportAcceleratorCrashes();
	return Plugin_Stop;
}

void TryReportAcceleratorCrashes()
{
	if (g_bReportedCrashesThisBoot)
		return;

	if (GetFeatureStatus(FeatureType_Native, "Accelerator_IsDoneUploadingCrashes") != FeatureStatus_Available)
		return;

	if (!Accelerator_IsDoneUploadingCrashes())
		return;

	int count = Accelerator_GetUploadedCrashCount();
	if (count <= 0)
	{
		g_bReportedCrashesThisBoot = true;
		return;
	}

	// Wait if server_webhooks.cfg hasn't populated the admin webhook yet
	char url[64];
	if (g_cvWebhookAdmin == null)
		return;
	g_cvWebhookAdmin.GetString(url, sizeof(url));
	TrimString(url);
	if (url[0] == '\0')
		return;

	g_bReportedCrashesThisBoot = true;

	char desc[1024], resp[256], line[320], crashId[64];
	FormatEx(desc, sizeof(desc), "**Accelerator uploaded %d crash dump(s) on server startup:**\n", count);

	for (int i = 0; i < count; i++)
	{
		resp[0] = '\0';
		Accelerator_GetCrashHTTPResponse(i, resp, sizeof(resp));
		TrimString(resp);

		// Throttle returns e.g. "Crash ID: XXXX-XXXX-XXXX" or a raw ID / URL
		crashId[0] = '\0';
		int idPos = StrContains(resp, "Crash ID:", false);
		if (idPos != -1)
		{
			strcopy(crashId, sizeof(crashId), resp[idPos + 9]);
			TrimString(crashId);
			int sp = FindCharInString(crashId, ' ');
			if (sp != -1) crashId[sp] = '\0';
			int nl = FindCharInString(crashId, '\n');
			if (nl != -1) crashId[nl] = '\0';
			int cr = FindCharInString(crashId, '\r');
			if (cr != -1) crashId[cr] = '\0';
		}

		if (crashId[0] != '\0')
			FormatEx(line, sizeof(line), "\n• **Crash #%d:** https://crash.limetech.org/%s", i + 1, crashId);
		else if (StrContains(resp, "http", false) == 0)
			FormatEx(line, sizeof(line), "\n• **Crash #%d:** %s", i + 1, resp);
		else if (resp[0] != '\0')
			FormatEx(line, sizeof(line), "\n• **Crash #%d:** `%s` (https://crash.limetech.org/)", i + 1, resp);
		else
			FormatEx(line, sizeof(line), "\n• **Crash #%d:** Uploaded (check https://crash.limetech.org/)", i + 1);

		StrCat(desc, sizeof(desc), line);
	}

	SendEmbedToConVar(g_cvWebhookAdmin, "Server Crash Report (Accelerator)", desc, 0xE74C3C);
	LogMessage("[Discord] Forwarded %d Accelerator crash report(s) to #admin-alerts.", count);
}
