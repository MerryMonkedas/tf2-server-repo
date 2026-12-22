#if defined _server_discord_included
 #endinput
#endif
#define _server_discord_included

/**
 * Sends a rich embed to the #anticheat-logs Discord webhook.
 */
native void Discord_SendAnticheat(const char[] title, const char[] description, int color = 0xE74C3C);

/**
 * Sends a rich embed to the #server-events Discord webhook.
 */
native void Discord_SendEvent(const char[] title, const char[] description, int color = 0x3498DB);

/**
 * Sends a rich embed to the #admin-alerts Discord webhook.
 */
native void Discord_SendAdminAlert(const char[] title, const char[] description, int color = 0xF39C12);

/**
 * Sends a rich embed to the #sandbox-blueprints Discord webhook.
 */
native void Discord_SendBlueprint(const char[] title, const char[] description, int color = 0x1ABC9C);

public SharedPlugin __pl_server_discord =
{
	name = "server_discord",
	file = "server_discord.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_server_discord_SetNTVOptional()
{
	MarkNativeAsOptional("Discord_SendAnticheat");
	MarkNativeAsOptional("Discord_SendEvent");
	MarkNativeAsOptional("Discord_SendAdminAlert");
	MarkNativeAsOptional("Discord_SendBlueprint");
}
#endif
