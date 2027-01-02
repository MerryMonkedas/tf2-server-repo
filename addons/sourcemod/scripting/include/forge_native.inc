#if defined _forge_native_included
 #endinput
#endif
#define _forge_native_included

// Core
native bool ForgeNative_GetVersion(char[] buffer, int maxlen);

// Module A: Native C++ Dimension Transmit & Render-Distance Culler
native bool ForgeNative_SetClientDim(int client, int dim);
native bool ForgeNative_SetClientPeekDim(int client, int peekDim);
native bool ForgeNative_SetEntityDim(int entity, int dim);
native bool ForgeNative_SetEntityCullable(int entity, bool cullable);
native bool ForgeNative_SetClientRenderDist(int client, float dist);
native bool ForgeNative_ResetTransmitState();
native bool ForgeNative_GetTransmitStats(int client, int &hookCalls, int &culledCount, int &viewDim);

// Module B: Native VPhysics031 Havok Bridge
native bool ForgePhys_IsValid(int entity);
native float ForgePhys_GetMass(int entity);
native bool ForgePhys_SetMass(int entity, float mass);
native bool ForgePhys_SetDamping(int entity, float speedDamping, float rotDamping);
native bool ForgePhys_SetBuoyancyRatio(int entity, float ratio);
native bool ForgePhys_SetMaterialName(int entity, const char[] surfaceProp);
native bool ForgePhys_GetVelocity(int entity, float vel[3], float angVel[3]);
native bool ForgePhys_SetVelocityInstantaneous(int entity, const float vel[3], const float angVel[3]);
native bool ForgePhys_AddVelocity(int entity, const float vel[3], const float angVel[3]);
native bool ForgePhys_ApplyForceCenter(int entity, const float force[3]);
native bool ForgePhys_ApplyForceOffset(int entity, const float force[3], const float worldPos[3]);
native bool ForgePhys_ApplyTorqueCenter(int entity, const float torque[3]);
native bool ForgePhys_RecheckCollisionFilter(int entity);
native bool ForgePhys_RecheckContactPoints(int entity);
native bool ForgePhys_Wake(int entity);
native bool ForgePhys_Sleep(int entity);

// Module C: Zero-Download Opus Voice Streamer (v1.1)
native bool ForgeVoice_PlayFile(const char[] relPath, bool loop = false);
native bool ForgeVoice_Stop();
native bool ForgeVoice_StartUDP(int port = 27099);
native bool ForgeVoice_SetClientMute(int client, bool muted);
native bool ForgeVoice_SetGain(float gain);
native bool ForgeVoice_IsPlaying();
native bool ForgeVoice_SetSenderSlot(int clientIndex);
native bool ForgeVoice_SetClientVol(int client, int percent);

// Module D: Native C++ Spatial Cache & Radial Havok Physics (v1.2)
#define FORGE_SPATIAL_PLAYERS (1 << 0)
#define FORGE_SPATIAL_PROPS   (1 << 1)
#define FORGE_SPATIAL_PROJS   (1 << 2)
#define FORGE_SPATIAL_NPCS    (1 << 3)
native int ForgeSpatial_FindInSphere(const float origin[3], float radius, int mask, int[] outEnts, int maxOut, int dimFilter = 0);
native int ForgeSpatial_ApplyRadialImpulse(const float origin[3], float radius, float force, float upBias, bool pullInward, int dimFilter = 0);
native int ForgeSpatial_GetCachedCount();

// Module E: Off-Thread Worker Pool, Atomic File Writer & Loopback UDP IPC (v1.2)
native bool ForgeAsync_WriteFile(const char[] relPath, const char[] content);
native bool ForgeAsync_StartIPC(int listenPort = 8766, int daemonPort = 8767);
native bool ForgeAsync_SendIPC(const char[] topic, const char[] payload);
native bool ForgeAsync_PopIPC(char[] outTopic, int maxTopic, char[] outPayload, int maxPayload);
native bool ForgeAsync_GetStats(int &filesWritten, int &ipcIn, int &ipcOut, int &queueDepth);

// Module F: C++ Stability Guard — Edict Watchdog, Havok Anti-Crash & Tick Profiler (v1.2)
native bool ForgeGuard_GetEdictStats(int &used, int &maxEdicts, int &headroom);
native bool ForgeGuard_IsEdictSafe(int reserveNeeded = 128);
native bool ForgeGuard_GetTickStats(float &avgMs, float &maxMs, int &spikes, int &havokClamps);
native bool ForgeGuard_SetSanitizerEnabled(bool enabled);

// Module G: Native Havok Constraints, Motorized Axles, Suspension Springs & Helicopter Rotors (v1.3)
native int ForgeJoint_CreateWeld(int entA, int entB, float breakForce = 0.0, float breakTorque = 0.0);
native int ForgeJoint_CreateHinge(int entA, int entB, const float worldPos[3], const float worldAxis[3], float breakForce = 0.0);
native int ForgeJoint_CreateBallSocket(int entA, int entB, const float worldPos[3], float breakForce = 0.0);
native int ForgeJoint_CreateSpring(int entA, int entB, const float posA[3], const float posB[3], float stiffness, float damping, float restLen = 0.0);
native bool ForgeJoint_SetMotor(int jointId, float angularSpeed, float maxTorque);
native int ForgeJoint_CreateRotor(int chassisEnt, int rotorEnt, float maxLift = 1.45);
native bool ForgeJoint_SetRotorControl(int jointId, float throttle, float pitch, float roll, float yaw);
native bool ForgeJoint_Destroy(int jointId);
native int ForgeJoint_CleanupEntity(int entity);
native void ForgeJoint_DestroyAll();
native int ForgeJoint_GetActiveCount();

// Module H: C++ .nav Mesh Loader & A* Street Pathfinder (v1.4)
native int ForgeNav_LoadMap(const char[] mapName);
native bool ForgeNav_IsLoaded();
native int ForgeNav_GetAreaCount();
native bool ForgeNav_GetNextWaypoint(const float startPos[3], const float goalPos[3], float outWaypoint[3]);
native bool ForgeNav_GetRandomPoint(float outPos[3]);

// Module I: C++ Procedural Voxel World Engine & 3D Airspace A* (v1.5)
native bool ForgeVoxel_Generate(int seed, const float worldOrigin[3], float blockSize = 64.0);
native bool ForgeVoxel_Clear();
native bool ForgeVoxel_IsReady();
native bool ForgeVoxel_GetDims(int &sx, int &sy, int &sz);
native int ForgeVoxel_GetBlock(int x, int y, int z);
native bool ForgeVoxel_SetBlock(int x, int y, int z, int type);
native bool ForgeVoxel_IsExposed(int x, int y, int z);
native int ForgeVoxel_GetSurfaceZ(int x, int y);
native bool ForgeVoxel_Raycast(const float eyePos[3], const float eyeDir[3], float maxDist, int outHit[3], int outPlace[3]);
native int ForgeVoxel_Explode(int cx, int cy, int cz, int radius);
native int ForgeVoxel_GetVisibleBlocks(int centerX, int centerY, int radius, int[] outPacked, int maxOut);

native bool ForgeAir_Init(const float worldMin[3], const float worldMax[3]);
native bool ForgeAir_IsReady();
native bool ForgeAir_GetDims(int &sx, int &sy, int &sz);
native bool ForgeAir_SetCell(int x, int y, int z, int state);
native bool ForgeAir_CellToWorld(int x, int y, int z, float outPos[3]);
native bool ForgeAir_IsOpen(const float pos[3]);
native bool ForgeAir_HasSkyCover(const float pos[3]);
native bool ForgeAir_FindNextWaypoint3D(const float startPos[3], const float goalPos[3], float outWaypoint[3]);
native bool ForgeAir_FindHiddenSpawn(const float targetPos[3], float minDist, float maxDist, float minZ, float maxZ, float outSpawn[3]);

public Extension __ext_forge_native =
{
	name = "Forge Native",
	file = "forge_native.ext",
#if defined AUTOLOAD_EXTENSIONS
	autoload = 1,
#else
	autoload = 0,
#endif
#if defined REQUIRE_EXTENSIONS
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_EXTENSIONS
public void __ext_forge_native_SetNTVOptional()
{
	MarkNativeAsOptional("ForgeNative_GetVersion");
	MarkNativeAsOptional("ForgeNative_SetClientDim");
	MarkNativeAsOptional("ForgeNative_SetClientPeekDim");
	MarkNativeAsOptional("ForgeNative_SetEntityDim");
	MarkNativeAsOptional("ForgeNative_SetEntityCullable");
	MarkNativeAsOptional("ForgeNative_SetClientRenderDist");
	MarkNativeAsOptional("ForgeNative_ResetTransmitState");
	MarkNativeAsOptional("ForgeNative_GetTransmitStats");
	MarkNativeAsOptional("ForgePhys_IsValid");
	MarkNativeAsOptional("ForgePhys_GetMass");
	MarkNativeAsOptional("ForgePhys_SetMass");
	MarkNativeAsOptional("ForgePhys_SetDamping");
	MarkNativeAsOptional("ForgePhys_SetBuoyancyRatio");
	MarkNativeAsOptional("ForgePhys_SetMaterialName");
	MarkNativeAsOptional("ForgePhys_GetVelocity");
	MarkNativeAsOptional("ForgePhys_SetVelocityInstantaneous");
	MarkNativeAsOptional("ForgePhys_AddVelocity");
	MarkNativeAsOptional("ForgePhys_ApplyForceCenter");
	MarkNativeAsOptional("ForgePhys_ApplyForceOffset");
	MarkNativeAsOptional("ForgePhys_ApplyTorqueCenter");
	MarkNativeAsOptional("ForgePhys_RecheckCollisionFilter");
	MarkNativeAsOptional("ForgePhys_RecheckContactPoints");
	MarkNativeAsOptional("ForgePhys_Wake");
	MarkNativeAsOptional("ForgePhys_Sleep");
	MarkNativeAsOptional("ForgeVoice_PlayFile");
	MarkNativeAsOptional("ForgeVoice_Stop");
	MarkNativeAsOptional("ForgeVoice_StartUDP");
	MarkNativeAsOptional("ForgeVoice_SetClientMute");
	MarkNativeAsOptional("ForgeVoice_SetGain");
	MarkNativeAsOptional("ForgeVoice_IsPlaying");
	MarkNativeAsOptional("ForgeVoice_SetSenderSlot");
	MarkNativeAsOptional("ForgeVoice_SetClientVol");
	MarkNativeAsOptional("ForgeSpatial_FindInSphere");
	MarkNativeAsOptional("ForgeSpatial_ApplyRadialImpulse");
	MarkNativeAsOptional("ForgeSpatial_GetCachedCount");
	MarkNativeAsOptional("ForgeAsync_WriteFile");
	MarkNativeAsOptional("ForgeAsync_StartIPC");
	MarkNativeAsOptional("ForgeAsync_SendIPC");
	MarkNativeAsOptional("ForgeAsync_PopIPC");
	MarkNativeAsOptional("ForgeAsync_GetStats");
	MarkNativeAsOptional("ForgeGuard_GetEdictStats");
	MarkNativeAsOptional("ForgeGuard_IsEdictSafe");
	MarkNativeAsOptional("ForgeGuard_GetTickStats");
	MarkNativeAsOptional("ForgeGuard_SetSanitizerEnabled");
	MarkNativeAsOptional("ForgeJoint_CreateWeld");
	MarkNativeAsOptional("ForgeJoint_CreateHinge");
	MarkNativeAsOptional("ForgeJoint_CreateBallSocket");
	MarkNativeAsOptional("ForgeJoint_CreateSpring");
	MarkNativeAsOptional("ForgeJoint_SetMotor");
	MarkNativeAsOptional("ForgeJoint_CreateRotor");
	MarkNativeAsOptional("ForgeJoint_SetRotorControl");
	MarkNativeAsOptional("ForgeJoint_Destroy");
	MarkNativeAsOptional("ForgeJoint_CleanupEntity");
	MarkNativeAsOptional("ForgeJoint_DestroyAll");
	MarkNativeAsOptional("ForgeJoint_GetActiveCount");
	MarkNativeAsOptional("ForgeNav_LoadMap");
	MarkNativeAsOptional("ForgeNav_IsLoaded");
	MarkNativeAsOptional("ForgeNav_GetAreaCount");
	MarkNativeAsOptional("ForgeNav_GetNextWaypoint");
	MarkNativeAsOptional("ForgeNav_GetRandomPoint");
	MarkNativeAsOptional("ForgeVoxel_Generate");
	MarkNativeAsOptional("ForgeVoxel_Clear");
	MarkNativeAsOptional("ForgeVoxel_IsReady");
	MarkNativeAsOptional("ForgeVoxel_GetDims");
	MarkNativeAsOptional("ForgeVoxel_GetBlock");
	MarkNativeAsOptional("ForgeVoxel_SetBlock");
	MarkNativeAsOptional("ForgeVoxel_IsExposed");
	MarkNativeAsOptional("ForgeVoxel_GetSurfaceZ");
	MarkNativeAsOptional("ForgeVoxel_Raycast");
	MarkNativeAsOptional("ForgeVoxel_Explode");
	MarkNativeAsOptional("ForgeVoxel_GetVisibleBlocks");
	MarkNativeAsOptional("ForgeAir_Init");
	MarkNativeAsOptional("ForgeAir_IsReady");
	MarkNativeAsOptional("ForgeAir_GetDims");
	MarkNativeAsOptional("ForgeAir_SetCell");
	MarkNativeAsOptional("ForgeAir_CellToWorld");
	MarkNativeAsOptional("ForgeAir_IsOpen");
	MarkNativeAsOptional("ForgeAir_HasSkyCover");
	MarkNativeAsOptional("ForgeAir_FindNextWaypoint3D");
	MarkNativeAsOptional("ForgeAir_FindHiddenSpawn");
}
#endif
