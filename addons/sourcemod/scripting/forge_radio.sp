#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <dimensions>
#include <server_core>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.2.0"
#define RADIO_TAG "\x0700E5FF[Forge Radio]\x01"
#define RADIO_BASE_URL "https://merrymonkedas.github.io/tf2-server-repo/radio.html"

ConVar g_cvProxRange;
ConVar g_cvRadioBaseUrl;

// Proximity Voice & Walkie-Talkie Radio state
bool g_bProxVoice[MAXPLAYERS + 1];
int g_iRadioFreq[MAXPLAYERS + 1];      // 0 = off, otherwise freq * 10 (e.g. 1015 = 101.5 FM)
bool g_bOpusMuted[MAXPLAYERS + 1];
Handle g_hProxTimer = null;

// Live YouTube Music request state (feeds both in-game Opus voice daemon & docs/radio.html)
char g_sCurrentVideoId[24];
char g_sCurrentTitle[128];
char g_sCurrentRequester[64];
int g_iCurrentRequesterUserId = 0;
int g_iCurrentStartTime = 0;

Handle g_hDjPollTimer = null;
float g_fDjRequestTime = 0.0;
float g_fNextPlayCooldown[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "Forge Radio, Live YouTube Opus DJ & 3D Proximity Voice",
	author = "The Forge",
	description = "In-game YouTube Music Opus DJ (!play / !stopmusic), 3D Proximity Voice (!proxvoice), Walkie-Talkie channels & Web Hub (!radio)",
	version = PLUGIN_VERSION,
	url = ""
};

bool IsForgeVoiceReady()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgeVoice_PlayFile") == FeatureStatus_Available);
}

bool IsForgeTransmitReady()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgeNative_GetTransmitStats") == FeatureStatus_Available);
}

public void OnPluginStart()
{
	CreateConVar("sm_forge_radio_version", PLUGIN_VERSION, "Forge Radio version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvProxRange = CreateConVar("sm_proxvoice_range", "1200.0", "3D Proximity Voice hearing range in Hammer units.", FCVAR_NONE, true, 250.0, true, 5000.0);
	g_cvRadioBaseUrl = CreateConVar("sm_forge_radio_url", RADIO_BASE_URL, "Live GitHub Pages Radio URL for YouTube Music playback.");

	RegConsoleCmd("sm_radio", Command_Radio, "Open Forge Radio & Walkie-Talkie menu: !radio [freq|off|mute|open]");
	RegConsoleCmd("sm_dj", Command_Play, "Play any song in-game via Opus voice: !dj <song name or SoundCloud/YouTube URL>");
	RegConsoleCmd("sm_song", Command_Play, "Play any song in-game via Opus voice: !song <song name or SoundCloud/YouTube URL>");
	RegConsoleCmd("sm_music", Command_Radio, "Open Forge Live Music & Radio Hub");
	RegConsoleCmd("sm_stopmusic", Command_StopMusic, "Stop the currently playing in-game music track");
	RegConsoleCmd("sm_skip", Command_StopMusic, "Stop the currently playing in-game music track");
	RegConsoleCmd("sm_proxvoice", Command_ProxVoice, "Toggle 3D Proximity Voice chat");
	RegConsoleCmd("sm_prox", Command_ProxVoice, "Toggle 3D Proximity Voice chat");

	RegAdminCmd("sm_voiceplay", Command_VoicePlay, ADMFLAG_GENERIC, "Stream a local .wav/.pcm file from data/forge_audio/ via Opus voice: !voiceplay <file> [loop]");
	RegAdminCmd("sm_voicestop", Command_VoiceStop, ADMFLAG_GENERIC, "Stop active Opus voice stream");
	RegAdminCmd("sm_voiceudp", Command_VoiceUDP, ADMFLAG_GENERIC, "Start local UDP 24kHz mono PCM listener for live Opus streaming: !voiceudp [port]");
	RegAdminCmd("sm_voicegain", Command_VoiceGain, ADMFLAG_GENERIC, "Set Opus voice stream volume gain (0.0-2.0): !voicegain <gain>");
	RegAdminCmd("sm_dimdebug", Command_DimDebug, ADMFLAG_GENERIC, "Inspect forge_native C++ CheckTransmit stats");

	char audioDir[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, audioDir, sizeof(audioDir), "data/forge_audio");
	if (!DirExists(audioDir))
		CreateDirectory(audioDir, 511);

	for (int i = 1; i <= MaxClients; i++)
	{
		g_bProxVoice[i] = false;
		g_iRadioFreq[i] = 0;
		g_bOpusMuted[i] = false;
		g_fNextPlayCooldown[i] = 0.0;
	}

	g_hProxTimer = CreateTimer(0.25, Timer_ProxVoiceTick, _, TIMER_REPEAT);
	SyncSourceTvSenderSlot();
}

void SyncSourceTvSenderSlot()
{
	if (GetFeatureStatus(FeatureType_Native, "ForgeVoice_SetSenderSlot") != FeatureStatus_Available)
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientSourceTV(i))
		{
			ForgeVoice_SetSenderSlot(i);
			return;
		}
	}
	ForgeVoice_SetSenderSlot(0);
}

public void OnMapStart()
{
	SyncSourceTvSenderSlot();
}

public void OnPluginEnd()
{
	delete g_hProxTimer;
	delete g_hDjPollTimer;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
			continue;
		for (int j = 1; j <= MaxClients; j++)
		{
			if (i != j && IsClientInGame(j))
				SetListenOverride(i, j, Listen_Default);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_bProxVoice[client] = false;
	g_iRadioFreq[client] = 0;
	g_bOpusMuted[client] = false;
	g_fNextPlayCooldown[client] = 0.0;
	if (IsClientSourceTV(client))
		SyncSourceTvSenderSlot();
	if (IsForgeVoiceReady())
		ForgeVoice_SetClientMute(client, false);
}

public void OnClientDisconnect(int client)
{
	g_bProxVoice[client] = false;
	g_iRadioFreq[client] = 0;
	g_bOpusMuted[client] = false;
}

// =========================================================================
// 3D Proximity Voice + Walkie-Talkie Radio Frequencies
// =========================================================================

public Action Timer_ProxVoiceTick(Handle timer)
{
	bool anyProx = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bProxVoice[i] && IsClientInGame(i))
		{
			anyProx = true;
			break;
		}
	}
	if (!anyProx)
		return Plugin_Continue;

	float rangeSq = g_cvProxRange.FloatValue;
	rangeSq *= rangeSq;
	bool hasDims = LibraryExists("dimensions");

	float pos[MAXPLAYERS + 1][3];
	bool valid[MAXPLAYERS + 1];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			GetClientAbsOrigin(i, pos[i]);
			valid[i] = true;
		}
	}

	for (int listener = 1; listener <= MaxClients; listener++)
	{
		if (!valid[listener] || !g_bProxVoice[listener])
			continue;

		for (int speaker = 1; speaker <= MaxClients; speaker++)
		{
			if (listener == speaker || !valid[speaker])
				continue;

			if (hasDims && Dim_GetClientDimension(listener) != Dim_GetClientDimension(speaker))
			{
				SetListenOverride(listener, speaker, Listen_No);
				continue;
			}

			if (g_iRadioFreq[listener] > 0 && g_iRadioFreq[listener] == g_iRadioFreq[speaker])
			{
				SetListenOverride(listener, speaker, Listen_Yes);
				continue;
			}

			float dSq = GetVectorDistance(pos[listener], pos[speaker], true);
			SetListenOverride(listener, speaker, (dSq <= rangeSq) ? Listen_Yes : Listen_No);
		}
	}
	return Plugin_Continue;
}

public Action Command_ProxVoice(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bProxVoice[client] = !g_bProxVoice[client];
	if (!g_bProxVoice[client])
	{
		for (int j = 1; j <= MaxClients; j++)
		{
			if (j != client && IsClientInGame(j))
				SetListenOverride(client, j, Listen_Default);
		}
		PrintToChat(client, "%s 3D Proximity Voice \x07FF5555disabled\x01 (back to normal voice).", RADIO_TAG);
	}
	else
	{
		PrintToChat(client, "%s 3D Proximity Voice \x0755FF55enabled\x01 (range %.0f HU). Use \x03!radio <freq>\x01 to talk across the map!", RADIO_TAG, g_cvProxRange.FloatValue);
	}
	return Plugin_Handled;
}

// =========================================================================
// Live In-Game YouTube Opus DJ (!play) + Companion Web Hub (!radio)
// =========================================================================

bool ExtractYouTubeVideoId(const char[] input, char[] outId, int maxlen)
{
	outId[0] = '\0';
	char s[256];
	strcopy(s, sizeof(s), input);
	TrimString(s);

	int start = -1;
	int pos = StrContains(s, "v=", false);
	if (pos != -1)
		start = pos + 2;
	else if ((pos = StrContains(s, "youtu.be/", false)) != -1)
		start = pos + 9;
	else if ((pos = StrContains(s, "/shorts/", false)) != -1)
		start = pos + 8;
	else if ((pos = StrContains(s, "/embed/", false)) != -1)
		start = pos + 7;
	else if (strlen(s) == 11 && StrContains(s, " ") == -1)
		start = 0;

	if (start < 0)
		return false;

	int len = 0;
	for (int i = start; s[i] != '\0' && len < 11 && len < maxlen - 1; i++)
	{
		char c = s[i];
		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_')
			outId[len++] = c;
		else
			break;
	}
	outId[len] = '\0';
	return (len == 11);
}

void BuildSyncedRadioUrl(char[] outUrl, int maxlen)
{
	char base[192];
	g_cvRadioBaseUrl.GetString(base, sizeof(base));
	if (g_sCurrentVideoId[0] != '\0')
	{
		int elapsed = GetTime() - g_iCurrentStartTime;
		if (elapsed < 0) elapsed = 0;
		Format(outUrl, maxlen, "%s?v=%s&t=%d", base, g_sCurrentVideoId, elapsed);
	}
	else
	{
		strcopy(outUrl, maxlen, base);
	}
}

void OpenLiveRadioForClient(int client)
{
	char url[320];
	BuildSyncedRadioUrl(url, sizeof(url));

	KeyValues kv = new KeyValues("data");
	kv.SetString("title", "[AU] The Forge — Live Music Hub");
	kv.SetNum("type", MOTDPANEL_TYPE_URL);
	kv.SetString("msg", url);
	kv.SetNum("customsvr", 1);
	ShowVGUIPanel(client, "info", kv, true);
	delete kv;

	PrintToChat(client, "%s Web Music Hub: \x0755FF55%s\x01", RADIO_TAG, url);
	PrintToConsole(client, "[Forge Radio] Open in browser for HD stereo playback: %s", url);
}

public Action Command_Play(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!dj <song name or URL>\x01 (streams directly in-game via Opus voice!)", RADIO_TAG);
		PrintToChat(client, "%s Use \x03!radio mute\x01 to mute music, or \x03!stopmusic\x01 to stop.", RADIO_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	float now = GetEngineTime();
	if (!isAdmin && now < g_fNextPlayCooldown[client])
	{
		PrintToChat(client, "%s Please wait %.0f seconds before requesting another track.", RADIO_TAG, g_fNextPlayCooldown[client] - now);
		return Plugin_Handled;
	}

	char rawQuery[256];
	GetCmdArgString(rawQuery, sizeof(rawQuery));
	StripQuotes(rawQuery);
	TrimString(rawQuery);
	if (rawQuery[0] == '\0')
		return Plugin_Handled;

	// Strip newlines/control chars for clean trigger file handoff
	ReplaceString(rawQuery, sizeof(rawQuery), "\n", " ");
	ReplaceString(rawQuery, sizeof(rawQuery), "\r", " ");

	char vid[24];
	if (ExtractYouTubeVideoId(rawQuery, vid, sizeof(vid)))
		strcopy(g_sCurrentVideoId, sizeof(g_sCurrentVideoId), vid);
	else
		g_sCurrentVideoId[0] = '\0';

	GetClientName(client, g_sCurrentRequester, sizeof(g_sCurrentRequester));
	g_iCurrentRequesterUserId = GetClientUserId(client);
	g_sCurrentTitle[0] = '\0';
	g_fNextPlayCooldown[client] = now + 8.0;

	// Write request trigger for host forge_dj_daemon.py (shared Pterodactyl volume)
	char trigPath[PLATFORM_MAX_PATH], statusPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, trigPath, sizeof(trigPath), "data/forge_audio/request.trigger");
	BuildPath(Path_SM, statusPath, sizeof(statusPath), "data/forge_audio/ready.status");

	if (FileExists(statusPath))
		DeleteFile(statusPath);

	File f = OpenFile(trigPath, "w");
	if (f == null)
	{
		PrintToChat(client, "%s Could not queue track (failed to write audio trigger).", RADIO_TAG);
		return Plugin_Handled;
	}
	f.WriteLine("%s", rawQuery);
	f.WriteLine("%s", g_sCurrentRequester);
	delete f;

	g_fDjRequestTime = now;
	delete g_hDjPollTimer;
	g_hDjPollTimer = CreateTimer(0.5, Timer_PollDjStatus, _, TIMER_REPEAT);

	PrintToChatAll("%s \x03%N\x01 requested a track! Fetching live audio for in-game playback...", RADIO_TAG, client);
	return Plugin_Handled;
}

public Action Timer_PollDjStatus(Handle timer)
{
	if ((GetEngineTime() - g_fDjRequestTime) > 30.0)
	{
		PrintToChatAll("%s Music request timed out (is the VPS DJ service running?).", RADIO_TAG);
		g_hDjPollTimer = null;
		return Plugin_Stop;
	}

	char statusPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statusPath, sizeof(statusPath), "data/forge_audio/ready.status");
	if (!FileExists(statusPath))
		return Plugin_Continue;

	char line[256];
	File f = OpenFile(statusPath, "r");
	if (f != null)
	{
		f.ReadLine(line, sizeof(line));
		delete f;
	}
	DeleteFile(statusPath);
	TrimString(line);

	if (StrContains(line, "OK|", false) == 0)
	{
		// Format: OK|<videoId>|<title>
		char parts[3][128];
		int count = ExplodeString(line, "|", parts, sizeof(parts), sizeof(parts[]));
		if (count >= 3)
		{
			strcopy(g_sCurrentVideoId, sizeof(g_sCurrentVideoId), parts[1]);
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), parts[2]);
		}
		else if (count == 2)
		{
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), parts[1]);
		}
		else
		{
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), "Requested Track");
		}

		g_iCurrentStartTime = GetTime();
		SyncSourceTvSenderSlot();
		if (IsForgeVoiceReady() && ForgeVoice_PlayFile("current.pcm", false))
		{
			PrintToChatAll("%s Now Playing in-game: \x0755FF55%s\x01 (requested by \x03%s\x01) — type \x03!radio mute\x01 to mute.", RADIO_TAG, g_sCurrentTitle, g_sCurrentRequester);
		}
		else
		{
			PrintToChatAll("%s Track ready (\x0755FF55%s\x01), but Forge Native Opus voice streamer is not loaded.", RADIO_TAG, g_sCurrentTitle);
		}
	}
	else
	{
		char errMsg[192];
		if (StrContains(line, "ERR|", false) == 0)
			strcopy(errMsg, sizeof(errMsg), line[4]);
		else
			strcopy(errMsg, sizeof(errMsg), "Could not fetch that YouTube track.");
		PrintToChatAll("%s %s", RADIO_TAG, errMsg);
	}

	g_hDjPollTimer = null;
	return Plugin_Stop;
}

public Action Command_StopMusic(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	if (!isAdmin && GetClientUserId(client) != g_iCurrentRequesterUserId)
	{
		PrintToChat(client, "%s Only admins or the requester can stop the server track. Type \x03!radio mute\x01 to mute it for yourself!", RADIO_TAG);
		return Plugin_Handled;
	}

	if (IsForgeVoiceReady())
		ForgeVoice_Stop();
	delete g_hDjPollTimer;
	g_sCurrentTitle[0] = '\0';

	// Signal host forge_dj_daemon.py to terminate any active yt-dlp | ffmpeg pipeline
	char stopPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, stopPath, sizeof(stopPath), "data/forge_audio/stop.trigger");
	File sf = OpenFile(stopPath, "w");
	if (sf != null)
	{
		sf.WriteLine("stop");
		delete sf;
	}

	PrintToChatAll("%s \x03%N\x01 stopped the current music track.", RADIO_TAG, client);
	return Plugin_Handled;
}

public Action Command_Radio(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));

		if (StrEqual(arg, "open", false) || StrEqual(arg, "music", false) || StrEqual(arg, "yt", false) || StrEqual(arg, "web", false))
		{
			OpenLiveRadioForClient(client);
			return Plugin_Handled;
		}
		if (StrEqual(arg, "mute", false))
		{
			g_bOpusMuted[client] = !g_bOpusMuted[client];
			if (IsForgeVoiceReady())
				ForgeVoice_SetClientMute(client, g_bOpusMuted[client]);
			PrintToChat(client, "%s In-game music stream %s.", RADIO_TAG, g_bOpusMuted[client] ? "\x07FF5555muted\x01" : "\x0755FF55unmuted\x01");
			return Plugin_Handled;
		}
		if (StrEqual(arg, "off", false) || StrEqual(arg, "0", false))
		{
			g_iRadioFreq[client] = 0;
			PrintToChat(client, "%s Walkie-Talkie radio tuned \x07FFAA33OFF\x01.", RADIO_TAG);
			return Plugin_Handled;
		}

		float freq = StringToFloat(arg);
		if (freq >= 88.0 && freq <= 108.0)
		{
			g_iRadioFreq[client] = RoundToNearest(freq * 10.0);
			PrintToChat(client, "%s Walkie-Talkie tuned to \x03%.1f FM\x01 (others on this frequency hear you anywhere on the map!).", RADIO_TAG, float(g_iRadioFreq[client]) / 10.0);
			return Plugin_Handled;
		}
	}

	DisplayRadioMenu(client);
	return Plugin_Handled;
}

void DisplayRadioMenu(int client)
{
	Menu menu = new Menu(Handler_RadioMenu);
	char freqLabel[32];
	if (g_iRadioFreq[client] > 0)
		Format(freqLabel, sizeof(freqLabel), "%.1f FM", float(g_iRadioFreq[client]) / 10.0);
	else
		strcopy(freqLabel, sizeof(freqLabel), "Off");

	if (g_sCurrentTitle[0] != '\0')
		menu.SetTitle("Forge Radio & Live YouTube DJ\nNow Playing: %s\nRequested by: %s | Radio: %s | 3D Prox: %s", g_sCurrentTitle, g_sCurrentRequester, freqLabel, g_bProxVoice[client] ? "ON" : "OFF");
	else
		menu.SetTitle("Forge Radio & Live In-Game DJ\nType !dj <song name or URL> to play music in-game!\nWalkie-Talkie: %s | 3D Prox: %s", freqLabel, g_bProxVoice[client] ? "ON" : "OFF");

	menu.AddItem("mute", g_bOpusMuted[client] ? "In-Game Music: [MUTED] (Click to Unmute)" : "In-Game Music: [ACTIVE] (Click to Mute)");
	menu.AddItem("open", "Open Companion Web Music Hub (Browser Link)");
	menu.AddItem("prox", g_bProxVoice[client] ? "3D Proximity Voice: [ON] (Click to Disable)" : "3D Proximity Voice: [OFF] (Click to Enable)");
	menu.AddItem("f1015", "Tune Walkie-Talkie: 101.5 FM (Squad A)");
	menu.AddItem("f1042", "Tune Walkie-Talkie: 104.2 FM (Squad B)");
	menu.AddItem("f1079", "Tune Walkie-Talkie: 107.9 FM (Builders)");
	menu.AddItem("foff", "Turn Off Walkie-Talkie");
	menu.Display(client, 30);
}

public int Handler_RadioMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "open"))
	{
		OpenLiveRadioForClient(client);
		return 0;
	}
	if (StrEqual(info, "prox"))
	{
		Command_ProxVoice(client, 0);
	}
	else if (StrEqual(info, "mute"))
	{
		g_bOpusMuted[client] = !g_bOpusMuted[client];
		if (IsForgeVoiceReady())
			ForgeVoice_SetClientMute(client, g_bOpusMuted[client]);
		PrintToChat(client, "%s In-game music stream %s.", RADIO_TAG, g_bOpusMuted[client] ? "\x07FF5555muted\x01" : "\x0755FF55unmuted\x01");
	}
	else if (StrEqual(info, "f1015"))
	{
		g_iRadioFreq[client] = 1015;
		PrintToChat(client, "%s Walkie-Talkie tuned to \x03101.5 FM\x01.", RADIO_TAG);
	}
	else if (StrEqual(info, "f1042"))
	{
		g_iRadioFreq[client] = 1042;
		PrintToChat(client, "%s Walkie-Talkie tuned to \x03104.2 FM\x01.", RADIO_TAG);
	}
	else if (StrEqual(info, "f1079"))
	{
		g_iRadioFreq[client] = 1079;
		PrintToChat(client, "%s Walkie-Talkie tuned to \x03107.9 FM\x01.", RADIO_TAG);
	}
	else if (StrEqual(info, "foff"))
	{
		g_iRadioFreq[client] = 0;
		PrintToChat(client, "%s Walkie-Talkie turned \x07FFAA33OFF\x01.", RADIO_TAG);
	}

	DisplayRadioMenu(client);
	return 0;
}

// =========================================================================
// Admin Opus Streamer & CheckTransmit Diagnostics
// =========================================================================

public Action Command_VoicePlay(int client, int args)
{
	if (!IsForgeVoiceReady())
	{
		ReplyToCommand(client, "[Forge Radio] forge_native v1.1 Opus streamer is not loaded.");
		return Plugin_Handled;
	}
	if (args < 1)
	{
		ReplyToCommand(client, "[Forge Radio] Usage: sm_voiceplay <filename.wav|pcm in data/forge_audio/> [loop 0|1]");
		return Plugin_Handled;
	}

	char file[128];
	GetCmdArg(1, file, sizeof(file));
	bool loop = false;
	if (args >= 2)
	{
		char lArg[8];
		GetCmdArg(2, lArg, sizeof(lArg));
		loop = (StringToInt(lArg) != 0);
	}

	if (ForgeVoice_PlayFile(file, loop))
		ReplyToCommand(client, "[Forge Radio] Streaming '%s' via native Opus voice (loop=%d).", file, loop ? 1 : 0);
	else
		ReplyToCommand(client, "[Forge Radio] Failed to load 'addons/sourcemod/data/forge_audio/%s' (must be 16-bit PCM .wav or 24kHz mono .pcm).", file);
	return Plugin_Handled;
}

public Action Command_VoiceStop(int client, int args)
{
	if (IsForgeVoiceReady())
		ForgeVoice_Stop();
	ReplyToCommand(client, "[Forge Radio] Stopped Opus audio stream.");
	return Plugin_Handled;
}

public Action Command_VoiceUDP(int client, int args)
{
	if (!IsForgeVoiceReady())
	{
		ReplyToCommand(client, "[Forge Radio] forge_native v1.1 Opus streamer is not loaded.");
		return Plugin_Handled;
	}
	int port = 27099;
	if (args >= 1)
	{
		char pArg[16];
		GetCmdArg(1, pArg, sizeof(pArg));
		port = StringToInt(pArg);
	}
	if (ForgeVoice_StartUDP(port))
		ReplyToCommand(client, "[Forge Radio] Listening for live 24kHz mono s16le PCM on 127.0.0.1:%d!", port);
	else
		ReplyToCommand(client, "[Forge Radio] Failed to bind UDP port %d.", port);
	return Plugin_Handled;
}

public Action Command_VoiceGain(int client, int args)
{
	if (!IsForgeVoiceReady() || args < 1)
	{
		ReplyToCommand(client, "[Forge Radio] Usage: sm_voicegain <0.0 - 2.0>");
		return Plugin_Handled;
	}
	char gArg[16];
	GetCmdArg(1, gArg, sizeof(gArg));
	float g = StringToFloat(gArg);
	ForgeVoice_SetGain(g);
	ReplyToCommand(client, "[Forge Radio] Set Opus stream gain to %.2f.", g);
	return Plugin_Handled;
}

public Action Command_DimDebug(int client, int args)
{
	if (client <= 0 || client > MaxClients)
		return Plugin_Handled;
	if (!IsForgeTransmitReady())
	{
		ReplyToCommand(client, "[Forge Native] v1.1 transmit stats native not loaded yet.");
		return Plugin_Handled;
	}
	int calls = 0, culled = 0, viewDim = 0;
	bool hooked = ForgeNative_GetTransmitStats(client, calls, culled, viewDim);
	ReplyToCommand(client, "[Forge Native] CheckTransmit hooked=%d | calls=%d | culledLastTick=%d | viewDim=%d", hooked ? 1 : 0, calls, culled, viewDim);
	return Plugin_Handled;
}
