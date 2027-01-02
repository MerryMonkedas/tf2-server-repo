#ifndef _INCLUDE_SOURCEMOD_EXTENSION_CONFIG_H_
#define _INCLUDE_SOURCEMOD_EXTENSION_CONFIG_H_

#define SMEXT_CONF_NAME        "Forge Native"
#define SMEXT_CONF_DESCRIPTION "Native C++ Transmit, VPhysics031, Havok Joints/Rotors, Opus Voice, Spatial, Async, Stability, A* Nav & Voxel Engine"
#define SMEXT_CONF_VERSION     "1.5.0"
#define SMEXT_CONF_AUTHOR      "The Forge"
#define SMEXT_CONF_URL         "https://github.com/MerryMonkedas/tf2-server-repo"
#define SMEXT_CONF_LOGTAG      "FORGE_NATIVE"
#define SMEXT_CONF_LICENSE     "GPL"
#define SMEXT_CONF_DATESTRING  __DATE__

#define SMEXT_LINK(name) SDKExtension *g_pExtensionIface = name;

#define SMEXT_CONF_METAMOD
#define SMEXT_ENABLE_GAMEHELPERS
#define SMEXT_ENABLE_PLAYERHELPERS

#endif // _INCLUDE_SOURCEMOD_EXTENSION_CONFIG_H_
