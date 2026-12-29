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

#define PLUGIN_VERSION "2.0.0"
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
#define MUTATOR_ICERINK     10
#define MUTATOR_CRITFEST    11
#define MUTATOR_BUMPERCARS  12
#define MUTATOR_BLASTJUMP   13
#define MUTATOR_CLASSROUL   14
#define MUTATOR_HOTPOTATO   15
#define MUTATOR_COUNT       16

#define MODEL_METEOR_1 "models/props_coalmines/boulder1.mdl"
#define MODEL_METEOR_2 "models/props_coalmines/boulder2.mdl"
#define MODEL_METEOR_3 "models/props_coalmines/boulder3.mdl"
#define SOUND_CHAOS_ROLL "misc/halloween/merasmus_appear.wav"
#define SOUND_SWAP "weapons/teleporter_send.wav"
#define SOUND_BOUNCE "weapons/bumper_car_hit_ball.wav"
#define SOUND_METEOR "ambient/explosions/explode_4.wav"
#define SOUND_TICK "buttons/blip1.wav"

static const char g_sMutatorNames[MUTATOR_COUNT][] =
{
	"None",
	"THE FLOOR IS LAVA",
	"MOON GRAVITY",
	"GIANTS VS. TINY GREMLINS",
	"POSITION SWAP",
	"BOUNCY PINBALL WORLD",
	"METEOR SHOWER",
	"REVERSE KNOCKBACK",
	"HYPER TURBO",
	"MIDNIGHT BLACKOUT",
	"SLIPPERY ICE RINK",
	"CRIT FEST",
	"BUMPER CAR DERBY",
	"EXPLOSIVE JUMPING",
	"CLASS ROULETTE",
	"HOT POTATO"
};

static const char g_sMutatorDescs[MUTATOR_COUNT][] =
{
	"",
	"Rising lava! Climb high (spawn is safe)!",
	"Ultra-low 0.22x moon gravity!",
	"Giants vs. tiny gremlins (noblock ON, /stuck if needed)!",
	"Random players swap places every 8s!",
	"Touch the ground and get launched like a pinball!",
	"Watch the skies — fast deadly meteors incoming!",
	"Shooting enemies yanks them TOWARD you!",
	"Max 520 HU/s speed & adrenaline rush for all classes!",
	"Pitch-black darkness — use !flashlight!",
	"Zero friction — slide around like a hockey puck!",
	"100% Critical Hits for everyone!",
	"Halloween Bumper Cars for all!",
	"Every jump triggers a shockwave blast!",
	"Random TF2 class shuffle every 10 seconds!",
	"Hit someone to pass the ticking bomb before it blows!"
};

// ConVars
ConVar g_cvEnabled;
ConVar g_cvDuration;
ConVar g_cvBreakTime;

// Active Chaos state
bool g_bChaosAutoLoop = false;
int g_iChaosDim = 1;
int g_iActiveMutator = MUTATOR_NONE;
float g_fMutatorEndsAt = 0.0;
float g_fNextRollAt = 0.0;
float g_fNextSwapAt = 0.0;
float g_fNextMeteorAt = 0.0;
float g_fNextClassShuffleAt = 0.0;
float g_fLavaBaseZ = 0.0;
float g_fLavaCurrentZ = 0.0;
float g_fNextLavaVisualAt = 0.0;

// Hot Potato state
int g_iPotatoUserId = 0;
float g_fPotatoExplodeAt = 0.0;

// Per-player tracked state
bool g_bClientAffected[MAXPLAYERS + 1];
bool g_bInSpawnRoom[MAXPLAYERS + 1];
bool g_bWasOnGround[MAXPLAYERS + 1];
bool g_bClientTurboOverlay[MAXPLAYERS + 1];
float g_fLastSlideVel[MAXPLAYERS + 1][3];
bool g_bWantGiant[MAXPLAYERS + 1];
bool g_bScaledGiant[MAXPLAYERS + 1];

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
	description = "Dimension-isolated Chaos Mod reality mutator roulette (!chaos) with 15 wild 30s effects",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Core_IsFriendlyMode");
	MarkNativeAsOptional("Core_IsGodMode");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Atmosphere_SetDimTemp");
	MarkNativeAsOptional("Overlay_RestorePersonal");
	MarkNativeAsOptional("Phys_IsPhysicsObject");
	MarkNativeAsOptional("Phys_SetVelocity");
	MarkNativeAsOptional("Phys_Wake");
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

	HookSpawnRooms();
	g_hTickTimer = CreateTimer(0.15, Timer_ChaosTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	StopChaos(false);
	delete g_hTickTimer;
	delete g_hChaosHud;
}

public void OnMapStart()
{
	PrecacheModel(MODEL_METEOR_1, true);
	PrecacheModel(MODEL_METEOR_2, true);
	PrecacheModel(MODEL_METEOR_3, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound(SOUND_CHAOS_ROLL, true);
	PrecacheSound(SOUND_SWAP, true);
	PrecacheSound(SOUND_BOUNCE, true);
	PrecacheSound(SOUND_METEOR, true);
	PrecacheSound(SOUND_TICK, true);

	StopChaos(false);
	ResetVotes();
	HookSpawnRooms();

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.15, Timer_ChaosTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	StopChaos(false);
	g_hTickTimer = null;
}

void HookSpawnRooms()
{
	for (int i = 1; i <= MaxClients; i++)
		g_bInSpawnRoom[i] = false;

	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_respawnroom")) != -1)
	{
		SDKHook(ent, SDKHook_StartTouch, Hook_SpawnStartTouch);
		SDKHook(ent, SDKHook_EndTouch, Hook_SpawnEndTouch);
	}
}

public Action Hook_SpawnStartTouch(int entity, int other)
{
	if (other > 0 && other <= MaxClients)
		g_bInSpawnRoom[other] = true;
	return Plugin_Continue;
}

public Action Hook_SpawnEndTouch(int entity, int other)
{
	if (other > 0 && other <= MaxClients)
		g_bInSpawnRoom[other] = false;
	return Plugin_Continue;
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_ChaosTakeDamage);
	g_bClientAffected[client] = false;
	g_bInSpawnRoom[client] = false;
	g_bWasOnGround[client] = false;
	g_bClientTurboOverlay[client] = false;
	g_bVotedChaos[client] = false;
	g_bWantGiant[client] = false;
	g_bScaledGiant[client] = false;
}

public void OnClientDisconnect(int client)
{
	if (g_bVotedChaos[client])
	{
		g_bVotedChaos[client] = false;
		g_iChaosVotes = (g_iChaosVotes > 0) ? (g_iChaosVotes - 1) : 0;
	}
	g_bClientAffected[client] = false;
	g_bInSpawnRoom[client] = false;
	g_bClientTurboOverlay[client] = false;
	g_bWantGiant[client] = false;
	g_bScaledGiant[client] = false;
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
	HookSpawnRooms();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	g_bWasOnGround[client] = false;
	g_bScaledGiant[client] = false;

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

bool IsClientProtectedFromChaos(int client)
{
	if (GetEntProp(client, Prop_Data, "m_takedamage") == 0)
		return true;

	if (LibraryExists("server_core"))
	{
		if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(client))
			return true;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(client))
			return true;
	}

	return false;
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

public bool TraceFilter_WorldAndProps(int entity, int contentsMask, int client)
{
	return (entity != client && entity > MaxClients);
}

bool CanScaleSafelyTo(int client, float scale)
{
	float pos[3], mins[3], maxs[3];
	GetClientAbsOrigin(client, pos);
	mins[0] = -24.0 * scale;
	mins[1] = -24.0 * scale;
	mins[2] = 2.0;
	maxs[0] = 24.0 * scale;
	maxs[1] = 24.0 * scale;
	maxs[2] = 82.0 * scale;

	Handle tr = TR_TraceHullFilterEx(pos, pos, mins, maxs, MASK_PLAYERSOLID, TraceFilter_WorldAndProps, client);
	bool hit = TR_DidHit(tr);
	delete tr;
	return !hit;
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
		else if (StrEqual(arg, "lowgrav", false) || StrEqual(arg, "moon", false))
		{
			g_iChaosDim = GetClientDimSafe(client);
			StartMutator(MUTATOR_MOON);
			return Plugin_Handled;
		}
		else if (StrEqual(arg, "hotpotato", false) || StrEqual(arg, "potato", false))
		{
			g_iChaosDim = GetClientDimSafe(client);
			StartMutator(MUTATOR_HOTPOTATO);
			return Plugin_Handled;
		}
		else if (StrEqual(arg, "classswap", false) || StrEqual(arg, "roulette", false))
		{
			g_iChaosDim = GetClientDimSafe(client);
			StartMutator(MUTATOR_CLASSROUL);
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
		menu.SetTitle("Chaos Mod Roulette (!chaos)\nStatus: Inactive (%d Mutators)\n ", MUTATOR_COUNT - 1);

	if (isAdmin)
	{
		menu.AddItem("toggle_loop", g_bChaosAutoLoop ? "Stop Auto-Chaos Roulette" : "Start Auto-Chaos Roulette (This Dim)");
		menu.AddItem("roll_now",    "Roll Random Mutator Now");
		menu.AddItem("pick_menu",   "Pick Specific Mutator (15 Options)...");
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
	menu.Display(client, MENU_TIME_FOREVER);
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
	g_fNextMeteorAt = now + 0.85;
	g_fNextClassShuffleAt = now + 10.0;
	g_fNextLavaVisualAt = now + 0.3;
	g_iPotatoUserId = 0;

	EmitSoundToDim(g_iChaosDim, SOUND_CHAOS_ROLL, SOUND_FROM_PLAYER, 0.85, 100);
	PrintToChatDim(g_iChaosDim, "%s \x07FFCC00%s\x01 (%.0fs) — %s", CHAOS_TAG, g_sMutatorNames[mutator], dur, g_sMutatorDescs[mutator]);

	if (mutator == MUTATOR_BLACKOUT && GetFeatureStatus(FeatureType_Native, "Atmosphere_SetDimTemp") == FeatureStatus_Available)
	{
		Atmosphere_SetDimTemp(g_iChaosDim, 3, dur);
	}
	else if (mutator == MUTATOR_LAVA)
	{
		// Establish base floor Z from the lowest alive non-spawn player in this dimension
		bool found = false;
		float minZ = 99999.0;
		float pos[3];
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, g_iChaosDim) && !g_bInSpawnRoom[i])
			{
				GetClientAbsOrigin(i, pos);
				if (!found || pos[2] < minZ)
				{
					minZ = pos[2];
					found = true;
				}
			}
		}
		if (!found)
		{
			for (int i = 1; i <= MaxClients; i++)
			{
				if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, g_iChaosDim))
				{
					GetClientAbsOrigin(i, pos);
					minZ = pos[2];
					found = true;
					break;
				}
			}
		}
		g_fLavaBaseZ = found ? (minZ - 12.0) : 0.0;
		g_fLavaCurrentZ = g_fLavaBaseZ;
	}
	else if (mutator == MUTATOR_CLASSROUL)
	{
		ShuffleClassesInDim(g_iChaosDim);
	}
	else if (mutator == MUTATOR_HOTPOTATO)
	{
		PickNewPotatoHolder(g_iChaosDim);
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

	if (g_iPotatoUserId != 0)
	{
		int holder = GetClientOfUserId(g_iPotatoUserId);
		if (holder > 0 && IsClientInGame(holder))
			SetEntProp(holder, Prop_Send, "m_bGlowEnabled", 0);
		g_iPotatoUserId = 0;
	}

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
	g_bWantGiant[client] = false;
	g_bScaledGiant[client] = false;

	switch (mutator)
	{
		case MUTATOR_MOON:
		{
			SetEntityGravity(client, 0.22);
		}
		case MUTATOR_TITANS:
		{
			// Enable noblock so Giants never get stuck inside other players
			SetEntProp(client, Prop_Data, "m_CollisionGroup", 2);
			if (client % 2 == 0)
			{
				g_bWantGiant[client] = true;
				if (!g_bInSpawnRoom[client] && CanScaleSafelyTo(client, 1.55))
				{
					SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.55);
					g_bScaledGiant[client] = true;
				}
			}
			else
			{
				SetEntPropFloat(client, Prop_Send, "m_flModelScale", 0.55);
			}
		}
		case MUTATOR_TURBO:
		{
			TF2_AddCondition(client, TFCond_SpeedBuffAlly, g_cvDuration.FloatValue);
			TF2_AddCondition(client, TFCond_CritHype, g_cvDuration.FloatValue);
			SetEntPropFloat(client, Prop_Send, "m_flMaxspeed", 520.0);
			g_bClientTurboOverlay[client] = true;
			SetVScriptOverlay(client, "effects/dodge_overlay");
		}
		case MUTATOR_CRITFEST:
		{
			TF2_AddCondition(client, TFCond_CritOnFirstBlood, g_cvDuration.FloatValue);
		}
		case MUTATOR_BUMPERCARS:
		{
			TF2_AddCondition(client, TFCond_HalloweenKart, g_cvDuration.FloatValue);
		}
	}
}

void RestoreClientState(int client)
{
	g_bClientAffected[client] = false;
	g_bWantGiant[client] = false;
	g_bScaledGiant[client] = false;

	if (!IsClientInGame(client))
		return;

	SetEntityGravity(client, 1.0);
	SetEntProp(client, Prop_Data, "m_CollisionGroup", 5);
	SetEntProp(client, Prop_Send, "m_bGlowEnabled", 0);

	if (HasEntProp(client, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);

	if (TF2_IsPlayerInCondition(client, TFCond_SpeedBuffAlly))
		TF2_RemoveCondition(client, TFCond_SpeedBuffAlly);
	if (TF2_IsPlayerInCondition(client, TFCond_CritHype))
		TF2_RemoveCondition(client, TFCond_CritHype);
	if (TF2_IsPlayerInCondition(client, TFCond_CritOnFirstBlood))
		TF2_RemoveCondition(client, TFCond_CritOnFirstBlood);
	if (TF2_IsPlayerInCondition(client, TFCond_HalloweenKart))
		TF2_RemoveCondition(client, TFCond_HalloweenKart);

	if (IsPlayerAlive(client))
	{
		// Brief 0.05s condition pulse forces TF2 to recalculate natural class maxspeed cleanly
		TF2_AddCondition(client, TFCond_SpeedBuffAlly, 0.05);
	}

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

	// Periodic global mechanics
	if (g_iActiveMutator == MUTATOR_SWAP && now >= g_fNextSwapAt)
	{
		g_fNextSwapAt = now + 8.0;
		DoPositionSwaps();
	}
	else if (g_iActiveMutator == MUTATOR_METEOR && now >= g_fNextMeteorAt)
	{
		g_fNextMeteorAt = now + 0.85;
		SpawnMeteorInDim(g_iChaosDim);
	}
	else if (g_iActiveMutator == MUTATOR_CLASSROUL && now >= g_fNextClassShuffleAt)
	{
		g_fNextClassShuffleAt = now + 10.0;
		ShuffleClassesInDim(g_iChaosDim);
	}
	else if (g_iActiveMutator == MUTATOR_HOTPOTATO)
	{
		TickHotPotato(now);
	}
	else if (g_iActiveMutator == MUTATOR_LAVA)
	{
		// Slowly creep lava upward at +10 HU/s (capped at +220 HU above base)
		if (g_fLavaCurrentZ < g_fLavaBaseZ + 220.0)
			g_fLavaCurrentZ += 1.5; // 1.5 HU per 0.15s = 10 HU/s

		if (now >= g_fNextLavaVisualAt)
		{
			g_fNextLavaVisualAt = now + 0.45;
			DrawLavaSurfaceInDim(g_iChaosDim, g_fLavaCurrentZ);
		}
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
			SetHudTextParams(-1.0, 0.13, 0.30, 255, 110, 225, 255, 0, 0.0, 0.0, 0.0);
			if (g_iActiveMutator == MUTATOR_LAVA)
			{
				int rise = RoundToNearest(g_fLavaCurrentZ - g_fLavaBaseZ);
				ShowSyncHudText(i, g_hChaosHud, "[CHAOS] %s (%ds) | Lava: +%d HU\n%s",
					g_sMutatorNames[g_iActiveMutator], remSecs, rise, g_sMutatorDescs[g_iActiveMutator]);
			}
			else
			{
				ShowSyncHudText(i, g_hChaosHud, "[CHAOS] %s (%ds)\n%s",
					g_sMutatorNames[g_iActiveMutator], remSecs, g_sMutatorDescs[g_iActiveMutator]);
			}
		}

		if (!IsPlayerAlive(i))
			continue;

		if (!g_bClientAffected[i])
			ApplyMutatorToClient(i, g_iActiveMutator);

		bool onGround = (GetEntityFlags(i) & FL_ONGROUND) != 0;

		if (g_iActiveMutator == MUTATOR_LAVA)
		{
			if (!g_bInSpawnRoom[i] && !IsClientProtectedFromChaos(i))
			{
				float pPos[3];
				GetClientAbsOrigin(i, pPos);
				if (pPos[2] <= g_fLavaCurrentZ)
				{
					TF2_IgnitePlayer(i, i, 2.5);
					SDKHooks_TakeDamage(i, 0, 0, 12.0, DMG_BURN);
				}
			}
		}
		else if (g_iActiveMutator == MUTATOR_BOUNCY)
		{
			if (onGround && !g_bWasOnGround[i])
			{
				float vel[3];
				GetEntPropVector(i, Prop_Data, "m_vecVelocity", vel);
				vel[0] += GetRandomFloat(-900.0, 900.0);
				vel[1] += GetRandomFloat(-900.0, 900.0);
				vel[2] = GetRandomFloat(950.0, 1320.0);
				TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, vel);
				EmitSoundToClient(i, SOUND_BOUNCE, i, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, GetRandomInt(90, 125));
			}
		}
		else if (g_iActiveMutator == MUTATOR_TURBO)
		{
			// Keep Scout & all classes boosted to true 520 HU/s speed cap
			SetEntPropFloat(i, Prop_Send, "m_flMaxspeed", 520.0);
		}
		else if (g_iActiveMutator == MUTATOR_TITANS)
		{
			SetEntProp(i, Prop_Data, "m_CollisionGroup", 2);
			if (g_bWantGiant[i] && !g_bScaledGiant[i] && !g_bInSpawnRoom[i] && CanScaleSafelyTo(i, 1.55))
			{
				SetEntPropFloat(i, Prop_Send, "m_flModelScale", 1.55);
				g_bScaledGiant[i] = true;
			}
		}
		else if (g_iActiveMutator == MUTATOR_ICERINK)
		{
			float vel[3];
			GetEntPropVector(i, Prop_Data, "m_vecVelocity", vel);
			if (onGround)
			{
				// Blend current velocity with previous frame momentum for slick ice-skating glide
				float spd = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
				float prevSpd = SquareRoot(g_fLastSlideVel[i][0] * g_fLastSlideVel[i][0] + g_fLastSlideVel[i][1] * g_fLastSlideVel[i][1]);
				if (prevSpd > 80.0 && spd < prevSpd * 0.94)
				{
					vel[0] = g_fLastSlideVel[i][0] * 0.94 + vel[0] * 0.14;
					vel[1] = g_fLastSlideVel[i][1] * 0.94 + vel[1] * 0.14;
					TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, vel);
				}
			}
			g_fLastSlideVel[i] = vel;
		}
		else if (g_iActiveMutator == MUTATOR_BLASTJUMP)
		{
			if (!onGround && g_bWasOnGround[i])
			{
				float vel[3];
				GetEntPropVector(i, Prop_Data, "m_vecVelocity", vel);
				if (vel[2] > 180.0)
				{
					TriggerJumpShockwave(i);
				}
			}
		}

		g_bWasOnGround[i] = onGround;
	}

	return Plugin_Continue;
}

void DrawLavaSurfaceInDim(int dim, float lavaZ)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int clients[MAXPLAYERS + 1], cnt = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, dim))
			clients[cnt++] = i;
	}
	if (cnt == 0)
		return;

	int col[4] = { 255, 75, 10, 190 };
	float pPos[3];
	int ringsDrawn = 0;

	for (int i = 1; i <= MaxClients && ringsDrawn < 4; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim) || g_bInSpawnRoom[i])
			continue;

		GetClientAbsOrigin(i, pPos);
		pPos[2] = lavaZ;
		TE_SetupBeamRingPoint(pPos, 40.0, 520.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.55, 18.0, 2.0, col, 10, 0);
		TE_Send(clients, cnt);
		ringsDrawn++;
	}
}

void TriggerJumpShockwave(int jumper)
{
	float jPos[3], pPos[3], push[3];
	GetClientAbsOrigin(jumper, jPos);

	EmitSoundToDim(g_iChaosDim, SOUND_METEOR, jumper, 0.45, GetRandomInt(115, 135));

	if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
	{
		int clients[MAXPLAYERS + 1], cnt = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && IsClientInDim(i, g_iChaosDim))
				clients[cnt++] = i;
		}
		if (cnt > 0)
		{
			int col[4] = { 255, 190, 50, 220 };
			TE_SetupBeamRingPoint(jPos, 12.0, 240.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.35, 10.0, 0.0, col, 10, 0);
			TE_Send(clients, cnt);
		}
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == jumper || !IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, g_iChaosDim))
			continue;

		GetClientAbsOrigin(i, pPos);
		if (GetVectorDistance(jPos, pPos) > 240.0)
			continue;

		SubtractVectors(pPos, jPos, push);
		NormalizeVector(push, push);
		ScaleVector(push, 720.0);
		push[2] = 480.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
	}
}

void ShuffleClassesInDim(int dim)
{
	PrintToChatDim(dim, "%s \x07AA44FFCLASS ROULETTE!\x01 Shuffling everyone's class!", CHAOS_TAG);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim))
			continue;
		TFClassType rnd = view_as<TFClassType>(GetRandomInt(1, 9));
		TF2_SetPlayerClass(i, rnd, false, true);
		TF2_RegeneratePlayer(i);
	}
}

void PickNewPotatoHolder(int dim)
{
	int pool[MAXPLAYERS + 1], count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, dim) && !IsClientProtectedFromChaos(i))
			pool[count++] = i;
	}
	if (count == 0)
	{
		g_iPotatoUserId = 0;
		return;
	}

	int chosen = pool[GetRandomInt(0, count - 1)];
	g_iPotatoUserId = GetClientUserId(chosen);
	g_fPotatoExplodeAt = GetGameTime() + 8.0;
	SetEntProp(chosen, Prop_Send, "m_bGlowEnabled", 1);
	PrintToChatDim(dim, "%s \x07FF5555HOT POTATO!\x01 \x03%N\x01 has the bomb (8s) — damage anyone to pass it!", CHAOS_TAG, chosen);
}

void TickHotPotato(float now)
{
	int holder = (g_iPotatoUserId != 0) ? GetClientOfUserId(g_iPotatoUserId) : 0;
	if (holder <= 0 || !IsClientInGame(holder) || !IsPlayerAlive(holder) || !IsClientInDim(holder, g_iChaosDim) || IsClientProtectedFromChaos(holder))
	{
		if (holder > 0 && IsClientInGame(holder))
			SetEntProp(holder, Prop_Send, "m_bGlowEnabled", 0);
		PickNewPotatoHolder(g_iChaosDim);
		return;
	}

	if (now >= g_fPotatoExplodeAt)
	{
		SetEntProp(holder, Prop_Send, "m_bGlowEnabled", 0);
		float pos[3];
		GetClientAbsOrigin(holder, pos);
		EmitSoundToDim(g_iChaosDim, SOUND_METEOR, SOUND_FROM_PLAYER, 0.8, 95);
		PrintToChatDim(g_iChaosDim, "%s \x07FF3333BOOM!\x01 \x03%N\x01 held the Hot Potato too long!", CHAOS_TAG, holder);
		ForcePlayerSuicide(holder);
		g_iPotatoUserId = 0;
		PickNewPotatoHolder(g_iChaosDim);
	}
}

public Action Hook_ChaosTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (victim <= 0 || victim > MaxClients || attacker <= 0 || attacker > MaxClients || victim == attacker)
		return Plugin_Continue;

	if (!IsClientInGame(victim) || !IsClientInGame(attacker) || !IsClientInDim(victim, g_iChaosDim))
		return Plugin_Continue;

	if (g_iActiveMutator == MUTATOR_REVERSE_KB)
	{
		float vPos[3], aPos[3], pull[3];
		GetClientAbsOrigin(victim, vPos);
		GetClientAbsOrigin(attacker, aPos);
		SubtractVectors(aPos, vPos, pull);
		NormalizeVector(pull, pull);
		ScaleVector(pull, 650.0);
		pull[2] = 300.0;
		TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, pull);
	}
	else if (g_iActiveMutator == MUTATOR_HOTPOTATO && g_iPotatoUserId != 0 && GetClientUserId(attacker) == g_iPotatoUserId)
	{
		SetEntProp(attacker, Prop_Send, "m_bGlowEnabled", 0);
		g_iPotatoUserId = GetClientUserId(victim);
		g_fPotatoExplodeAt = GetGameTime() + 8.0;
		SetEntProp(victim, Prop_Send, "m_bGlowEnabled", 1);
		EmitSoundToClient(victim, SOUND_TICK, victim, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.9, 120);
		PrintToChatDim(g_iChaosDim, "%s \x03%N\x01 passed the \x07FF5555Hot Potato\x01 to \x03%N\x01!", CHAOS_TAG, attacker, victim);
	}

	return Plugin_Continue;
}

void DoPositionSwaps()
{
	int pool[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, g_iChaosDim) && !g_bInSpawnRoom[i])
			pool[count++] = i;
	}

	if (count < 2)
		return;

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
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsClientInDim(i, dim) && !g_bInSpawnRoom[i])
			pool[count++] = i;
	}
	if (count == 0)
		return;

	int target = pool[GetRandomInt(0, count - 1)];
	float tPos[3], spawnPos[3];
	GetClientAbsOrigin(target, tPos);

	spawnPos[0] = tPos[0] + GetRandomFloat(-360.0, 360.0);
	spawnPos[1] = tPos[1] + GetRandomFloat(-360.0, 360.0);
	spawnPos[2] = tPos[2] + 920.0;

	int rock = CreateEntityByName("prop_dynamic_override");
	if (rock == -1)
		return;

	int pick = GetRandomInt(0, 2);
	if (pick == 0)
		DispatchKeyValue(rock, "model", MODEL_METEOR_1);
	else if (pick == 1)
		DispatchKeyValue(rock, "model", MODEL_METEOR_2);
	else
		DispatchKeyValue(rock, "model", MODEL_METEOR_3);
	DispatchKeyValue(rock, "targetname", "chaos_meteor");
	DispatchKeyValue(rock, "solid", "2");
	DispatchKeyValueVector(rock, "origin", spawnPos);
	DispatchSpawn(rock);
	ActivateEntity(rock);

	float mins[3] = { -28.0, -28.0, -28.0 };
	float maxs[3] = {  28.0,  28.0,  28.0 };
	SetEntPropVector(rock, Prop_Send, "m_vecMins", mins);
	SetEntPropVector(rock, Prop_Send, "m_vecMaxs", maxs);
	SetEntProp(rock, Prop_Send, "m_nSolidType", 2);   // SOLID_BBOX
	SetEntProp(rock, Prop_Send, "m_usSolidFlags", 8); // FSOLID_TRIGGER
	SetEntPropFloat(rock, Prop_Send, "m_flModelScale", GetRandomFloat(0.65, 1.05));
	SetEntityRenderMode(rock, RENDER_TRANSCOLOR);
	SetEntityRenderColor(rock, 255, 95, 25, 255);
	IgniteEntity(rock, 5.0);

	if (LibraryExists("dimensions"))
		Dim_SetEntityDimension(rock, dim);

	// MOVETYPE_FLYGRAVITY with 3.2x gravity gives heavy, fast-accelerating boulders with zero Havok air-drag
	SetEntityMoveType(rock, MOVETYPE_FLYGRAVITY);
	SetEntityGravity(rock, 3.2);

	float ang[3], vel[3];
	ang[0] = GetRandomFloat(0.0, 360.0);
	ang[1] = GetRandomFloat(0.0, 360.0);
	ang[2] = GetRandomFloat(0.0, 360.0);

	vel[0] = GetRandomFloat(-260.0, 260.0);
	vel[1] = GetRandomFloat(-260.0, 260.0);
	vel[2] = GetRandomFloat(-2250.0, -1850.0);
	TeleportEntity(rock, spawnPos, ang, vel);

	// Detonate immediately on impact with ground, props, or players
	SDKHook(rock, SDKHook_StartTouch, Hook_MeteorTouch);

	// Safety fallback timer in case meteor falls into skybox/void
	DataPack dp;
	CreateDataTimer(1.8, Timer_MeteorImpact, dp, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
	dp.WriteCell(EntIndexToEntRef(rock));
	dp.WriteCell(dim);
}

public Action Hook_MeteorTouch(int rock, int other)
{
	if (!IsValidEntity(rock))
		return Plugin_Continue;

	SDKUnhook(rock, SDKHook_StartTouch, Hook_MeteorTouch);
	DetonateMeteor(rock, g_iChaosDim);
	return Plugin_Continue;
}

public Action Timer_MeteorImpact(Handle timer, DataPack dp)
{
	dp.Reset();
	int rockRef = dp.ReadCell();
	int dim = dp.ReadCell();

	int rock = EntRefToEntIndex(rockRef);
	if (rock != INVALID_ENT_REFERENCE && IsValidEntity(rock))
		DetonateMeteor(rock, dim);

	return Plugin_Stop;
}

void DetonateMeteor(int rock, int dim)
{
	float pos[3];
	GetEntPropVector(rock, Prop_Send, "m_vecOrigin", pos);
	AcceptEntityInput(rock, "Kill");

	EmitSoundToDim(dim, SOUND_METEOR, SOUND_FROM_PLAYER, 0.75, GetRandomInt(80, 108));

	int exp = CreateEntityByName("env_explosion");
	if (exp != -1)
	{
		DispatchKeyValueVector(exp, "origin", pos);
		DispatchKeyValue(exp, "iMagnitude", "0");
		DispatchKeyValue(exp, "iRadiusOverride", "240");
		DispatchSpawn(exp);
		AcceptEntityInput(exp, "Explode");
		AcceptEntityInput(exp, "Kill");
	}

	if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
	{
		int col[4] = { 255, 95, 20, 240 };
		TE_SetupBeamRingPoint(pos, 18.0, 320.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.55, 16.0, 0.0, col, 10, 0);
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
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || !IsClientInDim(i, dim) || g_bInSpawnRoom[i] || IsClientProtectedFromChaos(i))
			continue;

		GetClientAbsOrigin(i, pPos);
		float dist = GetVectorDistance(pPos, pos);
		if (dist > 300.0)
			continue;

		SubtractVectors(pPos, pos, push);
		NormalizeVector(push, push);
		ScaleVector(push, 780.0);
		push[2] = 460.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);

		float dmg = 95.0 * (1.0 - (dist / 360.0));
		if (dmg < 35.0) dmg = 35.0;
		SDKHooks_TakeDamage(i, 0, 0, dmg, DMG_BLAST | DMG_BURN);
		TF2_IgnitePlayer(i, i, 3.0);
	}
}
