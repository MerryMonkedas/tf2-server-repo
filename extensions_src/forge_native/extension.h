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
extern IPhysics *g_pPhysics;
extern IPhysicsSurfaceProps *g_pPhysProps;

// Module init / shutdown & native tables
void DimTransmit_OnMetamodLoad();
void DimTransmit_OnMetamodUnload();
void DimTransmit_ResetAll();
int DimTransmit_GetEntityDim(int entIndex);
extern const sp_nativeinfo_t g_DimTransmitNatives[];

void VPhysicsBridge_ResetCache();
IPhysicsObject *VPhysicsBridge_ResolvePhysObject(cell_t entRef);
extern const sp_nativeinfo_t g_VPhysicsNatives[];

void VoiceDSP_OnLoad();
void VoiceDSP_OnUnload();
void VoiceDSP_OnGameFrame(bool simulating);
extern const sp_nativeinfo_t g_VoiceDSPNatives[];

void SpatialBridge_OnGameFrame();
void SpatialBridge_Reset();
extern const sp_nativeinfo_t g_SpatialBridgeNatives[];

void AsyncBridge_OnLoad();
void AsyncBridge_OnUnload();
extern const sp_nativeinfo_t g_AsyncBridgeNatives[];

void StabilityGuard_OnLoad();
void StabilityGuard_OnGameFrame(bool simulating);
extern const sp_nativeinfo_t g_StabilityGuardNatives[];

void HavokJoints_OnLoad();
void HavokJoints_OnUnload();
void HavokJoints_OnGameFrame(bool simulating);
extern const sp_nativeinfo_t g_HavokJointsNatives[];

void NavPathfinder_Reset();
extern const sp_nativeinfo_t g_NavPathfinderNatives[];

void VoxelEngine_Reset();
extern const sp_nativeinfo_t g_VoxelEngineNatives[];

#endif // _INCLUDE_FORGE_NATIVE_EXTENSION_H_
