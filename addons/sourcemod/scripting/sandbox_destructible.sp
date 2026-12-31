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

#define PLUGIN_VERSION "1.0.0"
#define DEST_TAG "\x07FF8800[Destructible]\x01"

// 100% verified stock TF2 models (Zero-FastDL, real .phy meshes)
#define MDL_DECK   "models/props_farm/pallet001.mdl"
#define MDL_PILLAR "models/props_2fort/miningcrate001.mdl"
#define MDL_WALL   "models/props_2fort/miningcrate002.mdl"
#define MDL_CRATE  "models/props_hydro/barrel_crate.mdl"
#define MDL_BARREL "models/props_2fort/oildrum.mdl"

#define SND_BREAK_CONC "physics/concrete/concrete_break2.wav"
#define SND_BREAK_WOOD "physics/wood/wood_plank_break1.wav"
#define SND_SNAP       "physics/metal/metal_box_break1.wav"
#define SND_SPAWN      "buttons/button14.wav"

#define MAX_STRUCTURES    4
#define MAX_STRUCT_PIECES 36
#define MAX_STRUCT_JOINTS 64

enum PieceRole
{
	Role_Foundation = 0, // Ground-anchored support pillar
	Role_Pillar     = 1, // Upper support column
	Role_Deck       = 2, // Floor / roof slab
	Role_Wall       = 3  // Wall / crate / payload
};

enum struct StructPiece
{
	int entRef;
	PieceRole role;
	int floorLevel;      // 0 = ground, 1 = 2nd floor, 2 = 3rd floor, 3 = roof
	float hp;
	float maxHp;
	bool broken;
	bool collapsed;
	int baseColor[3];
}

enum struct StructJoint
{
	int jointId;
	int idxA;
	int idxB;
	bool snapped;
}

enum struct DestructibleStruct
{
	bool active;
	int ownerUserId;
	char label[32];
	int pieceCount;
	int jointCount;
	bool collapseTriggered;
	float cleanupAt;
}

DestructibleStruct g_Structs[MAX_STRUCTURES];
StructPiece g_Pieces[MAX_STRUCTURES][MAX_STRUCT_PIECES];
StructJoint g_Joints[MAX_STRUCTURES][MAX_STRUCT_JOINTS];

Handle g_hStressTimer = null;

public Plugin myinfo =
{
	name = "The Forge — Phase 2 Real-Time Destructible Structures",
	author = "The Forge",
	description = "Stress-simulated destructible towers, bridges & forts with cascading Havok collapse (!structure / !tower / !bridge / !fort)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	return APLRes_Success;
}

bool IsHavokReady()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgeJoint_CreateWeld") == FeatureStatus_Available);
}

bool IsDestructAllowed(int client)
{
	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") != FeatureStatus_Available)
		return true;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available && Core_IsLowPopActive())
		return true;
	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	if (StrEqual(mode, "sandbox", false) || StrEqual(mode, "trade", false))
		return true;
	return (client > 0 && CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC));
}

public void OnPluginStart()
{
	CreateConVar("sm_forge_destructible_version", PLUGIN_VERSION, "Forge Destructible Structures version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_structure", Command_Structure, "Spawn or clear real-time destructible Havok buildings: !structure [tower|bridge|fort|clear]");
	RegConsoleCmd("sm_destruct", Command_Structure, "Spawn or clear real-time destructible Havok buildings");
	RegConsoleCmd("sm_tower", Command_QuickTower, "Spawn a 3-story Destructible Havok Watchtower");
	RegConsoleCmd("sm_bridge", Command_QuickBridge, "Spawn a Destructible Havok Suspension Bridge");
	RegConsoleCmd("sm_fort", Command_QuickFort, "Spawn a Destructible Havok Bunker Fort");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	for (int s = 0; s < MAX_STRUCTURES; s++)
		ResetStructSlot(s);

	g_hStressTimer = CreateTimer(0.20, Timer_StructuralStressTick, _, TIMER_REPEAT);
}

public void OnMapStart()
{
	PrecacheModel(MDL_DECK, true);
	PrecacheModel(MDL_PILLAR, true);
	PrecacheModel(MDL_WALL, true);
	PrecacheModel(MDL_CRATE, true);
	PrecacheModel(MDL_BARREL, true);
	PrecacheSound(SND_BREAK_CONC, true);
	PrecacheSound(SND_BREAK_WOOD, true);
	PrecacheSound(SND_SNAP, true);
	PrecacheSound(SND_SPAWN, true);

	DestroyAllStructures();
}

public void OnMapEnd()
{
	DestroyAllStructures();
}

public void OnPluginEnd()
{
	delete g_hStressTimer;
	DestroyAllStructures();
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	DestroyAllStructures();
}

public void OnEntityDestroyed(int entity)
{
	if (entity <= MaxClients || entity >= 2048)
		return;

	int ref = EntIndexToEntRef(entity);
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (!g_Structs[s].active)
			continue;
		for (int p = 0; p < g_Structs[s].pieceCount; p++)
		{
			if (g_Pieces[s][p].entRef == ref)
			{
				if (IsHavokReady())
					ForgeJoint_CleanupEntity(entity);
				g_Pieces[s][p].entRef = INVALID_ENT_REFERENCE;
				g_Pieces[s][p].broken = true;
				g_Pieces[s][p].collapsed = true;
				return;
			}
		}
	}
}

void ResetStructSlot(int s)
{
	g_Structs[s].active = false;
	g_Structs[s].ownerUserId = 0;
	g_Structs[s].label[0] = '\0';
	g_Structs[s].pieceCount = 0;
	g_Structs[s].jointCount = 0;
	g_Structs[s].collapseTriggered = false;
	g_Structs[s].cleanupAt = 0.0;

	for (int p = 0; p < MAX_STRUCT_PIECES; p++)
	{
		g_Pieces[s][p].entRef = INVALID_ENT_REFERENCE;
		g_Pieces[s][p].broken = false;
		g_Pieces[s][p].collapsed = false;
	}
	for (int j = 0; j < MAX_STRUCT_JOINTS; j++)
	{
		g_Joints[s][j].jointId = 0;
		g_Joints[s][j].snapped = false;
	}
}

void DestroyStructSlot(int s)
{
	if (s < 0 || s >= MAX_STRUCTURES || !g_Structs[s].active)
		return;

	if (IsHavokReady())
	{
		for (int j = 0; j < g_Structs[s].jointCount; j++)
		{
			if (g_Joints[s][j].jointId > 0 && !g_Joints[s][j].snapped)
				ForgeJoint_Destroy(g_Joints[s][j].jointId);
		}
	}

	for (int p = 0; p < g_Structs[s].pieceCount; p++)
	{
		int ent = EntRefToEntIndex(g_Pieces[s][p].entRef);
		if (ent > MaxClients && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}
	ResetStructSlot(s);
}

void DestroyAllStructures()
{
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (g_Structs[s].active)
			DestroyStructSlot(s);
	}
}

int AllocStructSlot(int ownerUserId)
{
	int ownedCount = 0;
	int firstOwned = -1;
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (g_Structs[s].active && g_Structs[s].ownerUserId == ownerUserId)
		{
			ownedCount++;
			if (firstOwned == -1)
				firstOwned = s;
		}
	}
	if (ownedCount >= 2 && firstOwned != -1)
	{
		DestroyStructSlot(firstOwned);
		return firstOwned;
	}
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (!g_Structs[s].active)
			return s;
	}
	DestroyStructSlot(0);
	return 0;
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

public bool TraceFilter_IgnorePlayer(int entity, int contentsMask, any client)
{
	return (entity != client);
}

bool GetBuildOrigin(int client, float dist, float outPos[3], float &outYaw)
{
	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	outYaw = eyeAng[1];

	float flatAng[3];
	flatAng[0] = 0.0; flatAng[1] = outYaw; flatAng[2] = 0.0;
	GetAngleVectors(flatAng, fwd, NULL_VECTOR, NULL_VECTOR);

	float startPos[3], endPos[3];
	startPos[0] = eyePos[0] + fwd[0] * dist;
	startPos[1] = eyePos[1] + fwd[1] * dist;
	startPos[2] = eyePos[2] + 140.0;

	endPos[0] = startPos[0];
	endPos[1] = startPos[1];
	endPos[2] = eyePos[2] - 400.0;

	Handle tr = TR_TraceRayFilterEx(startPos, endPos, MASK_SOLID, RayType_EndPoint, TraceFilter_IgnorePlayer, client);
	if (TR_DidHit(tr))
		TR_GetEndPosition(outPos, tr);
	else
	{
		outPos[0] = startPos[0];
		outPos[1] = startPos[1];
		outPos[2] = eyePos[2] - 40.0;
	}
	delete tr;
	return true;
}

void LocalToWorld(const float origin[3], float yawDeg, float lx, float ly, float lz, float outPos[3])
{
	float rad = DegToRad(yawDeg);
	float c = Cosine(rad);
	float s = Sine(rad);
	outPos[0] = origin[0] + lx * c - ly * s;
	outPos[1] = origin[1] + lx * s + ly * c;
	outPos[2] = origin[2] + lz;
}

int AddPiece(int s, int client, const char[] model, const float pos[3], const float ang[3],
	PieceRole role, int floorLvl, float hp, float mass, int r, int g, int b, float scale = 1.0)
{
	if (g_Structs[s].pieceCount >= MAX_STRUCT_PIECES)
		return -1;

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
	SetEntProp(ent, Prop_Data, "m_takedamage", 2);
	SetEntProp(ent, Prop_Data, "m_iHealth", 99999);

	if (GetFeatureStatus(FeatureType_Native, "ForgePhys_SetMass") == FeatureStatus_Available && ForgePhys_IsValid(ent))
	{
		ForgePhys_SetMass(ent, mass);
		ForgePhys_SetDamping(ent, 0.25, 0.40);
	}

	// Pin ground foundation anchors initially so the standing structure is rock-solid until damaged or rammed!
	if (role == Role_Foundation)
		AcceptEntityInput(ent, "DisableMotion");

	TagClientDim(client, ent);
	SDKHook(ent, SDKHook_OnTakeDamage, Hook_PieceDamaged);

	int idx = g_Structs[s].pieceCount++;
	g_Pieces[s][idx].entRef = EntIndexToEntRef(ent);
	g_Pieces[s][idx].role = role;
	g_Pieces[s][idx].floorLevel = floorLvl;
	g_Pieces[s][idx].hp = hp;
	g_Pieces[s][idx].maxHp = hp;
	g_Pieces[s][idx].broken = false;
	g_Pieces[s][idx].collapsed = false;
	g_Pieces[s][idx].baseColor[0] = r;
	g_Pieces[s][idx].baseColor[1] = g;
	g_Pieces[s][idx].baseColor[2] = b;
	return idx;
}

void WeldPieces(int s, int idxA, int idxB, float breakForce = 55000.0)
{
	if (!IsHavokReady() || idxA < 0 || idxB < 0 || g_Structs[s].jointCount >= MAX_STRUCT_JOINTS)
		return;

	int entA = EntRefToEntIndex(g_Pieces[s][idxA].entRef);
	int entB = EntRefToEntIndex(g_Pieces[s][idxB].entRef);
	if (entA <= MaxClients || entB <= MaxClients)
		return;

	int jid = ForgeJoint_CreateWeld(entA, entB, breakForce, breakForce);
	if (jid > 0)
	{
		int j = g_Structs[s].jointCount++;
		g_Joints[s][j].jointId = jid;
		g_Joints[s][j].idxA = idxA;
		g_Joints[s][j].idxB = idxB;
		g_Joints[s][j].snapped = false;
	}
}

// =========================================================================
// Commands & Menu
// =========================================================================

public Action Command_QuickTower(int client, int args)  { SpawnPresetByName(client, "tower"); return Plugin_Handled; }
public Action Command_QuickBridge(int client, int args) { SpawnPresetByName(client, "bridge"); return Plugin_Handled; }
public Action Command_QuickFort(int client, int args)   { SpawnPresetByName(client, "fort"); return Plugin_Handled; }

public Action Command_Structure(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;
	if (!IsDestructAllowed(client))
	{
		PrintToChat(client, "%s Destructible structures are only available in Sandbox & Trade.", DEST_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[24];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "clear", false) || StrEqual(arg, "reset", false))
		{
			DestroyAllStructures();
			PrintToChat(client, "%s Cleared all destructible structures and rubble.", DEST_TAG);
			return Plugin_Handled;
		}
		SpawnPresetByName(client, arg);
		return Plugin_Handled;
	}

	Menu m = new Menu(Handler_StructMenu);
	m.SetTitle("Real-Time Destructible Structures (!structure)\nShoot pillars or ram with !truck to collapse!");
	m.AddItem("tower",  "3-Story Watchtower (!tower)");
	m.AddItem("bridge", "Suspension Bridge (!bridge)");
	m.AddItem("fort",   "Armored Bunker Fort (!fort)");
	m.AddItem("clear",  "Clear All Structures & Rubble");
	m.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_StructMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	if (StrEqual(info, "clear"))
	{
		DestroyAllStructures();
		PrintToChat(client, "%s Cleared all destructible structures.", DEST_TAG);
	}
	else
	{
		SpawnPresetByName(client, info);
	}
	return 0;
}

void SpawnPresetByName(int client, const char[] preset)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;
	if (!IsDestructAllowed(client))
	{
		PrintToChat(client, "%s Destructible structures are only available in Sandbox & Trade.", DEST_TAG);
		return;
	}
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available && !ForgeGuard_IsEdictSafe(160))
	{
		PrintToChat(client, "%s Server entity budget is too high right now — clear some props first!", DEST_TAG);
		return;
	}

	if (StrEqual(preset, "tower", false))
		SpawnWatchtower(client);
	else if (StrEqual(preset, "bridge", false))
		SpawnBridge(client);
	else if (StrEqual(preset, "fort", false))
		SpawnBunkerFort(client);
	else
		PrintToChat(client, "%s Usage: \x03!structure <tower|bridge|fort|clear>\x01", DEST_TAG);
}

// =========================================================================
// Preset 1: 3-Story Destructible Watchtower
// =========================================================================

void SpawnWatchtower(int client)
{
	int s = AllocStructSlot(GetClientUserId(client));
	ResetStructSlot(s);
	g_Structs[s].active = true;
	g_Structs[s].ownerUserId = GetClientUserId(client);
	strcopy(g_Structs[s].label, sizeof(g_Structs[].label), "3-Story Watchtower");

	float basePos[3], yaw;
	GetBuildOrigin(client, 300.0, basePos, yaw);

	float ang[3];
	ang[0] = 0.0; ang[1] = yaw; ang[2] = 0.0;

	static const float corners[4][2] = {
		{  52.0,  52.0 },
		{  52.0, -52.0 },
		{ -52.0,  52.0 },
		{ -52.0, -52.0 }
	};

	int prevDeck = -1;
	int pillars[3][4];
	int decks[3];

	for (int f = 0; f < 3; f++)
	{
		float zPillar = f * 84.0 + 36.0;
		float zDeck   = (f + 1) * 84.0;
		PieceRole pRole = (f == 0) ? Role_Foundation : Role_Pillar;
		float pHp = (f == 0) ? 160.0 : 120.0;

		for (int c = 0; c < 4; c++)
		{
			float pPos[3];
			LocalToWorld(basePos, yaw, corners[c][0], corners[c][1], zPillar, pPos);
			pillars[f][c] = AddPiece(s, client, MDL_PILLAR, pPos, ang, pRole, f, pHp, 110.0, 175, 170, 160, 1.0);
			if (prevDeck != -1)
				WeldPieces(s, prevDeck, pillars[f][c], 52000.0);
		}

		float dPos[3];
		LocalToWorld(basePos, yaw, 0.0, 0.0, zDeck, dPos);
		decks[f] = AddPiece(s, client, MDL_DECK, dPos, ang, Role_Deck, f + 1, 220.0, 180.0, 185, 130, 82, 1.55);

		for (int c = 0; c < 4; c++)
			WeldPieces(s, pillars[f][c], decks[f], 58000.0);

		prevDeck = decks[f];
	}

	// Crown barrels on top roof so they rain down dramatically when it topples!
	for (int b = 0; b < 3; b++)
	{
		float bPos[3];
		LocalToWorld(basePos, yaw, -24.0 + b * 24.0, 0.0, 274.0, bPos);
		int barrel = AddPiece(s, client, MDL_BARREL, bPos, ang, Role_Wall, 3, 60.0, 45.0, 215, 70, 58, 1.0);
		WeldPieces(s, decks[2], barrel, 18000.0);
	}

	EmitSoundToClient(client, SND_SPAWN);
	PrintToChatAll("%s \x03%N\x01 spawned a \x07FFD7003-Story Destructible Watchtower\x01! Shoot out the bottom pillars or ram it with \x03!truck\x01!", DEST_TAG, client);
}

// =========================================================================
// Preset 2: Destructible Suspension Bridge
// =========================================================================

void SpawnBridge(int client)
{
	int s = AllocStructSlot(GetClientUserId(client));
	ResetStructSlot(s);
	g_Structs[s].active = true;
	g_Structs[s].ownerUserId = GetClientUserId(client);
	strcopy(g_Structs[s].label, sizeof(g_Structs[].label), "Destructible Bridge");

	float basePos[3], yaw;
	GetBuildOrigin(client, 340.0, basePos, yaw);

	float ang[3];
	ang[0] = 0.0; ang[1] = yaw; ang[2] = 0.0;

	// 3 spans x 2 piers = 6 ground pillars supporting 3 linked bridge deck slabs
	int piers[3][2];
	int spans[3];

	for (int k = 0; k < 3; k++)
	{
		float lx = -130.0 + k * 130.0;
		for (int side = 0; side < 2; side++)
		{
			float ly = (side == 0) ? 56.0 : -56.0;
			float pPos[3];
			LocalToWorld(basePos, yaw, lx, ly, 36.0, pPos);
			piers[k][side] = AddPiece(s, client, MDL_PILLAR, pPos, ang, Role_Foundation, 0, 150.0, 130.0, 155, 162, 170, 1.0);
		}

		float dPos[3];
		LocalToWorld(basePos, yaw, lx, 0.0, 82.0, dPos);
		spans[k] = AddPiece(s, client, MDL_DECK, dPos, ang, Role_Deck, 1, 220.0, 170.0, 175, 125, 76, 1.65);

		WeldPieces(s, piers[k][0], spans[k], 55000.0);
		WeldPieces(s, piers[k][1], spans[k], 55000.0);
		if (k > 0)
			WeldPieces(s, spans[k - 1], spans[k], 42000.0);
	}

	EmitSoundToClient(client, SND_SPAWN);
	PrintToChatAll("%s \x03%N\x01 spawned a \x07FFD700Destructible Bridge\x01! Blow out the support piers to watch the span snap!", DEST_TAG, client);
}

// =========================================================================
// Preset 3: Destructible Bunker Fort
// =========================================================================

void SpawnBunkerFort(int client)
{
	int s = AllocStructSlot(GetClientUserId(client));
	ResetStructSlot(s);
	g_Structs[s].active = true;
	g_Structs[s].ownerUserId = GetClientUserId(client);
	strcopy(g_Structs[s].label, sizeof(g_Structs[].label), "Destructible Bunker Fort");

	float basePos[3], yaw;
	GetBuildOrigin(client, 300.0, basePos, yaw);

	float ang[3], sideAng[3];
	ang[0] = 0.0; ang[1] = yaw; ang[2] = 0.0;
	sideAng[0] = 0.0; sideAng[1] = yaw + 90.0; sideAng[2] = 0.0;

	static const float corners[4][2] = {
		{  64.0,  64.0 },
		{  64.0, -64.0 },
		{ -64.0,  64.0 },
		{ -64.0, -64.0 }
	};

	int pillars[4];
	for (int c = 0; c < 4; c++)
	{
		float pPos[3];
		LocalToWorld(basePos, yaw, corners[c][0], corners[c][1], 36.0, pPos);
		pillars[c] = AddPiece(s, client, MDL_PILLAR, pPos, ang, Role_Foundation, 0, 175.0, 140.0, 145, 152, 160, 1.0);
	}

	// 3 bunker walls (left, right, back — front open like a real pillbox!)
	float wPos[3];
	LocalToWorld(basePos, yaw, 0.0, 64.0, 42.0, wPos);
	int wallL = AddPiece(s, client, MDL_WALL, wPos, ang, Role_Wall, 0, 135.0, 120.0, 162, 156, 148, 1.0);

	LocalToWorld(basePos, yaw, 0.0, -64.0, 42.0, wPos);
	int wallR = AddPiece(s, client, MDL_WALL, wPos, ang, Role_Wall, 0, 135.0, 120.0, 162, 156, 148, 1.0);

	LocalToWorld(basePos, yaw, -64.0, 0.0, 42.0, wPos);
	int wallB = AddPiece(s, client, MDL_WALL, wPos, sideAng, Role_Wall, 0, 135.0, 120.0, 162, 156, 148, 1.0);

	// Heavy roof slab
	float rPos[3];
	LocalToWorld(basePos, yaw, 0.0, 0.0, 88.0, rPos);
	int roof = AddPiece(s, client, MDL_DECK, rPos, ang, Role_Deck, 1, 260.0, 210.0, 120, 130, 142, 1.75);

	for (int c = 0; c < 4; c++)
		WeldPieces(s, pillars[c], roof, 62000.0);
	WeldPieces(s, wallL, roof, 40000.0);
	WeldPieces(s, wallR, roof, 40000.0);
	WeldPieces(s, wallB, roof, 40000.0);

	EmitSoundToClient(client, SND_SPAWN);
	PrintToChatAll("%s \x03%N\x01 spawned a \x07FFD700Destructible Bunker Fort\x01! Breach the walls or blow the corner pillars!", DEST_TAG, client);
}

// =========================================================================
// Damage & Real-Time Cascading Structural Failure Engine
// =========================================================================

public Action Hook_PieceDamaged(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	int ref = EntIndexToEntRef(victim);
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (!g_Structs[s].active)
			continue;
		for (int p = 0; p < g_Structs[s].pieceCount; p++)
		{
			if (g_Pieces[s][p].entRef != ref)
				continue;

			if (g_Pieces[s][p].broken)
				return Plugin_Handled;

			// Explosives & melee sledgehammers do bonus structural damage!
			float mult = 1.0;
			if (damagetype & DMG_BLAST) mult = 1.75;
			else if (damagetype & DMG_CLUB) mult = 1.40;

			g_Pieces[s][p].hp -= (damage * mult);

			// Darken tint dynamically as cracks accumulate
			float ratio = g_Pieces[s][p].hp / g_Pieces[s][p].maxHp;
			if (ratio < 0.25) ratio = 0.25;
			SetEntityRenderColor(victim,
				RoundToFloor(float(g_Pieces[s][p].baseColor[0]) * ratio),
				RoundToFloor(float(g_Pieces[s][p].baseColor[1]) * ratio),
				RoundToFloor(float(g_Pieces[s][p].baseColor[2]) * ratio), 255);

			if (g_Pieces[s][p].hp <= 0.0)
			{
				ShatterPiece(s, p, attacker);
			}
			return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

void ShatterPiece(int s, int p, int attacker)
{
	if (g_Pieces[s][p].broken)
		return;

	g_Pieces[s][p].broken = true;
	g_Pieces[s][p].collapsed = true;

	int ent = EntRefToEntIndex(g_Pieces[s][p].entRef);
	if (ent > MaxClients && IsValidEntity(ent))
	{
		float pos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
		EmitAmbientSound((g_Pieces[s][p].role == Role_Deck) ? SND_BREAK_WOOD : SND_BREAK_CONC, pos);

		// Snap all Havok welds attached to this piece BEFORE releasing/launching it!
		SnapJointsForPiece(s, p);

		AcceptEntityInput(ent, "EnableMotion");
		if (GetFeatureStatus(FeatureType_Native, "ForgePhys_Wake") == FeatureStatus_Available && ForgePhys_IsValid(ent))
		{
			ForgePhys_Wake(ent);
			float kick[3], spin[3];
			kick[0] = GetRandomFloat(-320.0, 320.0);
			kick[1] = GetRandomFloat(-320.0, 320.0);
			kick[2] = GetRandomFloat(140.0, 320.0);
			spin[0] = GetRandomFloat(-260.0, 260.0);
			spin[1] = GetRandomFloat(-260.0, 260.0);
			spin[2] = GetRandomFloat(-260.0, 260.0);
			ForgePhys_SetVelocityInstantaneous(ent, kick, spin);
		}
		SetEntityRenderColor(ent, 75, 70, 65, 255);
	}

	EvaluateStructuralStability(s, attacker);
}

void SnapJointsForPiece(int s, int p)
{
	for (int j = 0; j < g_Structs[s].jointCount; j++)
	{
		if (g_Joints[s][j].snapped)
			continue;
		if (g_Joints[s][j].idxA == p || g_Joints[s][j].idxB == p)
		{
			if (IsHavokReady() && g_Joints[s][j].jointId > 0)
				ForgeJoint_Destroy(g_Joints[s][j].jointId);
			g_Joints[s][j].snapped = true;
		}
	}
}

void EvaluateStructuralStability(int s, int breakerClient)
{
	// Count intact ground foundations vs total foundations
	int totalFound = 0, aliveFound = 0;
	for (int p = 0; p < g_Structs[s].pieceCount; p++)
	{
		if (g_Pieces[s][p].role == Role_Foundation)
		{
			totalFound++;
			if (!g_Pieces[s][p].broken)
				aliveFound++;
		}
	}

	// If half or fewer foundation pillars remain, start cascading structural collapse!
	if (totalFound > 0 && aliveFound <= (totalFound / 2))
	{
		if (!g_Structs[s].collapseTriggered)
		{
			g_Structs[s].collapseTriggered = true;
			g_Structs[s].cleanupAt = GetGameTime() + 45.0;
			if (breakerClient > 0 && breakerClient <= MaxClients && IsClientInGame(breakerClient))
				PrintToChatAll("%s \x03%N\x01 compromised the \x07FFD700%s\x01 — structural collapse in progress!", DEST_TAG, breakerClient, g_Structs[s].label);
			else
				PrintToChatAll("%s The \x07FFD700%s\x01 is collapsing!", DEST_TAG, g_Structs[s].label);
		}

		// Cascade-snap remaining welds floor by floor (0.18s per floor!) so the building visibly leans & pancakes!
		for (int p = 0; p < g_Structs[s].pieceCount; p++)
		{
			if (g_Pieces[s][p].collapsed)
				continue;
			g_Pieces[s][p].collapsed = true;

			DataPack dp = new DataPack();
			dp.WriteCell(s);
			dp.WriteCell(p);
			float delay = 0.12 + float(g_Pieces[s][p].floorLevel) * 0.22 + GetRandomFloat(0.0, 0.12);
			CreateTimer(delay, Timer_CascadeReleasePiece, dp, TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

public Action Timer_CascadeReleasePiece(Handle timer, DataPack dp)
{
	dp.Reset();
	int s = dp.ReadCell();
	int p = dp.ReadCell();
	delete dp;

	if (s < 0 || s >= MAX_STRUCTURES || !g_Structs[s].active || p < 0 || p >= g_Structs[s].pieceCount)
		return Plugin_Stop;

	SnapJointsForPiece(s, p);

	int ent = EntRefToEntIndex(g_Pieces[s][p].entRef);
	if (ent > MaxClients && IsValidEntity(ent))
	{
		float pos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
		EmitAmbientSound(SND_SNAP, pos);

		AcceptEntityInput(ent, "EnableMotion");
		if (GetFeatureStatus(FeatureType_Native, "ForgePhys_Wake") == FeatureStatus_Available && ForgePhys_IsValid(ent))
		{
			ForgePhys_Wake(ent);
			float nudge[3], spin[3];
			nudge[0] = GetRandomFloat(-110.0, 110.0);
			nudge[1] = GetRandomFloat(-110.0, 110.0);
			nudge[2] = -40.0;
			spin[0] = GetRandomFloat(-90.0, 90.0);
			spin[1] = GetRandomFloat(-90.0, 90.0);
			spin[2] = GetRandomFloat(-90.0, 90.0);
			ForgePhys_AddVelocity(ent, nudge, spin);
		}
	}
	return Plugin_Stop;
}

public Action Timer_StructuralStressTick(Handle timer)
{
	float now = GetGameTime();
	for (int s = 0; s < MAX_STRUCTURES; s++)
	{
		if (!g_Structs[s].active)
			continue;

		// Auto-clean collapsed rubble after 45 seconds so the map stays crisp and fast
		if (g_Structs[s].collapseTriggered && g_Structs[s].cleanupAt > 0.0 && now >= g_Structs[s].cleanupAt)
		{
			DestroyStructSlot(s);
			continue;
		}
	}
	return Plugin_Continue;
}
