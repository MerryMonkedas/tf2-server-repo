#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>

#undef REQUIRE_PLUGIN
#include <server_discord>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.2.0"
#define TRIGGER_FILE   "fastdl-sync.trigger"
#define STATUS_FILE    "fastdl-sync.status"

Handle g_hPollTimer = null;
int g_iRequesterUserId = 0;
float g_fStartTime = 0.0;
bool g_bSawTriggerRemoved = false;
char g_sLastStatus[192];

public Plugin myinfo =
{
	name        = "FastDL Sync Trigger & Progress Monitor",
	author      = "Monkedas",
	description = "Triggers host FastDL sync and reports throttled progress to console & Discord without log spam",
	version     = PLUGIN_VERSION,
	url         = ""
};

public void OnPluginStart()
{
	RegAdminCmd("sm_syncfastdl", Cmd_SyncFastDL, ADMFLAG_ROOT, "Triggers host FastDL sync and monitors progress");
}

public void OnPluginEnd()
{
	delete g_hPollTimer;
}

public Action Cmd_SyncFastDL(int client, int args)
{
	if (g_hPollTimer != null)
	{
		ReplyToCommand(client, "[FastDL] A sync is already in progress (%s).",
			(g_sLastStatus[0] != '\0') ? g_sLastStatus : "waiting for host");
		return Plugin_Handled;
	}

	if (FileExists(STATUS_FILE))
		DeleteFile(STATUS_FILE);

	File f = OpenFile(TRIGGER_FILE, "w");
	if (f == null)
	{
		ReplyToCommand(client, "[FastDL] Failed to create %s.", TRIGGER_FILE);
		return Plugin_Handled;
	}
	f.WriteLine("sync");
	delete f;

	g_iRequesterUserId = (client > 0 && IsClientInGame(client)) ? GetClientUserId(client) : 0;
	g_fStartTime = GetEngineTime();
	g_bSawTriggerRemoved = false;
	g_sLastStatus[0] = '\0';

	PrintToServer("[FastDL] Trigger created (%s). Monitoring progress every 5s...", TRIGGER_FILE);
	if (client > 0 && IsClientInGame(client))
		PrintToChat(client, "\x04[FastDL]\x01 Sync triggered! Watching progress (console & Discord)...");

	#if defined _server_discord_included
	if (LibraryExists("server_discord") && GetFeatureStatus(FeatureType_Native, "Discord_SendAdminAlert") == FeatureStatus_Available)
	{
		Discord_SendAdminAlert("FastDL Sync Triggered", "Host FastDL sync has been requested via `sm_syncfastdl`. Progress updates will follow when complete.", 0x3498DB);
	}
	#endif

	g_hPollTimer = CreateTimer(5.0, Timer_PollSyncStatus, _, TIMER_REPEAT);
	return Plugin_Handled;
}

public Action Timer_PollSyncStatus(Handle timer)
{
	float elapsed = GetEngineTime() - g_fStartTime;

	// Safety timeout after 45 minutes so timer never runs forever
	if (elapsed >= 2700.0)
	{
		PrintToServer("[FastDL] Sync monitor timed out after 45 minutes.");
		g_hPollTimer = null;
		return Plugin_Stop;
	}

	// 1. Check optional host status file (fastdl-sync.status) for live progress lines
	if (FileExists(STATUS_FILE))
	{
		File sf = OpenFile(STATUS_FILE, "r");
		if (sf != null)
		{
			char line[192];
			if (sf.ReadLine(line, sizeof(line)))
			{
				TrimString(line);
				if (line[0] != '\0' && !StrEqual(line, g_sLastStatus))
				{
					strcopy(g_sLastStatus, sizeof(g_sLastStatus), line);
					PrintToServer("[FastDL] Progress (%.0fs): %s", elapsed, line);

					int req = (g_iRequesterUserId > 0) ? GetClientOfUserId(g_iRequesterUserId) : 0;
					if (req > 0 && IsClientInGame(req))
						PrintToChat(req, "\x04[FastDL]\x01 %s", line);

					if (StrContains(line, "DONE", false) == 0 || StrContains(line, "COMPLETE", false) == 0)
					{
						delete sf;
						FinishSyncMonitor(line, elapsed);
						return Plugin_Stop;
					}
				}
			}
			delete sf;
		}
		return Plugin_Continue;
	}

	// 2. When host script consumes trigger file, note that the job has STARTED (not finished!)
	if (!FileExists(TRIGGER_FILE))
	{
		if (!g_bSawTriggerRemoved)
		{
			g_bSawTriggerRemoved = true;
			PrintToServer("[FastDL] Host picked up sync trigger (running in background)...");
			int req = (g_iRequesterUserId > 0) ? GetClientOfUserId(g_iRequesterUserId) : 0;
			if (req > 0 && IsClientInGame(req))
				PrintToChat(req, "\x04[FastDL]\x01 Host picked up sync trigger — compressing/syncing in background.");
		}
		else if (elapsed >= 20.0)
		{
			// Host script isn't writing fastdl-sync.status; stop polling silently without a false 'Complete' alert
			PrintToServer("[FastDL] Sync running on host (check /var/log/sync-fastdl.log for live progress).");
			g_hPollTimer = null;
			return Plugin_Stop;
		}
	}

	return Plugin_Continue;
}

void FinishSyncMonitor(const char[] summary, float elapsed)
{
	g_hPollTimer = null;

	char msg[256];
	FormatEx(msg, sizeof(msg), "%s (Elapsed: %.0fs)", summary, elapsed);
	PrintToServer("[FastDL] %s", msg);

	int req = (g_iRequesterUserId > 0) ? GetClientOfUserId(g_iRequesterUserId) : 0;
	if (req > 0 && IsClientInGame(req))
		PrintToChat(req, "\x04[FastDL]\x01 %s", msg);

	#if defined _server_discord_included
	if (LibraryExists("server_discord") && GetFeatureStatus(FeatureType_Native, "Discord_SendAdminAlert") == FeatureStatus_Available)
	{
		Discord_SendAdminAlert("FastDL Sync Complete", msg, 0x2ECC71);
	}
	#endif
}
