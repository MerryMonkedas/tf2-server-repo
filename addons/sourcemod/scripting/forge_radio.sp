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

#define PLUGIN_VERSION "1.3.0"
#define RADIO_TAG "\x0700E5FF[Forge Radio]\x01"
#define RADIO_BASE_URL "https://merrymonkedas.github.io/tf2-server-repo/radio.html"

ConVar g_cvProxRange;
ConVar g_cvRadioBaseUrl;
ConVar g_cvVoiceGain;

// Proximity Voice & Walkie-Talkie Radio state
bool g_bProxVoice[MAXPLAYERS + 1];
int g_iRadioFreq[MAXPLAYERS + 1];      // 0 = off, otherwise freq * 10 (e.g. 1015 = 101.5 FM)
bool g_bOpusMuted[MAXPLAYERS + 1];
int g_iClientVolPct[MAXPLAYERS + 1]; // Personal music volume: 0, 25, 50, 75, 100
Handle g_hProxTimer = null;
Handle g_hDjSyncTimer = null;

// Live shared queue & playback state
char g_sCurrentVideoId[24];
char g_sCurrentTitle[128];
char g_sCurrentRequester[64];
int g_iCurrentRequesterUserId = 0;
bool g_bTrackActive = false;
float g_fNextPlayCooldown[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "Forge Radio, Shared Queue Opus DJ & 3D Proximity Voice",
	author = "The Forge",
	description = "In-game & Web-synced Opus DJ (!dj / !queue / !skip / !stopmusic), 3D Proximity Voice (!proxvoice) & Walkie-Talkie (!radio)",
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
	g_cvRadioBaseUrl = CreateConVar("sm_forge_radio_url", RADIO_BASE_URL, "Live GitHub Pages Radio URL for synced Web DJ & Queue.");
	g_cvVoiceGain = CreateConVar("sm_forge_voice_gain", "0.75", "Global Opus music stream volume gain (0.0 - 2.0).", FCVAR_NONE, true, 0.0, true, 2.0);
	g_cvVoiceGain.AddChangeHook(OnVoiceGainChanged);
	AutoExecConfig(true, "forge_radio");

	RegConsoleCmd("sm_radio", Command_Radio, "Open Forge Radio & Walkie-Talkie menu: !radio [freq|off|mute|open]");
	RegConsoleCmd("sm_vol", Command_ClientVol, "Set your personal in-game music volume (0, 25, 50, 75, 100): !vol <0-100>");
	RegConsoleCmd("sm_dj", Command_Play, "Queue or play any song in-game via Opus voice: !dj <song name or URL>");
	RegConsoleCmd("sm_song", Command_Play, "Queue or play any song in-game via Opus voice: !song <song name or URL>");
	RegConsoleCmd("sm_queue", Command_Queue, "View the live shared music queue");
	RegConsoleCmd("sm_music", Command_Radio, "Open Forge Live Music & Radio Hub");
	RegConsoleCmd("sm_skip", Command_Skip, "Skip to the next song in the shared queue");
	RegConsoleCmd("sm_stopmusic", Command_StopMusic, "Stop music and clear the shared queue");
	RegConsoleCmd("sm_proxvoice", Command_ProxVoice, "Toggle 3D Proximity Voice chat");
	RegConsoleCmd("sm_prox", Command_ProxVoice, "Toggle 3D Proximity Voice chat");

	RegAdminCmd("sm_voiceplay", Command_VoicePlay, ADMFLAG_GENERIC, "Stream a local .wav/.pcm file from data/forge_audio/ via Opus voice: !voiceplay <file> [loop]");
	RegAdminCmd("sm_voicestop", Command_VoiceStop, ADMFLAG_GENERIC, "Stop active Opus voice stream");
	RegAdminCmd("sm_voiceudp", Command_VoiceUDP, ADMFLAG_GENERIC, "Start local UDP 24kHz mono PCM listener: !voiceudp [port]");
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
		g_iClientVolPct[i] = 100;
		g_fNextPlayCooldown[i] = 0.0;
	}

	g_hProxTimer = CreateTimer(0.25, Timer_ProxVoiceTick, _, TIMER_REPEAT);
	g_hDjSyncTimer = CreateTimer(0.50, Timer_DjSyncTick, _, TIMER_REPEAT);
	SyncSourceTvSenderSlot();
}

void SyncSourceTvSenderSlot()
{
	if (GetFeatureStatus(FeatureType_Native, "ForgeVoice_SetSenderSlot") != FeatureStatus_Available)
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i) && IsClientSourceTV(i))
		{
			ForgeVoice_SetSenderSlot(i);
			return;
		}
	}
	ForgeVoice_SetSenderSlot(0);
}

public void OnClientConnected(int client)
{
	if (IsClientSourceTV(client))
		SyncSourceTvSenderSlot();
}

public void OnConfigsExecuted()
{
	if (IsForgeVoiceReady())
		ForgeVoice_SetGain(g_cvVoiceGain.FloatValue);
	SyncSourceTvSenderSlot();
}

public void OnVoiceGainChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (IsForgeVoiceReady())
		ForgeVoice_SetGain(convar.FloatValue);
}

public void OnMapStart()
{
	SyncSourceTvSenderSlot();
}

public void OnPluginEnd()
{
	delete g_hProxTimer;
	delete g_hDjSyncTimer;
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
	g_iClientVolPct[client] = 100;
	g_fNextPlayCooldown[client] = 0.0;
	if (IsClientSourceTV(client))
		SyncSourceTvSenderSlot();
	if (GetFeatureStatus(FeatureType_Native, "ForgeVoice_SetClientVol") == FeatureStatus_Available)
		ForgeVoice_SetClientVol(client, 100);
	else if (IsForgeVoiceReady())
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
// Continuous Shared Queue Sync Timer (In-Game + Web Page!)
// =========================================================================

public Action Timer_DjSyncTick(Handle timer)
{
	// 1. Check if current track finished playing -> ask daemon to advance shared queue
	if (g_bTrackActive && IsForgeVoiceReady() && !ForgeVoice_IsPlaying())
	{
		g_bTrackActive = false;
		g_sCurrentTitle[0] = '\0';
		WriteTriggerFile("next.trigger", "next");
	}

	// 2. Poll ready.status continuously so Web DJ requests auto-play in TF2 too!
	char statusPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statusPath, sizeof(statusPath), "data/forge_audio/ready.status");
	if (!FileExists(statusPath))
		return Plugin_Continue;

	char line[320];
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
		// Format: OK|<videoId>|<title>|<requester>
		char parts[4][128];
		int count = ExplodeString(line, "|", parts, sizeof(parts), sizeof(parts[]));
		if (count >= 4)
		{
			strcopy(g_sCurrentVideoId, sizeof(g_sCurrentVideoId), parts[1]);
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), parts[2]);
			strcopy(g_sCurrentRequester, sizeof(g_sCurrentRequester), parts[3]);
		}
		else if (count >= 3)
		{
			strcopy(g_sCurrentVideoId, sizeof(g_sCurrentVideoId), parts[1]);
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), parts[2]);
		}
		else
		{
			strcopy(g_sCurrentTitle, sizeof(g_sCurrentTitle), "Requested Track");
		}

		SyncSourceTvSenderSlot();
		if (IsForgeVoiceReady() && ForgeVoice_PlayFile("current.pcm", false))
		{
			g_bTrackActive = true;
			PrintToChatAll("%s Now Playing: \x0755FF55%s\x01 (by \x03%s\x01) — \x03!radio mute\x01 to mute | \x03!queue\x01 to view queue.", RADIO_TAG, g_sCurrentTitle, g_sCurrentRequester);
		}
	}
	else if (StrContains(line, "QUEUED|", false) == 0)
	{
		// Format: QUEUED|<pos>|<query>|<requester>
		char parts[4][128];
		int count = ExplodeString(line, "|", parts, sizeof(parts), sizeof(parts[]));
		if (count >= 4)
			PrintToChatAll("%s Queued \x03#%s\x01: \x0755FF55%s\x01 (by \x03%s\x01) — will play automatically next!", RADIO_TAG, parts[1], parts[2], parts[3]);
	}
	else if (StrEqual(line, "STOPPED", false))
	{
		if (IsForgeVoiceReady())
			ForgeVoice_Stop();
		g_bTrackActive = false;
		g_sCurrentTitle[0] = '\0';
	}
	else if (StrContains(line, "ERR|", false) == 0)
	{
		PrintToChatAll("%s %s", RADIO_TAG, line[4]);
	}

	return Plugin_Continue;
}

void WriteTriggerFile(const char[] filename, const char[] line1, const char[] line2 = "")
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/forge_audio/%s", filename);
	File f = OpenFile(path, "w");
	if (f != null)
	{
		f.WriteLine("%s", line1);
		if (line2[0] != '\0')
			f.WriteLine("%s", line2);
		delete f;
	}
}

void BuildSyncedRadioUrl(char[] outUrl, int maxlen)
{
	char base[192];
	g_cvRadioBaseUrl.GetString(base, sizeof(base));
	strcopy(outUrl, maxlen, base);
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

	PrintToChat(client, "%s Live Synced Web DJ Hub: \x0755FF55%s\x01", RADIO_TAG, url);
	PrintToConsole(client, "[Forge Radio] Open in browser to view/add to the live server queue: %s", url);
}

public Action Command_Play(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!dj <song name or URL>\x01 (plays now or adds to the shared queue!)", RADIO_TAG);
		PrintToChat(client, "%s Commands: \x03!queue\x01 | \x03!skip\x01 | \x03!radio mute\x01", RADIO_TAG);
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

	ReplaceString(rawQuery, sizeof(rawQuery), "\n", " ");
	ReplaceString(rawQuery, sizeof(rawQuery), "\r", " ");

	char reqName[64];
	GetClientName(client, reqName, sizeof(reqName));
	g_iCurrentRequesterUserId = GetClientUserId(client);
	g_fNextPlayCooldown[client] = now + 6.0;

	WriteTriggerFile("request.trigger", rawQuery, reqName);
	if (!g_bTrackActive)
		PrintToChatAll("%s \x03%N\x01 requested a track! Buffering live audio...", RADIO_TAG, client);
	return Plugin_Handled;
}

public Action Command_Queue(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	char qPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, qPath, sizeof(qPath), "data/forge_audio/queue.txt");
	if (!FileExists(qPath))
	{
		PrintToChat(client, "%s Queue is empty! Type \x03!dj <song or URL>\x01 to start playing.", RADIO_TAG);
		return Plugin_Handled;
	}

	File f = OpenFile(qPath, "r");
	if (f == null)
		return Plugin_Handled;

	char line[256];
	int qNum = 0;
	bool any = false;
	while (!f.EndOfFile() && f.ReadLine(line, sizeof(line)))
	{
		TrimString(line);
		if (line[0] == '\0')
			continue;

		char parts[3][128];
		int count = ExplodeString(line, "|", parts, sizeof(parts), sizeof(parts[]));
		if (count < 3)
			continue;

		any = true;
		if (StrEqual(parts[0], "NOW"))
		{
			PrintToChat(client, "%s Now Playing: \x0755FF55%s\x01 (by \x03%s\x01)", RADIO_TAG, parts[1], parts[2]);
		}
		else if (StrEqual(parts[0], "Q") && qNum < 6)
		{
			qNum++;
			PrintToChat(client, "%s   #%d: \x03%s\x01 (by %s)", RADIO_TAG, qNum, parts[1], parts[2]);
		}
	}
	delete f;

	if (!any)
		PrintToChat(client, "%s Queue is empty! Type \x03!dj <song or URL>\x01 to start playing.", RADIO_TAG);
	return Plugin_Handled;
}

public Action Command_Skip(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	if (!isAdmin && GetClientUserId(client) != g_iCurrentRequesterUserId)
	{
		PrintToChat(client, "%s Only admins or the track requester can skip. Type \x03!radio mute\x01 to mute it for yourself!", RADIO_TAG);
		return Plugin_Handled;
	}

	if (IsForgeVoiceReady())
		ForgeVoice_Stop();
	g_bTrackActive = false;
	g_sCurrentTitle[0] = '\0';
	WriteTriggerFile("next.trigger", "next");
	PrintToChatAll("%s \x03%N\x01 skipped to the next track in the queue.", RADIO_TAG, client);
	return Plugin_Handled;
}

public Action Command_StopMusic(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true);
	if (!isAdmin && GetClientUserId(client) != g_iCurrentRequesterUserId)
	{
		PrintToChat(client, "%s Only admins or the requester can stop music. Type \x03!radio mute\x01 to mute it for yourself!", RADIO_TAG);
		return Plugin_Handled;
	}

	if (IsForgeVoiceReady())
		ForgeVoice_Stop();
	g_bTrackActive = false;
	g_sCurrentTitle[0] = '\0';
	WriteTriggerFile("stop.trigger", "stop");
	PrintToChatAll("%s \x03%N\x01 stopped music and cleared the queue.", RADIO_TAG, client);
	return Plugin_Handled;
}

void ApplyClientPersonalVol(int client, int pct)
{
	if (pct <= 0)
	{
		g_bOpusMuted[client] = true;
		g_iClientVolPct[client] = 0;
	}
	else
	{
		g_bOpusMuted[client] = false;
		if (pct <= 35)      g_iClientVolPct[client] = 25;
		else if (pct <= 62) g_iClientVolPct[client] = 50;
		else if (pct <= 87) g_iClientVolPct[client] = 75;
		else                g_iClientVolPct[client] = 100;
	}

	if (GetFeatureStatus(FeatureType_Native, "ForgeVoice_SetClientVol") == FeatureStatus_Available)
		ForgeVoice_SetClientVol(client, g_iClientVolPct[client]);
	else if (IsForgeVoiceReady())
		ForgeVoice_SetClientMute(client, g_bOpusMuted[client]);
}

public Action Command_ClientVol(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Your personal music volume is \x03%d%%\x01. Usage: \x03!vol <0 | 25 | 50 | 75 | 100>\x01", RADIO_TAG, g_iClientVolPct[client]);
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	int pct = StringToInt(arg);
	ApplyClientPersonalVol(client, pct);
	if (g_iClientVolPct[client] == 0)
		PrintToChat(client, "%s Personal music volume: \x07FF5555MUTED\x01 (type \x03!vol 100\x01 to unmute).", RADIO_TAG);
	else
		PrintToChat(client, "%s Personal music volume set to \x0755FF55%d%%\x01 (does not affect voice chat!).", RADIO_TAG, g_iClientVolPct[client]);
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
		menu.SetTitle("Forge Radio & Shared Server DJ\nNow Playing: %s\nBy: %s | Radio: %s | 3D Prox: %s", g_sCurrentTitle, g_sCurrentRequester, freqLabel, g_bProxVoice[client] ? "ON" : "OFF");
	else
		menu.SetTitle("Forge Radio & Shared Server DJ\nType !dj <song or URL> to play/queue in-game!\nWalkie-Talkie: %s | 3D Prox: %s", freqLabel, g_bProxVoice[client] ? "ON" : "OFF");

	char volLabel[48];
	if (g_bOpusMuted[client] || g_iClientVolPct[client] == 0)
		strcopy(volLabel, sizeof(volLabel), "Personal Music Volume: [MUTED] -> Click to Cycle");
	else
		Format(volLabel, sizeof(volLabel), "Personal Music Volume: [%d%%] -> Click to Cycle", g_iClientVolPct[client]);

	menu.AddItem("volcycle", volLabel);
	menu.AddItem("queue", "View Shared Music Queue (!queue)");
	menu.AddItem("open", "Open Synced Web DJ Hub (Browser Link)");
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
	if (StrEqual(info, "queue"))
	{
		Command_Queue(client, 0);
	}
	else if (StrEqual(info, "prox"))
	{
		Command_ProxVoice(client, 0);
	}
	else if (StrEqual(info, "volcycle"))
	{
		int nextVol = 100;
		if (g_iClientVolPct[client] >= 100)     nextVol = 75;
		else if (g_iClientVolPct[client] >= 75) nextVol = 50;
		else if (g_iClientVolPct[client] >= 50) nextVol = 25;
		else if (g_iClientVolPct[client] >= 25) nextVol = 0;
		else                                    nextVol = 100;
		ApplyClientPersonalVol(client, nextVol);
		if (g_iClientVolPct[client] == 0)
			PrintToChat(client, "%s Personal music volume: \x07FF5555MUTED\x01.", RADIO_TAG);
		else
			PrintToChat(client, "%s Personal music volume: \x0755FF55%d%%\x01.", RADIO_TAG, g_iClientVolPct[client]);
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

	SyncSourceTvSenderSlot();
	if (ForgeVoice_PlayFile(file, loop))
		ReplyToCommand(client, "[Forge Radio] Streaming '%s' via native Opus voice (loop=%d).", file, loop ? 1 : 0);
	else
		ReplyToCommand(client, "[Forge Radio] Failed to load 'addons/sourcemod/data/forge_audio/%s'.", file);
	return Plugin_Handled;
}

public Action Command_VoiceStop(int client, int args)
{
	if (IsForgeVoiceReady())
		ForgeVoice_Stop();
	g_bTrackActive = false;
	WriteTriggerFile("stop.trigger", "stop");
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
	if (g < 0.0) g = 0.0;
	if (g > 2.0) g = 2.0;
	g_cvVoiceGain.FloatValue = g;
	ForgeVoice_SetGain(g);
	ReplyToCommand(client, "[Forge Radio] Set Opus stream gain to %.2f (cvar: sm_forge_voice_gain).", g);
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
