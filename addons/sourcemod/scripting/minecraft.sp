#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#define PLUGIN_VERSION "1.0.0"
#define MC_TAG "\x0755DD55[Minecraft]\x01"

#define VOX_SX 64
#define VOX_SY 64
#define VOX_SZ 24
#define DEFAULT_BLOCK_SIZE 48.0
#define MAX_LIVE_BLOCKS 1100
#define STREAM_RADIUS 8
#define DESPAWN_RADIUS 10

#define MDL_BLOCK "models/props_2fort/miningcrate002.mdl"
#define SND_MINE_WOOD  "physics/wood/wood_box_impact_hard1.wav"
#define SND_MINE_STONE "physics/concrete/concrete_impact_hard1.wav"
#define SND_PLACE      "physics/wood/wood_box_impact_soft1.wav"
#define SND_BREAK      "physics/wood/wood_plank_break1.wav"
#define SND_TNT_FUSE   "weapons/cguard/charging.wav"
#define SND_TNT_BOOM   "weapons/explode1.wav"

enum VoxelType
{
	Vox_Air = 0,
	Vox_Bedrock = 1,
	Vox_Stone = 2,
	Vox_Dirt = 3,
	Vox_Grass = 4,
	Vox_Wood = 5,
	Vox_Leaves = 6,
	Vox_Cobble = 7,
	Vox_Planks = 8,
	Vox_Coal = 9,
	Vox_Iron = 10,
	Vox_Gold = 11,
	Vox_Diamond = 12,
	Vox_TNT = 13,
	Vox_Brick = 14,
	Vox_MAX = 15
}

enum ToolTier
{
	Tool_Hand = 0,
	Tool_Wood = 1,
	Tool_Stone = 2,
	Tool_Iron = 3,
	Tool_Diamond = 4
}

// =========================================================================
// Globals
// =========================================================================

bool g_bHasVoxelEngine = false;
bool g_bWorldActive = false;
float g_fWorldOrigin[3];
float g_fBlockSize = DEFAULT_BLOCK_SIZE;
float g_fBlockOffsetZ = 0.0;
int g_iCurrentSeed = 1337;

int g_iBlockEntRef[VOX_SX][VOX_SY][VOX_SZ];
int g_iActiveBlockCount = 0;

int g_iInv[MAXPLAYERS + 1][Vox_MAX];
int g_iSelectedBlock[MAXPLAYERS + 1];
ToolTier g_ToolTier[MAXPLAYERS + 1];
bool g_bCreative[MAXPLAYERS + 1];

// Mining state per player
int g_iMineTarget[MAXPLAYERS + 1][3];
float g_fMineProgress[MAXPLAYERS + 1];
float g_fNextMineTick[MAXPLAYERS + 1];
float g_fNextPlaceTick[MAXPLAYERS + 1];
float g_fNextCycleTick[MAXPLAYERS + 1];
float g_fNextFuseSound = 0.0;
float g_fNextBoomSound = 0.0;

Handle g_hHudSync = null;
Handle g_hStreamTimer = null;
Handle g_hHudTimer = null;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "Minecraft-in-TF2 (Voxel Prototype)",
	author = "The Forge",
	description = "Admin-only procedural C++ voxel survival & building gamemode powered by forge_native",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	g_hHudSync = CreateHudSynchronizer();

	RegConsoleCmd("sm_mc", Command_MinecraftMenu, "Open Minecraft Crafting & Inventory menu");
	RegConsoleCmd("sm_craft", Command_MinecraftMenu, "Open Minecraft Crafting & Inventory menu");
	RegConsoleCmd("sm_mcspawn", Command_McSpawn, "Teleport to the center surface of the voxel world");
	RegAdminCmd("sm_mccreative", Command_McCreative, ADMFLAG_GENERIC, "Toggle Creative Mode (instant break & infinite blocks)");
	RegAdminCmd("sm_mcgen", Command_McGenerate, ADMFLAG_ROOT, "Regenerate voxel world with a new seed: !mcgen [seed]");

	AddCommandListener(CommandListener_VoiceMenu, "voicemenu");
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);

	ResetBlockRefs();
	for (int i = 1; i <= MaxClients; i++)
		ResetPlayerState(i);

	g_bHasVoxelEngine = (GetFeatureStatus(FeatureType_Native, "ForgeVoxel_Generate") == FeatureStatus_Available);
	if (g_bHasVoxelEngine)
	{
		StartVoxelWorld(GetURandomInt() & 0x7FFFFFFF);
	}
	else
	{
		LogError("[Minecraft] forge_native v1.5.0 (ForgeVoxel_*) is not loaded yet! Restart the TF2 server after CI deploys forge_native.ext.2.tf2.so.");
	}
}

public void OnMapStart()
{
	PrecacheModel(MDL_BLOCK, true);
	PrecacheSound(SND_MINE_WOOD, true);
	PrecacheSound(SND_MINE_STONE, true);
	PrecacheSound(SND_PLACE, true);
	PrecacheSound(SND_BREAK, true);
	PrecacheSound(SND_TNT_FUSE, true);
	PrecacheSound(SND_TNT_BOOM, true);

	g_bHasVoxelEngine = (GetFeatureStatus(FeatureType_Native, "ForgeVoxel_Generate") == FeatureStatus_Available);
	if (g_bHasVoxelEngine && !g_bWorldActive)
	{
		StartVoxelWorld(GetURandomInt() & 0x7FFFFFFF);
	}
}

public void OnMapEnd()
{
	ShutdownVoxelWorld();
}

public void OnPluginEnd()
{
	ShutdownVoxelWorld();
}

public void OnClientPutInServer(int client)
{
	ResetPlayerState(client);
}

public void OnClientDisconnect(int client)
{
	ResetPlayerState(client);
}

// =========================================================================
// World Initialization & Cleanup
// =========================================================================

void ResetBlockRefs()
{
	for (int x = 0; x < VOX_SX; x++)
		for (int y = 0; y < VOX_SY; y++)
			for (int z = 0; z < VOX_SZ; z++)
				g_iBlockEntRef[x][y][z] = INVALID_ENT_REFERENCE;
	g_iActiveBlockCount = 0;
}

void ResetPlayerState(int client)
{
	for (int b = 0; b < view_as<int>(Vox_MAX); b++)
		g_iInv[client][b] = 0;

	// Starter blocks so players can immediately test building
	g_iInv[client][Vox_Dirt] = 16;
	g_iInv[client][Vox_Planks] = 16;
	g_iInv[client][Vox_Cobble] = 8;
	g_iInv[client][Vox_TNT] = 2;

	g_iSelectedBlock[client] = view_as<int>(Vox_Planks);
	g_ToolTier[client] = Tool_Wood;
	g_bCreative[client] = false;

	g_iMineTarget[client][0] = -1;
	g_iMineTarget[client][1] = -1;
	g_iMineTarget[client][2] = -1;
	g_fMineProgress[client] = 0.0;
	g_fNextMineTick[client] = 0.0;
	g_fNextPlaceTick[client] = 0.0;
	g_fNextCycleTick[client] = 0.0;
}

float DetectFlatGroundZ()
{
	float start[3] = { 0.0, 0.0, 1500.0 };
	float ang[3] = { 90.0, 0.0, 0.0 };
	Handle tr = TR_TraceRayFilterEx(start, ang, MASK_SOLID_BRUSHONLY, RayType_Infinite, TraceFilter_WorldOnly);
	float z = 0.0;
	if (TR_DidHit(tr))
	{
		float endPos[3];
		TR_GetEndPosition(endPos, tr);
		z = endPos[2];
	}
	delete tr;
	return z;
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}

void MeasureBlockModel()
{
	g_fBlockSize = DEFAULT_BLOCK_SIZE;
	g_fBlockOffsetZ = 0.0;

	int probe = CreateEntityByName("prop_dynamic_override");
	if (probe == -1)
		return;

	DispatchKeyValue(probe, "model", MDL_BLOCK);
	DispatchSpawn(probe);

	float mins[3], maxs[3];
	GetEntPropVector(probe, Prop_Send, "m_vecMins", mins);
	GetEntPropVector(probe, Prop_Send, "m_vecMaxs", maxs);
	AcceptEntityInput(probe, "Kill");

	float sx = maxs[0] - mins[0];
	float sy = maxs[1] - mins[1];
	float sz = maxs[2] - mins[2];

	float minDim = sx;
	if (sy > 8.0 && sy < minDim) minDim = sy;
	if (sz > 8.0 && sz < minDim) minDim = sz;

	if (minDim >= 16.0 && minDim <= 128.0)
	{
		// Slight 1 HU snugness eliminates thin visual seams between adjacent crates
		g_fBlockSize = minDim - 1.0;
		g_fBlockOffsetZ = -mins[2];
	}
}

void StartVoxelWorld(int seed)
{
	ShutdownVoxelWorld();

	if (!g_bHasVoxelEngine)
		return;

	PrecacheModel(MDL_BLOCK, true);
	MeasureBlockModel();
	g_iCurrentSeed = seed;

	float groundZ = DetectFlatGroundZ();
	g_fWorldOrigin[0] = -(float(VOX_SX) * g_fBlockSize * 0.5);
	g_fWorldOrigin[1] = -(float(VOX_SY) * g_fBlockSize * 0.5);
	g_fWorldOrigin[2] = groundZ;

	ForgeVoxel_Generate(seed, g_fWorldOrigin, g_fBlockSize);
	g_bWorldActive = true;
	g_fNextFuseSound = 0.0;
	g_fNextBoomSound = 0.0;

	g_hStreamTimer = CreateTimer(0.10, Timer_StreamWorld, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	g_hHudTimer = CreateTimer(0.25, Timer_UpdateHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	PrintToChatAll("%s Procedural voxel world generated (Seed: \x03%d\x01)! LMB = Mine | RMB = Place | R = Cycle Block | \x03!mc\x01 = Craft", MC_TAG, seed);

	// Teleport any already-spawned players to the surface center
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i))
			TeleportPlayerToSurface(i);
	}
}

void ShutdownVoxelWorld()
{
	delete g_hStreamTimer;
	delete g_hHudTimer;

	for (int x = 0; x < VOX_SX; x++)
	{
		for (int y = 0; y < VOX_SY; y++)
		{
			for (int z = 0; z < VOX_SZ; z++)
			{
				int ref = g_iBlockEntRef[x][y][z];
				if (ref != INVALID_ENT_REFERENCE)
				{
					int ent = EntRefToEntIndex(ref);
					if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
						AcceptEntityInput(ent, "Kill");
					g_iBlockEntRef[x][y][z] = INVALID_ENT_REFERENCE;
				}
			}
		}
	}
	g_iActiveBlockCount = 0;

	if (g_bHasVoxelEngine && g_bWorldActive)
	{
		ForgeVoxel_Clear();
	}
	g_bWorldActive = false;
}

// =========================================================================
// Coordinate Helpers & Block Entity Spawning
// =========================================================================

void VoxelToWorldCenter(int x, int y, int z, float outPos[3])
{
	outPos[0] = g_fWorldOrigin[0] + (float(x) + 0.5) * g_fBlockSize;
	outPos[1] = g_fWorldOrigin[1] + (float(y) + 0.5) * g_fBlockSize;
	outPos[2] = g_fWorldOrigin[2] + (float(z) + 0.5) * g_fBlockSize;
}

void WorldToVoxel(const float pos[3], int &x, int &y, int &z)
{
	x = RoundToFloor((pos[0] - g_fWorldOrigin[0]) / g_fBlockSize);
	y = RoundToFloor((pos[1] - g_fWorldOrigin[1]) / g_fBlockSize);
	z = RoundToFloor((pos[2] - g_fWorldOrigin[2]) / g_fBlockSize);
}

bool InVoxelBounds(int x, int y, int z)
{
	return (x >= 0 && x < VOX_SX && y >= 0 && y < VOX_SY && z >= 0 && z < VOX_SZ);
}

void GetBlockColor(VoxelType type, int color[3])
{
	switch (type)
	{
		case Vox_Bedrock: { color[0] = 45;  color[1] = 45;  color[2] = 52;  }
		case Vox_Stone:   { color[0] = 135; color[1] = 135; color[2] = 142; }
		case Vox_Dirt:    { color[0] = 140; color[1] = 92;  color[2] = 54;  }
		case Vox_Grass:   { color[0] = 74;  color[1] = 175; color[2] = 58;  }
		case Vox_Wood:    { color[0] = 115; color[1] = 70;  color[2] = 36;  }
		case Vox_Leaves:  { color[0] = 44;  color[1] = 135; color[2] = 44;  }
		case Vox_Cobble:  { color[0] = 168; color[1] = 168; color[2] = 175; }
		case Vox_Planks:  { color[0] = 200; color[1] = 152; color[2] = 92;  }
		case Vox_Coal:    { color[0] = 65;  color[1] = 65;  color[2] = 72;  }
		case Vox_Iron:    { color[0] = 212; color[1] = 190; color[2] = 168; }
		case Vox_Gold:    { color[0] = 255; color[1] = 212; color[2] = 50;  }
		case Vox_Diamond: { color[0] = 64;  color[1] = 235; color[2] = 255; }
		case Vox_TNT:     { color[0] = 228; color[1] = 44;  color[2] = 44;  }
		case Vox_Brick:   { color[0] = 188; color[1] = 82;  color[2] = 66;  }
		default:          { color[0] = 255; color[1] = 255; color[2] = 255; }
	}
}

void GetBlockName(VoxelType type, char[] out, int maxlen)
{
	switch (type)
	{
		case Vox_Bedrock: strcopy(out, maxlen, "Bedrock");
		case Vox_Stone:   strcopy(out, maxlen, "Stone");
		case Vox_Dirt:    strcopy(out, maxlen, "Dirt");
		case Vox_Grass:   strcopy(out, maxlen, "Grass");
		case Vox_Wood:    strcopy(out, maxlen, "Oak Wood");
		case Vox_Leaves:  strcopy(out, maxlen, "Leaves");
		case Vox_Cobble:  strcopy(out, maxlen, "Cobblestone");
		case Vox_Planks:  strcopy(out, maxlen, "Wood Planks");
		case Vox_Coal:    strcopy(out, maxlen, "Coal");
		case Vox_Iron:    strcopy(out, maxlen, "Iron");
		case Vox_Gold:    strcopy(out, maxlen, "Gold");
		case Vox_Diamond: strcopy(out, maxlen, "Diamond");
		case Vox_TNT:     strcopy(out, maxlen, "TNT");
		case Vox_Brick:   strcopy(out, maxlen, "Brick");
		default:          strcopy(out, maxlen, "Air");
	}
}

float GetBlockHardness(VoxelType type)
{
	switch (type)
	{
		case Vox_Bedrock: return 99999.0;
		case Vox_Leaves:  return 0.25;
		case Vox_TNT:     return 0.20;
		case Vox_Dirt, Vox_Grass: return 0.55;
		case Vox_Wood, Vox_Planks: return 0.85;
		case Vox_Stone, Vox_Cobble, Vox_Brick: return 1.35;
		case Vox_Coal:    return 1.50;
		case Vox_Iron:    return 1.90;
		case Vox_Gold:    return 2.10;
		case Vox_Diamond: return 2.80;
		default:          return 1.0;
	}
}

float GetToolSpeed(ToolTier tier)
{
	switch (tier)
	{
		case Tool_Hand:    return 1.0;
		case Tool_Wood:    return 1.6;
		case Tool_Stone:   return 2.4;
		case Tool_Iron:    return 3.5;
		case Tool_Diamond: return 5.5;
		default:           return 1.0;
	}
}

void GetToolName(ToolTier tier, char[] out, int maxlen)
{
	switch (tier)
	{
		case Tool_Hand:    strcopy(out, maxlen, "Hand");
		case Tool_Wood:    strcopy(out, maxlen, "Wood Pickaxe");
		case Tool_Stone:   strcopy(out, maxlen, "Stone Pickaxe");
		case Tool_Iron:    strcopy(out, maxlen, "Iron Pickaxe");
		case Tool_Diamond: strcopy(out, maxlen, "Diamond Pickaxe");
		default:           strcopy(out, maxlen, "Hand");
	}
}

bool EvictFarthestBlock()
{
	int pCoords[MAXPLAYERS + 1][2];
	int pCount = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i))
			continue;
		float pos[3];
		GetClientAbsOrigin(i, pos);
		int vx, vy, vz;
		WorldToVoxel(pos, vx, vy, vz);
		pCoords[pCount][0] = vx;
		pCoords[pCount][1] = vy;
		pCount++;
	}

	int bestX = -1, bestY = -1, bestZ = -1;
	int bestDistSq = -1;

	for (int x = 0; x < VOX_SX; x++)
	{
		for (int y = 0; y < VOX_SY; y++)
		{
			int minD2 = 999999;
			for (int p = 0; p < pCount; p++)
			{
				int dx = x - pCoords[p][0];
				int dy = y - pCoords[p][1];
				int d2 = dx * dx + dy * dy;
				if (d2 < minD2) minD2 = d2;
			}
			if (minD2 <= bestDistSq)
				continue;

			for (int z = 0; z < VOX_SZ; z++)
			{
				if (g_iBlockEntRef[x][y][z] != INVALID_ENT_REFERENCE)
				{
					bestDistSq = minD2;
					bestX = x;
					bestY = y;
					bestZ = z;
					break;
				}
			}
		}
	}

	if (bestX != -1)
	{
		DespawnBlockEntity(bestX, bestY, bestZ);
		return true;
	}
	return false;
}

bool SpawnBlockEntity(int x, int y, int z, VoxelType type, bool forceEvict = false)
{
	if (!InVoxelBounds(x, y, z) || type == Vox_Air)
		return false;

	if (g_iBlockEntRef[x][y][z] != INVALID_ENT_REFERENCE)
	{
		int existing = EntRefToEntIndex(g_iBlockEntRef[x][y][z]);
		if (existing != INVALID_ENT_REFERENCE && IsValidEntity(existing))
			return true;
		g_iBlockEntRef[x][y][z] = INVALID_ENT_REFERENCE;
		if (g_iActiveBlockCount > 0) g_iActiveBlockCount--;
	}

	bool edictSafe = true;
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_IsEdictSafe") == FeatureStatus_Available)
		edictSafe = ForgeGuard_IsEdictSafe(260);

	if (g_iActiveBlockCount >= MAX_LIVE_BLOCKS || !edictSafe)
	{
		if (!forceEvict || !EvictFarthestBlock())
			return false;
	}

	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent == -1)
		return false;

	DispatchKeyValue(ent, "model", MDL_BLOCK);
	DispatchKeyValue(ent, "solid", "6");
	DispatchSpawn(ent);
	ActivateEntity(ent);

	float pos[3];
	pos[0] = g_fWorldOrigin[0] + (float(x) + 0.5) * g_fBlockSize;
	pos[1] = g_fWorldOrigin[1] + (float(y) + 0.5) * g_fBlockSize;
	pos[2] = g_fWorldOrigin[2] + float(z) * g_fBlockSize + g_fBlockOffsetZ;
	TeleportEntity(ent, pos, NULL_VECTOR, NULL_VECTOR);

	int col[3];
	GetBlockColor(type, col);
	SetEntityRenderMode(ent, RENDER_TRANSCOLOR);
	SetEntityRenderColor(ent, col[0], col[1], col[2], 255);

	g_iBlockEntRef[x][y][z] = EntIndexToEntRef(ent);
	g_iActiveBlockCount++;
	return true;
}

void DespawnBlockEntity(int x, int y, int z)
{
	if (!InVoxelBounds(x, y, z))
		return;
	int ref = g_iBlockEntRef[x][y][z];
	if (ref == INVALID_ENT_REFERENCE)
		return;

	int ent = EntRefToEntIndex(ref);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");

	g_iBlockEntRef[x][y][z] = INVALID_ENT_REFERENCE;
	if (g_iActiveBlockCount > 0)
		g_iActiveBlockCount--;
}

void RefreshNeighborhood(int cx, int cy, int cz)
{
	for (int dx = -1; dx <= 1; dx++)
	{
		for (int dy = -1; dy <= 1; dy++)
		{
			for (int dz = -1; dz <= 1; dz++)
			{
				int nx = cx + dx, ny = cy + dy, nz = cz + dz;
				if (!InVoxelBounds(nx, ny, nz))
					continue;
				VoxelType t = view_as<VoxelType>(ForgeVoxel_GetBlock(nx, ny, nz));
				if (t == Vox_Air || !ForgeVoxel_IsExposed(nx, ny, nz))
				{
					DespawnBlockEntity(nx, ny, nz);
				}
				else
				{
					SpawnBlockEntity(nx, ny, nz, t);
				}
			}
		}
	}
}

// =========================================================================
// Chunk Streaming Timer (Edict-Safe Around Active Players)
// =========================================================================

public Action Timer_StreamWorld(Handle timer)
{
	if (!g_bWorldActive || !g_bHasVoxelEngine)
		return Plugin_Continue;

	int playerVox[MAXPLAYERS + 1][2];
	int playerLead[MAXPLAYERS + 1][2];
	int playerCount = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i))
			continue;

		float pos[3], vel[3];
		GetClientAbsOrigin(i, pos);
		GetEntPropVector(i, Prop_Data, "m_vecVelocity", vel);

		int vx, vy, vz;
		WorldToVoxel(pos, vx, vy, vz);
		if (vx < 0) vx = 0;
		if (vx >= VOX_SX) vx = VOX_SX - 1;
		if (vy < 0) vy = 0;
		if (vy >= VOX_SY) vy = VOX_SY - 1;

		// Predict 0.35s ahead of fast-moving players (Scouts) so ground is always solid ahead of them
		float leadPos[3];
		leadPos[0] = pos[0] + vel[0] * 0.35;
		leadPos[1] = pos[1] + vel[1] * 0.35;
		leadPos[2] = pos[2];
		int lx, ly, lz;
		WorldToVoxel(leadPos, lx, ly, lz);
		if (lx < 0) lx = 0;
		if (lx >= VOX_SX) lx = VOX_SX - 1;
		if (ly < 0) ly = 0;
		if (ly >= VOX_SY) ly = VOX_SY - 1;

		playerVox[playerCount][0] = vx;
		playerVox[playerCount][1] = vy;
		playerLead[playerCount][0] = lx;
		playerLead[playerCount][1] = ly;
		playerCount++;
	}

	if (playerCount == 0)
		return Plugin_Continue;

	// 1. Despawn blocks beyond DESPAWN_RADIUS from all players
	int despawnSq = DESPAWN_RADIUS * DESPAWN_RADIUS;
	for (int x = 0; x < VOX_SX; x++)
	{
		for (int y = 0; y < VOX_SY; y++)
		{
			bool keep = false;
			for (int p = 0; p < playerCount; p++)
			{
				int dx = x - playerVox[p][0];
				int dy = y - playerVox[p][1];
				if (dx * dx + dy * dy <= despawnSq)
				{
					keep = true;
					break;
				}
			}
			if (!keep)
			{
				for (int z = 0; z < VOX_SZ; z++)
				{
					if (g_iBlockEntRef[x][y][z] != INVALID_ENT_REFERENCE)
						DespawnBlockEntity(x, y, z);
				}
			}
		}
	}

	// 2. Priority Foot-Safety Pass: immediately guarantee solid ground beneath & ahead of every player
	int spawnedThisTick = 0;
	for (int p = 0; p < playerCount; p++)
	{
		int centers[2][2];
		centers[0][0] = playerVox[p][0];
		centers[0][1] = playerVox[p][1];
		centers[1][0] = playerLead[p][0];
		centers[1][1] = playerLead[p][1];

		for (int cIdx = 0; cIdx < 2; cIdx++)
		{
			for (int dx = -2; dx <= 2; dx++)
			{
				for (int dy = -2; dy <= 2; dy++)
				{
					int bx = centers[cIdx][0] + dx;
					int by = centers[cIdx][1] + dy;
					if (bx < 0 || bx >= VOX_SX || by < 0 || by >= VOX_SY)
						continue;

					int surfZ = ForgeVoxel_GetSurfaceZ(bx, by);
					for (int bz = surfZ; bz >= surfZ - 1 && bz >= 0; bz--)
					{
						if (g_iBlockEntRef[bx][by][bz] != INVALID_ENT_REFERENCE)
							continue;
						VoxelType t = view_as<VoxelType>(ForgeVoxel_GetBlock(bx, by, bz));
						if (t != Vox_Air && ForgeVoxel_IsExposed(bx, by, bz))
						{
							if (SpawnBlockEntity(bx, by, bz, t, true))
								spawnedThisTick++;
						}
					}
				}
			}
		}
	}

	// 3. Fair round-robin streaming of remaining exposed blocks around every player
	// Buffer 512 so every exposed surface/cliff/tree block inside STREAM_RADIUS=8 fits without truncation!
	int packed[512];
	const int maxSpawnPerTick = 96;
	int perPlayerBudget = (maxSpawnPerTick - spawnedThisTick) / playerCount;
	if (perPlayerBudget < 16)
		perPlayerBudget = 16;

	for (int p = 0; p < playerCount && spawnedThisTick < maxSpawnPerTick; p++)
	{
		int pSpawned = 0;
		int count = ForgeVoxel_GetVisibleBlocks(playerVox[p][0], playerVox[p][1], STREAM_RADIUS, packed, sizeof(packed));
		for (int i = 0; i < count && pSpawned < perPlayerBudget && spawnedThisTick < maxSpawnPerTick; i++)
		{
			int val = packed[i];
			int x = val & 0xFF;
			int y = (val >> 8) & 0xFF;
			int z = (val >> 16) & 0xFF;
			VoxelType type = view_as<VoxelType>((val >> 24) & 0xFF);

			if (g_iBlockEntRef[x][y][z] == INVALID_ENT_REFERENCE)
			{
				if (SpawnBlockEntity(x, y, z, type))
				{
					pSpawned++;
					spawnedThisTick++;
				}
			}
		}
	}

	return Plugin_Continue;
}

// =========================================================================
// Player Spawning & Live HUD
// =========================================================================

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (!g_bHasVoxelEngine)
	{
		PrintToChat(client, "%s Waiting for \x03forge_native v1.5.0\x01 — restart the TF2 server once after CI deploys the extension!", MC_TAG);
		return;
	}

	if (g_bWorldActive)
	{
		RequestFrame(Frame_TeleportToSurface, GetClientUserId(client));
	}
}

public void Frame_TeleportToSurface(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
	{
		TeleportPlayerToSurface(client);
	}
}

void TeleportPlayerToSurface(int client)
{
	if (!g_bWorldActive)
		return;

	int cx = VOX_SX / 2;
	int cy = VOX_SY / 2;
	int surfZ = ForgeVoxel_GetSurfaceZ(cx, cy);

	// Ensure immediate spawn platform blocks exist before teleporting
	for (int dx = -2; dx <= 2; dx++)
	{
		for (int dy = -2; dy <= 2; dy++)
		{
			int bx = cx + dx, by = cy + dy;
			int bz = ForgeVoxel_GetSurfaceZ(bx, by);
			VoxelType t = view_as<VoxelType>(ForgeVoxel_GetBlock(bx, by, bz));
			if (t != Vox_Air)
				SpawnBlockEntity(bx, by, bz, t);
		}
	}

	float pos[3];
	VoxelToWorldCenter(cx, cy, surfZ + 1, pos);
	pos[2] += 16.0;
	TeleportEntity(client, pos, NULL_VECTOR, view_as<float>({ 0.0, 0.0, 0.0 }));
}

public Action Timer_UpdateHud(Handle timer)
{
	if (!g_bWorldActive || g_hHudSync == null)
		return Plugin_Continue;

	char blockName[32], toolName[32], hudText[192];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i))
			continue;

		VoxelType sel = view_as<VoxelType>(g_iSelectedBlock[i]);
		GetBlockName(sel, blockName, sizeof(blockName));
		GetToolName(g_ToolTier[i], toolName, sizeof(toolName));

		float pos[3];
		GetClientAbsOrigin(i, pos);
		int vx, vy, vz;
		WorldToVoxel(pos, vx, vy, vz);

		if (g_bCreative[i])
		{
			Format(hudText, sizeof(hudText), "[CREATIVE] Block: %s (INF) | Pos: %d, %d, %d\nLMB: Break | RMB: Place | E: Ignite TNT | R: Cycle | !mc: Craft", blockName, vx, vy, vz);
		}
		else
		{
			Format(hudText, sizeof(hudText), "Block: %s (%d) | %s | Pos: %d, %d, %d\nLMB: Mine/Ignite | RMB: Place | E: Ignite TNT | R: Cycle | !mc: Craft", blockName, g_iInv[i][sel], toolName, vx, vy, vz);
		}

		SetHudTextParams(-1.0, 0.84, 0.35, 130, 255, 130, 230, 0, 0.0, 0.0, 0.0);
		ShowSyncHudText(i, g_hHudSync, "%s", hudText);
	}

	return Plugin_Continue;
}

// =========================================================================
// Controls: LMB Mine, RMB Place, R Cycle Block
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	if (!g_bWorldActive || !g_bHasVoxelEngine || client <= 0 || client > MaxClients)
		return Plugin_Continue;
	if (!IsClientInGame(client) || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	float now = GetGameTime();

	// [R] Cycle selected hotbar block
	if ((buttons & IN_RELOAD) != 0 && now >= g_fNextCycleTick[client])
	{
		g_fNextCycleTick[client] = now + 0.28;
		CycleSelectedBlock(client);
	}

	// [LMB] Mine targeted block
	if ((buttons & IN_ATTACK) != 0 && now >= g_fNextMineTick[client])
	{
		g_fNextMineTick[client] = now + 0.14;
		HandlePlayerMine(client);
	}
	else if ((buttons & IN_ATTACK) == 0)
	{
		g_fMineProgress[client] = 0.0;
	}

	// [RMB] Place selected block
	if ((buttons & IN_ATTACK2) != 0 && now >= g_fNextPlaceTick[client])
	{
		g_fNextPlaceTick[client] = now + 0.25;
		HandlePlayerPlace(client);
	}

	return Plugin_Continue;
}

void CycleSelectedBlock(int client)
{
	int start = g_iSelectedBlock[client];
	for (int step = 1; step < view_as<int>(Vox_MAX); step++)
	{
		int cand = (start + step) % view_as<int>(Vox_MAX);
		if (cand <= view_as<int>(Vox_Bedrock))
			continue;
		if (g_bCreative[client] || g_iInv[client][cand] > 0)
		{
			g_iSelectedBlock[client] = cand;
			return;
		}
	}
}

void HandlePlayerMine(int client)
{
	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

	int hit[3], place[3];
	if (!ForgeVoxel_Raycast(eyePos, fwd, 320.0, hit, place))
	{
		g_fMineProgress[client] = 0.0;
		return;
	}

	VoxelType type = view_as<VoxelType>(ForgeVoxel_GetBlock(hit[0], hit[1], hit[2]));
	if (type == Vox_Air)
		return;

	if (type == Vox_Bedrock && !g_bCreative[client])
	{
		PrintCenterText(client, "Bedrock is unbreakable!");
		return;
	}

	// Instant TNT ignition on punch!
	if (type == Vox_TNT && !g_bCreative[client])
	{
		IgniteTNT(hit[0], hit[1], hit[2], client);
		return;
	}

	if (g_iMineTarget[client][0] != hit[0] || g_iMineTarget[client][1] != hit[1] || g_iMineTarget[client][2] != hit[2])
	{
		g_iMineTarget[client][0] = hit[0];
		g_iMineTarget[client][1] = hit[1];
		g_iMineTarget[client][2] = hit[2];
		g_fMineProgress[client] = 0.0;
	}

	float hardness = GetBlockHardness(type);
	float speed = g_bCreative[client] ? 999.0 : GetToolSpeed(g_ToolTier[client]);
	g_fMineProgress[client] += (0.14 * speed) / hardness;

	float worldPos[3];
	VoxelToWorldCenter(hit[0], hit[1], hit[2], worldPos);

	if (g_fMineProgress[client] >= 1.0)
	{
		g_fMineProgress[client] = 0.0;
		ForgeVoxel_SetBlock(hit[0], hit[1], hit[2], view_as<int>(Vox_Air));
		DespawnBlockEntity(hit[0], hit[1], hit[2]);
		RefreshNeighborhood(hit[0], hit[1], hit[2]);

		EmitAmbientSound(SND_BREAK, worldPos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75);

		if (!g_bCreative[client])
		{
			VoxelType drop = type;
			if (type == Vox_Grass) drop = Vox_Dirt;
			else if (type == Vox_Stone) drop = Vox_Cobble;
			g_iInv[client][drop]++;

			char dropName[32];
			GetBlockName(drop, dropName, sizeof(dropName));
			PrintCenterText(client, "+1 %s (%d)", dropName, g_iInv[client][drop]);
		}
	}
	else
	{
		bool isWood = (type == Vox_Wood || type == Vox_Planks || type == Vox_Leaves || type == Vox_Dirt || type == Vox_Grass);
		EmitAmbientSound(isWood ? SND_MINE_WOOD : SND_MINE_STONE, worldPos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.55);

		char bName[32];
		GetBlockName(type, bName, sizeof(bName));
		int pct = RoundToNearest(g_fMineProgress[client] * 100.0);
		if (pct > 99) pct = 99;
		PrintCenterText(client, "Mining %s... %d%%", bName, pct);
	}
}

void HandlePlayerPlace(int client)
{
	VoxelType sel = view_as<VoxelType>(g_iSelectedBlock[client]);
	if (sel <= Vox_Bedrock || sel >= Vox_MAX)
		return;

	if (!g_bCreative[client] && g_iInv[client][sel] <= 0)
	{
		PrintCenterText(client, "Out of blocks! Press [R] to switch or !mc to craft.");
		return;
	}

	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

	int hit[3], place[3];
	if (!ForgeVoxel_Raycast(eyePos, fwd, 320.0, hit, place))
		return;

	if (!InVoxelBounds(place[0], place[1], place[2]))
		return;

	if (ForgeVoxel_GetBlock(place[0], place[1], place[2]) != view_as<int>(Vox_Air))
		return;

	// Don't place a block inside any player's body
	float bCenter[3], pPos[3];
	VoxelToWorldCenter(place[0], place[1], place[2], bCenter);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		GetClientAbsOrigin(i, pPos);
		pPos[2] += 36.0;
		if (FloatAbs(pPos[0] - bCenter[0]) < 46.0 && FloatAbs(pPos[1] - bCenter[1]) < 46.0 && FloatAbs(pPos[2] - bCenter[2]) < 56.0)
		{
			return;
		}
	}

	if (!ForgeVoxel_SetBlock(place[0], place[1], place[2], view_as<int>(sel)))
		return;

	SpawnBlockEntity(place[0], place[1], place[2], sel, true);
	if (!g_bCreative[client])
		g_iInv[client][sel]--;

	EmitAmbientSound(SND_PLACE, bCenter, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7);
}

// =========================================================================
// TNT Voxel Crater Explosion (Chain-Reaction & Creative [E] Support)
// =========================================================================

public Action CommandListener_VoiceMenu(int client, const char[] command, int argc)
{
	if (!g_bWorldActive || !g_bHasVoxelEngine || client <= 0 || client > MaxClients)
		return Plugin_Continue;
	if (!IsClientInGame(client) || IsFakeClient(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	if (argc >= 2)
	{
		char arg1[8], arg2[8];
		GetCmdArg(1, arg1, sizeof(arg1));
		GetCmdArg(2, arg2, sizeof(arg2));
		// TF2 default [E] key sends "voicemenu 0 0"
		if (StrEqual(arg1, "0") && StrEqual(arg2, "0"))
		{
			float eyePos[3], eyeAng[3], fwd[3];
			GetClientEyePosition(client, eyePos);
			GetClientEyeAngles(client, eyeAng);
			GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);

			int hit[3], place[3];
			if (ForgeVoxel_Raycast(eyePos, fwd, 320.0, hit, place))
			{
				if (view_as<VoxelType>(ForgeVoxel_GetBlock(hit[0], hit[1], hit[2])) == Vox_TNT)
				{
					IgniteTNT(hit[0], hit[1], hit[2], client, 2.5);
					return Plugin_Handled;
				}
			}
		}
	}
	return Plugin_Continue;
}

void IgniteTNT(int x, int y, int z, int igniter, float fuseTime = 2.5)
{
	float now = GetGameTime();
	if (now >= g_fNextFuseSound)
	{
		g_fNextFuseSound = now + 0.25;
		float pos[3];
		VoxelToWorldCenter(x, y, z, pos);
		EmitAmbientSound(SND_TNT_FUSE, pos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.32);
	}
	if (igniter > 0 && IsClientInGame(igniter))
		PrintCenterText(igniter, "TNT IGNITED! Run!");

	int ent = EntRefToEntIndex(g_iBlockEntRef[x][y][z]);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
	{
		SetEntityRenderColor(ent, 255, 255, 255, 255);
	}

	DataPack dp = new DataPack();
	dp.WriteCell(x);
	dp.WriteCell(y);
	dp.WriteCell(z);
	CreateTimer(fuseTime, Timer_DetonateTNT, dp, TIMER_FLAG_NO_MAPCHANGE | TIMER_DATA_HNDL_CLOSE);
}

public Action Timer_DetonateTNT(Handle timer, DataPack dp)
{
	dp.Reset();
	int cx = dp.ReadCell();
	int cy = dp.ReadCell();
	int cz = dp.ReadCell();

	if (!g_bWorldActive || !g_bHasVoxelEngine)
		return Plugin_Stop;

	// If already exploded by another chain, skip
	if (view_as<VoxelType>(ForgeVoxel_GetBlock(cx, cy, cz)) != Vox_TNT)
		return Plugin_Stop;

	const int rad = 3;
	int radSq = rad * rad;

	// 1. Detect nearby TNT blocks BEFORE carving crater so they chain-react!
	int chainCoords[16][3];
	int chainCount = 0;

	for (int x = cx - rad; x <= cx + rad && chainCount < 16; x++)
	{
		for (int y = cy - rad; y <= cy + rad && chainCount < 16; y++)
		{
			for (int z = cz - rad; z <= cz + rad && chainCount < 16; z++)
			{
				if (x == cx && y == cy && z == cz)
					continue;
				if (!InVoxelBounds(x, y, z))
					continue;
				int dx = x - cx, dy = y - cy, dz = z - cz;
				if (dx * dx + dy * dy + dz * dz > radSq)
					continue;
				if (view_as<VoxelType>(ForgeVoxel_GetBlock(x, y, z)) == Vox_TNT)
				{
					chainCoords[chainCount][0] = x;
					chainCoords[chainCount][1] = y;
					chainCoords[chainCount][2] = z;
					chainCount++;
				}
			}
		}
	}

	// 2. Carve the 3D spherical crater
	ForgeVoxel_Explode(cx, cy, cz, rad);

	// 3. Restore nearby TNT blocks briefly as primed white blocks and trigger staggered chain-reaction fuses
	for (int i = 0; i < chainCount; i++)
	{
		int tx = chainCoords[i][0];
		int ty = chainCoords[i][1];
		int tz = chainCoords[i][2];
		ForgeVoxel_SetBlock(tx, ty, tz, view_as<int>(Vox_TNT));
		SpawnBlockEntity(tx, ty, tz, Vox_TNT);
		IgniteTNT(tx, ty, tz, 0, GetRandomFloat(0.30, 0.70));
	}

	float now = GetGameTime();
	if (now >= g_fNextBoomSound)
	{
		g_fNextBoomSound = now + 0.20;
		float centerPos[3];
		VoxelToWorldCenter(cx, cy, cz, centerPos);
		EmitAmbientSound(SND_TNT_BOOM, centerPos, SOUND_FROM_WORLD, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.42);
	}

	// 4. Refresh visual entities across crater + 1-block shell
	for (int x = cx - (rad + 1); x <= cx + (rad + 1); x++)
	{
		for (int y = cy - (rad + 1); y <= cy + (rad + 1); y++)
		{
			for (int z = cz - (rad + 1); z <= cz + (rad + 1); z++)
			{
				if (!InVoxelBounds(x, y, z))
					continue;
				VoxelType t = view_as<VoxelType>(ForgeVoxel_GetBlock(x, y, z));
				if (t == Vox_Air || !ForgeVoxel_IsExposed(x, y, z))
					DespawnBlockEntity(x, y, z);
				else
					SpawnBlockEntity(x, y, z, t);
			}
		}
	}

	return Plugin_Stop;
}

// =========================================================================
// Commands & Crafting Menu (!mc / !craft)
// =========================================================================

public Action Command_McSpawn(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;
	TeleportPlayerToSurface(client);
	PrintToChat(client, "%s Teleported to world spawn surface.", MC_TAG);
	return Plugin_Handled;
}

public Action Command_McCreative(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;
	g_bCreative[client] = !g_bCreative[client];
	PrintToChat(client, "%s Creative Mode: \x03%s\x01.", MC_TAG, g_bCreative[client] ? "ENABLED (Instant Break + Infinite Blocks)" : "DISABLED (Survival)");
	return Plugin_Handled;
}

public Action Command_McGenerate(int client, int args)
{
	if (!g_bHasVoxelEngine)
	{
		ReplyToCommand(client, "[Minecraft] forge_native v1.5.0 is not loaded yet — restart the TF2 server once.");
		return Plugin_Handled;
	}

	int seed = GetURandomInt() & 0x7FFFFFFF;
	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		seed = StringToInt(arg);
	}
	StartVoxelWorld(seed);
	return Plugin_Handled;
}

public Action Command_MinecraftMenu(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	ShowMinecraftMainMenu(client);
	return Plugin_Handled;
}

void ShowMinecraftMainMenu(int client)
{
	Menu menu = new Menu(Handler_McMain);
	menu.SetTitle("Minecraft-in-TF2 (Prototype)\nSeed: %d | Active Blocks: %d/%d", g_iCurrentSeed, g_iActiveBlockCount, MAX_LIVE_BLOCKS);

	menu.AddItem("blocks", "Select Block to Place");
	menu.AddItem("craft",  "Crafting Table (Pickaxes, Planks, TNT)");
	menu.AddItem("spawn",  "Teleport to Spawn Surface (!mcspawn)");

	if (CheckCommandAccess(client, "sm_mccreative", ADMFLAG_GENERIC))
	{
		menu.AddItem("creative", g_bCreative[client] ? "Creative Mode: ON (Click to Toggle)" : "Creative Mode: OFF (Click to Toggle)");
	}
	if (CheckCommandAccess(client, "sm_mcgen", ADMFLAG_ROOT))
	{
		menu.AddItem("regen", "Regenerate World (New Random Seed)");
	}

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_McMain(Menu menu, MenuAction action, int client, int item)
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

	if (StrEqual(info, "blocks"))
		ShowBlockSelectMenu(client);
	else if (StrEqual(info, "craft"))
		ShowCraftMenu(client);
	else if (StrEqual(info, "spawn"))
		TeleportPlayerToSurface(client);
	else if (StrEqual(info, "creative"))
	{
		g_bCreative[client] = !g_bCreative[client];
		PrintToChat(client, "%s Creative Mode: \x03%s\x01.", MC_TAG, g_bCreative[client] ? "ON" : "OFF");
		ShowMinecraftMainMenu(client);
	}
	else if (StrEqual(info, "regen"))
	{
		StartVoxelWorld(GetURandomInt() & 0x7FFFFFFF);
	}
	return 0;
}

void ShowBlockSelectMenu(int client)
{
	Menu menu = new Menu(Handler_BlockSelect);
	menu.SetTitle("Select Block to Place");

	char idStr[8], name[32], line[64];
	for (int b = view_as<int>(Vox_Stone); b < view_as<int>(Vox_MAX); b++)
	{
		if (!g_bCreative[client] && g_iInv[client][b] <= 0)
			continue;
		GetBlockName(view_as<VoxelType>(b), name, sizeof(name));
		IntToString(b, idStr, sizeof(idStr));
		if (g_bCreative[client])
			Format(line, sizeof(line), "%s [INF]%s", name, (g_iSelectedBlock[client] == b) ? " *" : "");
		else
			Format(line, sizeof(line), "%s (%d)%s", name, g_iInv[client][b], (g_iSelectedBlock[client] == b) ? " *" : "");
		menu.AddItem(idStr, line);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_BlockSelect(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowMinecraftMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char idStr[8];
	menu.GetItem(item, idStr, sizeof(idStr));
	g_iSelectedBlock[client] = StringToInt(idStr);

	char name[32];
	GetBlockName(view_as<VoxelType>(g_iSelectedBlock[client]), name, sizeof(name));
	PrintToChat(client, "%s Selected block: \x03%s\x01.", MC_TAG, name);
	ShowBlockSelectMenu(client);
	return 0;
}

void ShowCraftMenu(int client)
{
	Menu menu = new Menu(Handler_CraftMenu);
	menu.SetTitle("Crafting Table\nWood:%d Planks:%d Cobble:%d Coal:%d Iron:%d Diamond:%d",
		g_iInv[client][Vox_Wood], g_iInv[client][Vox_Planks], g_iInv[client][Vox_Cobble],
		g_iInv[client][Vox_Coal], g_iInv[client][Vox_Iron], g_iInv[client][Vox_Diamond]);

	menu.AddItem("planks",    "4x Wood Planks  (1 Oak Wood)");
	menu.AddItem("brick",     "4x Brick        (2 Cobblestone + 1 Coal)");
	menu.AddItem("tnt",       "1x TNT Block    (2 Coal + 2 Dirt)");
	menu.AddItem("pick_stone","Stone Pickaxe   (3 Cobble + 2 Planks)");
	menu.AddItem("pick_iron", "Iron Pickaxe    (3 Iron + 2 Planks)");
	menu.AddItem("pick_diam", "Diamond Pickaxe (3 Diamond + 2 Planks)");

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CraftMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowMinecraftMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "planks"))
	{
		if (g_iInv[client][Vox_Wood] >= 1)
		{
			g_iInv[client][Vox_Wood] -= 1;
			g_iInv[client][Vox_Planks] += 4;
			PrintToChat(client, "%s Crafted \x034x Wood Planks\x01!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 1 Oak Wood.", MC_TAG);
	}
	else if (StrEqual(info, "brick"))
	{
		if (g_iInv[client][Vox_Cobble] >= 2 && g_iInv[client][Vox_Coal] >= 1)
		{
			g_iInv[client][Vox_Cobble] -= 2;
			g_iInv[client][Vox_Coal] -= 1;
			g_iInv[client][Vox_Brick] += 4;
			PrintToChat(client, "%s Crafted \x034x Brick\x01!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 2 Cobblestone + 1 Coal.", MC_TAG);
	}
	else if (StrEqual(info, "tnt"))
	{
		if (g_iInv[client][Vox_Coal] >= 2 && g_iInv[client][Vox_Dirt] >= 2)
		{
			g_iInv[client][Vox_Coal] -= 2;
			g_iInv[client][Vox_Dirt] -= 2;
			g_iInv[client][Vox_TNT] += 1;
			PrintToChat(client, "%s Crafted \x031x TNT Block\x01!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 2 Coal + 2 Dirt.", MC_TAG);
	}
	else if (StrEqual(info, "pick_stone"))
	{
		if (g_iInv[client][Vox_Cobble] >= 3 && g_iInv[client][Vox_Planks] >= 2)
		{
			g_iInv[client][Vox_Cobble] -= 3;
			g_iInv[client][Vox_Planks] -= 2;
			if (g_ToolTier[client] < Tool_Stone) g_ToolTier[client] = Tool_Stone;
			PrintToChat(client, "%s Crafted \x03Stone Pickaxe\x01 (2.4x speed)!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 3 Cobblestone + 2 Wood Planks.", MC_TAG);
	}
	else if (StrEqual(info, "pick_iron"))
	{
		if (g_iInv[client][Vox_Iron] >= 3 && g_iInv[client][Vox_Planks] >= 2)
		{
			g_iInv[client][Vox_Iron] -= 3;
			g_iInv[client][Vox_Planks] -= 2;
			if (g_ToolTier[client] < Tool_Iron) g_ToolTier[client] = Tool_Iron;
			PrintToChat(client, "%s Crafted \x03Iron Pickaxe\x01 (3.5x speed)!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 3 Iron + 2 Wood Planks.", MC_TAG);
	}
	else if (StrEqual(info, "pick_diam"))
	{
		if (g_iInv[client][Vox_Diamond] >= 3 && g_iInv[client][Vox_Planks] >= 2)
		{
			g_iInv[client][Vox_Diamond] -= 3;
			g_iInv[client][Vox_Planks] -= 2;
			g_ToolTier[client] = Tool_Diamond;
			PrintToChat(client, "%s Crafted \x03Diamond Pickaxe\x01 (5.5x speed)!", MC_TAG);
		}
		else PrintToChat(client, "%s Need 3 Diamond + 2 Wood Planks.", MC_TAG);
	}

	ShowCraftMenu(client);
	return 0;
}
