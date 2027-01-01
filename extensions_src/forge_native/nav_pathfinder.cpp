#include "extension.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <queue>
#include <string>
#include <unordered_map>
#include <vector>

struct NavAreaNode
{
	uint32_t id;
	float minX, maxX;
	float minY, maxY;
	float centerX, centerY, centerZ;
	std::vector<uint32_t> rawConns;
	std::vector<int> adj;
};

static std::vector<NavAreaNode> g_NavAreas;
static std::string g_LoadedMap;

struct BufReader
{
	const uint8_t *data;
	size_t size;
	size_t pos;

	bool CanRead(size_t n) const { return (pos + n) <= size; }

	template <typename T>
	bool Read(T &out)
	{
		if (!CanRead(sizeof(T)))
			return false;
		std::memcpy(&out, data + pos, sizeof(T));
		pos += sizeof(T);
		return true;
	}

	bool Skip(size_t n)
	{
		if (!CanRead(n))
			return false;
		pos += n;
		return true;
	}
};

void NavPathfinder_Reset()
{
	g_NavAreas.clear();
	g_LoadedMap.clear();
}

static bool ParseTF2NavFile(const char *fullPath, std::vector<NavAreaNode> &outAreas)
{
	FILE *fp = std::fopen(fullPath, "rb");
	if (!fp)
		return false;

	if (std::fseek(fp, 0, SEEK_END) != 0)
	{
		std::fclose(fp);
		return false;
	}
	long fsize = std::ftell(fp);
	if (fsize < 24 || fsize > 64 * 1024 * 1024)
	{
		std::fclose(fp);
		return false;
	}
	std::rewind(fp);

	std::vector<uint8_t> raw(static_cast<size_t>(fsize));
	size_t nread = std::fread(raw.data(), 1, raw.size(), fp);
	std::fclose(fp);
	if (nread != raw.size())
		return false;

	BufReader r{ raw.data(), raw.size(), 0 };

	uint32_t magic = 0, version = 0, subVersion = 0, bspSize = 0;
	if (!r.Read(magic) || magic != 0xFEEDFACEu)
		return false;
	if (!r.Read(version) || version < 10 || version > 16)
		return false;
	if (version >= 10)
	{
		if (!r.Read(subVersion))
			return false;
	}
	if (!r.Read(bspSize))
		return false;

	if (version >= 14)
	{
		uint8_t analyzed = 0;
		if (!r.Read(analyzed))
			return false;
	}

	uint16_t placeCount = 0;
	if (!r.Read(placeCount))
		return false;
	for (uint16_t p = 0; p < placeCount; ++p)
	{
		uint16_t len = 0;
		if (!r.Read(len) || !r.Skip(len))
			return false;
	}

	if (version >= 12)
	{
		uint8_t hasUnnamed = 0;
		if (!r.Read(hasUnnamed))
			return false;
	}

	uint32_t areaCount = 0;
	if (!r.Read(areaCount) || areaCount == 0 || areaCount > 200000)
		return false;

	outAreas.clear();
	outAreas.reserve(areaCount);
	std::unordered_map<uint32_t, int> idToIdx;
	idToIdx.reserve(areaCount * 2);

	for (uint32_t i = 0; i < areaCount; ++i)
	{
		NavAreaNode node;
		uint32_t flags = 0;
		float nwX = 0, nwY = 0, nwZ = 0;
		float seX = 0, seY = 0, seZ = 0;
		float neZ = 0, swZ = 0;

		if (!r.Read(node.id)) return false;
		if (version >= 13)
		{
			if (!r.Read(flags)) return false;
		}
		else
		{
			uint16_t flags16 = 0;
			if (!r.Read(flags16)) return false;
		}

		if (!r.Read(nwX) || !r.Read(nwY) || !r.Read(nwZ)) return false;
		if (!r.Read(seX) || !r.Read(seY) || !r.Read(seZ)) return false;
		if (!r.Read(neZ) || !r.Read(swZ)) return false;

		node.minX = std::min(nwX, seX);
		node.maxX = std::max(nwX, seX);
		node.minY = std::min(nwY, seY);
		node.maxY = std::max(nwY, seY);
		node.centerX = 0.5f * (node.minX + node.maxX);
		node.centerY = 0.5f * (node.minY + node.maxY);
		node.centerZ = 0.25f * (nwZ + seZ + neZ + swZ);

		// 4 cardinal connection lists
		for (int dir = 0; dir < 4; ++dir)
		{
			uint32_t connCount = 0;
			if (!r.Read(connCount) || connCount > 4096) return false;
			for (uint32_t c = 0; c < connCount; ++c)
			{
				uint32_t targetId = 0;
				if (!r.Read(targetId)) return false;
				node.rawConns.push_back(targetId);
			}
		}

		// Hiding spots
		uint8_t hideCount = 0;
		if (!r.Read(hideCount) || !r.Skip(static_cast<size_t>(hideCount) * 17))
			return false;

		// Encounter paths
		uint32_t encCount = 0;
		if (!r.Read(encCount) || encCount > 65536) return false;
		for (uint32_t e = 0; e < encCount; ++e)
		{
			if (!r.Skip(10)) return false;
			uint8_t spotCount = 0;
			if (!r.Read(spotCount) || !r.Skip(static_cast<size_t>(spotCount) * 5))
				return false;
		}

		// Place ID
		uint16_t placeId = 0;
		if (!r.Read(placeId)) return false;

		// Ladders (2 directions)
		for (int ld = 0; ld < 2; ++ld)
		{
			uint32_t ladCount = 0;
			if (!r.Read(ladCount) || ladCount > 4096) return false;
			if (!r.Skip(static_cast<size_t>(ladCount) * 4)) return false;
		}

		// Earliest occupy time (2 floats) + light intensity (4 floats)
		if (version >= 11)
		{
			if (!r.Skip(8)) return false;
		}
		if (version >= 15)
		{
			if (!r.Skip(16)) return false;
		}

		// Visible areas + inherit visibility
		if (version >= 16)
		{
			uint32_t visCount = 0;
			if (!r.Read(visCount) || visCount > 200000) return false;
			if (!r.Skip(static_cast<size_t>(visCount) * 5)) return false;
			uint32_t inheritVis = 0;
			if (!r.Read(inheritVis)) return false;
		}

		// TF2 sub-version 2 attribute flags
		if (version >= 16 && subVersion >= 2)
		{
			uint32_t tfAttrs = 0;
			if (!r.Read(tfAttrs)) return false;
		}

		int idx = static_cast<int>(outAreas.size());
		idToIdx[node.id] = idx;
		outAreas.push_back(std::move(node));
	}

	// Resolve raw area IDs into dense adjacency indices
	for (auto &node : outAreas)
	{
		node.adj.reserve(node.rawConns.size());
		for (uint32_t cid : node.rawConns)
		{
			auto it = idToIdx.find(cid);
			if (it != idToIdx.end())
				node.adj.push_back(it->second);
		}
		node.rawConns.clear();
		node.rawConns.shrink_to_fit();
	}

	return !outAreas.empty();
}

static int FindNearestNavArea(float x, float y, float z)
{
	if (g_NavAreas.empty())
		return -1;

	int bestContained = -1;
	float bestContainedZ = std::numeric_limits<float>::max();

	int bestIdx = 0;
	float bestDistSq = std::numeric_limits<float>::max();

	for (int i = 0; i < static_cast<int>(g_NavAreas.size()); ++i)
	{
		const NavAreaNode &a = g_NavAreas[i];
		if (x >= a.minX && x <= a.maxX && y >= a.minY && y <= a.maxY)
		{
			float dz = std::fabs(z - a.centerZ);
			if (dz < bestContainedZ)
			{
				bestContainedZ = dz;
				bestContained = i;
			}
		}

		float cx = std::max(a.minX, std::min(x, a.maxX));
		float cy = std::max(a.minY, std::min(y, a.maxY));
		float dx = x - cx;
		float dy = y - cy;
		float dz = (z - a.centerZ) * 2.0f;
		float d2 = dx * dx + dy * dy + dz * dz;
		if (d2 < bestDistSq)
		{
			bestDistSq = d2;
			bestIdx = i;
		}
	}

	return (bestContained != -1 && bestContainedZ < 180.0f) ? bestContained : bestIdx;
}

static void ComputePortalPoint(const NavAreaNode &from, const NavAreaNode &to, float &outX, float &outY, float &outZ)
{
	float oxMin = std::max(from.minX, to.minX);
	float oxMax = std::min(from.maxX, to.maxX);
	float oyMin = std::max(from.minY, to.minY);
	float oyMax = std::min(from.maxY, to.maxY);

	if (oxMax >= oxMin - 16.0f && oyMax >= oyMin - 16.0f)
	{
		outX = 0.5f * (oxMin + oxMax);
		outY = 0.5f * (oyMin + oyMax);
	}
	else
	{
		outX = to.centerX;
		outY = to.centerY;
	}
	outZ = 0.5f * (from.centerZ + to.centerZ);
}

// native int ForgeNav_LoadMap(const char[] mapName);
static cell_t Native_NavLoadMap(IPluginContext *pContext, const cell_t *params)
{
	char *mapName = nullptr;
	pContext->LocalToString(params[1], &mapName);
	if (!mapName || mapName[0] == '\0')
		return 0;

	if (g_LoadedMap == mapName && !g_NavAreas.empty())
		return static_cast<cell_t>(g_NavAreas.size());

	g_NavAreas.clear();
	g_LoadedMap.clear();

	char navPath[PLATFORM_MAX_PATH];
	smutils->BuildPath(Path_Game, navPath, sizeof(navPath), "maps/%s.nav", mapName);

	std::vector<NavAreaNode> loaded;
	if (!ParseTF2NavFile(navPath, loaded))
		return 0;

	g_NavAreas = std::move(loaded);
	g_LoadedMap = mapName;
	smutils->LogMessage(myself, "[ForgeNav] Loaded %u nav areas from maps/%s.nav", static_cast<unsigned>(g_NavAreas.size()), mapName);
	return static_cast<cell_t>(g_NavAreas.size());
}

// native bool ForgeNav_IsLoaded();
static cell_t Native_NavIsLoaded(IPluginContext *pContext, const cell_t *params)
{
	return !g_NavAreas.empty() ? 1 : 0;
}

// native int ForgeNav_GetAreaCount();
static cell_t Native_NavGetAreaCount(IPluginContext *pContext, const cell_t *params)
{
	return static_cast<cell_t>(g_NavAreas.size());
}

// native bool ForgeNav_GetNextWaypoint(const float startPos[3], const float goalPos[3], float outWaypoint[3]);
static cell_t Native_NavGetNextWaypoint(IPluginContext *pContext, const cell_t *params)
{
	if (g_NavAreas.empty())
		return 0;

	cell_t *startAddr = nullptr, *goalAddr = nullptr, *outAddr = nullptr;
	pContext->LocalToPhysAddr(params[1], &startAddr);
	pContext->LocalToPhysAddr(params[2], &goalAddr);
	pContext->LocalToPhysAddr(params[3], &outAddr);
	if (!startAddr || !goalAddr || !outAddr)
		return 0;

	float sx = sp_ctof(startAddr[0]), sy = sp_ctof(startAddr[1]), sz = sp_ctof(startAddr[2]);
	float gx = sp_ctof(goalAddr[0]),  gy = sp_ctof(goalAddr[1]),  gz = sp_ctof(goalAddr[2]);

	int startIdx = FindNearestNavArea(sx, sy, sz);
	int goalIdx  = FindNearestNavArea(gx, gy, gz);
	if (startIdx < 0 || goalIdx < 0)
		return 0;

	if (startIdx == goalIdx)
	{
		outAddr[0] = sp_ftoc(gx);
		outAddr[1] = sp_ftoc(gy);
		outAddr[2] = sp_ftoc(gz);
		return 1;
	}

	// Fast A* over dense nav graph
	const int n = static_cast<int>(g_NavAreas.size());
	std::vector<float> gScore(n, std::numeric_limits<float>::max());
	std::vector<int> parent(n, -1);
	std::vector<uint8_t> closed(n, 0);

	using PQItem = std::pair<float, int>;
	std::priority_queue<PQItem, std::vector<PQItem>, std::greater<PQItem>> open;

	auto heuristic = [&](int idx) -> float {
		float dx = g_NavAreas[idx].centerX - g_NavAreas[goalIdx].centerX;
		float dy = g_NavAreas[idx].centerY - g_NavAreas[goalIdx].centerY;
		float dz = (g_NavAreas[idx].centerZ - g_NavAreas[goalIdx].centerZ) * 1.5f;
		return std::sqrt(dx * dx + dy * dy + dz * dz);
	};

	gScore[startIdx] = 0.0f;
	open.push({ heuristic(startIdx), startIdx });

	bool found = false;
	while (!open.empty())
	{
		int cur = open.top().second;
		open.pop();

		if (closed[cur])
			continue;
		closed[cur] = 1;

		if (cur == goalIdx)
		{
			found = true;
			break;
		}

		const NavAreaNode &curNode = g_NavAreas[cur];
		for (int nb : curNode.adj)
		{
			if (closed[nb])
				continue;
			const NavAreaNode &nbNode = g_NavAreas[nb];
			float dx = nbNode.centerX - curNode.centerX;
			float dy = nbNode.centerY - curNode.centerY;
			float dz = (nbNode.centerZ - curNode.centerZ) * 1.5f;
			float stepCost = std::sqrt(dx * dx + dy * dy + dz * dz);
			float tentG = gScore[cur] + stepCost;
			if (tentG < gScore[nb])
			{
				gScore[nb] = tentG;
				parent[nb] = cur;
				open.push({ tentG + heuristic(nb), nb });
			}
		}
	}

	if (!found)
		return 0;

	// Walk back to find the immediate next area after startIdx (and optionally the one after that)
	int nextIdx = goalIdx;
	int afterNext = -1;
	while (parent[nextIdx] != -1 && parent[nextIdx] != startIdx)
	{
		afterNext = nextIdx;
		nextIdx = parent[nextIdx];
	}

	float wx = 0.0f, wy = 0.0f, wz = 0.0f;
	ComputePortalPoint(g_NavAreas[startIdx], g_NavAreas[nextIdx], wx, wy, wz);

	// If already close to the portal edge, aim smoothly into the next area's center or following portal
	float dx = wx - sx;
	float dy = wy - sy;
	if ((dx * dx + dy * dy) < (96.0f * 96.0f))
	{
		if (afterNext != -1)
			ComputePortalPoint(g_NavAreas[nextIdx], g_NavAreas[afterNext], wx, wy, wz);
		else
		{
			wx = g_NavAreas[nextIdx].centerX;
			wy = g_NavAreas[nextIdx].centerY;
			wz = g_NavAreas[nextIdx].centerZ;
		}
	}

	outAddr[0] = sp_ftoc(wx);
	outAddr[1] = sp_ftoc(wy);
	outAddr[2] = sp_ftoc(wz);
	return 1;
}

// native bool ForgeNav_GetRandomPoint(float outPos[3]);
static cell_t Native_NavGetRandomPoint(IPluginContext *pContext, const cell_t *params)
{
	if (g_NavAreas.empty())
		return 0;

	cell_t *outAddr = nullptr;
	pContext->LocalToPhysAddr(params[1], &outAddr);
	if (!outAddr)
		return 0;

	static uint32_t s_rng = 0x1337BEEFu;
	s_rng = s_rng * 1664525u + 1013904223u;
	const NavAreaNode &a = g_NavAreas[s_rng % g_NavAreas.size()];

	outAddr[0] = sp_ftoc(a.centerX);
	outAddr[1] = sp_ftoc(a.centerY);
	outAddr[2] = sp_ftoc(a.centerZ + 24.0f);
	return 1;
}

const sp_nativeinfo_t g_NavPathfinderNatives[] =
{
	{ "ForgeNav_LoadMap",         Native_NavLoadMap },
	{ "ForgeNav_IsLoaded",        Native_NavIsLoaded },
	{ "ForgeNav_GetAreaCount",    Native_NavGetAreaCount },
	{ "ForgeNav_GetNextWaypoint", Native_NavGetNextWaypoint },
	{ "ForgeNav_GetRandomPoint",  Native_NavGetRandomPoint },
	{ nullptr, nullptr }
};
