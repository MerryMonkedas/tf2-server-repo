#if defined _server_core_included
 #endinput
#endif
#define _server_core_included

/**
 * Retrieves the active gamemode ID resolved by ServerCore.
 *
 * @param buffer    Destination buffer.
 * @param maxlen    Maximum buffer length.
 */
native void Core_GetActiveMode(char[] buffer, int maxlen);

/**
 * Returns whether grappling hooks are permitted by current mode/map rules.
 *
 * @return          True if allowed, false if hard-blocked or disallowed.
 */
native bool Core_IsGrappleAllowed();

/**
 * Returns whether grappling hooks are currently enabled.
 *
 * @return          True if enabled, false otherwise.
 */
native bool Core_IsGrappleEnabled();

/**
 * Called when the active mode changes on map/config execution.
 *
 * @param oldMode   Previous mode ID.
 * @param newMode   New active mode ID.
 * @param mapName   Current map name.
 */
forward void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName);

/**
 * Called when grapple allow or enabled state changes.
 *
 * @param allowed   True if allowed by mode/map rules.
 * @param enabled   True if currently enabled.
 */
forward void Core_OnGrappleStateChanged(bool allowed, bool enabled);

/**
 * Returns whether low-pop freedom mode is currently active.
 *
 * @return          True if active, false otherwise.
 */
native bool Core_IsLowPopActive();

/**
 * Returns whether the given client currently has God Mode enabled.
 *
 * @param client    Client index.
 * @return          True if god mode is active, false otherwise.
 */
native bool Core_IsGodMode(int client);

/**
 * Returns whether the given client currently has Friendly Mode enabled.
 *
 * @param client    Client index.
 * @return          True if friendly mode is active, false otherwise.
 */
native bool Core_IsFriendlyMode(int client);

/**
 * Returns whether the given client is currently invisible/vanished (Admin Vanish).
 *
 * @param client    Client index.
 * @return          True if vanished, false otherwise.
 */
native bool Core_IsClientVanished(int client);

/**
 * Called when low-pop freedom state changes.
 *
 * @param active    True if low-pop freedom is active.
 */
forward void Core_OnLowPopChanged(bool active);

/**
 * Called when a client's Admin Stealth Vanish state changes.
 *
 * @param client    Client index.
 * @param vanished  True if now vanished, false if visible again.
 */
forward void Core_OnClientVanishChanged(int client, bool vanished);

public SharedPlugin __pl_server_core =
{
	name = "server_core",
	file = "server_core.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_server_core_SetNTVOptional()
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsGrappleAllowed");
	MarkNativeAsOptional("Core_IsGrappleEnabled");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Core_IsGodMode");
	MarkNativeAsOptional("Core_IsFriendlyMode");
}
#endif
