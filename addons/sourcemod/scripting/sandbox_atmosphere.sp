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
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define ATMO_TAG "\x0755CCFF[Atmosphere]\x01"
#define PRIVATE_DIM_BASE 100

#define PRESET_CLEAR      0
#define PRESET_SILENTHILL 1
#define PRESET_BLOODMOON  2
#define PRESET_BLACKOUT   3
#define PRESET_TOXIC      4
#define PRESET_BLIZZARD   5
#define PRESET_SYNTHWAVE  6
#define PRESET_FALLOUT    7
#define PRESET_COUNT      8

static const char g_sPresetNames[PRESET_COUNT][] =
{
	"Clear (Map Default)",
	"Silent Hill Fog",
	"Blood Moon",
	"Midnight Blackout (+ Flashlight)",
	"Toxic Acid Fog",
	"Blizzard Whiteout",
	"Synthwave Neon",
	"Nuclear Fallout"
};

static const char g_sFogTargetNames[PRESET_COUNT][] =
{
	"atmo_fog_clear",
	"atmo_fog_silenthill",
	"atmo_fog_bloodmoon",
	"atmo_fog_blackout",
	"atmo_fog_toxic",
	"atmo_fog_blizzard",
	"atmo_fog_synthwave",
	"atmo_fog_fallout"
};

static const char g_sFogColor1[PRESET_COUNT][] =
{
	"",
	"175 182 188",
	"115 18 22",
	"0 0 0",
	"68 152 46",
	"198 222 245",
	"115 35 165",
	"175 82 28"
};

static const char g_sFogColor2[PRESET_COUNT][] =
{
	"",
	"145 152 160",
	"45 8 14",
	"0 0 0",
	"38 92 28",
	"165 195 225",
	"28 85 158",
	"95 45 18"
};

static const int g_iFogStart[PRESET_COUNT] =
{
	0, 90, 120, 15, 140, 100, 180, 110
};

static const int g_iFogEnd[PRESET_COUNT] =
{
	0, 880, 1450, 230, 1250, 1100, 1750, 1150
};

static const char g_sFogDensity[PRESET_COUNT][] =
{
	"0.0", "0.96", "0.92", "1.0", "0.88", "0.90", "0.85", "0.92"
};

// Entities for each fog controller preset (1..PRESET_COUNT-1)
int g_iFogEntRef[PRESET_COUNT];

// Per-player state
int g_iPersonalPreset[MAXPLAYERS + 1];  // -1 = follow dimension / map default, 0..7 = personal override
int g_iAppliedPreset[MAXPLAYERS + 1];   // last preset sent to this client
bool g_bFlashlightOn[MAXPLAYERS + 1];
bool g_bFlashlightAuto[MAXPLAYERS + 1];
int g_iFlashlightRef[MAXPLAYERS + 1];
bool g_bMenuDimTarget[MAXPLAYERS + 1];  // true if player opened menu in "Dimension-Wide" mode

// Dimension-wide preset maps (keyed by dim ID string)
StringMap g_smDimPreset = null;
StringMap g_smDimTempPreset = null;
StringMap g_smDimTempUntil = null;

Handle g_hSyncTimer = null;
Handle g_hFlashTimer = null;
int g_iActiveFlashlights = 0;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Dynamic Weather & Atmosphere (VScript Fog)",
	author = "Monkedas Server",
	description = "Per-player and per-dimension fog/lighting atmospheres + dynamic flashlight via VScript SetFogController (!weather / !fog / !flashlight)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");

	CreateNative("Atmosphere_SetDimTemp", Native_SetDimTemp);
	RegPluginLibrary("sandbox_atmosphere");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_atmosphere_version", PLUGIN_VERSION, "Dynamic Weather & Atmosphere version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_weather", Command_WeatherMenu, "Change your personal (or dimension) weather & fog atmosphere");
	RegConsoleCmd("sm_atmosphere", Command_WeatherMenu, "Change your personal (or dimension) weather & fog atmosphere");
	RegConsoleCmd("sm_fog", Command_WeatherMenu, "Change your personal (or dimension) weather & fog atmosphere");
	RegConsoleCmd("sm_flashlight", Command_Flashlight, "Toggle your dynamic flashlight");
	RegConsoleCmd("sm_light", Command_Flashlight, "Toggle your dynamic flashlight");
	RegConsoleCmd("sm_fl", Command_Flashlight, "Toggle your dynamic flashlight");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_smDimPreset = new StringMap();
	g_smDimTempPreset = new StringMap();
	g_smDimTempUntil = new StringMap();

	for (int p = 0; p < PRESET_COUNT; p++)
		g_iFogEntRef[p] = INVALID_ENT_REFERENCE;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iPersonalPreset[i] = -1;
		g_iAppliedPreset[i] = PRESET_CLEAR;
		g_bFlashlightOn[i] = false;
		g_bFlashlightAuto[i] = false;
		g_iFlashlightRef[i] = INVALID_ENT_REFERENCE;
		g_bMenuDimTarget[i] = false;
	}

	g_hSyncTimer = CreateTimer(0.75, Timer_SyncAtmospheres, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hFlashTimer = CreateTimer(0.06, Timer_UpdateFlashlights, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		KillFlashlight(i);
		if (IsClientInGame(i) && !IsFakeClient(i) && g_iAppliedPreset[i] != PRESET_CLEAR)
			ApplyClientFog(i, PRESET_CLEAR);
	}
	KillAllFogControllers();
	delete g_hSyncTimer;
	delete g_hFlashTimer;
	delete g_smDimPreset;
	delete g_smDimTempPreset;
	delete g_smDimTempUntil;
}

public void Dim_OnClientChanged(int client, int oldDim, int newDim)
{
	SyncAllClientsNow();
}

public void OnMapStart()
{
	g_smDimPreset.Clear();
	g_smDimTempPreset.Clear();
	g_smDimTempUntil.Clear();

	for (int p = 0; p < PRESET_COUNT; p++)
		g_iFogEntRef[p] = INVALID_ENT_REFERENCE;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iAppliedPreset[i] = PRESET_CLEAR;
		g_iFlashlightRef[i] = INVALID_ENT_REFERENCE;
		g_bFlashlightOn[i] = false;
		g_bFlashlightAuto[i] = false;
	}
	g_iActiveFlashlights = 0;

	delete g_hSyncTimer;
	delete g_hFlashTimer;
	g_hSyncTimer = CreateTimer(0.75, Timer_SyncAtmospheres, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hFlashTimer = CreateTimer(0.06, Timer_UpdateFlashlights, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_hSyncTimer = null;
	g_hFlashTimer = null;
}

public void OnClientPutInServer(int client)
{
	g_iPersonalPreset[client] = -1;
	g_iAppliedPreset[client] = PRESET_CLEAR;
	g_bFlashlightOn[client] = false;
	g_bFlashlightAuto[client] = false;
	g_iFlashlightRef[client] = INVALID_ENT_REFERENCE;
	g_bMenuDimTarget[client] = false;
}

public void OnClientDisconnect(int client)
{
	if (g_bFlashlightOn[client])
	{
		g_bFlashlightOn[client] = false;
		g_bFlashlightAuto[client] = false;
		if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
	}
	KillFlashlight(client);
	g_iPersonalPreset[client] = -1;
	g_iAppliedPreset[client] = PRESET_CLEAR;

	// Clear private dimension preset if this client hosted one
	char key[16];
	IntToString(PRIVATE_DIM_BASE + client, key, sizeof(key));
	g_smDimPreset.Remove(key);
	g_smDimTempPreset.Remove(key);
	g_smDimTempUntil.Remove(key);
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_smDimTempPreset.Clear();
	g_smDimTempUntil.Clear();

	for (int p = 0; p < PRESET_COUNT; p++)
		g_iFogEntRef[p] = INVALID_ENT_REFERENCE;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iAppliedPreset[i] != PRESET_CLEAR)
			g_iAppliedPreset[i] = -1; // re-sync only players who had a custom atmosphere
	}
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	RequestFrame(Frame_SyncClientFog, GetClientUserId(client));
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		KillFlashlight(client);
}

public void Frame_SyncClientFog(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	int desired = ResolveDesiredPreset(client);
	if (desired == PRESET_CLEAR && g_iAppliedPreset[client] == PRESET_CLEAR)
		return;

	ApplyClientFog(client, desired);
	g_iAppliedPreset[client] = desired;

	if (desired == PRESET_BLACKOUT && IsPlayerAlive(client) && IsFlashlightAllowed())
	{
		if (!g_bFlashlightOn[client])
		{
			g_bFlashlightOn[client] = true;
			g_bFlashlightAuto[client] = true;
			g_iActiveFlashlights++;
		}
		EnsureFlashlight(client);
	}
	else if (desired != PRESET_BLACKOUT && g_bFlashlightAuto[client])
	{
		g_bFlashlightAuto[client] = false;
		if (g_bFlashlightOn[client])
		{
			g_bFlashlightOn[client] = false;
			if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
		}
		KillFlashlight(client);
	}
}

// =========================================================================
// Native: Temporary Dimension Atmosphere (e.g. Nuke Fallout)
// =========================================================================

public int Native_SetDimTemp(Handle plugin, int numParams)
{
	int dim = GetNativeCell(1);
	int preset = GetNativeCell(2);
	float duration = GetNativeCell(3);

	if (dim <= 0)
		dim = 1;
	if (preset < 0 || preset >= PRESET_COUNT)
		return 0;

	char key[16];
	IntToString(dim, key, sizeof(key));

	if (duration <= 0.0 || preset == PRESET_CLEAR)
	{
		g_smDimTempPreset.Remove(key);
		g_smDimTempUntil.Remove(key);
	}
	else
	{
		g_smDimTempPreset.SetValue(key, preset);
		g_smDimTempUntil.SetValue(key, GetGameTime() + duration);
	}

	SyncAllClientsNow();
	return 1;
}

// =========================================================================
// Fog Controller Entity Management
// =========================================================================

void EnsureFogController(int preset)
{
	if (preset < 0 || preset >= PRESET_COUNT)
		return;

	int existing = EntRefToEntIndex(g_iFogEntRef[preset]);
	if (existing != INVALID_ENT_REFERENCE && IsValidEntity(existing))
		return;

	int fog = CreateEntityByName("env_fog_controller");
	if (fog == -1)
		return;

	DispatchKeyValue(fog, "targetname", g_sFogTargetNames[preset]);
	DispatchKeyValue(fog, "spawnflags", "0"); // NOT master — only applies to players assigned via SetFogController!
	DispatchKeyValue(fog, "farz", "-1");
	DispatchKeyValue(fog, "use_angles", "0");

	if (preset == PRESET_CLEAR)
	{
		DispatchKeyValue(fog, "fogenable", "0");
		DispatchSpawn(fog);
		ActivateEntity(fog);
		AcceptEntityInput(fog, "TurnOff");
	}
	else
	{
		char startBuf[16], endBuf[16];
		IntToString(g_iFogStart[preset], startBuf, sizeof(startBuf));
		IntToString(g_iFogEnd[preset], endBuf, sizeof(endBuf));

		DispatchKeyValue(fog, "fogenable", "1");
		DispatchKeyValue(fog, "fogblend", "1");
		DispatchKeyValue(fog, "fogcolor", g_sFogColor1[preset]);
		DispatchKeyValue(fog, "fogcolor2", g_sFogColor2[preset]);
		DispatchKeyValue(fog, "fogstart", startBuf);
		DispatchKeyValue(fog, "fogend", endBuf);
		DispatchKeyValue(fog, "fogmaxdensity", g_sFogDensity[preset]);
		DispatchSpawn(fog);
		ActivateEntity(fog);
		AcceptEntityInput(fog, "TurnOn");
	}

	// Ensure every client across the entire map receives this fog controller regardless of PVS!
	if (IsValidEdict(fog))
		SetEdictFlags(fog, GetEdictFlags(fog) | FL_EDICT_ALWAYS);

	g_iFogEntRef[preset] = EntIndexToEntRef(fog);
}

void KillAllFogControllers()
{
	for (int p = 0; p < PRESET_COUNT; p++)
	{
		int ent = EntRefToEntIndex(g_iFogEntRef[p]);
		if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
		g_iFogEntRef[p] = INVALID_ENT_REFERENCE;
	}
}

void ApplyClientFog(int client, int preset)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (preset < 0 || preset >= PRESET_COUNT)
		preset = PRESET_CLEAR;

	EnsureFogController(preset);

	// Switch client to the named fog controller (atmo_fog_clear has fogenable=0 to cleanly clear fog)
	SetVariantString(g_sFogTargetNames[preset]);
	AcceptEntityInput(client, "SetFogController");
}

int GetClientDimSafe(int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return 1;
	return Dim_GetClientDimension(client);
}

bool CanManageDimensionWeather(int client)
{
	if (CheckCommandAccess(client, "sm_weather_dim", ADMFLAG_GENERIC))
		return true;

	if (LibraryExists("dimensions"))
	{
		int dim = Dim_GetClientDimension(client);
		if (dim == PRIVATE_DIM_BASE + client)
			return true;
	}

	return false;
}

int ResolveDesiredPreset(int client)
{
	int dim = GetClientDimSafe(client);
	char key[16];
	IntToString(dim, key, sizeof(key));

	// 1. Temporary dramatic event in this dimension (e.g. Nuke Fallout) takes priority
	float until = 0.0;
	if (g_smDimTempUntil.GetValue(key, until))
	{
		if (GetGameTime() < until)
		{
			int tempPreset = PRESET_CLEAR;
			if (g_smDimTempPreset.GetValue(key, tempPreset) && tempPreset > 0)
				return tempPreset;
		}
		else
		{
			g_smDimTempPreset.Remove(key);
			g_smDimTempUntil.Remove(key);
		}
	}

	// 2. Player's personal override
	if (g_iPersonalPreset[client] >= 0)
		return g_iPersonalPreset[client];

	// 3. Dimension-wide atmosphere
	int dimPreset = PRESET_CLEAR;
	if (g_smDimPreset.GetValue(key, dimPreset))
		return dimPreset;

	return PRESET_CLEAR;
}

void SyncAllClientsNow()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		int desired = ResolveDesiredPreset(i);
		if (desired != g_iAppliedPreset[i])
		{
			ApplyClientFog(i, desired);
			g_iAppliedPreset[i] = desired;

			if (desired == PRESET_BLACKOUT && IsPlayerAlive(i) && !g_bFlashlightOn[i] && IsFlashlightAllowed())
			{
				g_bFlashlightOn[i] = true;
				g_bFlashlightAuto[i] = true;
				g_iActiveFlashlights++;
				EnsureFlashlight(i);
			}
			else if (desired != PRESET_BLACKOUT && g_bFlashlightAuto[i])
			{
				// Auto-disable flashlight when Blackout ends (only if it was auto-enabled by Blackout)
				g_bFlashlightAuto[i] = false;
				if (g_bFlashlightOn[i])
				{
					g_bFlashlightOn[i] = false;
					if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
				}
				KillFlashlight(i);
			}
		}
	}
}

public Action Timer_SyncAtmospheres(Handle timer)
{
	SyncAllClientsNow();
	return Plugin_Continue;
}

// =========================================================================
// Dynamic Flashlight (light_dynamic)
// =========================================================================

void EnsureFlashlight(int client)
{
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int existing = EntRefToEntIndex(g_iFlashlightRef[client]);
	if (existing != INVALID_ENT_REFERENCE && IsValidEntity(existing))
		return;

	int light = CreateEntityByName("light_dynamic");
	if (light == -1)
		return;

	// Omnidirectional high-intensity dynamic light positioned at the aimed surface (cuts cleanly through TF2 darkness)
	DispatchKeyValue(light, "_light", "255 248 225 255");
	DispatchKeyValue(light, "brightness", "7");
	DispatchKeyValue(light, "distance", "750");
	DispatchKeyValue(light, "spotlight_radius", "380");
	DispatchKeyValue(light, "_inner_cone", "0");
	DispatchKeyValue(light, "_cone", "0");
	DispatchKeyValue(light, "style", "0");
	DispatchSpawn(light);
	ActivateEntity(light);
	AcceptEntityInput(light, "TurnOn");

	Dim_TagEntityToClient(light, client);
	g_iFlashlightRef[client] = EntIndexToEntRef(light);
}

public bool TraceFilter_Flashlight(int entity, int contentsMask, int client)
{
	return (entity != client && entity > MaxClients);
}

void KillFlashlight(int client)
{
	int ent = EntRefToEntIndex(g_iFlashlightRef[client]);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	g_iFlashlightRef[client] = INVALID_ENT_REFERENCE;
}

bool IsFlashlightAllowed()
{
	if (!LibraryExists("server_core"))
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return !(StrEqual(mode, "deathrun", false)
		|| StrEqual(mode, "prophunt", false)
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "dodgeball", false)
		|| StrEqual(mode, "microtf2", false)
		|| StrEqual(mode, "zi", false)
		|| StrEqual(mode, "smashbros", false)
		|| StrEqual(mode, "bowling", false)
		|| StrEqual(mode, "surf", false));
}

public Action Timer_UpdateFlashlights(Handle timer)
{
	if (g_iActiveFlashlights <= 0)
		return Plugin_Continue;

	float eyePos[3], eyeAng[3], fwd[3], targetPos[3], lightPos[3];
	int counted = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_bFlashlightOn[i])
			continue;

		counted++;
		if (!IsClientInGame(i) || !IsPlayerAlive(i)
			|| TF2_IsPlayerInCondition(i, TFCond_Cloaked)
			|| TF2_IsPlayerInCondition(i, TFCond_Disguised))
		{
			KillFlashlight(i);
			continue;
		}

		int light = EntRefToEntIndex(g_iFlashlightRef[i]);
		if (light == INVALID_ENT_REFERENCE || !IsValidEntity(light))
		{
			EnsureFlashlight(i);
			light = EntRefToEntIndex(g_iFlashlightRef[i]);
			if (light == INVALID_ENT_REFERENCE || !IsValidEntity(light))
				continue;
		}

		GetClientEyePosition(i, eyePos);
		GetClientEyeAngles(i, eyeAng);
		GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

		// Trace up to 360 HU ahead so the beam brightly illuminates walls, floors, and props where you aim
		targetPos[0] = eyePos[0] + fwd[0] * 360.0;
		targetPos[1] = eyePos[1] + fwd[1] * 360.0;
		targetPos[2] = eyePos[2] + fwd[2] * 360.0;

		Handle tr = TR_TraceRayFilterEx(eyePos, targetPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_Flashlight, i);
		if (TR_DidHit(tr))
		{
			TR_GetEndPosition(lightPos, tr);
			// Pull 28 HU back off the hit surface so light doesn't clip inside geometry
			lightPos[0] -= fwd[0] * 28.0;
			lightPos[1] -= fwd[1] * 28.0;
			lightPos[2] -= fwd[2] * 28.0;
		}
		else
		{
			lightPos[0] = eyePos[0] + fwd[0] * 180.0;
			lightPos[1] = eyePos[1] + fwd[1] * 180.0;
			lightPos[2] = eyePos[2] + fwd[2] * 180.0;
		}
		delete tr;

		TeleportEntity(light, lightPos, eyeAng, NULL_VECTOR);
	}

	g_iActiveFlashlights = counted;
	return Plugin_Continue;
}

// =========================================================================
// Commands & Menus (!weather / !atmosphere / !fog / !flashlight)
// =========================================================================

public Action Command_Flashlight(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	if (!IsFlashlightAllowed())
	{
		PrintToChat(client, "%s Flashlight is disabled in this gamemode.", ATMO_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use your flashlight.", ATMO_TAG);
		return Plugin_Handled;
	}

	g_bFlashlightAuto[client] = false;
	g_bFlashlightOn[client] = !g_bFlashlightOn[client];
	if (g_bFlashlightOn[client])
	{
		g_iActiveFlashlights++;
		EnsureFlashlight(client);
		PrintToChat(client, "%s Flashlight \x0755FF55ON\x01.", ATMO_TAG);
	}
	else
	{
		if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
		KillFlashlight(client);
		PrintToChat(client, "%s Flashlight \x07FF5555OFF\x01.", ATMO_TAG);
	}
	return Plugin_Handled;
}

public Action Command_WeatherMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	g_bMenuDimTarget[client] = false;
	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "dim", false) || StrEqual(arg, "dimension", false))
		{
			g_bMenuDimTarget[client] = CanManageDimensionWeather(client);
		}
		else if (StrEqual(arg, "off", false) || StrEqual(arg, "clear", false) || StrEqual(arg, "reset", false))
		{
			g_iPersonalPreset[client] = PRESET_CLEAR;
			ApplyClientFog(client, PRESET_CLEAR);
			g_iAppliedPreset[client] = PRESET_CLEAR;
			g_bFlashlightAuto[client] = false;
			if (g_bFlashlightOn[client])
			{
				g_bFlashlightOn[client] = false;
				if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
			}
			KillFlashlight(client);
			PrintToChat(client, "%s Reset your personal atmosphere to map default.", ATMO_TAG);
			return Plugin_Handled;
		}
	}

	ShowAtmosphereMenu(client);
	return Plugin_Handled;
}

void ShowAtmosphereMenu(int client)
{
	bool canDim = CanManageDimensionWeather(client);
	bool dimMode = (canDim && g_bMenuDimTarget[client]);
	int active = ResolveDesiredPreset(client);

	Menu menu = new Menu(Handler_AtmosphereMenu);
	if (dimMode)
		menu.SetTitle("Dynamic Weather & Fog\nScope: ENTIRE DIMENSION #%d\nCurrent: %s\n ", GetClientDimSafe(client), g_sPresetNames[active]);
	else
		menu.SetTitle("Dynamic Weather & Fog (!weather)\nScope: Personal (Only You)\nCurrent: %s\n ", g_sPresetNames[active]);

	if (canDim)
	{
		menu.AddItem("toggle_scope", dimMode ? "Switch Scope -> Personal (Only You)" : "Switch Scope -> Entire Current Dimension");
	}

	menu.AddItem("toggle_flash", g_bFlashlightOn[client] ? "Flashlight: ON (Click to Toggle)" : "Flashlight: OFF (Click to Toggle)");

	char idxStr[8], display[64];
	for (int p = 0; p < PRESET_COUNT; p++)
	{
		IntToString(p, idxStr, sizeof(idxStr));
		if (p == active)
			FormatEx(display, sizeof(display), "%s [Active]", g_sPresetNames[p]);
		else
			strcopy(display, sizeof(display), g_sPresetNames[p]);

		menu.AddItem(idxStr, display);
	}

	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_AtmosphereMenu(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[24];
	menu.GetItem(param2, info, sizeof(info));

	if (StrEqual(info, "toggle_scope"))
	{
		g_bMenuDimTarget[client] = !g_bMenuDimTarget[client];
		ShowAtmosphereMenu(client);
		return 0;
	}

	if (StrEqual(info, "toggle_flash"))
	{
		Command_Flashlight(client, 0);
		ShowAtmosphereMenu(client);
		return 0;
	}

	int preset = StringToInt(info);
	if (preset < 0 || preset >= PRESET_COUNT)
		return 0;

	bool dimMode = (CanManageDimensionWeather(client) && g_bMenuDimTarget[client]);

	if (dimMode)
	{
		int dim = GetClientDimSafe(client);
		char key[16];
		IntToString(dim, key, sizeof(key));

		if (preset == PRESET_CLEAR)
			g_smDimPreset.Remove(key);
		else
			g_smDimPreset.SetValue(key, preset);

		// Reset personal overrides and force fresh SetFogController delivery for everyone in this dimension
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && GetClientDimSafe(i) == dim)
			{
				g_iPersonalPreset[i] = -1;
				g_iAppliedPreset[i] = -1;
				PrintToChat(i, "%s \x07FFCC00%N\x01 set Dimension #%d atmosphere to \x07FFCC00%s\x01!", ATMO_TAG, client, dim, g_sPresetNames[preset]);
			}
		}

		SyncAllClientsNow();
	}
	else
	{
		g_iPersonalPreset[client] = preset;
		ApplyClientFog(client, preset);
		g_iAppliedPreset[client] = preset;

		if (preset == PRESET_BLACKOUT && IsPlayerAlive(client) && IsFlashlightAllowed())
		{
			if (!g_bFlashlightOn[client])
			{
				g_bFlashlightOn[client] = true;
				g_bFlashlightAuto[client] = true;
				g_iActiveFlashlights++;
			}
			EnsureFlashlight(client);
			PrintToChat(client, "%s Enabled \x07FFCC00%s\x01 (auto-enabled \x07FFCC00!flashlight\x01)!", ATMO_TAG, g_sPresetNames[preset]);
		}
		else
		{
			if ((preset == PRESET_CLEAR || g_bFlashlightAuto[client]) && g_bFlashlightOn[client])
			{
				g_bFlashlightOn[client] = false;
				g_bFlashlightAuto[client] = false;
				if (g_iActiveFlashlights > 0) g_iActiveFlashlights--;
				KillFlashlight(client);
			}
			PrintToChat(client, "%s Personal atmosphere set to \x07FFCC00%s\x01! Type \x07FFCC00!weather off\x01 anytime to clear.", ATMO_TAG, g_sPresetNames[preset]);
		}
	}

	ShowAtmosphereMenu(client);
	return 0;
}
