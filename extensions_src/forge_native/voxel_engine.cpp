#include "extension.h"
#include <cstdint>
#include <cmath>
#include <cstring>
#include <vector>
#include <queue>
#include <algorithm>

namespace
{
	constexpr int VOX_SX = 64;
	constexpr int VOX_SY = 64;
	constexpr int VOX_SZ = 24;
	constexpr int VOX_TOTAL = VOX_SX * VOX_SY * VOX_SZ;

	enum VoxelType : uint8_t
	{
		VOX_AIR         = 0,
		VOX_BEDROCK     = 1,
		VOX_STONE       = 2,
		VOX_DIRT        = 3,
		VOX_GRASS       = 4,
		VOX_WOOD        = 5,
		VOX_LEAVES      = 6,
		VOX_COBBLE      = 7,
		VOX_PLANKS      = 8,
		VOX_COAL_ORE    = 9,
		VOX_IRON_ORE    = 10,
		VOX_GOLD_ORE    = 11,
		VOX_DIAMOND_ORE = 12,
		VOX_TNT         = 13,
		VOX_BRICK       = 14
	};

	uint8_t g_Voxels[VOX_TOTAL];
	bool g_bVoxelReady = false;
	float g_fOrigin[3] = { 0.0f, 0.0f, 0.0f };
	float g_fBlockSize = 64.0f;

	// =========================================================================
	// 3D Airspace Occupancy Grid & 3D A* Pathfinder (for Living City AI)
	// =========================================================================
	constexpr int AIR_SX = 48;
	constexpr int AIR_SY = 48;
	constexpr int AIR_SZ = 16;
	constexpr int AIR_TOTAL = AIR_SX * AIR_SY * AIR_SZ;

	uint8_t g_AirGrid[AIR_TOTAL]; // 0 = open airspace, 1 = solid building/ground
	bool g_bAirReady = false;
	float g_fAirMin[3] = { -4096.0f, -4096.0f, -512.0f };
	float g_fAirMax[3] = {  4096.0f,  4096.0f, 2048.0f };
	float g_fAirCell[3] = { 170.666f, 170.666f, 160.0f };

	inline bool AirInBounds(int x, int y, int z)
	{
		return (x >= 0 && x < AIR_SX && y >= 0 && y < AIR_SY && z >= 0 && z < AIR_SZ);
	}

	inline int AirIdx(int x, int y, int z)
	{
		return (z * AIR_SY + y) * AIR_SX + x;
	}

	inline void AirWorldToCell(const float pos[3], int &cx, int &cy, int &cz)
	{
		cx = static_cast<int>(std::floor((pos[0] - g_fAirMin[0]) / g_fAirCell[0]));
		cy = static_cast<int>(std::floor((pos[1] - g_fAirMin[1]) / g_fAirCell[1]));
		cz = static_cast<int>(std::floor((pos[2] - g_fAirMin[2]) / g_fAirCell[2]));
		if (cx < 0) cx = 0; if (cx >= AIR_SX) cx = AIR_SX - 1;
		if (cy < 0) cy = 0; if (cy >= AIR_SY) cy = AIR_SY - 1;
		if (cz < 0) cz = 0; if (cz >= AIR_SZ) cz = AIR_SZ - 1;
	}

	inline void AirCellToWorldCenter(int x, int y, int z, float outPos[3])
	{
		outPos[0] = g_fAirMin[0] + (static_cast<float>(x) + 0.5f) * g_fAirCell[0];
		outPos[1] = g_fAirMin[1] + (static_cast<float>(y) + 0.5f) * g_fAirCell[1];
		outPos[2] = g_fAirMin[2] + (static_cast<float>(z) + 0.5f) * g_fAirCell[2];
	}

	// Fast 3D voxel line-of-sight check: returns true if blocked by a solid cell
	bool AirIsLineBlocked(int x0, int y0, int z0, int x1, int y1, int z1)
	{
		float dx = static_cast<float>(x1 - x0);
		float dy = static_cast<float>(y1 - y0);
		float dz = static_cast<float>(z1 - z0);
		float steps = std::max(std::fabs(dx), std::max(std::fabs(dy), std::fabs(dz)));
		if (steps < 1.0f)
			return false;

		int n = static_cast<int>(std::ceil(steps));
		for (int i = 1; i < n; i++)
		{
			float t = static_cast<float>(i) / static_cast<float>(n);
			int cx = static_cast<int>(std::round(static_cast<float>(x0) + dx * t));
			int cy = static_cast<int>(std::round(static_cast<float>(y0) + dy * t));
			int cz = static_cast<int>(std::round(static_cast<float>(z0) + dz * t));
			if (AirInBounds(cx, cy, cz) && g_AirGrid[AirIdx(cx, cy, cz)] != 0)
				return true;
		}
		return false;
	}

	bool AirFindNearestOpen(int &cx, int &cy, int &cz)
	{
		if (AirInBounds(cx, cy, cz) && g_AirGrid[AirIdx(cx, cy, cz)] == 0)
			return true;
		for (int r = 1; r <= 4; r++)
		{
			for (int dz = 0; dz <= r; dz++)
			{
				for (int dx = -r; dx <= r; dx++)
				{
					for (int dy = -r; dy <= r; dy++)
					{
						int nx = cx + dx, ny = cy + dy, nz = cz + dz;
						if (AirInBounds(nx, ny, nz) && g_AirGrid[AirIdx(nx, ny, nz)] == 0)
						{
							cx = nx; cy = ny; cz = nz;
							return true;
						}
					}
				}
			}
		}
		return false;
	}

	struct AirAStarNode
	{
		int idx;
		float f;
		bool operator>(const AirAStarNode &o) const { return f > o.f; }
	};

	bool AirFindPath3D(int sx, int sy, int sz, int gx, int gy, int gz, float outWp[3])
	{
		if (!AirFindNearestOpen(sx, sy, sz) || !AirFindNearestOpen(gx, gy, gz))
			return false;

		int startIdx = AirIdx(sx, sy, sz);
		int goalIdx  = AirIdx(gx, gy, gz);
		if (startIdx == goalIdx)
		{
			AirCellToWorldCenter(gx, gy, gz, outWp);
			return true;
		}

		// Quick straight-line shortcut if airspace between start and goal is completely clear
		if (!AirIsLineBlocked(sx, sy, sz, gx, gy, gz))
		{
			AirCellToWorldCenter(gx, gy, gz, outWp);
			return true;
		}

		static float gScore[AIR_TOTAL];
		static int cameFrom[AIR_TOTAL];
		static uint8_t closed[AIR_TOTAL];

		for (int i = 0; i < AIR_TOTAL; i++)
		{
			gScore[i] = 1e30f;
			cameFrom[i] = -1;
			closed[i] = 0;
		}

		auto Heur = [&](int x, int y, int z) -> float {
			float dx = static_cast<float>(x - gx);
			float dy = static_cast<float>(y - gy);
			float dz = static_cast<float>(z - gz);
			return std::sqrt(dx * dx + dy * dy + dz * dz);
		};

		std::priority_queue<AirAStarNode, std::vector<AirAStarNode>, std::greater<AirAStarNode>> pq;
		gScore[startIdx] = 0.0f;
		pq.push({ startIdx, Heur(sx, sy, sz) });

		static const int kDirs[10][3] = {
			{ 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 },
			{ 0, 0, 1 }, { 0, 0, -1 },
			{ 1, 1, 0 }, { 1, -1, 0 }, { -1, 1, 0 }, { -1, -1, 0 }
		};
		static const float kCosts[10] = {
			1.0f, 1.0f, 1.0f, 1.0f,
			1.15f, 1.15f,
			1.414f, 1.414f, 1.414f, 1.414f
		};

		int bestReached = startIdx;
		float bestHeur = Heur(sx, sy, sz);
		int expansions = 0;
		constexpr int MAX_EXPANSIONS = 2048;

		while (!pq.empty() && expansions < MAX_EXPANSIONS)
		{
			int cur = pq.top().idx;
			pq.pop();

			if (closed[cur])
				continue;
			closed[cur] = 1;
			expansions++;

			if (cur == goalIdx)
			{
				bestReached = cur;
				break;
			}

			int cz = cur / (AIR_SX * AIR_SY);
			int rem = cur % (AIR_SX * AIR_SY);
			int cy = rem / AIR_SX;
			int cx = rem % AIR_SX;

			float hCur = Heur(cx, cy, cz);
			if (hCur < bestHeur)
			{
				bestHeur = hCur;
				bestReached = cur;
			}

			for (int d = 0; d < 10; d++)
			{
				int nx = cx + kDirs[d][0];
				int ny = cy + kDirs[d][1];
				int nz = cz + kDirs[d][2];
				if (!AirInBounds(nx, ny, nz))
					continue;
				int nIdx = AirIdx(nx, ny, nz);
				if (closed[nIdx] || g_AirGrid[nIdx] != 0)
					continue;

				// Prevent diagonal corner-cutting through skyscrapers
				if (d >= 6)
				{
					if (g_AirGrid[AirIdx(cx + kDirs[d][0], cy, cz)] != 0 ||
					    g_AirGrid[AirIdx(cx, cy + kDirs[d][1], cz)] != 0)
						continue;
				}

				float ng = gScore[cur] + kCosts[d];
				if (ng < gScore[nIdx])
				{
					gScore[nIdx] = ng;
					cameFrom[nIdx] = cur;
					pq.push({ nIdx, ng + Heur(nx, ny, nz) });
				}
			}
		}

		if (bestReached == startIdx)
			return false;

		// Walk back to the waypoint 2–3 steps ahead of start for smooth curved flight
		std::vector<int> path;
		int trace = bestReached;
		while (trace != -1 && trace != startIdx)
		{
			path.push_back(trace);
			trace = cameFrom[trace];
		}
		if (path.empty())
			return false;

		// path.back() is 1 step from start; pick 2 steps ahead if clear for smoother steering
		int pickIdx = path.back();
		if (path.size() >= 2)
		{
			int twoAhead = path[path.size() - 2];
			int tz = twoAhead / (AIR_SX * AIR_SY);
			int tr = twoAhead % (AIR_SX * AIR_SY);
			int ty = tr / AIR_SX;
			int tx = tr % AIR_SX;
			if (!AirIsLineBlocked(sx, sy, sz, tx, ty, tz))
				pickIdx = twoAhead;
		}

		int pz = pickIdx / (AIR_SX * AIR_SY);
		int pr = pickIdx % (AIR_SX * AIR_SY);
		int py = pr / AIR_SX;
		int px = pr % AIR_SX;
		AirCellToWorldCenter(px, py, pz, outWp);
		return true;
	}

	inline bool InBounds(int x, int y, int z)
	{
		return (x >= 0 && x < VOX_SX && y >= 0 && y < VOX_SY && z >= 0 && z < VOX_SZ);
	}

	inline int Idx(int x, int y, int z)
	{
		return (z * VOX_SY + y) * VOX_SX + x;
	}

	inline uint8_t GetVox(int x, int y, int z)
	{
		if (!InBounds(x, y, z))
			return VOX_AIR;
		return g_Voxels[Idx(x, y, z)];
	}

	inline void SetVox(int x, int y, int z, uint8_t type)
	{
		if (!InBounds(x, y, z))
			return;
		g_Voxels[Idx(x, y, z)] = type;
	}

	inline uint32_t Hash32(uint32_t v)
	{
		v ^= v >> 16;
		v *= 0x7feb352du;
		v ^= v >> 15;
		v *= 0x846ca68bu;
		v ^= v >> 16;
		return v;
	}

	inline float Hash2D(int x, int y, uint32_t seed)
	{
		uint32_t h = Hash32(static_cast<uint32_t>(x) * 374761393u
		                  + static_cast<uint32_t>(y) * 668265263u
		                  + seed * 1442695041u);
		return static_cast<float>(h & 0xFFFFu) / 65535.0f;
	}

	inline float Hash3D(int x, int y, int z, uint32_t seed)
	{
		uint32_t h = Hash32(static_cast<uint32_t>(x) * 374761393u
		                  + static_cast<uint32_t>(y) * 668265263u
		                  + static_cast<uint32_t>(z) * 2246822519u
		                  + seed * 1442695041u);
		return static_cast<float>(h & 0xFFFFu) / 65535.0f;
	}

	inline float SmoothStep(float t)
	{
		return t * t * (3.0f - 2.0f * t);
	}

	float ValueNoise2D(float x, float y, uint32_t seed)
	{
		int xi = static_cast<int>(std::floor(x));
		int yi = static_cast<int>(std::floor(y));
		float xf = SmoothStep(x - static_cast<float>(xi));
		float yf = SmoothStep(y - static_cast<float>(yi));

		float v00 = Hash2D(xi,     yi,     seed);
		float v10 = Hash2D(xi + 1, yi,     seed);
		float v01 = Hash2D(xi,     yi + 1, seed);
		float v11 = Hash2D(xi + 1, yi + 1, seed);

		float i1 = v00 + (v10 - v00) * xf;
		float i2 = v01 + (v11 - v01) * xf;
		return i1 + (i2 - i1) * yf;
	}

	bool IsExposedInternal(int x, int y, int z)
	{
		if (!InBounds(x, y, z))
			return false;
		if (g_Voxels[Idx(x, y, z)] == VOX_AIR)
			return false;

		if (z == VOX_SZ - 1 || GetVox(x, y, z + 1) == VOX_AIR) return true;
		if (z > 0 && GetVox(x, y, z - 1) == VOX_AIR) return true;
		if (x == 0 || GetVox(x - 1, y, z) == VOX_AIR) return true;
		if (x == VOX_SX - 1 || GetVox(x + 1, y, z) == VOX_AIR) return true;
		if (y == 0 || GetVox(x, y - 1, z) == VOX_AIR) return true;
		if (y == VOX_SY - 1 || GetVox(x, y + 1, z) == VOX_AIR) return true;
		return false;
	}

	void GenerateWorldInternal(uint32_t seed)
	{
		std::memset(g_Voxels, 0, sizeof(g_Voxels));

		int heightMap[VOX_SX][VOX_SY];

		for (int x = 0; x < VOX_SX; x++)
		{
			for (int y = 0; y < VOX_SY; y++)
			{
				// 2-octave smooth rolling hills
				float n1 = ValueNoise2D(static_cast<float>(x) * 0.085f, static_cast<float>(y) * 0.085f, seed);
				float n2 = ValueNoise2D(static_cast<float>(x) * 0.19f,  static_cast<float>(y) * 0.19f,  seed + 1337u);
				float hVal = n1 * 0.72f + n2 * 0.28f;

				// Keep center spawn plaza slightly flatter
				float dx = static_cast<float>(x - VOX_SX / 2);
				float dy = static_cast<float>(y - VOX_SY / 2);
				float distCenter = std::sqrt(dx * dx + dy * dy);
				if (distCenter < 6.0f)
				{
					hVal = 0.45f;
				}

				int surfZ = 3 + static_cast<int>(std::round(hVal * 7.0f));
				if (surfZ < 3) surfZ = 3;
				if (surfZ > 11) surfZ = 11;
				heightMap[x][y] = surfZ;

				for (int z = 0; z <= surfZ; z++)
				{
					if (z == 0)
					{
						SetVox(x, y, z, VOX_BEDROCK);
					}
					else if (z == surfZ)
					{
						SetVox(x, y, z, VOX_GRASS);
					}
					else if (z >= surfZ - 1)
					{
						SetVox(x, y, z, VOX_DIRT);
					}
					else
					{
						// Underground stone + ore distribution
						float r = Hash3D(x, y, z, seed + 9001u);
						if (z <= 2 && r < 0.035f)
							SetVox(x, y, z, VOX_DIAMOND_ORE);
						else if (z <= 4 && r < 0.075f)
							SetVox(x, y, z, VOX_GOLD_ORE);
						else if (z <= 6 && r < 0.14f)
							SetVox(x, y, z, VOX_IRON_ORE);
						else if (r < 0.22f)
							SetVox(x, y, z, VOX_COAL_ORE);
						else
							SetVox(x, y, z, VOX_STONE);
					}
				}
			}
		}

		// Scatter oak trees outside the spawn clearing
		for (int x = 4; x < VOX_SX - 4; x += 3)
		{
			for (int y = 4; y < VOX_SY - 4; y += 3)
			{
				float dx = static_cast<float>(x - VOX_SX / 2);
				float dy = static_cast<float>(y - VOX_SY / 2);
				if (dx * dx + dy * dy < 49.0f)
					continue;

				if (Hash2D(x, y, seed + 4242u) > 0.14f)
					continue;

				int baseZ = heightMap[x][y];
				int trunkH = 3 + (static_cast<int>(Hash2D(x, y, seed + 777u) * 2.0f));
				if (baseZ + trunkH + 2 >= VOX_SZ)
					continue;

				for (int t = 1; t <= trunkH; t++)
					SetVox(x, y, baseZ + t, VOX_WOOD);

				int topZ = baseZ + trunkH;
				for (int ox = -1; ox <= 1; ox++)
				{
					for (int oy = -1; oy <= 1; oy++)
					{
						for (int oz = 0; oz <= 1; oz++)
						{
							if (ox == 0 && oy == 0 && oz == 0)
								continue;
							if (GetVox(x + ox, y + oy, topZ + oz) == VOX_AIR)
								SetVox(x + ox, y + oy, topZ + oz, VOX_LEAVES);
						}
					}
				}
				if (GetVox(x, y, topZ + 2) == VOX_AIR)
					SetVox(x, y, topZ + 2, VOX_LEAVES);
			}
		}

		g_bVoxelReady = true;
	}
}

void VoxelEngine_Reset()
{
	std::memset(g_Voxels, 0, sizeof(g_Voxels));
	g_bVoxelReady = false;
	std::memset(g_AirGrid, 0, sizeof(g_AirGrid));
	g_bAirReady = false;
}

static cell_t Native_Voxel_Generate(IPluginContext *pContext, const cell_t *params)
{
	uint32_t seed = static_cast<uint32_t>(params[1]);
	cell_t *originArr = nullptr;
	pContext->LocalToPhysAddr(params[2], &originArr);
	if (originArr)
	{
		g_fOrigin[0] = sp_ctof(originArr[0]);
		g_fOrigin[1] = sp_ctof(originArr[1]);
		g_fOrigin[2] = sp_ctof(originArr[2]);
	}
	float blockSize = sp_ctof(params[3]);
	g_fBlockSize = (blockSize > 8.0f) ? blockSize : 64.0f;

	GenerateWorldInternal(seed);
	return 1;
}

static cell_t Native_Voxel_Clear(IPluginContext *pContext, const cell_t *params)
{
	VoxelEngine_Reset();
	return 1;
}

static cell_t Native_Voxel_IsReady(IPluginContext *pContext, const cell_t *params)
{
	return g_bVoxelReady ? 1 : 0;
}

static cell_t Native_Voxel_GetDims(IPluginContext *pContext, const cell_t *params)
{
	cell_t *px = nullptr, *py = nullptr, *pz = nullptr;
	pContext->LocalToPhysAddr(params[1], &px);
	pContext->LocalToPhysAddr(params[2], &py);
	pContext->LocalToPhysAddr(params[3], &pz);
	if (px) *px = VOX_SX;
	if (py) *py = VOX_SY;
	if (pz) *pz = VOX_SZ;
	return 1;
}

static cell_t Native_Voxel_GetBlock(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;
	return static_cast<cell_t>(GetVox(params[1], params[2], params[3]));
}

static cell_t Native_Voxel_SetBlock(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;
	int x = params[1], y = params[2], z = params[3];
	int type = params[4];
	if (!InBounds(x, y, z) || type < 0 || type > 255)
		return 0;
	uint8_t prev = GetVox(x, y, z);
	if (prev == static_cast<uint8_t>(type))
		return 0;
	SetVox(x, y, z, static_cast<uint8_t>(type));
	return 1;
}

static cell_t Native_Voxel_IsExposed(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;
	return IsExposedInternal(params[1], params[2], params[3]) ? 1 : 0;
}

static cell_t Native_Voxel_GetSurfaceZ(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;
	int x = params[1], y = params[2];
	if (x < 0 || x >= VOX_SX || y < 0 || y >= VOX_SY)
		return 0;
	for (int z = VOX_SZ - 1; z >= 0; z--)
	{
		if (GetVox(x, y, z) != VOX_AIR)
			return z;
	}
	return 0;
}

// 3D DDA Voxel Raycast
static cell_t Native_Voxel_Raycast(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;

	cell_t *posArr = nullptr, *dirArr = nullptr, *hitArr = nullptr, *placeArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &posArr);
	pContext->LocalToPhysAddr(params[2], &dirArr);
	float maxDist = sp_ctof(params[3]);
	pContext->LocalToPhysAddr(params[4], &hitArr);
	pContext->LocalToPhysAddr(params[5], &placeArr);
	if (!posArr || !dirArr || !hitArr || !placeArr)
		return 0;

	float ox = (sp_ctof(posArr[0]) - g_fOrigin[0]) / g_fBlockSize;
	float oy = (sp_ctof(posArr[1]) - g_fOrigin[1]) / g_fBlockSize;
	float oz = (sp_ctof(posArr[2]) - g_fOrigin[2]) / g_fBlockSize;

	float dx = sp_ctof(dirArr[0]);
	float dy = sp_ctof(dirArr[1]);
	float dz = sp_ctof(dirArr[2]);
	float dLen = std::sqrt(dx * dx + dy * dy + dz * dz);
	if (dLen < 0.0001f)
		return 0;
	dx /= dLen; dy /= dLen; dz /= dLen;

	float maxVoxDist = maxDist / g_fBlockSize;
	float step = 0.08f;

	int prevX = static_cast<int>(std::floor(ox));
	int prevY = static_cast<int>(std::floor(oy));
	int prevZ = static_cast<int>(std::floor(oz));

	for (float t = step; t <= maxVoxDist; t += step)
	{
		int vx = static_cast<int>(std::floor(ox + dx * t));
		int vy = static_cast<int>(std::floor(oy + dy * t));
		int vz = static_cast<int>(std::floor(oz + dz * t));

		if (vx == prevX && vy == prevY && vz == prevZ)
			continue;

		if (InBounds(vx, vy, vz) && GetVox(vx, vy, vz) != VOX_AIR)
		{
			hitArr[0] = vx;
			hitArr[1] = vy;
			hitArr[2] = vz;
			placeArr[0] = prevX;
			placeArr[1] = prevY;
			placeArr[2] = prevZ;
			return 1;
		}

		prevX = vx;
		prevY = vy;
		prevZ = vz;
	}

	return 0;
}

static cell_t Native_Voxel_Explode(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;

	int cx = params[1], cy = params[2], cz = params[3], rad = params[4];
	if (rad < 1) rad = 1;
	if (rad > 8) rad = 8;

	int radSq = rad * rad;
	int destroyed = 0;

	for (int x = cx - rad; x <= cx + rad; x++)
	{
		for (int y = cy - rad; y <= cy + rad; y++)
		{
			for (int z = cz - rad; z <= cz + rad; z++)
			{
				if (!InBounds(x, y, z) || z == 0)
					continue;
				int dx = x - cx, dy = y - cy, dz = z - cz;
				if (dx * dx + dy * dy + dz * dz > radSq)
					continue;
				uint8_t cur = GetVox(x, y, z);
				if (cur != VOX_AIR && cur != VOX_BEDROCK)
				{
					SetVox(x, y, z, VOX_AIR);
					destroyed++;
				}
			}
		}
	}
	return destroyed;
}

struct VisBlock
{
	int distSq;
	uint32_t packed;
};

static cell_t Native_Voxel_GetVisibleBlocks(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bVoxelReady)
		return 0;

	int cx = params[1], cy = params[2], radius = params[3];
	cell_t *outArr = nullptr;
	pContext->LocalToPhysAddr(params[4], &outArr);
	int maxOut = params[5];
	if (!outArr || maxOut <= 0)
		return 0;

	if (radius < 1) radius = 1;
	if (radius > 32) radius = 32;

	int x0 = std::max(0, cx - radius);
	int x1 = std::min(VOX_SX - 1, cx + radius);
	int y0 = std::max(0, cy - radius);
	int y1 = std::min(VOX_SY - 1, cy + radius);
	int radSq = radius * radius;

	std::vector<VisBlock> list;
	list.reserve(1024);

	for (int x = x0; x <= x1; x++)
	{
		int dx = x - cx;
		for (int y = y0; y <= y1; y++)
		{
			int dy = y - cy;
			int d2 = dx * dx + dy * dy;
			if (d2 > radSq)
				continue;

			for (int z = 0; z < VOX_SZ; z++)
			{
				if (!IsExposedInternal(x, y, z))
					continue;
				uint8_t type = GetVox(x, y, z);
				uint32_t packed = static_cast<uint32_t>(x & 0xFF)
				                | (static_cast<uint32_t>(y & 0xFF) << 8)
				                | (static_cast<uint32_t>(z & 0xFF) << 16)
				                | (static_cast<uint32_t>(type & 0xFF) << 24);
				list.push_back({ d2, packed });
			}
		}
	}

	if (static_cast<int>(list.size()) > maxOut)
	{
		std::nth_element(list.begin(), list.begin() + maxOut, list.end(),
			[](const VisBlock &a, const VisBlock &b) { return a.distSq < b.distSq; });
		list.resize(static_cast<size_t>(maxOut));
	}

	int count = static_cast<int>(list.size());
	for (int i = 0; i < count; i++)
	{
		outArr[i] = static_cast<cell_t>(list[i].packed);
	}
	return count;
}

// =========================================================================
// 3D Airspace Grid Natives (ForgeAir_*)
// =========================================================================

static cell_t Native_Air_Init(IPluginContext *pContext, const cell_t *params)
{
	cell_t *minArr = nullptr, *maxArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &minArr);
	pContext->LocalToPhysAddr(params[2], &maxArr);
	if (!minArr || !maxArr)
		return 0;

	for (int i = 0; i < 3; i++)
	{
		g_fAirMin[i] = sp_ctof(minArr[i]);
		g_fAirMax[i] = sp_ctof(maxArr[i]);
		if (g_fAirMax[i] <= g_fAirMin[i] + 64.0f)
			g_fAirMax[i] = g_fAirMin[i] + 1024.0f;
	}

	g_fAirCell[0] = (g_fAirMax[0] - g_fAirMin[0]) / static_cast<float>(AIR_SX);
	g_fAirCell[1] = (g_fAirMax[1] - g_fAirMin[1]) / static_cast<float>(AIR_SY);
	g_fAirCell[2] = (g_fAirMax[2] - g_fAirMin[2]) / static_cast<float>(AIR_SZ);

	std::memset(g_AirGrid, 0, sizeof(g_AirGrid));
	g_bAirReady = true;
	return 1;
}

static cell_t Native_Air_IsReady(IPluginContext *pContext, const cell_t *params)
{
	return g_bAirReady ? 1 : 0;
}

static cell_t Native_Air_GetDims(IPluginContext *pContext, const cell_t *params)
{
	cell_t *px = nullptr, *py = nullptr, *pz = nullptr;
	pContext->LocalToPhysAddr(params[1], &px);
	pContext->LocalToPhysAddr(params[2], &py);
	pContext->LocalToPhysAddr(params[3], &pz);
	if (px) *px = AIR_SX;
	if (py) *py = AIR_SY;
	if (pz) *pz = AIR_SZ;
	return 1;
}

static cell_t Native_Air_SetCell(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 0;
	int x = params[1], y = params[2], z = params[3], state = params[4];
	if (!AirInBounds(x, y, z))
		return 0;
	g_AirGrid[AirIdx(x, y, z)] = (state != 0) ? 1 : 0;
	return 1;
}

static cell_t Native_Air_CellToWorld(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 0;
	int x = params[1], y = params[2], z = params[3];
	cell_t *outArr = nullptr;
	pContext->LocalToPhysAddr(params[4], &outArr);
	if (!outArr || !AirInBounds(x, y, z))
		return 0;

	float pos[3];
	AirCellToWorldCenter(x, y, z, pos);
	outArr[0] = sp_ftoc(pos[0]);
	outArr[1] = sp_ftoc(pos[1]);
	outArr[2] = sp_ftoc(pos[2]);
	return 1;
}

static cell_t Native_Air_IsOpen(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 1;
	cell_t *posArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &posArr);
	if (!posArr)
		return 1;

	float pos[3] = { sp_ctof(posArr[0]), sp_ctof(posArr[1]), sp_ctof(posArr[2]) };
	int cx, cy, cz;
	AirWorldToCell(pos, cx, cy, cz);
	return (g_AirGrid[AirIdx(cx, cy, cz)] == 0) ? 1 : 0;
}

static cell_t Native_Air_HasSkyCover(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 0;
	cell_t *posArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &posArr);
	if (!posArr)
		return 0;

	float pos[3] = { sp_ctof(posArr[0]), sp_ctof(posArr[1]), sp_ctof(posArr[2]) };
	int cx, cy, cz;
	AirWorldToCell(pos, cx, cy, cz);

	for (int z = cz + 1; z < AIR_SZ; z++)
	{
		if (g_AirGrid[AirIdx(cx, cy, z)] != 0)
			return 1;
	}
	return 0;
}

static cell_t Native_Air_FindNextWaypoint3D(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 0;
	cell_t *sArr = nullptr, *gArr = nullptr, *oArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &sArr);
	pContext->LocalToPhysAddr(params[2], &gArr);
	pContext->LocalToPhysAddr(params[3], &oArr);
	if (!sArr || !gArr || !oArr)
		return 0;

	float sPos[3] = { sp_ctof(sArr[0]), sp_ctof(sArr[1]), sp_ctof(sArr[2]) };
	float gPos[3] = { sp_ctof(gArr[0]), sp_ctof(gArr[1]), sp_ctof(gArr[2]) };

	int sx, sy, sz, gx, gy, gz;
	AirWorldToCell(sPos, sx, sy, sz);
	AirWorldToCell(gPos, gx, gy, gz);

	float wp[3];
	if (!AirFindPath3D(sx, sy, sz, gx, gy, gz, wp))
		return 0;

	oArr[0] = sp_ftoc(wp[0]);
	oArr[1] = sp_ftoc(wp[1]);
	oArr[2] = sp_ftoc(wp[2]);
	return 1;
}

static cell_t Native_Air_FindHiddenSpawn(IPluginContext *pContext, const cell_t *params)
{
	if (!g_bAirReady)
		return 0;
	cell_t *tArr = nullptr, *oArr = nullptr;
	pContext->LocalToPhysAddr(params[1], &tArr);
	float minDist = sp_ctof(params[2]);
	float maxDist = sp_ctof(params[3]);
	float minZ    = sp_ctof(params[4]);
	float maxZ    = sp_ctof(params[5]);
	pContext->LocalToPhysAddr(params[6], &oArr);
	if (!tArr || !oArr)
		return 0;

	float tPos[3] = { sp_ctof(tArr[0]), sp_ctof(tArr[1]), sp_ctof(tArr[2]) };
	int tx, ty, tz;
	AirWorldToCell(tPos, tx, ty, tz);

	float minDistSq = minDist * minDist;
	float maxDistSq = maxDist * maxDist;

	float hiddenBest[3] = { 0.0f, 0.0f, 0.0f };
	bool foundHidden = false;
	float hiddenBestScore = 1e30f;

	float openFallback[3] = { 0.0f, 0.0f, 0.0f };
	bool foundFallback = false;
	float fallbackScore = 1e30f;

	float idealDist = (minDist + maxDist) * 0.5f;

	for (int x = 1; x < AIR_SX - 1; x++)
	{
		for (int y = 1; y < AIR_SY - 1; y++)
		{
			for (int z = 1; z < AIR_SZ - 1; z++)
			{
				if (g_AirGrid[AirIdx(x, y, z)] != 0)
					continue;

				float cPos[3];
				AirCellToWorldCenter(x, y, z, cPos);
				if (cPos[2] < minZ || cPos[2] > maxZ)
					continue;

				float dx = cPos[0] - tPos[0];
				float dy = cPos[1] - tPos[1];
				float d2 = dx * dx + dy * dy;
				if (d2 < minDistSq || d2 > maxDistSq)
					continue;

				float dist = std::sqrt(d2);
				float score = std::fabs(dist - idealDist);

				if (AirIsLineBlocked(x, y, z, tx, ty, tz))
				{
					if (score < hiddenBestScore)
					{
						hiddenBestScore = score;
						hiddenBest[0] = cPos[0];
						hiddenBest[1] = cPos[1];
						hiddenBest[2] = cPos[2];
						foundHidden = true;
					}
				}
				else if (!foundHidden && score < fallbackScore)
				{
					fallbackScore = score;
					openFallback[0] = cPos[0];
					openFallback[1] = cPos[1];
					openFallback[2] = cPos[2];
					foundFallback = true;
				}
			}
		}
	}

	if (foundHidden)
	{
		oArr[0] = sp_ftoc(hiddenBest[0]);
		oArr[1] = sp_ftoc(hiddenBest[1]);
		oArr[2] = sp_ftoc(hiddenBest[2]);
		return 1;
	}
	if (foundFallback)
	{
		oArr[0] = sp_ftoc(openFallback[0]);
		oArr[1] = sp_ftoc(openFallback[1]);
		oArr[2] = sp_ftoc(openFallback[2]);
		return 1;
	}
	return 0;
}

const sp_nativeinfo_t g_VoxelEngineNatives[] =
{
	{ "ForgeVoxel_Generate",         Native_Voxel_Generate },
	{ "ForgeVoxel_Clear",            Native_Voxel_Clear },
	{ "ForgeVoxel_IsReady",          Native_Voxel_IsReady },
	{ "ForgeVoxel_GetDims",          Native_Voxel_GetDims },
	{ "ForgeVoxel_GetBlock",         Native_Voxel_GetBlock },
	{ "ForgeVoxel_SetBlock",         Native_Voxel_SetBlock },
	{ "ForgeVoxel_IsExposed",        Native_Voxel_IsExposed },
	{ "ForgeVoxel_GetSurfaceZ",      Native_Voxel_GetSurfaceZ },
	{ "ForgeVoxel_Raycast",          Native_Voxel_Raycast },
	{ "ForgeVoxel_Explode",          Native_Voxel_Explode },
	{ "ForgeVoxel_GetVisibleBlocks", Native_Voxel_GetVisibleBlocks },
	{ "ForgeAir_Init",               Native_Air_Init },
	{ "ForgeAir_IsReady",            Native_Air_IsReady },
	{ "ForgeAir_GetDims",            Native_Air_GetDims },
	{ "ForgeAir_SetCell",            Native_Air_SetCell },
	{ "ForgeAir_CellToWorld",        Native_Air_CellToWorld },
	{ "ForgeAir_IsOpen",             Native_Air_IsOpen },
	{ "ForgeAir_HasSkyCover",        Native_Air_HasSkyCover },
	{ "ForgeAir_FindNextWaypoint3D", Native_Air_FindNextWaypoint3D },
	{ "ForgeAir_FindHiddenSpawn",    Native_Air_FindHiddenSpawn },
	{ nullptr, nullptr }
};
