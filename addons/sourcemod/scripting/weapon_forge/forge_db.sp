// =========================================================================
// SQLite Community Recipes
// =========================================================================

void InitDatabase()
{
	Database.Connect(SQL_OnDatabaseConnect, "storage-local");
}

public void SQL_OnDatabaseConnect(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("[Weapon Forge] Failed to connect to storage-local SQLite DB: %s", error);
		return;
	}

	g_hDB = db;

	char query[1024];
	Format(query, sizeof(query),
		"CREATE TABLE IF NOT EXISTS weapon_forge_recipes ("
		... "id INTEGER PRIMARY KEY AUTOINCREMENT, "
		... "name TEXT NOT NULL, "
		... "author_name TEXT NOT NULL, "
		... "author_steamid TEXT NOT NULL, "
		... "uses INTEGER DEFAULT 0, "
		... "proj_type INTEGER DEFAULT 0, "
		... "dmg_mult REAL DEFAULT 1.0, "
		... "fire_rate REAL DEFAULT 1.0, "
		... "clip_mult REAL DEFAULT 1.0, "
		... "reload_mult REAL DEFAULT 1.0, "
		... "blast_mult REAL DEFAULT 1.0, "
		... "proj_speed REAL DEFAULT 1.0, "
		... "kb_mode INTEGER DEFAULT 0, "
		... "lifesteal INTEGER DEFAULT 0, "
		... "onhit_effect INTEGER DEFAULT 0, "
		... "homing INTEGER DEFAULT 0, "
		... "created_at INTEGER DEFAULT 0"
		... ");");

	g_hDB.Query(SQL_OnGenericResult, query);
	// Safe schema migrations for existing DBs
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN homing INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spread_mult REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN no_falloff INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN pellets_mult REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN ability INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN melee_range REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN ammo_on_hit INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_defindex INTEGER DEFAULT -1;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_classname TEXT DEFAULT '';");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_wepname TEXT DEFAULT '';");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN special_stat REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN proj_model INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN perk INTEGER DEFAULT 0;");

	char autoQuery[1024];
	Format(autoQuery, sizeof(autoQuery),
		"CREATE TABLE IF NOT EXISTS weapon_forge_autosave ("
		... "steamid TEXT NOT NULL, "
		... "slot INTEGER NOT NULL, "
		... "active INTEGER DEFAULT 0, "
		... "proj_type INTEGER DEFAULT 0, "
		... "dmg_mult REAL DEFAULT 1.0, "
		... "fire_rate REAL DEFAULT 1.0, "
		... "clip_mult REAL DEFAULT 1.0, "
		... "reload_mult REAL DEFAULT 1.0, "
		... "blast_mult REAL DEFAULT 1.0, "
		... "proj_speed REAL DEFAULT 1.0, "
		... "kb_mode INTEGER DEFAULT 0, "
		... "lifesteal INTEGER DEFAULT 0, "
		... "onhit_effect INTEGER DEFAULT 0, "
		... "homing INTEGER DEFAULT 0, "
		... "spread_mult REAL DEFAULT 1.0, "
		... "no_falloff INTEGER DEFAULT 0, "
		... "pellets_mult REAL DEFAULT 1.0, "
		... "ability INTEGER DEFAULT 0, "
		... "PRIMARY KEY (steamid, slot)"
		... ");");
	g_hDB.Query(SQL_OnGenericResult, autoQuery);
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN ability INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN melee_range REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN ammo_on_hit INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN special_stat REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN proj_model INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN perk INTEGER DEFAULT 0;");

	char personalQuery[1024];
	Format(personalQuery, sizeof(personalQuery),
		"CREATE TABLE IF NOT EXISTS weapon_forge_personal_slots ("
		... "steamid TEXT NOT NULL, "
		... "save_slot INTEGER NOT NULL, "
		... "label TEXT NOT NULL, "
		... "proj_type INTEGER DEFAULT 0, "
		... "dmg_mult REAL DEFAULT 1.0, "
		... "fire_rate REAL DEFAULT 1.0, "
		... "clip_mult REAL DEFAULT 1.0, "
		... "reload_mult REAL DEFAULT 1.0, "
		... "blast_mult REAL DEFAULT 1.0, "
		... "proj_speed REAL DEFAULT 1.0, "
		... "kb_mode INTEGER DEFAULT 0, "
		... "lifesteal INTEGER DEFAULT 0, "
		... "ammo_on_hit INTEGER DEFAULT 0, "
		... "onhit_effect INTEGER DEFAULT 0, "
		... "homing INTEGER DEFAULT 0, "
		... "spread_mult REAL DEFAULT 1.0, "
		... "no_falloff INTEGER DEFAULT 0, "
		... "pellets_mult REAL DEFAULT 1.0, "
		... "ability INTEGER DEFAULT 0, "
		... "melee_range REAL DEFAULT 1.0, "
		... "special_stat REAL DEFAULT 1.0, "
		... "proj_model INTEGER DEFAULT 0, "
		... "perk INTEGER DEFAULT 0, "
		... "PRIMARY KEY (steamid, save_slot)"
		... ");");
	g_hDB.Query(SQL_OnGenericResult, personalQuery);

	// Restore autosaved forge loadouts for any players already connected on late load
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i) && !IsFakeClient(i))
			LoadClientForgeAutosave(i);
	}
}

void SaveClientForgeSlot(int client, int slot)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;
	if (slot < 0 || slot >= MAX_SLOTS)
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char query[1024];
	Format(query, sizeof(query),
		"INSERT OR REPLACE INTO weapon_forge_autosave "
		... "(steamid, slot, active, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk) "
		... "VALUES ('%s', %d, %d, %d, %.2f, %.2f, %.2f, %.2f, %.2f, %.2f, %d, %d, %d, %d, %d, %.2f, %d, %.2f, %d, %.2f, %.2f, %d, %d);",
		escSteam, slot, r.active ? 1 : 0, r.projType, r.dmgMult, r.fireRate, r.clipMult, r.reloadMult, r.blastMult, r.projSpeed,
		r.kbMode, r.lifesteal, r.ammoOnHit, r.onHitEffect, r.homing ? 1 : 0, r.spreadMult, r.noFalloff ? 1 : 0, r.pelletsMult, r.ability, r.meleeRange, r.specialStat, r.projModel, r.perk);

	g_hDB.Query(SQL_OnGenericResult, query);
}

void SaveAllClientForgeSlots(int client)
{
	for (int s = 0; s < MAX_SLOTS; s++)
		SaveClientForgeSlot(client, s);
}

void LoadClientForgeAutosave(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[512];
	Format(query, sizeof(query),
		"SELECT slot, active, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk "
		... "FROM weapon_forge_autosave WHERE steamid = '%s';", escSteam);

	g_hDB.Query(SQL_OnLoadAutosave, query, GetClientUserId(client));
}

public void SQL_OnLoadAutosave(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	bool restoredAny = false;
	while (results.FetchRow())
	{
		int slot = results.FetchInt(0);
		if (slot < 0 || slot >= MAX_SLOTS)
			continue;

		bool active = (results.FetchInt(1) != 0);
		if (!active)
			continue;

		ForgeRecipe r;
		ResetRecipe(r);
		r.active = true;
		r.projType = SanitizeProjType(results.FetchInt(2));
		r.dmgMult = results.FetchFloat(3);
		r.fireRate = results.FetchFloat(4);
		r.clipMult = results.FetchFloat(5);
		r.reloadMult = results.FetchFloat(6);
		r.blastMult = results.FetchFloat(7);
		r.projSpeed = results.FetchFloat(8);
		r.kbMode = results.FetchInt(9);
		r.lifesteal = results.FetchInt(10);
		r.ammoOnHit = results.FetchInt(11);
		r.onHitEffect = results.FetchInt(12);
		r.homing = (results.FetchInt(13) != 0) && IsVipOrAdmin(client);
		r.spreadMult = results.FetchFloat(14);
		r.noFalloff = (results.FetchInt(15) != 0);
		r.pelletsMult = results.FetchFloat(16);
		if (r.pelletsMult < 0.5)
			r.pelletsMult = 1.0;
		r.ability = results.FetchInt(17);
		r.meleeRange = results.FetchFloat(18);
		if (r.meleeRange < 0.5)
			r.meleeRange = 1.0;
		r.specialStat = (results.FieldCount > 19 && !results.IsFieldNull(19)) ? results.FetchFloat(19) : 1.0;
		if (r.specialStat < 0.5)
			r.specialStat = 1.0;
		r.projModel = (results.FieldCount > 20 && !results.IsFieldNull(20)) ? results.FetchInt(20) : 0;
		r.perk = (results.FieldCount > 21 && !results.IsFieldNull(21)) ? results.FetchInt(21) : 0;

		g_ClientForge[client][slot] = r;
		restoredAny = true;
	}

	if (restoredAny && IsForgeAllowed(client, false))
	{
		if (IsPlayerAlive(client))
		{
			for (int s = 0; s < MAX_SLOTS; s++)
			{
				if (g_ClientForge[client][s].active)
					ApplyForgeToSlot(client, s);
			}
		}
		PrintToChat(client, "%s Restored your autosaved Weapon Forge loadout! Use \x03!forgereset\x01 to clear.", FORGE_TAG);
	}
}

public void SQL_OnSilentMigration(Database db, DBResultSet results, const char[] error, any data)
{
	// Ignore duplicate column name errors on already-migrated DBs
}

public void SQL_OnGenericResult(Database db, DBResultSet results, const char[] error, any data)
{
	if (error[0] != '\0')
	{
		LogError("[Weapon Forge] SQL error: %s", error);
	}
}

public void SQL_OnPublishRecipe(Database db, DBResultSet results, const char[] error, DataPack dp)
{
	dp.Reset();
	int client = GetClientOfUserId(dp.ReadCell());
	char recipeName[64];
	dp.ReadString(recipeName, sizeof(recipeName));
	delete dp;

	if (error[0] != '\0')
	{
		LogError("[Weapon Forge] Failed to publish recipe: %s", error);
		if (client > 0 && IsClientInGame(client))
			PrintToChat(client, "%s Failed to publish recipe (database error).", FORGE_TAG);
		return;
	}

	if (client > 0 && IsClientInGame(client))
	{
		PrintToChatAll("%s \x03%N\x01 published a new weapon recipe: \x03%s\x01! Type \x03!forge\x01 to try it.", FORGE_TAG, client, recipeName);
		#if defined _forge_economy_included
		if (LibraryExists("forge_economy"))
		{
			Forge_AddCredits(client, 100, "Published Forge Recipe");
			Forge_AddXP(client, 75);
		}
		#endif
	}
}

int g_iCommunityFilter[MAXPLAYERS + 1]; // 0 = All, 1 = My Recipes, 2 = Other Players' Recipes

void ShowCommunityRecipes(int client)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	int mode = g_iCommunityFilter[client];
	char query[384];

	if (g_sCommunitySearch[client][0] != '\0')
	{
		char escSearch[128];
		g_hDB.Escape(g_sCommunitySearch[client], escSearch, sizeof(escSearch));
		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes WHERE name LIKE '%%%s%%' OR author_name LIKE '%%%s%%' ORDER BY uses DESC, id DESC LIMIT 40;",
			escSearch, escSearch);
	}
	else if (mode == 2 || mode == 3)
	{
		char steamId[32], escSteam[64];
		GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));
		g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes WHERE author_steamid %s '%s' ORDER BY uses DESC, id DESC LIMIT 40;",
			(mode == 2) ? "=" : "!=", escSteam);
	}
	else if (mode == 1)
	{
		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes ORDER BY id DESC LIMIT 40;");
	}
	else
	{
		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes ORDER BY uses DESC, id DESC LIMIT 40;");
	}

	g_hDB.Query(SQL_OnListRecipes, query, GetClientUserId(client));
}

public void SQL_OnListRecipes(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (error[0] != '\0' || results == null)
	{
		PrintToChat(client, "%s Could not load community recipes.", FORGE_TAG);
		return;
	}

	int mode = g_iCommunityFilter[client];
	char filterLabel[32];
	switch (mode)
	{
		case 1:  strcopy(filterLabel, sizeof(filterLabel), "Newest First");
		case 2:  strcopy(filterLabel, sizeof(filterLabel), "My Recipes Only");
		case 3:  strcopy(filterLabel, sizeof(filterLabel), "Other Players Only");
		default: strcopy(filterLabel, sizeof(filterLabel), "Most Popular");
	}

	Menu menu = new Menu(Handler_CommunityList);
	if (g_sCommunitySearch[client][0] != '\0')
		menu.SetTitle("Community Weapon Recipes\nSearch: \"%s\"", g_sCommunitySearch[client]);
	else
		menu.SetTitle("Community Weapon Recipes\nSort/Filter: %s", filterLabel);

	if (g_sCommunitySearch[client][0] != '\0')
	{
		menu.AddItem("clear_search", "[Clear Search Filter]");
	}
	else
	{
		char toggleLine[80];
		Format(toggleLine, sizeof(toggleLine), "[Sort/Filter: %s] (Click to Switch)", filterLabel);
		menu.AddItem("toggle_filter", toggleLine);
	}
	menu.AddItem("search_prompt", "[Search by Name or Author...]");

	if (results.RowCount == 0)
	{
		menu.AddItem("empty", "(No recipes match this filter)", ITEMDRAW_DISABLED);
	}
	else
	{
		char idStr[16], name[64], author[48], line[128];
		while (results.FetchRow())
		{
			int id = results.FetchInt(0);
			results.FetchString(1, name, sizeof(name));
			results.FetchString(2, author, sizeof(author));
			int uses = results.FetchInt(3);

			IntToString(id, idStr, sizeof(idStr));
			Format(line, sizeof(line), "#%d %s by %s (%d uses)", id, name, author, uses);
			menu.AddItem(idStr, line);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CommunityList(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || g_hDB == null)
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char idStr[16];
	menu.GetItem(item, idStr, sizeof(idStr));
	if (StrEqual(idStr, "toggle_filter"))
	{
		g_iCommunityFilter[client] = (g_iCommunityFilter[client] + 1) % 4;
		ShowCommunityRecipes(client);
		return 0;
	}
	if (StrEqual(idStr, "clear_search"))
	{
		g_sCommunitySearch[client][0] = '\0';
		ShowCommunityRecipes(client);
		return 0;
	}
	if (StrEqual(idStr, "search_prompt"))
	{
		g_fSearchPromptUntil[client] = GetGameTime() + 20.0;
		PrintToChat(client, "%s Type a \x07FFD700recipe name or author\x01 in chat within 20s to search (or \x03cancel\x01).", FORGE_TAG);
		return 0;
	}

	int id = StringToInt(idStr);

	char query[448];
	Format(query, sizeof(query),
		"SELECT name, author_name, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, spec_defindex, spec_classname, spec_wepname, special_stat, proj_model, perk "
		... "FROM weapon_forge_recipes WHERE id = %d;", id);

	DataPack dp = new DataPack();
	dp.WriteCell(GetClientUserId(client));
	dp.WriteCell(id);
	g_hDB.Query(SQL_OnLoadRecipe, query, dp);
	return 0;
}

void FinalizeCommunityRecipeEquip(int client, bool equipSpecWeapon)
{
	if (!g_PendingChoice[client].valid || !IsClientInGame(client))
		return;

	PendingRecipeChoice ch;
	ch = g_PendingChoice[client];
	g_PendingChoice[client].valid = false;

	int slot = g_iEditSlot[client];

	if (equipSpecWeapon && ch.specDefIndex > 0 && ch.specClassname[0] != '\0' && g_bHasTF2Items && IsPlayerAlive(client)
		&& IsSpecWeaponCompatibleWithClient(client, ch.specDefIndex, ch.specClassname))
	{
		// Always equip the specified weapon into its TRUE loadout slot (Primary/Secondary/Melee)
		// and ONLY when natively compatible with the player's current class (prevents cross-class crashes!)
		slot = ResolveSpecWeaponSlot(client, ch.specDefIndex, slot);
		g_iEditSlot[client] = slot;

		ch.recipe.specDefIndex = ch.specDefIndex;
		strcopy(ch.recipe.specClassname, sizeof(ch.recipe.specClassname), ch.specClassname);
		GiveForgeSpecWeapon(client, slot, ch.specDefIndex, ch.specClassname, true);
	}
	else
	{
		ch.recipe.specDefIndex = -1;
		ch.recipe.specClassname[0] = '\0';
	}

	g_ClientForge[client][slot] = ch.recipe;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	char upd[128];
	Format(upd, sizeof(upd), "UPDATE weapon_forge_recipes SET uses = uses + 1 WHERE id = %d;", ch.recipeId);
	g_hDB.Query(SQL_OnGenericResult, upd);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	if (ch.hadHoming && !ch.recipe.homing)
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot! (Homing disabled: VIP+ only)", FORGE_TAG, ch.name, ch.author, slotName);
	else if (ch.specDefIndex <= 0)
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot! (No specified weapon for this build)", FORGE_TAG, ch.name, ch.author, slotName);
	else
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot!", FORGE_TAG, ch.name, ch.author, slotName);
	ShowForgeMainMenu(client);
}

public int Handler_SpecWeaponPrompt(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (IsClientInGame(client))
		{
			g_PendingChoice[client].valid = false;
			if (item == MenuCancel_ExitBack)
				ShowCommunityRecipes(client);
		}
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[8];
	menu.GetItem(item, info, sizeof(info));
	FinalizeCommunityRecipeEquip(client, StrEqual(info, "yes"));
	return 0;
}

public void SQL_OnLoadRecipe(Database db, DBResultSet results, const char[] error, DataPack dp)
{
	dp.Reset();
	int client = GetClientOfUserId(dp.ReadCell());
	int id = dp.ReadCell();
	delete dp;

	if (client <= 0 || !IsClientInGame(client) || results == null || !results.FetchRow())
		return;

	if (!IsForgeAllowed(client, true))
		return;

	char name[64], author[48], specCls[64], specWepName[64];
	results.FetchString(0, name, sizeof(name));
	results.FetchString(1, author, sizeof(author));

	ForgeRecipe r;
	ResetRecipe(r);
	r.active = true;
	r.projType = SanitizeProjType(results.FetchInt(2));
	r.dmgMult = results.FetchFloat(3);
	r.fireRate = results.FetchFloat(4);
	r.clipMult = results.FetchFloat(5);
	r.reloadMult = results.FetchFloat(6);
	r.blastMult = results.FetchFloat(7);
	r.projSpeed = results.FetchFloat(8);
	r.kbMode = results.FetchInt(9);
	r.lifesteal = results.FetchInt(10);
	r.ammoOnHit = results.FetchInt(11);
	r.onHitEffect = results.FetchInt(12);
	bool hadHoming = (results.FetchInt(13) != 0);
	r.homing = hadHoming && IsVipOrAdmin(client);
	r.spreadMult = results.FetchFloat(14);
	r.noFalloff = (results.FetchInt(15) != 0);
	r.pelletsMult = results.FetchFloat(16);
	if (r.pelletsMult < 0.5)
		r.pelletsMult = 1.0;
	r.ability = results.FetchInt(17);
	r.meleeRange = results.FetchFloat(18);
	if (r.meleeRange < 0.5)
		r.meleeRange = 1.0;
	int specDef = (results.FieldCount > 19 && !results.IsFieldNull(19)) ? results.FetchInt(19) : -1;
	specCls[0] = '\0';
	specWepName[0] = '\0';
	if (results.FieldCount > 20 && !results.IsFieldNull(20))
		results.FetchString(20, specCls, sizeof(specCls));
	if (results.FieldCount > 21 && !results.IsFieldNull(21))
		results.FetchString(21, specWepName, sizeof(specWepName));
	r.specialStat = (results.FieldCount > 22 && !results.IsFieldNull(22)) ? results.FetchFloat(22) : 1.0;
	if (r.specialStat < 0.5)
		r.specialStat = 1.0;
	r.projModel = (results.FieldCount > 23 && !results.IsFieldNull(23)) ? results.FetchInt(23) : 0;
	r.perk = (results.FieldCount > 24 && !results.IsFieldNull(24)) ? results.FetchInt(24) : 0;

	g_PendingChoice[client].valid = true;
	g_PendingChoice[client].recipeId = id;
	strcopy(g_PendingChoice[client].name, sizeof(g_PendingChoice[].name), name);
	strcopy(g_PendingChoice[client].author, sizeof(g_PendingChoice[].author), author);
	g_PendingChoice[client].hadHoming = hadHoming;
	g_PendingChoice[client].specDefIndex = specDef;
	strcopy(g_PendingChoice[client].specClassname, sizeof(g_PendingChoice[].specClassname), specCls);
	strcopy(g_PendingChoice[client].specWepName, sizeof(g_PendingChoice[].specWepName), specWepName[0] ? specWepName : specCls);
	g_PendingChoice[client].recipe = r;

	if (specDef > 0 && specCls[0] != '\0' && g_bHasTF2Items)
	{
		bool compatible = IsSpecWeaponCompatibleWithClient(client, specDef, specCls);
		Menu menu = new Menu(Handler_SpecWeaponPrompt);
		if (compatible)
		{
			menu.SetTitle("%s (by %s)\nSpecified Weapon: %s\n\nUse the weapon specified for this build?", name, author, g_PendingChoice[client].specWepName);
			char yesLine[96];
			Format(yesLine, sizeof(yesLine), "Yes — Equip %s + Forge Stats", g_PendingChoice[client].specWepName);
			menu.AddItem("yes", yesLine);
		}
		else
		{
			menu.SetTitle("%s (by %s)\nSpecified Weapon: %s (different class)\n\nSwitch to the matching class to equip that weapon, or apply the Forge stats to your current weapon:", name, author, g_PendingChoice[client].specWepName);
			char disLine[96];
			Format(disLine, sizeof(disLine), "Equip %s [Switch to matching class first]", g_PendingChoice[client].specWepName);
			menu.AddItem("yes", disLine, ITEMDRAW_DISABLED);
		}
		menu.AddItem("no", "Apply Forge Stats to My Current Weapon");
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	FinalizeCommunityRecipeEquip(client, false);
}

// =========================================================================
// Manage My Published Recipes (Equip / Update / Delete Own Builds)
// =========================================================================

int g_iManageRecipeId[MAXPLAYERS + 1];
char g_sManageRecipeName[MAXPLAYERS + 1][64];

void ShowMyPublishedRecipes(int client)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[256];
	Format(query, sizeof(query),
		"SELECT id, name, uses FROM weapon_forge_recipes WHERE author_steamid = '%s' ORDER BY id DESC LIMIT 40;",
		escSteam);
	g_hDB.Query(SQL_OnListMyRecipes, query, GetClientUserId(client));
}

public void SQL_OnListMyRecipes(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (error[0] != '\0' || results == null)
	{
		PrintToChat(client, "%s Could not load your published recipes.", FORGE_TAG);
		return;
	}

	Menu menu = new Menu(Handler_MyPublishedList);
	menu.SetTitle("Manage My Published Recipes");

	if (results.RowCount == 0)
	{
		menu.AddItem("empty", "(You haven't published any recipes yet — use !forgepublish <name>)", ITEMDRAW_DISABLED);
	}
	else
	{
		char idStr[16], name[64], line[128];
		while (results.FetchRow())
		{
			int id = results.FetchInt(0);
			results.FetchString(1, name, sizeof(name));
			int uses = results.FetchInt(2);

			IntToString(id, idStr, sizeof(idStr));
			Format(line, sizeof(line), "#%d %s (%d uses)", id, name, uses);
			menu.AddItem(idStr, line);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_MyPublishedList(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char idStr[16], disp[128];
	menu.GetItem(item, idStr, sizeof(idStr), _, disp, sizeof(disp));
	int id = StringToInt(idStr);
	if (id <= 0)
		return 0;

	g_iManageRecipeId[client] = id;
	strcopy(g_sManageRecipeName[client], sizeof(g_sManageRecipeName[]), disp);

	Menu act = new Menu(Handler_ManageRecipeAction);
	act.SetTitle("Manage Recipe: %s", disp);
	act.AddItem("equip",  "Equip This Recipe");
	act.AddItem("update", "Update With My Current Active Weapon Forge");
	act.AddItem("delete", "Delete This Published Recipe");
	act.ExitBackButton = true;
	act.Display(client, MENU_TIME_FOREVER);
	return 0;
}

public int Handler_ManageRecipeAction(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowMyPublishedRecipes(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || g_hDB == null)
		return 0;

	int id = g_iManageRecipeId[client];
	if (id <= 0)
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return 0;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	if (StrEqual(info, "equip"))
	{
		if (!IsForgeAllowed(client, true))
			return 0;

		char query[448];
		Format(query, sizeof(query),
			"SELECT name, author_name, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, spec_defindex, spec_classname, spec_wepname, special_stat, proj_model, perk "
			... "FROM weapon_forge_recipes WHERE id = %d;", id);

		DataPack dp = new DataPack();
		dp.WriteCell(GetClientUserId(client));
		dp.WriteCell(id);
		g_hDB.Query(SQL_OnLoadRecipe, query, dp);
	}
	else if (StrEqual(info, "update"))
	{
		int slot = GetActiveWeaponSlot(client);
		if (!g_ClientForge[client][slot].active)
		{
			PrintToChat(client, "%s Your active weapon has no active Forge modifiers to save. Customize it first!", FORGE_TAG);
			ShowMyPublishedRecipes(client);
			return 0;
		}

		PromptPublishWithWeaponChoice(client, id, slot, g_sManageRecipeName[client]);
		return 0;
	}
	else if (StrEqual(info, "delete"))
	{
		char query[192];
		Format(query, sizeof(query),
			"DELETE FROM weapon_forge_recipes WHERE id = %d AND author_steamid = '%s';",
			id, escSteam);
		g_hDB.Query(SQL_OnGenericResult, query);
		PrintToChat(client, "%s Deleted your published recipe \x03%s\x01.", FORGE_TAG, g_sManageRecipeName[client]);
		ShowMyPublishedRecipes(client);
	}

	return 0;
}

// =========================================================================
// Phase 3: Private Personal Save Slots (5 Slots) & !forgeinspect
// =========================================================================

void ShowPersonalSlotsMenu(int client)
{
	if (g_hDB == null || !IsClientAuthorized(client))
	{
		PrintToChat(client, "%s Personal save slots database is not ready yet.", FORGE_TAG);
		return;
	}

	char steamId[32], escSteam[64], query[256];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	Format(query, sizeof(query),
		"SELECT save_slot, label FROM weapon_forge_personal_slots WHERE steamid = '%s' ORDER BY save_slot ASC;",
		escSteam);
	g_hDB.Query(SQL_OnListPersonalSlots, query, GetClientUserId(client));
}

public void SQL_OnListPersonalSlots(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	char labels[MAX_PERSONAL_SLOTS][64];
	for (int s = 0; s < MAX_PERSONAL_SLOTS; s++)
		strcopy(labels[s], sizeof(labels[]), "(Empty Slot)");

	if (error[0] == '\0' && results != null)
	{
		while (results.FetchRow())
		{
			int s = results.FetchInt(0);
			if (s >= 0 && s < MAX_PERSONAL_SLOTS)
				results.FetchString(1, labels[s], sizeof(labels[]));
		}
	}

	Menu menu = new Menu(Handler_PersonalSlotsList);
	menu.SetTitle("My Private Personal Save Slots\nSelect a slot to Load, Save, or Clear:");
	menu.ExitBackButton = true;

	char key[8], line[96];
	for (int s = 0; s < MAX_PERSONAL_SLOTS; s++)
	{
		IntToString(s, key, sizeof(key));
		FormatEx(line, sizeof(line), "Slot %d: %s", s + 1, labels[s]);
		menu.AddItem(key, line);
	}
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_PersonalSlotsList(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char key[8];
	menu.GetItem(item, key, sizeof(key));
	int saveSlot = StringToInt(key);
	if (saveSlot < 0 || saveSlot >= MAX_PERSONAL_SLOTS)
		return 0;

	g_iPersonalSlotSelected[client] = saveSlot;

	Menu sub = new Menu(Handler_PersonalSlotAction);
	sub.SetTitle("Personal Save Slot #%d", saveSlot + 1);
	sub.ExitBackButton = true;
	sub.AddItem("load",  "Load into My Active Weapon");
	sub.AddItem("save",  "Save My Active Weapon Here");
	sub.AddItem("clear", "Clear This Slot");
	sub.Display(client, MENU_TIME_FOREVER);
	return 0;
}

public int Handler_PersonalSlotAction(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		ShowPersonalSlotsMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || g_hDB == null)
		return 0;

	int saveSlot = g_iPersonalSlotSelected[client];
	char info[16], steamId[32], escSteam[64];
	menu.GetItem(item, info, sizeof(info));
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return 0;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	if (StrEqual(info, "save"))
	{
		int editSlot = g_iEditSlot[client];
		if (!g_ClientForge[client][editSlot].active)
		{
			PrintToChat(client, "%s Customize your weapon first before saving it to a slot!", FORGE_TAG);
			ShowPersonalSlotsMenu(client);
			return 0;
		}
		char slotTitle[64], escLabel[128];
		GetSlotWeaponDisplayTitle(client, editSlot, slotTitle, sizeof(slotTitle));
		g_hDB.Escape(slotTitle, escLabel, sizeof(escLabel));

		ForgeRecipe r;
		r = g_ClientForge[client][editSlot];

		char query[1024];
		Format(query, sizeof(query),
			"INSERT OR REPLACE INTO weapon_forge_personal_slots "
			... "(steamid, save_slot, label, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk) "
			... "VALUES ('%s', %d, '%s', %d, %.2f, %.2f, %.2f, %.2f, %.2f, %.2f, %d, %d, %d, %d, %d, %.2f, %d, %.2f, %d, %.2f, %.2f, %d, %d);",
			escSteam, saveSlot, escLabel, r.projType, r.dmgMult, r.fireRate, r.clipMult, r.reloadMult, r.blastMult, r.projSpeed,
			r.kbMode, r.lifesteal, r.ammoOnHit, r.onHitEffect, r.homing ? 1 : 0, r.spreadMult, r.noFalloff ? 1 : 0, r.pelletsMult, r.ability, r.meleeRange, r.specialStat, r.projModel, r.perk);
		g_hDB.Query(SQL_OnGenericResult, query);
		PrintToChat(client, "%s Saved \x03%s\x01 to \x07FFD700Personal Slot #%d\x01!", FORGE_TAG, slotTitle, saveSlot + 1);
		ShowPersonalSlotsMenu(client);
	}
	else if (StrEqual(info, "load"))
	{
		char query[512];
		Format(query, sizeof(query),
			"SELECT label, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk "
			... "FROM weapon_forge_personal_slots WHERE steamid = '%s' AND save_slot = %d;",
			escSteam, saveSlot);
		g_hDB.Query(SQL_OnLoadPersonalSlot, query, GetClientUserId(client));
	}
	else if (StrEqual(info, "clear"))
	{
		char query[192];
		Format(query, sizeof(query),
			"DELETE FROM weapon_forge_personal_slots WHERE steamid = '%s' AND save_slot = %d;",
			escSteam, saveSlot);
		g_hDB.Query(SQL_OnGenericResult, query);
		PrintToChat(client, "%s Cleared \x07FFD700Personal Slot #%d\x01.", FORGE_TAG, saveSlot + 1);
		ShowPersonalSlotsMenu(client);
	}
	return 0;
}

public void SQL_OnLoadPersonalSlot(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (error[0] != '\0' || results == null || !results.FetchRow())
	{
		PrintToChat(client, "%s That personal save slot is empty.", FORGE_TAG);
		ShowPersonalSlotsMenu(client);
		return;
	}

	int slot = g_iEditSlot[client];
	char label[64];
	results.FetchString(0, label, sizeof(label));

	ResetRecipe(g_ClientForge[client][slot]);
	g_ClientForge[client][slot].active       = true;
	g_ClientForge[client][slot].projType     = results.FetchInt(1);
	g_ClientForge[client][slot].dmgMult      = results.FetchFloat(2);
	g_ClientForge[client][slot].fireRate     = results.FetchFloat(3);
	g_ClientForge[client][slot].clipMult     = results.FetchFloat(4);
	g_ClientForge[client][slot].reloadMult   = results.FetchFloat(5);
	g_ClientForge[client][slot].blastMult    = results.FetchFloat(6);
	g_ClientForge[client][slot].projSpeed    = results.FetchFloat(7);
	g_ClientForge[client][slot].kbMode       = results.FetchInt(8);
	g_ClientForge[client][slot].lifesteal    = results.FetchInt(9);
	g_ClientForge[client][slot].ammoOnHit    = results.FetchInt(10);
	g_ClientForge[client][slot].onHitEffect  = results.FetchInt(11);
	g_ClientForge[client][slot].homing       = (results.FetchInt(12) != 0);
	g_ClientForge[client][slot].spreadMult   = results.FetchFloat(13);
	g_ClientForge[client][slot].noFalloff    = (results.FetchInt(14) != 0);
	g_ClientForge[client][slot].pelletsMult  = results.FetchFloat(15);
	g_ClientForge[client][slot].ability      = results.FetchInt(16);
	g_ClientForge[client][slot].meleeRange   = results.FetchFloat(17);
	g_ClientForge[client][slot].specialStat  = results.FetchFloat(18);
	g_ClientForge[client][slot].projModel    = results.FetchInt(19);
	g_ClientForge[client][slot].perk         = results.FetchInt(20);

	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);
	PrintToChat(client, "%s Loaded personal build \x07FFD700%s\x01!", FORGE_TAG, label);
	ShowForgeMainMenu(client);
}

public Action Command_ForgeInspect(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsForgeAllowed(client, true))
		return Plugin_Handled;

	if (args < 1)
	{
		ShowInspectPlayerPicker(client);
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	int target = FindTarget(client, targetArg, true, false);
	if (target > 0 && IsClientInGame(target))
		ShowInspectWeaponMenu(client, target);
	return Plugin_Handled;
}

void ShowInspectPlayerPicker(int client)
{
	Menu menu = new Menu(Handler_InspectPicker);
	menu.SetTitle("Inspect a Player's Forged Weapon:");
	menu.ExitBackButton = true;

	int added = 0;
	char uidStr[12], line[96];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (i == client || !IsClientInGame(i) || IsFakeClient(i))
			continue;

		int tSlot = GetActiveWeaponSlot(i);
		if (!g_ClientForge[i][tSlot].active)
			continue;

		IntToString(GetClientUserId(i), uidStr, sizeof(uidStr));
		char wepTitle[48];
		GetSlotWeaponDisplayTitle(i, tSlot, wepTitle, sizeof(wepTitle));
		FormatEx(line, sizeof(line), "%N — %s", i, wepTitle);
		menu.AddItem(uidStr, line);
		added++;
	}

	if (added == 0)
		menu.AddItem("", "(No other players have an active forged weapon right now)", ITEMDRAW_DISABLED);

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_InspectPicker(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char uidStr[12];
	menu.GetItem(item, uidStr, sizeof(uidStr));
	int target = GetClientOfUserId(StringToInt(uidStr));
	if (target > 0 && IsClientInGame(target))
		ShowInspectWeaponMenu(client, target);
	else
		ShowInspectPlayerPicker(client);
	return 0;
}

void ShowInspectWeaponMenu(int client, int target)
{
	int tSlot = GetActiveWeaponSlot(target);
	if (!g_ClientForge[target][tSlot].active)
	{
		PrintToChat(client, "%s \x03%N\x01 does not have an active Forge build on their current weapon.", FORGE_TAG, target);
		return;
	}

	g_iInspectTargetUserId[client] = GetClientUserId(target);
	g_iInspectSlot[client] = tSlot;

	ForgeRecipe r;
	r = g_ClientForge[target][tSlot];

	char wepTitle[64], line[128];
	GetSlotWeaponDisplayTitle(target, tSlot, wepTitle, sizeof(wepTitle));

	Menu menu = new Menu(Handler_InspectWeapon);
	menu.SetTitle("Inspecting %N's Weapon\n%s", target, wepTitle);
	menu.ExitBackButton = true;

	menu.AddItem("copy", ">> Copy This Build to My Active Weapon <<");

	char pLbl[32], ohLbl[32], pkLbl[32], abLbl[32];
	GetProjectileLabel(r.projType, pLbl, sizeof(pLbl));
	GetOnHitLabel(r.onHitEffect, ohLbl, sizeof(ohLbl));
	GetPerkLabel(r.perk, pkLbl, sizeof(pkLbl));
	GetAbilityLabel(r.ability, abLbl, sizeof(abLbl));

	FormatEx(line, sizeof(line), "Damage: %.2fx | Fire Rate: %.2fx | Clip: %.1fx", r.dmgMult, (r.fireRate > 0.01) ? (1.0 / r.fireRate) : 1.0, r.clipMult);
	menu.AddItem("info1", line, ITEMDRAW_DISABLED);

	FormatEx(line, sizeof(line), "Proj: %s | Homing: %s | Pellets: %.1fx", pLbl, r.homing ? "ON" : "OFF", r.pelletsMult);
	menu.AddItem("info2", line, ITEMDRAW_DISABLED);

	FormatEx(line, sizeof(line), "On-Hit: %s | Perk: %s | Ability: %s", ohLbl, pkLbl, abLbl);
	menu.AddItem("info3", line, ITEMDRAW_DISABLED);

	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_InspectWeapon(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		ShowInspectPlayerPicker(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	if (StrEqual(info, "copy"))
	{
		int target = GetClientOfUserId(g_iInspectTargetUserId[client]);
		int tSlot = g_iInspectSlot[client];
		if (target <= 0 || !IsClientInGame(target) || !g_ClientForge[target][tSlot].active)
		{
			PrintToChat(client, "%s Target player or build is no longer available.", FORGE_TAG);
			return 0;
		}
		int mySlot = g_iEditSlot[client];
		g_ClientForge[client][mySlot] = g_ClientForge[target][tSlot];
		g_ClientForge[client][mySlot].active = true;
		g_ClientForge[client][mySlot].specDefIndex = -1;
		g_ClientForge[client][mySlot].specClassname[0] = '\0';
		ApplyForgeToSlot(client, mySlot);
		SaveClientForgeSlot(client, mySlot);
		PrintToChat(client, "%s Copied \x03%N\x01's forged build onto your active weapon!", FORGE_TAG, target);
		ShowForgeMainMenu(client);
	}
	return 0;
}
