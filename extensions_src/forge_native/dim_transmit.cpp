#include "extension.h"
#include <edict.h>
#include <isaverestore.h>
#include <bitvec.h>
#include <mathlib/vector.h>

SH_DECL_HOOK3_void(IServerGameEnts, CheckTransmit, SH_NOATTRIB, 0, CCheckTransmitInfo *, const unsigned short *, int);

static constexpr int MAX_ENT_SLOTS = 2048;
static constexpr int MAX_CLIENT_SLOTS = 66;

static int g_iClientDim[MAX_CLIENT_SLOTS];
static int g_iClientPeekDim[MAX_CLIENT_SLOTS];
static float g_fClientRenderDistSq[MAX_CLIENT_SLOTS];

static int g_iEntDim[MAX_ENT_SLOTS];
static bool g_bEntCullable[MAX_ENT_SLOTS];

static bool g_bAnyActive = false;
static bool g_bHookInstalled = false;

static void RecalcAnyActive()
{
	g_bAnyActive = false;
	for (int i = 1; i < MAX_CLIENT_SLOTS; i++)
	{
		if (g_iClientDim[i] > 1 || g_iClientPeekDim[i] > 0 || g_fClientRenderDistSq[i] > 0.0f)
		{
			g_bAnyActive = true;
			return;
		}
	}
	for (int e = 1; e < MAX_ENT_SLOTS; e++)
	{
		if (g_iEntDim[e] > 0)
		{
			g_bAnyActive = true;
			return;
		}
	}
}

void DimTransmit_ResetAll()
{
	for (int i = 0; i < MAX_CLIENT_SLOTS; i++)
	{
		g_iClientDim[i] = 1;
		g_iClientPeekDim[i] = 0;
		g_fClientRenderDistSq[i] = 0.0f;
	}
	for (int e = 0; e < MAX_ENT_SLOTS; e++)
	{
		g_iEntDim[e] = 0;
		g_bEntCullable[e] = false;
	}
	g_bAnyActive = false;
}

static void Hook_CheckTransmit_Post(CCheckTransmitInfo *pInfo, const unsigned short *pEdictIndices, int nEdicts)
{
	if (!g_bAnyActive || !g_pEngine || !pInfo || !pInfo->m_pClientEnt || !pInfo->m_pTransmitEdict)
		return;

	int client = g_pEngine->IndexOfEdict(pInfo->m_pClientEnt);
	if (client <= 0 || client >= MAX_CLIENT_SLOTS)
		return;

	int viewDim = (g_iClientPeekDim[client] > 0) ? g_iClientPeekDim[client] : g_iClientDim[client];
	float cullSq = g_fClientRenderDistSq[client];

	Vector clientPos(0.0f, 0.0f, 0.0f);
	bool hasClientPos = false;
	if (cullSq > 0.0f)
	{
		ICollideable *pCol = pInfo->m_pClientEnt->GetCollideable();
		if (pCol)
		{
			clientPos = pCol->GetCollisionOrigin();
			hasClientPos = true;
		}
	}

	CBitVec<MAX_EDICTS> *pTransmit = pInfo->m_pTransmitEdict;

	for (int i = 0; i < nEdicts; i++)
	{
		unsigned short idx = pEdictIndices[i];
		if (idx == 0 || idx >= MAX_ENT_SLOTS || idx == (unsigned short)client)
			continue;

		if (!pTransmit->Get(idx))
			continue;

		// 1. Native C++ Dimension Isolation
		int eDim = g_iEntDim[idx];
		if (eDim > 0 && eDim != viewDim)
		{
			pTransmit->Clear(idx);
			continue;
		}

		// 2. Per-Client Render-Distance Prop Culler (!renderdist)
		if (hasClientPos && g_bEntCullable[idx])
		{
			edict_t *pEdict = g_pEngine->PEntityOfEntIndex(idx);
			if (pEdict && !pEdict->IsFree())
			{
				ICollideable *pEntCol = pEdict->GetCollideable();
				if (pEntCol)
				{
					const Vector &entPos = pEntCol->GetCollisionOrigin();
					if (entPos.DistToSqr(clientPos) > cullSq)
					{
						pTransmit->Clear(idx);
					}
				}
			}
		}
	}
}

void DimTransmit_OnMetamodLoad()
{
	if (!g_bHookInstalled && g_pGameEnts)
	{
		SH_ADD_HOOK(IServerGameEnts, CheckTransmit, g_pGameEnts, SH_STATIC(Hook_CheckTransmit_Post), true);
		g_bHookInstalled = true;
	}
}

void DimTransmit_OnMetamodUnload()
{
	if (g_bHookInstalled && g_pGameEnts)
	{
		SH_REMOVE_HOOK(IServerGameEnts, CheckTransmit, g_pGameEnts, SH_STATIC(Hook_CheckTransmit_Post), true);
		g_bHookInstalled = false;
	}
}

// =========================================================================
// SourcePawn Natives
// =========================================================================

static cell_t Native_SetClientDim(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	int dim = params[2];
	if (client <= 0 || client >= MAX_CLIENT_SLOTS)
		return 0;
	g_iClientDim[client] = (dim > 0) ? dim : 1;
	RecalcAnyActive();
	return 1;
}

static cell_t Native_SetClientPeekDim(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	int peekDim = params[2];
	if (client <= 0 || client >= MAX_CLIENT_SLOTS)
		return 0;
	g_iClientPeekDim[client] = (peekDim > 0) ? peekDim : 0;
	RecalcAnyActive();
	return 1;
}

static cell_t Native_SetEntityDim(IPluginContext *pContext, const cell_t *params)
{
	int ent = gamehelpers->ReferenceToIndex(params[1]);
	int dim = params[2];
	if (ent <= 0 || ent >= MAX_ENT_SLOTS)
		return 0;
	g_iEntDim[ent] = (dim > 0) ? dim : 0;
	if (dim > 0)
		g_bAnyActive = true;
	else
		RecalcAnyActive();
	return 1;
}

static cell_t Native_SetEntityCullable(IPluginContext *pContext, const cell_t *params)
{
	int ent = gamehelpers->ReferenceToIndex(params[1]);
	bool cullable = (params[2] != 0);
	if (ent <= 0 || ent >= MAX_ENT_SLOTS)
		return 0;
	g_bEntCullable[ent] = cullable;
	return 1;
}

static cell_t Native_SetClientRenderDist(IPluginContext *pContext, const cell_t *params)
{
	int client = params[1];
	float dist = sp_ctof(params[2]);
	if (client <= 0 || client >= MAX_CLIENT_SLOTS)
		return 0;
	g_fClientRenderDistSq[client] = (dist > 64.0f) ? (dist * dist) : 0.0f;
	RecalcAnyActive();
	return 1;
}

static cell_t Native_ResetAll(IPluginContext *pContext, const cell_t *params)
{
	DimTransmit_ResetAll();
	return 1;
}

const sp_nativeinfo_t g_DimTransmitNatives[] =
{
	{ "ForgeNative_SetClientDim",        Native_SetClientDim },
	{ "ForgeNative_SetClientPeekDim",    Native_SetClientPeekDim },
	{ "ForgeNative_SetEntityDim",        Native_SetEntityDim },
	{ "ForgeNative_SetEntityCullable",   Native_SetEntityCullable },
	{ "ForgeNative_SetClientRenderDist", Native_SetClientRenderDist },
	{ "ForgeNative_ResetTransmitState",  Native_ResetAll },
	{ nullptr, nullptr }
};
