/** Global variable used to check if a player is currently searching for an Unusual effect by name on chat. */
bool	 g_isSearchingForUnusual[MAXPLAYERS + 1];

/** Global variable that saves menu state between a search and the results. */
DataPack g_searchData[MAXPLAYERS + 1];

/**
 * Function that provides an integrity check for in-between menu actions.
 *
 * This prevents the handling of invalid or unexpected menu actions with deleted/invalid entity indices.
 *
 * @param client The client index whose menu action is being handled.
 * @param slot The slot index that is being checked.
 * @param cosmetic The cosmetic entity index that is being modified.
 *
 * @return True if everything is okay.
 */
bool	 TF2ItemPlugin_Menus_ValidateMenuAction(int client, int slot, int &cosmetic)
{
	// Ensure the client is valid.
	if (client < 1 || !IsClientInGame(client) || IsClientObserver(client) || IsClientSourceTV(client) || !IsPlayerAlive(client))
		return false;

	// Ensure the slot is valid.
	if (slot < 0 || slot >= MAX_COSMETICS)
		return false;

	// Check if the cached cosmetic entity is still a valid tf_wearable owned by this client.
	bool valid = false;
	if (IsValidEdict(cosmetic))
	{
		char classname[64];
		GetEdictClassname(cosmetic, classname, sizeof(classname));
		if (StrContains(classname, "tf_wearable") != -1 && GetEntPropEnt(cosmetic, Prop_Send, "m_hOwnerEntity") == client)
			valid = true;
	}

	// If RegenerateLoadout replaced the wearable with a new edict index, re-resolve it cleanly!
	if (!valid)
	{
		int cls = TF2_GetPlayerClassInt(client);
		int wantDef = (g_iAnyHatDef[client][cls][slot] > 0) ? g_iAnyHatDef[client][cls][slot] : g_inventories[client][cls][slot].itemDefIndex;
		int fallbackEnt = -1;
		int seen = 0;

		int ent = -1;
		while ((ent = FindEntityByClassname(ent, "tf_wearable")) != -1)
		{
			if (GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") != client)
				continue;
			int def = GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex");
			if (TF2ItemPlugin_IsCosmeticWearableWeapon(def))
				continue;

			if (wantDef > 0 && def == wantDef)
			{
				cosmetic = ent;
				valid = true;
				break;
			}
			if (seen == slot)
				fallbackEnt = ent;
			seen++;
		}

		if (!valid && fallbackEnt != -1)
		{
			cosmetic = fallbackEnt;
			valid = true;
		}
	}

	return valid;
}

/**
 * Handles the main menu selections.
 */
public int MainMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected cosmetic.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// First handle Any-Hat Equipper slot selections.
			if (StrContains(option, "anyhat_") == 0)
			{
				int hatSlot = StringToInt(option[7]);
				AnyHat_DisplayPickerMenu(client, hatSlot);
				return 0;
			}

			// Handle deterministic slot_<slot>_<entity> selections.
			if (StrContains(option, "slot_") == 0)
			{
				char parts[3][16];
				if (ExplodeString(option, "_", parts, 3, sizeof(parts[])) == 3)
				{
					int resolvedSlot = StringToInt(parts[1]);
					int cosmetic = StringToInt(parts[2]);
					if (TF2ItemPlugin_Menus_ValidateMenuAction(client, resolvedSlot, cosmetic))
						TF2ItemPlugin_Menus_CosmeticMenu(client, resolvedSlot, cosmetic);
				}
				return 0;
			}

			if (StrEqual(option, "tp_preview"))
			{
				bool isTP = (HasEntProp(client, Prop_Send, "m_nForceTauntCam") && GetEntProp(client, Prop_Send, "m_nForceTauntCam") != 0);
				FakeClientCommand(client, isTP ? "sm_fp" : "sm_tp");
				TF2ItemPlugin_Menus_MainMenu(client);
				return 0;
			}

			// First handle preset options.

			if (StrEqual(option, "load"))
			{
				// Launch a lookup for the player's preferences on SQLite.
				TF2ItemPlugin_SQL_SearchPlayerPreferences(client);

				// Print a message to their chat to inform them of the load.
				CPrintToChat(client, "%s Searching for your preferences...", PLUGIN_CHATTAG);

				return 0;
			}

			if (StrEqual(option, "save"))
			{
				// Open a confirmation dialog.
				TF2ItemPlugin_Menus_PreferenceSaveMenu(client);

				return 0;
			}

			if (StrEqual(option, "delete"))
			{
				// Open a confirmation dialog.
				TF2ItemPlugin_Menus_PreferenceDeleteMenu(client);

				return 0;
			}

			if (StrEqual(option, "reset"))
			{
				// Reset all cosmetic overrides & Any-Hat slots, persist, and refresh immediately!
				TF2ItemPlugin_InitializeInventory(client);
				AnyHat_ResetClient(client);
				for (int cls = 1; cls <= 9; cls++)
					AnyHat_SaveClassCookie(client, cls);
				if (g_bCosmeticPrefsLoaded[client])
					TF2ItemPlugin_SQL_SavePlayerPreferences(client, true);
				if (IsPlayerAlive(client))
					TF2ItemPlugin_Cosmetics_RegenerateLoadout(client, false);

				// Inform the client.
				CPrintToChat(client, "%s Your cosmetic preferences and equipped hats have been reset and refreshed.", PLUGIN_CHATTAG);

				return 0;
			}

			// Convert the option to an integer (cosmetic entity index).
			int	 cosmetic		= StringToInt(option);

			// Resolve deterministic slot by matching itemDefIndex (prevents edict-order slot mismatch!)
			int resolvedSlot = param;
			if (IsValidEdict(cosmetic))
			{
				int  cDef  = GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex");
				int  cls   = TF2_GetPlayerClassInt(client);
				bool found = false;
				for (int s = 0; s < MAX_COSMETICS; s++)
				{
					if (g_iAnyHatDef[client][cls][s] == cDef || g_inventories[client][cls][s].itemDefIndex == cDef)
					{
						resolvedSlot = s;
						found        = true;
						break;
					}
				}
				// Avoid colliding with a slot already claimed by a different swapped hat
				if (!found && resolvedSlot >= 0 && resolvedSlot < MAX_COSMETICS && g_iAnyHatDef[client][cls][resolvedSlot] > 0)
				{
					for (int s = 0; s < MAX_COSMETICS; s++)
					{
						if (g_iAnyHatDef[client][cls][s] == 0 && !g_inventories[client][cls][s].isActiveOverride)
						{
							resolvedSlot = s;
							break;
						}
					}
				}
			}

			// Perform an integrity check.
			bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, resolvedSlot, cosmetic);
			if (!integrityCheck) return 0;

			// Render the cosmetic menu.
			TF2ItemPlugin_Menus_CosmeticMenu(client, resolvedSlot, cosmetic);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack && GetFeatureStatus(FeatureType_Native, "Loadout_OpenMainMenu") == FeatureStatus_Available)
				Loadout_OpenMainMenu(client);
		}
	}

	return 0;
}

public int PreferenceSaveMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[64];
			menu.GetItem(param, option, sizeof(option));

			// Handle the selected option.
			if (StrEqual(option, "confirm"))
			{
				// Save the player's preferences to the SQLite database.
				TF2ItemPlugin_SQL_SavePlayerPreferences(client);

				// Print a message to their chat to inform them of the save.
				CPrintToChat(client, "%s Saving your preferences...", PLUGIN_CHATTAG);

				return 0;
			}
		}

		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				TF2ItemPlugin_Menus_MainMenu(client);
		}
	}

	return 0;
}

public int PreferenceDeleteMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[64];
			menu.GetItem(param, option, sizeof(option));

			// Handle the selected option.
			if (StrEqual(option, "confirm"))
			{
				// Delete the player's preferences from the SQLite database.
				TF2ItemPlugin_SQL_DeletePlayerPreferences(client);

				// Print a message to their chat to inform them of the deletion.
				CPrintToChat(client, "%s Deleting your preferences...", PLUGIN_CHATTAG);

				return 0;
			}
		}

		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				TF2ItemPlugin_Menus_MainMenu(client);
		}
	}

	return 0;
}

public int CosmeticMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	// Obtain the item definition index of the cosmetic.
	int itemDefIndex = GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex");

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// Handle the option.
			if (StrEqual(option, "changehat"))
			{
				int cls = TF2_GetPlayerClassInt(client);
				bool isStandalone = (slot >= 0 && slot < MAX_COSMETICS
					&& ((g_iAnyHatDef[client][cls][slot] > 0 && g_iAnyHatOrigDef[client][cls][slot] <= 0)
						|| (g_iAnyHatEntRef[client][slot] != 0 && g_iAnyHatEntRef[client][slot] != INVALID_ENT_REFERENCE
							&& EntRefToEntIndex(g_iAnyHatEntRef[client][slot]) == cosmetic)));
				AnyHat_DisplayPickerMenu(client, slot, isStandalone ? -1 : itemDefIndex);
				return 0;
			}

			if (StrEqual(option, "override"))
			{
				// Toggle the slot's override status.
				TF2ItemPlugin_ToggleCosmeticSlotOverride(client, slot, itemDefIndex);

				// Rebuild the menu again.
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "unusual"))
			{
				// Open the Unusual effects menu.
				TF2ItemPlugin_Menus_UnusualMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "unusual_height"))
			{
				TF2ItemPlugin_Menus_UnusualHeightMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "style"))
			{
				TF2ItemPlugin_Menus_StyleMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "paint"))
			{
				// Open the paint menu.
				TF2ItemPlugin_Menus_PaintMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "halloween"))
			{
				// Open the Halloween menu.
				TF2ItemPlugin_Menus_HalloweenMenu(client, slot, cosmetic);

				return 0;
			}
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_MainMenu(client);
		}
	}

	return 0;
}

public int StyleMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	int slot = -1, cosmetic = -1;
	char slotStr[8], cosStr[16];
	menu.GetItem(0, slotStr, sizeof(slotStr));
	menu.GetItem(1, cosStr, sizeof(cosStr));
	slot = StringToInt(slotStr);
	cosmetic = StringToInt(cosStr);

	if (action == MenuAction_Cancel)
	{
		if (param == MenuCancel_ExitBack && IsClientInGame(client))
		{
			if (TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic))
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);
			else
				TF2ItemPlugin_Menus_MainMenu(client);
		}
		return 0;
	}

	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char option[16];
	menu.GetItem(param, option, sizeof(option));
	int styleIdx = StringToInt(option);

	TF2ItemPlugin_SetCosmeticSlotStyle(client, slot, styleIdx);
	TF2ItemPlugin_Menus_StyleMenu(client, slot, cosmetic);
	return 0;
}

public int UnusualHeightMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	int slot = -1, cosmetic = -1;
	char slotStr[8], cosStr[16];
	menu.GetItem(0, slotStr, sizeof(slotStr));
	menu.GetItem(1, cosStr, sizeof(cosStr));
	slot = StringToInt(slotStr);
	cosmetic = StringToInt(cosStr);

	if (action == MenuAction_Cancel)
	{
		if (param == MenuCancel_ExitBack && IsClientInGame(client))
		{
			if (TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic))
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);
			else
				TF2ItemPlugin_Menus_MainMenu(client);
		}
		return 0;
	}

	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char option[16];
	menu.GetItem(param, option, sizeof(option));

	int class = TF2_GetPlayerClassInt(client);
	float curZ = g_inventories[client][class][slot].unusualOffsetZ;
	float newZ = curZ;

	if (StrEqual(option, "add_5"))       newZ = curZ + 5.0;
	else if (StrEqual(option, "sub_5"))  newZ = curZ - 5.0;
	else if (StrEqual(option, "add_15")) newZ = curZ + 15.0;
	else if (StrEqual(option, "sub_15")) newZ = curZ - 15.0;
	else if (StrEqual(option, "add_30")) newZ = curZ + 30.0;
	else if (StrEqual(option, "sub_30")) newZ = curZ - 30.0;
	else if (StrEqual(option, "set_0"))  newZ = 0.0;
	else if (StrEqual(option, "set_75")) newZ = 75.0;
	else if (StrEqual(option, "set_20")) newZ = 20.0;
	else if (StrEqual(option, "set_-15")) newZ = -15.0;
	else if (StrEqual(option, "set_-30")) newZ = -30.0;
	else if (StrEqual(option, "set_-55")) newZ = -55.0;

	TF2ItemPlugin_SetCosmeticSlotUnusualOffset(client, slot, newZ);
	TF2ItemPlugin_Menus_UnusualHeightMenu(client, slot, cosmetic);
	return 0;
}

public int UnusualMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// Handle preset options first.
			if (StrEqual(option, "clear"))
			{
				// Clear the unusual effect override.
				TF2ItemPlugin_SetCosmeticSlotUnusualEffect(client, slot, -1);

				// Rebuild the previous menu.
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "search"))
			{
				// Set the player as searching for a Unusual effect by name.
				g_isSearchingForUnusual[client] = true;

				// Free any previous unfinished search DataPack.
				delete g_searchData[client];

				// Build a DataPack to transfer cosmetic & slot information to the search handler.
				DataPack data					= new DataPack();
				data.WriteCell(slot);
				data.WriteCell(cosmetic);

				g_searchData[client] = data;

				// Initiate a timer to timeout the user's search.
				float timeOut		 = g_cvar_cosmetics_searchTimeout.FloatValue;
				g_fUnusualSearchExpiresAt[client] = GetGameTime() + timeOut;
				CreateTimer(timeOut, TF2ItemPlugin_UnusualSearchTimeoutHandler, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);

				// Print a message to the player's chat to inform them of the search.
				CPrintToChat(client, "%s Enter the name of the Unusual effect you want to search for. You have %d second(s).", PLUGIN_CHATTAG, RoundToNearest(timeOut));

				return 0;
			}

			// Convert the option to an integer (unusual effect ID).
			int unusualEffect = StringToInt(option);

			// Set the unusual effect override.
			TF2ItemPlugin_SetCosmeticSlotUnusualEffect(client, slot, unusualEffect);

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_cosmetic");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public int PaintMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// Handle preset options first.
			if (StrEqual(option, "override"))
				// Toggle the slot's paint override status.
				TF2ItemPlugin_ToggleCosmeticSlotPaintOverride(client, slot);

			if (StrEqual(option, "paint"))
			{
				// Open the paint menu.
				TF2ItemPlugin_Menus_PaintMenu_Colors(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "spellPaint"))
			{
				// Open the spell paint menu.
				TF2ItemPlugin_Menus_PaintMenu_SpellPaints(client, slot, cosmetic);

				return 0;
			}

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_paint");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public int PaintColorsMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// If the clear option was selected, clear the paint override.
			if (StrEqual(option, "clear"))
			{
				// Clear the paint override.
				TF2ItemPlugin_SetCosmeticSlotPaintColor(client, slot, -1);

				// Rebuild the previous menu.
				DataPack data = new DataPack();
				data.WriteCell(client);
				data.WriteCell(slot);
				data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
				data.WriteString("rebuild_cosmetic");

				CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);

				return 0;
			}

			// Convert the option to an integer (color index).
			int color = StringToInt(option);

			// Set the paint color override.
			TF2ItemPlugin_SetCosmeticSlotPaintColor(client, slot, color);

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_paint");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_PaintMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public int SpellPaintsMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// If the clear option was selected, clear the paint override.
			if (StrEqual(option, "clear"))
			{
				// Clear the paint override.
				TF2ItemPlugin_SetCosmeticSlotHalloweenSpellPaint(client, slot, -1);

				// Rebuild the previous menu.
				DataPack data = new DataPack();
				data.WriteCell(client);
				data.WriteCell(slot);
				data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
				data.WriteString("rebuild_paint");

				CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);

				return 0;
			}

			// Convert the option to an integer (spell index).
			int spell = StringToInt(option);

			// Set the paint color override.
			TF2ItemPlugin_SetCosmeticSlotHalloweenSpellPaint(client, slot, spell);

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_paint");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_PaintMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public int HalloweenMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// Handle set options.
			if (StrEqual(option, "footprints"))
			{
				// Open the footsteps menu.
				TF2ItemPlugin_Menus_HalloweenMenu_Footprints(client, slot, cosmetic);

				return 0;
			}

			if (StrEqual(option, "override"))
				// Toggle the slot's halloween override status.
				TF2ItemPlugin_ToggleCosmeticSlotHalloweenOverride(client, slot);

			if (StrEqual(option, "voiceModulation"))
				// Toggle the voice modulation override.
				TF2ItemPlugin_ToggleCosmeticSlotHalloweenVoiceModulation(client, slot);

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_halloween");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_CosmeticMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public int HalloweenFootprintsMenuHandler(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	// Obtain the menu hidden data values.
	int	 cosmetic = -1, slot = -1;

	char cosmeticStr[12], slotStr[12];
	menu.GetItem(0, cosmeticStr, sizeof(cosmeticStr));
	menu.GetItem(1, slotStr, sizeof(slotStr));

	cosmetic			= StringToInt(cosmeticStr);
	slot				= StringToInt(slotStr);

	// Perform an integrity check.
	bool integrityCheck = TF2ItemPlugin_Menus_ValidateMenuAction(client, slot, cosmetic);
	if (!integrityCheck) return 0;

	switch (action)
	{
		case MenuAction_Select:
		{
			// Obtain the selected option.
			char option[24];
			menu.GetItem(param, option, sizeof(option));

			// If the clear option was selected, clear the paint override.
			if (StrEqual(option, "clear"))
			{
				// Clear the paint override.
				TF2ItemPlugin_SetCosmeticSlotHalloweenFootsteps(client, slot, -1);

				// Rebuild the previous menu.
				DataPack data = new DataPack();
				data.WriteCell(client);
				data.WriteCell(slot);
				data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
				data.WriteString("rebuild_halloween");

				CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);

				return 0;
			}

			// Convert the option to an integer (footstep index).
			int footsteps = StringToInt(option);

			// Set the paint color override.
			TF2ItemPlugin_SetCosmeticSlotHalloweenFootsteps(client, slot, footsteps);

			// Rebuild the previous menu.
			DataPack data = new DataPack();
			data.WriteCell(client);
			data.WriteCell(slot);
			data.WriteCell(IsValidEdict(cosmetic) ? GetEntProp(cosmetic, Prop_Send, "m_iItemDefinitionIndex") : g_inventories[client][TF2_GetPlayerClassInt(client)][slot].itemDefIndex);
			data.WriteString("rebuild_halloween");

			CreateTimer(0.15, TF2ItemPlugin_Menus_HandleMenuRebuild, data, TIMER_FLAG_NO_MAPCHANGE);
		}
		case MenuAction_Cancel:
		{
			if (param == MenuCancel_ExitBack)
				// Render the previous menu.
				TF2ItemPlugin_Menus_HalloweenMenu(client, slot, cosmetic);
		}
	}

	return 0;
}

public Action OnClientSayCommand(int client, const char[] command, const char[] query)
{
	// Handle Any-Hat chat search first.
	if (g_bSearchingAnyHat[client])
	{
		g_bSearchingAnyHat[client] = false;
		char cleanQuery[64];
		strcopy(cleanQuery, sizeof(cleanQuery), query);
		TrimString(cleanQuery);
		StripQuotes(cleanQuery);
		AnyHat_RunSearch(client, g_iSearchingAnyHatSlot[client], cleanQuery, g_iSearchingAnyHatOrigDef[client]);
		return Plugin_Handled;
	}

	// Ignore non-searching players.
	if (!g_isSearchingForUnusual[client]) return Plugin_Continue;

	// Take the query and search for an Unusual effect with that name (or ID) (case-insensitive).
	StringMap unusualEffects[MAX_UNUSUAL_EFFECTS];

	int		  lastInsertedUnusualIndex = 0;
	for (int i = 0; i < MAX_UNUSUAL_EFFECTS; i++)
	{
		if (g_unusualEffects[i] == null) continue;

		// Obtain the unusual effect name.
		char unusualName[128];
		g_unusualEffects[i].GetString("name", unusualName, sizeof(unusualName));

		// Check if the Unusual effect name contains the query.
		if (StrContains(unusualName, query, false) != -1)
		{
			// Store the Unusual information on the global variable.
			unusualEffects[lastInsertedUnusualIndex] = new StringMap();

			int id									 = -1;
			g_unusualEffects[i].GetValue("id", id);

			unusualEffects[lastInsertedUnusualIndex].SetValue("id", id);
			unusualEffects[lastInsertedUnusualIndex].SetString("name", unusualName);

			lastInsertedUnusualIndex++;
		}
	}

	// Turn off the search status.
	g_isSearchingForUnusual[client] = false;

	// Fetch the DataPack from the global.
	DataPack data					= g_searchData[client];
	data.Reset();

	int slot = data.ReadCell(), cosmetic = data.ReadCell();

	// Clear the old DataPack.
	delete g_searchData[client];

	// Build and open the results menu with the result unusuals, then free temporary StringMaps.
	TF2ItemPlugin_Menus_UnusualMenu_SearchResults(client, slot, cosmetic, unusualEffects, lastInsertedUnusualIndex);
	for (int i = 0; i < lastInsertedUnusualIndex; i++)
		delete unusualEffects[i];

	return Plugin_Handled;
}

static float g_fUnusualSearchExpiresAt[MAXPLAYERS + 1];

public Action TF2ItemPlugin_UnusualSearchTimeoutHandler(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client <= 0 || !g_isSearchingForUnusual[client])
		return Plugin_Stop;
	if (GetGameTime() < g_fUnusualSearchExpiresAt[client] - 0.1)
		return Plugin_Stop;

	// Reset the player's search status and free DataPack.
	g_isSearchingForUnusual[client] = false;
	delete g_searchData[client];

	// Print a message to the player's chat to inform them of the timeout.
	if (IsClientInGame(client))
		CPrintToChat(client, "%s Your Unusual effect search has timed out.", PLUGIN_CHATTAG);

	return Plugin_Stop;
}