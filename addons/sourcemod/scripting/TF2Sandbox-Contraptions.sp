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

#define PLUGIN_VERSION "1.1.0"
#define CON_TAG "\x07FFAA00[Contraptions]\x01"

#define MAX_THRUSTERS_PER_PLAYER   6
#define MAX_BALLOONS_PER_PLAYER    6
#define MAX_CONSTRAINTS_PER_PLAYER 8

#define MODEL_THRUSTER "models/props_junk/propanecanister001a.mdl"
#define MODEL_BALLOON  "models/props_gameplay/ball001.mdl"

#define SOUND_ATTACH   "buttons/lever7.wav"
#define SOUND_THRUST   "weapons/flame_thrower_start.wav"
#define SOUND_POP      "physics/rubber/rubber_tire_impact_hard1.wav"
#define SOUND_TOGGLE   "buttons/button14.wav"

#define MAX_AIM_RANGE  480.0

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
	int thrusterRef;     // native Source phys_thruster entity
	int flameRef;        // parented info_particle_system (when firing)
	int dim;
}

enum struct BalloonEntry
{
	bool active;
	int targetRef;       // lifted physics prop/vehicle
	int balloonRef;      // floating prop_physics_override ball
	int constraintRef;   // native phys_lengthconstraint
	int balThrustRef;    // native upward phys_thruster on balloon
	int tgtThrustRef;    // native upward phys_thruster on target prop
	int dim;
}

enum struct ConstraintEntry
{
	bool active;
	ConstraintKind kind;
	int entARef;
	int entBRef;         // INVALID_ENT_REFERENCE for world hinge
	int constraintRef;   // native phys_constraint / phys_lengthconstraint / phys_spring / phys_hinge
	int dim;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvMaxThrusters;
ConVar g_cvMaxBalloons;
ConVar g_cvMaxConstraints;
ConVar g_cvThrustForce;
ConVar g_cvBalloonLift;

// State
ThrusterEntry g_Thrusters[MAXPLAYERS + 1][MAX_THRUSTERS_PER_PLAYER];
BalloonEntry g_Balloons[MAXPLAYERS + 1][MAX_BALLOONS_PER_PLAYER];
ConstraintEntry g_Constraints[MAXPLAYERS + 1][MAX_CONSTRAINTS_PER_PLAYER];

bool g_bThrustersFiring[MAXPLAYERS + 1];
ConstraintKind g_PendingKind[MAXPLAYERS + 1];
int g_iPendingEntRef[MAXPLAYERS + 1];
float g_fPendingHitPos[MAXPLAYERS + 1][3];
int g_iPropNameSerial = 0;

int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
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
	description = "GMod-style Rocket Thrusters, shootable Helium Balloons, Welds, Ropes, Springs & Hinges using native Source physics entities",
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
	g_cvThrustForce    = CreateConVar("sm_sbcon_thrust_force", "2200.0", "Native phys_thruster force magnitude", FCVAR_NONE, true, 200.0, true, 10000.0);
	g_cvBalloonLift    = CreateConVar("sm_sbcon_balloon_lift", "1400.0", "Upward lift force per helium balloon", FCVAR_NONE, true, 200.0, true, 5000.0);

	RegConsoleCmd("sm_contraption", Command_ContraptionMenu, "Open Sandbox Contraptions menu (Thrusters, Balloons, Welds, Ropes, Hinges)");
	RegConsoleCmd("sm_contraptions", Command_ContraptionMenu, "Open Sandbox Contraptions menu");
	RegConsoleCmd("sm_thruster", Command_Thruster, "Attach a rocket thruster to the physics prop you are aiming at (or !thruster toggle)");
	RegConsoleCmd("sm_thrust", Command_ToggleThrusters, "Toggle all your rocket thrusters ON/OFF");
	RegConsoleCmd("sm_balloon", Command_Balloon, "Tie a shootable helium balloon to the physics prop you are aiming at");
	RegConsoleCmd("sm_weld", Command_Weld, "Weld two physics props together (2-click)");
	RegConsoleCmd("sm_rope", Command_Rope, "Connect two physics props with a rope constraint (2-click)");
	RegConsoleCmd("sm_spring", Command_Spring, "Connect two physics props with a bouncy spring (2-click)");
	RegConsoleCmd("sm_hinge", Command_Hinge, "Pin a physics prop on a spinning hinge axis");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	ResetAllState();
	g_hTickTimer = CreateTimer(0.05, Timer_ContraptionTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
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
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	PrecacheSound(SOUND_ATTACH, true);
	PrecacheSound(SOUND_THRUST, true);
	PrecacheSound(SOUND_POP, true);
	PrecacheSound(SOUND_TOGGLE, true);

	ResetAllState();
	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.05, Timer_ContraptionTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ClearAllClients();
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
// Mode, Entity & Dimension Helpers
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

void EnsureEntityTargetname(int ent, char[] outName, int maxlen)
{
	GetEntPropString(ent, Prop_Data, "m_iName", outName, maxlen);
	if (outName[0] == '\0')
	{
		g_iPropNameSerial++;
		FormatEx(outName, maxlen, "sbcon_ent_%d_%d", ent, g_iPropNameSerial);
		DispatchKeyValue(ent, "targetname", outName);
	}
}

void SafeKillEntRef(int entRef)
{
	if (entRef == INVALID_ENT_REFERENCE)
		return;
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
}

void ResetAllState()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bThrustersFiring[i] = false;
		g_PendingKind[i] = Constraint_None;
		g_iPendingEntRef[i] = INVALID_ENT_REFERENCE;

		for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++)
		{
			g_Thrusters[i][t].active = false;
			g_Thrusters[i][t].targetRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].visualRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].thrusterRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].flameRef = INVALID_ENT_REFERENCE;
			g_Thrusters[i][t].dim = 1;
		}
		for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++)
		{
			g_Balloons[i][b].active = false;
			g_Balloons[i][b].targetRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].balloonRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].constraintRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].balThrustRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].tgtThrustRef = INVALID_ENT_REFERENCE;
			g_Balloons[i][b].dim = 1;
		}
		for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++)
		{
			g_Constraints[i][c].active = false;
			g_Constraints[i][c].kind = Constraint_None;
			g_Constraints[i][c].entARef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].entBRef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].constraintRef = INVALID_ENT_REFERENCE;
			g_Constraints[i][c].dim = 1;
		}
	}
}

void ClearThrusterSlot(int owner, int slot)
{
	if (!g_Thrusters[owner][slot].active)
		return;

	SafeKillEntRef(g_Thrusters[owner][slot].flameRef);
	SafeKillEntRef(g_Thrusters[owner][slot].thrusterRef);
	SafeKillEntRef(g_Thrusters[owner][slot].visualRef);

	g_Thrusters[owner][slot].active = false;
	g_Thrusters[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Thrusters[owner][slot].visualRef = INVALID_ENT_REFERENCE;
	g_Thrusters[owner][slot].thrusterRef = INVALID_ENT_REFERENCE;
	g_Thrusters[owner][slot].flameRef = INVALID_ENT_REFERENCE;
}

void ClearBalloonSlot(int owner, int slot)
{
	if (!g_Balloons[owner][slot].active)
		return;

	SafeKillEntRef(g_Balloons[owner][slot].constraintRef);
	SafeKillEntRef(g_Balloons[owner][slot].balThrustRef);
	SafeKillEntRef(g_Balloons[owner][slot].tgtThrustRef);
	SafeKillEntRef(g_Balloons[owner][slot].balloonRef);

	g_Balloons[owner][slot].active = false;
	g_Balloons[owner][slot].targetRef = INVALID_ENT_REFERENCE;
	g_Balloons[owner][slot].balloonRef = INVALID_ENT_REFERENCE;
	g_Balloons[owner][slot].constraintRef = INVALID_ENT_REFERENCE;
	g_Balloons[owner][slot].balThrustRef = INVALID_ENT_REFERENCE;
	g_Balloons[owner][slot].tgtThrustRef = INVALID_ENT_REFERENCE;
}

void ClearConstraintSlot(int owner, int slot)
{
	if (!g_Constraints[owner][slot].active)
		return;

	if (g_Constraints[owner][slot].kind == Constraint_Weld)
	{
		int entB = EntRefToEntIndex(g_Constraints[owner][slot].entBRef);
		if (entB != INVALID_ENT_REFERENCE && entB > MaxClients && IsValidEntity(entB))
		{
			AcceptEntityInput(entB, "ClearParent");
			SetEntityMoveType(entB, MOVETYPE_VPHYSICS);
			SetEntProp(entB, Prop_Data, "m_CollisionGroup", 0);
			AcceptEntityInput(entB, "EnableMotion");
			AcceptEntityInput(entB, "Wake");
		}
	}

	SafeKillEntRef(g_Constraints[owner][slot].constraintRef);

	g_Constraints[owner][slot].active = false;
	g_Constraints[owner][slot].kind = Constraint_None;
	g_Constraints[owner][slot].entARef = INVALID_ENT_REFERENCE;
	g_Constraints[owner][slot].entBRef = INVALID_ENT_REFERENCE;
	g_Constraints[owner][slot].constraintRef = INVALID_ENT_REFERENCE;
}

void ClearClientContraptions(int owner)
{
	for (int t = 0; t < MAX_THRUSTERS_PER_PLAYER; t++) ClearThrusterSlot(owner, t);
	for (int b = 0; b < MAX_BALLOONS_PER_PLAYER; b++) ClearBalloonSlot(owner, b);
	for (int c = 0; c < MAX_CONSTRAINTS_PER_PLAYER; c++) ClearConstraintSlot(owner, c);
	g_bThrustersFiring[owner] = false;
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

	Menu menu = new Menu(Handler_ContraptionMenu);
	menu.SetTitle("Sandbox Contraptions\n(Aim at a physics prop or use Tool Gun!)\n ");

	char buf[96];
	FormatEx(buf, sizeof(buf), "Attach Rocket Thruster (%d/%d) [!thruster]", tc, g_cvMaxThrusters.IntValue);
	menu.AddItem("thruster", buf);

	FormatEx(buf, sizeof(buf), "Toggle Thrusters: %s [!thrust]", g_bThrustersFiring[client] ? "FIRING" : "OFF");
	menu.AddItem("thrust_toggle", buf, (tc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "Attach Helium Balloon (%d/%d) [!balloon]", bc, g_cvMaxBalloons.IntValue);
	menu.AddItem("balloon", buf);

	FormatEx(buf, sizeof(buf), "Weld Two Props (%d/%d) [!weld]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("weld", buf);

	FormatEx(buf, sizeof(buf), "Rope Two Props (%d/%d) [!rope]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("rope", buf);

	FormatEx(buf, sizeof(buf), "Spring Two Props (%d/%d) [!spring]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("spring", buf);

	FormatEx(buf, sizeof(buf), "Pin Spinning Hinge (%d/%d) [!hinge]", cc, g_cvMaxConstraints.IntValue);
	menu.AddItem("hinge", buf);

	menu.AddItem("clear", "Remove All My Contraptions", (tc + bc + cc > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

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
// 1. Native Source Rocket Thrusters (phys_thruster)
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

	// Thrust direction matches the player's exact aim angle so you can angle thrusters any direction!
	float eyeAng[3], thrustDir[3], exhaustDir[3], visAng[3];
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, thrustDir, NULL_VECTOR, NULL_VECTOR);
	exhaustDir[0] = -thrustDir[0];
	exhaustDir[1] = -thrustDir[1];
	exhaustDir[2] = -thrustDir[2];
	GetVectorAngles(exhaustDir, visAng);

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
	g_Thrusters[client][slot].thrusterRef = INVALID_ENT_REFERENCE;
	g_Thrusters[client][slot].flameRef = INVALID_ENT_REFERENCE;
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
	int thruster = EntRefToEntIndex(g_Thrusters[owner][slot].thrusterRef);
	int vis = EntRefToEntIndex(g_Thrusters[owner][slot].visualRef);

	if (firing)
	{
		if (target != INVALID_ENT_REFERENCE && IsValidEntity(target))
		{
			AcceptEntityInput(target, "EnableMotion");
			AcceptEntityInput(target, "Wake");
		}
		if (thruster != INVALID_ENT_REFERENCE && IsValidEntity(thruster))
			AcceptEntityInput(thruster, "Activate");

		if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
		{
			SafeKillEntRef(g_Thrusters[owner][slot].flameRef);

			float pos[3], ang[3];
			GetEntPropVector(vis, Prop_Send, "m_vecOrigin", pos);
			GetEntPropVector(vis, Prop_Send, "m_angRotation", ang);

			int p = CreateEntityByName("info_particle_system");
			if (p != -1)
			{
				DispatchKeyValue(p, "effect_name", "rockettrail");
				DispatchKeyValue(p, "start_active", "1");
				DispatchKeyValueVector(p, "origin", pos);
				DispatchKeyValueVector(p, "angles", ang);
				DispatchSpawn(p);
				ActivateEntity(p);
				SetVariantString("!activator");
				AcceptEntityInput(p, "SetParent", vis, p);
				AcceptEntityInput(p, "Start");
				if (LibraryExists("dimensions"))
					Dim_SetEntityDimension(p, g_Thrusters[owner][slot].dim);
				g_Thrusters[owner][slot].flameRef = EntIndexToEntRef(p);
			}

			EmitSoundToDim(g_Thrusters[owner][slot].dim, SOUND_THRUST, vis, SNDCHAN_AUTO, SNDLEVEL_NORMAL, 0.75, 110);
		}
	}
	else
	{
		if (thruster != INVALID_ENT_REFERENCE && IsValidEntity(thruster))
			AcceptEntityInput(thruster, "Deactivate");
		SafeKillEntRef(g_Thrusters[owner][slot].flameRef);
		g_Thrusters[owner][slot].flameRef = INVALID_ENT_REFERENCE;
	}
}

// =========================================================================
// 2. Shootable Helium Balloons (phys_lengthconstraint + upward phys_thruster)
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
	balPos[0] = hitPos[0];
	balPos[1] = hitPos[1];
	balPos[2] = hitPos[2] + 68.0;

	int bal = CreateEntityByName("prop_physics_override");
	if (bal == -1)
		return Plugin_Handled;

	DispatchKeyValue(bal, "model", MODEL_BALLOON);
	DispatchKeyValue(bal, "massScale", "0.2");
	DispatchKeyValueVector(bal, "origin", balPos);
	DispatchSpawn(bal);
	ActivateEntity(bal);
	SetEntProp(bal, Prop_Data, "m_takedamage", 2);

	int colIdx = GetRandomInt(0, sizeof(g_iBalloonColors) - 1);
	SetEntityRenderMode(bal, RENDER_TRANSCOLOR);
	SetEntityRenderColor(bal, g_iBalloonColors[colIdx][0], g_iBalloonColors[colIdx][1], g_iBalloonColors[colIdx][2], 255);
	Dim_TagEntityToClient(bal, client);

	char tgtName[64], balName[64], balPosStr[64];
	EnsureEntityTargetname(target, tgtName, sizeof(tgtName));
	EnsureEntityTargetname(bal, balName, sizeof(balName));
	FormatEx(balPosStr, sizeof(balPosStr), "%.1f %.1f %.1f", balPos[0], balPos[1], balPos[2]);

	int link = CreateEntityByName("phys_lengthconstraint");
	if (link == -1)
	{
		AcceptEntityInput(bal, "Kill");
		return Plugin_Handled;
	}
	DispatchKeyValue(link, "attach1", tgtName);
	DispatchKeyValue(link, "attach2", balName);
	DispatchKeyValueVector(link, "origin", hitPos);
	DispatchKeyValue(link, "attachpoint", balPosStr);
	DispatchKeyValue(link, "minlength", "0");
	DispatchKeyValue(link, "addlength", "8");
	DispatchSpawn(link);
	ActivateEntity(link);

	// World-up phys_thrusters: flags = 1 (Ignore Pos) | 2 (Start On) | 16 (Apply Force) | 64 (Ignore Mass) = 83
	float upAng[3] = { -90.0, 0.0, 0.0 };
	char balForce[24], tgtForce[24];
	FloatToString(g_cvBalloonLift.FloatValue, balForce, sizeof(balForce));
	FloatToString(g_cvBalloonLift.FloatValue * 0.55, tgtForce, sizeof(tgtForce));

	int balThrust = CreateEntityByName("phys_thruster");
	if (balThrust != -1)
	{
		DispatchKeyValue(balThrust, "attach1", balName);
		DispatchKeyValue(balThrust, "force", balForce);
		DispatchKeyValue(balThrust, "spawnflags", "83");
		DispatchKeyValueVector(balThrust, "origin", balPos);
		DispatchKeyValueVector(balThrust, "angles", upAng);
		DispatchSpawn(balThrust);
		ActivateEntity(balThrust);
		AcceptEntityInput(balThrust, "Activate");
	}

	int tgtThrust = CreateEntityByName("phys_thruster");
	if (tgtThrust != -1)
	{
		DispatchKeyValue(tgtThrust, "attach1", tgtName);
		DispatchKeyValue(tgtThrust, "force", tgtForce);
		DispatchKeyValue(tgtThrust, "spawnflags", "83");
		DispatchKeyValueVector(tgtThrust, "origin", hitPos);
		DispatchKeyValueVector(tgtThrust, "angles", upAng);
		DispatchSpawn(tgtThrust);
		ActivateEntity(tgtThrust);
		AcceptEntityInput(tgtThrust, "Activate");
	}

	AcceptEntityInput(target, "EnableMotion");
	AcceptEntityInput(target, "Wake");
	AcceptEntityInput(bal, "Wake");
	SDKHook(bal, SDKHook_OnTakeDamage, Hook_BalloonTakeDamage);

	g_Balloons[client][slot].active = true;
	g_Balloons[client][slot].targetRef = EntIndexToEntRef(target);
	g_Balloons[client][slot].balloonRef = EntIndexToEntRef(bal);
	g_Balloons[client][slot].constraintRef = EntIndexToEntRef(link);
	g_Balloons[client][slot].balThrustRef = (balThrust != -1) ? EntIndexToEntRef(balThrust) : INVALID_ENT_REFERENCE;
	g_Balloons[client][slot].tgtThrustRef = (tgtThrust != -1) ? EntIndexToEntRef(tgtThrust) : INVALID_ENT_REFERENCE;
	g_Balloons[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 130);
	PrintToChat(client, "%s Tied \x0755FFAAHelium Balloon #%d\x01! Shoot it anytime to pop it.", CON_TAG, slot + 1);
	return Plugin_Handled;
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
// 3. Native Source Constraint Tools (!weld / !rope / !spring / !hinge)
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

	// First click: store Prop A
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

	char nameA[64], nameB[64], posBStr[64], lenStr[24];
	EnsureEntityTargetname(entA, nameA, sizeof(nameA));
	EnsureEntityTargetname(ent, nameB, sizeof(nameB));

	float posA[3];
	posA = g_fPendingHitPos[client];
	float dist = GetVectorDistance(posA, hitPos);
	if (dist < 10.0) dist = 10.0;
	FormatEx(posBStr, sizeof(posBStr), "%.1f %.1f %.1f", hitPos[0], hitPos[1], hitPos[2]);
	FloatToString(dist * 0.85, lenStr, sizeof(lenStr));

	int con = -1;
	if (kind == Constraint_Weld)
	{
		// Disable motion & prop-vs-prop collision on Prop B BEFORE parenting so Havok never launches them!
		AcceptEntityInput(ent, "DisableMotion");
		SetEntityMoveType(ent, MOVETYPE_NONE);
		SetEntProp(ent, Prop_Data, "m_CollisionGroup", 2); // COLLISION_GROUP_DEBRIS (no self-collision with Prop A)
		SetVariantString(nameA);
		AcceptEntityInput(ent, "SetParent");
		con = 0; // no extra entity needed
	}
	else if (kind == Constraint_Rope)
	{
		AcceptEntityInput(entA, "EnableMotion");
		AcceptEntityInput(entA, "Wake");
		AcceptEntityInput(ent, "EnableMotion");
		AcceptEntityInput(ent, "Wake");
		con = CreateEntityByName("phys_lengthconstraint");
		if (con != -1)
		{
			DispatchKeyValue(con, "attach1", nameA);
			DispatchKeyValue(con, "attach2", nameB);
			DispatchKeyValueVector(con, "origin", posA);
			DispatchKeyValue(con, "attachpoint", posBStr);
			DispatchKeyValue(con, "minlength", "0");
			DispatchKeyValue(con, "addlength", "0");
			DispatchSpawn(con);
			ActivateEntity(con);
		}
	}
	else if (kind == Constraint_Spring)
	{
		AcceptEntityInput(entA, "EnableMotion");
		AcceptEntityInput(entA, "Wake");
		AcceptEntityInput(ent, "EnableMotion");
		AcceptEntityInput(ent, "Wake");
		con = CreateEntityByName("phys_spring");
		if (con != -1)
		{
			DispatchKeyValue(con, "attach1", nameA);
			DispatchKeyValue(con, "attach2", nameB);
			DispatchKeyValueVector(con, "origin", posA);
			DispatchKeyValue(con, "springaxis", posBStr);
			DispatchKeyValue(con, "constant", "30");
			DispatchKeyValue(con, "damping", "3.0");
			DispatchKeyValue(con, "relativedamping", "0.2");
			DispatchKeyValue(con, "length", lenStr);
			DispatchSpawn(con);
			ActivateEntity(con);
		}
	}

	if (con == -1)
	{
		PrintToChat(client, "%s Failed to create %s constraint.", CON_TAG, label);
		return Plugin_Handled;
	}

	g_Constraints[client][slot].active = true;
	g_Constraints[client][slot].kind = kind;
	g_Constraints[client][slot].entARef = EntIndexToEntRef(entA);
	g_Constraints[client][slot].entBRef = EntIndexToEntRef(ent);
	g_Constraints[client][slot].constraintRef = (con > 0) ? EntIndexToEntRef(con) : INVALID_ENT_REFERENCE;
	g_Constraints[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.9, 100);
	PrintToChat(client, "%s Created \x0755FF55%s\x01 between the two props!", CON_TAG, label);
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

	char nameA[64], axisStr[64];
	EnsureEntityTargetname(ent, nameA, sizeof(nameA));
	FormatEx(axisStr, sizeof(axisStr), "%.1f %.1f %.1f",
		hitPos[0] + normal[0] * 32.0,
		hitPos[1] + normal[1] * 32.0,
		hitPos[2] + normal[2] * 32.0);

	int con = CreateEntityByName("phys_hinge");
	if (con == -1)
	{
		PrintToChat(client, "%s Failed to create Hinge constraint.", CON_TAG);
		return Plugin_Handled;
	}

	DispatchKeyValue(con, "attach1", nameA);
	DispatchKeyValueVector(con, "origin", hitPos);
	DispatchKeyValue(con, "hingeaxis", axisStr);
	DispatchSpawn(con);
	ActivateEntity(con);

	g_Constraints[client][slot].active = true;
	g_Constraints[client][slot].kind = Constraint_Hinge;
	g_Constraints[client][slot].entARef = EntIndexToEntRef(ent);
	g_Constraints[client][slot].entBRef = INVALID_ENT_REFERENCE;
	g_Constraints[client][slot].constraintRef = EntIndexToEntRef(con);
	g_Constraints[client][slot].dim = GetClientDimSafe(client);

	EmitSoundToClient(client, SOUND_ATTACH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.9, 95);
	PrintToChat(client, "%s Pinned prop on a spinning \x0755FF55Hinge\x01!", CON_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Visual Beams & Entity Validity Cleanup Tick
// =========================================================================

float EstimatePropWeightFactor(int ent)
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
	// Tiny lantern (~15k) -> ~1.0; Medium crate (~80k) -> ~0.48; Heavy car/bus (~350k+) -> ~0.18
	float factor = 32000.0 / (vol + 18000.0);
	if (factor > 1.0) factor = 1.0;
	if (factor < 0.16) factor = 0.16;
	return factor;
}

public Action Timer_ContraptionTick(Handle timer)
{
	if (!AreContraptionsAllowed())
		return Plugin_Continue;

	static int s_beamTick = 0;
	s_beamTick++;
	bool drawBeams = (s_beamTick % 3 == 0);

	float posA[3], posB[3], ang[3], fwd[3], curVel[3];

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!IsClientInGame(owner))
			continue;

		// 1. Rocket Thrusters — apply direct Havok velocity impulse via TeleportEntity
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

			int vis = EntRefToEntIndex(g_Thrusters[owner][t].visualRef);
			if (vis != INVALID_ENT_REFERENCE && IsValidEntity(vis))
			{
				GetEntPropVector(vis, Prop_Data, "m_angAbsRotation", ang);
				GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);

				GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", curVel);
				float step = g_cvThrustForce.FloatValue * 0.05; // ~110 u/s per 50ms tick
				curVel[0] += -fwd[0] * step;
				curVel[1] += -fwd[1] * step;
				curVel[2] += -fwd[2] * step;

				float spd = GetVectorLength(curVel);
				if (spd > 1800.0)
					ScaleVector(curVel, 1800.0 / spd);

				TeleportEntity(target, NULL_VECTOR, NULL_VECTOR, curVel);
			}
		}

		// 2. Helium Balloons — apply direct upward buoyancy via TeleportEntity + rope visual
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

			// Lift the balloon smoothly upward
			AcceptEntityInput(bal, "Wake");
			GetEntPropVector(bal, Prop_Data, "m_vecAbsVelocity", curVel);
			curVel[2] += 95.0;
			if (curVel[2] > 320.0) curVel[2] = 320.0;
			TeleportEntity(bal, NULL_VECTOR, NULL_VECTOR, curVel);

			// Lift the tethered prop smoothly upward scaled by prop weight/size!
			// Gravity pulls ~40 u/s per 50ms tick, so tiny props float with 1 balloon while heavy props need 3-5 balloons
			AcceptEntityInput(target, "EnableMotion");
			AcceptEntityInput(target, "Wake");
			GetEntPropVector(target, Prop_Data, "m_vecAbsVelocity", curVel);
			float weightScale = EstimatePropWeightFactor(target);
			curVel[2] += 54.0 * weightScale;
			if (curVel[2] > 240.0) curVel[2] = 240.0;
			TeleportEntity(target, NULL_VECTOR, NULL_VECTOR, curVel);

			if (drawBeams && g_iBeamSprite != -1)
			{
				GetEntPropVector(target, Prop_Send, "m_vecOrigin", posA);
				GetEntPropVector(bal, Prop_Send, "m_vecOrigin", posB);
				int col[4] = { 235, 235, 245, 200 };
				TE_SetupBeamPoints(posA, posB, g_iBeamSprite, 0, 0, 0, 0.20, 1.5, 1.5, 1, 0.0, col, 0);
				TE_SendToDim(g_Balloons[owner][b].dim);
			}
		}

		// 3. Rope & Spring visual beams + validity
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

			if (g_Constraints[owner][c].kind == Constraint_Hinge)
				continue;

			int entB = EntRefToEntIndex(g_Constraints[owner][c].entBRef);
			if (entB == INVALID_ENT_REFERENCE || !IsValidEntity(entB))
			{
				ClearConstraintSlot(owner, c);
				continue;
			}

			if (drawBeams && g_iBeamSprite != -1 && (g_Constraints[owner][c].kind == Constraint_Rope || g_Constraints[owner][c].kind == Constraint_Spring))
			{
				GetEntPropVector(entA, Prop_Send, "m_vecOrigin", posA);
				GetEntPropVector(entB, Prop_Send, "m_vecOrigin", posB);
				int col[4];
				if (g_Constraints[owner][c].kind == Constraint_Spring)
				{
					col[0] = 90; col[1] = 240; col[2] = 255; col[3] = 220;
				}
				else
				{
					col[0] = 215; col[1] = 175; col[2] = 105; col[3] = 220;
				}
				float amp = (g_Constraints[owner][c].kind == Constraint_Spring) ? 2.5 : 0.0;
				TE_SetupBeamPoints(posA, posB, g_iBeamSprite, 0, 0, 0, 0.20, 2.2, 2.2, 1, amp, col, 0);
				TE_SendToDim(g_Constraints[owner][c].dim);
			}
		}
	}

	return Plugin_Continue;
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
