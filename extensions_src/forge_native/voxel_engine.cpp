#include "extension.h"
#include <cstdint>
#include <cmath>
#include <cstring>
#include <vector>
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
	{ nullptr, nullptr }
};
