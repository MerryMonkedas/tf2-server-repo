#if defined _forge_economy_included
	#endinput
#endif
#define _forge_economy_included

native int Forge_GetCredits(int client);
native bool Forge_AddCredits(int client, int amount, const char[] reason = "");
native bool Forge_SpendCredits(int client, int amount);

native int Forge_GetXP(int client);
native bool Forge_AddXP(int client, int amount, const char[] reason = "");
native int Forge_GetLevel(int client);

native bool Forge_HasSteamGroup(int client);
native bool Forge_IsGroupTagEnabled(int client);
native void Forge_GetTitle(int client, char[] buffer, int maxlen);

native bool Forge_HasUnlock(int client, const char[] itemKey);
native bool Forge_BuyUnlock(int client, const char[] itemKey, int cost, const char[] displayName);

public SharedPlugin __pl_forge_economy =
{
	name = "forge_economy",
	file = "forge_economy.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_forge_economy_SetNTVOptional()
{
	MarkNativeAsOptional("Forge_GetCredits");
	MarkNativeAsOptional("Forge_AddCredits");
	MarkNativeAsOptional("Forge_SpendCredits");
	MarkNativeAsOptional("Forge_GetXP");
	MarkNativeAsOptional("Forge_AddXP");
	MarkNativeAsOptional("Forge_GetLevel");
	MarkNativeAsOptional("Forge_HasSteamGroup");
	MarkNativeAsOptional("Forge_IsGroupTagEnabled");
	MarkNativeAsOptional("Forge_GetTitle");
	MarkNativeAsOptional("Forge_HasUnlock");
	MarkNativeAsOptional("Forge_BuyUnlock");
}
#endif
