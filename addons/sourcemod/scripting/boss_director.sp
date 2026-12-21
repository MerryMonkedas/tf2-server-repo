#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#tryinclude <vscript>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <server_discord>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define BOSS_TAG "\x07AA44FF[Boss Director]\x01"

#define MAX_DIRECTOR_MINIONS 6

ConVar g_cvDirectorEnabled;
ConVar g_cvPhase2Time;
ConVar g_cvPhase3Time;
ConVar g_cvGravity;

bool g_bDirectorActive = false;
int g_iCurrentPhase = 0;
float g_fRoundStartTime = 0.0;
float g_fLastSupplyDrop = 0.0;
float g_fLastMinionWave = 0.0;
float g_fGravityRestoreAt = 0.0;

Handle g_hTickTimer = null;
Handle g_hHudSync = null;

public Plugin myinfo =
{
	name        = "Multi-Phase VScript Boss Director",
	author      = "TF2 Server Stack",
	description = "Dynamic 3-phase boss encounter director powered by Mikusch/vscript-ext with stock TF2 boss spawner",
	version     = PLUGIN_VERSION,
	url         = ""
};

public void OnPluginStart()
{
	g_cvDirectorEnabled = CreateConVar("sm_boss_director_enable", "1", "Enable Multi-Phase VScript Boss Director on boss mode/maps (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvPhase2Time      = CreateConVar("sm_boss_director_phase2_sec", "45.0", "Seconds into round before Phase 2 (Enraged) triggers", FCVAR_NONE, true, 10.0, false);
	g_cvPhase3Time      = CreateConVar("sm_boss_director_phase3_sec", "90.0", "Seconds into round before Phase 3 (Final Stand) triggers", FCVAR_NONE, true, 20.0, false);

	g_cvGravity = FindConVar("sv_gravity");
	g_hHudSync  = CreateHudSynchronizer();

	RegAdminCmd("sm_bossspawn", Command_BossSpawn, ADMFLAG_ROOT, "Spawn a stock TF2 boss at your crosshair: sm_bossspawn <hhh|monoculus|merasmus|skeleton>");
	RegAdminCmd("sm_bosskill", Command_BossKill, ADMFLAG_ROOT, "Remove all spawned TF2 bosses and skeleton minions");
	RegAdminCmd("sm_bossphase", Command_BossPhase, ADMFLAG_ROOT, "Force a Boss Director phase: sm_bossphase <1|2|3|stop>");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("teamplay_round_win", Event_RoundEnd, EventHookMode_Post);
}

public void OnMapStart()
{
	PrecacheSound("vo/halloween_boss/knight_alert.mp3", true);
	PrecacheSound("vo/halloween_boss/knight_laugh01.mp3", true);
	PrecacheSound("misc/halloween/merasmus_appear.wav", true);
	StopDirector(false);
}

public void OnMapEnd()
{
	StopDirector(false);
}

public void OnPluginEnd()
{
	StopDirector(false);
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!IsBossModeActive())
	{
		StopDirector(false);
	}
}

bool IsBossModeActive()
{
	char map[PLATFORM_MAX_PATH];
	GetCurrentMap(map, sizeof(map));
	if (StrContains(map, "boss_", false) == 0)
		return true;

	if (LibraryExists("server_core"))
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		if (StrEqual(mode, "boss", false))
			return true;
	}
	return false;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	StopDirector(false);

	if (!g_cvDirectorEnabled.BoolValue || !IsBossModeActive())
		return;

	StartDirector(1);
}

public void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bDirectorActive)
		return;

	int winningTeam = event.GetInt("team");
	float duration = GetGameTime() - g_fRoundStartTime;

	if (LibraryExists("server_discord"))
	{
		char map[PLATFORM_MAX_PATH], desc[256];
		GetCurrentMap(map, sizeof(map));
		FormatEx(desc, sizeof(desc), "**Map:** `%s`\n**Reached Phase:** %d\n**Duration:** %.0fs\n**Winning Team:** %s",
			map, g_iCurrentPhase, duration,
			(winningTeam == 2) ? "RED" : ((winningTeam == 3) ? "BLU" : "Stalemate"));
		Discord_SendEvent("Boss Fight Concluded", desc, 0x2ECC71);
	}

	StopDirector(false);
}

void StartDirector(int startPhase)
{
	g_bDirectorActive   = true;
	g_iCurrentPhase     = 0;
	g_fRoundStartTime   = GetGameTime();
	g_fLastSupplyDrop   = g_fRoundStartTime;
	g_fLastMinionWave   = g_fRoundStartTime;
	g_fGravityRestoreAt = 0.0;

	EnterPhase(startPhase);

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(1.0, Timer_DirectorTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void StopDirector(bool announce)
{
	delete g_hTickTimer;
	g_bDirectorActive = false;
	g_iCurrentPhase   = 0;

	if (g_fGravityRestoreAt > 0.0)
	{
		if (g_cvGravity != null)
			g_cvGravity.IntValue = 800;
		g_fGravityRestoreAt = 0.0;
	}

	if (g_hHudSync != null)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i))
				ClearSyncHud(i, g_hHudSync);
		}
	}

	if (announce)
		PrintToChatAll("%s Boss Director stopped.", BOSS_TAG);
}

void EnterPhase(int phase)
{
	g_iCurrentPhase = phase;

	if (phase == 1)
	{
		PrintToChatAll("%s \x03PHASE 1 — SKIRMISH:\x01 Supply drops enabled. Hold the line!", BOSS_TAG);
		EmitSoundToAll("vo/halloween_boss/knight_alert.mp3");
	}
	else if (phase == 2)
	{
		PrintToChatAll("%s \x07FF8800PHASE 2 — ENRAGED:\x01 Skeleton minions incoming & low-gravity surge!", BOSS_TAG);
		EmitSoundToAll("vo/halloween_boss/knight_laugh01.mp3");

		if (g_cvGravity != null)
		{
			g_cvGravity.IntValue = 450;
			g_fGravityRestoreAt = GetGameTime() + 12.0;
		}
		SpawnMinionWave(3);
	}
	else if (phase == 3)
	{
		PrintToChatAll("%s \x07FF2222PHASE 3 — FINAL STAND:\x01 Mini-Crit Aura active for all survivors!", BOSS_TAG);
		EmitSoundToAll("misc/halloween/merasmus_appear.wav");
		SpawnMinionWave(4);
	}
}

public Action Timer_DirectorTick(Handle timer)
{
	if (!g_bDirectorActive)
	{
		g_hTickTimer = null;
		return Plugin_Stop;
	}

	float now = GetGameTime();
	float elapsed = now - g_fRoundStartTime;

	// Restore gravity after Phase 2 surge
	if (g_fGravityRestoreAt > 0.0 && now >= g_fGravityRestoreAt)
	{
		if (g_cvGravity != null)
			g_cvGravity.IntValue = 800;
		g_fGravityRestoreAt = 0.0;
		PrintToChatAll("%s Gravity returned to normal.", BOSS_TAG);
	}

	// Phase transitions
	if (g_iCurrentPhase == 1 && elapsed >= g_cvPhase2Time.FloatValue)
	{
		EnterPhase(2);
	}
	else if (g_iCurrentPhase == 2 && elapsed >= g_cvPhase3Time.FloatValue)
	{
		EnterPhase(3);
	}

	// Periodic supply drops every 25s
	if (now - g_fLastSupplyDrop >= 25.0)
	{
		g_fLastSupplyDrop = now;
		SpawnSupplyDropNearRandomPlayer();
	}

	// Periodic skeleton reinforcement in Phase 2 & 3 every 30s
	if (g_iCurrentPhase >= 2 && now - g_fLastMinionWave >= 30.0)
	{
		g_fLastMinionWave = now;
		SpawnMinionWave(2);
	}

	// Phase 3: refresh mini-crit aura for alive players
	if (g_iCurrentPhase >= 3)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && IsPlayerAlive(i) && !IsFakeClient(i))
				TF2_AddCondition(i, TFCond_Buffed, 2.0);
		}
	}

	// HUD banner
	if (g_hHudSync != null)
	{
		char banner[128];
		int r = 180, g = 120, b = 255;
		if (g_iCurrentPhase == 1)
		{
			FormatEx(banner, sizeof(banner), "BOSS FIGHT — PHASE 1: SKIRMISH (%.0fs)", elapsed);
		}
		else if (g_iCurrentPhase == 2)
		{
			r = 255; g = 140; b = 0;
			FormatEx(banner, sizeof(banner), "BOSS FIGHT — PHASE 2: ENRAGED (%.0fs)", elapsed);
		}
		else
		{
			r = 255; g = 50; b = 50;
			FormatEx(banner, sizeof(banner), "BOSS FIGHT — PHASE 3: FINAL STAND (MINI-CRITS!)");
		}

		SetHudTextParams(-1.0, 0.06, 1.2, r, g, b, 255, 0, 0.0, 0.0, 0.0);
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i))
				ShowSyncHudText(i, g_hHudSync, "%s", banner);
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// VScript Entity Spawners (Mikusch/vscript-ext with native fallback)
// =========================================================================

void SpawnViaVScriptOrNative(const char[] classname, const float pos[3])
{
	#if defined _vscript_included
	if (GetFeatureStatus(FeatureType_Native, "VScript_IsVMInitialized") == FeatureStatus_Available && VScript_IsVMInitialized())
	{
		char code[256];
		FormatEx(code, sizeof(code), "SpawnEntityFromTable(\"%s\", { origin = Vector(%.1f, %.1f, %.1f) })",
			classname, pos[0], pos[1], pos[2]);
		if (VScript_Run(code) == ScriptStatus_Done)
			return;
	}
	#endif

	int ent = CreateEntityByName(classname);
	if (ent != -1)
	{
		DispatchKeyValueVector(ent, "origin", pos);
		DispatchSpawn(ent);
	}
}

int CountActiveMinions()
{
	int count = 0, ent = -1;
	while ((ent = FindEntityByClassname(ent, "tf_zombie")) != -1)
		count++;
	return count;
}

void SpawnMinionWave(int desired)
{
	int existing = CountActiveMinions();
	int toSpawn = MAX_DIRECTOR_MINIONS - existing;
	if (toSpawn <= 0)
		return;
	if (toSpawn > desired)
		toSpawn = desired;

	float basePos[3];
	if (!GetRandomAlivePlayerOrigin(basePos))
		return;

	for (int i = 0; i < toSpawn; i++)
	{
		float pos[3];
		pos[0] = basePos[0] + GetRandomFloat(-180.0, 180.0);
		pos[1] = basePos[1] + GetRandomFloat(-180.0, 180.0);
		pos[2] = basePos[2] + 32.0;
		SpawnViaVScriptOrNative("tf_zombie", pos);
	}
}

void SpawnSupplyDropNearRandomPlayer()
{
	float pos[3];
	if (!GetRandomAlivePlayerOrigin(pos))
		return;

	pos[0] += GetRandomFloat(-120.0, 120.0);
	pos[1] += GetRandomFloat(-120.0, 120.0);
	pos[2] += 24.0;

	SpawnViaVScriptOrNative("item_healthkit_medium", pos);
	pos[0] += 36.0;
	SpawnViaVScriptOrNative("item_ammopack_medium", pos);
}

bool GetRandomAlivePlayerOrigin(float origin[3])
{
	int alive[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && !IsFakeClient(i))
			alive[count++] = i;
	}
	if (count == 0)
		return false;

	int target = alive[GetRandomInt(0, count - 1)];
	GetClientAbsOrigin(target, origin);
	return true;
}

// =========================================================================
// Admin Commands
// =========================================================================

public Action Command_BossSpawn(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
	{
		ReplyToCommand(client, "[Boss Director] Must be used in-game.");
		return Plugin_Handled;
	}

	if (args < 1)
	{
		ReplyToCommand(client, "[Boss Director] Usage: !bossspawn <hhh|monoculus|merasmus|skeleton>");
		return Plugin_Handled;
	}

	char kind[32], classname[32];
	GetCmdArg(1, kind, sizeof(kind));

	if (StrEqual(kind, "hhh", false) || StrEqual(kind, "horsemann", false))
		strcopy(classname, sizeof(classname), "headless_hatman");
	else if (StrEqual(kind, "monoculus", false) || StrEqual(kind, "eye", false))
		strcopy(classname, sizeof(classname), "eyeball_boss");
	else if (StrEqual(kind, "merasmus", false))
		strcopy(classname, sizeof(classname), "merasmus");
	else if (StrEqual(kind, "skeleton", false) || StrEqual(kind, "zombie", false))
		strcopy(classname, sizeof(classname), "tf_zombie");
	else
	{
		ReplyToCommand(client, "[Boss Director] Unknown boss '%s'. Use: hhh, monoculus, merasmus, skeleton", kind);
		return Plugin_Handled;
	}

	float eyePos[3], eyeAng[3], endPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	TR_TraceRayFilter(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (TR_DidHit())
		TR_GetEndPosition(endPos);
	else
		GetClientAbsOrigin(client, endPos);

	endPos[2] += 16.0;
	SpawnViaVScriptOrNative(classname, endPos);

	PrintToChatAll("%s \x03%N\x01 summoned \x03%s\x01!", BOSS_TAG, client, classname);
	return Plugin_Handled;
}

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, any client)
{
	return (entity == 0 || entity > MaxClients);
}

public Action Command_BossKill(int client, int args)
{
	static const char sBossClasses[][] = { "headless_hatman", "eyeball_boss", "merasmus", "tf_zombie" };
	int removed = 0;

	for (int c = 0; c < sizeof(sBossClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, sBossClasses[c])) != -1)
		{
			AcceptEntityInput(ent, "Kill");
			removed++;
		}
	}

	ReplyToCommand(client, "[Boss Director] Removed %d boss/minion entit(y/ies).", removed);
	return Plugin_Handled;
}

public Action Command_BossPhase(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[Boss Director] Usage: !bossphase <1|2|3|stop>");
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));

	if (StrEqual(arg, "stop", false) || StrEqual(arg, "0", false))
	{
		StopDirector(true);
		return Plugin_Handled;
	}

	int phase = StringToInt(arg);
	if (phase < 1 || phase > 3)
	{
		ReplyToCommand(client, "[Boss Director] Phase must be 1, 2, 3, or stop.");
		return Plugin_Handled;
	}

	if (!g_bDirectorActive)
		StartDirector(phase);
	else
		EnterPhase(phase);

	ReplyToCommand(client, "[Boss Director] Forced Phase %d.", phase);
	return Plugin_Handled;
}
