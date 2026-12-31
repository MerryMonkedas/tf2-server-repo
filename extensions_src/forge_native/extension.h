#ifndef _INCLUDE_FORGE_NATIVE_EXTENSION_H_
#define _INCLUDE_FORGE_NATIVE_EXTENSION_H_

#include "smsdk_ext.h"
#include <eiface.h>
#include <vphysics_interface.h>

class ForgeNative : public SDKExtension
{
public:
	virtual bool SDK_OnLoad(char *error, size_t maxlength, bool late);
	virtual void SDK_OnUnload();
	virtual void SDK_OnAllLoaded();
	virtual bool SDK_OnMetamodLoad(ISmmAPI *ismm, char *error, size_t maxlen, bool late);
	virtual bool SDK_OnMetamodUnload(char *error, size_t maxlen);
};

extern ForgeNative g_ForgeNative;
extern IVEngineServer *g_pEngine;
extern IServerGameEnts *g_pGameEnts;
extern IPhysicsSurfaceProps *g_pPhysProps;

// Module init / shutdown & native tables
void DimTransmit_OnMetamodLoad();
void DimTransmit_OnMetamodUnload();
void DimTransmit_ResetAll();
extern const sp_nativeinfo_t g_DimTransmitNatives[];

void VPhysicsBridge_ResetCache();
extern const sp_nativeinfo_t g_VPhysicsNatives[];

void VoiceDSP_OnLoad();
void VoiceDSP_OnUnload();
void VoiceDSP_OnGameFrame(bool simulating);
extern const sp_nativeinfo_t g_VoiceDSPNatives[];

#endif // _INCLUDE_FORGE_NATIVE_EXTENSION_H_
