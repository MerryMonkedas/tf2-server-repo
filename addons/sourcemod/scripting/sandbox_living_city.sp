#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <forge_economy>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "2.0.0"
#define CITY_TAG "\x0700E5FF[Living City]\x01"

// 100% stock TF2 models (Zero-FastDL, verified across Sandbox plugins)
#define MDL_HELI_BODY   "models/props_2fort/miningcrate002.mdl"
#define MDL_TAIL_BOOM   "models/props_hydro/2pipe_straight_128.mdl"
#define MDL_ROTOR_BLADE "models/props_mining/ceiling_pipe_128.mdl"
#define MDL_ROTOR_HUB   "models/props_2fort/oildrum.mdl"
#define MDL_DRONE_BODY  "models/items/ammopack_large.mdl"
#define MDL_SUPPLY_DROP "models/items/ammopack_large.mdl"
#define MDL_TRUCK_BODY  "models/props_farm/pallet001.mdl"
#define MDL_TRUCK_WHEEL "models/props_2fort/tire001.mdl"
#define MDL_TRUCK_GUN   "models/buildables/sentry1.mdl"

#define SPRITE_BEAM     "materials/sprites/laserbeam.vmt"

#define SND_EXPLODE     "weapons/explode1.wav"
#define SND_LOCKON      "weapons/sentry_spot.wav"
#define SND_FIRE        "weapons/rocket_shoot.wav"
#define SND_MG          "weapons/pistol_shoot.wav"
#define SND_SPAWN       "buttons/button14.wav"
#define SND_PICKUP      "items/spawn_item.wav"
#define SND_WANTED_UP   "buttons/blip1.wav"

#define MAX_AIRCRAFT    6
#define MAX_TRUCKS      3
#define MAX_CITIZENS    12
#define MAX_LOOT_DROPS  8
#define MAX_ROCKETS     24

static const char g_sCitizenModels[][] = {
	"models/player/scout.mdl",
	"models/player/soldier.mdl",
	"models/player/pyro.mdl",
	"models/player/demo.mdl",
	"models/player/engineer.mdl",
	"models/player/medic.mdl"
};

static const char g_sCitizenMeleeModels[][] = {
	"models/weapons/c_models/c_bat.mdl",
	"models/weapons/c_models/c_shovel/c_shovel.mdl",
	"models/weapons/c_models/c_fireaxe_pyro/c_fireaxe_pyro.mdl",
	"models/weapons/c_models/c_bottle/c_bottle.mdl",
	"models/weapons/c_models/c_wrench/c_wrench.mdl",
	"models/weapons/c_models/c_bonesaw/c_bonesaw.mdl"
};

// Exact TF2 class base run speeds (HU/s)
static const float g_fCitizenRunSpeed[] = {
	400.0, // Scout
	240.0, // Soldier
	300.0, // Pyro
	280.0, // Demoman
	300.0, // Engineer
	320.0  // Medic
};

static const char g_sCitizenHelpSfx[][] = {
	"vo/scout_helpme01.mp3",
	"vo/soldier_helpme01.mp3",
	"vo/pyro_helpme01.mp3",
	"vo/demoman_helpme01.mp3",
	"vo/engineer_helpme01.mp3",
	"vo/medic_helpme01.mp3"
};

static const char g_sCitizenPainSfx[][] = {
	"vo/scout_painsharp01.mp3",
	"vo/soldier_painsharp01.mp3",
	"vo/pyro_painsharp01.mp3",
	"vo/demoman_painsharp01.mp3",
	"vo/engineer_painsharp01.mp3",
	"vo/medic_painsharp01.mp3"
};

enum AircraftKind
{
	AirKind_Heli = 1,
	AirKind_Drone = 2
};

enum AircraftState
{
	AirState_Patrol = 0,
	AirState_Combat = 1,
	AirState_Crashing = 2
};

enum struct CityAircraft
{
	bool active;
	AircraftKind kind;
	AircraftState state;

	int hullRef;
	int rotorHubRef;
	int tailRotorRef;
	int extraRefs[4];
	int extraCount;

	float pos[3];
	float ang[3];
	float vel[3];
	float targetPos[3];

	float rotorSpin;
	float tailSpin;
	float nextWaypointTime;
	float nextBeamTime;
	float nextFireTime;
	float nextMgTime;
	float nextSmokeTime;
	float crashEndTime;

	int hp;
	int maxHp;
	int aggroClient;
	float aggroStart;
	float aggroUntil;
	float lastSeenTime;
	float nextLosCheck;
	bool  cachedLOS;
	float lastKnownPos[3];
	int lastAttacker;
}

enum struct CityTruck
{
	bool active;
	int hullRef;
	int turretRef;
	int wheelRefs[4];

	float pos[3];
	float ang[3];
	float vel[3];
	float wheelSpin;
	float turretYaw;

	int hp;
	int maxHp;
	int targetClient;
	int lastAttacker;
	float nextMgTime;
	float nextRocketTime;
	float stuckTimer;
	float avoidYawBias;
	float avoidUntil;
}

enum struct CityRocket
{
	bool active;
	int entRef;
	int targetClient;
	bool homing;
	float damage;
	float speed;
	float expireTime;
}

enum struct CityLootDrop
{
	bool active;
	int entRef;
	float pos[3];
	float expireTime;
}

enum struct CityCitizen
{
	bool active;
	int entRef;
	int wepRef;
	int modelIdx;
	int hp;
	float pos[3];
	float yaw;
	float goalPos[3];
	float navWp[3];
	float nextNavTime;
	float idleUntil;
	float panicUntil;
	float panicOrigin[3];
	float avoidYaw;
	float avoidUntil;
	float nextProbeTime;
	float moveDir[3];
	float groundZ;
	float stuckTimer;
	bool isRunningAnim;
	bool isIdleAnim;
	bool wasPanicking;
}

CityAircraft g_Aircraft[MAX_AIRCRAFT];
CityTruck    g_Trucks[MAX_TRUCKS];
CityCitizen  g_Citizens[MAX_CITIZENS];
CityRocket   g_Rockets[MAX_ROCKETS];
CityLootDrop g_Loot[MAX_LOOT_DROPS];

// GTA Wanted Star System per player (0..5 stars)
int   g_iWantedStars[MAXPLAYERS + 1];
int   g_iWantedHeat[MAXPLAYERS + 1];
float g_fWantedDecayAt[MAXPLAYERS + 1];
float g_fWantedHudNext[MAXPLAYERS + 1];

ConVar g_cvEnabled;
ConVar g_cvAutoPatrol;
ConVar g_cvMaxHelis;
ConVar g_cvMaxDrones;
ConVar g_cvMaxCitizens;
ConVar g_cvHeliHp;
ConVar g_cvDroneHp;
ConVar g_cvTruckHp;

Handle g_hHudSync = null;
Handle g_hWantedHud = null;
Handle g_hDirectorTimer = null;
Handle g_hAirBakeTimer = null;
int g_iBeamSprite = -1;
bool g_bMapAllowed = false;
bool g_bLateLoad = false;
bool g_bNavLoaded = false;
bool g_bAirGridBaked = false;
int  g_iAirBakeCol = 0;
int  g_iAirSolidCells = 0;
float g_fCityStreetZ = -11136.0;
bool  g_bHasStreetZ = false;
float g_fAirNavPos[MAX_AIRCRAFT][3];
float g_fAirNextNav[MAX_AIRCRAFT];
float g_fTruckNavPos[MAX_TRUCKS][3];
float g_fTruckNextNav[MAX_TRUCKS];
float g_fNextCitizenTick = 0.0;

public Plugin myinfo =
{
	name        = "The Forge - Living City AI & GTA Wanted System",
	author      = "The Forge",
	description = "Autonomous Patrol Helicopters, Recon Drones, Pursuit Turret Trucks & 5-Star GTA Wanted Escalation",
	version     = PLUGIN_VERSION,
	url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	g_bLateLoad = late;
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled    = CreateConVar("sm_livingcity_enabled", "1", "Enable Living City AI forces in Sandbox (0/1)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvAutoPatrol = CreateConVar("sm_livingcity_auto", "1", "Automatically maintain patrol aircraft & GTA Wanted dispatches (0/1)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvMaxHelis   = CreateConVar("sm_livingcity_helis", "1", "Base auto-patrol helicopter count (0-2)", FCVAR_NONE, true, 0.0, true, 2.0);
	g_cvMaxDrones  = CreateConVar("sm_livingcity_drones", "2", "Base auto-patrol recon drone count (0-4)", FCVAR_NONE, true, 0.0, true, 4.0);
	g_cvMaxCitizens = CreateConVar("sm_livingcity_citizens", "10", "Wandering city citizen NPC count (0-12)", FCVAR_NONE, true, 0.0, true, 12.0);
	g_cvHeliHp     = CreateConVar("sm_livingcity_heli_hp", "3500", "Patrol Helicopter health", FCVAR_NONE, true, 100.0, true, 20000.0);
	g_cvDroneHp    = CreateConVar("sm_livingcity_drone_hp", "900", "Recon Drone health", FCVAR_NONE, true, 50.0, true, 10000.0);
	g_cvTruckHp    = CreateConVar("sm_livingcity_truck_hp", "1800", "Pursuit Turret Truck health", FCVAR_NONE, true, 100.0, true, 15000.0);

	RegConsoleCmd("sm_city", Command_LivingCity, "Living City AI & Wanted menu (!city [heli|drone|truck|raid|clear|clearwanted|on|off])");
	RegConsoleCmd("sm_livingcity", Command_LivingCity, "Living City AI & Wanted menu");
	RegConsoleCmd("sm_wanted", Command_WantedStatus, "Check your GTA Wanted Star level");

	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);

	g_hHudSync = CreateHudSynchronizer();
	g_hWantedHud = CreateHudSynchronizer();

	if (g_bLateLoad)
	{
		OnMapStart();
	}
}

public void OnMapStart()
{
	PrecacheModel(MDL_HELI_BODY, true);
	PrecacheModel(MDL_TAIL_BOOM, true);
	PrecacheModel(MDL_ROTOR_BLADE, true);
	PrecacheModel(MDL_ROTOR_HUB, true);
	PrecacheModel(MDL_DRONE_BODY, true);
	PrecacheModel(MDL_SUPPLY_DROP, true);
	PrecacheModel(MDL_TRUCK_BODY, true);
	PrecacheModel(MDL_TRUCK_WHEEL, true);
	PrecacheModel(MDL_TRUCK_GUN, true);

	for (int m = 0; m < sizeof(g_sCitizenModels); m++)
	{
		PrecacheModel(g_sCitizenModels[m], true);
		PrecacheModel(g_sCitizenMeleeModels[m], true);
		PrecacheSound(g_sCitizenHelpSfx[m], true);
		PrecacheSound(g_sCitizenPainSfx[m], true);
	}

	g_iBeamSprite = PrecacheModel(SPRITE_BEAM, true);

	PrecacheSound(SND_EXPLODE, true);
	PrecacheSound(SND_LOCKON, true);
	PrecacheSound(SND_FIRE, true);
	PrecacheSound(SND_MG, true);
	PrecacheSound(SND_SPAWN, true);
	PrecacheSound(SND_PICKUP, true);
	PrecacheSound(SND_WANTED_UP, true);

	ClearAllForces();
	ClearAllLoot();
	ClearAllWanted();

	g_bMapAllowed = IsSandboxAllowed();
	g_bNavLoaded = false;
	g_bAirGridBaked = false;
	g_iAirBakeCol = 0;
	g_iAirSolidCells = 0;
	g_fNextCitizenTick = 0.0;
	if (g_hAirBakeTimer != null)
	{
		delete g_hAirBakeTimer;
		g_hAirBakeTimer = null;
	}
#if defined _forge_native_included
	if (g_bMapAllowed && GetFeatureStatus(FeatureType_Native, "ForgeNav_LoadMap") == FeatureStatus_Available)
	{
		char curMap[64];
		GetCurrentMap(curMap, sizeof(curMap));
		int navAreas = ForgeNav_LoadMap(curMap);
		if (navAreas > 0)
		{
			g_bNavLoaded = true;
			LogMessage("[Living City] C++ A* Street NavMesh active (%d areas from maps/%s.nav)", navAreas, curMap);

			// Calibrate ground street level Z (rejects rooftop .nav areas!)
			g_bHasStreetZ = false;
			float minZ = 999999.0;
			for (int s = 0; s < 48; s++)
			{
				float pt[3];
				if (!ForgeNav_GetRandomPoint(pt)) break;
				if (pt[2] < minZ)
				{
					minZ = pt[2];
					g_bHasStreetZ = true;
				}
			}
			if (g_bHasStreetZ)
				g_fCityStreetZ = minZ;
		}
	}

	if (g_bMapAllowed && GetFeatureStatus(FeatureType_Native, "ForgeAir_Init") == FeatureStatus_Available)
	{
		StartAirspaceVoxelBake();
	}
#endif

	if (g_hDirectorTimer != null)
	{
		delete g_hDirectorTimer;
		g_hDirectorTimer = null;
	}
	g_hDirectorTimer = CreateTimer(6.0, Timer_CityDirector, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_hDirectorTimer = null;
	g_hAirBakeTimer = null;
	g_bAirGridBaked = false;
	ClearAllForces();
	ClearAllLoot();
	ClearAllWanted();
}

public void OnPluginEnd()
{
	ClearAllForces();
	ClearAllLoot();
}

public void OnClientDisconnect(int client)
{
	g_iWantedStars[client] = 0;
	g_iWantedHeat[client] = 0;
	g_fWantedDecayAt[client] = 0.0;

	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active) continue;
		if (g_Aircraft[i].aggroClient == client) g_Aircraft[i].aggroClient = 0;
		if (g_Aircraft[i].lastAttacker == client) g_Aircraft[i].lastAttacker = 0;
	}
	for (int t = 0; t < MAX_TRUCKS; t++)
	{
		if (!g_Trucks[t].active) continue;
		if (g_Trucks[t].targetClient == client) g_Trucks[t].targetClient = 0;
		if (g_Trucks[t].lastAttacker == client) g_Trucks[t].lastAttacker = 0;
	}
	for (int r = 0; r < MAX_ROCKETS; r++)
	{
		if (g_Rockets[r].active && g_Rockets[r].targetClient == client)
			g_Rockets[r].targetClient = 0;
	}
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client >= 1 && client <= MaxClients && g_iWantedStars[client] > 0)
	{
		g_iWantedStars[client] = 0;
		g_iWantedHeat[client] = 0;
		g_fWantedDecayAt[client] = 0.0;
		PrintToChat(client, "%s \x07FF5555WASTED!\x01 Your Wanted level has been cleared.", CITY_TAG);
	}
}

// =========================================================================
// Mode, Permission & Edict Helpers
// =========================================================================

static bool IsSandboxAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		if (mode[0] != '\0' && !StrEqual(mode, "sandbox", false))
			return false;
	}

	char map[64];
	GetCurrentMap(map, sizeof(map));
	return (StrContains(map, "bigcity", false) != -1);
}

static bool CanClientControlCity(int client)
{
	if (client <= 0) return true;
	if (CheckCommandAccess(client, "sm_city_admin", ADMFLAG_GENERIC, true)) return true;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available && Core_IsLowPopActive()) return true;
	return false;
}

static int CountHumanPlayers()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
			count++;
	}
	return count;
}

static bool IsEdictHeadroomSafe(int reserve)
{
#if defined _forge_native_included
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available)
		return ForgeGuard_IsEdictSafe(reserve);
#endif
	return (GetEntityCount() < (2048 - reserve));
}

static void SafeKillRef(int &entRef)
{
	if (entRef == 0 || entRef == INVALID_ENT_REFERENCE)
	{
		entRef = INVALID_ENT_REFERENCE;
		return;
	}
	int ent = EntRefToEntIndex(entRef);
	if (ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	entRef = INVALID_ENT_REFERENCE;
}

static int CountActiveByKind(AircraftKind kind)
{
	int count = 0;
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (g_Aircraft[i].active && g_Aircraft[i].kind == kind)
			count++;
	}
	return count;
}

static int CountActiveTrucks()
{
	int count = 0;
	for (int i = 0; i < MAX_TRUCKS; i++)
	{
		if (g_Trucks[i].active)
			count++;
	}
	return count;
}

// =========================================================================
// GTA Wanted Star System (1 to 5 Stars)
// =========================================================================

static void ClearAllWanted()
{
	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		g_iWantedStars[i] = 0;
		g_iWantedHeat[i] = 0;
		g_fWantedDecayAt[i] = 0.0;
		g_fWantedHudNext[i] = 0.0;
	}
}

static void FormatStars(int stars, char[] buf, int maxlen)
{
	buf[0] = '\0';
	for (int s = 1; s <= 5; s++)
		StrCat(buf, maxlen, (s <= stars) ? "★" : "☆");
}

static void AddWantedHeat(int client, int heatAmount, int minStars)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	int prevStars = g_iWantedStars[client];
	g_iWantedHeat[client] += heatAmount;
	g_fWantedDecayAt[client] = GetGameTime() + 35.0;

	int calcStars = 0;
	if (g_iWantedHeat[client] >= 600)      calcStars = 5;
	else if (g_iWantedHeat[client] >= 400) calcStars = 4;
	else if (g_iWantedHeat[client] >= 220) calcStars = 3;
	else if (g_iWantedHeat[client] >= 90)  calcStars = 2;
	else if (g_iWantedHeat[client] >= 1)   calcStars = 1;

	if (calcStars < minStars)
		calcStars = minStars;
	if (calcStars > 5)
		calcStars = 5;

	if (calcStars > prevStars)
	{
		g_iWantedStars[client] = calcStars;
		// Keep heat synchronized with minimum threshold for the new star tier
		int floorHeat = (calcStars == 5) ? 600 : (calcStars == 4) ? 400 : (calcStars == 3) ? 220 : (calcStars == 2) ? 90 : 20;
		if (g_iWantedHeat[client] < floorHeat)
			g_iWantedHeat[client] = floorHeat;

		EmitSoundToClient(client, SND_WANTED_UP);
		if (calcStars == 5)
			PrintToChat(client, "%s \x07FF4444MAX WANTED ★★★★★!\x01 Heavy Air & Pursuit Truck assault inbound!", CITY_TAG);
	}
}

static int FindMostWantedPlayer(int &outStars)
{
	int best = 0;
	int bestStars = 0;
	int bestHeat = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i))
			continue;
		if (g_iWantedStars[i] > bestStars || (g_iWantedStars[i] == bestStars && g_iWantedHeat[i] > bestHeat))
		{
			best = i;
			bestStars = g_iWantedStars[i];
			bestHeat = g_iWantedHeat[i];
		}
	}
	outStars = bestStars;
	return best;
}

// =========================================================================
// Commands & Menu
// =========================================================================

public Action Command_WantedStatus(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	char starStr[32];
	FormatStars(g_iWantedStars[client], starStr, sizeof(starStr));
	if (g_iWantedStars[client] <= 0)
		PrintToChat(client, "%s Wanted Level: %s (Clean — shoot drones, trucks, or helicopters to raise heat!)", CITY_TAG, starStr);
	else
		PrintToChat(client, "%s Wanted Level: \x07FFD700%s\x01 (Heat: %d) — Evade for 35s to cool down.", CITY_TAG, starStr, g_iWantedHeat[client]);
	return Plugin_Handled;
}

public Action Command_LivingCity(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	g_bMapAllowed = IsSandboxAllowed();
	if (!g_bMapAllowed)
	{
		PrintToChat(client, "%s Living City forces are only active on BigCity maps.", CITY_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char sub[32];
		GetCmdArg(1, sub, sizeof(sub));

		if (!CanClientControlCity(client))
		{
			PrintToChat(client, "%s Only admins (or anyone during Low-Pop) can manually spawn/clear Living City forces.", CITY_TAG);
			return Plugin_Handled;
		}

		if (StrEqual(sub, "heli", false) || StrEqual(sub, "helicopter", false))
		{
			if (SpawnAircraft(AirKind_Heli, client, 0) != -1)
				PrintToChat(client, "%s Spawned a \x07FFD700Patrol Helicopter\x01 overhead!", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn helicopter right now (max aircraft reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "drone", false))
		{
			if (SpawnAircraft(AirKind_Drone, client, 0) != -1)
				PrintToChat(client, "%s Spawned a \x0700E5FFRecon Drone\x01 overhead!", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn drone right now (max aircraft reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "truck", false))
		{
			if (SpawnPursuitTruck(client, client) != -1)
				PrintToChat(client, "%s Spawned a \x07FFAA00Pursuit Turret Truck\x01 on the street!", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn Pursuit Truck right now (max trucks reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "citizen", false) || StrEqual(sub, "npc", false))
		{
			if (SpawnCityCitizen(client, true) != -1)
				PrintToChat(client, "%s Spawned a wandering \x0755FF55City Citizen\x01 on the street!", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn citizen right now (max citizens reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "raid", false))
		{
			int spawned = 0;
			if (SpawnAircraft(AirKind_Heli, client, 0) != -1) spawned++;
			if (SpawnAircraft(AirKind_Drone, client, 0) != -1) spawned++;
			if (SpawnPursuitTruck(client, 0) != -1) spawned++;
			if (spawned > 0)
				PrintToChatAll("%s \x07FF5555CITY LOCKDOWN!\x01 %d autonomous air & ground units deployed!", CITY_TAG, spawned);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "clear", false) || StrEqual(sub, "stop", false))
		{
			ClearAllForces();
			PrintToChat(client, "%s Cleared all active Living City aircraft & pursuit trucks.", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "clearwanted", false))
		{
			ClearAllWanted();
			PrintToChatAll("%s All GTA Wanted levels have been cleared.", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "on", false))
		{
			g_cvAutoPatrol.SetBool(true);
			PrintToChat(client, "%s Auto-Patrol & Wanted Dispatch \x0755FF55ENABLED\x01.", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "off", false))
		{
			g_cvAutoPatrol.SetBool(false);
			PrintToChat(client, "%s Auto-Patrol & Wanted Dispatch \x07FF5555DISABLED\x01.", CITY_TAG);
			return Plugin_Handled;
		}
	}

	OpenCityMenu(client);
	return Plugin_Handled;
}

static void OpenCityMenu(int client)
{
	int helis = CountActiveByKind(AirKind_Heli);
	int drones = CountActiveByKind(AirKind_Drone);
	int trucks = CountActiveTrucks();
	int citizens = CountActiveCitizens();
	char starStr[32];
	FormatStars(g_iWantedStars[client], starStr, sizeof(starStr));

	Menu menu = new Menu(Handler_CityMenu);
	menu.SetTitle("Living City — AI Air, Ground & Citizens\nActive: %d Heli | %d Drone | %d Truck | %d Citizens\nWanted: %s | 3D Airspace: %s | Auto: %s\n ",
		helis, drones, trucks, citizens, starStr, g_bAirGridBaked ? "OK" : "Baking", g_cvAutoPatrol.BoolValue ? "ON" : "OFF");

	bool canCtrl = CanClientControlCity(client);
	menu.AddItem("heli", "Spawn Patrol Helicopter (3500 HP — +25 cr)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("drone", "Spawn Recon Drone (900 HP — +10 cr)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("truck", "Spawn Pursuit Turret Truck (1800 HP — +15 cr)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("citizen", "Spawn Wandering City Citizen (125 HP — +1* Wanted)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("raid", "Trigger City Lockdown (Heli + Drone + Truck)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("toggle", g_cvAutoPatrol.BoolValue ? "Auto-Patrol & Wanted: [ON]" : "Auto-Patrol & Wanted: [OFF]", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("clearwanted", "Clear All Wanted Stars", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("clear", "Clear All Active City Units", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_CityMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "heli")) FakeClientCommand(client, "sm_city heli");
	else if (StrEqual(info, "drone")) FakeClientCommand(client, "sm_city drone");
	else if (StrEqual(info, "truck")) FakeClientCommand(client, "sm_city truck");
	else if (StrEqual(info, "citizen")) FakeClientCommand(client, "sm_city citizen");
	else if (StrEqual(info, "raid")) FakeClientCommand(client, "sm_city raid");
	else if (StrEqual(info, "clearwanted")) FakeClientCommand(client, "sm_city clearwanted");
	else if (StrEqual(info, "clear")) FakeClientCommand(client, "sm_city clear");
	else if (StrEqual(info, "toggle"))
	{
		g_cvAutoPatrol.SetBool(!g_cvAutoPatrol.BoolValue);
		PrintToChat(client, "%s Auto-Patrol & Wanted Dispatch is now %s\x01.", CITY_TAG, g_cvAutoPatrol.BoolValue ? "\x0755FF55ON" : "\x07FF5555OFF");
	}

	OpenCityMenu(client);
	return 0;
}

// =========================================================================
// Auto-Director & GTA Wanted Escalation Dispatcher
// =========================================================================

public Action Timer_CityDirector(Handle timer)
{
	g_bMapAllowed = IsSandboxAllowed();
	if (!g_bMapAllowed)
	{
		ClearAllForces();
		return Plugin_Continue;
	}

	if (CountHumanPlayers() <= 0)
	{
		ClearAllForces();
		ClearAllWanted();
		return Plugin_Continue;
	}

	// Process Wanted Star cooldown decay
	float now = GetGameTime();
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iWantedStars[i] > 0 && now >= g_fWantedDecayAt[i])
		{
			g_iWantedStars[i]--;
			g_fWantedDecayAt[i] = now + 25.0;
			if (g_iWantedStars[i] == 0)
			{
				g_iWantedHeat[i] = 0;
				if (IsClientInGame(i))
					PrintToChat(i, "%s \x0755FF55EVADED!\x01 Wanted level cleared.", CITY_TAG);
			}
		}
	}

	if (!g_cvAutoPatrol.BoolValue)
		return Plugin_Continue;

#if defined _forge_native_included
	if (!g_bAirGridBaked && g_hAirBakeTimer == null && GetFeatureStatus(FeatureType_Native, "ForgeAir_Init") == FeatureStatus_Available)
	{
		StartAirspaceVoxelBake();
	}
#endif

	if (!IsEdictHeadroomSafe(280))
		return Plugin_Continue;

	// Determine target force counts based on highest GTA Wanted Level
	int topStars = 0;
	int wantedPlayer = FindMostWantedPlayer(topStars);

	int targetHelis  = g_cvMaxHelis.IntValue;
	int targetDrones = g_cvMaxDrones.IntValue;
	int targetTrucks = 0;

	if (topStars >= 5)
	{
		targetHelis = 2;
		targetDrones = 2;
		targetTrucks = 2;
	}
	else if (topStars == 4)
	{
		targetHelis = 1;
		targetDrones = 2;
		targetTrucks = 2;
	}
	else if (topStars == 3)
	{
		targetHelis = 1;
		targetDrones = 2;
		targetTrucks = 1;
	}
	else if (topStars == 2)
	{
		targetDrones = 2;
		targetTrucks = 1;
	}

	// Spawn at most 1 reinforcement per director tick so edicts & frame times stay smooth
	if (CountActiveByKind(AirKind_Heli) < targetHelis)
		SpawnAircraft(AirKind_Heli, wantedPlayer, (topStars >= 3) ? wantedPlayer : 0);
	else if (CountActiveTrucks() < targetTrucks && wantedPlayer > 0)
		SpawnPursuitTruck(wantedPlayer, wantedPlayer);
	else if (CountActiveByKind(AirKind_Drone) < targetDrones)
		SpawnAircraft(AirKind_Drone, wantedPlayer, (topStars >= 1) ? wantedPlayer : 0);

	// Recycle citizens that wandered >2400 HU away from all players (GTA pedestrian streaming!)
	for (int c = 0; c < MAX_CITIZENS; c++)
	{
		if (!g_Citizens[c].active) continue;
		float nearest = 999999.0;
		for (int p = 1; p <= MaxClients; p++)
		{
			if (!IsClientInGame(p) || IsFakeClient(p) || !IsPlayerAlive(p)) continue;
			float pPos[3];
			GetClientAbsOrigin(p, pPos);
			float d = GetVectorDistance(g_Citizens[c].pos, pPos);
			if (d < nearest) nearest = d;
		}
		if (nearest > 2400.0)
			DestroyCitizen(c);
	}

	// Maintain wandering street citizens near active players (up to 3 per director tick)
	int targetCitizens = g_cvMaxCitizens.IntValue;
	if (targetCitizens > MAX_CITIZENS) targetCitizens = MAX_CITIZENS;
	if (g_bNavLoaded && IsEdictHeadroomSafe(280))
	{
		int anchor = PickRandomAliveHuman();
		int spawnedCit = 0;
		while (CountActiveCitizens() < targetCitizens && spawnedCit < 3)
		{
			if (SpawnCityCitizen(anchor) == -1)
				break;
			spawnedCit++;
		}
	}

	// Direct any idle patrolling units toward the wanted suspect ONLY if they have visual / open sky!
	if (wantedPlayer > 0 && topStars >= 2 && IsClientInGame(wantedPlayer) && IsPlayerAlive(wantedPlayer))
	{
		float wEye[3];
		GetClientEyePosition(wantedPlayer, wEye);
		for (int i = 0; i < MAX_AIRCRAFT; i++)
		{
			if (g_Aircraft[i].active && g_Aircraft[i].state == AirState_Patrol)
			{
				if ((g_Aircraft[i].kind == AirKind_Drone || topStars >= 3) && HasWorldLineOfSight(g_Aircraft[i].pos, wEye))
				{
					g_Aircraft[i].state = AirState_Combat;
					g_Aircraft[i].aggroClient = wantedPlayer;
					g_Aircraft[i].aggroStart = now;
					g_Aircraft[i].aggroUntil = now + 20.0;
					g_Aircraft[i].lastSeenTime = now;
					g_Aircraft[i].lastKnownPos = wEye;
				}
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// Spawning Helpers (Aircraft & Pursuit Turret Trucks)
// =========================================================================

static bool PickAirspacePoint(int anchorClient, float minAlt, float maxAlt, float outPos[3])
{
	float basePos[3];
	bool foundBase = false;

	if (anchorClient > 0 && IsClientInGame(anchorClient) && IsPlayerAlive(anchorClient))
	{
		GetClientAbsOrigin(anchorClient, basePos);
		foundBase = true;
	}
	else
	{
		int candidates[MAXPLAYERS + 1];
		int count = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && IsPlayerAlive(i))
				candidates[count++] = i;
		}
		if (count > 0)
		{
			GetClientAbsOrigin(candidates[GetRandomInt(0, count - 1)], basePos);
			foundBase = true;
		}
	}

	if (!foundBase)
		basePos = view_as<float>({ 0.0, 0.0, 0.0 });

	// Use C++ 3D Airspace Voxel Grid for cinematic out-of-sight spawns behind skyscrapers!
#if defined _forge_native_included
	if (g_bAirGridBaked && foundBase && GetFeatureStatus(FeatureType_Native, "ForgeAir_FindHiddenSpawn") == FeatureStatus_Available)
	{
		float hiddenPos[3];
		if (ForgeAir_FindHiddenSpawn(basePos, 850.0, 2100.0, basePos[2] + minAlt, basePos[2] + maxAlt, hiddenPos))
		{
			outPos = hiddenPos;
			return true;
		}
	}
#endif

	for (int attempt = 0; attempt < 8; attempt++)
	{
		float angle = GetRandomFloat(0.0, 6.283185);
		float dist = GetRandomFloat(350.0, 1400.0);
		float cand[3];
		cand[0] = basePos[0] + Cosine(angle) * dist;
		cand[1] = basePos[1] + Sine(angle) * dist;
		cand[2] = basePos[2] + 128.0;

		float upEnd[3];
		upEnd[0] = cand[0];
		upEnd[1] = cand[1];
		upEnd[2] = cand[2] + 2400.0;

		Handle trUp = TR_TraceRayFilterEx(cand, upEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		float ceilZ = upEnd[2];
		if (TR_DidHit(trUp))
		{
			float hitPos[3];
			TR_GetEndPosition(hitPos, trUp);
			ceilZ = hitPos[2] - 120.0;
		}
		delete trUp;

		float downStart[3], downEnd[3];
		downStart[0] = cand[0];
		downStart[1] = cand[1];
		downStart[2] = ceilZ;
		downEnd[0] = cand[0];
		downEnd[1] = cand[1];
		downEnd[2] = basePos[2] - 1200.0;

		Handle trDown = TR_TraceRayFilterEx(downStart, downEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		float floorZ = basePos[2];
		if (TR_DidHit(trDown))
		{
			float hitPos[3];
			TR_GetEndPosition(hitPos, trDown);
			floorZ = hitPos[2];
		}
		delete trDown;

		if (ceilZ - floorZ < minAlt + 64.0)
			continue;

		float desiredZ = floorZ + GetRandomFloat(minAlt, maxAlt);
		if (desiredZ > ceilZ) desiredZ = ceilZ;

		outPos[0] = cand[0];
		outPos[1] = cand[1];
		outPos[2] = desiredZ;
		return true;
	}

	outPos[0] = basePos[0];
	outPos[1] = basePos[1];
	outPos[2] = basePos[2] + minAlt;
	return true;
}

static bool PickStreetPoint(int anchorClient, float outPos[3])
{
	float basePos[3];
	if (anchorClient > 0 && IsClientInGame(anchorClient) && IsPlayerAlive(anchorClient))
		GetClientAbsOrigin(anchorClient, basePos);
	else
		basePos = view_as<float>({ 0.0, 0.0, 0.0 });

	// 1. Prefer real street-level .nav areas when loaded (guarantees ground streets, never skyscraper rooftops!)
#if defined _forge_native_included
	if (g_bNavLoaded && GetFeatureStatus(FeatureType_Native, "ForgeNav_GetRandomPoint") == FeatureStatus_Available)
	{
		float bestPos[3];
		bool foundBest = false;
		float bestScore = 9999999.0;

		for (int attempt = 0; attempt < 40; attempt++)
		{
			float cand[3];
			if (!ForgeNav_GetRandomPoint(cand))
				break;

			// Strictly stay on ground street level (never skyscraper rooftops!)
			if (g_bHasStreetZ && cand[2] > g_fCityStreetZ + 180.0)
				continue;

			float dx = cand[0] - basePos[0];
			float dy = cand[1] - basePos[1];
			float horizDist = SquareRoot(dx * dx + dy * dy);
			if (horizDist < 280.0 || horizDist > 1600.0)
				continue;

			// Prefer a street spot ~450u-1000u away from the player
			float score = FloatAbs(horizDist - 650.0);
			if (score < bestScore)
			{
				bestScore = score;
				bestPos = cand;
				foundBest = true;
			}
		}

		if (foundBest)
		{
			outPos = bestPos;
			return true;
		}
	}
#endif

	// 2. Fallback for maps without a .nav: probe wide street radius and pick the LOWEST open ground surface!
	float lowestPos[3];
	bool foundAny = false;
	float lowestZ = 999999.0;

	for (int attempt = 0; attempt < 16; attempt++)
	{
		float angle = GetRandomFloat(0.0, 6.283185);
		float dist = GetRandomFloat(550.0, 1250.0);
		float start[3], end[3];
		start[0] = basePos[0] + Cosine(angle) * dist;
		start[1] = basePos[1] + Sine(angle) * dist;
		start[2] = basePos[2] + 180.0;
		end[0] = start[0];
		end[1] = start[1];
		end[2] = basePos[2] - 6000.0;

		Handle tr = TR_TraceRayFilterEx(start, end, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		if (TR_DidHit(tr) && !TR_StartSolid(tr))
		{
			float hit[3];
			TR_GetEndPosition(hit, tr);
			delete tr;

			float skyCheck[3];
			skyCheck[0] = hit[0];
			skyCheck[1] = hit[1];
			skyCheck[2] = hit[2] + 120.0;
			Handle trClear = TR_TraceHullFilterEx(hit, skyCheck, view_as<float>({ -40.0, -40.0, 4.0 }), view_as<float>({ 40.0, 40.0, 40.0 }), MASK_SOLID_BRUSHONLY, TraceFilter_WorldOnly);
			bool clear = !TR_DidHit(trClear);
			delete trClear;

			if (clear && hit[2] < lowestZ)
			{
				lowestZ = hit[2];
				lowestPos[0] = hit[0];
				lowestPos[1] = hit[1];
				lowestPos[2] = hit[2] + 28.0;
				foundAny = true;
			}
		}
		else
		{
			delete tr;
		}
	}

	if (foundAny)
	{
		outPos = lowestPos;
		return true;
	}

	outPos[0] = basePos[0] + 260.0;
	outPos[1] = basePos[1];
	outPos[2] = basePos[2] + 28.0;
	return true;
}

static int CreateChildProp(int parent, const char[] model, const float localPos[3], const float localAng[3], float scale, int r, int g, int b)
{
	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	DispatchKeyValue(ent, "model", model);
	DispatchKeyValue(ent, "solid", "0");
	DispatchKeyValueFloat(ent, "modelscale", scale);
	DispatchSpawn(ent);

	SetEntityRenderColor(ent, r, g, b, 255);
	SetEntProp(ent, Prop_Send, "m_nSolidType", 0);
	SetEntProp(ent, Prop_Data, "m_takedamage", 0);

	SetVariantString("!activator");
	AcceptEntityInput(ent, "SetParent", parent, ent);
	TeleportEntity(ent, localPos, localAng, NULL_VECTOR);
	return ent;
}

static int SpawnAircraft(AircraftKind kind, int anchorClient, int initialAggro)
{
	if (!IsEdictHeadroomSafe(256))
		return -1;

	int slot = -1;
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
		return -1;

	float spawnPos[3];
	if (kind == AirKind_Heli)
		PickAirspacePoint(anchorClient, 480.0, 780.0, spawnPos);
	else
		PickAirspacePoint(anchorClient, 240.0, 440.0, spawnPos);

	int hull = CreateEntityByName("prop_dynamic_override");
	if (hull <= MaxClients || !IsValidEntity(hull))
		return -1;

	DispatchKeyValue(hull, "model", (kind == AirKind_Heli) ? MDL_HELI_BODY : MDL_DRONE_BODY);
	DispatchKeyValue(hull, "targetname", "forge_livingcity_ai");
	DispatchKeyValue(hull, "solid", "6");
	DispatchKeyValueFloat(hull, "modelscale", 1.0);
	DispatchSpawn(hull);

	float startAng[3];
	startAng[0] = 0.0;
	startAng[1] = GetRandomFloat(0.0, 360.0);
	startAng[2] = 0.0;
	TeleportEntity(hull, spawnPos, startAng, NULL_VECTOR);

	SetEntProp(hull, Prop_Data, "m_takedamage", 2);
	SetEntProp(hull, Prop_Data, "m_iHealth", 99999);
	SetEntProp(hull, Prop_Data, "m_iMaxHealth", 99999);
	SetEntProp(hull, Prop_Send, "m_CollisionGroup", 0);
	if (kind == AirKind_Heli)
		SetEntityRenderColor(hull, 75, 95, 115, 255);
	else
		SetEntityRenderColor(hull, 40, 200, 255, 255);

	SDKHook(hull, SDKHook_OnTakeDamage, OnAircraftTakeDamage);
	SDKHook(hull, SDKHook_StartTouch, OnCityUnitTouch);

	float now = GetGameTime();
	g_Aircraft[slot].active = true;
	g_Aircraft[slot].kind = kind;
	g_Aircraft[slot].state = (initialAggro > 0) ? AirState_Combat : AirState_Patrol;
	g_Aircraft[slot].hullRef = EntIndexToEntRef(hull);
	g_Aircraft[slot].rotorHubRef = INVALID_ENT_REFERENCE;
	g_Aircraft[slot].tailRotorRef = INVALID_ENT_REFERENCE;
	g_Aircraft[slot].extraCount = 0;
	for (int e = 0; e < 4; e++)
		g_Aircraft[slot].extraRefs[e] = INVALID_ENT_REFERENCE;

	g_Aircraft[slot].pos = spawnPos;
	g_Aircraft[slot].ang = startAng;
	g_Aircraft[slot].vel = view_as<float>({ 0.0, 0.0, 0.0 });
	g_Aircraft[slot].rotorSpin = 0.0;
	g_Aircraft[slot].tailSpin = 0.0;
	g_Aircraft[slot].nextWaypointTime = 0.0;
	g_Aircraft[slot].nextBeamTime = 0.0;
	g_Aircraft[slot].nextFireTime = now + 2.0;
	g_Aircraft[slot].nextMgTime = now + 1.0;
	g_Aircraft[slot].nextSmokeTime = 0.0;
	g_Aircraft[slot].crashEndTime = 0.0;
	g_Aircraft[slot].aggroClient = initialAggro;
	g_Aircraft[slot].aggroStart = now;
	g_Aircraft[slot].aggroUntil = (initialAggro > 0) ? (now + 22.0) : 0.0;
	g_Aircraft[slot].lastAttacker = 0;

	if (kind == AirKind_Heli)
	{
		g_Aircraft[slot].maxHp = g_cvHeliHp.IntValue;
		g_Aircraft[slot].hp = g_Aircraft[slot].maxHp;

		// Horizontal tail boom extending straight back from fuselage
		int tail = CreateChildProp(hull, MDL_TAIL_BOOM, view_as<float>({ -86.0, 0.0, 16.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.9, 65, 80, 95);
		if (tail != -1) g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(tail);

		// Main rotor hub (rotates around Z every tick, carrying balanced opposing horizontal blades!)
		int hub = CreateChildProp(hull, MDL_ROTOR_HUB, view_as<float>({ 0.0, 0.0, 52.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.35, 40, 45, 50);
		if (hub != -1)
		{
			g_Aircraft[slot].rotorHubRef = EntIndexToEntRef(hub);
			int b1 = CreateChildProp(hub, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 8.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 1.1, 220, 220, 225);
			int b2 = CreateChildProp(hub, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 8.0 }), view_as<float>({ 0.0, 180.0, 0.0 }), 1.1, 220, 220, 225);
			if (b1 != -1) g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(b1);
			if (b2 != -1) g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(b2);
		}

		// Spinning tail rotor mounted at rear of tail boom
		int tailRotor = CreateChildProp(hull, MDL_ROTOR_BLADE, view_as<float>({ -142.0, 10.0, 18.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.35, 235, 200, 50);
		if (tailRotor != -1) g_Aircraft[slot].tailRotorRef = EntIndexToEntRef(tailRotor);
	}
	else
	{
		g_Aircraft[slot].maxHp = g_cvDroneHp.IntValue;
		g_Aircraft[slot].hp = g_Aircraft[slot].maxHp;

		// Top spinning horizontal drone rotor
		int hub = CreateChildProp(hull, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 26.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.42, 220, 245, 255);
		if (hub != -1) g_Aircraft[slot].rotorHubRef = EntIndexToEntRef(hub);
	}

	PickNextWaypoint(slot);
	EmitAmbientSound(SND_SPAWN, spawnPos, hull, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.40);
	return slot;
}

static int SpawnPursuitTruck(int anchorClient, int targetClient)
{
	if (!IsEdictHeadroomSafe(256))
		return -1;

	int slot = -1;
	for (int i = 0; i < MAX_TRUCKS; i++)
	{
		if (!g_Trucks[i].active)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
		return -1;

	float spawnPos[3];
	PickStreetPoint(anchorClient, spawnPos);

	int hull = CreateEntityByName("prop_dynamic_override");
	if (hull <= MaxClients || !IsValidEntity(hull))
		return -1;

	DispatchKeyValue(hull, "model", MDL_TRUCK_BODY);
	DispatchKeyValue(hull, "targetname", "forge_livingcity_ai");
	DispatchKeyValue(hull, "solid", "6");
	DispatchKeyValueFloat(hull, "modelscale", 1.0);
	DispatchSpawn(hull);

	float startAng[3] = { 0.0, 0.0, 0.0 };
	TeleportEntity(hull, spawnPos, startAng, NULL_VECTOR);
	SetEntProp(hull, Prop_Data, "m_takedamage", 2);
	SetEntProp(hull, Prop_Data, "m_iHealth", 99999);
	SetEntProp(hull, Prop_Data, "m_iMaxHealth", 99999);
	SetEntProp(hull, Prop_Send, "m_CollisionGroup", 0);
	SetEntityRenderColor(hull, 45, 55, 70, 255); // Tactical SWAT dark slate

	SDKHook(hull, SDKHook_OnTakeDamage, OnTruckTakeDamage);
	SDKHook(hull, SDKHook_StartTouch, OnCityUnitTouch);

	g_Trucks[slot].active = true;
	g_Trucks[slot].hullRef = EntIndexToEntRef(hull);
	g_Trucks[slot].turretRef = INVALID_ENT_REFERENCE;
	for (int w = 0; w < 4; w++)
		g_Trucks[slot].wheelRefs[w] = INVALID_ENT_REFERENCE;

	g_Trucks[slot].pos = spawnPos;
	g_Trucks[slot].ang = startAng;
	g_Trucks[slot].vel = view_as<float>({ 0.0, 0.0, 0.0 });
	g_Trucks[slot].wheelSpin = 0.0;
	g_Trucks[slot].turretYaw = 0.0;
	g_Trucks[slot].maxHp = g_cvTruckHp.IntValue;
	g_Trucks[slot].hp = g_Trucks[slot].maxHp;
	g_Trucks[slot].targetClient = targetClient;
	g_Trucks[slot].lastAttacker = 0;
	g_Trucks[slot].nextMgTime = GetGameTime() + 1.2;
	g_Trucks[slot].nextRocketTime = GetGameTime() + 4.0;
	g_Trucks[slot].stuckTimer = 0.0;
	g_Trucks[slot].avoidYawBias = 0.0;
	g_Trucks[slot].avoidUntil = 0.0;

	// 4 wheels at wide truck wheelbase
	float wheelOffsets[4][3] = {
		{  36.0,  34.0, -8.0 },
		{  36.0, -34.0, -8.0 },
		{ -36.0,  34.0, -8.0 },
		{ -36.0, -34.0, -8.0 }
	};
	for (int w = 0; w < 4; w++)
	{
		int wh = CreateChildProp(hull, MDL_TRUCK_WHEEL, wheelOffsets[w], view_as<float>({ 0.0, 0.0, 90.0 }), 0.72, 35, 35, 35);
		if (wh != -1)
			g_Trucks[slot].wheelRefs[w] = EntIndexToEntRef(wh);
	}

	// Mounted rotating turret on the truck bed
	int turret = CreateChildProp(hull, MDL_TRUCK_GUN, view_as<float>({ -6.0, 0.0, 12.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.95, 220, 75, 45);
	if (turret != -1)
		g_Trucks[slot].turretRef = EntIndexToEntRef(turret);

	EmitAmbientSound(SND_LOCKON, spawnPos, hull, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.40);
	return slot;
}

static void DestroyAircraft(int slot)
{
	if (slot < 0 || slot >= MAX_AIRCRAFT || !g_Aircraft[slot].active)
		return;

	for (int e = 0; e < g_Aircraft[slot].extraCount; e++)
		SafeKillRef(g_Aircraft[slot].extraRefs[e]);
	SafeKillRef(g_Aircraft[slot].tailRotorRef);
	SafeKillRef(g_Aircraft[slot].rotorHubRef);
	SafeKillRef(g_Aircraft[slot].hullRef);

	g_Aircraft[slot].active = false;
	g_Aircraft[slot].extraCount = 0;
}

static void DestroyTruck(int slot)
{
	if (slot < 0 || slot >= MAX_TRUCKS || !g_Trucks[slot].active)
		return;

	for (int w = 0; w < 4; w++)
		SafeKillRef(g_Trucks[slot].wheelRefs[w]);
	SafeKillRef(g_Trucks[slot].turretRef);
	SafeKillRef(g_Trucks[slot].hullRef);
	g_Trucks[slot].active = false;
}

static void ClearAllForces()
{
	for (int i = 0; i < MAX_AIRCRAFT; i++)
		if (g_Aircraft[i].active) DestroyAircraft(i);
	for (int t = 0; t < MAX_TRUCKS; t++)
		if (g_Trucks[t].active) DestroyTruck(t);
	for (int c = 0; c < MAX_CITIZENS; c++)
		if (g_Citizens[c].active) DestroyCitizen(c);
	for (int r = 0; r < MAX_ROCKETS; r++)
	{
		if (g_Rockets[r].active)
		{
			SafeKillRef(g_Rockets[r].entRef);
			g_Rockets[r].active = false;
		}
	}
}

// =========================================================================
// Damage Hooks (Aircraft & Pursuit Turret Trucks)
// =========================================================================

public Action OnAircraftTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	int slot = -1;
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (g_Aircraft[i].active && EntRefToEntIndex(g_Aircraft[i].hullRef) == victim)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1) return Plugin_Continue;
	if (g_Aircraft[slot].state == AirState_Crashing) return Plugin_Handled;

	ApplyAircraftDamage(slot, victim, attacker, damage);
	return Plugin_Handled;
}

static void ApplyAircraftDamage(int slot, int victim, int attacker, float damage)
{
	if (slot < 0 || slot >= MAX_AIRCRAFT || !g_Aircraft[slot].active || g_Aircraft[slot].state == AirState_Crashing)
		return;

	int dmg = RoundToCeil(damage);
	if (dmg < 1) dmg = 1;

	g_Aircraft[slot].hp -= dmg;
	if (g_Aircraft[slot].hp < 0) g_Aircraft[slot].hp = 0;

	if (attacker >= 1 && attacker <= MaxClients && IsClientInGame(attacker))
	{
		float now = GetGameTime();
		bool switchedTarget = (g_Aircraft[slot].aggroClient != attacker);
		g_Aircraft[slot].lastAttacker = attacker;
		g_Aircraft[slot].aggroClient = attacker;
		g_Aircraft[slot].aggroUntil = now + 18.0;

		if (g_Aircraft[slot].state == AirState_Patrol || switchedTarget)
		{
			g_Aircraft[slot].state = AirState_Combat;
			g_Aircraft[slot].aggroStart = now;
			EmitAmbientSound(SND_LOCKON, g_Aircraft[slot].pos, victim, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.40);
		}

		AddWantedHeat(attacker, (g_Aircraft[slot].kind == AirKind_Heli) ? 18 : 10, 1);

		if (g_hHudSync != null)
		{
			char label[32];
			strcopy(label, sizeof(label), (g_Aircraft[slot].kind == AirKind_Heli) ? "PATROL HELICOPTER" : "RECON DRONE");
			SetHudTextParams(-1.0, 0.28, 1.5, 255, 90, 90, 230, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(attacker, g_hHudSync, "%s | HP: %d / %d", label, g_Aircraft[slot].hp, g_Aircraft[slot].maxHp);
		}
	}

	SetEntityRenderColor(victim, 255, 80, 80, 255);
	CreateTimer(0.12, Timer_RestoreHullColor, g_Aircraft[slot].hullRef, TIMER_FLAG_NO_MAPCHANGE);

	if (g_Aircraft[slot].hp <= 0)
		StartCrashSequence(slot);

	if (IsValidEntity(victim))
		SetEntProp(victim, Prop_Data, "m_iHealth", 99999);
}

public Action OnTruckTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	int slot = -1;
	for (int t = 0; t < MAX_TRUCKS; t++)
	{
		if (g_Trucks[t].active && EntRefToEntIndex(g_Trucks[t].hullRef) == victim)
		{
			slot = t;
			break;
		}
	}
	if (slot == -1) return Plugin_Continue;

	ApplyTruckDamage(slot, victim, attacker, damage);
	return Plugin_Handled;
}

static void ApplyTruckDamage(int slot, int victim, int attacker, float damage)
{
	if (slot < 0 || slot >= MAX_TRUCKS || !g_Trucks[slot].active)
		return;

	int dmg = RoundToCeil(damage);
	if (dmg < 1) dmg = 1;

	g_Trucks[slot].hp -= dmg;
	if (g_Trucks[slot].hp < 0) g_Trucks[slot].hp = 0;

	if (attacker >= 1 && attacker <= MaxClients && IsClientInGame(attacker))
	{
		g_Trucks[slot].lastAttacker = attacker;
		g_Trucks[slot].targetClient = attacker;
		AddWantedHeat(attacker, 14, 1);

		if (g_hHudSync != null)
		{
			SetHudTextParams(-1.0, 0.28, 1.5, 255, 165, 50, 230, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(attacker, g_hHudSync, "PURSUIT TURRET TRUCK | HP: %d / %d", g_Trucks[slot].hp, g_Trucks[slot].maxHp);
		}
	}

	SetEntityRenderColor(victim, 255, 90, 90, 255);
	CreateTimer(0.12, Timer_RestoreTruckColor, g_Trucks[slot].hullRef, TIMER_FLAG_NO_MAPCHANGE);

	if (g_Trucks[slot].hp <= 0)
	{
		float boomPos[3];
		boomPos = g_Trucks[slot].pos;
		int killer = g_Trucks[slot].lastAttacker;

		SpawnTempParticle("ExplosionCore_MidAir", boomPos);
		EmitAmbientSound(SND_EXPLODE, boomPos, SOUND_FROM_WORLD, SNDLEVEL_SCREAMING, SND_NOFLAGS, 0.55);
		DestroyTruck(slot);

		if (killer >= 1 && killer <= MaxClients && IsClientInGame(killer))
		{
			if (GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
				Forge_AddCredits(killer, 15, "Destroyed Pursuit Turret Truck");
			if (GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
				Forge_AddXP(killer, 10, "Pursuit Truck Takedown");

			AddWantedHeat(killer, 130, (g_iWantedStars[killer] < 3) ? 3 : g_iWantedStars[killer] + 1);
			PrintToChat(killer, "%s Destroyed a \x07FFAA00Pursuit Turret Truck\x01! (+\x0755FF5515 Credits\x01, +\x0700E5FF10 XP\x01)", CITY_TAG);
		}
		return;
	}

	if (IsValidEntity(victim))
		SetEntProp(victim, Prop_Data, "m_iHealth", 99999);
}

// Catch ALL player projectiles (rockets, pipes, stickies, arrows, flares, energy balls, syringes, balls)
public Action OnCityUnitTouch(int hull, int other)
{
	if (other <= MaxClients || !IsValidEntity(other))
		return Plugin_Continue;

	char cls[48];
	GetEntityClassname(other, cls, sizeof(cls));
	if (StrContains(cls, "tf_projectile_", false) != 0)
		return Plugin_Continue;

	int owner = HasEntProp(other, Prop_Send, "m_hOwnerEntity") ? GetEntPropEnt(other, Prop_Send, "m_hOwnerEntity") : -1;
	if (owner <= 0 && HasEntProp(other, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(other, Prop_Send, "m_hThrower");
	if (owner < 1 || owner > MaxClients || !IsClientInGame(owner))
		return Plugin_Continue;

	float dmg = 45.0;
	if (StrContains(cls, "rocket", false) != -1 || StrContains(cls, "pipe", false) != -1 || StrContains(cls, "energy_ball", false) != -1)
		dmg = 95.0;
	else if (StrContains(cls, "arrow", false) != -1 || StrContains(cls, "flare", false) != -1 || StrContains(cls, "cleaver", false) != -1)
		dmg = 65.0;
	else if (StrContains(cls, "syringe", false) != -1)
		dmg = 15.0;

	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (g_Aircraft[i].active && EntRefToEntIndex(g_Aircraft[i].hullRef) == hull)
		{
			ApplyAircraftDamage(i, hull, owner, dmg);
			AcceptEntityInput(other, "Kill");
			return Plugin_Handled;
		}
	}
	for (int t = 0; t < MAX_TRUCKS; t++)
	{
		if (g_Trucks[t].active && EntRefToEntIndex(g_Trucks[t].hullRef) == hull)
		{
			ApplyTruckDamage(t, hull, owner, dmg);
			AcceptEntityInput(other, "Kill");
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

// Splash damage from player rockets, stickies, pipes & energy balls exploding near aircraft/trucks
public void OnEntityDestroyed(int entity)
{
	if (!g_bMapAllowed || entity <= MaxClients || !IsValidEntity(entity))
		return;

	char cls[48];
	GetEntityClassname(entity, cls, sizeof(cls));
	if (StrContains(cls, "tf_projectile_rocket", false) != 0
		&& StrContains(cls, "tf_projectile_pipe", false) != 0
		&& StrContains(cls, "tf_projectile_energy_ball", false) != 0)
		return;

	int owner = HasEntProp(entity, Prop_Send, "m_hOwnerEntity") ? GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity") : -1;
	if (owner <= 0 && HasEntProp(entity, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hThrower");
	if (owner < 1 || owner > MaxClients || !IsClientInGame(owner))
		return;

	float boomPos[3];
	GetEntPropVector(entity, Prop_Send, "m_vecOrigin", boomPos);
	float splashRad = 185.0;

	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active || g_Aircraft[i].state == AirState_Crashing) continue;
		float dist = GetVectorDistance(boomPos, g_Aircraft[i].pos);
		if (dist <= splashRad)
		{
			int hull = EntRefToEntIndex(g_Aircraft[i].hullRef);
			if (hull > MaxClients && IsValidEntity(hull))
				ApplyAircraftDamage(i, hull, owner, 85.0 * (1.0 - (dist / splashRad) * 0.5));
		}
	}
	for (int t = 0; t < MAX_TRUCKS; t++)
	{
		if (!g_Trucks[t].active) continue;
		float dist = GetVectorDistance(boomPos, g_Trucks[t].pos);
		if (dist <= splashRad)
		{
			int hull = EntRefToEntIndex(g_Trucks[t].hullRef);
			if (hull > MaxClients && IsValidEntity(hull))
				ApplyTruckDamage(t, hull, owner, 85.0 * (1.0 - (dist / splashRad) * 0.5));
		}
	}

	// Splash damage & GTA panic trigger on nearby Wandering City Citizens
	TriggerCitizenPanicNear(boomPos, 650.0);
	for (int c = 0; c < MAX_CITIZENS; c++)
	{
		if (!g_Citizens[c].active) continue;
		float dist = GetVectorDistance(boomPos, g_Citizens[c].pos);
		if (dist <= splashRad)
		{
			ApplyCitizenDamage(c, owner, 95.0 * (1.0 - (dist / splashRad) * 0.5));
		}
	}
}

// Flamethrower fire damage support against Living City aircraft & trucks
float g_fNextFlameTick[MAXPLAYERS + 1];

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!g_bMapAllowed || !(buttons & IN_ATTACK))
		return Plugin_Continue;
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	float now = GetGameTime();
	if (now < g_fNextFlameTick[client])
		return Plugin_Continue;

	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (activeWep <= MaxClients || !IsValidEntity(activeWep))
		return Plugin_Continue;

	char wCls[48];
	GetEntityClassname(activeWep, wCls, sizeof(wCls));
	if (StrContains(wCls, "tf_weapon_flamethrower", false) != 0)
		return Plugin_Continue;

	g_fNextFlameTick[client] = now + 0.10;

	float eyePos[3], eyeAng[3], fwd[3], endPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	ScaleVector(fwd, 360.0);
	AddVectors(eyePos, fwd, endPos);

	Handle tr = TR_TraceRayFilterEx(eyePos, endPos, MASK_SHOT, RayType_EndPoint, TraceFilter_SkipShooter, client);
	int hit = TR_GetEntityIndex(tr);
	delete tr;

	if (hit > MaxClients && IsValidEntity(hit))
	{
		for (int i = 0; i < MAX_AIRCRAFT; i++)
		{
			if (g_Aircraft[i].active && EntRefToEntIndex(g_Aircraft[i].hullRef) == hit)
			{
				ApplyAircraftDamage(i, hit, client, 12.0);
				return Plugin_Continue;
			}
		}
		for (int t = 0; t < MAX_TRUCKS; t++)
		{
			if (g_Trucks[t].active && EntRefToEntIndex(g_Trucks[t].hullRef) == hit)
			{
				ApplyTruckDamage(t, hit, client, 12.0);
				return Plugin_Continue;
			}
		}
	}
	return Plugin_Continue;
}

public Action Timer_RestoreHullColor(Handle timer, int hullRef)
{
	int hull = EntRefToEntIndex(hullRef);
	if (hull <= MaxClients || !IsValidEntity(hull)) return Plugin_Stop;

	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (g_Aircraft[i].active && g_Aircraft[i].hullRef == hullRef)
		{
			if (g_Aircraft[i].state == AirState_Crashing)
				SetEntityRenderColor(hull, 45, 45, 45, 255);
			else if (g_Aircraft[i].kind == AirKind_Heli)
				SetEntityRenderColor(hull, 75, 95, 115, 255);
			else
				SetEntityRenderColor(hull, 40, 200, 255, 255);
			break;
		}
	}
	return Plugin_Stop;
}

public Action Timer_RestoreTruckColor(Handle timer, int hullRef)
{
	int hull = EntRefToEntIndex(hullRef);
	if (hull > MaxClients && IsValidEntity(hull))
		SetEntityRenderColor(hull, 45, 55, 70, 255);
	return Plugin_Stop;
}

static void StartCrashSequence(int slot)
{
	g_Aircraft[slot].state = AirState_Crashing;
	g_Aircraft[slot].crashEndTime = GetGameTime() + 1.85;
	g_Aircraft[slot].vel[2] = -240.0;

	int hull = EntRefToEntIndex(g_Aircraft[slot].hullRef);
	if (hull > MaxClients && IsValidEntity(hull))
	{
		SetEntityRenderColor(hull, 45, 45, 45, 255);
		SpawnTempParticle("ExplosionCore_MidAir", g_Aircraft[slot].pos);
		EmitAmbientSound(SND_EXPLODE, g_Aircraft[slot].pos, hull, SNDLEVEL_SCREAMING, SND_NOFLAGS, 0.55);
	}

	int killer = g_Aircraft[slot].lastAttacker;
	bool isHeli = (g_Aircraft[slot].kind == AirKind_Heli);

	if (killer >= 1 && killer <= MaxClients && IsClientInGame(killer))
	{
		int credits = isHeli ? 25 : 10;
		int xp = isHeli ? 15 : 5;

		if (GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
			Forge_AddCredits(killer, credits, isHeli ? "Shot down Patrol Helicopter" : "Shot down Recon Drone");
		if (GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
			Forge_AddXP(killer, xp, isHeli ? "Patrol Helicopter Takedown" : "Recon Drone Takedown");

		// Shooting down aircraft cranks up GTA Wanted level!
		if (isHeli)
			AddWantedHeat(killer, 220, g_iWantedStars[killer] + 2);
		else
			AddWantedHeat(killer, 95, g_iWantedStars[killer] + 1);

		PrintToChat(killer, "%s Shot down a \x07FF5555%s\x01! (+\x0755FF55%d Credits\x01, +\x0700E5FF%d XP\x01)",
			CITY_TAG, isHeli ? "Patrol Helicopter" : "Recon Drone", credits, xp);
	}
}

static void FinishCrashExplosion(int slot)
{
	float boomPos[3];
	boomPos = g_Aircraft[slot].pos;

	SpawnTempParticle("ExplosionCore_MidAir", boomPos);
	EmitAmbientSound(SND_EXPLODE, boomPos, SOUND_FROM_WORLD, SNDLEVEL_SCREAMING, SND_NOFLAGS, 0.55);
	DestroyAircraft(slot);
}

// =========================================================================
// Weapons: Real-Damage Homing Rockets & Tracer Machine Gun Bursts
// =========================================================================

static void FireCityMachineGun(const float startPos[3], int shooterEnt, int target, float dmg, float spreadDeg)
{
	if (target <= 0 || target > MaxClients || !IsClientInGame(target) || !IsPlayerAlive(target))
		return;

	float tgtPos[3];
	GetClientAbsOrigin(target, tgtPos);
	tgtPos[2] += 40.0;

	float dir[3];
	SubtractVectors(tgtPos, startPos, dir);
	float dist = GetVectorLength(dir);
	if (dist < 1.0 || dist > 2600.0)
		return;

	float aimAng[3];
	GetVectorAngles(dir, aimAng);
	aimAng[0] += GetRandomFloat(-spreadDeg, spreadDeg);
	aimAng[1] += GetRandomFloat(-spreadDeg, spreadDeg);

	float shotDir[3];
	GetAngleVectors(aimAng, shotDir, NULL_VECTOR, NULL_VECTOR);
	ScaleVector(shotDir, 2600.0);

	float endPos[3];
	AddVectors(startPos, shotDir, endPos);

	Handle tr = TR_TraceRayFilterEx(startPos, endPos, MASK_SHOT, RayType_EndPoint, TraceFilter_SkipShooter, shooterEnt);
	float hitPos[3];
	TR_GetEndPosition(hitPos, tr);
	int hitEnt = TR_GetEntityIndex(tr);
	delete tr;

	if (g_iBeamSprite != -1)
	{
		int color[4] = { 255, 220, 90, 230 };
		TE_SetupBeamPoints(startPos, hitPos, g_iBeamSprite, 0, 0, 0, 0.08, 2.2, 1.0, 0, 0.0, color, 0);
		TE_SendToAll();
	}

	EmitAmbientSound(SND_MG, startPos, (shooterEnt > MaxClients && IsValidEntity(shooterEnt)) ? shooterEnt : SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.28);

	if (hitEnt >= 1 && hitEnt <= MaxClients && IsClientInGame(hitEnt) && IsPlayerAlive(hitEnt))
	{
		SDKHooks_TakeDamage(hitEnt, 0, 0, dmg, DMG_BULLET, -1, NULL_VECTOR, hitPos);
	}
}

static void FireCityRocket(const float startPos[3], int shooterEnt, int target, bool homing, float speed, float damage)
{
	if (target <= 0 || target > MaxClients || !IsClientInGame(target) || !IsPlayerAlive(target))
		return;
	if (!IsEdictHeadroomSafe(180))
		return;

	int rSlot = -1;
	for (int r = 0; r < MAX_ROCKETS; r++)
	{
		if (!g_Rockets[r].active)
		{
			rSlot = r;
			break;
		}
	}
	if (rSlot == -1)
		return;

	float tgtPos[3];
	GetClientAbsOrigin(target, tgtPos);
	tgtPos[2] += 36.0;

	float dir[3];
	SubtractVectors(tgtPos, startPos, dir);
	NormalizeVector(dir, dir);

	float rocketAng[3];
	GetVectorAngles(dir, rocketAng);

	float rocketVel[3];
	ScaleVector(dir, speed);
	rocketVel = dir;

	int rocket = CreateEntityByName("tf_projectile_rocket");
	if (rocket <= MaxClients || !IsValidEntity(rocket))
		return;

	SetEntProp(rocket, Prop_Send, "m_iTeamNum", 0);
	SetEntPropEnt(rocket, Prop_Send, "m_hOwnerEntity", 0);
	SetEntPropFloat(rocket, Prop_Send, "m_flModelScale", homing ? 1.15 : 1.0);
	DispatchSpawn(rocket);
	TeleportEntity(rocket, startPos, rocketAng, rocketVel);

	SDKHook(rocket, SDKHook_StartTouch, OnCityRocketTouch);

	g_Rockets[rSlot].active = true;
	g_Rockets[rSlot].entRef = EntIndexToEntRef(rocket);
	g_Rockets[rSlot].targetClient = target;
	g_Rockets[rSlot].homing = homing;
	g_Rockets[rSlot].damage = damage;
	g_Rockets[rSlot].speed = speed;
	g_Rockets[rSlot].expireTime = GetGameTime() + 6.5;

	EmitAmbientSound(SND_FIRE, startPos, (shooterEnt > MaxClients && IsValidEntity(shooterEnt)) ? shooterEnt : SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.42);
}

public Action OnCityRocketTouch(int rocket, int other)
{
	int rSlot = -1;
	for (int r = 0; r < MAX_ROCKETS; r++)
	{
		if (g_Rockets[r].active && EntRefToEntIndex(g_Rockets[r].entRef) == rocket)
		{
			rSlot = r;
			break;
		}
	}
	if (rSlot == -1)
		return Plugin_Continue;

	float boomPos[3];
	GetEntPropVector(rocket, Prop_Send, "m_vecOrigin", boomPos);
	float dmg = g_Rockets[rSlot].damage;

	// Mark inactive before killing so we only detonate once
	g_Rockets[rSlot].active = false;
	g_Rockets[rSlot].entRef = INVALID_ENT_REFERENCE;

	SpawnTempParticle("ExplosionCore_MidAir", boomPos);
	EmitAmbientSound(SND_EXPLODE, boomPos, SOUND_FROM_WORLD, SNDLEVEL_SCREAMING, SND_NOFLAGS, 0.55);

	// Deal reliable radius splash damage + knockback!
	float radius = 165.0;
	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || !IsPlayerAlive(c))
			continue;

		float pPos[3];
		GetClientAbsOrigin(c, pPos);
		pPos[2] += 36.0;
		float dist = GetVectorDistance(boomPos, pPos);
		if (dist <= radius)
		{
			float falloff = 1.0 - (dist / radius) * 0.55;
			float finalDmg = dmg * falloff;
			float pushDir[3];
			SubtractVectors(pPos, boomPos, pushDir);
			NormalizeVector(pushDir, pushDir);
			ScaleVector(pushDir, 360.0 * falloff);
			pushDir[2] += 180.0;

			SDKHooks_TakeDamage(c, 0, 0, finalDmg, DMG_BLAST, -1, pushDir, boomPos);
		}
	}

	AcceptEntityInput(rocket, "Kill");
	return Plugin_Handled;
}

// =========================================================================
// Loot Cleanup
// =========================================================================

static void ClearAllLoot()
{
	for (int i = 0; i < MAX_LOOT_DROPS; i++)
	{
		if (g_Loot[i].active)
		{
			SafeKillRef(g_Loot[i].entRef);
			g_Loot[i].active = false;
		}
	}
}

// =========================================================================
// 66.67Hz Simulation Loop: Aircraft, Pursuit Turret Trucks, Homing Rockets, HUD
// =========================================================================

static void PickNextWaypoint(int slot)
{
	float now = GetGameTime();
	if (g_Aircraft[slot].kind == AirKind_Heli)
	{
		PickAirspacePoint(g_Aircraft[slot].aggroClient, 460.0, 760.0, g_Aircraft[slot].targetPos);
		g_Aircraft[slot].nextWaypointTime = now + GetRandomFloat(7.0, 12.0);
	}
	else
	{
		PickAirspacePoint(g_Aircraft[slot].aggroClient, 230.0, 440.0, g_Aircraft[slot].targetPos);
		g_Aircraft[slot].nextWaypointTime = now + GetRandomFloat(4.5, 8.0);
	}
}

public void OnGameFrame()
{
	if (!g_bMapAllowed)
		return;

	float dt = GetTickInterval();
	float now = GetGameTime();

	// 1. Update Active Aircraft
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active) continue;

		int hull = EntRefToEntIndex(g_Aircraft[i].hullRef);
		if (hull <= MaxClients || !IsValidEntity(hull))
		{
			DestroyAircraft(i);
			continue;
		}

		// Spin rotors smoothly
		g_Aircraft[i].rotorSpin = (g_Aircraft[i].rotorSpin + ((g_Aircraft[i].kind == AirKind_Heli) ? 920.0 : 1260.0) * dt) % 360.0;
		g_Aircraft[i].tailSpin  = (g_Aircraft[i].tailSpin + 1450.0 * dt) % 360.0;

		int hub = EntRefToEntIndex(g_Aircraft[i].rotorHubRef);
		if (hub > MaxClients && IsValidEntity(hub))
		{
			float rAng[3];
			rAng[0] = 0.0;
			rAng[1] = g_Aircraft[i].rotorSpin;
			rAng[2] = 0.0;
			SetEntPropVector(hub, Prop_Send, "m_angRotation", rAng);
		}
		int tRotor = EntRefToEntIndex(g_Aircraft[i].tailRotorRef);
		if (tRotor > MaxClients && IsValidEntity(tRotor))
		{
			float tAng[3];
			tAng[0] = g_Aircraft[i].tailSpin;
			tAng[1] = 0.0;
			tAng[2] = 0.0;
			SetEntPropVector(tRotor, Prop_Send, "m_angRotation", tAng);
		}

		// Spiral crash dive
		if (g_Aircraft[i].state == AirState_Crashing)
		{
			g_Aircraft[i].vel[2] -= 420.0 * dt;
			float nextPos[3];
			nextPos[0] = g_Aircraft[i].pos[0] + g_Aircraft[i].vel[0] * dt;
			nextPos[1] = g_Aircraft[i].pos[1] + g_Aircraft[i].vel[1] * dt;
			nextPos[2] = g_Aircraft[i].pos[2] + g_Aircraft[i].vel[2] * dt;

			Handle tr = TR_TraceRayFilterEx(g_Aircraft[i].pos, nextPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
			bool hitGround = TR_DidHit(tr);
			if (hitGround) TR_GetEndPosition(nextPos, tr);
			delete tr;

			g_Aircraft[i].pos = nextPos;
			g_Aircraft[i].ang[0] += 85.0 * dt;
			g_Aircraft[i].ang[1] = (g_Aircraft[i].ang[1] + 380.0 * dt) % 360.0;
			g_Aircraft[i].ang[2] += 130.0 * dt;
			TeleportEntity(hull, g_Aircraft[i].pos, g_Aircraft[i].ang, NULL_VECTOR);

			if (now >= g_Aircraft[i].nextSmokeTime)
			{
				g_Aircraft[i].nextSmokeTime = now + 0.22;
				SpawnTempParticle("ExplosionCore_MidAir", g_Aircraft[i].pos);
			}
			if (hitGround || now >= g_Aircraft[i].crashEndTime)
				FinishCrashExplosion(i);
			continue;
		}

		// Combat escalation on sustained target lock
		if (g_Aircraft[i].state == AirState_Combat)
		{
			int tgt = g_Aircraft[i].aggroClient;
			if (now > g_Aircraft[i].aggroUntil || tgt <= 0 || tgt > MaxClients || !IsClientInGame(tgt) || !IsPlayerAlive(tgt))
			{
				g_Aircraft[i].state = AirState_Patrol;
				g_Aircraft[i].aggroClient = 0;
			}
			else
			{
				float tPos[3], tEye[3];
				GetClientAbsOrigin(tgt, tPos);
				GetClientEyePosition(tgt, tEye);

				float muzzle[3];
				muzzle[0] = g_Aircraft[i].pos[0];
				muzzle[1] = g_Aircraft[i].pos[1];
				muzzle[2] = g_Aircraft[i].pos[2] - 38.0;

				// Throttled 4Hz LOS raytrace (instead of 66.67Hz) so tick times stay rock-solid
				if (now >= g_Aircraft[i].nextLosCheck)
				{
					g_Aircraft[i].nextLosCheck = now + 0.25;
					g_Aircraft[i].cachedLOS = HasWorldLineOfSight(muzzle, tEye);
				}
				bool hasLOS = g_Aircraft[i].cachedLOS;
				if (hasLOS)
				{
					g_Aircraft[i].lastSeenTime = now;
					g_Aircraft[i].lastKnownPos = tPos;
				}
				else if (g_Aircraft[i].lastSeenTime > 0.0 && (now - g_Aircraft[i].lastSeenTime) > 6.0)
				{
					// Suspect hid underground or indoors for 6s -> break lock & resume searching!
					g_Aircraft[i].state = AirState_Patrol;
					g_Aircraft[i].aggroClient = 0;
					PickNextWaypoint(i);
					g_fAirNextNav[i] = 0.0;
				}

				if (g_Aircraft[i].state == AirState_Combat)
				{
					float orbitCenter[3];
					orbitCenter = hasLOS ? tPos : g_Aircraft[i].lastKnownPos;
					float orbitAngle = now * ((g_Aircraft[i].kind == AirKind_Heli) ? 0.55 : 1.05) + float(i) * 1.5;
					float orbitRad = (g_Aircraft[i].kind == AirKind_Heli) ? 480.0 : 280.0;
					g_Aircraft[i].targetPos[0] = orbitCenter[0] + Cosine(orbitAngle) * orbitRad;
					g_Aircraft[i].targetPos[1] = orbitCenter[1] + Sine(orbitAngle) * orbitRad;
					g_Aircraft[i].targetPos[2] = orbitCenter[2] + ((g_Aircraft[i].kind == AirKind_Heli) ? 460.0 : 260.0);

					// Only fire MG & rockets when aircraft actually has clear world line-of-sight!
					if (hasLOS)
					{
						float lockSec = now - g_Aircraft[i].aggroStart;
						int stars = g_iWantedStars[tgt];

						// Rapid MG tracer fire (both Drones and Helis!)
						if (now >= g_Aircraft[i].nextMgTime)
						{
							float mgCd = (g_Aircraft[i].kind == AirKind_Heli) ? ((lockSec > 5.0) ? 0.22 : 0.35) : 0.45;
							g_Aircraft[i].nextMgTime = now + mgCd;
							FireCityMachineGun(muzzle, hull, tgt, (g_Aircraft[i].kind == AirKind_Heli) ? 10.0 : 7.0, (lockSec > 5.0) ? 2.2 : 3.8);
						}

						// Patrol Helicopter Rockets -> escalate to faster HOMING rockets after 5s lock or 3+ stars!
						bool targetUnderRoof = false;
#if defined _forge_native_included
						if (g_bAirGridBaked && GetFeatureStatus(FeatureType_Native, "ForgeAir_HasSkyCover") == FeatureStatus_Available)
							targetUnderRoof = ForgeAir_HasSkyCover(tPos);
#endif
						if (g_Aircraft[i].kind == AirKind_Heli && !targetUnderRoof && now >= g_Aircraft[i].nextFireTime)
						{
							bool useHoming = (lockSec >= 5.0 || stars >= 3);
							float rSpeed = useHoming ? (920.0 + float(stars) * 45.0) : 820.0;
							float rDmg   = 32.0 + float(stars) * 4.0;
							float rCd    = useHoming ? ((stars >= 4) ? 1.45 : 1.95) : 2.6;

							g_Aircraft[i].nextFireTime = now + rCd;
							FireCityRocket(muzzle, hull, tgt, useHoming, rSpeed, rDmg);
						}
					}
				}
			}
		}

		// Kinematic steering + C++ 3D Airspace A* obstacle routing around skyscrapers!
		float steerGoal[3];
		steerGoal = g_Aircraft[i].targetPos;
#if defined _forge_native_included
		if (g_bAirGridBaked && GetFeatureStatus(FeatureType_Native, "ForgeAir_FindNextWaypoint3D") == FeatureStatus_Available)
		{
			if (now >= g_fAirNextNav[i])
			{
				g_fAirNextNav[i] = now + 0.55;
				if (!ForgeAir_FindNextWaypoint3D(g_Aircraft[i].pos, g_Aircraft[i].targetPos, g_fAirNavPos[i]))
					g_fAirNavPos[i] = g_Aircraft[i].targetPos;
			}
			steerGoal = g_fAirNavPos[i];
		}
#endif

		float toTarget[3];
		SubtractVectors(steerGoal, g_Aircraft[i].pos, toTarget);
		float dist = GetVectorLength(toTarget);

		float distFinal = GetVectorDistance(g_Aircraft[i].pos, g_Aircraft[i].targetPos);
		if (g_Aircraft[i].state == AirState_Patrol && (distFinal < 160.0 || now >= g_Aircraft[i].nextWaypointTime))
		{
			PickNextWaypoint(i);
			g_fAirNextNav[i] = 0.0;
			SubtractVectors(g_Aircraft[i].targetPos, g_Aircraft[i].pos, toTarget);
			dist = GetVectorLength(toTarget);
		}

		float maxSpeed = (g_Aircraft[i].kind == AirKind_Heli) ? 265.0 : 350.0;
		float desiredVel[3];
		if (dist > 1.0)
		{
			ScaleVector(toTarget, maxSpeed / dist);
			desiredVel = toTarget;
		}
		else
		{
			desiredVel = view_as<float>({ 0.0, 0.0, 0.0 });
		}

		float velLen = GetVectorLength(g_Aircraft[i].vel);
		if (velLen > 20.0)
		{
			float fwdProbe[3];
			fwdProbe[0] = g_Aircraft[i].pos[0] + (g_Aircraft[i].vel[0] / velLen) * 280.0;
			fwdProbe[1] = g_Aircraft[i].pos[1] + (g_Aircraft[i].vel[1] / velLen) * 280.0;
			fwdProbe[2] = g_Aircraft[i].pos[2];

			Handle trObs = TR_TraceRayFilterEx(g_Aircraft[i].pos, fwdProbe, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
			if (TR_DidHit(trObs))
			{
				desiredVel[2] += 260.0;
				if (g_Aircraft[i].state == AirState_Patrol)
					PickNextWaypoint(i);
			}
			delete trObs;
		}

		float alpha = ((g_Aircraft[i].kind == AirKind_Heli) ? 1.8 : 3.2) * dt;
		if (alpha > 1.0) alpha = 1.0;

		g_Aircraft[i].vel[0] += (desiredVel[0] - g_Aircraft[i].vel[0]) * alpha;
		g_Aircraft[i].vel[1] += (desiredVel[1] - g_Aircraft[i].vel[1]) * alpha;
		g_Aircraft[i].vel[2] += (desiredVel[2] - g_Aircraft[i].vel[2]) * alpha;

		g_Aircraft[i].pos[0] += g_Aircraft[i].vel[0] * dt;
		g_Aircraft[i].pos[1] += g_Aircraft[i].vel[1] * dt;
		g_Aircraft[i].pos[2] += g_Aircraft[i].vel[2] * dt;

		float horizSpd = SquareRoot(g_Aircraft[i].vel[0] * g_Aircraft[i].vel[0] + g_Aircraft[i].vel[1] * g_Aircraft[i].vel[1]);
		if (horizSpd > 15.0)
		{
			float desiredYaw = RadToDeg(ArcTangent2(g_Aircraft[i].vel[1], g_Aircraft[i].vel[0]));
			float yawDiff = NormalizeAngleDiff(desiredYaw - g_Aircraft[i].ang[1]);
			g_Aircraft[i].ang[1] += yawDiff * (3.5 * dt);

			float targetPitch = (horizSpd / maxSpeed) * 14.0;
			float targetRoll = -yawDiff * 0.35;
			if (targetRoll > 24.0) targetRoll = 24.0;
			if (targetRoll < -24.0) targetRoll = -24.0;

			g_Aircraft[i].ang[0] += (targetPitch - g_Aircraft[i].ang[0]) * (4.0 * dt);
			g_Aircraft[i].ang[2] += (targetRoll - g_Aircraft[i].ang[2]) * (4.0 * dt);
		}

		TeleportEntity(hull, g_Aircraft[i].pos, g_Aircraft[i].ang, NULL_VECTOR);

		if (g_iBeamSprite != -1 && now >= g_Aircraft[i].nextBeamTime)
		{
			g_Aircraft[i].nextBeamTime = now + 0.14;
			DrawAircraftSearchlight(i);
		}
	}

	// 2. Update Autonomous Pursuit Turret Trucks (ground-hugging chase + roof turret!)
	for (int t = 0; t < MAX_TRUCKS; t++)
	{
		if (!g_Trucks[t].active) continue;

		int hull = EntRefToEntIndex(g_Trucks[t].hullRef);
		if (hull <= MaxClients || !IsValidEntity(hull))
		{
			DestroyTruck(t);
			continue;
		}

		int tgt = g_Trucks[t].targetClient;
		if (tgt <= 0 || tgt > MaxClients || !IsClientInGame(tgt) || !IsPlayerAlive(tgt) || g_iWantedStars[tgt] <= 0)
		{
			int s = 0;
			tgt = FindMostWantedPlayer(s);
			g_Trucks[t].targetClient = (s > 0) ? tgt : 0;
			tgt = g_Trucks[t].targetClient;
		}

		float desiredSpeed = 0.0;
		float desiredYaw = g_Trucks[t].ang[1];

		if (tgt > 0 && IsClientInGame(tgt) && IsPlayerAlive(tgt))
		{
			float tPos[3];
			GetClientAbsOrigin(tgt, tPos);

			float toTgt[3];
			SubtractVectors(tPos, g_Trucks[t].pos, toTgt);
			float horizDist = SquareRoot(toTgt[0] * toTgt[0] + toTgt[1] * toTgt[1]);
			float turretAimYaw = RadToDeg(ArcTangent2(toTgt[1], toTgt[0]));
			desiredYaw = turretAimYaw;

			// Use C++ A* street pathfinder when .nav is loaded so trucks route around city blocks!
#if defined _forge_native_included
			if (g_bNavLoaded && horizDist > 260.0)
			{
				if (now >= g_fTruckNextNav[t])
				{
					g_fTruckNextNav[t] = now + 0.25;
					if (!ForgeNav_GetNextWaypoint(g_Trucks[t].pos, tPos, g_fTruckNavPos[t]))
						g_fTruckNavPos[t] = tPos;
				}
				float toNav[3];
				SubtractVectors(g_fTruckNavPos[t], g_Trucks[t].pos, toNav);
				if (toNav[0] * toNav[0] + toNav[1] * toNav[1] > 16.0)
					desiredYaw = RadToDeg(ArcTangent2(toNav[1], toNav[0]));
			}
#endif

			// Chase down to ~220u, then circle-strafe while roof turret fires!
			if (horizDist > 260.0)
				desiredSpeed = 295.0;
			else if (horizDist > 160.0)
				desiredSpeed = 120.0;
			else
				desiredSpeed = 0.0;

			// Aim roof turret independently at suspect even while turning street corners
			int turret = EntRefToEntIndex(g_Trucks[t].turretRef);
			if (turret > MaxClients && IsValidEntity(turret))
			{
				float localTurretYaw = NormalizeAngleDiff(turretAimYaw - g_Trucks[t].ang[1]);
				float tAng[3];
				tAng[0] = 0.0;
				tAng[1] = localTurretYaw;
				tAng[2] = 0.0;
				SetEntPropVector(turret, Prop_Send, "m_angRotation", tAng);
			}

			// Fire roof turret MG bursts + occasional homing rocket at 4+ stars (LOS checked only on fire tick!)
			if (horizDist < 1400.0 && (now >= g_Trucks[t].nextMgTime || (g_iWantedStars[tgt] >= 4 && now >= g_Trucks[t].nextRocketTime)))
			{
				float muzzle[3], tEye[3];
				muzzle[0] = g_Trucks[t].pos[0];
				muzzle[1] = g_Trucks[t].pos[1];
				muzzle[2] = g_Trucks[t].pos[2] + 34.0;
				GetClientEyePosition(tgt, tEye);

				if (HasWorldLineOfSight(muzzle, tEye))
				{
					if (now >= g_Trucks[t].nextMgTime)
					{
						g_Trucks[t].nextMgTime = now + 0.28;
						FireCityMachineGun(muzzle, hull, tgt, 8.0, 2.8);
					}
					if (g_iWantedStars[tgt] >= 4 && now >= g_Trucks[t].nextRocketTime)
					{
						g_Trucks[t].nextRocketTime = now + 3.2;
						FireCityRocket(muzzle, hull, tgt, true, 880.0, 30.0);
					}
				}
				else
				{
					// Back off slightly before re-testing LOS so we don't raytrace every tick while blocked
					if (now >= g_Trucks[t].nextMgTime)
						g_Trucks[t].nextMgTime = now + 0.25;
				}
			}
		}

		// Whisker steering + strict hull collision so trucks NEVER drive through buildings!
		if (now < g_Trucks[t].avoidUntil)
			desiredYaw += g_Trucks[t].avoidYawBias;

		float steerYaw = g_Trucks[t].ang[1] + NormalizeAngleDiff(desiredYaw - g_Trucks[t].ang[1]) * (3.6 * dt);
		float fwdRad = DegToRad(steerYaw);
		float fwdX = Cosine(fwdRad);
		float fwdY = Sine(fwdRad);

		float nextPos[3];
		nextPos[0] = g_Trucks[t].pos[0] + fwdX * desiredSpeed * dt;
		nextPos[1] = g_Trucks[t].pos[1] + fwdY * desiredSpeed * dt;
		nextPos[2] = g_Trucks[t].pos[2];

		// 1. Hull sweep check against world geometry (blocks clipping into buildings 100%)
		float hullMins[3] = { -38.0, -38.0, 12.0 };
		float hullMaxs[3] = {  38.0,  38.0, 48.0 };
		float probeEnd[3];
		probeEnd[0] = g_Trucks[t].pos[0] + fwdX * (desiredSpeed * dt + 48.0);
		probeEnd[1] = g_Trucks[t].pos[1] + fwdY * (desiredSpeed * dt + 48.0);
		probeEnd[2] = g_Trucks[t].pos[2];

		Handle trHull = TR_TraceHullFilterEx(g_Trucks[t].pos, probeEnd, hullMins, hullMaxs, MASK_SOLID_BRUSHONLY, TraceFilter_WorldOnly);
		bool blocked = TR_DidHit(trHull);
		float wallNormal[3];
		if (blocked)
			TR_GetPlaneNormal(trHull, wallNormal);
		delete trHull;

		if (blocked)
		{
			// Pick left or right steering based on whichever whisker has more open road
			if (now >= g_Trucks[t].avoidUntil)
			{
				float leftRad  = DegToRad(steerYaw + 65.0);
				float rightRad = DegToRad(steerYaw - 65.0);
				float lEnd[3], rEnd[3];
				lEnd[0] = g_Trucks[t].pos[0] + Cosine(leftRad) * 260.0;
				lEnd[1] = g_Trucks[t].pos[1] + Sine(leftRad) * 260.0;
				lEnd[2] = g_Trucks[t].pos[2] + 24.0;
				rEnd[0] = g_Trucks[t].pos[0] + Cosine(rightRad) * 260.0;
				rEnd[1] = g_Trucks[t].pos[1] + Sine(rightRad) * 260.0;
				rEnd[2] = g_Trucks[t].pos[2] + 24.0;

				float wStart[3];
				wStart[0] = g_Trucks[t].pos[0];
				wStart[1] = g_Trucks[t].pos[1];
				wStart[2] = g_Trucks[t].pos[2] + 24.0;

				Handle trL = TR_TraceRayFilterEx(wStart, lEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
				float fracL = TR_GetFraction(trL);
				delete trL;
				Handle trR = TR_TraceRayFilterEx(wStart, rEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
				float fracR = TR_GetFraction(trR);
				delete trR;

				g_Trucks[t].avoidYawBias = (fracL >= fracR) ? 85.0 : -85.0;
				g_Trucks[t].avoidUntil = now + 1.4;
			}

			// Slide gently along the wall instead of penetrating it
			float dot = fwdX * wallNormal[0] + fwdY * wallNormal[1];
			float slideX = fwdX - wallNormal[0] * dot;
			float slideY = fwdY - wallNormal[1] * dot;
			nextPos[0] = g_Trucks[t].pos[0] + slideX * (desiredSpeed * 0.45) * dt;
			nextPos[1] = g_Trucks[t].pos[1] + slideY * (desiredSpeed * 0.45) * dt;
		}

		// 2. Ground-hugging vertical trace with strict 22u curb/ramp limit (never teleports onto ledges/floors!)
		float gStart[3], gEnd[3];
		gStart[0] = nextPos[0];
		gStart[1] = nextPos[1];
		gStart[2] = g_Trucks[t].pos[2] + 22.0;
		gEnd[0] = nextPos[0];
		gEnd[1] = nextPos[1];
		gEnd[2] = g_Trucks[t].pos[2] - 240.0;

		Handle trGround = TR_TraceRayFilterEx(gStart, gEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		if (TR_DidHit(trGround) && !TR_StartSolid(trGround))
		{
			float gHit[3];
			TR_GetEndPosition(gHit, trGround);
			float targetZ = gHit[2] + 24.0;
			if (targetZ - g_Trucks[t].pos[2] <= 22.0)
				nextPos[2] += (targetZ - nextPos[2]) * (12.0 * dt);
			else
			{
				// Too high to climb (wall/ledge) — hold position and steer around
				nextPos[0] = g_Trucks[t].pos[0];
				nextPos[1] = g_Trucks[t].pos[1];
			}
		}
		delete trGround;

		g_Trucks[t].pos = nextPos;
		g_Trucks[t].ang[0] = 0.0;
		g_Trucks[t].ang[1] = steerYaw;
		g_Trucks[t].ang[2] = 0.0;
		TeleportEntity(hull, g_Trucks[t].pos, g_Trucks[t].ang, NULL_VECTOR);

		// Spin all 4 wheels visually with truck speed
		g_Trucks[t].wheelSpin = (g_Trucks[t].wheelSpin + desiredSpeed * 2.2 * dt) % 360.0;
		float wAng[3];
		wAng[0] = g_Trucks[t].wheelSpin;
		wAng[1] = 0.0;
		wAng[2] = 90.0;
		for (int w = 0; w < 4; w++)
		{
			int wh = EntRefToEntIndex(g_Trucks[t].wheelRefs[w]);
			if (wh > MaxClients && IsValidEntity(wh))
				SetEntPropVector(wh, Prop_Send, "m_angRotation", wAng);
		}
	}

	// 3. Update Active Homing Rockets
	for (int r = 0; r < MAX_ROCKETS; r++)
	{
		if (!g_Rockets[r].active) continue;

		int ent = EntRefToEntIndex(g_Rockets[r].entRef);
		if (ent <= MaxClients || !IsValidEntity(ent) || now >= g_Rockets[r].expireTime)
		{
			SafeKillRef(g_Rockets[r].entRef);
			g_Rockets[r].active = false;
			continue;
		}

		if (g_Rockets[r].homing)
		{
			int tgt = g_Rockets[r].targetClient;
			if (tgt > 0 && tgt <= MaxClients && IsClientInGame(tgt) && IsPlayerAlive(tgt))
			{
				float rPos[3], rVel[3], tPos[3];
				GetEntPropVector(ent, Prop_Send, "m_vecOrigin", rPos);
				GetEntPropVector(ent, Prop_Data, "m_vecAbsVelocity", rVel);
				GetClientAbsOrigin(tgt, tPos);
				tPos[2] += 36.0;

				float desiredDir[3];
				SubtractVectors(tPos, rPos, desiredDir);
				NormalizeVector(desiredDir, desiredDir);
				ScaleVector(desiredDir, g_Rockets[r].speed);

				// Smooth homing turn rate (dodgable around buildings!)
				float turn = 4.2 * dt;
				if (turn > 1.0) turn = 1.0;
				rVel[0] += (desiredDir[0] - rVel[0]) * turn;
				rVel[1] += (desiredDir[1] - rVel[1]) * turn;
				rVel[2] += (desiredDir[2] - rVel[2]) * turn;
				NormalizeVector(rVel, rVel);
				ScaleVector(rVel, g_Rockets[r].speed);

				float rAng[3];
				GetVectorAngles(rVel, rAng);
				TeleportEntity(ent, NULL_VECTOR, rAng, rVel);
			}
		}
	}

	// 4. Update Golden Supply Drops
	for (int d = 0; d < MAX_LOOT_DROPS; d++)
	{
		if (!g_Loot[d].active) continue;

		int crate = EntRefToEntIndex(g_Loot[d].entRef);
		if (crate <= MaxClients || !IsValidEntity(crate) || now >= g_Loot[d].expireTime)
		{
			SafeKillRef(g_Loot[d].entRef);
			g_Loot[d].active = false;
			continue;
		}

		float rot[3];
		rot[0] = 0.0;
		rot[1] = (now * 110.0) % 360.0;
		rot[2] = 0.0;
		SetEntPropVector(crate, Prop_Send, "m_angRotation", rot);

		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || IsFakeClient(c) || !IsPlayerAlive(c))
				continue;

			float pPos[3];
			GetClientAbsOrigin(c, pPos);
			if (GetVectorDistance(pPos, g_Loot[d].pos) <= 72.0)
			{
				if (GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
					Forge_AddCredits(c, 35, "Collected Helicopter Supply Drop");
				if (GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
					Forge_AddXP(c, 15, "Helicopter Supply Drop");

				TF2_RegeneratePlayer(c);
				EmitSoundToClient(c, SND_PICKUP);
				PrintToChat(c, "%s Claimed a \x07FFD700Golden Supply Drop\x01 (+\x0755FF5535 Credits\x01 & full heal)!", CITY_TAG);

				SafeKillRef(g_Loot[d].entRef);
				g_Loot[d].active = false;
				break;
			}
		}
	}

	// 5. Update GTA Wanted Star HUD for wanted players (~2Hz)
	// 4. Update Wandering City Citizens at 20Hz (Source cl_interp smooths movement -> 3.3x less bandwidth & CPU!)
	if (now >= g_fNextCitizenTick)
	{
		float cdt = (g_fNextCitizenTick > 0.0) ? (now - g_fNextCitizenTick + 0.05) : 0.05;
		if (cdt > 0.12) cdt = 0.12;
		g_fNextCitizenTick = now + 0.05;
		UpdateCityCitizens(cdt, now);
	}

	if (g_hWantedHud != null)
	{
		bool flashRed = ((RoundToFloor(now * 2.5) % 2) == 0);
		for (int c = 1; c <= MaxClients; c++)
		{
			if (g_iWantedStars[c] <= 0 || now < g_fWantedHudNext[c])
				continue;
			if (!IsClientInGame(c) || IsFakeClient(c))
				continue;

			g_fWantedHudNext[c] = now + 0.45;
			char starStr[32];
			FormatStars(g_iWantedStars[c], starStr, sizeof(starStr));

			if (flashRed)
				SetHudTextParams(0.74, 0.14, 0.55, 255, 65, 65, 235, 0, 0.0, 0.0, 0.0);
			else
				SetHudTextParams(0.74, 0.14, 0.55, 80, 170, 255, 235, 0, 0.0, 0.0, 0.0);

			ShowSyncHudText(c, g_hWantedHud, "WANTED: %s", starStr);
		}
	}
}

static void DrawAircraftSearchlight(int slot)
{
	float startPos[3];
	startPos[0] = g_Aircraft[slot].pos[0];
	startPos[1] = g_Aircraft[slot].pos[1];
	startPos[2] = g_Aircraft[slot].pos[2] - 24.0;

	float endPos[3];
	int color[4];

	bool hasLockBeam = false;
	if (g_Aircraft[slot].state == AirState_Combat
		&& g_Aircraft[slot].aggroClient > 0
		&& IsClientInGame(g_Aircraft[slot].aggroClient)
		&& IsPlayerAlive(g_Aircraft[slot].aggroClient))
	{
		float tgtEye[3];
		GetClientEyePosition(g_Aircraft[slot].aggroClient, tgtEye);
		if (HasWorldLineOfSight(startPos, tgtEye))
		{
			GetClientAbsOrigin(g_Aircraft[slot].aggroClient, endPos);
			endPos[2] += 36.0;
			color = { 255, 40, 40, 200 };
			hasLockBeam = true;
		}
	}

	if (!hasLockBeam)
	{
		float sweep = GetGameTime() * 1.4 + float(slot) * 2.1;
		float sweepTarget[3];
		sweepTarget[0] = startPos[0] + Cosine(sweep) * 260.0;
		sweepTarget[1] = startPos[1] + Sine(sweep) * 260.0;
		sweepTarget[2] = startPos[2] - 1400.0;

		Handle tr = TR_TraceRayFilterEx(startPos, sweepTarget, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		TR_GetEndPosition(endPos, tr);
		delete tr;

		if (g_Aircraft[slot].kind == AirKind_Heli)
			color = { 255, 240, 170, 120 };
		else
			color = { 0, 229, 255, 145 };
	}

	float startWidth = (g_Aircraft[slot].kind == AirKind_Heli) ? 6.0 : 3.0;
	float endWidth   = (g_Aircraft[slot].kind == AirKind_Heli) ? 42.0 : 18.0;

	TE_SetupBeamPoints(startPos, endPos, g_iBeamSprite, 0, 0, 0, 0.16, startWidth, endWidth, 0, 0.0, color, 0);
	TE_SendToAll();
}

static void SpawnTempParticle(const char[] effectName, const float pos[3])
{
	int pt = CreateEntityByName("info_particle_system");
	if (pt <= MaxClients || !IsValidEntity(pt))
		return;

	DispatchKeyValue(pt, "effect_name", effectName);
	DispatchSpawn(pt);
	TeleportEntity(pt, pos, NULL_VECTOR, NULL_VECTOR);
	ActivateEntity(pt);
	AcceptEntityInput(pt, "Start");
	CreateTimer(1.5, Timer_KillTempEnt, EntIndexToEntRef(pt), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_KillTempEnt(Handle timer, int ref)
{
	int ent = EntRefToEntIndex(ref);
	if (ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	return Plugin_Stop;
}

static bool HasWorldLineOfSight(const float fromPos[3], const float toPos[3])
{
	Handle tr = TR_TraceRayFilterEx(fromPos, toPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
	bool blocked = TR_DidHit(tr);
	delete tr;
	return !blocked;
}

static float NormalizeAngleDiff(float diff)
{
	while (diff > 180.0) diff -= 360.0;
	while (diff < -180.0) diff += 360.0;
	return diff;
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}

public bool TraceFilter_SkipShooter(int entity, int contentsMask, int shooter)
{
	return (entity != shooter);
}

// =========================================================================
// 3D Airspace Voxel Grid Baker (Non-Blocking Progressive Bake on OnMapStart)
// =========================================================================

#if defined _forge_native_included
static void StartAirspaceVoxelBake()
{
	float wMin[3] = { -5400.0, -5400.0, -11300.0 };
	float wMax[3] = {  5400.0,  5400.0,  -8200.0 };
	if (HasEntProp(0, Prop_Send, "m_WorldMins") && HasEntProp(0, Prop_Send, "m_WorldMaxs"))
	{
		GetEntPropVector(0, Prop_Send, "m_WorldMins", wMin);
		GetEntPropVector(0, Prop_Send, "m_WorldMaxs", wMax);
	}

	// Anchor Z around the actual map street floor (e.g., pk_bigcity_tf streets sit around z = -11136!)
	float anchor[3];
	bool hasAnchor = false;
	if (g_bNavLoaded && GetFeatureStatus(FeatureType_Native, "ForgeNav_GetRandomPoint") == FeatureStatus_Available)
	{
		if (ForgeNav_GetRandomPoint(anchor))
			hasAnchor = true;
	}
	if (!hasAnchor)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && IsPlayerAlive(i))
			{
				GetClientAbsOrigin(i, anchor);
				hasAnchor = true;
				break;
			}
		}
	}

	if (hasAnchor)
	{
		// Keep a crisp ~10800x10800x3000 HU airspace envelope centered on actual street Z
		float cx = (wMin[0] + wMax[0]) * 0.5;
		float cy = (wMin[1] + wMax[1]) * 0.5;
		if (wMax[0] - wMin[0] > 10800.0) { wMin[0] = cx - 5400.0; wMax[0] = cx + 5400.0; }
		if (wMax[1] - wMin[1] > 10800.0) { wMin[1] = cy - 5400.0; wMax[1] = cy + 5400.0; }
		wMin[2] = anchor[2] - 128.0;
		wMax[2] = anchor[2] + 2900.0;
	}

	ForgeAir_Init(wMin, wMax);
	g_bAirGridBaked = false;
	g_iAirBakeCol = 0;
	g_iAirSolidCells = 0;
	g_fNextCitizenTick = 0.0;

	g_hAirBakeTimer = CreateTimer(0.05, Timer_BakeAirspaceSlice, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_BakeAirspaceSlice(Handle timer)
{
	if (!g_bMapAllowed || !ForgeAir_IsReady())
	{
		g_hAirBakeTimer = null;
		return Plugin_Stop;
	}

	int sx, sy, sz;
	ForgeAir_GetDims(sx, sy, sz);
	int totalCols = sx * sy;

	const int colsPerSlice = 64; // 2304 / 64 = 36 ticks (~1.8s total, zero hitch!)
	int endCol = g_iAirBakeCol + colsPerSlice;
	if (endCol > totalCols) endCol = totalCols;

	float cellPos[3];
	float hMins[3] = { -72.0, -72.0, -56.0 };
	float hMaxs[3] = {  72.0,  72.0,  56.0 };

	for (int col = g_iAirBakeCol; col < endCol; col++)
	{
		int x = col % sx;
		int y = col / sx;
		for (int z = 0; z < sz; z++)
		{
			ForgeAir_CellToWorld(x, y, z, cellPos);
			bool solid = TR_PointOutsideWorld(cellPos) || ((TR_GetPointContents(cellPos) & CONTENTS_SOLID) != 0);
			if (!solid)
			{
				// Hull overlap test catches hollow skyscraper walls & rooftops cleanly
				Handle tr = TR_TraceHullFilterEx(cellPos, cellPos, hMins, hMaxs, MASK_SOLID_BRUSHONLY, TraceFilter_WorldOnly);
				solid = TR_StartSolid(tr) || TR_DidHit(tr);
				delete tr;
			}
			if (solid)
			{
				ForgeAir_SetCell(x, y, z, 1);
				g_iAirSolidCells++;
			}
		}
	}

	g_iAirBakeCol = endCol;
	if (g_iAirBakeCol >= totalCols)
	{
		g_bAirGridBaked = true;
		g_hAirBakeTimer = null;
		LogMessage("[Living City] 3D Airspace Voxel Grid baked (%dx%dx%d, %d solid skyscraper/ground cells)", sx, sy, sz, g_iAirSolidCells);
		return Plugin_Stop;
	}
	return Plugin_Continue;
}
#endif

// =========================================================================
// Wandering City Citizens (1-Edict Animated TF2 Merc NPCs on .nav Streets)
// =========================================================================

static int CountActiveCitizens()
{
	int count = 0;
	for (int i = 0; i < MAX_CITIZENS; i++)
		if (g_Citizens[i].active) count++;
	return count;
}

static void SetCitizenAnim(int ent, const char[] animName, bool moving, bool panicking = false)
{
	SetVariantString(animName);
	AcceptEntityInput(ent, "SetDefaultAnimation");
	SetVariantString(animName);
	AcceptEntityInput(ent, "SetAnimation");

	// Use native TF2 VScript LookupPoseParameter("move_x"/"move_y") so every class model
	// (Scout, Soldier, Pyro, Demo, Engi, Medic) gets its exact move_x blend index!
	char vscript[220];
	Format(vscript, sizeof(vscript),
		"local mx=self.LookupPoseParameter(\"move_x\"); if(mx>=0) self.SetPoseParameter(mx, %s); local my=self.LookupPoseParameter(\"move_y\"); if(my>=0) self.SetPoseParameter(my, 0.0);",
		moving ? (panicking ? "1.0" : "0.65") : "0.0");
	SetVariantString(vscript);
	AcceptEntityInput(ent, "RunScriptCode");

	if (HasEntProp(ent, Prop_Send, "m_flPlaybackRate"))
	{
		SetEntPropFloat(ent, Prop_Send, "m_flPlaybackRate", moving ? (panicking ? 1.0 : 0.65) : 1.0);
	}
}

static void DestroyCitizen(int slot)
{
	if (!g_Citizens[slot].active)
		return;
	SafeKillRef(g_Citizens[slot].wepRef);
	SafeKillRef(g_Citizens[slot].entRef);
	g_Citizens[slot].active = false;
	g_Citizens[slot].wepRef = INVALID_ENT_REFERENCE;
	g_Citizens[slot].entRef = INVALID_ENT_REFERENCE;
}

static int SpawnCityCitizen(int anchorClient, bool nearCrosshair = false)
{
	if (!IsEdictHeadroomSafe(260))
		return -1;

	int slot = -1;
	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (!g_Citizens[i].active)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
		return -1;

	float spawnPos[3];
	bool found = false;

	if (nearCrosshair && anchorClient > 0 && IsClientInGame(anchorClient) && IsPlayerAlive(anchorClient))
	{
		float eyePos[3], eyeAng[3], fwd[3], probe[3];
		GetClientEyePosition(anchorClient, eyePos);
		GetClientEyeAngles(anchorClient, eyeAng);
		eyeAng[0] = 0.0;
		GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
		NormalizeVector(fwd, fwd);

		probe[0] = eyePos[0] + fwd[0] * 260.0;
		probe[1] = eyePos[1] + fwd[1] * 260.0;
		probe[2] = eyePos[2] + 64.0;

		float downEnd[3];
		downEnd = probe;
		downEnd[2] -= 400.0;
		Handle tr = TR_TraceRayFilterEx(probe, downEnd, MASK_SOLID, RayType_EndPoint, TraceFilter_SkipShooter, anchorClient);
		if (TR_DidHit(tr))
		{
			TR_GetEndPosition(spawnPos, tr);
			found = true;
		}
		delete tr;
	}

	if (!found)
	{
		found = PickCitizenSpawnPoint(anchorClient, spawnPos);
	}
	if (!found)
		return -1;

	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	int mIdx = GetRandomInt(0, sizeof(g_sCitizenModels) - 1);
	DispatchKeyValue(ent, "model", g_sCitizenModels[mIdx]);
	DispatchKeyValue(ent, "targetname", "forge_livingcity_ai");
	DispatchKeyValue(ent, "solid", "6");
	DispatchKeyValue(ent, "DefaultAnim", "Run_MELEE");
	DispatchSpawn(ent);
	ActivateEntity(ent);

	SetEntProp(ent, Prop_Send, "m_nSkin", GetRandomInt(0, 1));
	SetEntProp(ent, Prop_Data, "m_takedamage", 2);
	SetEntProp(ent, Prop_Data, "m_iHealth", 99999);
	SetEntProp(ent, Prop_Data, "m_iMaxHealth", 99999);
	SetEntProp(ent, Prop_Send, "m_CollisionGroup", 1); // COLLISION_GROUP_DEBRIS: takes bullets/melee, never blocks other citizens or players

	float ang[3];
	ang[1] = GetRandomFloat(0.0, 360.0);
	TeleportEntity(ent, spawnPos, ang, NULL_VECTOR);
	SDKHook(ent, SDKHook_OnTakeDamage, Hook_CitizenTakeDamage);

	g_Citizens[slot].active = true;
	g_Citizens[slot].entRef = EntIndexToEntRef(ent);
	g_Citizens[slot].wepRef = INVALID_ENT_REFERENCE;
	g_Citizens[slot].modelIdx = mIdx;
	g_Citizens[slot].hp = 65;

	// Bonemerge the class's stock melee weapon cleanly into their right hand!
	int wep = CreateEntityByName("prop_dynamic_override");
	if (wep > MaxClients && IsValidEntity(wep))
	{
		DispatchKeyValue(wep, "model", g_sCitizenMeleeModels[mIdx]);
		DispatchKeyValue(wep, "solid", "0");
		DispatchKeyValue(wep, "effects", "129"); // EF_BONEMERGE (1) | EF_BONEMERGE_FASTCULL (128)
		DispatchKeyValue(wep, "targetname", "forge_livingcity_ai");
		DispatchSpawn(wep);
		ActivateEntity(wep);
		TeleportEntity(wep, spawnPos, ang, NULL_VECTOR);

		SetVariantString("!activator");
		AcceptEntityInput(wep, "SetParent", ent);
		SetEntProp(wep, Prop_Send, "m_fEffects", 1 | 128);
		ChangeEdictState(wep, FindSendPropInfo("CBaseEntity", "m_fEffects"));
		g_Citizens[slot].wepRef = EntIndexToEntRef(wep);
	}
	g_Citizens[slot].pos = spawnPos;
	g_Citizens[slot].yaw = ang[1];
	g_Citizens[slot].goalPos = spawnPos;
	g_Citizens[slot].navWp = spawnPos;
	g_Citizens[slot].nextNavTime = 0.0;
	g_Citizens[slot].idleUntil = 0.0;
	g_Citizens[slot].panicUntil = 0.0;
	g_Citizens[slot].avoidYaw = 0.0;
	g_Citizens[slot].avoidUntil = 0.0;
	g_Citizens[slot].nextProbeTime = 0.0;
	g_Citizens[slot].moveDir[0] = Cosine(DegToRad(ang[1]));
	g_Citizens[slot].moveDir[1] = Sine(DegToRad(ang[1]));
	g_Citizens[slot].moveDir[2] = 0.0;
	g_Citizens[slot].groundZ = spawnPos[2];
	g_Citizens[slot].stuckTimer = 0.0;
	g_Citizens[slot].isRunningAnim = true;
	g_Citizens[slot].isIdleAnim = false;
	g_Citizens[slot].wasPanicking = false;

#if defined _forge_native_included
	if (GetFeatureStatus(FeatureType_Native, "ForgeNative_SetEntityCullable") == FeatureStatus_Available)
		ForgeNative_SetEntityCullable(ent, true);
#endif

	SetCitizenAnim(ent, "Run_MELEE", true, false);
	PickCitizenGoal(slot);
	return slot;
}

static int PickRandomAliveHuman()
{
	int cands[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsPlayerAlive(i))
			cands[count++] = i;
	}
	return (count > 0) ? cands[GetRandomInt(0, count - 1)] : 0;
}

static bool IsPointVisibleToAnyPlayer(const float pos[3])
{
	float checkPos[3];
	checkPos = pos;
	checkPos[2] += 48.0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i))
			continue;
		float eye[3];
		GetClientEyePosition(i, eye);
		if (GetVectorDistance(eye, checkPos) > 2200.0)
			continue;

		Handle tr = TR_TraceRayFilterEx(eye, checkPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
		bool hitWall = TR_DidHit(tr);
		delete tr;
		if (!hitWall)
			return true;
	}
	return false;
}

static bool IsTooCloseToOtherCitizen(const float pos[3], float minDist)
{
	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (!g_Citizens[i].active)
			continue;
		if (GetVectorDistance(pos, g_Citizens[i].pos) < minDist)
			return true;
	}
	return false;
}

static bool PickCitizenSpawnPoint(int anchorClient, float outPos[3])
{
	float basePos[3];
	bool hasAnchor = (anchorClient > 0 && IsClientInGame(anchorClient) && IsPlayerAlive(anchorClient));
	if (hasAnchor)
		GetClientAbsOrigin(anchorClient, basePos);
	else
		basePos = view_as<float>({ 0.0, 0.0, 0.0 });

	float fallbackPos[3];
	bool hasFallback = false;

#if defined _forge_native_included
	if (g_bNavLoaded && GetFeatureStatus(FeatureType_Native, "ForgeNav_GetRandomPoint") == FeatureStatus_Available)
	{
		for (int attempt = 0; attempt < 48; attempt++)
		{
			float cand[3];
			if (!ForgeNav_GetRandomPoint(cand))
				break;

			// Strictly stay on ground street level (never skyscraper rooftops!)
			if (g_bHasStreetZ && cand[2] > g_fCityStreetZ + 180.0)
				continue;

			// Add slight random sidewalk offset so citizens never stack on the exact same node
			cand[0] += GetRandomFloat(-80.0, 80.0);
			cand[1] += GetRandomFloat(-80.0, 80.0);

			if (hasAnchor)
			{
				float dist = GetVectorDistance(cand, basePos);
				if (dist < 750.0 || dist > 2800.0)
					continue;
			}

			if (IsTooCloseToOtherCitizen(cand, 260.0))
				continue;

			// Snap cleanly to street ground and verify it didn't land on a rooftop or building
			float gS[3], gE[3];
			gS = cand; gS[2] += 64.0;
			gE = cand; gE[2] -= 160.0;
			Handle trG = TR_TraceRayFilterEx(gS, gE, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
			if (TR_DidHit(trG))
				TR_GetEndPosition(cand, trG);
			delete trG;

			if (g_bHasStreetZ && cand[2] > g_fCityStreetZ + 180.0)
				continue;

			// Strictly prefer out-of-sight spawn (behind a building corner!)
			if (!IsPointVisibleToAnyPlayer(cand))
			{
				outPos = cand;
				return true;
			}
			// Fallback: prefer far away (>=1200u) and behind the player if possible
			if (hasAnchor)
			{
				float dist = GetVectorDistance(cand, basePos);
				if (!hasFallback && dist >= 1000.0)
				{
					fallbackPos = cand;
					hasFallback = true;
				}
			}
		}
	}
#endif

	if (hasFallback)
	{
		outPos = fallbackPos;
		return true;
	}
	return PickStreetPoint(anchorClient, outPos);
}

static void PickCitizenGoal(int slot)
{
#if defined _forge_native_included
	if (g_bNavLoaded && GetFeatureStatus(FeatureType_Native, "ForgeNav_GetRandomPoint") == FeatureStatus_Available)
	{
		// Pick a genuinely random street destination 500-2200 HU away so citizens spread across the whole city!
		for (int attempt = 0; attempt < 24; attempt++)
		{
			float cand[3];
			if (!ForgeNav_GetRandomPoint(cand))
				break;
			if (g_bHasStreetZ && cand[2] > g_fCityStreetZ + 180.0)
				continue;
			float dist = GetVectorDistance(cand, g_Citizens[slot].pos);
			if (dist >= 450.0 && dist <= 2200.0)
			{
				g_Citizens[slot].goalPos = cand;
				g_Citizens[slot].nextNavTime = 0.0;
				return;
			}
		}
	}
#endif
	float ang = GetRandomFloat(0.0, 6.283185);
	float dist = GetRandomFloat(500.0, 1200.0);
	g_Citizens[slot].goalPos[0] = g_Citizens[slot].pos[0] + Cosine(ang) * dist;
	g_Citizens[slot].goalPos[1] = g_Citizens[slot].pos[1] + Sine(ang) * dist;
	g_Citizens[slot].goalPos[2] = g_Citizens[slot].pos[2];
	g_Citizens[slot].nextNavTime = 0.0;
}

public bool TraceFilter_CitizenWalk(int entity, int contentsMask, int selfEnt)
{
	if (entity == selfEnt)
		return false;
	if (entity >= 1 && entity <= MaxClients)
		return false; // Ignore players so citizens don't freeze near them
	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (g_Citizens[i].active && EntRefToEntIndex(g_Citizens[i].entRef) == entity)
			return false; // Ignore other citizens so crowds never deadlock
	}
	return true;
}

static void TriggerCitizenPanicNear(const float dangerPos[3], float radius)
{
	float now = GetGameTime();
	bool playedSfx = false;

	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (!g_Citizens[i].active)
			continue;

		float dist = GetVectorDistance(dangerPos, g_Citizens[i].pos);
		if (dist > radius)
			continue;

		g_Citizens[i].panicUntil = now + GetRandomFloat(7.0, 11.0);
		g_Citizens[i].idleUntil = 0.0;
		g_Citizens[i].panicOrigin = dangerPos;
		g_Citizens[i].nextNavTime = 0.0;

		if (!playedSfx)
		{
			playedSfx = true;
			int clsIdx = g_Citizens[i].modelIdx;
			if (clsIdx < 0 || clsIdx >= sizeof(g_sCitizenHelpSfx)) clsIdx = 0;
			EmitAmbientSound(g_sCitizenHelpSfx[clsIdx],
				g_Citizens[i].pos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.38);
		}
	}
}

public Action Hook_CitizenTakeDamage(int entity, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	int slot = -1;
	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (g_Citizens[i].active && EntRefToEntIndex(g_Citizens[i].entRef) == entity)
		{
			slot = i;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Continue;

	if (damage > 0.0)
	{
		ApplyCitizenDamage(slot, attacker, damage);
	}
	damage = 0.0;
	return Plugin_Handled;
}

static void ApplyCitizenDamage(int slot, int attacker, float damage)
{
	if (!g_Citizens[slot].active)
		return;

	g_Citizens[slot].hp -= RoundToCeil(damage);
	TriggerCitizenPanicNear(g_Citizens[slot].pos, 600.0);

	if (g_Citizens[slot].hp <= 0)
	{
		float deathPos[3];
		deathPos = g_Citizens[slot].pos;
		deathPos[2] += 36.0;

		int clsIdx = g_Citizens[slot].modelIdx;
		if (clsIdx < 0 || clsIdx >= sizeof(g_sCitizenPainSfx)) clsIdx = 0;
		EmitAmbientSound(g_sCitizenPainSfx[clsIdx],
			deathPos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.42);
		SpawnTempParticle("blood_impact_red_01", deathPos);
		DestroyCitizen(slot);

		if (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker) && !IsFakeClient(attacker))
		{
			// Killing a city citizen triggers GTA Wanted Star (+1* minimum) & small loot reward!
			AddWantedHeat(attacker, 55, (g_iWantedStars[attacker] < 1) ? 1 : g_iWantedStars[attacker]);
#if defined _forge_economy_included
			if (GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
				Forge_AddCredits(attacker, 5, "City Citizen");
			if (GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
				Forge_AddXP(attacker, 3, "City Citizen");
#endif
			PrintToChat(attacker, "%s You eliminated a \x07FF5555City Citizen\x01! Wanted heat increased! (+\x0755FF555 Credits\x01)", CITY_TAG);
		}
	}
	else if (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker) && !IsFakeClient(attacker))
	{
		AddWantedHeat(attacker, 15, 0);
		if (g_hHudSync != null)
		{
			SetHudTextParams(-1.0, 0.56, 1.2, 255, 220, 100, 230, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(attacker, g_hHudSync, "City Citizen: %d / 65 HP", g_Citizens[slot].hp);
		}
	}
}

static void UpdateCityCitizens(float dt, float now)
{
	for (int i = 0; i < MAX_CITIZENS; i++)
	{
		if (!g_Citizens[i].active)
			continue;

		int ent = EntRefToEntIndex(g_Citizens[i].entRef);
		if (ent <= MaxClients || !IsValidEntity(ent))
		{
			g_Citizens[i].active = false;
			continue;
		}

		// Casual pause at street corners when not panicking
		bool panicking = (now < g_Citizens[i].panicUntil);
		if (!panicking && now < g_Citizens[i].idleUntil)
		{
			if (!g_Citizens[i].isIdleAnim)
			{
				SetCitizenAnim(ent, "Stand_MELEE", false, false);
				g_Citizens[i].isIdleAnim = true;
				g_Citizens[i].isRunningAnim = false;
			}
			continue;
		}

		if (!g_Citizens[i].isRunningAnim || g_Citizens[i].wasPanicking != panicking)
		{
			SetCitizenAnim(ent, "Run_MELEE", true, panicking);
			g_Citizens[i].isRunningAnim = true;
			g_Citizens[i].isIdleAnim = false;
			g_Citizens[i].wasPanicking = panicking;
		}

		// If panicking, pick a waypoint fleeing away from the threat
		if (panicking)
		{
			float away[3];
			SubtractVectors(g_Citizens[i].pos, g_Citizens[i].panicOrigin, away);
			away[2] = 0.0;
			if (GetVectorLength(away) < 10.0)
				away[0] = 1.0;
			NormalizeVector(away, away);
			g_Citizens[i].goalPos[0] = g_Citizens[i].pos[0] + away[0] * 700.0;
			g_Citizens[i].goalPos[1] = g_Citizens[i].pos[1] + away[1] * 700.0;
			g_Citizens[i].goalPos[2] = g_Citizens[i].pos[2];
		}

		// Route along C++ .nav A* street mesh every 0.75s
		if (now >= g_Citizens[i].nextNavTime)
		{
			g_Citizens[i].nextNavTime = now + 0.75;
#if defined _forge_native_included
			if (g_bNavLoaded && GetFeatureStatus(FeatureType_Native, "ForgeNav_GetNextWaypoint") == FeatureStatus_Available)
			{
				if (!ForgeNav_GetNextWaypoint(g_Citizens[i].pos, g_Citizens[i].goalPos, g_Citizens[i].navWp))
					g_Citizens[i].navWp = g_Citizens[i].goalPos;
			}
			else
#endif
			{
				g_Citizens[i].navWp = g_Citizens[i].goalPos;
			}
		}

		float toWp[3];
		SubtractVectors(g_Citizens[i].navWp, g_Citizens[i].pos, toWp);
		toWp[2] = 0.0;
		float distWp = GetVectorLength(toWp);

		float distGoal = GetVectorDistance(g_Citizens[i].pos, g_Citizens[i].goalPos);
		if (!panicking && distGoal < 110.0)
		{
			g_Citizens[i].idleUntil = now + GetRandomFloat(1.5, 4.0);
			PickCitizenGoal(i);
			continue;
		}

		// Prevent portal-edge deadlock: if we reached the shared .nav portal midpoint (<48u),
		// steer directly toward goalPos so the citizen crosses into the next .nav area!
		if (distWp < 48.0)
		{
			SubtractVectors(g_Citizens[i].goalPos, g_Citizens[i].pos, toWp);
			toWp[2] = 0.0;
			distWp = GetVectorLength(toWp);
			if (distWp < 16.0)
			{
				PickCitizenGoal(i);
				continue;
			}
		}

		if (distWp > 4.0)
		{
			NormalizeVector(toWp, toWp);
			int clsIdx = g_Citizens[i].modelIdx;
			if (clsIdx < 0 || clsIdx >= sizeof(g_fCitizenRunSpeed)) clsIdx = 0;
			// Exact TF2 class running speed when panicking (Scout 400, Soldier 240, Pyro/Engi 300, Demo 280, Medic 320),
			// and 55% casual stroll speed when calm so footsteps match animation playback!
			float speed = panicking ? g_fCitizenRunSpeed[clsIdx] : (g_fCitizenRunSpeed[clsIdx] * 0.55);

			// Run obstacle whisker & ground snap rays at ~6.6Hz (0.15s) instead of 66.67Hz!
			if (now >= g_Citizens[i].nextProbeTime)
			{
				g_Citizens[i].nextProbeTime = now + 0.15;

				float moveDir[3];
				moveDir = toWp;
				if (now < g_Citizens[i].avoidUntil)
				{
					float rad = DegToRad(g_Citizens[i].avoidYaw);
					moveDir[0] = Cosine(rad);
					moveDir[1] = Sine(rad);
					moveDir[2] = 0.0;
				}

				// Chest-height raytrace (z+38) against world + static map props (cars/benches/walls)
				float rayStart[3], probeEnd[3];
				rayStart[0] = g_Citizens[i].pos[0];
				rayStart[1] = g_Citizens[i].pos[1];
				rayStart[2] = g_Citizens[i].pos[2] + 38.0;
				probeEnd[0] = rayStart[0] + moveDir[0] * 64.0;
				probeEnd[1] = rayStart[1] + moveDir[1] * 64.0;
				probeEnd[2] = rayStart[2];

				Handle trAhead = TR_TraceRayFilterEx(rayStart, probeEnd, MASK_SOLID, RayType_EndPoint, TraceFilter_CitizenWalk, ent);
				bool blocked = TR_DidHit(trAhead);
				delete trAhead;

				if (blocked)
				{
					float baseYaw = RadToDeg(ArcTangent2(toWp[1], toWp[0]));
					static const float kWhiskers[6] = { 50.0, -50.0, 95.0, -95.0, 145.0, -145.0 };
					bool foundClear = false;
					for (int w = 0; w < 6; w++)
					{
						float candYaw = baseYaw + kWhiskers[w];
						float r = DegToRad(candYaw);
						float wEnd[3];
						wEnd[0] = rayStart[0] + Cosine(r) * 76.0;
						wEnd[1] = rayStart[1] + Sine(r) * 76.0;
						wEnd[2] = rayStart[2];

						Handle trW = TR_TraceRayFilterEx(rayStart, wEnd, MASK_SOLID, RayType_EndPoint, TraceFilter_CitizenWalk, ent);
						bool wHit = TR_DidHit(trW);
						delete trW;
						if (!wHit)
						{
							g_Citizens[i].avoidYaw = candYaw;
							g_Citizens[i].avoidUntil = now + 1.0;
							moveDir[0] = Cosine(r);
							moveDir[1] = Sine(r);
							foundClear = true;
							break;
						}
					}

					if (!foundClear)
					{
						// Never freeze forever: flip 180 deg and pick a fresh street goal
						float flipYaw = baseYaw + 180.0;
						float fr = DegToRad(flipYaw);
						moveDir[0] = Cosine(fr);
						moveDir[1] = Sine(fr);
						g_Citizens[i].avoidYaw = flipYaw;
						g_Citizens[i].avoidUntil = now + 1.0;
						PickCitizenGoal(i);
					}
				}

				g_Citizens[i].stuckTimer = 0.0;
				g_Citizens[i].moveDir = moveDir;

				// Ground snap with 24 HU max step-up cap (throttled to 6.6Hz)
				float gStart[3], gEnd[3];
				gStart[0] = g_Citizens[i].pos[0] + moveDir[0] * 24.0;
				gStart[1] = g_Citizens[i].pos[1] + moveDir[1] * 24.0;
				gStart[2] = g_Citizens[i].pos[2] + 24.0;
				gEnd[0] = gStart[0];
				gEnd[1] = gStart[1];
				gEnd[2] = g_Citizens[i].pos[2] - 72.0;
				Handle trG = TR_TraceRayFilterEx(gStart, gEnd, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
				if (TR_DidHit(trG))
				{
					float hit[3];
					TR_GetEndPosition(hit, trG);
					if (hit[2] <= g_Citizens[i].pos[2] + 24.0)
						g_Citizens[i].groundZ = hit[2];
				}
				delete trG;
			}

			if (g_Citizens[i].moveDir[0] == 0.0 && g_Citizens[i].moveDir[1] == 0.0)
				continue;

			float nextPos[3];
			nextPos[0] = g_Citizens[i].pos[0] + g_Citizens[i].moveDir[0] * speed * dt;
			nextPos[1] = g_Citizens[i].pos[1] + g_Citizens[i].moveDir[1] * speed * dt;
			nextPos[2] = g_Citizens[i].pos[2] + (g_Citizens[i].groundZ - g_Citizens[i].pos[2]) * (10.0 * dt);

			float desiredYaw = RadToDeg(ArcTangent2(g_Citizens[i].moveDir[1], g_Citizens[i].moveDir[0]));
			float diff = NormalizeAngleDiff(desiredYaw - g_Citizens[i].yaw);
			float maxTurn = (panicking ? 380.0 : 210.0) * dt;
			if (diff > maxTurn) diff = maxTurn;
			if (diff < -maxTurn) diff = -maxTurn;
			g_Citizens[i].yaw += diff;

			g_Citizens[i].pos = nextPos;
			float ang[3];
			ang[1] = g_Citizens[i].yaw;
			TeleportEntity(ent, g_Citizens[i].pos, ang, NULL_VECTOR);
		}
	}
}
