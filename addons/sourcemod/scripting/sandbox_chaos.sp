#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#include <vphysics>
#define REQUIRE_PLUGIN

native void Atmosphere_SetDimTemp(int dim, int preset, float duration);
native void Overlay_RestorePersonal(int client);

#define PLUGIN_VERSION "1.0.0"
#define CHAOS_TAG "\x07FF44CC[Chaos]\x01"

#define MUTATOR_NONE        0
#define MUTATOR_LAVA        1
#define MUTATOR_MOON        2
#define MUTATOR_TITANS      3
#define MUTATOR_SWAP        4
#define MUTATOR_BOUNCY      5
#define MUTATOR_METEOR      6
#define MUTATOR_REVERSE_KB  7
#define MUTATOR_TURBO       8
#define MUTATOR_BLACKOUT    9
#define MUTATOR_COUNT       10

#define MODEL_METEOR "models/props_badlands/barrel01.mdl"
#define SOUND_CHAOS_ROLL "misc/halloween/merasmus_appear.wav"
#define SOUND_SWAP "weapons/teleporter_send.wav"
#define SOUND_BOUNCE "weapons/bumper_car_hit_ball.wav"
#define SOUND_METEOR "ambient/explosions/explode_4.wav"

static const char g_sMutatorNames[MUTATOR_COUNT][] =
{
	"None",
	"THE FLOOR IS LAVA",
	"MOON GRAVITY",
	"TITANS VS. GREMLINS",
	"POSITION SWAP",
	"BOUNCY PINBALL WORLD",
	"METEOR SHOWER",
	"REVERSE KNOCKBACK",
	"HYPER TURBO",
	"MIDNIGHT BLACKOUT"
};

static const char g_sMutatorDescs[MUTATOR_COUNT][] =
{
	"",
	"Stay off the ground or you'll ignite!",
	"Ultra-low 0.22x moon gravity!",
	"Giants vs. tiny gremlins!",
	"Random players swap places every 8s!",
	"Touching the ground bounces you sky-high!",
	"Watch the skies — flaming meteors incoming!",
	"Shooting enemies yanks them TOWARD you!",
	"Super speed & adrenaline rush!",
	"Pitch-dark blackout — use !flashlight!"
};

// ConVars
ConVar g_cvEnabled;
ConVar g_cvDuration;
ConVar g_cvBreakTime;

// Active Chaos state (runs in one active dimension at a time for clean perf)
bool g_bChaosAutoLoop = false;
int g_iChaosDim = 1;
int g_iActiveMutator = MUTATOR_NONE;
float g_fMutatorEndsAt = 0.0;
float g_fNextRollAt = 0.0;
float g_fNextSwapAt = 0.0;
float g_fNextMeteorAt = 0.0;

// Per-player tracked state for clean restoration
bool g_bClientAffected[MAXPLAYERS + 1];
float g_fGroundTime[MAXPLAYERS + 1];
bool g_bWasOnGround[MAXPLAYERS + 1];
bool g_bClientTurboOverlay[MAXPLAYERS + 1];

// Chaos vote state
bool g_bVotedChaos[MAXPLAYERS + 1];
int g_iChaosVotes = 0;

int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
Handle g_hChaosHud = null;
Handle g_hTickTimer = null;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Chaos Mod Roulette",
	author = "Monkedas Server",
	description = "Dimension-isolated Chaos Mod reality mutator roulette (!chaos) with 9 wild 30s effects",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Atmosphere_SetDimTemp");
	MarkNativeAsOptional("Overlay_RestorePersonal");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled   = CreateConVar("sm_chaos_enabled", "1", "Enable Sandbox Chaos Mod Roulette (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvDuration  = CreateConVar("sm_chaos_duration", "30.0", "Duration in seconds of each Chaos mutator", FCVAR_NONE, true, 10.0, true, 120.0);
	g_cvBreakTime = CreateConVar("sm_chaos_break", "12.0", "Seconds between mutators during auto-roulette", FCVAR_NONE, true, 3.0, true, 120.0);

	RegConsoleCmd("sm_chaos", Command_Chaos, "Open Chaos Mod Roulette menu (Admins: start/stop/roll, Players: vote)");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_hChaosHud = CreateHudSynchronizer();

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_OnTakeDamage, Hook_ChaosTakeDamage);
	}

	g_hTickTimer = CreateTimer(0.20, Timer_ChaosTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	StopChaos(false);
	delete g_hTickTimer;
	delete g_hChaosHud;
}

public void OnMapStart()
{
	PrecacheModel(MODEL_METEOR, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound(SOUND_CHAOS_ROLL, true);
	PrecacheSound(SOUND_SWAP, true);
	PrecacheSound(SOUND_BOUNCE, true);
	PrecacheSound(SOUND_METEOR, true);

	StopChaos(false);
	ResetVotes();

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.20, Timer_ChaosTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	StopChaos(false);
	g_hTickTimer = null;
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_ChaosTakeDamage);
	g_bClientAffected[client] = false;
	g_fGroundTime[client] = 0.0;
	g_bWasOnGround[client] = false;
	g_bClientTurboOverlay[client] = false;
	g_bVotedChaos[client] = false;
}

public void OnClientDisconnect(int client)
{
	if (g_bVotedChaos[client])
	{
		g_bVotedChaos[client] = false;
		g_iChaosVotes = (g_iChaosVotes > 0) ? (g_iChaosVotes - 1) : 0;
	}
	g_bClientAffected[client] = false;
	g_bClientTurboOverlay[client] = false;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreChaosAllowed())
		StopChaos(false);
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	StopChaos(false);
	ResetVotes();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	g_fGroundTime[client] = 0.0;
	g_bWasOnGround[client] = false;

	if (g_iActiveMutator != MUTATOR_NONE && IsClientInDim(client, g_iChaosDim))
	{
		RequestFrame(Frame_ApplyMutatorToClient, GetClientUserId(client));
	}
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients && g_bClientAffected[client])
		RestoreClientState(client);
}

public void Frame_ApplyMutatorToClient(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (g_iActiveMutator != MUTATOR_NONE && IsClientInDim(client, g_iChaosDim))
		ApplyMutatorToClient(client, g_iActiveMutator);
}

// =========================================================================
// Helpers
// =========================================================================

bool AreChaosAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (!LibraryExists("server_core"))
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return (StrEqual(mode, "sandbox", false)
		|| StrEqual(mode, "trade", false)
		|| StrEqual(mode, "idle", false));
}

int GetClientDimSafe(int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return 1;
	return Dim_GetClientDimension(client);
}

bool IsClientInDim(int client, int dim)
{
	if (!LibraryExists("dimensions") || dim <= 0)
		return true;
	return (Dim_GetClientDimension(client) == dim);
}

void ResetVotes()
{
	g_iChaosVotes = 0;
	for (int i = 1; i <= MaxClients; i++)
		g_bVotedChaos[i] = false;
}

int CountHumansInDim(int dim)
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			count++;
	}
	return count;
}

void SetVScriptOverlay(int client, const char[] material)
{
	if (!IsClientInGame(client) || IsFakeClient(client))
		return;

	char script[160];
	FormatEx(script, sizeof(script), "self.SetScriptOverlayMaterial(\"%s\")", material);
	SetVariantString(script);
	AcceptEntityInput(client, "RunScriptCode");
}

void ClearVScriptOverlay(int client)
{
	if (!IsClientInGame(client) || IsFakeClient(client))
		return;

	if (GetFeatureStatus(FeatureType_Native, "Overlay_RestorePersonal") == FeatureStatus_Available)
		Overlay_RestorePersonal(client);
	else
		SetVScriptOverlay(client, "");
}

void PrintToChatDim(int dim, const char[] fmt, any ...)
{
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 3);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			PrintToChat(i, "%s", msg);
	}
}

void EmitSoundToDim(int dim, const char[] sample, int entity, float volume, int pitch)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			EmitSoundToClient(i, sample, entity, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, volume, pitch);
	}
}

// =========================================================================
// Commands & Menu (!chaos)
// =========================================================================

public Action Command_Chaos(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!AreChaosAllowed())
	{
		PrintToChat(client, "%s Chaos Mod Roulette is only available in Sandbox and Trade.", CHAOS_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_chaos_admin", ADMFLAG_GENERIC);

	if (args >= 1 && isAdmin)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "start", false) || StrEqual(arg, "on", false))
		{
			StartChaosRoulette(GetClientDimSafe(client));
			return Plugin_Handled;
		}
		else if (StrEqual(arg, "stop", false) || StrEqual(arg, "off", false))
		{
			StopChaos(true);
			return Plugin_Handled;
		}
		else if (StrEqual(arg, "roll", false))
		{
			g_iChaosDim = GetClientDimSafe(client);
			StartMutator(PickRandomMutator());
			return Plugin_Handled;
		}
	}

	ShowChaosMenu(client, isAdmin);
	return Plugin_Handled;
}

void ShowChaosMenu(int client, bool isAdmin)
{
	Menu menu = new Menu(Handler_ChaosMenu);
	if (g_iActiveMutator != MUTATOR_NONE)
		menu.SetTitle("Chaos Mod Roulette (!chaos)\nActive in Dim #%d: %s\n ", g_iChaosDim, g_sMutatorNames[g_iActiveMutator]);
	else if (g_bChaosAutoLoop)
		menu.SetTitle("Chaos Mod Roulette (!chaos)\nAuto-Roulette Active in Dim #%d (Next roll soon)\n ", g_iChaosDim);
	else
		menu.SetTitle("Chaos Mod Roulette (!chaos)\nStatus: Inactive\n ");

	if (isAdmin)
	{
		menu.AddItem("toggle_loop", g_bChaosAutoLoop ? "Stop Auto-Chaos Roulette" : "Start Auto-Chaos Roulette (This Dim)");
		menu.AddItem("roll_now",    "Roll Random Mutator Now");
		menu.AddItem("pick_menu",   "Pick Specific Mutator...");
		if (g_iActiveMutator != MUTATOR_NONE)
			menu.AddItem("end_now", "End Current Mutator Now");
	}
	else
	{
		menu.AddItem("vote_toggle", g_bChaosAutoLoop ? "Vote to STOP Chaos Roulette" : "Vote to START Chaos Roulette (This Dim)");
	}

	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_ChaosMenu(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || !AreChaosAllowed())
		return 0;

	bool isAdmin = CheckCommandAccess(client, "sm_chaos_admin", ADMFLAG_GENERIC);
	char info[24];
	menu.GetItem(param2, info, sizeof(info));

	if (isAdmin)
	{
		if (StrEqual(info, "toggle_loop"))
		{
			if (g_bChaosAutoLoop)
				StopChaos(true);
			else
				StartChaosRoulette(GetClientDimSafe(client));
		}
		else if (StrEqual(info, "roll_now"))
		{
			g_iChaosDim = GetClientDimSafe(client);
			StartMutator(PickRandomMutator());
		}
		else if (StrEqual(info, "pick_menu"))
		{
			ShowPickMutatorMenu(client);
			return 0;
		}
		else if (StrEqual(info, "end_now"))
		{
			EndCurrentMutator(true);
		}
		ShowChaosMenu(client, true);
	}
	else if (StrEqual(info, "vote_toggle"))
	{
		HandleChaosVote(client);
	}
	return 0;
}

void ShowPickMutatorMenu(int client)
{
	Menu menu = new Menu(Handler_PickMutator);
	menu.SetTitle("Pick a Chaos Mutator (Dim #%d)\n ", GetClientDimSafe(client));

	char idxStr[8];
	for (int m = 1; m < MUTATOR_COUNT; m++)
	{
		IntToString(m, idxStr, sizeof(idxStr));
		menu.AddItem(idxStr, g_sMutatorNames[m]);
	}

	menu.ExitBackButton = true;
	menu.Display(client, 30);
}

public int Handler_PickMutator(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack && IsClientInGame(client))
	{
		ShowChaosMenu(client, true);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || !CheckCommandAccess(client, "sm_chaos_admin", ADMFLAG_GENERIC))
		return 0;

	char info[8];
	menu.GetItem(param2, info, sizeof(info));
	int m = StringToInt(info);
	if (m > MUTATOR_NONE && m < MUTATOR_COUNT)
	{
		g_iChaosDim = GetClientDimSafe(client);
		StartMutator(m);
	}
	return 0;
}

void HandleChaosVote(int client)
{
	int dim = GetClientDimSafe(client);
	int humans = CountHumansInDim(dim);
	int needed = RoundToCeil(float(humans) * 0.60);
	if (needed < 1) needed = 1;

	if (g_bVotedChaos[client])
	{
		PrintToChat(client, "%s You already voted! (%d/%d needed)", CHAOS_TAG, g_iChaosVotes, needed);
		return;
	}

	g_bVotedChaos[client] = true;
	g_iChaosVotes++;
	PrintToChatDim(dim, "%s \x03%N\x01 voted to %s Chaos Roulette! (%d/%d — type \x03!chaos\x01 to vote)",
		CHAOS_TAG, client, g_bChaosAutoLoop ? "STOP" : "START", g_iChaosVotes, needed);

	if (g_iChaosVotes >= needed)
	{
		ResetVotes();
		if (g_bChaosAutoLoop)
			StopChaos(true);
		else
			StartChaosRoulette(dim);
	}
}

// =========================================================================
// Mutator Lifecycle
// =========================================================================

void StartChaosRoulette(int dim)
{
	if (g_iActiveMutator != MUTATOR_NONE)
		EndCurrentMutator(false);

	g_iChaosDim = dim;
	g_bChaosAutoLoop = true;
	PrintToChatDim(dim, "%s \x07FF44CCAUTO-CHAOS ROULETTE ENABLED\x01 in Dimension #%d! Rolling first mutator...", CHAOS_TAG, dim);
	StartMutator(PickRandomMutator());
}

void StopChaos(bool announce)
{
	bool wasActive = (g_bChaosAutoLoop || g_iActiveMutator != MUTATOR_NONE);
	g_bChaosAutoLoop = false;
	EndCurrentMutator(false);
	g_fNextRollAt = 0.0;

	if (announce && wasActive)
		PrintToChatDim(g_iChaosDim, "%s Chaos Mod Roulette \x07FF5555STOPPED\x01. Reality restored!", CHAOS_TAG);
}

int PickRandomMutator()
{
	int pick = GetRandomInt(1, MUTATOR_COUNT - 1);
	if (pick == g_iActiveMutator)
		pick = (pick % (MUTATOR_COUNT - 1)) + 1;
	return pick;
}

void StartMutator(int mutator)
{
	if (g_iActiveMutator != MUTATOR_NONE)
		EndCurrentMutator(false);

	g_iActiveMutator = mutator;
	float dur = g_cvDuration.FloatValue;
	float now = GetGameTime();
	g_fMutatorEndsAt = now + dur;
	g_fNextSwapAt = now + 7.5;
	g_fNextMeteorAt = now + 1.2;

	EmitSoundToDim(g_iChaosDim, SOUND_CHAOS_ROLL, SOUND_FROM_PLAYER, 0.85, 100);
	PrintToChatDim(g_iChaosDim, "%s \x07FFCC00%s\x01 (%.0fs) — %s", CHAOS_TAG, g_sMutatorNames[mutator], dur, g_sMutatorDescs[mutator]);

	if (mutator == MUTATOR_BLACKOUT && GetFeatureStatus(FeatureType_Native, "Atmosphere_SetDimTemp") == FeatureStatus_Available)
	{
		Atmosphere_SetDimTemp(g_iChaosDim, 3, dur); // Preset 3 = Midnight Blackout (+ Flashlight)
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, g_iChaosDim))
			ApplyMutatorToClient(i, mutator);
	}
}

void EndCurrentMutator(bool announce)
{
	int prev = g_iActiveMutator;
	g_iActiveMutator = MUTATOR_NONE;
	g_fMutatorEndsAt = 0.0;

	if (prev == MUTATOR_BLACKOUT && GetFeatureStatus(FeatureType_Native, "Atmosphere_SetDimTemp") == FeatureStatus_Available)
	{
		Atmosphere_SetDimTemp(g_iChaosDim, 0, 0.0);
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bClientAffected[i])
			RestoreClientState(i);
		if (g_hChaosHud != null && IsClientInGame(i) && !IsFakeClient(i))
			ClearSyncHud(i, g_hChaosHud);
	}

	if (announce && prev != MUTATOR_NONE)
		PrintToChatDim(g_iChaosDim, "%s \x07FFCC00%s\x01 ended!", CHAOS_TAG, g_sMutatorNames[prev]);

	if (g_bChaosAutoLoop)
		g_fNextRollAt = GetGameTime() + g_cvBreakTime.FloatValue;
}

void ApplyMutatorToClient(int client, int mutator)
{
	g_bClientAffected[client] = true;
	g_fGroundTime[client] = 0.0;

	switch (mutator)
	{
		case MUTATOR_MOON:
		{
			SetEntityGravity(client, 0.22);
		}
		case MUTATOR_TITANS:
		{
			float scale = (client % 2 == 0) ? 1.85 : 0.55;
			SetEntPropFloat(client, Prop_Send, "m_flModelScale", scale);
		}
		case MUTATOR_TURBO:
		{
			TF2_AddCondition(client, TFCond_SpeedBuffAlly, g_cvDuration.FloatValue);
			g_bClientTurboOverlay[client] = true;
			SetVScriptOverlay(client, "effects/dodge_overlay");
		}
	}
}

void RestoreClientState(int client)
{
	g_bClientAffected[client] = false;
	g_fGroundTime[client] = 0.0;

	if (!IsClientInGame(client))
		return;

	SetEntityGravity(client, 1.0);
	if (HasEntProp(client, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);

	if (TF2_IsPlayerInCondition(client, TFCond_SpeedBuffAlly))
		TF2_RemoveCondition(client, TFCond_SpeedBuffAlly);

	if (g_bClientTurboOverlay[client])
	{
		g_bClientTurboOverlay[client] = false;
		ClearVScriptOverlay(client);
	}
}

// =========================================================================
// Chaos Tick & Mutator Mechanics
// =========================================================================

public Action Timer_ChaosTick(Handle timer)
{
	if (!AreChaosAllowed())
		return Plugin_Continue;

	float now = GetGameTime();

	// Auto-roll next mutator after break
	if (g_iActiveMutator == MUTATOR_NONE)
	{
		if (g_bChaosAutoLoop && g_fNextRollAt > 0.0 && now >= g_fNextRollAt)
		{
			if (CountHumansInDim(g_iChaosDim) > 0)
				StartMutator(PickRandomMutator());
			else
				g_fNextRollAt = now + 5.0;
		}
		return Plugin_Continue;
	}

	if (now >= g_fMutatorEndsAt)
	{
		EndCurrentMutator(true);
		return Plugin_Continue;
	}

	int remSecs = RoundToCeil(g_fMutatorEndsAt - now);

	// Periodic global events for active mutator
	if (g_iActiveMutator == MUTATOR_SWAP && now >= g_fNextSwapAt)
	{
		g_fNextSwapAt = now + 8.0;
		DoPositionSwaps();
	}
	else if (g_iActiveMutator == MUTATOR_METEOR && now >= g_fNextMeteorAt)
	{
		g_fNextMeteorAt = now + 1.35;
		SpawnMeteorInDim(g_iChaosDim);
	}

	// Per-player checks & HUD
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
			continue;

		bool inDim = IsClientInDim(i, g_iChaosDim);
		if (!inDim)
		{
			if (g_bClientAffected[i])
				RestoreClientState(i);
			continue;
		}

		if (!IsFakeClient(i) && g_hChaosHud != null)
		{
			SetHudTextParams(-1.0, 0.13, 0.35, 255, 110, 225, 255, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(i, g_hChaosHud, "[CHAOS] %s (%ds)\n%s", g_sMutatorNames[g_iActiveMutator], remSecs, g_sMutatorDescs[g_iActiveMutator]);
		}

		if (!IsPlayerAlive(i))
			continue;

		if (!g_bClientAffected[i])
			ApplyMutatorToClient(i, g_iActiveMutator);

		bool onGround = (GetEntityFlags(i) & FL_ONGROUND) != 0;

		if (g_iActiveMutator == MUTATOR_LAVA)
		{
			if (onGround)
			{
				g_fGroundTime[i] += 0.20;
				if (g_fGroundTime[i] >= 1.4)
				{
					TF2_IgnitePlayer(i, i, 2.5);
					g_fGroundTime[i] = 0.6;
				}
			}
			else
			{
				g_fGroundTime[i] = 0.0;
			}
		}
		else if (g_iActiveMutator == MUTATOR_BOUNCY)
		{
			if (onGround && !g_bWasOnGround[i])
			{
				float vel[3];
				GetEntPropVector(i, Prop_Data, "m_vecVelocity", vel);
				vel[2] = GetRandomFloat(520.0, 720.0);
				TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, vel);
				EmitSoundToClient(i, SOUND_BOUNCE, i, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7, GetRandomInt(95, 120));
			}
		}

		g_bWasOnGround[i] = onGround;
	}

	return Plugin_Continue;
}

public Action Hook_ChaosTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (g_iActiveMutator != MUTATOR_REVERSE_KB)
		return Plugin_Continue;

	if (victim <= 0 || victim > MaxClients || attacker <= 0 || attacker > MaxClients || victim == attacker)
		return Plugin_Continue;

	if (!IsClientInGame(victim) || !IsClientInGame(attacker) || !IsClientInDim(victim, g_iChaosDim))
		return Plugin_Continue;

	float vPos[3], aPos[3], pull[3];
	GetClientAbsOrigin(victim, vPos);
	GetClientAbsOrigin(attacker, aPos);
	SubtractVectors(aPos, vPos, pull);
	NormalizeVector(pull, pull);
	ScaleVector(pull, 620.0);
	pull[2] = 280.0;
	TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, pull);

	return Plugin_Continue;
}

void DoPositionSwaps()
{
	int pool[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, g_iChaosDim))
			pool[count++] = i;
	}

	if (count < 2)
		return;

	// Shuffle pool
	for (int i = count - 1; i > 0; i--)
	{
		int j = GetRandomInt(0, i);
		int tmp = pool[i];
		pool[i] = pool[j];
		pool[j] = tmp;
	}

	float posA[3], angA[3], velA[3], posB[3], angB[3], velB[3];
	for (int i = 0; i + 1 < count; i += 2)
	{
		int a = pool[i];
		int b = pool[i + 1];

		GetClientAbsOrigin(a, posA); GetClientEyeAngles(a, angA); GetEntPropVector(a, Prop_Data, "m_vecVelocity", velA);
		GetClientAbsOrigin(b, posB); GetClientEyeAngles(b, angB); GetEntPropVector(b, Prop_Data, "m_vecVelocity", velB);

		TeleportEntity(a, posB, angB, velB);
		TeleportEntity(b, posA, angA, velA);

		EmitSoundToClient(a, SOUND_SWAP, a, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 110);
		EmitSoundToClient(b, SOUND_SWAP, b, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 110);
	}
}

void SpawnMeteorInDim(int dim)
{
	int pool[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, dim))
			pool[count++] = i;
	}
	if (count == 0)
		return;

	int target = pool[GetRandomInt(0, count - 1)];
	float tPos[3], spawnPos[3];
	GetClientAbsOrigin(target, tPos);

	spawnPos[0] = tPos[0] + GetRandomFloat(-320.0, 320.0);
	spawnPos[1] = tPos[1] + GetRandomFloat(-320.0, 320.0);
	spawnPos[2] = tPos[2] + 650.0;

	int rock = CreateEntityByName("prop_physics_override");
	if (rock == -1)
		return;

	DispatchKeyValue(rock, "model", MODEL_METEOR);
	DispatchKeyValueVector(rock, "origin", spawnPos);
	DispatchSpawn(rock);
	ActivateEntity(rock);
	SetEntPropFloat(rock, Prop_Send, "m_flModelScale", 1.6);
	SetEntityRenderMode(rock, RENDER_TRANSCOLOR);
	SetEntityRenderColor(rock, 255, 95, 25, 255);
	IgniteEntity(rock, 4.0);

	if (LibraryExists("dimensions"))
		Dim_SetEntityDimension(rock, dim);

	float vel[3] = { 0.0, 0.0, -900.0 };
	vel[0] = GetRandomFloat(-140.0, 140.0);
	vel[1] = GetRandomFloat(-140.0, 140.0);
	float spin[3] = { 260.0, -220.0, 180.0 };

	if (GetFeatureStatus(FeatureType_Native, "Phys_IsPhysicsObject") == FeatureStatus_Available && Phys_IsPhysicsObject(rock))
		Phys_SetVelocity(rock, vel, spin, true);
	TeleportEntity(rock, NULL_VECTOR, NULL_VECTOR, vel);

	DataPack dp;
	CreateDataTimer(1.35, Timer_MeteorImpact, dp, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
	dp.WriteCell(EntIndexToEntRef(rock));
	dp.WriteCell(dim);
}

public Action Timer_MeteorImpact(Handle timer, DataPack dp)
{
	dp.Reset();
	int rockRef = dp.ReadCell();
	int dim = dp.ReadCell();

	int rock = EntRefToEntIndex(rockRef);
	if (rock == INVALID_ENT_REFERENCE || !IsValidEntity(rock))
		return Plugin_Stop;

	float pos[3];
	GetEntPropVector(rock, Prop_Send, "m_vecOrigin", pos);
	AcceptEntityInput(rock, "Kill");

	EmitSoundToDim(dim, SOUND_METEOR, SOUND_FROM_PLAYER, 0.65, GetRandomInt(85, 110));

	if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
	{
		int col[4] = { 255, 110, 30, 230 };
		TE_SetupBeamRingPoint(pos, 16.0, 280.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.5, 14.0, 0.0, col, 10, 0);
		int clients[MAXPLAYERS + 1], cnt = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
				clients[cnt++] = i;
		}
		if (cnt > 0) TE_Send(clients, cnt);
	}

	float pPos[3], push[3];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim))
			continue;

		GetClientAbsOrigin(i, pPos);
		float dist = GetVectorDistance(pPos, pos);
		if (dist > 260.0)
			continue;

		SubtractVectors(pPos, pos, push);
		NormalizeVector(push, push);
		ScaleVector(push, 550.0);
		push[2] = 360.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
		SDKHooks_TakeDamage(i, 0, 0, 35.0, DMG_BLAST | DMG_BURN);
	}

	return Plugin_Stop;
}
