#if defined _weapon_forge_included
 #endinput
#endif
#define _weapon_forge_included

/**
 * Returns whether Weapon Forge currently owns a specified community weapon in the given slot.
 *
 * @param client    Client index.
 * @param slot      Weapon slot (0 = Primary, 1 = Secondary, 2 = Melee).
 * @return          True if a Forge specified weapon is active in this slot.
 */
native bool Forge_HasSpecWeapon(int client, int slot);

public SharedPlugin __pl_weapon_forge =
{
	name = "weapon_forge",
	file = "weapon_forge.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_weapon_forge_SetNTVOptional()
{
	MarkNativeAsOptional("Forge_HasSpecWeapon");
}
#endif
