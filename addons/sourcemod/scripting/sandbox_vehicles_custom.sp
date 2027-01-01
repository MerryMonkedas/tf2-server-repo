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
#include <dimensions>
#define REQUIRE_PLUGIN

native void Build_SetEntityOwner(int entity, int client);

#define PLUGIN_VERSION "1.0.0"
#define VEH_TAG "\x0700E5FF[Havok Vehicles]\x01"

// 100% pure stock TF2 models (Zero-FastDL, guaranteed .phy collision meshes)
#define MDL_CHASSIS_PALLET "models/props_farm/pallet001.mdl"
#define MDL_SEAT_CHAIR     "models/props_spytech/chair.mdl"
#define MDL_WHEEL_TIRE     "models/props_2fort/tire001.mdl"
#define MDL_ROTOR_BEAM     "models/props_mining/ceiling_pipe_128.mdl"
#define MDL_TAIL_BOOM      "models/props_hydro/2pipe_straight_128.mdl"
#define MDL_HUB_DRUM       "models/props_2fort/oildrum.mdl"

#define SND_MOUNT          "buttons/lever8.wav"
#define SND_DISMOUNT       "buttons/button19.wav"
#define SND_BUILD          "buttons/button14.wav"

#define MAX_CUSTOM_VEHICLES 24
#define MAX_VEH_PARTS       12
#define MAX_VEH_JOINTS      16

enum CustomVehKind
{
	VehKind_Custom = 0,
	VehKind_Helicopter = 1,
	VehKind_Truck = 2
};

enum BuildToolMode
{
	Tool_None = 0,
	Tool_Weld = 1,
	Tool_BreakableWeld = 2,
	Tool_Wheel = 3,
	Tool_Rotor = 4,
	Tool_Spring = 5
};

enum struct CustomVehicle
{
	bool active;
	CustomVehKind kind;
	int ownerUserId;
	int driverClient;
	int chassisRef;
	int seatRef;

	int partRefs[MAX_VEH_PARTS];
	int partCount;

	int jointIds[MAX_VEH_JOINTS];
	int jointCount;

	int rotorJointId;
	int wheelJointIds[4];
	int wheelCount;
	int frontWheelRefs[2];
	float steerAngle;
	float frontSpinAngle;

	float throttle;
	bool autoHover;
}

CustomVehicle g_Vehicles[MAX_CUSTOM_VEHICLES];

int g_iDrivingVeh[MAXPLAYERS + 1];
float g_fNextMountTime[MAXPLAYERS + 1];
bool g_bWasUseHeld[MAXPLAYERS + 1];
bool g_bWasReloadHeld[MAXPLAYERS + 1];

// Two-click custom joint builder state
BuildToolMode g_eBuildTool[MAXPLAYERS + 1];
int g_iBuildFirstEntRef[MAXPLAYERS + 1];
float g_fBuildFirstPos[MAXPLAYERS + 1][3];

Handle g_hHudSync = null;

public Plugin myinfo =
{
	name = "The Forge — Custom Havok Vehicles & Contraption Joints",
	author = "The Forge",
	description = "Phase 1 Havok multi-part vehicles (!heli, !truck, !vbuild, !seat, !vclear) powered by forge_native v1.3",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	MarkNativeAsOptional("Build_SetEntityOwner");
	return APLRes_Success;
}

bool IsHavokJointsReady()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgeJoint_CreateWeld") == FeatureStatus_Available);
}

bool IsVehicleAllowed(int client)
{
	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") != FeatureStatus_Available)
		return true;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available && Core_IsLowPopActive())
		return true;
	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	if (StrEqual(mode, "sandbox", false) || StrEqual(mode, "trade", false))
		return true;
	if (client > 0 && CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC))
		return true;
	return false;
}

public void OnPluginStart()
{
	CreateConVar("sm_forge_havok_vehicles_version", PLUGIN_VERSION, "Forge Custom Havok Vehicles version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_vbuild", Command_VBuild, "Open the Custom Havok Vehicle & Joint Builder menu");
	RegConsoleCmd("sm_heli", Command_SpawnHeli, "Spawn a flyable multi-part Havok Helicopter with spinning rotors!");
	RegConsoleCmd("sm_truck", Command_SpawnTruck, "Spawn a drivable multi-part Havok Suspension Truck!");
	RegConsoleCmd("sm_seat", Command_MountOrAttachSeat, "Mount nearby custom vehicle seat, or bolt a Pilot Seat onto aimed prop");
	RegConsoleCmd("sm_vclear", Command_ClearMyVehicles, "Remove all of your custom Havok vehicles");
	RegConsoleCmd("sm_vweld", Command_QuickWeld, "Two-click Havok rigid weld between two physics props");
	RegConsoleCmd("sm_vrotor", Command_QuickRotor, "Two-click Havok spinning helicopter rotor (Chassis -> Blade prop)");
	RegConsoleCmd("sm_vwheel", Command_QuickWheel, "Two-click Havok motorized wheel hinge (Chassis -> Wheel prop)");
	RegConsoleCmd("sm_vspring", Command_QuickSpring, "Two-click Havok shock-absorber suspension spring between two props");

	HookEvent("player_death", Event_PlayerLeaveSeat, EventHookMode_Post);
	HookEvent("player_changeclass", Event_PlayerLeaveSeat, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	AddCommandListener(Listener_MedicUseKey, "voicemenu");

	g_hHudSync = CreateHudSynchronizer();

	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
		ResetVehicleSlot(i);
	for (int i = 1; i <= MAXPLAYERS; i++)
		ResetClientVehState(i);
}

public void OnMapStart()
{
	PrecacheModel(MDL_CHASSIS_PALLET, true);
	PrecacheModel(MDL_SEAT_CHAIR, true);
	PrecacheModel(MDL_WHEEL_TIRE, true);
	PrecacheModel(MDL_ROTOR_BEAM, true);
	PrecacheModel(MDL_TAIL_BOOM, true);
	PrecacheModel(MDL_HUB_DRUM, true);
	PrecacheSound(SND_MOUNT, true);
	PrecacheSound(SND_DISMOUNT, true);
	PrecacheSound(SND_BUILD, true);

	DestroyAllVehicles();
}

public void OnMapEnd()
{
	DestroyAllVehicles();
	if (IsHavokJointsReady())
		ForgeJoint_DestroyAll();
}

public void OnPluginEnd()
{
	DestroyAllVehicles();
	if (IsHavokJointsReady())
		ForgeJoint_DestroyAll();
	delete g_hHudSync;
}

public void OnClientDisconnect(int client)
{
	if (client <= 0 || client > MaxClients)
		return;
	ExitDriverSeat(client, false);
	DestroyVehiclesOwnedBy(GetClientUserId(client));
	ResetClientVehState(client);
}

public void OnEntityDestroyed(int entity)
{
	if (entity <= MaxClients || entity >= 2048)
		return;

	// Critical crash guard: destroy any Havok constraints referencing this entity BEFORE Havok frees it!
	if (IsHavokJointsReady())
		ForgeJoint_CleanupEntity(entity);

	int ref = EntIndexToEntRef(entity);
	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (!g_Vehicles[i].active)
			continue;
		if (g_Vehicles[i].chassisRef == ref || g_Vehicles[i].seatRef == ref)
		{
			if (g_Vehicles[i].driverClient > 0)
				ExitDriverSeat(g_Vehicles[i].driverClient, false);
			g_Vehicles[i].active = false;
		}
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	DestroyAllVehicles();
}

public void Event_PlayerLeaveSeat(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients && g_iDrivingVeh[client] != -1)
		ExitDriverSeat(client, false);
}

// TF2 binds 'E' to "voicemenu 0 0" (MEDIC!) by default — intercept it seamlessly for mounting/dismounting & tools!
public Action Listener_MedicUseKey(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Continue;
	if (argc < 2)
		return Plugin_Continue;

	char a1[8], a2[8];
	GetCmdArg(1, a1, sizeof(a1));
	GetCmdArg(2, a2, sizeof(a2));
	if (!StrEqual(a1, "0") || !StrEqual(a2, "0"))
		return Plugin_Continue;

	if (g_iDrivingVeh[client] != -1)
	{
		if (GetGameTime() >= g_fNextMountTime[client])
			ExitDriverSeat(client, true);
		return Plugin_Handled;
	}

	if (g_eBuildTool[client] != Tool_None)
	{
		ProcessTwoClickAim(client);
		return Plugin_Handled;
	}

	if (IsPlayerAlive(client) && GetGameTime() >= g_fNextMountTime[client])
	{
		int nearSlot = FindNearestVehicleSeat(client, 130.0);
		if (nearSlot != -1)
		{
			EnterDriverSeat(client, nearSlot);
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

void ResetClientVehState(int client)
{
	g_iDrivingVeh[client] = -1;
	g_fNextMountTime[client] = 0.0;
	g_bWasUseHeld[client] = false;
	g_bWasReloadHeld[client] = false;
	g_eBuildTool[client] = Tool_None;
	g_iBuildFirstEntRef[client] = INVALID_ENT_REFERENCE;
}

void ResetVehicleSlot(int slot)
{
	g_Vehicles[slot].active = false;
	g_Vehicles[slot].kind = VehKind_Custom;
	g_Vehicles[slot].ownerUserId = 0;
	g_Vehicles[slot].driverClient = 0;
	g_Vehicles[slot].chassisRef = INVALID_ENT_REFERENCE;
	g_Vehicles[slot].seatRef = INVALID_ENT_REFERENCE;
	g_Vehicles[slot].partCount = 0;
	g_Vehicles[slot].jointCount = 0;
	g_Vehicles[slot].rotorJointId = 0;
	g_Vehicles[slot].wheelCount = 0;
	g_Vehicles[slot].frontWheelRefs[0] = INVALID_ENT_REFERENCE;
	g_Vehicles[slot].frontWheelRefs[1] = INVALID_ENT_REFERENCE;
	g_Vehicles[slot].steerAngle = 0.0;
	g_Vehicles[slot].frontSpinAngle = 0.0;
	g_Vehicles[slot].throttle = 0.0;
	g_Vehicles[slot].autoHover = false;
	for (int i = 0; i < MAX_VEH_PARTS; i++)
		g_Vehicles[slot].partRefs[i] = INVALID_ENT_REFERENCE;
	for (int i = 0; i < MAX_VEH_JOINTS; i++)
		g_Vehicles[slot].jointIds[i] = 0;
	for (int i = 0; i < 4; i++)
		g_Vehicles[slot].wheelJointIds[i] = 0;
}

void DestroyVehicleSlot(int slot)
{
	if (slot < 0 || slot >= MAX_CUSTOM_VEHICLES || !g_Vehicles[slot].active)
		return;

	if (g_Vehicles[slot].driverClient > 0)
		ExitDriverSeat(g_Vehicles[slot].driverClient, false);

	if (IsHavokJointsReady())
	{
		for (int i = 0; i < g_Vehicles[slot].jointCount; i++)
		{
			if (g_Vehicles[slot].jointIds[i] > 0)
				ForgeJoint_Destroy(g_Vehicles[slot].jointIds[i]);
		}
	}

	for (int i = 0; i < g_Vehicles[slot].partCount; i++)
	{
		int ent = EntRefToEntIndex(g_Vehicles[slot].partRefs[i]);
		if (ent > MaxClients && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}

	ResetVehicleSlot(slot);
}

void DestroyAllVehicles()
{
	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (g_Vehicles[i].active)
			DestroyVehicleSlot(i);
	}
}

void DestroyVehiclesOwnedBy(int userid)
{
	if (userid <= 0)
		return;
	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (g_Vehicles[i].active && g_Vehicles[i].ownerUserId == userid)
			DestroyVehicleSlot(i);
	}
}

int AllocVehicleSlot(int ownerUserId, bool enforceLimit)
{
	int owned = 0;
	int oldestOwned = -1;
	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (g_Vehicles[i].active && g_Vehicles[i].ownerUserId == ownerUserId)
		{
			owned++;
			if (oldestOwned == -1)
				oldestOwned = i;
		}
	}
	// Keep 1 active custom Havok vehicle per regular player (replaces old one automatically)
	if (enforceLimit && owned >= 1 && oldestOwned != -1)
	{
		DestroyVehicleSlot(oldestOwned);
		return oldestOwned;
	}

	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (!g_Vehicles[i].active)
			return i;
	}
	return -1;
}

void TagClientDim(int client, int ent)
{
	if (GetFeatureStatus(FeatureType_Native, "Dim_GetClientDimension") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "Dim_SetEntityDimension") == FeatureStatus_Available)
	{
		int dim = Dim_GetClientDimension(client);
		if (dim > 0)
			Dim_SetEntityDimension(ent, dim);
	}
}

int SpawnVehPart(int client, const char[] model, const float pos[3], const float ang[3], float mass, int r, int g, int b, int colGroup = 0, float scale = 1.0)
{
	int ent = CreateEntityByName("prop_physics_override");
	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	DispatchKeyValue(ent, "model", model);
	DispatchKeyValue(ent, "spawnflags", "256");
	if (scale != 1.0)
	{
		char scStr[16];
		FormatEx(scStr, sizeof(scStr), "%.2f", scale);
		DispatchKeyValue(ent, "modelscale", scStr);
	}
	DispatchSpawn(ent);
	TeleportEntity(ent, pos, ang, NULL_VECTOR);
	SetEntityRenderColor(ent, r, g, b, 255);
	if (colGroup > 0)
		SetEntProp(ent, Prop_Send, "m_CollisionGroup", colGroup);
	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetMass") == FeatureStatus_Available && ForgePhys_IsValid(ent))
	{
		ForgePhys_SetMass(ent, mass);
		ForgePhys_SetDamping(ent, 0.25, 0.35);
	}
	TagClientDim(client, ent);
	if (GetFeatureStatus(FeatureType_Native, "Build_SetEntityOwner") == FeatureStatus_Available)
		Build_SetEntityOwner(ent, client);
	return ent;
}

int SpawnVisualChildPart(int client, int parentEnt, const char[] model, const float pos[3], const float ang[3], int r, int g, int b, float scale = 1.0)
{
	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	SetEntityModel(ent, model);
	DispatchKeyValue(ent, "solid", "0");
	if (scale != 1.0)
	{
		char scStr[16];
		FormatEx(scStr, sizeof(scStr), "%.2f", scale);
		DispatchKeyValue(ent, "modelscale", scStr);
	}
	DispatchSpawn(ent);
	TeleportEntity(ent, pos, ang, NULL_VECTOR);
	SetEntityRenderColor(ent, r, g, b, 255);
	SetVariantString("!activator");
	AcceptEntityInput(ent, "SetParent", parentEnt);
	TagClientDim(client, ent);
	return ent;
}

void AddPartToVeh(int slot, int ent)
{
	if (g_Vehicles[slot].partCount < MAX_VEH_PARTS && ent > MaxClients)
		g_Vehicles[slot].partRefs[g_Vehicles[slot].partCount++] = EntIndexToEntRef(ent);
}

void AddJointToVeh(int slot, int jointId)
{
	if (g_Vehicles[slot].jointCount < MAX_VEH_JOINTS && jointId > 0)
		g_Vehicles[slot].jointIds[g_Vehicles[slot].jointCount++] = jointId;
}

public bool TraceFilter_IgnorePlayer(int entity, int contentsMask, any client)
{
	return (entity != client);
}

bool GetSpawnBaseInFront(int client, float dist, float outPos[3], float &outYaw)
{
	float eyePos[3], eyeAng[3], fwd[3], right[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	outYaw = eyeAng[1];

	float flatAng[3];
	flatAng[0] = 0.0;
	flatAng[1] = outYaw;
	flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, right, NULL_VECTOR);

	float startPos[3], endPos[3];
	startPos[0] = eyePos[0] + fwd[0] * dist;
	startPos[1] = eyePos[1] + fwd[1] * dist;
	startPos[2] = eyePos[2] + 90.0;

	endPos[0] = startPos[0];
	endPos[1] = startPos[1];
	endPos[2] = eyePos[2] - 250.0;

	Handle tr = TR_TraceRayFilterEx(startPos, endPos, MASK_SOLID, RayType_EndPoint, TraceFilter_IgnorePlayer, client);
	if (TR_DidHit(tr))
	{
		TR_GetEndPosition(outPos, tr);
		outPos[2] += 36.0;
	}
	else
	{
		outPos[0] = startPos[0];
		outPos[1] = startPos[1];
		outPos[2] = eyePos[2] + 10.0;
	}
	delete tr;
	return true;
}

void OffsetLocalToWorld(const float origin[3], float yawDeg, float lx, float ly, float lz, float outPos[3])
{
	float rad = DegToRad(yawDeg);
	float c = Cosine(rad);
	float s = Sine(rad);
	outPos[0] = origin[0] + lx * c - ly * s;
	outPos[1] = origin[1] + lx * s + ly * c;
	outPos[2] = origin[2] + lz;
}

// =========================================================================
// Prefab #1: Multi-Part Havok Helicopter (!heli)
// =========================================================================

public Action Command_SpawnHeli(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!IsVehicleAllowed(client))
	{
		PrintToChat(client, "%s Custom Havok vehicles are only available in Sandbox & Trade.", VEH_TAG);
		return Plugin_Handled;
	}
	if (!IsHavokJointsReady())
	{
		PrintToChat(client, "%s Requires forge_native v1.3+ (restart server after extension deploy).", VEH_TAG);
		return Plugin_Handled;
	}
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available && !ForgeGuard_IsEdictSafe(120))
	{
		PrintToChat(client, "%s Server entity budget is too high right now — clear some props first!", VEH_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	int slot = AllocVehicleSlot(GetClientUserId(client), !isAdmin);
	if (slot == -1)
	{
		PrintToChat(client, "%s Maximum active custom vehicles reached (%d).", VEH_TAG, MAX_CUSTOM_VEHICLES);
		return Plugin_Handled;
	}

	float basePos[3], yaw;
	GetSpawnBaseInFront(client, 190.0, basePos, yaw);

	float angChassis[3], angRotorA[3], angRotorB[3], angBoom[3], angSeat[3];
	angChassis[0] = 0.0; angChassis[1] = yaw; angChassis[2] = 0.0;
	angSeat[0]    = 0.0; angSeat[1]    = yaw; angSeat[2]    = 0.0;
	angRotorA[0]  = 0.0; angRotorA[1]  = yaw; angRotorA[2]  = 0.0;
	angRotorB[0]  = 0.0; angRotorB[1]  = yaw + 90.0; angRotorB[2] = 0.0;
	angBoom[0]    = 0.0; angBoom[1]    = yaw; angBoom[2]    = 0.0;

	// 1. Main Chassis (260 kg steel-tinted pallet frame — sole world collider so attached parts never self-collide!)
	int chassis = SpawnVehPart(client, MDL_CHASSIS_PALLET, basePos, angChassis, 260.0, 95, 115, 140, 0, 1.35);
	if (chassis == -1)
		return Plugin_Handled;

	// 2. Decorative Pilot Seat & Tail Boom parented cleanly to chassis (zero overlap/self-collision spaz!)
	float seatPos[3];
	OffsetLocalToWorld(basePos, yaw, 6.0, 0.0, 18.0, seatPos);
	int seat = SpawnVisualChildPart(client, chassis, MDL_SEAT_CHAIR, seatPos, angSeat, 220, 180, 75, 1.0);

	float boomPos[3];
	OffsetLocalToWorld(basePos, yaw, -82.0, 0.0, 16.0, boomPos);
	int boom = SpawnVisualChildPart(client, chassis, MDL_TAIL_BOOM, boomPos, angBoom, 80, 95, 115, 0.85);

	// 3. Real Spinning Main Rotor: 1 physical Havok blade (COLLISION_GROUP_DEBRIS=1 so it NEVER collides with chassis!)
	//    + 2nd crossed blade parented cleanly at 90 degrees for a razor-sharp 4-blade X-rotor!
	float rotorPos[3];
	OffsetLocalToWorld(basePos, yaw, 0.0, 0.0, 82.0, rotorPos);
	int bladeA = SpawnVehPart(client, MDL_ROTOR_BEAM, rotorPos, angRotorA, 22.0, 235, 190, 45, 1, 1.25);
	int bladeB = (bladeA != -1) ? SpawnVisualChildPart(client, bladeA, MDL_ROTOR_BEAM, rotorPos, angRotorB, 235, 190, 45, 1.25) : -1;

	ResetVehicleSlot(slot);
	g_Vehicles[slot].active = true;
	g_Vehicles[slot].kind = VehKind_Helicopter;
	g_Vehicles[slot].ownerUserId = GetClientUserId(client);
	g_Vehicles[slot].chassisRef = EntIndexToEntRef(chassis);
	g_Vehicles[slot].seatRef = (seat != -1) ? EntIndexToEntRef(seat) : EntIndexToEntRef(chassis);

	AddPartToVeh(slot, chassis);
	AddPartToVeh(slot, seat);
	AddPartToVeh(slot, boom);
	AddPartToVeh(slot, bladeA);
	AddPartToVeh(slot, bladeB);

	if (bladeA != -1)
	{
		int rotorId = ForgeJoint_CreateRotor(chassis, bladeA, 1.55);
		g_Vehicles[slot].rotorJointId = rotorId;
		AddJointToVeh(slot, rotorId);
	}

	EmitSoundToClient(client, SND_BUILD);
	PrintToChat(client, "%s Spawned a \x07FFD700Multi-Part Havok Helicopter\x01! Walk up and press \x03E\x01 (or type \x03!seat\x01) to fly!", VEH_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Prefab #2: Multi-Part Havok Suspension Truck (!truck)
// =========================================================================

public Action Command_SpawnTruck(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!IsVehicleAllowed(client))
	{
		PrintToChat(client, "%s Custom Havok vehicles are only available in Sandbox & Trade.", VEH_TAG);
		return Plugin_Handled;
	}
	if (!IsHavokJointsReady())
	{
		PrintToChat(client, "%s Requires forge_native v1.3+ (restart server after extension deploy).", VEH_TAG);
		return Plugin_Handled;
	}
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available && !ForgeGuard_IsEdictSafe(120))
	{
		PrintToChat(client, "%s Server entity budget is too high right now — clear some props first!", VEH_TAG);
		return Plugin_Handled;
	}

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	int slot = AllocVehicleSlot(GetClientUserId(client), !isAdmin);
	if (slot == -1)
	{
		PrintToChat(client, "%s Maximum active custom vehicles reached (%d).", VEH_TAG, MAX_CUSTOM_VEHICLES);
		return Plugin_Handled;
	}

	float basePos[3], yaw;
	GetSpawnBaseInFront(client, 180.0, basePos, yaw);
	basePos[2] += 18.0;

	float angChassis[3];
	angChassis[0] = 0.0; angChassis[1] = yaw; angChassis[2] = 0.0;

	int chassis = SpawnVehPart(client, MDL_CHASSIS_PALLET, basePos, angChassis, 200.0, 195, 78, 62, 0, 1.0);
	if (chassis == -1)
		return Plugin_Handled;
	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetMaterialName") == FeatureStatus_Available)
		ForgePhys_SetMaterialName(chassis, "ice"); // belly glides smoothly over curbs without snagging

	float seatPos[3];
	OffsetLocalToWorld(basePos, yaw, -6.0, 0.0, 14.0, seatPos);
	int seat = SpawnVisualChildPart(client, chassis, MDL_SEAT_CHAIR, seatPos, angChassis, 235, 200, 90, 1.0);

	ResetVehicleSlot(slot);
	g_Vehicles[slot].active = true;
	g_Vehicles[slot].kind = VehKind_Truck;
	g_Vehicles[slot].ownerUserId = GetClientUserId(client);
	g_Vehicles[slot].chassisRef = EntIndexToEntRef(chassis);
	g_Vehicles[slot].seatRef = (seat != -1) ? EntIndexToEntRef(seat) : EntIndexToEntRef(chassis);

	AddPartToVeh(slot, chassis);
	AddPartToVeh(slot, seat);

	// Axle direction = Chassis Left vector (+Y local) so positive motor rolls wheels forward!
	float rad = DegToRad(yaw);
	float axleAxis[3];
	axleAxis[0] = -Sine(rad);
	axleAxis[1] = Cosine(rad);
	axleAxis[2] = 0.0;

	// Wide wheelbase cleanly OUTSIDE the 1.4x pallet chassis (zero tire-in-pallet clipping!)
	// Rear 2 wheels = real motorized Havok RWD axles + suspension springs
	// Front 2 wheels = real steerable front knuckles that visually turn ±30° on A/D and spin with ground speed!
	static const float rearWheelOffsets[2][3] = {
		{ -46.0,  54.0, -14.0 }, // Rear-Left (cleanly outside 1.0x pallet!)
		{ -46.0, -54.0, -14.0 }  // Rear-Right
	};
	static const float frontWheelOffsets[2][3] = {
		{  46.0,  54.0, -14.0 }, // Front-Left
		{  46.0, -54.0, -14.0 }  // Front-Right
	};

	float wheelAng[3];
	wheelAng[0] = 0.0; wheelAng[1] = yaw; wheelAng[2] = 90.0;

	// Rear motorized Havok RWD wheels (COLLISION_GROUP_DEBRIS=1 -> rolls on ground, never snags chassis!)
	for (int w = 0; w < 2; w++)
	{
		float wPos[3], strutTop[3];
		OffsetLocalToWorld(basePos, yaw, rearWheelOffsets[w][0], rearWheelOffsets[w][1], rearWheelOffsets[w][2], wPos);
		OffsetLocalToWorld(basePos, yaw, rearWheelOffsets[w][0], rearWheelOffsets[w][1], 14.0, strutTop);

		int wheel = SpawnVehPart(client, MDL_WHEEL_TIRE, wPos, wheelAng, 35.0, 52, 55, 62, 1, 1.05);
		if (wheel == -1)
			continue;

		if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetMaterialName") == FeatureStatus_Available)
			ForgePhys_SetMaterialName(wheel, "rubbertire");

		AddPartToVeh(slot, wheel);

		int hingeId = ForgeJoint_CreateHinge(chassis, wheel, wPos, axleAxis, 0.0);
		AddJointToVeh(slot, hingeId);
		if (hingeId > 0 && g_Vehicles[slot].wheelCount < 4)
			g_Vehicles[slot].wheelJointIds[g_Vehicles[slot].wheelCount++] = hingeId;

		int springId = ForgeJoint_CreateSpring(chassis, wheel, strutTop, wPos, 460.0, 20.0, 32.0);
		AddJointToVeh(slot, springId);
	}

	// Front steerable wheels: invisible low-friction Havok tire hub holds the front nose level over curbs
	// while the visible front tire pivots ±32° on A/D and spins with real ground speed (never clips into floor!)
	for (int f = 0; f < 2; f++)
	{
		float fPos[3];
		OffsetLocalToWorld(basePos, yaw, frontWheelOffsets[f][0], frontWheelOffsets[f][1], frontWheelOffsets[f][2], fPos);

		int fHub = SpawnVehPart(client, MDL_WHEEL_TIRE, fPos, wheelAng, 25.0, 255, 255, 255, 1, 1.0);
		if (fHub != -1)
		{
			SetEntProp(fHub, Prop_Send, "m_fEffects", GetEntProp(fHub, Prop_Send, "m_fEffects") | 32); // EF_NODRAW
			if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetMaterialName") == FeatureStatus_Available)
				ForgePhys_SetMaterialName(fHub, "ice"); // zero lateral scrub when steering!
			AddPartToVeh(slot, fHub);
			AddJointToVeh(slot, ForgeJoint_CreateWeld(chassis, fHub, 0.0, 0.0));
		}

		int fWheel = SpawnVisualChildPart(client, chassis, MDL_WHEEL_TIRE, fPos, wheelAng, 52, 55, 62, 1.0);
		if (fWheel != -1)
		{
			AddPartToVeh(slot, fWheel);
			g_Vehicles[slot].frontWheelRefs[f] = EntIndexToEntRef(fWheel);
		}
	}

	EmitSoundToClient(client, SND_BUILD);
	PrintToChat(client, "%s Spawned a \x07FFD700Havok 4x4 Suspension Truck\x01! Press \x03E\x01 (or \x03!seat\x01) to drive with WASD!", VEH_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Custom Build-Your-Own Tools (!vbuild, !vweld, !vrotor, !vwheel, !vspring)
// =========================================================================

public Action Command_VBuild(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;
	if (!IsVehicleAllowed(client))
	{
		PrintToChat(client, "%s Custom Havok Vehicle Builder is only available in Sandbox & Trade.", VEH_TAG);
		return Plugin_Handled;
	}

	Menu m = new Menu(Handler_VBuildMenu);
	m.SetTitle("Havok Custom Vehicles & Joints (!vbuild)\nPowered by forge_native v1.3");
	m.AddItem("heli",    "Spawn Multi-Part Helicopter (!heli)");
	m.AddItem("truck",   "Spawn 4x4 Suspension Truck (!truck)");
	m.AddItem("seat",    "Mount / Bolt Pilot Seat onto Aimed Prop (!seat)");
	m.AddItem("weld",    "Tool: Rigid Havok Weld (Prop A -> Prop B)");
	m.AddItem("bweld",   "Tool: Breakable Havok Weld (Stress-Destructible)");
	m.AddItem("rotor",   "Tool: Attach Spinning Rotor (Chassis -> Blade)");
	m.AddItem("wheel",   "Tool: Attach Motorized Wheel (Chassis -> Tire)");
	m.AddItem("spring",  "Tool: Attach Suspension Spring (Prop A -> Prop B)");
	m.AddItem("clear",   "Clear My Custom Vehicles (!vclear)");
	m.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_VBuildMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "heli"))        Command_SpawnHeli(client, 0);
	else if (StrEqual(info, "truck"))  Command_SpawnTruck(client, 0);
	else if (StrEqual(info, "seat"))   Command_MountOrAttachSeat(client, 0);
	else if (StrEqual(info, "weld"))   StartTwoClickTool(client, Tool_Weld, "Rigid Weld");
	else if (StrEqual(info, "bweld"))  StartTwoClickTool(client, Tool_BreakableWeld, "Breakable Weld");
	else if (StrEqual(info, "rotor"))  StartTwoClickTool(client, Tool_Rotor, "Spinning Rotor (Chassis -> Blade)");
	else if (StrEqual(info, "wheel"))  StartTwoClickTool(client, Tool_Wheel, "Motorized Wheel (Chassis -> Wheel)");
	else if (StrEqual(info, "spring")) StartTwoClickTool(client, Tool_Spring, "Suspension Spring");
	else if (StrEqual(info, "clear"))  Command_ClearMyVehicles(client, 0);
	return 0;
}

public Action Command_QuickWeld(int client, int args)   { return HandleQuickToolCmd(client, Tool_Weld, "Rigid Weld"); }
public Action Command_QuickRotor(int client, int args)  { return HandleQuickToolCmd(client, Tool_Rotor, "Spinning Rotor (Chassis -> Blade)"); }
public Action Command_QuickWheel(int client, int args)  { return HandleQuickToolCmd(client, Tool_Wheel, "Motorized Wheel (Chassis -> Wheel)"); }
public Action Command_QuickSpring(int client, int args) { return HandleQuickToolCmd(client, Tool_Spring, "Suspension Spring"); }

Action HandleQuickToolCmd(int client, BuildToolMode mode, const char[] label)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;
	if (!IsVehicleAllowed(client) || !IsHavokJointsReady())
		return Plugin_Handled;

	// If already in this tool, treat repeating the command as clicking the aimed prop!
	if (g_eBuildTool[client] == mode)
	{
		ProcessTwoClickAim(client);
		return Plugin_Handled;
	}
	StartTwoClickTool(client, mode, label);
	ProcessTwoClickAim(client);
	return Plugin_Handled;
}

void StartTwoClickTool(int client, BuildToolMode mode, const char[] label)
{
	g_eBuildTool[client] = mode;
	g_iBuildFirstEntRef[client] = INVALID_ENT_REFERENCE;
	PrintToChat(client, "%s Equipped \x03%s\x01 — aim at Prop #1 and press \x03E\x01 (or repeat command), then Prop #2!", VEH_TAG, label);
}

int TraceAimPhysicsEntity(int client, float hitPos[3])
{
	float eyePos[3], eyeAng[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayer, client);
	int ent = -1;
	if (TR_DidHit(tr))
	{
		ent = TR_GetEntityIndex(tr);
		TR_GetEndPosition(hitPos, tr);
	}
	delete tr;

	if (ent > MaxClients && IsValidEntity(ent) && ForgePhys_IsValid(ent))
		return ent;
	return -1;
}

void ProcessTwoClickAim(int client)
{
	float hitPos[3];
	int ent = TraceAimPhysicsEntity(client, hitPos);
	if (ent == -1)
	{
		PrintToChat(client, "%s Aim directly at a physics prop (prop_physics)!", VEH_TAG);
		return;
	}

	int firstEnt = EntRefToEntIndex(g_iBuildFirstEntRef[client]);
	if (firstEnt <= MaxClients || !IsValidEntity(firstEnt))
	{
		g_iBuildFirstEntRef[client] = EntIndexToEntRef(ent);
		g_fBuildFirstPos[client] = hitPos;
		EmitSoundToClient(client, SND_BUILD);
		PrintToChat(client, "%s Selected Prop #1 (ent #%d). Now aim at Prop #2 and press \x03E\x01!", VEH_TAG, ent);
		return;
	}

	if (firstEnt == ent)
	{
		PrintToChat(client, "%s Pick a DIFFERENT second prop!", VEH_TAG);
		return;
	}

	int jointId = 0;
	BuildToolMode mode = g_eBuildTool[client];

	if (mode == Tool_Weld)
	{
		jointId = ForgeJoint_CreateWeld(firstEnt, ent, 0.0, 0.0);
		if (jointId > 0) PrintToChat(client, "%s Created \x03Rigid Havok Weld\x01 (#%d)!", VEH_TAG, jointId);
	}
	else if (mode == Tool_BreakableWeld)
	{
		jointId = ForgeJoint_CreateWeld(firstEnt, ent, 45000.0, 45000.0);
		if (jointId > 0) PrintToChat(client, "%s Created \x03Breakable Havok Weld\x01 (#%d)!", VEH_TAG, jointId);
	}
	else if (mode == Tool_Spring)
	{
		jointId = ForgeJoint_CreateSpring(firstEnt, ent, g_fBuildFirstPos[client], hitPos, 350.0, 14.0, 0.0);
		if (jointId > 0) PrintToChat(client, "%s Attached \x03Havok Suspension Spring\x01 (#%d)!", VEH_TAG, jointId);
	}
	else if (mode == Tool_Rotor)
	{
		jointId = ForgeJoint_CreateRotor(firstEnt, ent, 1.50);
		if (jointId > 0)
		{
			RegisterCustomPartOnChassis(client, firstEnt, jointId, true);
			PrintToChat(client, "%s Attached \x03Spinning Havok Rotor\x01 (#%d)! Bolt a seat with \x03!seat\x01 to fly!", VEH_TAG, jointId);
		}
	}
	else if (mode == Tool_Wheel)
	{
		float eyeAng[3], rightAxis[3];
		GetClientEyeAngles(client, eyeAng);
		eyeAng[0] = 0.0; eyeAng[2] = 0.0;
		GetAngleVectors(eyeAng, NULL_VECTOR, rightAxis, NULL_VECTOR);
		ScaleVector(rightAxis, -1.0); // Left axis
		jointId = ForgeJoint_CreateHinge(firstEnt, ent, hitPos, rightAxis, 0.0);
		if (jointId > 0)
		{
			RegisterCustomPartOnChassis(client, firstEnt, jointId, false);
			PrintToChat(client, "%s Attached \x03Motorized Havok Wheel\x01 (#%d)! Bolt a seat with \x03!seat\x01 to drive!", VEH_TAG, jointId);
		}
	}

	if (jointId > 0)
		EmitSoundToClient(client, SND_BUILD);
	else
		PrintToChat(client, "%s Could not create Havok joint (make sure both props are unfrozen physics props).", VEH_TAG);

	g_eBuildTool[client] = Tool_None;
	g_iBuildFirstEntRef[client] = INVALID_ENT_REFERENCE;
}

int FindOrCreateCustomVehForChassis(int client, int chassis)
{
	int ref = EntIndexToEntRef(chassis);
	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (g_Vehicles[i].active && g_Vehicles[i].chassisRef == ref)
			return i;
	}
	int slot = AllocVehicleSlot(GetClientUserId(client), false);
	if (slot == -1)
		return -1;

	ResetVehicleSlot(slot);
	g_Vehicles[slot].active = true;
	g_Vehicles[slot].kind = VehKind_Custom;
	g_Vehicles[slot].ownerUserId = GetClientUserId(client);
	g_Vehicles[slot].chassisRef = ref;
	g_Vehicles[slot].seatRef = ref;
	return slot;
}

void RegisterCustomPartOnChassis(int client, int chassis, int jointId, bool isRotor)
{
	int slot = FindOrCreateCustomVehForChassis(client, chassis);
	if (slot == -1)
		return;
	AddJointToVeh(slot, jointId);
	if (isRotor)
	{
		g_Vehicles[slot].rotorJointId = jointId;
		g_Vehicles[slot].kind = VehKind_Helicopter;
	}
	else if (g_Vehicles[slot].wheelCount < 4)
	{
		g_Vehicles[slot].wheelJointIds[g_Vehicles[slot].wheelCount++] = jointId;
		if (g_Vehicles[slot].rotorJointId <= 0)
			g_Vehicles[slot].kind = VehKind_Truck;
	}
}

public Action Command_ClearMyVehicles(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;
	DestroyVehiclesOwnedBy(GetClientUserId(client));
	PrintToChat(client, "%s Cleared all of your custom Havok vehicles.", VEH_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Pilot Seat Mount / Dismount (!seat or Press E near Seat)
// =========================================================================

public Action Command_MountOrAttachSeat(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (g_iDrivingVeh[client] != -1)
	{
		ExitDriverSeat(client, true);
		return Plugin_Handled;
	}

	// 1. If standing near an existing custom vehicle seat, hop right in!
	int nearSlot = FindNearestVehicleSeat(client, 150.0);
	if (nearSlot != -1)
	{
		EnterDriverSeat(client, nearSlot);
		return Plugin_Handled;
	}

	// 2. Otherwise bolt a new Pilot Seat onto the physics prop the player is aiming at!
	if (!IsVehicleAllowed(client) || !IsHavokJointsReady())
		return Plugin_Handled;

	float hitPos[3];
	int chassis = TraceAimPhysicsEntity(client, hitPos);
	if (chassis == -1)
	{
		PrintToChat(client, "%s Walk near a vehicle seat to mount it, or aim at a physics prop to bolt on a Pilot Seat!", VEH_TAG);
		return Plugin_Handled;
	}

	int slot = FindOrCreateCustomVehForChassis(client, chassis);
	if (slot == -1)
		return Plugin_Handled;

	float cPos[3], cAng[3];
	GetEntPropVector(chassis, Prop_Send, "m_vecOrigin", cPos);
	GetEntPropVector(chassis, Prop_Send, "m_angRotation", cAng);
	hitPos[2] += 8.0;

	int seat = SpawnVehPart(client, MDL_SEAT_CHAIR, hitPos, cAng, 18.0, 235, 195, 70, 2, 1.0);
	if (seat != -1)
	{
		AddPartToVeh(slot, seat);
		AddJointToVeh(slot, ForgeJoint_CreateWeld(chassis, seat, 0.0, 0.0));
		g_Vehicles[slot].seatRef = EntIndexToEntRef(seat);
		EmitSoundToClient(client, SND_BUILD);
		PrintToChat(client, "%s Bolted a \x07FFD700Pilot Seat\x01 onto your contraption! Press \x03E\x01 to hop in!", VEH_TAG);
	}
	return Plugin_Handled;
}

int FindNearestVehicleSeat(int client, float maxDist)
{
	float pPos[3], sPos[3];
	GetClientAbsOrigin(client, pPos);
	int best = -1;
	float bestD = maxDist;

	for (int i = 0; i < MAX_CUSTOM_VEHICLES; i++)
	{
		if (!g_Vehicles[i].active || g_Vehicles[i].driverClient != 0)
			continue;
		int seat = EntRefToEntIndex(g_Vehicles[i].seatRef);
		if (seat <= MaxClients || !IsValidEntity(seat))
			continue;
		GetEntPropVector(seat, Prop_Data, "m_vecAbsOrigin", sPos);
		float d = GetVectorDistance(pPos, sPos);
		if (d < bestD)
		{
			bestD = d;
			best = i;
		}
	}
	return best;
}

void EnterDriverSeat(int client, int slot)
{
	if (slot < 0 || slot >= MAX_CUSTOM_VEHICLES || !g_Vehicles[slot].active || g_Vehicles[slot].driverClient != 0)
		return;

	g_Vehicles[slot].driverClient = client;
	g_iDrivingVeh[client] = slot;
	g_fNextMountTime[client] = GetGameTime() + 0.6;

	SetEntityMoveType(client, MOVETYPE_NOCLIP);
	if (HasEntProp(client, Prop_Send, "m_nForceTauntCam"))
		SetEntProp(client, Prop_Send, "m_nForceTauntCam", 1);

	EmitSoundToClient(client, SND_MOUNT);
	if (g_Vehicles[slot].kind == VehKind_Helicopter)
		PrintToChat(client, "%s Piloting Helicopter: \x03SPACE\x01=Climb, \x03CTRL\x01=Descend, \x03WASD\x01=Fly/Turn, \x03R\x01=Auto-Hover, \x03E\x01=Exit", VEH_TAG);
	else
		PrintToChat(client, "%s Driving Havok Vehicle: \x03W/S\x01=Throttle, \x03A/D\x01=Steer, \x03SPACE\x01=Brake, \x03E\x01=Exit", VEH_TAG);
}

void ExitDriverSeat(int client, bool playSound)
{
	int slot = g_iDrivingVeh[client];
	g_iDrivingVeh[client] = -1;
	g_fNextMountTime[client] = GetGameTime() + 0.6;

	if (slot >= 0 && slot < MAX_CUSTOM_VEHICLES)
	{
		if (g_Vehicles[slot].driverClient == client)
			g_Vehicles[slot].driverClient = 0;

		// Idle motors safely when pilot hops out
		if (IsHavokJointsReady())
		{
			if (g_Vehicles[slot].rotorJointId > 0)
				ForgeJoint_SetRotorControl(g_Vehicles[slot].rotorJointId, g_Vehicles[slot].autoHover ? 0.55 : 0.0, 0.0, 0.0, 0.0);
			for (int w = 0; w < g_Vehicles[slot].wheelCount; w++)
				ForgeJoint_SetMotor(g_Vehicles[slot].wheelJointIds[w], 0.0, 4000.0);
		}
	}

	if (IsClientInGame(client))
	{
		SetEntityMoveType(client, MOVETYPE_WALK);
		if (HasEntProp(client, Prop_Send, "m_nForceTauntCam"))
			SetEntProp(client, Prop_Send, "m_nForceTauntCam", 0);

		// Nudge safely beside vehicle so player doesn't get stuck inside chassis
		if (slot >= 0 && slot < MAX_CUSTOM_VEHICLES)
		{
			int ch = EntRefToEntIndex(g_Vehicles[slot].chassisRef);
			if (ch > MaxClients && IsValidEntity(ch))
			{
				float exitPos[3];
				GetEntPropVector(ch, Prop_Send, "m_vecOrigin", exitPos);
				exitPos[2] += 54.0;
				TeleportEntity(client, exitPos, NULL_VECTOR, view_as<float>({0.0, 0.0, 60.0}));
			}
		}
		if (playSound)
			EmitSoundToClient(client, SND_DISMOUNT);
	}
}

// =========================================================================
// 66.67Hz Pilot Input & Smooth Seat Tracking
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Continue;

	bool useNow = ((buttons & IN_USE) != 0);
	bool usePressed = (useNow && !g_bWasUseHeld[client]);
	g_bWasUseHeld[client] = useNow;

	bool relNow = ((buttons & IN_RELOAD) != 0);
	bool relPressed = (relNow && !g_bWasReloadHeld[client]);
	g_bWasReloadHeld[client] = relNow;

	float now = GetGameTime();

	// Handle two-click custom joint tool on E press
	if (usePressed && g_eBuildTool[client] != Tool_None && g_iDrivingVeh[client] == -1)
	{
		ProcessTwoClickAim(client);
		return Plugin_Continue;
	}

	int slot = g_iDrivingVeh[client];
	if (slot == -1)
	{
		if (usePressed && now >= g_fNextMountTime[client] && IsPlayerAlive(client))
		{
			int nearSlot = FindNearestVehicleSeat(client, 115.0);
			if (nearSlot != -1)
				EnterDriverSeat(client, nearSlot);
		}
		return Plugin_Continue;
	}

	// Currently piloting/driving a custom Havok vehicle!
	if (!g_Vehicles[slot].active || !IsPlayerAlive(client))
	{
		ExitDriverSeat(client, false);
		return Plugin_Continue;
	}

	if (usePressed && now >= g_fNextMountTime[client])
	{
		ExitDriverSeat(client, true);
		return Plugin_Continue;
	}

	int chassis = EntRefToEntIndex(g_Vehicles[slot].chassisRef);
	int seat = EntRefToEntIndex(g_Vehicles[slot].seatRef);
	if (chassis <= MaxClients || !IsValidEntity(chassis))
	{
		ExitDriverSeat(client, false);
		return Plugin_Continue;
	}
	if (seat <= MaxClients || !IsValidEntity(seat))
		seat = chassis;

	// Track pilot smoothly onto the moving seat
	float sPos[3], cVel[3], cAngVel[3];
	GetEntPropVector(seat, Prop_Data, "m_vecAbsOrigin", sPos);
	sPos[2] += 18.0;
	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_GetVelocity") == FeatureStatus_Available && ForgePhys_IsValid(chassis))
		ForgePhys_GetVelocity(chassis, cVel, cAngVel);
	TeleportEntity(client, sPos, NULL_VECTOR, cVel);

	// Zero out walking velocity so noclip doesn't drift off the seat
	vel[0] = 0.0; vel[1] = 0.0; vel[2] = 0.0;

	if (!IsHavokJointsReady())
		return Plugin_Continue;

	float fwdIn = 0.0;
	if (buttons & IN_FORWARD) fwdIn += 1.0;
	if (buttons & IN_BACK)    fwdIn -= 1.0;

	float sideIn = 0.0;
	if (buttons & IN_MOVERIGHT) sideIn += 1.0;
	if (buttons & IN_MOVELEFT)  sideIn -= 1.0;

	if (g_Vehicles[slot].kind == VehKind_Helicopter && g_Vehicles[slot].rotorJointId > 0)
	{
		if (relPressed)
		{
			g_Vehicles[slot].autoHover = !g_Vehicles[slot].autoHover;
			if (g_Vehicles[slot].autoHover)
				g_Vehicles[slot].throttle = 0.55;
		}

		if (buttons & IN_JUMP)
		{
			g_Vehicles[slot].autoHover = false;
			g_Vehicles[slot].throttle += 0.015;
		}
		else if (buttons & IN_DUCK)
		{
			g_Vehicles[slot].autoHover = false;
			g_Vehicles[slot].throttle -= 0.018;
		}
		else if (g_Vehicles[slot].autoHover)
		{
			g_Vehicles[slot].throttle = 0.55;
		}
		else if (g_Vehicles[slot].throttle > 0.56)
		{
			g_Vehicles[slot].throttle -= 0.008;
		}

		if (g_Vehicles[slot].throttle < 0.0) g_Vehicles[slot].throttle = 0.0;
		if (g_Vehicles[slot].throttle > 1.0) g_Vehicles[slot].throttle = 1.0;

		// W/S = Pitch forward/back, A/D = Yaw left/right
		ForgeJoint_SetRotorControl(g_Vehicles[slot].rotorJointId, g_Vehicles[slot].throttle, fwdIn, 0.0, -sideIn);

		if (g_hHudSync != null && (GetGameTickCount() % 6 == 0))
		{
			SetHudTextParams(-1.0, 0.84, 0.2, 0, 229, 255, 220, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(client, g_hHudSync, "HAVOK HELICOPTER | Throttle: %.0f%% | Hover: %s | [SPACE/CTRL] Alt | [R] Hover | [E] Exit",
				g_Vehicles[slot].throttle * 100.0, g_Vehicles[slot].autoHover ? "ON" : "OFF");
		}
	}
	else
	{
		// Truck / RWD Ground Vehicle: rear motorized Havok axles + real steerable front wheels!
		if (relPressed && ForgePhys_IsValid(chassis))
		{
			float flipPos[3], flipAng[3];
			GetEntPropVector(chassis, Prop_Send, "m_vecOrigin", flipPos);
			GetEntPropVector(chassis, Prop_Send, "m_angRotation", flipAng);
			flipPos[2] += 36.0;
			float uprightAng[3];
			uprightAng[0] = 0.0;
			uprightAng[1] = flipAng[1];
			uprightAng[2] = 0.0;
			float zeroVel[3] = { 0.0, 0.0, 0.0 };
			TeleportEntity(chassis, flipPos, uprightAng, zeroVel);
			ForgePhys_SetVelocityInstantaneous(chassis, zeroVel, zeroVel);
			ForgePhys_Wake(chassis);
			EmitSoundToClient(client, SND_MOUNT);
			return Plugin_Continue;
		}

		float wheelSpeed = -fwdIn * 780.0;
		float wheelTorque = (buttons & IN_JUMP) ? 180000.0 : ((fwdIn != 0.0) ? 110000.0 : 4000.0);
		if (buttons & IN_JUMP)
			wheelSpeed = 0.0; // Handbrake locks rear axle

		for (int w = 0; w < g_Vehicles[slot].wheelCount; w++)
		{
			ForgeJoint_SetMotor(g_Vehicles[slot].wheelJointIds[w], wheelSpeed, wheelTorque);
		}

		// Smoothly steer front wheels ±32° on A/D and spin them with real forward velocity!
		float targetSteer = -sideIn * 32.0;
		g_Vehicles[slot].steerAngle += (targetSteer - g_Vehicles[slot].steerAngle) * 0.22;

		if (ForgePhys_IsValid(chassis))
		{
			float chAng[3], chFwd[3], chRight[3];
			GetEntPropVector(chassis, Prop_Send, "m_angRotation", chAng);
			GetAngleVectors(chAng, chFwd, chRight, NULL_VECTOR);
			chFwd[2] = 0.0;
			chRight[2] = 0.0;
			NormalizeVector(chFwd, chFwd);
			NormalizeVector(chRight, chRight);

			float fwdSpeed = cVel[0] * chFwd[0] + cVel[1] * chFwd[1];
			float latSpeed = cVel[0] * chRight[0] + cVel[1] * chRight[1];
			g_Vehicles[slot].frontSpinAngle = (g_Vehicles[slot].frontSpinAngle + fwdSpeed * 0.032) % 360.0;

			// Update visual front steering knuckles in local chassis space
			float localWheelAng[3];
			localWheelAng[0] = g_Vehicles[slot].frontSpinAngle;
			localWheelAng[1] = g_Vehicles[slot].steerAngle;
			localWheelAng[2] = 90.0;
			for (int f = 0; f < 2; f++)
			{
				int fw = EntRefToEntIndex(g_Vehicles[slot].frontWheelRefs[f]);
				if (fw > MaxClients && IsValidEntity(fw))
					SetEntPropVector(fw, Prop_Send, "m_angRotation", localWheelAng);
			}

			// RWD drive force + realistic tire lateral grip (less grip during SPACE handbrake for drifts!)
			bool handbrake = ((buttons & IN_JUMP) != 0);
			float gripDamp = handbrake ? 0.04 : 0.16;
			cVel[0] -= chRight[0] * latSpeed * gripDamp;
			cVel[1] -= chRight[1] * latSpeed * gripDamp;

			if (fwdIn != 0.0 && !handbrake)
			{
				float accel = fwdIn * 24.0;
				cVel[0] += chFwd[0] * accel;
				cVel[1] += chFwd[1] * accel;
			}
			else if (handbrake)
			{
				cVel[0] *= 0.96;
				cVel[1] *= 0.96;
			}

			// Speed-proportional Ackerman car steering (turns naturally when moving, reverses steering in reverse!)
			float speedFactor = FloatAbs(fwdSpeed) / 280.0;
			if (speedFactor > 1.0) speedFactor = 1.0;
			float dirSign = (fwdSpeed >= -15.0) ? 1.0 : -1.0;
			float steerRate = g_Vehicles[slot].steerAngle * 2.8 * speedFactor * dirSign;

			if (FloatAbs(g_Vehicles[slot].steerAngle) > 1.0 && speedFactor > 0.05)
				cAngVel[2] = cAngVel[2] + (steerRate - cAngVel[2]) * 0.20;
			else
				cAngVel[2] *= 0.82;

			ForgePhys_Wake(chassis);
			ForgePhys_SetVelocityInstantaneous(chassis, cVel, cAngVel);
		}

		if (g_hHudSync != null && (GetGameTickCount() % 6 == 0))
		{
			float spd = SquareRoot(cVel[0] * cVel[0] + cVel[1] * cVel[1]);
			SetHudTextParams(-1.0, 0.84, 0.2, 255, 215, 0, 220, 0, 0.0, 0.0, 0.0);
			ShowSyncHudText(client, g_hHudSync, "HAVOK 4x4 TRUCK | Speed: %.0f u/s | [WASD] Drive | [SPACE] Brake | [R] Flip | [E] Exit", spd);
		}
	}

	return Plugin_Continue;
}
