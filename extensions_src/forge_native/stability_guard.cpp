#include "extension.h"
#include <edict.h>
#include <mathlib/vector.h>
#include <chrono>
#include <cmath>
#include <cstring>
#include <cstdint>

static constexpr int GUARD_MAX_EDICTS = 2048;
static constexpr float MAX_SAFE_LINEAR_SPEED = 6500.0f;
static constexpr float MAX_SAFE_ANGULAR_SPEED = 2500.0f;
static constexpr float SPIKE_THRESHOLD_MS = 24.0f;
static constexpr int TICK_RING_SIZE = 66;

static std::chrono::steady_clock::time_point g_PrevTickTime;
static bool g_bHasPrevTick = false;
static float g_fTickRing[TICK_RING_SIZE];
static int g_iTickRingPos = 0;
static int g_iTickRingFilled = 0;
static uint32_t g_u32SpikeCount = 0;
static uint32_t g_u32HavokClamps = 0;
static uint32_t g_u32SanitizeTickMod = 0;
static bool g_bSanitizerEnabled = true;

void StabilityGuard_OnLoad()
{
	g_bHasPrevTick = false;
	g_iTickRingPos = 0;
	g_iTickRingFilled = 0;
	g_u32SpikeCount = 0;
	g_u32HavokClamps = 0;
	g_u32SanitizeTickMod = 0;
	g_bSanitizerEnabled = true;
	for (int i = 0; i < TICK_RING_SIZE; i++)
		g_fTickRing[i] = 15.0f;
}

static inline bool IsBadFloat(float v)
{
	return (std::isnan(v) || std::isinf(v));
}

static void RunHavokSanitizerPass()
{
	if (!g_pEngine)
		return;

	int maxClients = playerhelpers->GetMaxClients();
	float maxLinSq = MAX_SAFE_LINEAR_SPEED * MAX_SAFE_LINEAR_SPEED;
	float maxAngSq = MAX_SAFE_ANGULAR_SPEED * MAX_SAFE_ANGULAR_SPEED;

	for (int e = maxClients + 1; e < GUARD_MAX_EDICTS; e++)
	{
		edict_t *pEdict = gamehelpers->EdictOfIndex(e);
		if (!pEdict || pEdict->IsFree())
			continue;

		const char *cls = pEdict->GetClassName();
		if (!cls || std::strncmp(cls, "prop_physics", 12) != 0)
			continue;

		IPhysicsObject *pObj = VPhysicsBridge_ResolvePhysObject(e);
		if (!pObj || !pObj->IsMoveable() || pObj->IsAsleep())
			continue;

		Vector vel(0.0f, 0.0f, 0.0f);
		AngularImpulse ang(0.0f, 0.0f, 0.0f);
		pObj->GetVelocity(&vel, &ang);

		bool hasNan = IsBadFloat(vel.x) || IsBadFloat(vel.y) || IsBadFloat(vel.z)
			|| IsBadFloat(ang.x) || IsBadFloat(ang.y) || IsBadFloat(ang.z);

		if (hasNan)
		{
			Vector zeroV(0.0f, 0.0f, 0.0f);
			AngularImpulse zeroA(0.0f, 0.0f, 0.0f);
			pObj->SetVelocityInstantaneous(&zeroV, &zeroA);
			pObj->Sleep();
			g_u32HavokClamps++;
			continue;
		}

		float linSq = vel.x * vel.x + vel.y * vel.y + vel.z * vel.z;
		float angSq = ang.x * ang.x + ang.y * ang.y + ang.z * ang.z;

		if (linSq > maxLinSq || angSq > maxAngSq)
		{
			if (linSq > maxLinSq)
			{
				float scale = MAX_SAFE_LINEAR_SPEED / std::sqrt(linSq);
				vel.x *= scale;
				vel.y *= scale;
				vel.z *= scale;
			}
			if (angSq > maxAngSq)
			{
				float scale = MAX_SAFE_ANGULAR_SPEED / std::sqrt(angSq);
				ang.x *= scale;
				ang.y *= scale;
				ang.z *= scale;
			}
			pObj->SetVelocityInstantaneous(&vel, &ang);
			g_u32HavokClamps++;
		}
	}
}

void StabilityGuard_OnGameFrame(bool simulating)
{
	auto now = std::chrono::steady_clock::now();
	if (g_bHasPrevTick && simulating)
	{
		float dtMs = static_cast<float>(std::chrono::duration<double, std::milli>(now - g_PrevTickTime).count());
		if (dtMs > 0.1f && dtMs < 5000.0f)
		{
			g_fTickRing[g_iTickRingPos] = dtMs;
			g_iTickRingPos = (g_iTickRingPos + 1) % TICK_RING_SIZE;
			if (g_iTickRingFilled < TICK_RING_SIZE)
				g_iTickRingFilled++;
			if (dtMs > SPIKE_THRESHOLD_MS)
				g_u32SpikeCount++;
		}
	}
	g_PrevTickTime = now;
	g_bHasPrevTick = true;

	// Run lightweight Havok runaway/NaN velocity check at ~4 Hz (every 16 ticks)
	if (simulating && g_bSanitizerEnabled)
	{
		g_u32SanitizeTickMod++;
		if ((g_u32SanitizeTickMod & 15u) == 0u)
		{
			RunHavokSanitizerPass();
		}
	}
}

// native bool ForgeGuard_GetEdictStats(int &used, int &maxEdicts, int &headroom);
static cell_t Native_GuardGetEdictStats(IPluginContext *pContext, const cell_t *params)
{
	int used = g_pEngine ? g_pEngine->GetEntityCount() : 0;
	int headroom = GUARD_MAX_EDICTS - used;
	if (headroom < 0) headroom = 0;

	cell_t *pUsed = nullptr, *pMax = nullptr, *pHead = nullptr;
	pContext->LocalToPhysAddr(params[1], &pUsed);
	pContext->LocalToPhysAddr(params[2], &pMax);
	pContext->LocalToPhysAddr(params[3], &pHead);

	if (pUsed) *pUsed = used;
	if (pMax)  *pMax  = GUARD_MAX_EDICTS;
	if (pHead) *pHead = headroom;
	return 1;
}

// native bool ForgeGuard_IsEdictSafe(int reserveNeeded = 128);
static cell_t Native_GuardIsEdictSafe(IPluginContext *pContext, const cell_t *params)
{
	if (!g_pEngine)
		return 1;
	int reserve = params[1];
	if (reserve < 16) reserve = 16;
	int used = g_pEngine->GetEntityCount();
	return ((GUARD_MAX_EDICTS - used) >= reserve) ? 1 : 0;
}

// native bool ForgeGuard_GetTickStats(float &avgMs, float &maxMs, int &spikes, int &havokClamps);
static cell_t Native_GuardGetTickStats(IPluginContext *pContext, const cell_t *params)
{
	float sum = 0.0f;
	float peak = 0.0f;
	int n = (g_iTickRingFilled > 0) ? g_iTickRingFilled : 1;
	for (int i = 0; i < n; i++)
	{
		float v = g_fTickRing[i];
		sum += v;
		if (v > peak) peak = v;
	}

	cell_t *pAvg = nullptr, *pMax = nullptr, *pSpikes = nullptr, *pClamps = nullptr;
	pContext->LocalToPhysAddr(params[1], &pAvg);
	pContext->LocalToPhysAddr(params[2], &pMax);
	pContext->LocalToPhysAddr(params[3], &pSpikes);
	pContext->LocalToPhysAddr(params[4], &pClamps);

	if (pAvg)    *pAvg    = sp_ftoc(sum / static_cast<float>(n));
	if (pMax)    *pMax    = sp_ftoc(peak);
	if (pSpikes) *pSpikes = static_cast<cell_t>(g_u32SpikeCount);
	if (pClamps) *pClamps = static_cast<cell_t>(g_u32HavokClamps);
	return 1;
}

// native bool ForgeGuard_SetSanitizerEnabled(bool enabled);
static cell_t Native_GuardSetSanitizerEnabled(IPluginContext *pContext, const cell_t *params)
{
	g_bSanitizerEnabled = (params[1] != 0);
	return 1;
}

const sp_nativeinfo_t g_StabilityGuardNatives[] =
{
	{ "ForgeGuard_GetEdictStats",       Native_GuardGetEdictStats },
	{ "ForgeGuard_IsEdictSafe",         Native_GuardIsEdictSafe },
	{ "ForgeGuard_GetTickStats",        Native_GuardGetTickStats },
	{ "ForgeGuard_SetSanitizerEnabled", Native_GuardSetSanitizerEnabled },
	{ nullptr, nullptr }
};
