#include "extension.h"
#include <edict.h>
#include <mathlib/vector.h>
#include <cstring>
#include <cmath>
#include <cstdint>

static constexpr int SPATIAL_MAX_ENTS = 2048;

static constexpr int SPATIAL_MASK_PLAYER = (1 << 0);
static constexpr int SPATIAL_MASK_PROP   = (1 << 1);
static constexpr int SPATIAL_MASK_PROJ   = (1 << 2);
static constexpr int SPATIAL_MASK_NPC    = (1 << 3);

struct SpatialEntry
{
	int entIndex;
	int mask;
	int dim;
	float x, y, z;
};

static SpatialEntry g_SpatialCache[SPATIAL_MAX_ENTS];
static int g_iSpatialCount = 0;
static uint32_t g_u32FrameCounter = 1;
static uint32_t g_u32LastCacheFrame = 0;

void SpatialBridge_OnGameFrame()
{
	g_u32FrameCounter++;
}

void SpatialBridge_Reset()
{
	g_iSpatialCount = 0;
	g_u32LastCacheFrame = 0;
}

static inline int ClassifyEdict(int idx, int maxClients, const char *cls)
{
	if (idx <= maxClients)
		return SPATIAL_MASK_PLAYER;
	if (!cls || cls[0] == '\0')
		return 0;

	if (std::strncmp(cls, "prop_physics", 12) == 0 || std::strncmp(cls, "prop_dynamic", 12) == 0)
		return SPATIAL_MASK_PROP;
	if (std::strncmp(cls, "tf_projectile_", 14) == 0)
		return SPATIAL_MASK_PROJ;
	if (std::strncmp(cls, "obj_", 4) == 0
		|| std::strcmp(cls, "headless_hatman") == 0
		|| std::strcmp(cls, "eyeball_boss") == 0
		|| std::strcmp(cls, "merasmus") == 0
		|| std::strcmp(cls, "tf_zombie") == 0
		|| std::strcmp(cls, "tank_boss") == 0)
		return SPATIAL_MASK_NPC;

	return 0;
}

static void EnsureSpatialCacheFresh()
{
	if (g_u32LastCacheFrame == g_u32FrameCounter)
		return;

	g_u32LastCacheFrame = g_u32FrameCounter;
	g_iSpatialCount = 0;

	if (!g_pEngine)
		return;

	int maxClients = playerhelpers->GetMaxClients();
	for (int e = 1; e < SPATIAL_MAX_ENTS; e++)
	{
		edict_t *pEdict = gamehelpers->EdictOfIndex(e);
		if (!pEdict || pEdict->IsFree())
			continue;

		if (e <= maxClients)
		{
			IGamePlayer *pPlayer = playerhelpers->GetGamePlayer(e);
			if (!pPlayer || !pPlayer->IsInGame())
				continue;
		}

		int mask = ClassifyEdict(e, maxClients, pEdict->GetClassName());
		if (mask == 0)
			continue;

		ICollideable *pCol = pEdict->GetCollideable();
		if (!pCol)
			continue;

		const Vector &pos = pCol->GetCollisionOrigin();
		SpatialEntry &entry = g_SpatialCache[g_iSpatialCount++];
		entry.entIndex = e;
		entry.mask = mask;
		entry.dim = DimTransmit_GetEntityDim(e);
		entry.x = pos.x;
		entry.y = pos.y;
		entry.z = pos.z;
	}
}

// native int ForgeSpatial_FindInSphere(const float origin[3], float radius, int mask, int[] outEnts, int maxOut, int dimFilter = 0);
static cell_t Native_SpatialFindInSphere(IPluginContext *pContext, const cell_t *params)
{
	cell_t *inOrigin = nullptr;
	cell_t *outEnts = nullptr;
	pContext->LocalToPhysAddr(params[1], &inOrigin);
	pContext->LocalToPhysAddr(params[4], &outEnts);
	if (!inOrigin || !outEnts)
		return 0;

	float ox = sp_ctof(inOrigin[0]);
	float oy = sp_ctof(inOrigin[1]);
	float oz = sp_ctof(inOrigin[2]);
	float radius = sp_ctof(params[2]);
	int mask = params[3];
	int maxOut = params[5];
	int dimFilter = params[6];

	if (radius <= 0.0f || maxOut <= 0 || mask == 0)
		return 0;

	EnsureSpatialCacheFresh();

	float radiusSq = radius * radius;
	int found = 0;

	for (int i = 0; i < g_iSpatialCount && found < maxOut; i++)
	{
		const SpatialEntry &e = g_SpatialCache[i];
		if ((e.mask & mask) == 0)
			continue;
		if (dimFilter > 0 && e.dim > 0 && e.dim != dimFilter)
			continue;

		float dx = e.x - ox;
		float dy = e.y - oy;
		float dz = e.z - oz;
		if ((dx * dx + dy * dy + dz * dz) <= radiusSq)
		{
			outEnts[found++] = e.entIndex;
		}
	}

	return found;
}

// native int ForgeSpatial_ApplyRadialImpulse(const float origin[3], float radius, float force, float upBias, bool pullInward, int dimFilter = 0);
static cell_t Native_SpatialApplyRadialImpulse(IPluginContext *pContext, const cell_t *params)
{
	cell_t *inOrigin = nullptr;
	pContext->LocalToPhysAddr(params[1], &inOrigin);
	if (!inOrigin)
		return 0;

	float ox = sp_ctof(inOrigin[0]);
	float oy = sp_ctof(inOrigin[1]);
	float oz = sp_ctof(inOrigin[2]);
	float radius = sp_ctof(params[2]);
	float force = sp_ctof(params[3]);
	float upBias = sp_ctof(params[4]);
	bool pullInward = (params[5] != 0);
	int dimFilter = params[6];

	if (radius <= 1.0f || force == 0.0f)
		return 0;

	// Clamp peak force so Havok VPhysics can never blow up from absurd plugin inputs
	if (force > 250000.0f) force = 250000.0f;
	if (force < -250000.0f) force = -250000.0f;

	EnsureSpatialCacheFresh();

	float radiusSq = radius * radius;
	int affected = 0;

	for (int i = 0; i < g_iSpatialCount; i++)
	{
		const SpatialEntry &e = g_SpatialCache[i];
		if ((e.mask & SPATIAL_MASK_PROP) == 0)
			continue;
		if (dimFilter > 0 && e.dim > 0 && e.dim != dimFilter)
			continue;

		float dx = e.x - ox;
		float dy = e.y - oy;
		float dz = e.z - oz;
		float distSq = dx * dx + dy * dy + dz * dz;
		if (distSq > radiusSq || distSq < 1.0f)
			continue;

		IPhysicsObject *pObj = VPhysicsBridge_ResolvePhysObject(e.entIndex);
		if (!pObj || !pObj->IsMoveable())
			continue;

		float dist = std::sqrt(distSq);
		float falloff = 1.0f - (dist / radius);
		if (falloff < 0.15f)
			falloff = 0.15f;

		float invDist = 1.0f / dist;
		float nx = dx * invDist;
		float ny = dy * invDist;
		float nz = dz * invDist;

		if (pullInward)
		{
			nx = -nx;
			ny = -ny;
			nz = -nz;
		}

		float mass = pObj->GetMass();
		if (mass < 1.0f) mass = 1.0f;
		if (mass > 1500.0f) mass = 1500.0f;

		// Scale impulse smoothly by mass & falloff, capped so props fly dramatically without clipping through the world
		float mag = force * falloff * (mass / 45.0f);
		if (mag > 450000.0f) mag = 450000.0f;

		Vector impulse(nx * mag, ny * mag, (nz + upBias) * mag);
		pObj->Wake();
		pObj->ApplyForceCenter(impulse);
		affected++;
	}

	return affected;
}

// native int ForgeSpatial_GetCachedCount();
static cell_t Native_SpatialGetCachedCount(IPluginContext *pContext, const cell_t *params)
{
	EnsureSpatialCacheFresh();
	return g_iSpatialCount;
}

const sp_nativeinfo_t g_SpatialBridgeNatives[] =
{
	{ "ForgeSpatial_FindInSphere",        Native_SpatialFindInSphere },
	{ "ForgeSpatial_ApplyRadialImpulse",  Native_SpatialApplyRadialImpulse },
	{ "ForgeSpatial_GetCachedCount",      Native_SpatialGetCachedCount },
	{ nullptr, nullptr }
};
