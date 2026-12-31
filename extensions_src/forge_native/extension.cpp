#include "extension.h"

ForgeNative g_ForgeNative;
SMEXT_LINK(&g_ForgeNative);

IVEngineServer *g_pEngine = nullptr;
IServerGameEnts *g_pGameEnts = nullptr;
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
	GET_V_IFACE_ANY(GetPhysicsFactory, g_pPhysProps, IPhysicsSurfaceProps, VPHYSICS_SURFACEPROPS_INTERFACE_VERSION);

	DimTransmit_OnMetamodLoad();
	return true;
}

bool ForgeNative::SDK_OnMetamodUnload(char *error, size_t maxlen)
{
	DimTransmit_OnMetamodUnload();
	return true;
}

bool ForgeNative::SDK_OnLoad(char *error, size_t maxlength, bool late)
{
	sharesys->AddNatives(myself, g_CoreNatives);
	sharesys->AddNatives(myself, g_DimTransmitNatives);
	sharesys->AddNatives(myself, g_VPhysicsNatives);
	sharesys->AddNatives(myself, g_VoiceDSPNatives);
	sharesys->RegisterLibrary(myself, "forge_native");

	DimTransmit_ResetAll();
	VPhysicsBridge_ResetCache();
	VoiceDSP_OnLoad();
	smutils->AddGameFrameHook(VoiceDSP_OnGameFrame);
	return true;
}

void ForgeNative::SDK_OnAllLoaded()
{
}

void ForgeNative::SDK_OnUnload()
{
	smutils->RemoveGameFrameHook(VoiceDSP_OnGameFrame);
	VoiceDSP_OnUnload();
	DimTransmit_ResetAll();
}
