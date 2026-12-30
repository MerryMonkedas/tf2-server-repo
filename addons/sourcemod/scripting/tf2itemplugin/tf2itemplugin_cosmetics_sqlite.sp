#include <dbi>

/** Global database handle. */
Database		  g_db_cosmetics;

/** Global boolean that indicates if connection to the database was successful. */
bool			  g_isConnected;

/**
 * SQL schema for the cosmetics table
 */
static const char sqlite_schema_tf2itemplugin_cosmetics[2048] = 
    "CREATE TABLE IF NOT EXISTS tf2itemplugin_cosmetics (" ...
    "steam_id VARCHAR(64) NOT NULL," ...
    "class INTEGER NOT NULL," ...
    "slotId INTEGER NOT NULL," ...
    "isActiveOverride INTEGER NOT NULL," ...
    "itemDefIndex INTEGER NOT NULL," ...
    "unusualEffect INTEGER NOT NULL," ...
    "unusualOffsetZ REAL NOT NULL DEFAULT 0.0," ...
    "styleIndex INTEGER NOT NULL DEFAULT -1," ...
    "paintIsActiveOverride INTEGER NOT NULL," ...
    "paintIndex INTEGER NOT NULL," ...
    "paintColor1 INTEGER NOT NULL," ...
    "paintColor2 INTEGER NOT NULL," ...
    "halloweenIsActiveOverride INTEGER NOT NULL," ...
    "halloweenFootstepsIndex INTEGER NOT NULL," ...
    "halloweenFootsteps INTEGER NOT NULL," ...
    "halloweenVoiceModulation INTEGER NOT NULL," ...
    "PRIMARY KEY (steam_id, class, slotId)" ...
    ");";

public void TF2ItemPlugin_SQL_ConnectToDatabase(Database db, const char[] error, any data)
{
	// If no database object was found, preference saving is now disabled.
	if (db == null)
	{
		LogError("FATAL ERROR: Could not connect to SQLite database. Preference saving/loading will be disabled until a plugin reload is made.");
		g_isConnected = false;

		return;
	}

	// Establish the global database connection handle.
	g_db_cosmetics = db;
	g_isConnected  = true;

	// Make sure schemas are created and migrate existing tables to include unusualOffsetZ.
	g_db_cosmetics.Query(TF2ItemPlugin_SQLCallback_NullQueryResults, sqlite_schema_tf2itemplugin_cosmetics);
	g_db_cosmetics.Query(TF2ItemPlugin_SQLCallback_SilentMigration, "ALTER TABLE tf2itemplugin_cosmetics ADD COLUMN unusualOffsetZ REAL NOT NULL DEFAULT 0.0;");
	g_db_cosmetics.Query(TF2ItemPlugin_SQLCallback_SilentMigration, "ALTER TABLE tf2itemplugin_cosmetics ADD COLUMN styleIndex INTEGER NOT NULL DEFAULT -1;");

	// Load preferences for any players already connected (e.g. after a plugin reload).
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientConnected(i) && IsClientAuthorized(i) && !IsFakeClient(i) && !g_bCosmeticPrefsLoaded[i])
		{
			g_bIsOnDatabaseCooldown[i] = false;
			TF2ItemPlugin_InitializeInventory(i);
			TF2ItemPlugin_SQL_SearchPlayerPreferences(i);
		}
	}

	// Log the result.
	LogMessage("Connected successfully to database.");
}

public void TF2ItemPlugin_SQLCallback_NullQueryResults(Database db, DBResultSet results, const char[] error, any data)
{
	if (db == null || results == null)
	{
		LogError("Query has failed: \"%s\"", error);
		return;
	}

	LogMessage("Query has been executed successfully.");
}

public void TF2ItemPlugin_SQLCallback_SilentMigration(Database db, DBResultSet results, const char[] error, any data)
{
	// Ignore duplicate-column errors on already-migrated databases.
}

/**
 * Sends a query to obtain a player's saved preferences and loads them on memory.
 *
 * @param client The client ID to search for.
 *
 * @return void
 */
stock void TF2ItemPlugin_SQL_SearchPlayerPreferences(int client)
{
	// If the user is on cooldown, ignore the request.
	if (g_bIsOnDatabaseCooldown[client])
	{
		CPrintToChat(client, "%s You are currently on cooldown. Please wait a moment before trying again.", PLUGIN_CHATTAG);
		return;
	}

	if (!g_isConnected)
	{
		LogError("Database connection is not established. Ignoring search request.");
		return;
	}

	// Obtain the client's Steam2 ID.
	char steamId[64];
	GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));

	// Build a query to search for all the client's preferences.
	char query[512];
	g_db_cosmetics.Format(query, sizeof(query),
						  "SELECT * FROM tf2itemplugin_cosmetics WHERE steam_id = '%s'",
						  steamId);

	LogMessage("Searching for preferences for user %s", steamId);

	g_db_cosmetics.Query(TF2ItemPlugin_SQLCallback_PreferenceSearch, query, GetClientUserId(client));
}

public void TF2ItemPlugin_SQLCallback_PreferenceSearch(Database db, DBResultSet results, const char[] error, int userId)
{
	if (db == null || results == null)
	{
		LogError("Preference search query has failed: \"%s\"", error);
		return;
	}

	// Obtain the client entity ID.
	int client = GetClientOfUserId(userId);
	if (client <= 0 || !IsClientConnected(client))
		return;

	// If no results were found, mark loaded so future edits auto-save.
	if (!results.RowCount)
	{
		g_bCosmeticPrefsLoaded[client] = true;

		// If the user is in-game, notify them.
		if (IsClientInGame(client))
			CPrintToChat(client, "%s You have no saved preferences on this server.", PLUGIN_CHATTAG);

		return;
	}

	// Load every row into the corresponding slot.
	int activeCount = 0;
	while (results.FetchRow())
	{
		// Temporary variable to obtain field indices.
		int						   temp = 0;

		// Declare an inventory for this row, fully reset.
		TFInventory_Cosmetics_Slot inventory;
		inventory.Reset(true);

		inventory.client = client;

		// Build the instance.
		results.FieldNameToNum("class", temp);
		inventory.class = results.FetchInt(temp);

		results.FieldNameToNum("slotId", temp);
		inventory.slotId = results.FetchInt(temp);

		if (inventory.class < 1 || inventory.class > MAX_CLASSES || inventory.slotId < 0 || inventory.slotId >= MAX_COSMETICS)
			continue;

		results.FieldNameToNum("isActiveOverride", temp);
		inventory.isActiveOverride = view_as<bool>(results.FetchInt(temp));

		results.FieldNameToNum("itemDefIndex", temp);
		inventory.itemDefIndex = results.FetchInt(temp);

		results.FieldNameToNum("unusualEffect", temp);
		inventory.unusualEffect = results.FetchInt(temp);

		if (results.FieldNameToNum("unusualOffsetZ", temp))
			inventory.unusualOffsetZ = results.FetchFloat(temp);
		else
			inventory.unusualOffsetZ = 0.0;

		if (results.FieldNameToNum("styleIndex", temp))
			inventory.styleIndex = results.FetchInt(temp);
		else
			inventory.styleIndex = -1;

		results.FieldNameToNum("paintIsActiveOverride", temp);
		inventory.paint.isActiveOverride = view_as<bool>(results.FetchInt(temp));

		results.FieldNameToNum("paintIndex", temp);
		inventory.paint.paintIndex = results.FetchInt(temp);

		results.FieldNameToNum("paintColor1", temp);
		inventory.paint.paintColor1 = results.FetchInt(temp);

		results.FieldNameToNum("paintColor2", temp);
		inventory.paint.paintColor2 = results.FetchInt(temp);

		results.FieldNameToNum("halloweenIsActiveOverride", temp);
		inventory.halloween.isActiveOverride = view_as<bool>(results.FetchInt(temp));

		results.FieldNameToNum("halloweenFootstepsIndex", temp);
		inventory.halloween.halloweenFootstepsIndex = results.FetchInt(temp);

		results.FieldNameToNum("halloweenFootsteps", temp);
		inventory.halloween.halloweenFootsteps = results.FetchInt(temp);

		results.FieldNameToNum("halloweenVoiceModulation", temp);
		inventory.halloween.halloweenVoiceModulation			 = view_as<bool>(results.FetchInt(temp));

		// Keep itemDefIndex synced with Any-Hat swap if one is active for this slot.
		if (g_iAnyHatDef[client][inventory.class][inventory.slotId] > 0)
			inventory.itemDefIndex = g_iAnyHatDef[client][inventory.class][inventory.slotId];

		// Apply the inventory to the client.
		g_inventories[client][inventory.class][inventory.slotId] = inventory;
		if (inventory.isActiveOverride)
			activeCount++;
	}

	g_bCosmeticPrefsLoaded[client] = true;
	AnyHat_LoadClientCookies(client);

	if (IsClientInGame(client))
	{
		if (IsPlayerAlive(client) && !g_bCosmeticsModeBlocked)
		{
			TF2ItemPlugin_Cosmetics_RegenerateLoadout(client, false);
			CPrintToChat(client, "%s Loaded %d active cosmetic override(s) and refreshed your loadout.", PLUGIN_CHATTAG, activeCount);
		}
		else
		{
			CPrintToChat(client, "%s Loaded %d active cosmetic override(s). Changes will take effect on next respawn.", PLUGIN_CHATTAG, activeCount);
		}
	}

	LogMessage("Loaded %d preferences (%d active) for user %d", results.RowCount, activeCount, userId);
}

/**
 * Saves all current preferences for a client into the database.
 *
 * @param client The client ID to save preferences for.
 *
 * @return void
 */
stock void TF2ItemPlugin_SQL_SavePlayerPreferences(int client, bool silent = false)
{
	// If the user is on cooldown, ignore manual save requests.
	if (!silent && g_bIsOnDatabaseCooldown[client])
	{
		CPrintToChat(client, "%s You are currently on cooldown. Please wait a moment before trying again.", PLUGIN_CHATTAG);
		return;
	}

	if (!g_isConnected)
	{
		LogError("Database connection is not established. Ignoring save request.");
		return;
	}

	// Obtain the client's Steam2 ID.
	char steamId[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)) || steamId[0] == '\0')
		return;

	Transaction txn = new Transaction();
	char query[1024];
	g_db_cosmetics.Format(query, sizeof(query), "DELETE FROM tf2itemplugin_cosmetics WHERE steam_id = '%s'", steamId);
	txn.AddQuery(query);

	// Iterate over all 9 TF2 classes (1..9) and cosmetic slots (0..2).
	for (int class = 1; class <= MAX_CLASSES; class++)
	{
		for (int slot = 0; slot < MAX_COSMETICS; slot++)
		{
			// Obtain the inventory slot.
			TFInventory_Cosmetics_Slot inventory;
			inventory = g_inventories[client][class][slot];

			// Build a query to insert the client's preferences.
			g_db_cosmetics.Format(query, sizeof(query),
								  "INSERT INTO tf2itemplugin_cosmetics (steam_id, class, slotId, isActiveOverride, itemDefIndex, unusualEffect, unusualOffsetZ, styleIndex, paintIsActiveOverride, paintIndex, paintColor1, paintColor2, halloweenIsActiveOverride, halloweenFootstepsIndex, halloweenFootsteps, halloweenVoiceModulation) VALUES ('%s', %d, %d, %d, %d, %d, %.1f, %d, %d, %d, %d, %d, %d, %d, %d, %d)",
								  steamId, class, slot, inventory.isActiveOverride, inventory.itemDefIndex, inventory.unusualEffect, inventory.unusualOffsetZ, inventory.styleIndex, inventory.paint.isActiveOverride, inventory.paint.paintIndex, inventory.paint.paintColor1, inventory.paint.paintColor2, inventory.halloween.isActiveOverride, inventory.halloween.halloweenFootstepsIndex, inventory.halloween.halloweenFootsteps, inventory.halloween.halloweenVoiceModulation);

			txn.AddQuery(query);
		}
	}

	g_db_cosmetics.Execute(txn, TF2ItemPlugin_SQLCallback_TxnSuccess, TF2ItemPlugin_SQLCallback_TxnError);

	if (!silent)
	{
		// Enable their cooldown status.
		float cooldown					= g_cvar_cosmetics_databaseCooldown.FloatValue;
		g_bIsOnDatabaseCooldown[client] = (cooldown > -1.0);

		if (g_bIsOnDatabaseCooldown[client])
			CreateTimer(cooldown, TF2ItemPlugin_SQL_HandlePlayerCooldown, GetClientUserId(client));

		if (IsClientInGame(client))
			CPrintToChat(client, "%s Your preferences have been saved.", PLUGIN_CHATTAG);
	}
}

public void TF2ItemPlugin_SQLCallback_TxnSuccess(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData)
{
}

public void TF2ItemPlugin_SQLCallback_TxnError(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData)
{
	LogError("Cosmetics save transaction failed at query %d: \"%s\"", failIndex, error);
}

/**
 * Deletes all saved preferences for a client from the database.
 *
 * @param client The client ID to delete preferences for.
 *
 * @return void
 */
stock void TF2ItemPlugin_SQL_DeletePlayerPreferences(int client, bool silent = false)
{
	if (!g_isConnected)
	{
		LogError("Database connection is not established. Ignoring delete request.");
		return;
	}

	// Create a query string to delete all preferences for this user.
	char steamId[64];
	GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));

	char query[512];
	g_db_cosmetics.Format(query, sizeof(query),
						  "DELETE FROM tf2itemplugin_cosmetics WHERE steam_id = '%s'",
						  steamId);

	LogMessage("Deleting preferences for user %s", steamId);

	g_db_cosmetics.Query(TF2ItemPlugin_SQLCallback_NullQueryResults, query, client);

	// Enable their cooldown status.
	float cooldown					= g_cvar_cosmetics_databaseCooldown.FloatValue;
	g_bIsOnDatabaseCooldown[client] = (cooldown > -1.0);

	if (g_bIsOnDatabaseCooldown[client])
		CreateTimer(cooldown, TF2ItemPlugin_SQL_HandlePlayerCooldown, GetClientUserId(client));

	if (IsClientInGame(client) && !silent)
		CPrintToChat(client, "%s Your preferences have been deleted.", PLUGIN_CHATTAG);
}

/**
 * Handles the end of a cooldown for a client.
 */
public Action TF2ItemPlugin_SQL_HandlePlayerCooldown(Handle timer, int userId)
{
	// Obtain the client entity ID.
	int client						= GetClientOfUserId(userId);
	if (client <= 0)
		return Plugin_Stop;

	// Disable the cooldown status.
	g_bIsOnDatabaseCooldown[client] = false;

	return Plugin_Stop;
}
