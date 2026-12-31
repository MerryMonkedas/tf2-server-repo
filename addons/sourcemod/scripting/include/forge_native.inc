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
}
#endif
