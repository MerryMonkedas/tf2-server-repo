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

#define PLUGIN_VERSION "2.0.0"
#define CON_TAG "\x07FFAA00[Contraptions]\x01"

#define MAX_THRUSTERS_PER_PLAYER   6
#define MAX_BALLOONS_PER_PLAYER    6
#define MAX_CONSTRAINTS_PER_PLAYER 8
#define MAX_HOVERBALLS_PER_PLAYER  6
#define MAX_TURRETS_PER_PLAYER     4

#define MODEL_THRUSTER "models/props_2fort/propane_tank_tall01.mdl"
#define MODEL_BALLOON  "models/props_gameplay/ball001.mdl"
#define MODEL_TURRET   "models/buildables/sentry1.mdl"

#define SOUND_ATTACH   "buttons/lever7.wav"
#define SOUND_THRUST   "weapons/flame_thrower_start.wav"
#define SOUND_POP      "physics/rubber/rubber_tire_impact_hard1.wav"
#define SOUND_TOGGLE   "buttons/button14.wav"
#define SOUND_TURRET_FIRE "weapons/rpg_shoot.wav"

#define MAX_AIM_RANGE      480.0
#define BALLOON_ROPE_LEN   104.0

enum ConstraintKind
{
	Constraint_None = 0,
	Constraint_Weld,
	Constraint_Rope,
	Constraint_Spring,
	Constraint_Hinge
}

enum struct ThrusterEntry
{
	bool active;
	int targetRef;       // attached physics prop/vehicle
	int visualRef;       // parented propane canister prop_dynamic_override
	int flameRef;        // parented info_particle_system (when firing)
	float localDir[3];   // thrust direction in target prop's local space (rotates with prop!)
	int dim;
}

enum struct BalloonEntry
{
	bool active;
	int targetRef;       // lifted physics prop/vehicle
	int balloonRef;      // floating shootable prop_dynamic_override ball
	float localAnchor[3];// exact attachment point in target prop's local space
	float ropeLen;
	int dim;
}

enum struct ConstraintEntry
{
	bool active;
	ConstraintKind kind;
	int entARef;
	int entBRef;
	int hingeEntRef;     // native phys_constraint / phys_lengthconstraint / phys_spring / phys_hinge
	float restLen;       // for Rope / Spring
	float localAnchorA[3]; // exact shot point in entA's local space
	float localAnchorB[3]; // exact shot point in entB's local space
	bool weldTempParented; // true while one welded prop is held by PhysGun
	bool weldChildIsB;     // true if entB is temporarily parented to entA
	int dim;
}

enum struct HoverballEntry
{
	bool active;
	int targetRef;       // hovering physics prop/vehicle
	int visualRef;       // parented glowing cyan ball visual
	float targetZ;       // locked world Z altitude
	int dim;
}

enum struct TurretEntry
{
	bool active;
	int targetRef;       // host physics prop/vehicle
	int visualRef;       // parented mini-sentry visual
	float localPos[3];   // muzzle offset in target prop's local space
	float localDir[3];   // firing direction in target prop's local space
	float nextFireAt;
	int dim;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvMaxThrusters;
ConVar g_cvMaxBalloons;
ConVar g_cvMaxConstraints;
ConVar g_cvThrustForce;

// State
ThrusterEntry g_Thrusters[MAXPLAYERS + 1][MAX_THRUSTERS_PER_PLAYER];
BalloonEntry g_Balloons[MAXPLAYERS + 1][MAX_BALLOONS_PER_PLAYER];
ConstraintEntry g_Constraints[MAXPLAYERS + 1][MAX_CONSTRAINTS_PER_PLAYER];
HoverballEntry g_Hoverballs[MAXPLAYERS + 1][MAX_HOVERBALLS_PER_PLAYER];
TurretEntry g_Turrets[MAXPLAYERS + 1][MAX_TURRETS_PER_PLAYER];

bool g_bThrustersFiring[MAXPLAYERS + 1];
bool g_bHoverballsActive[MAXPLAYERS + 1];
bool g_bTurretsFiring[MAXPLAYERS + 1];
ConstraintKind g_PendingKind[MAXPLAYERS + 1];
int g_iPendingEntRef[MAXPLAYERS + 1];
float g_fPendingHitPos[MAXPLAYERS + 1][3];
int g_iPropNameSerial = 0;

int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
int g_iGlowSprite = -1;
int g_iSmokeSprite = -1;
Handle g_hTickTimer = null;

static const int g_iBalloonColors[][] =
{
	{ 255, 65, 65 },
	{ 65, 165, 255 },
	{ 255, 220, 55 },
	{ 80, 245, 110 },
	{ 255, 95, 225 },
	{ 70, 245, 245 }
};

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "[TF2] Sandbox - Contraptions",
	author = "Monkedas Server",
	description = "GMod-style local-space Rocket Thrusters, weight-scaled Helium Balloons, Rigid Welds, Ropes, Springs & Hinges",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_GetEntityDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled        = CreateConVar("sm_sbcon_enabled", "1", "Enable Sandbox Contraptions (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvMaxThrusters   = CreateConVar("sm_sbcon_max_thrusters", "6", "Maximum thrusters per player", FCVAR_NONE, true, 1.0, true, float(MAX_THRUSTERS_PER_PLAYER));
	g_cvMaxBalloons    = CreateConVar("sm_sbcon_max_balloons", "6", "Maximum helium balloons per player", FCVAR_NONE, true, 1.0, true, float(MAX_BALLOONS_PER_PLAYER));
	g_cvMaxConstraints = CreateConVar("sm_sbcon_max_constraints", "8", "Maximum welds/ropes/springs/hinges per player", FCVAR_NONE, true, 1.0, true, float(MAX_CONSTRAINTS_PER_PLAYER));
	g_cvThrustForce    = CreateConVar("sm_sbcon_thrust_force", "2200.0", "Thruster acceleration (u/s^2)", FCVAR_NONE, true, 200.0, true, 10000.0);

	RegConsoleCmd("sm_contraption", Command_ContraptionMenu, "Open Sandbox Contraptions menu (Thrusters, Balloons, Welds, Ropes, Springs, Hinges)");
	RegConsoleCmd("sm_contraptions", Command_ContraptionMenu, "Open Sandbox Contraptions menu");
	RegConsoleCmd("sm_thruster", Command_Thruster, "Attach an aim-angled rocket thruster to a physics prop (or !thruster toggle)");
	RegConsoleCmd("sm_thrust", Command_ToggleThrusters, "Toggle all your rocket thrusters ON/OFF");
	RegConsoleCmd("sm_balloon", Command_Balloon, "Tie a shootable weight-scaled helium balloon to a physics prop");
	RegConsoleCmd("sm_weld", Command_Weld, "Rigidly weld two physics props together (2-click)");
	RegConsoleCmd("sm_rope", Command_Rope, "Connect two physics props with a real taut rope (2-click)");
	RegConsoleCmd("sm_spring", Command_Spring, "Connect two physics props with a bouncy bungee spring (2-click)");
	RegConsoleCmd("sm_hinge", Command_Hinge, "Pin a physics prop on a spinning hinge axis");
	RegConsoleCmd("sm_hoverball", Command_Hoverball, "Attach a GMod Hoverball to lock a prop's altitude");
	RegConsoleCmd("sm_hoverup", Command_HoverUp, "Raise your Hoverballs by +80 HU");
	RegConsoleCmd("sm_hoverdown", Command_HoverDown, "Lower your Hoverballs by -80 HU");
	RegConsoleCmd("sm_turret", Command_Turret, "Attach a Prop-Mounted Rocket Pod turret to a physics prop");
	RegConsoleCmd("sm_turrets", Command_ToggleTurrets, "Toggle all your Prop-Mounted Rocket Pods ON/OFF");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_OnTakeDamage, Hook_PlayerTakeDamage);
	}

	ResetAllState();
	g_hTickTimer = CreateTimer(0.05, Timer_ContraptionTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_PlayerTakeDamage);
}

bool IsHoverballTarget(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return false;

	int ref = EntIndexToEntRef(entity);
	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!g_bHoverballsActive[owner])
			continue;
		for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
		{
			if (g_Hoverballs[owner][h].active && g_Hoverballs[owner][h].targetRef == ref)
				return true;
		}
	}
	return false;
}

public Action Hook_PlayerTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if ((damagetype & DMG_CRUSH) && (IsHoverballTarget(inflictor) || IsHoverballTarget(attacker)))
		return Plugin_Handled;
	return Plugin_Continue;
}

public void OnPluginEnd()
{
	ClearAllClients();
	delete g_hTickTimer;
}

public void OnMapStart()
{
	PrecacheModel(MODEL_THRUSTER, true);
	PrecacheModel(MODEL_BALLOON, true);
	PrecacheModel(MODEL_TURRET, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	g_iGlowSprite = PrecacheModel("materials/sprites/glow01.vmt", true);
	g_iSmokeSprite = PrecacheModel("materials/sprites/steam1.vmt", true);

	PrecacheSound(SOUND_ATTACH, true);
	PrecacheSound(SOUND_THRUST, true);
	PrecacheSound(SOUND_POP, true);
	PrecacheSound(SOUND_TOGGLE, true);
	PrecacheSound(SOUND_TURRET_FIRE, true);

	ResetAllState();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.05, Timer_ContraptionTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	// Do not fire Kill inputs on Havok constraints mid-map-teardown; engine destroys them safely.
	ResetAllState();
	g_hTickTimer = null;
}

public void OnClientDisconnect(int client)
{
	ClearClientContraptions(client);
	g_bThrustersFiring[client] = false;
	g_PendingKind[client] = Constraint_None;
	g_iPendingEntRef[client] = INVALID_ENT_REFERENCE;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreContraptionsAllowed())
		ClearAllClients();
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearAllClients();
}

// =========================================================================
// Mode, Math & Dimension Helpers
// =========================================================================

bool AreContraptionsAllowed()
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

bool IsEntInClientDim(int client, int ent)
{
	if (!LibraryExists("dimensions") || !IsValidEntity(ent))
		return true;

	int eDim = Dim_GetEntityDimension(ent);
	if (eDim <= 0)
		return true;
	return (eDim == Dim_GetClientDimension(client));
}

void AssignTempConstraintName(int ent, char[] origName, int origMax, char[] tempName, int tempMax)
{
	GetEntPropString(ent, Prop_Data, "m_iName", origName, origMax);
	g_iPropNameSerial++;
	FormatEx(tempName, tempMax, "sbcon_tmp_%d_%d", ent, g_iPropNameSerial);
	DispatchKeyValue(ent, "targetname", tempName);
}

void RestoreEntityName(int ent, const char[] origName)
{
	if (IsValidEntity(ent))
	{
		SetEntPropString(ent, Prop_Data, "m_iName", origName);
	}
}

bool IsPropFrozen(int entity, bool hasVPhys)
{
	if (GetEntityMoveType(entity) != MOVETYPE_VPHYSICS)
		return true;
	if (!hasVPhys)
		return false;
	return (!Phys_IsPhysicsObject(entity) || !Phys_IsMotionEnabled(entity) || !Phys_IsGravityEnabled(entity));
}

int CollectWeldedGroup(int rootEnt, int[] group, int maxGroup)
{
	if (maxGroup <= 0 || rootEnt <= MaxClients || !IsValidEntity(rootEnt))
		return 0;

	int count = 0;
	group[count++] = rootEnt;

	for (int idx = 0; idx < count; idx++)
	{
		int curRef = EntIndexToEntRef(group[idx]);
		for (int o = 1; o <= MaxClients; o++)
		{
			if (!IsClientInGame(o))
				continue;
			for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++)
			{
				if (!g_Constraints[o][c].active || g_Constraints[o][c].kind != Constraint_Weld)
					continue;

				int otherRef = INVALID_ENT_REFERENCE;
				if (g_Constraints[o][c].entARef == curRef)
					otherRef = g_Constraints[o][c].entBRef;
				else if (g_Constraints[o][c].entBRef == curRef)
					otherRef = g_Constraints[o][c].entARef;

				if (otherRef == INVALID_ENT_REFERENCE)
					continue;

				int other = EntRefToEntIndex(otherRef);
				if (other <= MaxClients || !IsValidEntity(other))
					continue;

				bool exists = false;
				for (int k = 0; k < count; k++)
				{
					if (group[k] == other) { exists = true; break; }
				}
				if (!exists && count < maxGroup)
					group[count++] = other;
			}
		}
	}
	return count;
}

int CreateHavokWeld(int entA, int entB)
{
	float posA[3];
	GetEntPropVector(entA, Prop_Data, "m_vecAbsOrigin", posA);

	char origNameA[128], origNameB[128], nameA[64], nameB[64];
	AssignTempConstraintName(entA, origNameA, sizeof(origNameA), nameA, sizeof(nameA));
	AssignTempConstraintName(entB, origNameB, sizeof(origNameB), nameB, sizeof(nameB));

	int con = CreateEntityByName("phys_constraint");
	if (con != -1)
	{
		DispatchKeyValue(con, "attach1", nameA);
		DispatchKeyValue(con, "attach2", nameB);
		DispatchKeyValue(con, "spawnflags", "1"); // SF_CONSTRAINT_DISABLE_COLLISION between the welded pair
		DispatchKeyValue(con, "forcelimit", "0");
		DispatchKeyValue(con, "torquelimit", "0");
		DispatchKeyValueVector(con, "origin", posA);
		DispatchSpawn(con);
		ActivateEntity(con);
	}

	RestoreEntityName(entA, origNameA);
	RestoreEntityName(entB, origNameB);
	return con;
}

int ToEntRefSafe(int ent)
{
	if (ent == -1 || ent == INVALID_ENT_REFERENCE)
		return INVALID_ENT_REFERENCE;
	return (ent < 0) ? ent : EntIndexToEntRef(ent);
}

void SafeKillEntRef(int entRef)
{
	if (entRef == INVALID_ENT_REFERENCE)
		return;
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && (ent < 0 || ent > MaxClients) && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
}

float ClampFloat(float val, float minVal, float maxVal)
{
	if (val < minVal) return minVal;
	if (val > maxVal) return maxVal;
	return val;
}

// Estimate how many balloons are needed to lift a prop based on its physical bounding volume
int GetBalloonsNeededForProp(int ent)
{
	float mins[3], maxs[3];
	GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
	GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);

	float dx = FloatAbs(maxs[0] - mins[0]);
	float dy = FloatAbs(maxs[1] - mins[1]);
	float dz = FloatAbs(maxs[2] - mins[2]);
	float scale = HasEntProp(ent, Prop_Send, "m_flModelScale") ? GetEntPropFloat(ent, Prop_Send, "m_flModelScale") : 1.0;
	if (scale <= 0.1) scale = 1.0;

	float vol = (dx * dy * dz) * (scale * scale * scale);
	// Lantern / bottle (<15k): 1 balloon
	// Small crate / barrel (15k..65k): 2 balloons
	// Heavy concrete pipe / couch (65k..180k): 3 balloons
	// Huge prop / vehicle (>180k): 4 balloons
	if (vol < 15000.0) return 1;
	if (vol < 65000.0) return 2;
	if (vol < 180000.0) return 3;
	return 4;
}

void ResetAllState()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bThrustersFiring[i] = false;
		g_bHoverballsActive[i] = true;
		g_bTurretsFiring[i] = false;
		g_PendingKind[i] = Constraint_None;
		g_iPendingEntRef[i] = INVALID_ENT_REFERENCE;
		for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
		{
			g_Hoverballs[i][h].active = false;
			g_Hoverballs[i][h].targetRef = INVALID_ENT_REFERENCE;
			g_Hoverballs[i][h].visualRef = INVALID_ENT_REFERENCE;
		}
		for (int tu = 0; tu < MAX_TURRETS_PER_PLAYER; tu++)
		{
			g_Turrets[i][tu].active = false;
			g_Turrets[i][tu].targetRef = INVALID_ENT_REFERENCE;
			g_Turrets[i][tu].visualRef = INVALID_ENT_REFERENCE;
		}

		for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++)
		{
			g_Thrusters[i][t].active = false;
			g_Thrusters[i][t].targetRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].visualRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].flameRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].dim = 1;
		}
		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			g_Balloons[i][b].active = false;
			g_Balloons[i][b].targetRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].balloonRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].ropeLen = BALLOON_ROPE_LEN;
			g_Balloons[i][b].dim = 1;
		}
		for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++)
		{
			g_Constraints[i][c].active = false;
			g_Constraints[i][c].kind = Constraint_None;
			g_Constraints[i][c].entARef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].entBRef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].hingeEntRef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].weldTempParented = false;
			g_Constraints[i][c].weldChildIsB = false;
			g_Constraints[i][c].dim = 1;
		}
	}
}

void ClearThrusterSlot(int owner, int slot)
{
	if (!g_Thrusters[owner][slot].active)
		return;

	SafeKillEntRef(g_Thrusters[owner][slot].flameRef);
	SafeKillEntRef(g_Thrusters[owner][slot].visualRef);

	g_Thrusters[owner][slot].active = false;
	g_Thrusters[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Thrusters[owner][slot].visualRef = INVALID_ENT_REFERENCE;
	g_Thrusters[owner][slot].flameRef = INVALID_ENT_REFERENCE;
}

void ClearBalloonSlot(int owner, int slot)
{
	if (!g_Balloons[owner][slot].active)
		return;

	SafeKillEntRef(g_Balloons[owner][slot].balloonRef);

	g_Balloons[owner][slot].active = false;
	g_Balloons[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Balloons[owner][slot].balloonRef = INVALID_ENT_REFERENCE;
}

void ClearConstraintSlot(int owner, int slot)
{
	if (!g_Constraints[owner][slot].active)
		return;

	if (g_Constraints[owner][slot].kind == Constraint_Weld && g_Constraints[owner][slot].weldTempParented)
	{
		int child = EntRefToEntIndex(g_Constraints[owner][slot].weldChildIsB ? g_Constraints[owner][slot].entBRef : g_Constraints[owner][slot].entARef);
		if (child != INVALID_ENT_REFERENCE && child > MaxClients && IsValidEntity(child))
		{
			AcceptEntityInput(child, "ClearParent");
		}
	}

	SafeKillEntRef(g_Constraints[owner][slot].hingeEntRef);

	g_Constraints[owner][slot].active = false;
	g_Constraints[owner][slot].kind = Constraint_None;
	g_Constraints[owner][slot].entARef = INVALID_ENT_REFERENCE;
	g_Constraints[owner][slot].entBRef = INVALID_ENT_REFERENCE;
	g_Constraints[owner][slot].hingeEntRef = INVALID_ENT_REFERENCE;
	g_Constraints[owner][slot].weldTempParented = false;
	g_Constraints[owner][slot].weldChildIsB = false;
}

void ClearHoverballSlot(int owner, int slot)
{
	if (!g_Hoverballs[owner][slot].active)
		return;
	SafeKillEntRef(g_Hoverballs[owner][slot].visualRef);
	g_Hoverballs[owner][slot].active = false;
	g_Hoverballs[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Hoverballs[owner][slot].visualRef = INVALID_ENT_REFERENCE;
}

void ClearTurretSlot(int owner, int slot)
{
	if (!g_Turrets[owner][slot].active)
		return;
	SafeKillEntRef(g_Turrets[owner][slot].visualRef);
	g_Turrets[owner][slot].active = false;
	g_Turrets[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Turrets[owner][slot].visualRef = INVALID_ENT_REFERENCE;
}

void ClearClientContraptions(int owner)
{
	for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++) ClearThrusterSlot(owner, t);
	for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++) ClearBalloonSlot(owner, b);
	for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++) ClearConstraintSlot(owner, c);
	for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++) ClearHoverballSlot(owner, h);
	for (int tu = 0; tu < MAX_TURRETS_PER_PLAYER; tu++) ClearTurretSlot(owner, tu);
	g_bThrustersFiring[owner] = false;
	g_bHoverballsActive[owner] = true;
	g_bTurretsFiring[owner] = false;
	g_PendingKind[owner] = Constraint_None;
	g_iPendingEntRef[owner] = INVALID_ENT_REFERENCE;
}

void ClearAllClients()
{
	for (int i = 1; i <= MaxClients; i++)
		ClearClientContraptions(i);
}

int CountThrusters(int owner)
{
	int count = 0;
	for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++)
	{
		if (!g_Thrusters[owner][t].active)
			continue;
		int tgt = EntRefToEntIndex(g_Thrusters[owner][t].targetRef);
		if (tgt == INVALID_ENT_REFERENCE || !IsValidEntity(tgt))
		{
			ClearThrusterSlot(owner, t);
			continue;
		}
		count++;
	}
	return count;
}

int CountBalloons(int owner)
{
	int count = 0;
	for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
	{
		if (!g_Balloons[owner][b].active)
			continue;
		int tgt = EntRefToEntIndex(g_Balloons[owner][b].targetRef);
		int bal = EntRefToEntIndex(g_Balloons[owner][b].balloonRef);
		if (tgt == INVALID_ENT_REFERENCE || !IsValidEntity(tgt) || bal == INVALID_ENT_REFERENCE || !IsValidEntity(bal))
		{
			ClearBalloonSlot(owner, b);
			continue;
		}
		count++;
	}
	return count;
}

int CountConstraints(int owner)
{
	int count = 0;
	for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++)
	{
		if (!g_Constraints[owner][c].active)
			continue;
		int entA = EntRefToEntIndex(g_Constraints[owner][c].entARef);
		if (entA == INVALID_ENT_REFERENCE || !IsValidEntity(entA))
		{
			ClearConstraintSlot(owner, c);
			continue;
		}
		if (g_Constraints[owner][c].kind != Constraint_Hinge)
		{
			int entB = EntRefToEntIndex(g_Constraints[owner][c].entBRef);
			if (entB == INVALID_ENT_REFERENCE || !IsValidEntity(entB))
			{
				ClearConstraintSlot(owner, c);
				continue;
			}
		}
		count++;
	}
	return count;
}

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, any data)
{
	return (entity == 0 || entity > MaxClients);
}

int TraceAimPhysicsProp(int client, float hitPos[3], float normal[3])
{
	float eyePos[3], eyeAng[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		return -1;
	}

	int ent = TR_GetEntityIndex(tr);
	TR_GetEndPosition(hitPos, tr);
	TR_GetPlaneNormal(tr, normal);
	delete tr;

	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	if (GetVectorDistance(eyePos, hitPos) > MAX_AIM_RANGE)
	{
		PrintToChat(client, "%s Move closer to the prop!", CON_TAG);
		return -1;
	}

	if (!IsEntInClientDim(client, ent))
		return -1;

	char cls[48];
	GetEntityClassname(ent, cls, sizeof(cls));
	if (StrContains(cls, "prop_physics", false) != 0 && StrContains(cls, "prop_vehicle", false) != 0)
	{
		PrintToChat(client, "%s Aim at a \x03physics prop\x01 or \x03vehicle\x01!", CON_TAG);
		return -1;
	}

	return ent;
}

bool ValidateCommandPrecheck(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return false;

	if (!AreContraptionsAllowed())
	{
		PrintToChat(client, "%s Contraptions are only available in Sandbox and Trade.", CON_TAG);
		return false;
	}

	return true;
}

// =========================================================================
// Main Hub Menu (!contraption)
// =========================================================================

public Action Command_ContraptionMenu(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	ShowContraptionMenu(client);
	return Plugin_Handled;
}

void ShowContraptionMenu(int client)
{
	int tc = CountThrusters(client);
	int bc = CountBalloons(client);
	int cc = CountConstraints(client);
	int hc = CountHoverballs(client);
	int ruc = CountTurrets(client);

	Menu menu = new Menu(Handler_ContraptionMenu);
	menu.SetTitle("Sandbox Contraptions\n(Aim at a physics prop or use Tool Gun!)\n ");

	char buf[96];
	FormatEx(buf, sizeof(buf), "Attach Rocket Thruster (%d/%d) [!thruster]", tc, g_cvMaxThrusters.IntValue);
	menu.AddItem("thruster", buf);

	FormatEx(buf, sizeof(buf), "Toggle Thrusters: %s [!thrust]", g_bThrustersFiring[client] ? "FIRING" : "OFF");
	menu.AddItem("thrust_toggle", buf, (tc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "Attach Hoverball (%d/%d) [!hoverball]", hc, MAX_HOVERBALLS_PER_PLAYER);
	menu.AddItem("hoverball", buf);

	menu.AddItem("hover_up", "Raise Hoverballs (+80 HU) [!hoverup]", (hc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("hover_down", "Lower Hoverballs (-80 HU) [!hoverdown]", (hc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "Attach Rocket Pod Turret (%d/%d) [!turret]", ruc, MAX_TURRETS_PER_PLAYER);
	menu.AddItem("turret", buf);

	FormatEx(buf, sizeof(buf), "Toggle Rocket Pods: %s [!turrets]", g_bTurretsFiring[client] ? "FIRING" : "OFF");
	menu.AddItem("turret_toggle", buf, (ruc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "Attach Helium Balloon (%d/%d) [!balloon]", bc, g_cvMaxBalloons.IntValue);
	menu.AddItem("balloon", buf);

	FormatEx(buf, sizeof(buf), "Rigid Weld Two Props (%d/%d) [!weld]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("weld", buf);

	FormatEx(buf, sizeof(buf), "Taut Rope Two Props (%d/%d) [!rope]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("rope", buf);

	FormatEx(buf, sizeof(buf), "Bungee Spring Two Props (%d/%d) [!spring]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("spring", buf);

	FormatEx(buf, sizeof(buf), "Pin Spinning Hinge (%d/%d) [!hinge]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("hinge", buf);

	menu.AddItem("clear", "Remove All My Contraptions", (tc + bc + cc + hc + ruc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ContraptionMenu(Menu menu, MenuAction action, int client, int param2)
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

	if (StrEqual(info, "thruster"))
		Command_Thruster(client, 0);
	else if (StrEqual(info, "thrust_toggle"))
		Command_ToggleThrusters(client, 0);
	else if (StrEqual(info, "hoverball"))
		Command_Hoverball(client, 0);
	else if (StrEqual(info, "hover_up"))
		Command_HoverUp(client, 0);
	else if (StrEqual(info, "hover_down"))
		Command_HoverDown(client, 0);
	else if (StrEqual(info, "turret"))
		Command_Turret(client, 0);
	else if (StrEqual(info, "turret_toggle"))
		Command_ToggleTurrets(client, 0);
	else if (StrEqual(info, "balloon"))
		Command_Balloon(client, 0);
	else if (StrEqual(info, "weld"))
		Command_Weld(client, 0);
	else if (StrEqual(info, "rope"))
		Command_Rope(client, 0);
	else if (StrEqual(info, "spring"))
		Command_Spring(client, 0);
	else if (StrEqual(info, "hinge"))
		Command_Hinge(client, 0);
	else if (StrEqual(info, "clear"))
	{
		ClearClientContraptions(client);
		PrintToChat(client, "%s Removed all your thrusters, balloons, and constraints.", CON_TAG);
		return 0;
	}

	ShowContraptionMenu(client);
	return 0;
}

// =========================================================================
// 1. Local-Space Rocket Thrusters (!thruster / !thrust)
// =========================================================================

public Action Command_Thruster(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "toggle", false) || StrEqual(arg, "on", false) || StrEqual(arg, "off", false))
			return Command_ToggleThrusters(client, 0);
	}

	int maxT = g_cvMaxThrusters.IntValue;
	if (CountThrusters(client) >= maxT)
	{
		PrintToChat(client, "%s Maximum thrusters (%d) reached! Use \x03!contraption\x01 to clear.", CON_TAG, maxT);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int t = 0; t < maxT && t < MAX_THRUSTERS_PER_PLAYER; t++)
	{
		if (!g_Thrusters[client][t].active)
		{
			slot = t;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Handled;

	float hitPos[3], normal[3];
	int target = TraceAimPhysicsProp(client, hitPos, normal);
	if (target == -1)
		return Plugin_Handled;

	// Desired world thrust direction = player's exact aim direction
	float eyeAng[3], thrustDir[3], exhaustDir[3], visAng[3];
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, thrustDir, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(thrustDir, thrustDir);

	exhaustDir[0] = -thrustDir[0];
	exhaustDir[1] = -thrustDir[1];
	exhaustDir[2] = -thrustDir[2];
	GetVectorAngles(exhaustDir, visAng);

	// Project thrustDir into target prop's LOCAL coordinate frame so it rotates with the prop!
	float tgtAng[3], tFwd[3], tRight[3], tUp[3], localDir[3];
	GetEntPropVector(target, Prop_Send, "m_angRotation", tgtAng);
	GetAngleVectors(tgtAng, tFwd, tRight, tUp);
	localDir[0] = GetVectorDotProduct(thrustDir, tFwd);
	localDir[1] = GetVectorDotProduct(thrustDir, tRight);
	localDir[2] = GetVectorDotProduct(thrustDir, tUp);

	int vis = CreateEntityByName("prop_dynamic_override");
	if (vis != -1)
	{
		DispatchKeyValue(vis, "model", MODEL_THRUSTER);
		DispatchKeyValue(vis, "solid", "0");
		DispatchKeyValueVector(vis, "origin", hitPos);
		DispatchKeyValueVector(vis, "angles", visAng);
		DispatchSpawn(vis);
		ActivateEntity(vis);
		SetEntPropFloat(vis, Prop_Send, "m_flModelScale", 0.75);
		SetEntityRenderMode(vis, RENDER_TRANSCOLOR);
		SetEntityRenderColor(vis, 255, 130, 40, 255);

		SetVariantString("!activator");
		AcceptEntityInput(vis, "SetParent", target, vis);
		Dim_TagEntityToClient(vis, client);
	}

	g_Thrusters[client][slot].active = true;
	g_Thrusters[client][slot].targetRef = EntIndexToEntRef(target);
	g_Thrusters[client][slot].visualRef = (vis != -1) ? EntIndexToEntRef(vis) : INVALID_ENT_REFERENCE;
	g_Thrusters[client][slot].flameRef = INVALID_ENT_REFERENCE;
	g_Thrusters[client][slot].localDir = localDir;
	g_Thrusters[client][slot].dim = GetClientDimSafe(client);

	if (g_bThrustersFiring[client])
		SetThrusterActive(client, slot, true);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 105);
	PrintToChat(client, "%s Attached \x07FFAA00Rocket Thruster #%d\x01! Type \x03!thrust\x01 (or Tool Gun RMB) to fire/stop.", CON_TAG, slot + 1);
	return Plugin_Handled;
}

public Action Command_ToggleThrusters(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	if (CountThrusters(client) == 0)
	{
		PrintToChat(client, "%s You have no thrusters placed! Aim at a physics prop and type \x03!thruster\x01.", CON_TAG);
		return Plugin_Handled;
	}

	g_bThrustersFiring[client] = !g_bThrustersFiring[client];

	for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++)
	{
		if (g_Thrusters[client][t].active)
			SetThrusterActive(client, t, g_bThrustersFiring[client]);
	}

	EmitSoundToClient(client, SOUND_TOGGLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, g_bThrustersFiring[client] ? 120 : 85);
	PrintToChat(client, "%s Rocket Thrusters: %s", CON_TAG, g_bThrustersFiring[client] ? "\x0755FF55FIRING!\x01" : "\x07FF5555OFF\x01");
	return Plugin_Handled;
}

void SetThrusterActive(int owner, int slot, bool firing)
{
	int target = EntRefToEntIndex(g_Thrusters[owner][slot].targetRef);
	int vis = EntRefToEntIndex(g_Thrusters[owner][slot].visualRef);

	if (firing)
	{
		if (target != INVALID_ENT_REFERENCE && IsValidEntity(target))
		{
			AcceptEntityInput(target, "EnableMotion");
			AcceptEntityInput(target, "Wake");
		}

		if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
		{
			// 0-edict TempEnt exhaust flames are emitted dynamically in Timer_ContraptionTick (no info_particle_system edict!)
			SafeKillEntRef(g_Thrusters[owner][slot].flameRef);
			g_Thrusters[owner][slot].flameRef = INVALID_ENT_REFERENCE;
			EmitSoundToDim(g_Thrusters[owner][slot].dim, SOUND_THRUST, vis, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.75, 110);
		}
	}
	else
	{
		SafeKillEntRef(g_Thrusters[owner][slot].flameRef);
		g_Thrusters[owner][slot].flameRef = INVALID_ENT_REFERENCE;
	}
}

// =========================================================================
// 2. Weight-Scaled, Tethered, Shootable Helium Balloons (!balloon)
// =========================================================================

public Action Command_Balloon(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	int maxB = g_cvMaxBalloons.IntValue;
	if (CountBalloons(client) >= maxB)
	{
		PrintToChat(client, "%s Maximum balloons (%d) reached! Shoot them to pop or clear via \x03!contraption\x01.", CON_TAG, maxB);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int b = 0; b < maxB && b < MAX_BALLOONS_PER_PLAYER; b++)
	{
		if (!g_Balloons[client][b].active)
		{
			slot = b;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Handled;

	float hitPos[3], normal[3];
	int target = TraceAimPhysicsProp(client, hitPos, normal);
	if (target == -1)
		return Plugin_Handled;

	float balPos[3];
	balPos[0] = hitPos[0] + GetRandomFloat(-12.0, 12.0);
	balPos[1] = hitPos[1] + GetRandomFloat(-12.0, 12.0);
	balPos[2] = hitPos[2] + BALLOON_ROPE_LEN;

	int bal = CreateEntityByName("prop_dynamic_override");
	if (bal == -1)
		return Plugin_Handled;

	DispatchKeyValue(bal, "model", MODEL_BALLOON);
	DispatchKeyValue(bal, "solid", "6");
	DispatchKeyValueVector(bal, "origin", balPos);
	DispatchSpawn(bal);
	ActivateEntity(bal);
	SetEntProp(bal, Prop_Data, "m_takedamage", 2);
	SetEntProp(bal, Prop_Data, "m_iHealth", 1);
	SetEntProp(bal, Prop_Data, "m_CollisionGroup", 1); // Debris: ignores props/players, STILL hit by bullets & projectiles!

	int colIdx = GetRandomInt(0, sizeof(g_iBalloonColors) - 1);
	SetEntityRenderMode(bal, RENDER_TRANSCOLOR);
	SetEntityRenderColor(bal, g_iBalloonColors[colIdx][0], g_iBalloonColors[colIdx][1], g_iBalloonColors[colIdx][2], 255);
	Dim_TagEntityToClient(bal, client);

	SDKHook(bal, SDKHook_OnTakeDamage, Hook_BalloonTakeDamage);

	// Store the exact hit point in the target prop's local coordinate frame so the balloon sticks where clicked!
	float propOrigin[3], propAng[3], pFwd[3], pRight[3], pUp[3], hitDiff[3];
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", propOrigin);
	GetEntPropVector(target, Prop_Data, "m_angAbsRotation", propAng);
	GetAngleVectors(propAng, pFwd, pRight, pUp);
	SubtractVectors(hitPos, propOrigin, hitDiff);

	g_Balloons[client][slot].active = true;
	g_Balloons[client][slot].targetRef = EntIndexToEntRef(target);
	g_Balloons[client][slot].balloonRef = EntIndexToEntRef(bal);
	g_Balloons[client][slot].localAnchor[0] = GetVectorDotProduct(hitDiff, pFwd);
	g_Balloons[client][slot].localAnchor[1] = GetVectorDotProduct(hitDiff, pRight);
	g_Balloons[client][slot].localAnchor[2] = GetVectorDotProduct(hitDiff, pUp);
	g_Balloons[client][slot].ropeLen = BALLOON_ROPE_LEN;
	g_Balloons[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 130);
	return Plugin_Handled;
}

int CountBalloonsOnTarget(int target)
{
	int tgtRef = EntIndexToEntRef(target);
	int count = 0;
	for (int owner = 1; owner <= MaxClients; owner++)
	{
		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			if (g_Balloons[owner][b].active && g_Balloons[owner][b].targetRef == tgtRef)
				count++;
		}
	}
	return count;
}

public Action Hook_BalloonTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	int ref = EntIndexToEntRef(victim);
	for (int owner = 1; owner <= MaxClients; owner++)
	{
		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			if (!g_Balloons[owner][b].active || g_Balloons[owner][b].balloonRef != ref)
				continue;

			if (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker))
			{
				if (LibraryExists("dimensions") && Dim_GetClientDimension(attacker) != g_Balloons[owner][b].dim)
					return Plugin_Handled;
			}

			float pos[3];
			GetEntPropVector(victim, Prop_Send, "m_vecOrigin", pos);
			int dim = g_Balloons[owner][b].dim;

			EmitSoundToDim(dim, SOUND_POP, victim, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.9, GetRandomInt(115, 140));
			if (g_iBeamSprite != -1 && g_iHaloSprite != -1)
			{
				int ringCol[4] = { 255, 220, 90, 220 };
				TE_SetupBeamRingPoint(pos, 6.0, 55.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.35, 6.0, 0.0, ringCol, 10, 0);
				TE_SendToDim(dim);
			}

			ClearBalloonSlot(owner, b);
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

// =========================================================================
// 3. Constraint Tools (!weld / !rope / !spring / !hinge)
// =========================================================================

public Action Command_Weld(int client, int args)   { return HandleTwoPointConstraint(client, Constraint_Weld,   "Weld"); }
public Action Command_Rope(int client, int args)   { return HandleTwoPointConstraint(client, Constraint_Rope,   "Rope"); }
public Action Command_Spring(int client, int args) { return HandleTwoPointConstraint(client, Constraint_Spring, "Spring"); }

Action HandleTwoPointConstraint(int client, ConstraintKind kind, const char[] label)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	int maxC = g_cvMaxConstraints.IntValue;
	if (CountConstraints(client) >= maxC)
	{
		PrintToChat(client, "%s Maximum constraints (%d) reached! Use \x03!contraption\x01 to clear.", CON_TAG, maxC);
		return Plugin_Handled;
	}

	float hitPos[3], normal[3];
	int ent = TraceAimPhysicsProp(client, hitPos, normal);
	if (ent == -1)
		return Plugin_Handled;

	// First click: store Prop A (base prop)
	if (g_PendingKind[client] != kind || g_iPendingEntRef[client] == INVALID_ENT_REFERENCE)
	{
		g_PendingKind[client] = kind;
		g_iPendingEntRef[client] = EntIndexToEntRef(ent);
		g_fPendingHitPos[client] = hitPos;
		EmitSoundToClient(client, SOUND_TOGGLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75, 110);
		PrintToChat(client, "%s [\x03%s\x01] Selected Prop 1 — now aim at Prop 2 and shoot/run again!", CON_TAG, label);
		return Plugin_Handled;
	}

	// Second click: link Prop A -> Prop B
	int entA = EntRefToEntIndex(g_iPendingEntRef[client]);
	g_PendingKind[client] = Constraint_None;
	g_iPendingEntRef[client] = INVALID_ENT_REFERENCE;

	if (entA == INVALID_ENT_REFERENCE || !IsValidEntity(entA))
	{
		PrintToChat(client, "%s Prop 1 is no longer valid — please select again.", CON_TAG);
		return Plugin_Handled;
	}

	if (entA == ent)
	{
		PrintToChat(client, "%s You must select two \x03different\x01 physics props!", CON_TAG);
		return Plugin_Handled;
	}

	if (!IsEntInClientDim(client, entA))
	{
		PrintToChat(client, "%s Both props must be in your current dimension!", CON_TAG);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int c = 0; c < maxC && c < MAX_CONSTRAINTS_PER_PLAYER; c++)
	{
		if (!g_Constraints[client][c].active)
		{
			slot = c;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Handled;

	float posA[3], posB[3];
	GetEntPropVector(entA, Prop_Data, "m_vecAbsOrigin", posA);
	GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", posB);

	float dist = GetVectorDistance(posA, posB);
	if (dist < 16.0) dist = 16.0;

	int con = -1;
	if (kind == Constraint_Weld)
	{
		// Native Havok rigid weld (zero 66Hz velocity-chasing wobble, real shared inertia & collisions!)
		con = CreateHavokWeld(entA, ent);
	}
	else
	{
		// Temporarily assign guaranteed-unique targetnames so Havok's FindEntityByName
		// never confuses two identical TF2Sandbox props (which share display names like "Concrete Pipe 1"),
		// then immediately restore their display names once ActivateEntity() binds the Havok pointers!
		char origNameA[128], origNameB[128], nameA[64], nameB[64];
		AssignTempConstraintName(entA, origNameA, sizeof(origNameA), nameA, sizeof(nameA));
		AssignTempConstraintName(ent, origNameB, sizeof(origNameB), nameB, sizeof(nameB));

		if (kind == Constraint_Rope)
		{
			// Native Havok slack rope (real slack payout, pendulum swing, transfers torque from click points!)
			con = CreateEntityByName("phys_lengthconstraint");
			if (con != -1)
			{
				char ptB[64];
				FormatEx(ptB, sizeof(ptB), "%.2f %.2f %.2f", hitPos[0], hitPos[1], hitPos[2]);
				DispatchKeyValue(con, "attach1", nameA);
				DispatchKeyValue(con, "attach2", nameB);
				DispatchKeyValueVector(con, "origin", g_fPendingHitPos[client]);
				DispatchKeyValue(con, "attachpoint", ptB);
				DispatchKeyValue(con, "addlength", "160");
				DispatchKeyValue(con, "minlength", "0");
				DispatchSpawn(con);
				ActivateEntity(con);
			}
		}
		else if (kind == Constraint_Spring)
		{
			// Native Havok elastic bungee spring (stretches & bounces instead of locking like a weld!)
			con = CreateEntityByName("phys_spring");
			if (con != -1)
			{
				char axisB[64], lenStr[16];
				float springDist = GetVectorDistance(g_fPendingHitPos[client], hitPos) * 0.75;
				if (springDist < 32.0) springDist = 32.0;
				FormatEx(axisB, sizeof(axisB), "%.2f %.2f %.2f", hitPos[0], hitPos[1], hitPos[2]);
				FormatEx(lenStr, sizeof(lenStr), "%.1f", springDist);
				DispatchKeyValue(con, "attach1", nameA);
				DispatchKeyValue(con, "attach2", nameB);
				DispatchKeyValueVector(con, "origin", g_fPendingHitPos[client]);
				DispatchKeyValue(con, "springaxis", axisB);
				DispatchKeyValue(con, "length", lenStr);
				DispatchKeyValue(con, "constant", "135");
				DispatchKeyValue(con, "damping", "0.70");
				DispatchKeyValue(con, "breakforce", "0");
				DispatchSpawn(con);
				ActivateEntity(con);
			}
		}

		RestoreEntityName(entA, origNameA);
		RestoreEntityName(ent, origNameB);
	}

	if (con == -1)
	{
		PrintToChat(client, "%s Failed to create physics constraint.", CON_TAG);
		return Plugin_Handled;
	}

	g_Constraints[client][slot].active = true;
	g_Constraints[client][slot].kind = kind;
	g_Constraints[client][slot].entARef = EntIndexToEntRef(entA);
	g_Constraints[client][slot].entBRef = EntIndexToEntRef(ent);
	g_Constraints[client][slot].hingeEntRef = ToEntRefSafe(con);
	g_Constraints[client][slot].restLen = dist;
	g_Constraints[client][slot].weldTempParented = false;
	g_Constraints[client][slot].weldChildIsB = false;
	g_Constraints[client][slot].dim = GetClientDimSafe(client);

	// Record exact shot points in each prop/vehicle's local frame so visual ropes/springs stay pinned where shot!
	float angEA[3], angEB[3], fF[3], fR[3], fU[3], diffA[3], diffB[3];
	GetEntPropVector(entA, Prop_Data, "m_angAbsRotation", angEA);
	GetAngleVectors(angEA, fF, fR, fU);
	SubtractVectors(g_fPendingHitPos[client], posA, diffA);
	g_Constraints[client][slot].localAnchorA[0] = GetVectorDotProduct(diffA, fF);
	g_Constraints[client][slot].localAnchorA[1] = GetVectorDotProduct(diffA, fR);
	g_Constraints[client][slot].localAnchorA[2] = GetVectorDotProduct(diffA, fU);

	GetEntPropVector(ent, Prop_Data, "m_angAbsRotation", angEB);
	GetAngleVectors(angEB, fF, fR, fU);
	SubtractVectors(hitPos, posB, diffB);
	g_Constraints[client][slot].localAnchorB[0] = GetVectorDotProduct(diffB, fF);
	g_Constraints[client][slot].localAnchorB[1] = GetVectorDotProduct(diffB, fR);
	g_Constraints[client][slot].localAnchorB[2] = GetVectorDotProduct(diffB, fU);

	// Preserve frozen state on Welds so builders can assemble frozen structures cleanly;
	// for Rope/Spring, wake unfrozen props so the constraint engages immediately.
	bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsMotionEnabled") == FeatureStatus_Available);
	if (kind != Constraint_Weld)
	{
		if (!IsPropFrozen(entA, hasVPhys))
			AcceptEntityInput(entA, "Wake");
		if (!IsPropFrozen(ent, hasVPhys))
			AcceptEntityInput(ent, "Wake");
	}

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.9, 100);

	// 0-edict TempEnt weld/constraint visual confirmation right at the connection midpoint
	float midPos[3], upDir[3] = { 0.0, 0.0, 1.0 };
	midPos[0] = (posA[0] + posB[0]) * 0.5;
	midPos[1] = (posA[1] + posB[1]) * 0.5;
	midPos[2] = (posA[2] + posB[2]) * 0.5;
	int cDim = g_Constraints[client][slot].dim;
	TE_SetupMetalSparks(midPos, upDir);
	TE_SendToDim(cDim);
	TE_SetupEnergySplash(midPos, upDir, false);
	TE_SendToDim(cDim);
	if (g_iGlowSprite > 0)
	{
		TE_SetupGlowSprite(midPos, g_iGlowSprite, 0.45, 0.65, 230);
		TE_SendToDim(cDim);
	}

	if (kind == Constraint_Weld)
		PrintToChat(client, "%s \x0755FF55Welded!\x01 Grab Prop 1 with the Physics Gun (or put Thrusters on it) to move both as one!", CON_TAG);
	else if (kind == Constraint_Spring)
		PrintToChat(client, "%s Created a \x0755FF55Bungee Spring\x01 — pull either prop away and watch them snap & bounce back!", CON_TAG);
	else
		PrintToChat(client, "%s Created a \x0755FF55Rope\x01 (%.0f HU) — drag either prop to pull the other behind it!", CON_TAG, dist);

	return Plugin_Handled;
}

public Action Command_Hinge(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	int maxC = g_cvMaxConstraints.IntValue;
	if (CountConstraints(client) >= maxC)
	{
		PrintToChat(client, "%s Maximum constraints (%d) reached! Use \x03!contraption\x01 to clear.", CON_TAG, maxC);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int c = 0; c < maxC && c < MAX_CONSTRAINTS_PER_PLAYER; c++)
	{
		if (!g_Constraints[client][c].active)
		{
			slot = c;
			break;
		}
	}
	if (slot == -1)
		return Plugin_Handled;

	float hitPos[3], normal[3];
	int ent = TraceAimPhysicsProp(client, hitPos, normal);
	if (ent == -1)
		return Plugin_Handled;

	char origNameA[128], nameA[64], axisStr[64];
	AssignTempConstraintName(ent, origNameA, sizeof(origNameA), nameA, sizeof(nameA));
	FormatEx(axisStr, sizeof(axisStr), "%.1f %.1f %.1f",
		hitPos[0] + normal[0] * 32.0,
		hitPos[1] + normal[1] * 32.0,
		hitPos[2] + normal[2] * 32.0);

	int con = CreateEntityByName("phys_hinge");
	if (con == -1)
	{
		RestoreEntityName(ent, origNameA);
		PrintToChat(client, "%s Failed to create Hinge constraint.", CON_TAG);
		return Plugin_Handled;
	}

	DispatchKeyValue(con, "attach1", nameA);
	DispatchKeyValueVector(con, "origin", hitPos);
	DispatchKeyValue(con, "hingeaxis", axisStr);
	DispatchSpawn(con);
	ActivateEntity(con);
	RestoreEntityName(ent, origNameA);

	g_Constraints[client][slot].active = true;
	g_Constraints[client][slot].kind = Constraint_Hinge;
	g_Constraints[client][slot].entARef = EntIndexToEntRef(ent);
	g_Constraints[client][slot].entBRef = INVALID_ENT_REFERENCE;
	g_Constraints[client][slot].hingeEntRef = ToEntRefSafe(con);
	g_Constraints[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.9, 95);
	PrintToChat(client, "%s Pinned prop on a spinning \x0755FF55Hinge\x01!", CON_TAG);
	return Plugin_Handled;
}

// =========================================================================
// 20 Hz Real Physics Solver: Thrusters, Weight-Scaled Balloons, Welds, Ropes, Springs
// =========================================================================

public Action Timer_ContraptionTick(Handle timer)
{
	if (!AreContraptionsAllowed())
		return Plugin_Continue;

	static int s_beamTick = 0;
	s_beamTick++;
	bool drawBeams = (s_beamTick % 2 == 0);

	float posA[3], posB[3], angA[3], fFwd[3], fRight[3], fUp[3];

	// Track which target props already had balloon lift applied this tick (so multi-balloon math runs once per prop)
	int liftedTargets[64];
	int liftedCount = 0;

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!IsClientInGame(owner))
			continue;

		// 1. LOCAL-SPACE ROCKET THRUSTERS (rotates dynamically with the prop!)
		for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++)
		{
			if (!g_Thrusters[owner][t].active)
				continue;

			int target = EntRefToEntIndex(g_Thrusters[owner][t].targetRef);
			if (target == INVALID_ENT_REFERENCE || !IsValidEntity(target))
			{
				ClearThrusterSlot(owner, t);
				continue;
			}

			if (!g_bThrustersFiring[owner])
				continue;

			AcceptEntityInput(target, "EnableMotion");
			AcceptEntityInput(target, "Wake");

			GetEntPropVector(target, Prop_Send, "m_angRotation", angA);
			GetAngleVectors(angA, fFwd, fRight, fUp);

			float ld[3], worldDir[3];
			ld = g_Thrusters[owner][t].localDir;
			worldDir[0] = ld[0] * fFwd[0] + ld[1] * fRight[0] + ld[2] * fUp[0];
			worldDir[1] = ld[0] * fFwd[1] + ld[1] * fRight[1] + ld[2] * fUp[1];
			worldDir[2] = ld[0] * fFwd[2] + ld[1] * fRight[2] + ld[2] * fUp[2];
			NormalizeVector(worldDir, worldDir);

			float step = g_cvThrustForce.FloatValue * 0.05;
			// Apply real Havok velocity impulse via VScript using true GetPhysVelocity() speed cap
			char vCode[160];
			FormatEx(vCode, sizeof(vCode),
				"if(self.GetPhysVelocity().Length()<1600.0) self.ApplyAbsVelocityImpulse(Vector(%.1f,%.1f,%.1f))",
				worldDir[0] * step, worldDir[1] * step, worldDir[2] * step);
			SetVariantString(vCode);
			AcceptEntityInput(target, "RunScriptCode");

			// 0-edict TempEnt thruster flame exhaust (sparks + smoke + orange afterburner dlight)
			if (drawBeams)
			{
				int vis = EntRefToEntIndex(g_Thrusters[owner][t].visualRef);
				if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
				{
					float visPos[3], exhDir[3];
					GetEntPropVector(vis, Prop_Data, "m_vecAbsOrigin", visPos);
					exhDir[0] = -worldDir[0];
					exhDir[1] = -worldDir[1];
					exhDir[2] = -worldDir[2];

					int tDim = g_Thrusters[owner][t].dim;
					TE_SetupSparks(visPos, exhDir, 2, 2);
					TE_SendToDim(tDim);

					if (g_iSmokeSprite > 0)
					{
						TE_SetupSmoke(visPos, g_iSmokeSprite, 1.3, 24);
						TE_SendToDim(tDim);
					}

					if (g_iGlowSprite > 0)
					{
						TE_SetupGlowSprite(visPos, g_iGlowSprite, 0.16, 0.75, 255);
						TE_SendToDim(tDim);
					}

					TE_Start("Dynamic Light");
					TE_WriteVector("m_vecOrigin", visPos);
					TE_WriteNum("r", 255);
					TE_WriteNum("g", 125);
					TE_WriteNum("b", 20);
					TE_WriteNum("exponent", 7);
					TE_WriteFloat("m_fRadius", 220.0);
					TE_WriteFloat("m_fTime", 0.25);
					TE_WriteFloat("m_fDecay", 350.0);
					TE_SendToDim(tDim);
				}
			}
		}

		// 2. WEIGHT-SCALED & TETHERED HELIUM BALLOONS (always float ABOVE prop, never lift frozen/static props)
		bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsMotionEnabled") == FeatureStatus_Available);
		float nowTime = GetGameTime();

		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			if (!g_Balloons[owner][b].active)
				continue;

			int target = EntRefToEntIndex(g_Balloons[owner][b].targetRef);
			int bal = EntRefToEntIndex(g_Balloons[owner][b].balloonRef);
			if (target == INVALID_ENT_REFERENCE || !IsValidEntity(target) || bal == INVALID_ENT_REFERENCE || !IsValidEntity(bal))
			{
				ClearBalloonSlot(owner, b);
				continue;
			}

			GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", posA);

			bool tgtHeld = (HasEntProp(target, Prop_Send, "moveparent") && GetEntPropEnt(target, Prop_Send, "moveparent") != -1);
			bool tgtFrozen = IsPropFrozen(target, hasVPhys);

			// Apply weight-scaled lift to unfrozen, unheld physics props (and their welded assembly!) ONCE per tick
			bool alreadyLifted = false;
			for (int k = 0; k < liftedCount; k++)
			{
				if (liftedTargets[k] == target) { alreadyLifted = true; break; }
			}
			if (!alreadyLifted && liftedCount < sizeof(liftedTargets))
			{
				int wGroup[16];
				int wCount = CollectWeldedGroup(target, wGroup, sizeof(wGroup));
				int totalBalloons = 0;
				int totalNeeded = 0;

				for (int g = 0; g < wCount; g++)
				{
					if (liftedCount < sizeof(liftedTargets))
						liftedTargets[liftedCount++] = wGroup[g];
					totalBalloons += CountBalloonsOnTarget(wGroup[g]);
					totalNeeded += GetBalloonsNeededForProp(wGroup[g]);
				}
				// Never require more balloons than a single player is allowed to spawn
				if (totalNeeded > MAX_BALLOONS_PER_PLAYER)
					totalNeeded = MAX_BALLOONS_PER_PLAYER;

				if (!tgtHeld && !tgtFrozen && totalBalloons >= totalNeeded)
				{
					float targetRise = ClampFloat(90.0 + float(totalBalloons - totalNeeded) * 35.0, 90.0, 175.0);
					char bCode[256];
					FormatEx(bCode, sizeof(bCode),
						"local v=self.GetPhysVelocity();local dz=(%.1f-v.z)*0.55+42.0;if(dz>110.0)dz=110.0;else if(dz < -40.0)dz=-40.0;self.ApplyAbsVelocityImpulse(Vector(-v.x*0.03,-v.y*0.03,dz))",
						targetRise);
					for (int g = 0; g < wCount; g++)
					{
						int ge = wGroup[g];
						bool gHeld = (HasEntProp(ge, Prop_Send, "moveparent") && GetEntPropEnt(ge, Prop_Send, "moveparent") != -1);
						if (!gHeld && !IsPropFrozen(ge, hasVPhys))
						{
							AcceptEntityInput(ge, "Wake");
							SetVariantString(bCode);
							AcceptEntityInput(ge, "RunScriptCode");
						}
					}
				}
			}

			// Balloon position is now tracked smoothly at 66.7 Hz in OnGameFrame() (zero flicker!).
			if (drawBeams && g_iBeamSprite != -1)
			{
				GetEntPropVector(target, Prop_Data, "m_angAbsRotation", angA);
				GetAngleVectors(angA, fFwd, fRight, fUp);
				float la[3], anchorWorld[3];
				la = g_Balloons[owner][b].localAnchor;
				anchorWorld[0] = posA[0] + la[0] * fFwd[0] + la[1] * fRight[0] + la[2] * fUp[0];
				anchorWorld[1] = posA[1] + la[0] * fFwd[1] + la[1] * fRight[1] + la[2] * fUp[1];
				anchorWorld[2] = posA[2] + la[0] * fFwd[2] + la[1] * fRight[2] + la[2] * fUp[2];

				GetEntPropVector(bal, Prop_Data, "m_vecAbsOrigin", posB);
				int col[4] = { 235, 235, 245, 220 };
				TE_Start("BeamPoints");
				TE_WriteVector("m_vecStartPoint", anchorWorld);
				TE_WriteVector("m_vecEndPoint", posB);
				TE_WriteNum("m_nModelIndex", g_iBeamSprite);
				TE_WriteNum("m_nHaloIndex", 0);
				TE_WriteNum("m_nStartFrame", 0);
				TE_WriteNum("m_nFrameRate", 0);
				TE_WriteFloat("m_fLife", 0.22);
				TE_WriteFloat("m_fWidth", 1.2);
				TE_WriteFloat("m_fEndWidth", 1.2);
				TE_WriteFloat("m_fAmplitude", 0.0);
				TE_WriteNum("r", col[0]);
				TE_WriteNum("g", col[1]);
				TE_WriteNum("b", col[2]);
				TE_WriteNum("a", col[3]);
				TE_WriteNum("m_nSpeed", 0);
				TE_WriteNum("m_nFadeLength", 0);
				TE_WriteNum("m_nFlags", FBEAM_SOLID);
				TE_SendToDim(g_Balloons[owner][b].dim);
			}
		}

		// 2b. GMOD HOVERBALLS (smoothly lock unfrozen prop at targetZ altitude)
		if (g_bHoverballsActive[owner])
		{
			int hoveredTargets[16];
			int hoveredCount = 0;

			for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
			{
				if (!g_Hoverballs[owner][h].active)
					continue;

				int target = EntRefToEntIndex(g_Hoverballs[owner][h].targetRef);
				if (target == INVALID_ENT_REFERENCE || !IsValidEntity(target))
				{
					ClearHoverballSlot(owner, h);
					continue;
				}

				bool done = false;
				for (int k = 0; k < hoveredCount; k++)
				{
					if (hoveredTargets[k] == target) { done = true; break; }
				}
				if (done) continue;

				int wGroup[16];
				int wCount = CollectWeldedGroup(target, wGroup, sizeof(wGroup));
				for (int g = 0; g < wCount; g++)
				{
					if (hoveredCount < sizeof(hoveredTargets))
						hoveredTargets[hoveredCount++] = wGroup[g];
				}

				bool tgtHeld = (HasEntProp(target, Prop_Send, "moveparent") && GetEntPropEnt(target, Prop_Send, "moveparent") != -1);
				bool tgtFrozen = IsPropFrozen(target, hasVPhys);
				if (tgtHeld || tgtFrozen)
					continue;

				GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", posA);

				float zErr = g_Hoverballs[owner][h].targetZ - posA[2];

				// Smooth Havok PID hover + angular spin damping applied across the entire welded group!
				float desiredZ = ClampFloat(zErr * 2.8, -135.0, 135.0);

				// Keep each SetVariantString well under Source's 255-byte variant_t limit!
				char hCode[200];
				FormatEx(hCode, sizeof(hCode),
					"local v=self.GetPhysVelocity();local d=(%.0f-v.z)*0.65+42;if(d>130)d=130;if(d < -60)d=-60;self.ApplyAbsVelocityImpulse(Vector(-v.x*0.08,-v.y*0.08,d))",
					desiredZ);

				for (int g = 0; g < wCount; g++)
				{
					int ge = wGroup[g];
					bool gHeld = (HasEntProp(ge, Prop_Send, "moveparent") && GetEntPropEnt(ge, Prop_Send, "moveparent") != -1);
					if (!gHeld && !IsPropFrozen(ge, hasVPhys))
					{
						AcceptEntityInput(ge, "Wake");
						SetVariantString(hCode);
						AcceptEntityInput(ge, "RunScriptCode");
						SetVariantString("local a=self.GetPhysAngularVelocity();self.SetPhysAngularVelocity(Vector(a.x*0.65,a.y*0.65,a.z*0.8))");
						AcceptEntityInput(ge, "RunScriptCode");
					}
				}

				// Smoothly lift any player standing on top of any prop in the rising hoverball platform
				if (desiredZ > 8.0)
				{
					for (int p = 1; p <= MaxClients; p++)
					{
						if (!IsClientInGame(p) || !IsPlayerAlive(p))
							continue;
						int groundEnt = GetEntPropEnt(p, Prop_Send, "m_hGroundEntity");
						bool onGroup = false;
						for (int g = 0; g < wCount; g++)
						{
							if (groundEnt == wGroup[g]) { onGroup = true; break; }
						}
						if (onGroup)
						{
							float pVel[3];
							GetEntPropVector(p, Prop_Data, "m_vecAbsVelocity", pVel);
							if (pVel[2] < desiredZ)
							{
								pVel[2] = desiredZ;
								TeleportEntity(p, NULL_VECTOR, NULL_VECTOR, pVel);
							}
						}
					}
				}

				// 0-edict cyan repulsor pulse ring under active hoverball
				if (drawBeams && g_iBeamSprite != -1)
				{
					int hVis = EntRefToEntIndex(g_Hoverballs[owner][h].visualRef);
					if (hVis != INVALID_ENT_REFERENCE && IsValidEntity(hVis))
					{
						float hPos[3];
						GetEntPropVector(hVis, Prop_Data, "m_vecAbsOrigin", hPos);
						hPos[2] -= 6.0;
						int hCol[4] = { 60, 225, 255, 200 };
						TE_SetupBeamRingPoint(hPos, 6.0, 26.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.22, 2.0, 0.0, hCol, 10, FBEAM_FADEOUT);
						TE_SendToDim(g_Hoverballs[owner][h].dim);
					}
				}
			}
		}

		// 2c. PROP-MOUNTED ROCKET POD TURRETS (fire real TF2 rockets in the prop's live rotated aim direction!)
		if (g_bTurretsFiring[owner])
		{
			for (int tu = 0; tu < MAX_TURRETS_PER_PLAYER; tu++)
			{
				if (!g_Turrets[owner][tu].active)
					continue;

				int target = EntRefToEntIndex(g_Turrets[owner][tu].targetRef);
				if (target == INVALID_ENT_REFERENCE || !IsValidEntity(target))
				{
					ClearTurretSlot(owner, tu);
					continue;
				}

				if (nowTime < g_Turrets[owner][tu].nextFireAt)
					continue;
				g_Turrets[owner][tu].nextFireAt = nowTime + 1.15;

				FirePropTurretRocket(owner, target, tu);
			}
		}

		// 3. NATIVE HAVOK CONSTRAINTS (Welds, Ropes, Springs, Hinges) — visuals & freeze-sync only!
		for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++)
		{
			if (!g_Constraints[owner][c].active)
				continue;

			int entA = EntRefToEntIndex(g_Constraints[owner][c].entARef);
			int conEnt = EntRefToEntIndex(g_Constraints[owner][c].hingeEntRef);
			bool weldTemp = (g_Constraints[owner][c].kind == Constraint_Weld && g_Constraints[owner][c].weldTempParented);
			if (entA == INVALID_ENT_REFERENCE || !IsValidEntity(entA) || (!weldTemp && (conEnt == INVALID_ENT_REFERENCE || !IsValidEntity(conEnt))))
			{
				ClearConstraintSlot(owner, c);
				continue;
			}

			if (g_Constraints[owner][c].kind == Constraint_Hinge)
				continue;

			int entB = EntRefToEntIndex(g_Constraints[owner][c].entBRef);
			if (entB == INVALID_ENT_REFERENCE || !IsValidEntity(entB))
			{
				ClearConstraintSlot(owner, c);
				continue;
			}

			bool aHeld = (HasEntProp(entA, Prop_Send, "moveparent") && GetEntPropEnt(entA, Prop_Send, "moveparent") != -1);
			bool bHeld = (HasEntProp(entB, Prop_Send, "moveparent") && GetEntPropEnt(entB, Prop_Send, "moveparent") != -1);

			if (g_Constraints[owner][c].kind == Constraint_Weld)
			{
				if (weldTemp)
				{
					// While temporarily parented for PhysGun carry/rotate, watch until the held parent is released
					int parentEnt = g_Constraints[owner][c].weldChildIsB ? entA : entB;
					int childEnt  = g_Constraints[owner][c].weldChildIsB ? entB : entA;
					bool parentStillHeld = (HasEntProp(parentEnt, Prop_Send, "moveparent") && GetEntPropEnt(parentEnt, Prop_Send, "moveparent") != -1);

					if (!parentStillHeld)
					{
						AcceptEntityInput(childEnt, "ClearParent");
						g_Constraints[owner][c].weldTempParented = false;

						// Match child's frozen state to the released parent so MOUSE2-freezing freezes both cleanly
						bool parentFrozen = IsPropFrozen(parentEnt, hasVPhys);
						if (parentFrozen)
						{
							if (hasVPhys && Phys_IsPhysicsObject(childEnt))
							{
								Phys_EnableCollisions(childEnt, false);
								Phys_EnableGravity(childEnt, false);
								Phys_EnableDrag(childEnt, false);
								Phys_EnableMotion(childEnt, false);
							}
							AcceptEntityInput(childEnt, "DisableMotion");
						}
						else
						{
							SetEntityMoveType(childEnt, MOVETYPE_VPHYSICS);
							if (hasVPhys && Phys_IsPhysicsObject(childEnt))
							{
								Phys_EnableCollisions(childEnt, true);
								Phys_EnableGravity(childEnt, true);
								Phys_EnableDrag(childEnt, true);
								Phys_EnableMotion(childEnt, true);
							}
							AcceptEntityInput(childEnt, "EnableMotion");
							AcceptEntityInput(childEnt, "Wake");
						}

						// Re-bind fresh native Havok phys_constraint at the new relative position & rotation!
						int newCon = CreateHavokWeld(entA, entB);
						g_Constraints[owner][c].hingeEntRef = ToEntRefSafe(newCon);
					}
				}
				else if (aHeld && !bHeld)
				{
					// Temporarily parent entB -> entA while PhysGun carries/rotates entA (zero ground clipping, never unwelds!)
					SafeKillEntRef(g_Constraints[owner][c].hingeEntRef);
					g_Constraints[owner][c].hingeEntRef = INVALID_ENT_REFERENCE;
					if (hasVPhys && Phys_IsPhysicsObject(entB))
						Phys_EnableMotion(entB, false);
					AcceptEntityInput(entB, "DisableMotion");
					SetVariantString("!activator");
					AcceptEntityInput(entB, "SetParent", entA);
					g_Constraints[owner][c].weldTempParented = true;
					g_Constraints[owner][c].weldChildIsB = true;
				}
				else if (bHeld && !aHeld)
				{
					// Temporarily parent entA -> entB while PhysGun carries/rotates entB
					SafeKillEntRef(g_Constraints[owner][c].hingeEntRef);
					g_Constraints[owner][c].hingeEntRef = INVALID_ENT_REFERENCE;
					if (hasVPhys && Phys_IsPhysicsObject(entA))
						Phys_EnableMotion(entA, false);
					AcceptEntityInput(entA, "DisableMotion");
					SetVariantString("!activator");
					AcceptEntityInput(entA, "SetParent", entB);
					g_Constraints[owner][c].weldTempParented = true;
					g_Constraints[owner][c].weldChildIsB = false;
				}
				else if (!aHeld && !bHeld && hasVPhys && Phys_IsPhysicsObject(entA) && Phys_IsPhysicsObject(entB))
				{
					// Sync frozen state if Prop A is frozen/unfrozen while not held
					bool aFrozen = IsPropFrozen(entA, hasVPhys);
					bool bFrozen = IsPropFrozen(entB, hasVPhys);
					if (aFrozen && !bFrozen)
					{
						Phys_EnableCollisions(entB, false);
						Phys_EnableGravity(entB, false);
						Phys_EnableDrag(entB, false);
						Phys_EnableMotion(entB, false);
						AcceptEntityInput(entB, "DisableMotion");
					}
					else if (!aFrozen && bFrozen)
					{
						SetEntityMoveType(entB, MOVETYPE_VPHYSICS);
						Phys_EnableCollisions(entB, true);
						Phys_EnableGravity(entB, true);
						Phys_EnableDrag(entB, true);
						Phys_EnableMotion(entB, true);
						AcceptEntityInput(entB, "EnableMotion");
						AcceptEntityInput(entB, "Wake");
					}
				}
			}
			else
			{
				if (aHeld && !bHeld && !IsPropFrozen(entB, hasVPhys))
					AcceptEntityInput(entB, "Wake");
				else if (bHeld && !aHeld && !IsPropFrozen(entA, hasVPhys))
					AcceptEntityInput(entA, "Wake");
			}

			if (g_Constraints[owner][c].kind == Constraint_Rope || g_Constraints[owner][c].kind == Constraint_Spring)
			{
				if (g_iBeamSprite != -1)
				{
					// Transform exact shot-point local anchors into world space so ropes/springs stay pinned
					// to the exact bumper/hitch/surface you shot instead of snapping to entity center/front!
					float worldA[3], worldB[3], la[3], lb[3];
					GetEntPropVector(entA, Prop_Data, "m_vecAbsOrigin", posA);
					GetEntPropVector(entA, Prop_Data, "m_angAbsRotation", angA);
					GetAngleVectors(angA, fFwd, fRight, fUp);
					la = g_Constraints[owner][c].localAnchorA;
					worldA[0] = posA[0] + la[0] * fFwd[0] + la[1] * fRight[0] + la[2] * fUp[0];
					worldA[1] = posA[1] + la[0] * fFwd[1] + la[1] * fRight[1] + la[2] * fUp[1];
					worldA[2] = posA[2] + la[0] * fFwd[2] + la[1] * fRight[2] + la[2] * fUp[2];

					GetEntPropVector(entB, Prop_Data, "m_vecAbsOrigin", posB);
					GetEntPropVector(entB, Prop_Data, "m_angAbsRotation", angA);
					GetAngleVectors(angA, fFwd, fRight, fUp);
					lb = g_Constraints[owner][c].localAnchorB;
					worldB[0] = posB[0] + lb[0] * fFwd[0] + lb[1] * fRight[0] + lb[2] * fUp[0];
					worldB[1] = posB[1] + lb[0] * fFwd[1] + lb[1] * fRight[1] + lb[2] * fUp[1];
					worldB[2] = posB[2] + lb[0] * fFwd[2] + lb[1] * fRight[2] + lb[2] * fUp[2];

					if (g_Constraints[owner][c].kind == Constraint_Rope)
					{
						int col[4] = { 225, 185, 110, 235 };
						TE_Start("BeamPoints");
						TE_WriteVector("m_vecStartPoint", worldA);
						TE_WriteVector("m_vecEndPoint", worldB);
						TE_WriteNum("m_nModelIndex", g_iBeamSprite);
						TE_WriteNum("m_nHaloIndex", 0);
						TE_WriteNum("m_nStartFrame", 0);
						TE_WriteNum("m_nFrameRate", 0);
						TE_WriteFloat("m_fLife", 0.085);
						TE_WriteFloat("m_fWidth", 2.0);
						TE_WriteFloat("m_fEndWidth", 2.0);
						TE_WriteFloat("m_fAmplitude", 0.0);
						TE_WriteNum("r", col[0]);
						TE_WriteNum("g", col[1]);
						TE_WriteNum("b", col[2]);
						TE_WriteNum("a", col[3]);
						TE_WriteNum("m_nSpeed", 0);
						TE_WriteNum("m_nFadeLength", 0);
						TE_WriteNum("m_nFlags", FBEAM_SOLID);
						TE_SendToDim(g_Constraints[owner][c].dim);
					}
					else
					{
						int col[4] = { 80, 240, 255, 235 };
						TE_Start("BeamPoints");
						TE_WriteVector("m_vecStartPoint", worldA);
						TE_WriteVector("m_vecEndPoint", worldB);
						TE_WriteNum("m_nModelIndex", g_iBeamSprite);
						TE_WriteNum("m_nHaloIndex", g_iHaloSprite);
						TE_WriteNum("m_nStartFrame", 0);
						TE_WriteNum("m_nFrameRate", 15);
						TE_WriteFloat("m_fLife", 0.085);
						TE_WriteFloat("m_fWidth", 2.2);
						TE_WriteFloat("m_fEndWidth", 2.2);
						TE_WriteFloat("m_fAmplitude", 3.0);
						TE_WriteNum("r", col[0]);
						TE_WriteNum("g", col[1]);
						TE_WriteNum("b", col[2]);
						TE_WriteNum("a", col[3]);
						TE_WriteNum("m_nSpeed", 12);
						TE_WriteNum("m_nFadeLength", 0);
						TE_WriteNum("m_nFlags", FBEAM_SINENOISE);
						TE_SendToDim(g_Constraints[owner][c].dim);
					}
				}
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// 66.7 Hz Smooth Balloon Tracking (Welds/Ropes/Springs are now native Havok!)
// =========================================================================

public void OnGameFrame()
{
	if (!AreContraptionsAllowed())
		return;

	float nowTime = GetGameTime();
	float posA[3], angA[3], fFwd[3], fRight[3], fUp[3];

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!IsClientInGame(owner))
			continue;

		// Smooth 66.7 Hz Balloon tracking (zero up/down flicker!)
		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			if (!g_Balloons[owner][b].active)
				continue;

			int target = EntRefToEntIndex(g_Balloons[owner][b].targetRef);
			int bal = EntRefToEntIndex(g_Balloons[owner][b].balloonRef);
			if (target == INVALID_ENT_REFERENCE || !IsValidEntity(target) || bal == INVALID_ENT_REFERENCE || !IsValidEntity(bal))
				continue;

			GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", posA);
			GetEntPropVector(target, Prop_Data, "m_angAbsRotation", angA);
			GetAngleVectors(angA, fFwd, fRight, fUp);

			float la[3], anchorWorld[3], desiredBal[3], curBal[3], smoothBal[3];
			la = g_Balloons[owner][b].localAnchor;
			anchorWorld[0] = posA[0] + la[0] * fFwd[0] + la[1] * fRight[0] + la[2] * fUp[0];
			anchorWorld[1] = posA[1] + la[0] * fFwd[1] + la[1] * fRight[1] + la[2] * fUp[1];
			anchorWorld[2] = posA[2] + la[0] * fFwd[2] + la[1] * fRight[2] + la[2] * fUp[2];

			float phase = nowTime * 1.8 + float(b) * 1.3;
			desiredBal[0] = anchorWorld[0] + Sine(phase) * 5.0;
			desiredBal[1] = anchorWorld[1] + Cosine(phase * 0.85) * 5.0;
			desiredBal[2] = anchorWorld[2] + g_Balloons[owner][b].ropeLen;

			GetEntPropVector(bal, Prop_Data, "m_vecAbsOrigin", curBal);
			smoothBal[0] = curBal[0] + (desiredBal[0] - curBal[0]) * 0.35;
			smoothBal[1] = curBal[1] + (desiredBal[1] - curBal[1]) * 0.35;
			smoothBal[2] = curBal[2] + (desiredBal[2] - curBal[2]) * 0.35;

			TeleportEntity(bal, smoothBal, NULL_VECTOR, NULL_VECTOR);
		}
	}
}

// =========================================================================
// 4. GMod Hoverballs (!hoverball / !hoverup / !hoverdown) & Prop Rocket Pods (!turret / !turrets)
// =========================================================================

int CountHoverballs(int owner)
{
	int count = 0;
	for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
	{
		if (!g_Hoverballs[owner][h].active) continue;
		int tgt = EntRefToEntIndex(g_Hoverballs[owner][h].targetRef);
		if (tgt == INVALID_ENT_REFERENCE || !IsValidEntity(tgt)) { ClearHoverballSlot(owner, h); continue; }
		count++;
	}
	return count;
}

int CountTurrets(int owner)
{
	int count = 0;
	for (int tu = 0; tu < MAX_TURRETS_PER_PLAYER; tu++)
	{
		if (!g_Turrets[owner][tu].active) continue;
		int tgt = EntRefToEntIndex(g_Turrets[owner][tu].targetRef);
		if (tgt == INVALID_ENT_REFERENCE || !IsValidEntity(tgt)) { ClearTurretSlot(owner, tu); continue; }
		count++;
	}
	return count;
}

public Action Command_Hoverball(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	if (CountHoverballs(client) >= MAX_HOVERBALLS_PER_PLAYER)
	{
		PrintToChat(client, "%s Maximum Hoverballs (%d) reached! Use \x03!contraption\x01 to clear.", CON_TAG, MAX_HOVERBALLS_PER_PLAYER);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
	{
		if (!g_Hoverballs[client][h].active) { slot = h; break; }
	}
	if (slot == -1) return Plugin_Handled;

	float hitPos[3], normal[3];
	int target = TraceAimPhysicsProp(client, hitPos, normal);
	if (target == -1)
		return Plugin_Handled;

	int vis = CreateEntityByName("prop_dynamic_override");
	if (vis != -1)
	{
		DispatchKeyValue(vis, "model", MODEL_BALLOON);
		DispatchKeyValue(vis, "solid", "0");
		DispatchKeyValueVector(vis, "origin", hitPos);
		DispatchSpawn(vis);
		ActivateEntity(vis);
		SetEntPropFloat(vis, Prop_Send, "m_flModelScale", 0.45);
		SetEntityRenderMode(vis, RENDER_TRANSCOLOR);
		SetEntityRenderColor(vis, 40, 235, 255, 255);
		SetVariantString("!activator");
		AcceptEntityInput(vis, "SetParent", target, vis);
		Dim_TagEntityToClient(vis, client);
	}

	float propPos[3];
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", propPos);

	g_Hoverballs[client][slot].active = true;
	g_Hoverballs[client][slot].targetRef = EntIndexToEntRef(target);
	g_Hoverballs[client][slot].visualRef = (vis != -1) ? EntIndexToEntRef(vis) : INVALID_ENT_REFERENCE;
	g_Hoverballs[client][slot].targetZ = propPos[2];
	g_Hoverballs[client][slot].dim = GetClientDimSafe(client);
	g_bHoverballsActive[client] = true;

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 135);
	bool hasVPhys = (GetFeatureStatus(FeatureType_Native, "Phys_IsMotionEnabled") == FeatureStatus_Available);
	if (IsPropFrozen(target, hasVPhys))
		PrintToChat(client, "%s Attached \x0733EEFFHoverball\x01 (prop is frozen — unfreeze with Physics Gun when ready to hover!).", CON_TAG);
	else
		PrintToChat(client, "%s Attached \x0733EEFFHoverball\x01! Use \x03!hoverup\x01 / \x03!hoverdown\x01 (or Right-Click) to adjust altitude.", CON_TAG);
	return Plugin_Handled;
}

public Action Command_HoverUp(int client, int args)
{
	if (!ValidateCommandPrecheck(client)) return Plugin_Handled;
	int changed = 0;
	for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
	{
		if (g_Hoverballs[client][h].active)
		{
			g_Hoverballs[client][h].targetZ += 80.0;
			changed++;
		}
	}
	if (changed > 0)
	{
		EmitSoundToClient(client, SOUND_TOGGLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7, 120);
		PrintToChat(client, "%s Raised %d Hoverball(s) by \x0755FF55+80 HU\x01.", CON_TAG, changed);
	}
	return Plugin_Handled;
}

public Action Command_HoverDown(int client, int args)
{
	if (!ValidateCommandPrecheck(client)) return Plugin_Handled;
	int changed = 0;
	for (int h = 0; h < MAX_HOVERBALLS_PER_PLAYER; h++)
	{
		if (g_Hoverballs[client][h].active)
		{
			g_Hoverballs[client][h].targetZ -= 80.0;
			changed++;
		}
	}
	if (changed > 0)
	{
		EmitSoundToClient(client, SOUND_TOGGLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7, 85);
		PrintToChat(client, "%s Lowered %d Hoverball(s) by \x07FFAA33-80 HU\x01.", CON_TAG, changed);
	}
	return Plugin_Handled;
}

public Action Command_Turret(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	if (CountTurrets(client) >= MAX_TURRETS_PER_PLAYER)
	{
		PrintToChat(client, "%s Maximum Rocket Pods (%d) reached! Use \x03!contraption\x01 to clear.", CON_TAG, MAX_TURRETS_PER_PLAYER);
		return Plugin_Handled;
	}

	int slot = -1;
	for (int tu = 0; tu < MAX_TURRETS_PER_PLAYER; tu++)
	{
		if (!g_Turrets[client][tu].active) { slot = tu; break; }
	}
	if (slot == -1) return Plugin_Handled;

	float hitPos[3], normal[3];
	int target = TraceAimPhysicsProp(client, hitPos, normal);
	if (target == -1)
		return Plugin_Handled;

	float eyeAng[3], fireDir[3], propOrigin[3], propAng[3], pFwd[3], pRight[3], pUp[3], hitDiff[3];
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fireDir, NULL_VECTOR, NULL_VECTOR);
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", propOrigin);
	GetEntPropVector(target, Prop_Data, "m_angAbsRotation", propAng);
	GetAngleVectors(propAng, pFwd, pRight, pUp);
	SubtractVectors(hitPos, propOrigin, hitDiff);

	int vis = CreateEntityByName("prop_dynamic_override");
	if (vis != -1)
	{
		DispatchKeyValue(vis, "model", MODEL_TURRET);
		DispatchKeyValue(vis, "solid", "0");
		DispatchKeyValueVector(vis, "origin", hitPos);
		DispatchKeyValueVector(vis, "angles", eyeAng);
		DispatchSpawn(vis);
		ActivateEntity(vis);
		SetEntPropFloat(vis, Prop_Send, "m_flModelScale", 0.55);
		SetVariantString("!activator");
		AcceptEntityInput(vis, "SetParent", target, vis);
		Dim_TagEntityToClient(vis, client);
	}

	g_Turrets[client][slot].active = true;
	g_Turrets[client][slot].targetRef = EntIndexToEntRef(target);
	g_Turrets[client][slot].visualRef = (vis != -1) ? EntIndexToEntRef(vis) : INVALID_ENT_REFERENCE;
	g_Turrets[client][slot].localPos[0] = GetVectorDotProduct(hitDiff, pFwd);
	g_Turrets[client][slot].localPos[1] = GetVectorDotProduct(hitDiff, pRight);
	g_Turrets[client][slot].localPos[2] = GetVectorDotProduct(hitDiff, pUp);
	g_Turrets[client][slot].localDir[0] = GetVectorDotProduct(fireDir, pFwd);
	g_Turrets[client][slot].localDir[1] = GetVectorDotProduct(fireDir, pRight);
	g_Turrets[client][slot].localDir[2] = GetVectorDotProduct(fireDir, pUp);
	g_Turrets[client][slot].nextFireAt = GetGameTime() + 0.5;
	g_Turrets[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.9, 100);
	PrintToChat(client, "%s Mounted \x07FF5533Rocket Pod Turret\x01! Aimed along your crosshair — type \x03!turrets\x01 (or RMB in Tool Gun) to fire!", CON_TAG);
	return Plugin_Handled;
}

public Action Command_ToggleTurrets(int client, int args)
{
	if (!ValidateCommandPrecheck(client))
		return Plugin_Handled;

	if (CountTurrets(client) == 0)
	{
		PrintToChat(client, "%s You have no mounted Rocket Pods! Aim at a physics prop and use \x03!turret\x01 first.", CON_TAG);
		return Plugin_Handled;
	}

	g_bTurretsFiring[client] = !g_bTurretsFiring[client];
	EmitSoundToClient(client, SOUND_TOGGLE, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, g_bTurretsFiring[client] ? 120 : 80);
	PrintToChat(client, "%s Prop Rocket Pods: %s", CON_TAG, g_bTurretsFiring[client] ? "\x0755FF55FIRING!\x01" : "\x07FF5555OFF\x01");
	return Plugin_Handled;
}

public bool TraceFilter_ExcludeClient(int entity, int contentsMask, any client)
{
	return (entity != client && IsEntInClientDim(client, entity));
}

void FirePropTurretRocket(int owner, int target, int slot)
{
	if (!IsClientInGame(owner))
		return;

	float propPos[3], propAng[3], fFwd[3], fRight[3], fUp[3];
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", propPos);
	GetEntPropVector(target, Prop_Data, "m_angAbsRotation", propAng);
	GetAngleVectors(propAng, fFwd, fRight, fUp);

	float lp[3], basePos[3], worldPos[3], worldDir[3], fireAng[3], vel[3];
	lp = g_Turrets[owner][slot].localPos;

	basePos[0] = propPos[0] + lp[0] * fFwd[0] + lp[1] * fRight[0] + lp[2] * fUp[0];
	basePos[1] = propPos[1] + lp[0] * fFwd[1] + lp[1] * fRight[1] + lp[2] * fUp[1];
	basePos[2] = propPos[2] + lp[0] * fFwd[2] + lp[1] * fRight[2] + lp[2] * fUp[2] + 18.0;

	// Actively track the owner's live crosshair aim point!
	float eyePos[3], eyeAng[3], aimEnd[3];
	GetClientEyePosition(owner, eyePos);
	GetClientEyeAngles(owner, eyeAng);
	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_ExcludeClient, owner);
	if (TR_DidHit(tr))
	{
		TR_GetEndPosition(aimEnd, tr);
	}
	else
	{
		float eyeFwd[3];
		GetAngleVectors(eyeAng, eyeFwd, NULL_VECTOR, NULL_VECTOR);
		aimEnd[0] = eyePos[0] + eyeFwd[0] * 4096.0;
		aimEnd[1] = eyePos[1] + eyeFwd[1] * 4096.0;
		aimEnd[2] = eyePos[2] + eyeFwd[2] * 4096.0;
	}
	delete tr;

	SubtractVectors(aimEnd, basePos, worldDir);
	if (GetVectorLength(worldDir) < 8.0)
	{
		GetAngleVectors(eyeAng, worldDir, NULL_VECTOR, NULL_VECTOR);
	}
	NormalizeVector(worldDir, worldDir);

	worldPos[0] = basePos[0] + worldDir[0] * 34.0;
	worldPos[1] = basePos[1] + worldDir[1] * 34.0;
	worldPos[2] = basePos[2] + worldDir[2] * 34.0;

	GetVectorAngles(worldDir, fireAng);
	vel[0] = worldDir[0] * 1350.0;
	vel[1] = worldDir[1] * 1350.0;
	vel[2] = worldDir[2] * 1350.0;

	int rocket = CreateEntityByName("tf_projectile_rocket");
	if (rocket == -1)
		return;

	int team = GetClientTeam(owner);
	SetEntProp(rocket, Prop_Send, "m_iTeamNum", team);
	SetEntPropEnt(rocket, Prop_Send, "m_hOwnerEntity", owner);
	if (HasEntProp(rocket, Prop_Data, "m_flDamage"))
		SetEntPropFloat(rocket, Prop_Data, "m_flDamage", 75.0);
	else if (HasEntProp(rocket, Prop_Send, "m_flDamage"))
		SetEntPropFloat(rocket, Prop_Send, "m_flDamage", 75.0);
	DispatchSpawn(rocket);
	ActivateEntity(rocket);
	if (LibraryExists("dimensions"))
		Dim_SetEntityDimension(rocket, g_Turrets[owner][slot].dim);

	TeleportEntity(rocket, worldPos, fireAng, vel);
	EmitSoundToDim(g_Turrets[owner][slot].dim, SOUND_TURRET_FIRE, target, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.75, GetRandomInt(95, 115));
}

// =========================================================================
// Dimension-Isolated Sound & TE Helpers
// =========================================================================

void TE_SendToDim(int dim)
{
	int clients[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && (!LibraryExists("dimensions") || Dim_GetClientDimension(i) == dim))
			clients[count++] = i;
	}
	if (count > 0)
		TE_Send(clients, count);
}

void EmitSoundToDim(int dim, const char[] sample, int entity, int channel, int level, float volume, int pitch)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && (!LibraryExists("dimensions") || Dim_GetClientDimension(i) == dim))
			EmitSoundToClient(i, sample, entity, channel, level, SND_NOFLAGS, volume, pitch);
	}
}
