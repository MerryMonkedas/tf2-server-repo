#include <sourcemod>
#include <lang>
#include <tf2>
#include <tf2_stocks>
#include <sdkhooks>
#include <sdktools>

#include <SteamWorks>
#include <smjansson>

#include <morecolors>

#include <tf2items>
#include <tf2attributes>
#include <tf_econ_data>

#pragma dynamic 131072

#define PLUGIN_CHATTAG "{mythical}[TF2Items]{white}"

#define MAX_WEAPONS	   3
#define MAX_COSMETICS  3
#define MAX_CLASSES	   9

/**
 * Obtains the class name of a class ID for visual representation.
 *
 * @param class The `TFClassType` class ID to obtain the name for.
 * @param buffer The buffer to store the class name.
 * @param size The size of the buffer.
 *
 * @return void
 */
stock void TF2ItemPlugin_GetTFClassName(TFClassType class, char[] buffer, int size)
{
	switch (class)
	{
		case TFClass_Scout: strcopy(buffer, size, "Scout");
		case TFClass_Soldier: strcopy(buffer, size, "Soldier");
		case TFClass_Pyro: strcopy(buffer, size, "Pyro");
		case TFClass_DemoMan: strcopy(buffer, size, "Demoman");
		case TFClass_Heavy: strcopy(buffer, size, "Heavy");
		case TFClass_Engineer: strcopy(buffer, size, "Engineer");
		case TFClass_Medic: strcopy(buffer, size, "Medic");
		case TFClass_Sniper: strcopy(buffer, size, "Sniper");
		case TFClass_Spy: strcopy(buffer, size, "Spy");
		default: strcopy(buffer, size, "Unknown");
	}
}

/**
 * Obtains the player class of a client and returns it as an integer.
 *
 * @param client Client index to obtain the class for.
 *
 * @return The player class of the client.
 */
stock int TF2_GetPlayerClassInt(int client)
{
	return view_as<int>(TF2_GetPlayerClass(client));
}

/**
 * Applies changes to a user and regenerates their loadout.
 *
 * @param client The client ID to apply the changes for.
 * @param hRegen The handle to the "Regenerate" SDK call.
 * @param clipOff The offset for the clip value.
 * @param ammoOff The offset for the ammo value.
 * @param slot Optional. If set, the slot on which to change after regenerating their loadout.
 *
 * @return void
 */
void TF2ItemPlugin_RegenerateLoadout(int client, Handle& regenCall, int& clipOffset, int& ammoOffset, int slot = 0)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	// Get the actual HP, clip and ammo for the current weapon we're forcing the change on.
	int	  hp   = GetClientHealth(client), clip[2], ammo[2];

	// If the player is a Medic, we would also want to maintain their Übercharge for the change.
	float uber = -1.0;

	if (TF2_GetPlayerClass(client) == TFClass_Medic)
	{
		int medigun = GetPlayerWeaponSlot(client, 1);
		if (medigun != INVALID_ENT_REFERENCE)
			uber = GetEntPropFloat(medigun, Prop_Send, "m_flChargeLevel");
	}

	// Fill the Ammo and Clip values for later restoration
	for (int i = 0; i < sizeof(clip); i++)
	{
		clip[i] = -1;
		ammo[i] = -1;
		int wep = GetPlayerWeaponSlot(client, i);
		if (wep != INVALID_ENT_REFERENCE)
		{
			clip[i] = GetEntData(wep, clipOffset);
			int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType", 1);
			if (ammoType >= 0)
				ammo[i] = GetEntData(wep, ammoType * 4 + ammoOffset);
		}
	}

	// Remove all weapons from the client.
	TF2_RemoveAllWeapons(client);

	// Call the "Regenerate" function.
	SDKCall(regenCall, client, 0);

	// Restore everything
	SetEntityHealth(client, hp);
	if (uber > -1.0)
	{
		// Create a DataPack to later restore Ubercharge after a short delay.
		DataPack data = new DataPack();
		data.WriteCell(GetClientUserId(client));
		data.WriteFloat(uber);

		// Create a timer to restore the Übercharge after a short delay.
		CreateTimer(0.1, TF2ItemPlugin_RestoreUber, data);
	}

	for (int i = 0; i < sizeof(clip); i++)
	{
		int wep = GetPlayerWeaponSlot(client, i);
		if (wep != INVALID_ENT_REFERENCE)
		{
			if (clip[i] >= 0)
			{
				// Never overwrite a newly generated weapon with a larger clip from a different weapon (e.g. 4 -> Force-A-Nature's 2)
				int newClip = GetEntData(wep, clipOffset);
				if (newClip <= 0 || clip[i] <= newClip)
					SetEntData(wep, clipOffset, clip[i]);
			}
			int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType", 1);
			if (ammoType >= 0 && ammo[i] >= 0)
			{
				int newAmmo = GetEntData(wep, ammoType * 4 + ammoOffset);
				if (newAmmo <= 0 || ammo[i] <= newAmmo)
					SetEntData(wep, ammoType * 4 + ammoOffset, ammo[i]);
			}
		}
	}

	// Switch cleanly via client 'use' so Deploy() runs and preserves viewmodel_fov / tf_use_min_viewmodels
	int activeWep = GetPlayerWeaponSlot(client, slot);
	if (activeWep != INVALID_ENT_REFERENCE && IsValidEntity(activeWep))
	{
		char activeCls[64];
		GetEntityClassname(activeWep, activeCls, sizeof(activeCls));
		FakeClientCommand(client, "use %s", activeCls);
	}
}

public Action TF2ItemPlugin_RestoreUber(Handle timer, DataPack data)
{
	// Reset the DataPack's index to the start.
	data.Reset();

	// Retrieve the client and Übercharge value.
	int	  client  = GetClientOfUserId(data.ReadCell());
	float uber	  = data.ReadFloat();

	// Destroy the DataPack.
	delete data;

	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Stop;

	// Obtain the player's Medigun.
	int	  medigun = GetPlayerWeaponSlot(client, 1);

	// If the Medigun is still valid, restore the Übercharge.
	if (medigun != INVALID_ENT_REFERENCE)
		SetEntPropFloat(medigun, Prop_Send, "m_flChargeLevel", uber);

	// Return Plugin_Stop to stop the timer.
	return Plugin_Stop;
}
