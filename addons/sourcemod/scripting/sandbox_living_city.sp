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

#define PLUGIN_VERSION "1.0.0"
#define CITY_TAG "\x0700E5FF[Living City]\x01"

// 100% stock TF2 models (Zero-FastDL, verified across Sandbox plugins)
#define MDL_HELI_BODY   "models/props_2fort/miningcrate002.mdl"
#define MDL_TAIL_BOOM   "models/props_hydro/2pipe_straight_128.mdl"
#define MDL_ROTOR_BLADE "models/props_mining/ceiling_pipe_128.mdl"
#define MDL_ROTOR_HUB   "models/props_2fort/oildrum.mdl"
#define MDL_DRONE_BODY  "models/items/ammopack_large.mdl"
#define MDL_SUPPLY_DROP "models/items/ammopack_large.mdl"

#define SPRITE_BEAM     "materials/sprites/laserbeam.vmt"

#define SND_EXPLODE     "weapons/explode1.wav"
#define SND_LOCKON      "weapons/sentry_spot.wav"
#define SND_FIRE        "weapons/rocket_shoot.wav"
#define SND_SPAWN       "buttons/button14.wav"
#define SND_PICKUP      "items/spawn_item.wav"

#define MAX_AIRCRAFT    6
#define MAX_LOOT_DROPS  8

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
	float nextSmokeTime;
	float crashEndTime;

	int hp;
	int maxHp;
	int aggroClient;
	float aggroUntil;
	int lastAttacker;
}

enum struct CityLootDrop
{
	bool active;
	int entRef;
	float pos[3];
	float expireTime;
}

CityAircraft g_Aircraft[MAX_AIRCRAFT];
CityLootDrop g_Loot[MAX_LOOT_DROPS];

ConVar g_cvEnabled;
ConVar g_cvAutoPatrol;
ConVar g_cvMaxHelis;
ConVar g_cvMaxDrones;
ConVar g_cvHeliHp;
ConVar g_cvDroneHp;

Handle g_hHudSync = null;
Handle g_hDirectorTimer = null;
int g_iBeamSprite = -1;
bool g_bMapAllowed = false;

public Plugin myinfo =
{
	name        = "The Forge - Living City AI Aircraft",
	author      = "The Forge",
	description = "Autonomous spinning-rotor Patrol Helicopters and Recon Drones patrolling Sandbox skies",
	version     = PLUGIN_VERSION,
	url         = ""
};

public void OnPluginStart()
{
	g_cvEnabled    = CreateConVar("sm_livingcity_enabled", "1", "Enable Living City AI aircraft in Sandbox (0/1)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvAutoPatrol = CreateConVar("sm_livingcity_auto", "1", "Automatically maintain patrol helicopters & drones when players are online (0/1)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvMaxHelis   = CreateConVar("sm_livingcity_helis", "1", "Target auto-patrol helicopter count (0-2)", FCVAR_NONE, true, 0.0, true, 2.0);
	g_cvMaxDrones  = CreateConVar("sm_livingcity_drones", "2", "Target auto-patrol recon drone count (0-4)", FCVAR_NONE, true, 0.0, true, 4.0);
	g_cvHeliHp     = CreateConVar("sm_livingcity_heli_hp", "600", "Patrol Helicopter health", FCVAR_NONE, true, 100.0, true, 5000.0);
	g_cvDroneHp    = CreateConVar("sm_livingcity_drone_hp", "200", "Recon Drone health", FCVAR_NONE, true, 50.0, true, 2000.0);

	RegConsoleCmd("sm_city", Command_LivingCity, "Living City AI Aircraft menu & controls (!city [heli|drone|raid|clear|on|off])");
	RegConsoleCmd("sm_livingcity", Command_LivingCity, "Living City AI Aircraft menu & controls");

	g_hHudSync = CreateHudSynchronizer();
}

public void OnMapStart()
{
	PrecacheModel(MDL_HELI_BODY, true);
	PrecacheModel(MDL_TAIL_BOOM, true);
	PrecacheModel(MDL_ROTOR_BLADE, true);
	PrecacheModel(MDL_ROTOR_HUB, true);
	PrecacheModel(MDL_DRONE_BODY, true);
	PrecacheModel(MDL_SUPPLY_DROP, true);

	g_iBeamSprite = PrecacheModel(SPRITE_BEAM, true);

	PrecacheSound(SND_EXPLODE, true);
	PrecacheSound(SND_LOCKON, true);
	PrecacheSound(SND_FIRE, true);
	PrecacheSound(SND_SPAWN, true);
	PrecacheSound(SND_PICKUP, true);

	ClearAllAircraft();
	ClearAllLoot();

	g_bMapAllowed = IsSandboxAllowed();

	if (g_hDirectorTimer != null)
	{
		delete g_hDirectorTimer;
		g_hDirectorTimer = null;
	}
	g_hDirectorTimer = CreateTimer(8.0, Timer_CityDirector, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_hDirectorTimer = null;
	ClearAllAircraft();
	ClearAllLoot();
}

public void OnPluginEnd()
{
	ClearAllAircraft();
	ClearAllLoot();
}

public void OnClientDisconnect(int client)
{
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active)
			continue;
		if (g_Aircraft[i].aggroClient == client)
			g_Aircraft[i].aggroClient = 0;
		if (g_Aircraft[i].lastAttacker == client)
			g_Aircraft[i].lastAttacker = 0;
	}
}

// =========================================================================
// Mode & Permission Helpers
// =========================================================================

static bool IsSandboxAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		if (mode[0] != '\0')
			return StrEqual(mode, "sandbox", false);
	}

	char map[64];
	GetCurrentMap(map, sizeof(map));
	return (StrContains(map, "gm_", false) == 0
		|| StrContains(map, "sb_", false) == 0
		|| StrContains(map, "sandbox", false) != -1
		|| StrContains(map, "bigcity", false) != -1);
}

static bool CanClientControlCity(int client)
{
	if (client <= 0)
		return true;
	if (CheckCommandAccess(client, "sm_city_admin", ADMFLAG_GENERIC, true))
		return true;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available && Core_IsLowPopActive())
		return true;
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

// =========================================================================
// Commands & Menu
// =========================================================================

public Action Command_LivingCity(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	g_bMapAllowed = IsSandboxAllowed();
	if (!g_bMapAllowed)
	{
		PrintToChat(client, "%s Living City aircraft are only active in Sandbox mode.", CITY_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char sub[32];
		GetCmdArg(1, sub, sizeof(sub));

		if (!CanClientControlCity(client))
		{
			PrintToChat(client, "%s Only admins (or anyone during Low-Pop) can manually spawn/clear Living City aircraft.", CITY_TAG);
			return Plugin_Handled;
		}

		if (StrEqual(sub, "heli", false) || StrEqual(sub, "helicopter", false))
		{
			int slot = SpawnAircraft(AirKind_Heli, client);
			if (slot != -1)
				PrintToChat(client, "%s Spawned a \x07FFD700Patrol Helicopter\x01 overhead! Shoot it down for Credits & Loot.", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn helicopter right now (max aircraft reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "drone", false))
		{
			int slot = SpawnAircraft(AirKind_Drone, client);
			if (slot != -1)
				PrintToChat(client, "%s Spawned a \x0700E5FFRecon Drone\x01 overhead!", CITY_TAG);
			else
				PrintToChat(client, "%s Cannot spawn drone right now (max aircraft reached or low edict headroom).", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "raid", false))
		{
			int spawned = 0;
			if (SpawnAircraft(AirKind_Heli, client) != -1) spawned++;
			if (SpawnAircraft(AirKind_Drone, client) != -1) spawned++;
			if (SpawnAircraft(AirKind_Drone, client) != -1) spawned++;
			if (spawned > 0)
				PrintToChatAll("%s \x07FF5555AIR RAID!\x01 %d autonomous aircraft just entered the airspace!", CITY_TAG, spawned);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "clear", false) || StrEqual(sub, "stop", false))
		{
			ClearAllAircraft();
			PrintToChat(client, "%s Cleared all active Living City aircraft.", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "on", false))
		{
			g_cvAutoPatrol.SetBool(true);
			PrintToChat(client, "%s Auto-Patrol \x0755FF55ENABLED\x01.", CITY_TAG);
			return Plugin_Handled;
		}
		if (StrEqual(sub, "off", false))
		{
			g_cvAutoPatrol.SetBool(false);
			PrintToChat(client, "%s Auto-Patrol \x07FF5555DISABLED\x01.", CITY_TAG);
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

	Menu menu = new Menu(Handler_CityMenu);
	menu.SetTitle("Living City — AI Airspace\nActive: %d Patrol Heli(s) | %d Recon Drone(s)\nAuto-Patrol: %s\n ",
		helis, drones, g_cvAutoPatrol.BoolValue ? "ON" : "OFF");

	bool canCtrl = CanClientControlCity(client);
	menu.AddItem("heli", "Spawn Patrol Helicopter (600 HP — +75 cr & Loot)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("drone", "Spawn Recon Drone (200 HP — +25 cr)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("raid", "Trigger Air Raid (1 Heli + 2 Drones)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("toggle", g_cvAutoPatrol.BoolValue ? "Auto-Patrol: [ON] (Click to Disable)" : "Auto-Patrol: [OFF] (Click to Enable)", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("clear", "Clear All Active Aircraft", canCtrl ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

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

	if (StrEqual(info, "heli"))
		FakeClientCommand(client, "sm_city heli");
	else if (StrEqual(info, "drone"))
		FakeClientCommand(client, "sm_city drone");
	else if (StrEqual(info, "raid"))
		FakeClientCommand(client, "sm_city raid");
	else if (StrEqual(info, "toggle"))
	{
		g_cvAutoPatrol.SetBool(!g_cvAutoPatrol.BoolValue);
		PrintToChat(client, "%s Auto-Patrol is now %s\x01.", CITY_TAG, g_cvAutoPatrol.BoolValue ? "\x0755FF55ON" : "\x07FF5555OFF");
	}
	else if (StrEqual(info, "clear"))
		FakeClientCommand(client, "sm_city clear");

	OpenCityMenu(client);
	return 0;
}

// =========================================================================
// Auto-Director Timer
// =========================================================================

public Action Timer_CityDirector(Handle timer)
{
	g_bMapAllowed = IsSandboxAllowed();
	if (!g_bMapAllowed)
	{
		ClearAllAircraft();
		return Plugin_Continue;
	}

	int humans = CountHumanPlayers();
	if (humans <= 0)
	{
		// Keep idle server at zero aircraft overhead
		ClearAllAircraft();
		return Plugin_Continue;
	}

	if (!g_cvAutoPatrol.BoolValue)
		return Plugin_Continue;

	if (!IsEdictHeadroomSafe(300))
		return Plugin_Continue;

	int targetHelis = g_cvMaxHelis.IntValue;
	int targetDrones = g_cvMaxDrones.IntValue;

	if (CountActiveByKind(AirKind_Heli) < targetHelis)
		SpawnAircraft(AirKind_Heli, 0);
	else if (CountActiveByKind(AirKind_Drone) < targetDrones)
		SpawnAircraft(AirKind_Drone, 0);

	return Plugin_Continue;
}

// =========================================================================
// Aircraft Spawning & Assembly (100% Stock TF2 Models, True Spinning Rotors)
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
	{
		basePos[0] = 0.0;
		basePos[1] = 0.0;
		basePos[2] = 0.0;
	}

	for (int attempt = 0; attempt < 8; attempt++)
	{
		float angle = GetRandomFloat(0.0, 6.283185);
		float dist = GetRandomFloat(350.0, 1400.0);
		float cand[3];
		cand[0] = basePos[0] + Cosine(angle) * dist;
		cand[1] = basePos[1] + Sine(angle) * dist;
		cand[2] = basePos[2] + 128.0;

		// Trace upward to find sky ceiling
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

		// Trace downward from near ceiling to find rooftop / street level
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
		if (desiredZ > ceilZ)
			desiredZ = ceilZ;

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

static int SpawnAircraft(AircraftKind kind, int anchorClient)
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
	DispatchKeyValue(hull, "solid", "6");
	DispatchKeyValueFloat(hull, "modelscale", (kind == AirKind_Heli) ? 1.0 : 1.0);
	DispatchSpawn(hull);

	float startAng[3];
	startAng[0] = 0.0;
	startAng[1] = GetRandomFloat(0.0, 360.0);
	startAng[2] = 0.0;

	TeleportEntity(hull, spawnPos, startAng, NULL_VECTOR);

	// Make shootable (prop_dynamic_override defaults to DAMAGE_NO)
	SetEntProp(hull, Prop_Data, "m_takedamage", 2);
	SetEntProp(hull, Prop_Data, "m_iHealth", 99999);

	if (kind == AirKind_Heli)
		SetEntityRenderColor(hull, 75, 95, 115, 255); // Gunmetal steel fuselage
	else
		SetEntityRenderColor(hull, 40, 200, 255, 255); // Cyan recon drone

	SDKHook(hull, SDKHook_OnTakeDamage, OnAircraftTakeDamage);

	// Initialize slot
	g_Aircraft[slot].active = true;
	g_Aircraft[slot].kind = kind;
	g_Aircraft[slot].state = AirState_Patrol;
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
	g_Aircraft[slot].nextFireTime = 0.0;
	g_Aircraft[slot].nextSmokeTime = 0.0;
	g_Aircraft[slot].crashEndTime = 0.0;
	g_Aircraft[slot].aggroClient = 0;
	g_Aircraft[slot].aggroUntil = 0.0;
	g_Aircraft[slot].lastAttacker = 0;

	if (kind == AirKind_Heli)
	{
		g_Aircraft[slot].maxHp = g_cvHeliHp.IntValue;
		g_Aircraft[slot].hp = g_Aircraft[slot].maxHp;

		// Tail boom extending backward (-X)
		int tail = CreateChildProp(hull, MDL_TAIL_BOOM, view_as<float>({ -96.0, 0.0, 12.0 }), view_as<float>({ 90.0, 0.0, 0.0 }), 1.0, 65, 80, 95);
		if (tail != -1)
			g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(tail);

		// Main rotor hub (rotates around Z every tick, carrying crossed blades!)
		int hub = CreateChildProp(hull, MDL_ROTOR_HUB, view_as<float>({ 0.0, 0.0, 56.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.35, 40, 45, 50);
		if (hub != -1)
		{
			g_Aircraft[slot].rotorHubRef = EntIndexToEntRef(hub);
			int b1 = CreateChildProp(hub, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 8.0 }), view_as<float>({ 0.0, 0.0, 90.0 }), 1.45, 220, 220, 225);
			int b2 = CreateChildProp(hub, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 8.0 }), view_as<float>({ 0.0, 90.0, 90.0 }), 1.45, 220, 220, 225);
			if (b1 != -1) g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(b1);
			if (b2 != -1) g_Aircraft[slot].extraRefs[g_Aircraft[slot].extraCount++] = EntIndexToEntRef(b2);
		}

		// Spinning tail rotor at rear of boom
		int tailRotor = CreateChildProp(hull, MDL_ROTOR_BLADE, view_as<float>({ -152.0, 12.0, 16.0 }), view_as<float>({ 0.0, 0.0, 0.0 }), 0.42, 235, 200, 50);
		if (tailRotor != -1)
			g_Aircraft[slot].tailRotorRef = EntIndexToEntRef(tailRotor);
	}
	else
	{
		g_Aircraft[slot].maxHp = g_cvDroneHp.IntValue;
		g_Aircraft[slot].hp = g_Aircraft[slot].maxHp;

		// Top spinning drone rotor
		int hub = CreateChildProp(hull, MDL_ROTOR_BLADE, view_as<float>({ 0.0, 0.0, 28.0 }), view_as<float>({ 0.0, 0.0, 90.0 }), 0.45, 220, 245, 255);
		if (hub != -1)
			g_Aircraft[slot].rotorHubRef = EntIndexToEntRef(hub);
	}

	PickNextWaypoint(slot);
	EmitAmbientSound(SND_SPAWN, spawnPos, hull, SNDLEVEL_NORMAL);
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

static void ClearAllAircraft()
{
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (g_Aircraft[i].active)
			DestroyAircraft(i);
	}
}

// =========================================================================
// Damage, Aggro, Combat & Crash Sequence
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
	if (slot == -1)
		return Plugin_Continue;

	if (g_Aircraft[slot].state == AirState_Crashing)
		return Plugin_Handled;

	int dmg = RoundToCeil(damage);
	if (dmg < 1) dmg = 1;

	g_Aircraft[slot].hp -= dmg;
	if (g_Aircraft[slot].hp < 0)
		g_Aircraft[slot].hp = 0;

	if (attacker >= 1 && attacker <= MaxClients && IsClientInGame(attacker))
	{
		g_Aircraft[slot].lastAttacker = attacker;
		g_Aircraft[slot].aggroClient = attacker;
		g_Aircraft[slot].aggroUntil = GetGameTime() + 12.0;

		if (g_Aircraft[slot].state == AirState_Patrol)
		{
			g_Aircraft[slot].state = AirState_Combat;
			EmitAmbientSound(SND_LOCKON, g_Aircraft[slot].pos, victim, SNDLEVEL_GUNFIRE);
		}

		if (g_hHudSync != null)
		{
			char label[32];
			strcopy(label, sizeof(label), (g_Aircraft[slot].kind == AirKind_Heli) ? "PATROL HELICOPTER" : "RECON DRONE");
			SetHudTextParams(-1.0, 0.28, 1.5, 255, 90, 90, 230, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(attacker, g_hHudSync, "%s | HP: %d / %d", label, g_Aircraft[slot].hp, g_Aircraft[slot].maxHp);
		}
	}

	// Flash hull bright red briefly on hit
	SetEntityRenderColor(victim, 255, 80, 80, 255);
	CreateTimer(0.12, Timer_RestoreHullColor, g_Aircraft[slot].hullRef, TIMER_FLAG_NO_MAPCHANGE);

	if (g_Aircraft[slot].hp <= 0)
	{
		StartCrashSequence(slot);
	}

	// Keep engine entity alive until our crash sequence explodes it
	SetEntProp(victim, Prop_Data, "m_iHealth", 99999);
	return Plugin_Handled;
}

public Action Timer_RestoreHullColor(Handle timer, int hullRef)
{
	int hull = EntRefToEntIndex(hullRef);
	if (hull <= MaxClients || !IsValidEntity(hull))
		return Plugin_Stop;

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
		EmitAmbientSound(SND_EXPLODE, g_Aircraft[slot].pos, hull, SNDLEVEL_GUNFIRE);
	}

	int killer = g_Aircraft[slot].lastAttacker;
	bool isHeli = (g_Aircraft[slot].kind == AirKind_Heli);

	if (killer >= 1 && killer <= MaxClients && IsClientInGame(killer))
	{
		int credits = isHeli ? 75 : 25;
		int xp = isHeli ? 40 : 15;

		if (GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
			Forge_AddCredits(killer, credits, isHeli ? "Shot down Patrol Helicopter" : "Shot down Recon Drone");
		if (GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
			Forge_AddXP(killer, xp, isHeli ? "Patrol Helicopter Takedown" : "Recon Drone Takedown");

		PrintToChatAll("%s \x07FFD700%N\x01 shot down a \x07FF5555%s\x01! (+\x0755FF55%d Credits\x01, +\x0700E5FF%d XP\x01)",
			CITY_TAG, killer, isHeli ? "Patrol Helicopter" : "Recon Drone", credits, xp);
	}
}

static void FinishCrashExplosion(int slot)
{
	float boomPos[3];
	boomPos = g_Aircraft[slot].pos;
	bool isHeli = (g_Aircraft[slot].kind == AirKind_Heli);

	SpawnTempParticle("ExplosionCore_MidAir", boomPos);
	EmitAmbientSound(SND_EXPLODE, boomPos, SOUND_FROM_WORLD, SNDLEVEL_GUNFIRE);

	// Harmless visual/concussive explosion
	int exp = CreateEntityByName("env_explosion");
	if (exp > MaxClients && IsValidEntity(exp))
	{
		DispatchKeyValue(exp, "iMagnitude", "0");
		DispatchKeyValue(exp, "iRadiusOverride", "220");
		DispatchKeyValue(exp, "spawnflags", "1"); // No damage
		DispatchSpawn(exp);
		TeleportEntity(exp, boomPos, NULL_VECTOR, NULL_VECTOR);
		AcceptEntityInput(exp, "Explode");
		AcceptEntityInput(exp, "Kill");
	}

	DestroyAircraft(slot);

	if (isHeli)
		SpawnLootDrop(boomPos);
}

static void FireWarningRocket(int slot, int target)
{
	if (!IsClientInGame(target) || !IsPlayerAlive(target))
		return;
	if (!IsEdictHeadroomSafe(180))
		return;

	float tgtPos[3];
	GetClientAbsOrigin(target, tgtPos);
	tgtPos[2] += 36.0;

	float startPos[3];
	startPos[0] = g_Aircraft[slot].pos[0];
	startPos[1] = g_Aircraft[slot].pos[1];
	startPos[2] = g_Aircraft[slot].pos[2] - 42.0;

	float dir[3];
	SubtractVectors(tgtPos, startPos, dir);
	NormalizeVector(dir, dir);

	float rocketAng[3];
	GetVectorAngles(dir, rocketAng);

	float rocketVel[3];
	ScaleVector(dir, 820.0);
	rocketVel = dir;

	int rocket = CreateEntityByName("tf_projectile_rocket");
	if (rocket <= MaxClients || !IsValidEntity(rocket))
		return;

	SetEntProp(rocket, Prop_Send, "m_iTeamNum", 0);
	SetEntPropEnt(rocket, Prop_Send, "m_hOwnerEntity", 0);
	SetEntPropFloat(rocket, Prop_Send, "m_flModelScale", 1.0);
	DispatchSpawn(rocket);
	TeleportEntity(rocket, startPos, rocketAng, rocketVel);

	int hull = EntRefToEntIndex(g_Aircraft[slot].hullRef);
	EmitAmbientSound(SND_FIRE, startPos, (hull > MaxClients) ? hull : SOUND_FROM_WORLD, SNDLEVEL_GUNFIRE);
}

// =========================================================================
// Supply Drop Loot Crate (Dropped by Downed Patrol Helicopters)
// =========================================================================

static void SpawnLootDrop(const float crashPos[3])
{
	if (!IsEdictHeadroomSafe(200))
		return;

	int idx = -1;
	for (int i = 0; i < MAX_LOOT_DROPS; i++)
	{
		if (!g_Loot[i].active)
		{
			idx = i;
			break;
		}
	}
	if (idx == -1)
		return;

	// Trace down to place supply drop cleanly on the ground
	float endPos[3];
	endPos[0] = crashPos[0];
	endPos[1] = crashPos[1];
	endPos[2] = crashPos[2] - 1600.0;

	float dropPos[3];
	dropPos = crashPos;
	Handle tr = TR_TraceRayFilterEx(crashPos, endPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
	if (TR_DidHit(tr))
	{
		TR_GetEndPosition(dropPos, tr);
		dropPos[2] += 18.0;
	}
	delete tr;

	int crate = CreateEntityByName("prop_dynamic_override");
	if (crate <= MaxClients || !IsValidEntity(crate))
		return;

	DispatchKeyValue(crate, "model", MDL_SUPPLY_DROP);
	DispatchKeyValue(crate, "solid", "0");
	DispatchKeyValueFloat(crate, "modelscale", 1.35);
	DispatchSpawn(crate);
	SetEntityRenderColor(crate, 255, 215, 0, 255); // Golden supply drop
	TeleportEntity(crate, dropPos, NULL_VECTOR, NULL_VECTOR);

	g_Loot[idx].active = true;
	g_Loot[idx].entRef = EntIndexToEntRef(crate);
	g_Loot[idx].pos = dropPos;
	g_Loot[idx].expireTime = GetGameTime() + 45.0;

	PrintToChatAll("%s A \x07FFD700Golden Supply Drop\x01 landed at the crash site! Grab it for \x0755FF55+35 Credits\x01 & full heal!", CITY_TAG);
}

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
// Flight Controller (66.67Hz Kinematic Spline Flight + Spinning Rotors)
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

	// 1. Update active aircraft
	for (int i = 0; i < MAX_AIRCRAFT; i++)
	{
		if (!g_Aircraft[i].active)
			continue;

		int hull = EntRefToEntIndex(g_Aircraft[i].hullRef);
		if (hull <= MaxClients || !IsValidEntity(hull))
		{
			DestroyAircraft(i);
			continue;
		}

		// Spin rotors smoothly every tick
		g_Aircraft[i].rotorSpin = (g_Aircraft[i].rotorSpin + ((g_Aircraft[i].kind == AirKind_Heli) ? 920.0 : 1260.0) * dt) % 360.0;
		g_Aircraft[i].tailSpin  = (g_Aircraft[i].tailSpin + 1450.0 * dt) % 360.0;

		int hub = EntRefToEntIndex(g_Aircraft[i].rotorHubRef);
		if (hub > MaxClients && IsValidEntity(hub))
		{
			float rAng[3];
			rAng[0] = 0.0;
			rAng[1] = g_Aircraft[i].rotorSpin;
			rAng[2] = (g_Aircraft[i].kind == AirKind_Heli) ? 0.0 : 90.0;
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

		// Crash dive physics
		if (g_Aircraft[i].state == AirState_Crashing)
		{
			g_Aircraft[i].vel[2] -= 420.0 * dt;
			float nextPos[3];
			nextPos[0] = g_Aircraft[i].pos[0] + g_Aircraft[i].vel[0] * dt;
			nextPos[1] = g_Aircraft[i].pos[1] + g_Aircraft[i].vel[1] * dt;
			nextPos[2] = g_Aircraft[i].pos[2] + g_Aircraft[i].vel[2] * dt;

			Handle tr = TR_TraceRayFilterEx(g_Aircraft[i].pos, nextPos, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
			bool hitGround = TR_DidHit(tr);
			if (hitGround)
				TR_GetEndPosition(nextPos, tr);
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

		// Check aggro expiration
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
				// Orbit above aggro target
				float tPos[3];
				GetClientAbsOrigin(tgt, tPos);
				float orbitAngle = now * ((g_Aircraft[i].kind == AirKind_Heli) ? 0.55 : 1.05) + float(i) * 1.5;
				float orbitRad = (g_Aircraft[i].kind == AirKind_Heli) ? 480.0 : 280.0;
				g_Aircraft[i].targetPos[0] = tPos[0] + Cosine(orbitAngle) * orbitRad;
				g_Aircraft[i].targetPos[1] = tPos[1] + Sine(orbitAngle) * orbitRad;
				g_Aircraft[i].targetPos[2] = tPos[2] + ((g_Aircraft[i].kind == AirKind_Heli) ? 460.0 : 260.0);

				// Fire occasional warning rocket from Patrol Helicopter
				if (g_Aircraft[i].kind == AirKind_Heli && now >= g_Aircraft[i].nextFireTime)
				{
					g_Aircraft[i].nextFireTime = now + 3.2;
					FireWarningRocket(i, tgt);
				}
			}
		}

		// Steer smoothly toward targetPos
		float toTarget[3];
		SubtractVectors(g_Aircraft[i].targetPos, g_Aircraft[i].pos, toTarget);
		float dist = GetVectorLength(toTarget);

		if (g_Aircraft[i].state == AirState_Patrol && (dist < 140.0 || now >= g_Aircraft[i].nextWaypointTime))
		{
			PickNextWaypoint(i);
			SubtractVectors(g_Aircraft[i].targetPos, g_Aircraft[i].pos, toTarget);
			dist = GetVectorLength(toTarget);
		}

		float maxSpeed = (g_Aircraft[i].kind == AirKind_Heli) ? 260.0 : 340.0;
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

		// Forward obstacle avoidance (avoid clipping into BigCity skyscrapers)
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

		// Smooth velocity lerp
		float steerSmooth = (g_Aircraft[i].kind == AirKind_Heli) ? 1.8 : 3.2;
		float alpha = steerSmooth * dt;
		if (alpha > 1.0) alpha = 1.0;

		g_Aircraft[i].vel[0] += (desiredVel[0] - g_Aircraft[i].vel[0]) * alpha;
		g_Aircraft[i].vel[1] += (desiredVel[1] - g_Aircraft[i].vel[1]) * alpha;
		g_Aircraft[i].vel[2] += (desiredVel[2] - g_Aircraft[i].vel[2]) * alpha;

		g_Aircraft[i].pos[0] += g_Aircraft[i].vel[0] * dt;
		g_Aircraft[i].pos[1] += g_Aircraft[i].vel[1] * dt;
		g_Aircraft[i].pos[2] += g_Aircraft[i].vel[2] * dt;

		// Compute realistic yaw, forward pitch, and banking roll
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

		// Searchlight / Scanner Beam (zero extra edicts via TempEnt beam!)
		if (g_iBeamSprite != -1 && now >= g_Aircraft[i].nextBeamTime)
		{
			g_Aircraft[i].nextBeamTime = now + 0.14;
			DrawAircraftSearchlight(i);
		}
	}

	// 2. Update golden supply drops (spin & player pickup)
	for (int d = 0; d < MAX_LOOT_DROPS; d++)
	{
		if (!g_Loot[d].active)
			continue;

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
				PrintToChatAll("%s \x07FFD700%N\x01 claimed the \x07FFD700Golden Supply Drop\x01 (+\x0755FF5535 Credits\x01)!", CITY_TAG, c);

				SafeKillRef(g_Loot[d].entRef);
				g_Loot[d].active = false;
				break;
			}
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

	if (g_Aircraft[slot].state == AirState_Combat
		&& g_Aircraft[slot].aggroClient > 0
		&& IsClientInGame(g_Aircraft[slot].aggroClient)
		&& IsPlayerAlive(g_Aircraft[slot].aggroClient))
	{
		GetClientAbsOrigin(g_Aircraft[slot].aggroClient, endPos);
		endPos[2] += 36.0;
		color = { 255, 40, 40, 200 }; // Crimson aggro lock-on beam
	}
	else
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
			color = { 255, 240, 170, 120 }; // Warm searchlight beam
		else
			color = { 0, 229, 255, 145 };   // Cyan drone scanner beam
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
