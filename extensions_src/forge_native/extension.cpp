#include "extension.h"

ForgeNative g_ForgeNative;
SMEXT_LINK(&g_ForgeNative);

IVEngineServer *g_pEngine = nullptr;
IServerGameEnts *g_pGameEnts = nullptr;
IPhysics *g_pPhysics = nullptr;
IPhysicsSurfaceProps *g_pPhysProps = nullptr;

static cell_t Native_GetVersion(IPluginContext *pContext, const cell_t *params)
{
	pContext->StringToLocal(params[1], params[2], SMEXT_CONF_VERSION);
	return 1;
}

static const sp_nativeinfo_t g_CoreNatives[] =
{
	{ "ForgeNative_GetVersion", Native_GetVersion },
	{ nullptr, nullptr }
};

bool ForgeNative::SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlen, bool late)
{
	GET_V_IFACE_CURRENT(GetEngineFactory, g_pEngine, IVEngineServer, INTERFACEVERSION_VENGINESERVER);
	GET_V_IFACE_CURRENT(GetServerFactory, g_pGameEnts, IServerGameEnts, INTERFACEVERSION_SERVERGAMEENTS);
	GET_V_IFACE_ANY(GetPhysicsFactory, g_pPhysics, IPhysics, VPHYSICS_INTERFACE_VERSION);
	GET_V_IFACE_ANY(GetPhysicsFactory, g_pPhysProps, IPhysicsSurfaceProps, VPHYSICS_SURFACEPROPS_INTERFACE_VERSION);

	DimTransmit_OnMetamodLoad();
	return true;
}

bool ForgeNative::SDK_OnMetamodUnload(char *error, size_t maxlen)
{
	DimTransmit_OnMetamodUnload();
	return true;
}

static void ForgeNative_OnGameFrame(bool simulating)
{
	SpatialBridge_OnGameFrame();
	HavokJoints_OnGameFrame(simulating);
	StabilityGuard_OnGameFrame(simulating);
	VoiceDSP_OnGameFrame(simulating);
}

bool ForgeNative::SDK_OnLoad(char *error, size_t maxlength, bool late)
{
	sharesys->AddNatives(myself, g_CoreNatives);
	sharesys->AddNatives(myself, g_DimTransmitNatives);
	sharesys->AddNatives(myself, g_VPhysicsNatives);
	sharesys->AddNatives(myself, g_VoiceDSPNatives);
	sharesys->AddNatives(myself, g_SpatialBridgeNatives);
	sharesys->AddNatives(myself, g_AsyncBridgeNatives);
	sharesys->AddNatives(myself, g_StabilityGuardNatives);
	sharesys->AddNatives(myself, g_HavokJointsNatives);
	sharesys->AddNatives(myself, g_NavPathfinderNatives);
	sharesys->AddNatives(myself, g_VoxelEngineNatives);
	sharesys->RegisterLibrary(myself, "forge_native");

	DimTransmit_ResetAll();
	VPhysicsBridge_ResetCache();
	SpatialBridge_Reset();
	HavokJoints_OnLoad();
	StabilityGuard_OnLoad();
	AsyncBridge_OnLoad();
	VoiceDSP_OnLoad();
	smutils->AddGameFrameHook(ForgeNative_OnGameFrame);
	return true;
}

void ForgeNative::SDK_OnAllLoaded()
{
}

void ForgeNative::SDK_OnUnload()
{
	smutils->RemoveGameFrameHook(ForgeNative_OnGameFrame);
	VoiceDSP_OnUnload();
	AsyncBridge_OnUnload();
	HavokJoints_OnUnload();
	NavPathfinder_Reset();
	VoxelEngine_Reset();
	SpatialBridge_Reset();
	DimTransmit_ResetAll();
}
