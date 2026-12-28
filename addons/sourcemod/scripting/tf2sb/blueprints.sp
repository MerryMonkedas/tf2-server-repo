// =========================================================================
// TF2Sandbox Community Blueprints (SQLite + SaveSystem .tf2sb integration)
// =========================================================================

Database g_hBpDB = null;
float g_fNextBpLoad[MAXPLAYERS + 1];
float g_fNextBpPublish[MAXPLAYERS + 1];
int g_iSelectedBpId[MAXPLAYERS + 1];

void Blueprints_OnPluginStart()
{
	char bpDir[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, bpDir, sizeof(bpDir), "data/TF2SBBlueprints");
	if (!DirExists(bpDir))
		CreateDirectory(bpDir, 511);

	char err[256];
	g_hBpDB = SQLite_UseDatabase("tf2sb_blueprints", err, sizeof(err));
	if (g_hBpDB == null)
	{
		LogError("[Blueprints] Failed to open SQLite database 'tf2sb_blueprints': %s", err);
	}
	else
	{
		SQL_FastQuery(g_hBpDB,
			"CREATE TABLE IF NOT EXISTS blueprints ("
			... "id INTEGER PRIMARY KEY AUTOINCREMENT, "
			... "map TEXT NOT NULL, "
			... "title TEXT NOT NULL, "
			... "author_steamid TEXT NOT NULL, "
			... "author_name TEXT NOT NULL, "
			... "prop_count INTEGER NOT NULL DEFAULT 0, "
			... "filename TEXT NOT NULL, "
			... "downloads INTEGER NOT NULL DEFAULT 0, "
			... "upvotes INTEGER NOT NULL DEFAULT 0, "
			... "created_at INTEGER NOT NULL);");

		SQL_FastQuery(g_hBpDB,
			"CREATE TABLE IF NOT EXISTS blueprint_votes ("
			... "blueprint_id INTEGER NOT NULL, "
			... "voter_steamid TEXT NOT NULL, "
			... "PRIMARY KEY (blueprint_id, voter_steamid));");
	}

	RegConsoleCmd("sm_bp", Command_BlueprintsMenu, "Open the Community Blueprints browser");
	RegConsoleCmd("sm_blueprints", Command_BlueprintsMenu, "Open the Community Blueprints browser");
	RegConsoleCmd("sm_publish", Command_PublishBlueprint, "Publish one of your saved slots as a Community Blueprint: !publish <slot> [title]");
	RegAdminCmd("sm_bpdelete", Command_AdminDeleteBlueprint, ADMFLAG_GENERIC, "Delete a Community Blueprint by ID: !bpdelete <id>");
}

void Blueprints_OnClientPutInServer(int client)
{
	g_fNextBpLoad[client] = 0.0;
	g_fNextBpPublish[client] = 0.0;
	g_iSelectedBpId[client] = 0;
}

bool Blueprints_CopyFile(const char[] srcPath, const char[] dstPath)
{
	File src = OpenFile(srcPath, "rb");
	if (src == null)
		return false;

	File dst = OpenFile(dstPath, "wb");
	if (dst == null)
	{
		delete src;
		return false;
	}

	int buffer[256];
	int readBytes = 0;
	while ((readBytes = src.Read(buffer, sizeof(buffer), 1)) > 0)
	{
		dst.Write(buffer, readBytes, 1);
	}

	delete src;
	delete dst;
	return true;
}

// =========================================================================
// Main Blueprints Menu (!bp / !blueprints)
// =========================================================================

public Action Command_BlueprintsMenu(int client, int args)
{
	if (!Build_IsClientValid(client, client) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	if (g_hBpDB == null)
	{
		Build_PrintToChat(client, "Community Blueprints database is unavailable right now.");
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_BlueprintsMain);
	menu.SetTitle("Community Blueprints\nMap: %s\n ", g_cCurrentMap);
	menu.AddItem("top",     "Browse Blueprints (Top Rated)");
	menu.AddItem("newest",  "Browse Blueprints (Newest)");
	menu.AddItem("publish", "Publish a Saved Slot...");
	menu.AddItem("mine",    "My Published Blueprints");
	menu.ExitBackButton = true;
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_BlueprintsMain(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && selection == MenuCancel_ExitBack)
	{
		Command_MainMenu(client, -1);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	char info[16];
	menu.GetItem(selection, info, sizeof(info));

	if (StrEqual(info, "top"))
		DisplayBlueprintList(client, 0);
	else if (StrEqual(info, "newest"))
		DisplayBlueprintList(client, 1);
	else if (StrEqual(info, "publish"))
		DisplayPublishSlotMenu(client);
	else if (StrEqual(info, "mine"))
		DisplayBlueprintList(client, 2);

	return 0;
}

void DisplayBlueprintList(int client, int listMode)
{
	if (g_hBpDB == null)
		return;

	char escMap[128], query[512];
	g_hBpDB.Escape(g_cCurrentMap, escMap, sizeof(escMap));

	if (listMode == 2)
	{
		char steamId[64], escSteam[128];
		if (!GetClientSteamID(client, steamId, sizeof(steamId)))
			return;
		g_hBpDB.Escape(steamId, escSteam, sizeof(escSteam));
		FormatEx(query, sizeof(query),
			"SELECT id, title, author_name, prop_count, upvotes, downloads FROM blueprints WHERE map='%s' AND author_steamid='%s' ORDER BY created_at DESC LIMIT 40;",
			escMap, escSteam);
	}
	else if (listMode == 1)
	{
		FormatEx(query, sizeof(query),
			"SELECT id, title, author_name, prop_count, upvotes, downloads FROM blueprints WHERE map='%s' ORDER BY created_at DESC LIMIT 40;",
			escMap);
	}
	else
	{
		FormatEx(query, sizeof(query),
			"SELECT id, title, author_name, prop_count, upvotes, downloads FROM blueprints WHERE map='%s' ORDER BY upvotes DESC, downloads DESC, created_at DESC LIMIT 40;",
			escMap);
	}

	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(listMode);
	g_hBpDB.Query(SQL_OnBlueprintList, query, pack);
}

public void SQL_OnBlueprintList(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int listMode = pack.ReadCell();
	delete pack;

	if (client <= 0 || !IsClientInGame(client))
		return;

	if (results == null)
	{
		LogError("[Blueprints] List query failed: %s", error);
		Build_PrintToChat(client, "Failed to load blueprints list.");
		return;
	}

	Menu menu = new Menu(Handler_BlueprintList);
	if (listMode == 2)      menu.SetTitle("My Blueprints (%s)\n ", g_cCurrentMap);
	else if (listMode == 1) menu.SetTitle("Newest Blueprints (%s)\n ", g_cCurrentMap);
	else                    menu.SetTitle("Top Rated Blueprints (%s)\n ", g_cCurrentMap);

	int count = 0;
	while (results.FetchRow())
	{
		int id = results.FetchInt(0);
		char title[64], author[64];
		results.FetchString(1, title, sizeof(title));
		results.FetchString(2, author, sizeof(author));
		int props = results.FetchInt(3);
		int upvotes = results.FetchInt(4);

		char idStr[16], label[160];
		IntToString(id, idStr, sizeof(idStr));
		FormatEx(label, sizeof(label), "%s — %s (%d props | +%d)", title, author, props, upvotes);
		menu.AddItem(idStr, label);
		count++;
	}

	if (count == 0)
	{
		menu.AddItem("none", "No blueprints published on this map yet!", ITEMDRAW_DISABLED);
	}

	menu.ExitBackButton = true;
	menu.Display(client, 30);
}

public int Handler_BlueprintList(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && selection == MenuCancel_ExitBack)
	{
		Command_BlueprintsMenu(client, -1);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	char info[16];
	menu.GetItem(selection, info, sizeof(info));
	int bpId = StringToInt(info);
	if (bpId > 0)
		DisplayBlueprintDetail(client, bpId);

	return 0;
}

void DisplayBlueprintDetail(int client, int bpId)
{
	if (g_hBpDB == null)
		return;

	char query[256];
	FormatEx(query, sizeof(query),
		"SELECT id, title, author_steamid, author_name, prop_count, upvotes, downloads FROM blueprints WHERE id=%d LIMIT 1;",
		bpId);

	g_hBpDB.Query(SQL_OnBlueprintDetail, query, GetClientUserId(client));
}

public void SQL_OnBlueprintDetail(Database db, DBResultSet results, const char[] error, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (results == null || !results.FetchRow())
	{
		Build_PrintToChat(client, "That blueprint no longer exists.");
		return;
	}

	int id = results.FetchInt(0);
	char title[64], authorSteam[64], authorName[64];
	results.FetchString(1, title, sizeof(title));
	results.FetchString(2, authorSteam, sizeof(authorSteam));
	results.FetchString(3, authorName, sizeof(authorName));
	int props = results.FetchInt(4);
	int upvotes = results.FetchInt(5);
	int downloads = results.FetchInt(6);

	g_iSelectedBpId[client] = id;

	char mySteam[64];
	GetClientSteamID(client, mySteam, sizeof(mySteam));
	bool canDelete = (StrEqual(mySteam, authorSteam) || CheckCommandAccess(client, "sm_bpdelete", ADMFLAG_GENERIC));

	Menu menu = new Menu(Handler_BlueprintDetail);
	menu.SetTitle("Blueprint #%d: %s\nAuthor: %s | Props: %d\nUpvotes: %d | Loads: %d\n ", id, title, authorName, props, upvotes, downloads);
	menu.AddItem("load", "Load Blueprint");
	menu.AddItem("upvote", "Upvote (+1)");
	if (canDelete)
		menu.AddItem("delete", "Delete Blueprint");
	menu.ExitBackButton = true;
	menu.Display(client, 30);
}

public int Handler_BlueprintDetail(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && selection == MenuCancel_ExitBack)
	{
		DisplayBlueprintList(client, 0);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	int bpId = g_iSelectedBpId[client];
	if (bpId <= 0 || g_hBpDB == null)
		return 0;

	char info[16];
	menu.GetItem(selection, info, sizeof(info));

	if (StrEqual(info, "load"))
	{
		float now = GetGameTime();
		if (now < g_fNextBpLoad[client] && !CheckCommandAccess(client, "sm_bpdelete", ADMFLAG_GENERIC))
		{
			Build_PrintToChat(client, "Please wait %.0fs before loading another blueprint.", g_fNextBpLoad[client] - now);
			return 0;
		}

		char query[256];
		FormatEx(query, sizeof(query), "SELECT title, prop_count, filename FROM blueprints WHERE id=%d LIMIT 1;", bpId);
		DataPack pack = new DataPack();
		pack.WriteCell(GetClientUserId(client));
		pack.WriteCell(bpId);
		g_hBpDB.Query(SQL_OnBlueprintLoad, query, pack);
	}
	else if (StrEqual(info, "upvote"))
	{
		char steamId[64], escSteam[128], query[256];
		if (!GetClientSteamID(client, steamId, sizeof(steamId)))
			return 0;
		g_hBpDB.Escape(steamId, escSteam, sizeof(escSteam));
		FormatEx(query, sizeof(query), "INSERT OR IGNORE INTO blueprint_votes (blueprint_id, voter_steamid) VALUES (%d, '%s');", bpId, escSteam);
		DataPack pack = new DataPack();
		pack.WriteCell(GetClientUserId(client));
		pack.WriteCell(bpId);
		g_hBpDB.Query(SQL_OnBlueprintVote, query, pack);
	}
	else if (StrEqual(info, "delete"))
	{
		DeleteBlueprintById(client, bpId);
	}

	return 0;
}

public void SQL_OnBlueprintLoad(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int bpId = pack.ReadCell();
	delete pack;

	if (client <= 0 || !IsClientInGame(client) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return;

	if (results == null || !results.FetchRow())
	{
		Build_PrintToChat(client, "Blueprint #%d could not be found.", bpId);
		return;
	}

	char title[64], filename[128];
	results.FetchString(0, title, sizeof(title));
	int propCount = results.FetchInt(1);
	results.FetchString(2, filename, sizeof(filename));

	// Anti-grief prop limit check for non-admins
	bool isAdmin = CheckCommandAccess(client, "sm_bpdelete", ADMFLAG_GENERIC);
	if (!isAdmin)
	{
		int maxProps = CheckCommandAccess(client, "sm_tf2sb_donor", ADMFLAG_RESERVATION) ? 300 : 120;
		int curProps = Build_GetCurrentProps(client) + Build_GetCurrentPhysProps(client);
		if (curProps + propCount > maxProps)
		{
			Build_PrintToChat(client, "Not enough free prop slots to load '\x04%s\x01' (needs %d props, you have %d/%d).", title, propCount, curProps, maxProps);
			return;
		}
	}

	char bpPath[255];
	BuildPath(Path_SM, bpPath, sizeof(bpPath), "data/TF2SBBlueprints/%s", filename);
	if (!FileExists(bpPath))
	{
		Build_PrintToChat(client, "Blueprint file is missing on server.");
		return;
	}

	g_fNextBpLoad[client] = GetGameTime() + 10.0;
	LoadFunction(client, -1, bpPath);

	char upd[128];
	FormatEx(upd, sizeof(upd), "UPDATE blueprints SET downloads = downloads + 1 WHERE id=%d;", bpId);
	g_hBpDB.Query(SQL_OnBlueprintNoOp, upd);

	Build_PrintToChat(client, "Loading Community Blueprint \x04%s\x01 (#%d)...", title, bpId);
}

public void SQL_OnBlueprintVote(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int bpId = pack.ReadCell();
	delete pack;

	if (client <= 0 || !IsClientInGame(client))
		return;

	if (results == null)
		return;

	if (results.AffectedRows > 0)
	{
		char upd[128];
		FormatEx(upd, sizeof(upd), "UPDATE blueprints SET upvotes = upvotes + 1 WHERE id=%d;", bpId);
		g_hBpDB.Query(SQL_OnBlueprintNoOp, upd);
		Build_PrintToChat(client, "Upvoted Blueprint #%d! Thanks for rating.", bpId);
	}
	else
	{
		Build_PrintToChat(client, "You have already upvoted Blueprint #%d.", bpId);
	}
	DisplayBlueprintDetail(client, bpId);
}

// =========================================================================
// Publish a Saved Slot (!publish <slot> [title] or Menu)
// =========================================================================

void DisplayPublishSlotMenu(int client)
{
	Menu menu = new Menu(Handler_PublishSlot);
	menu.SetTitle("Publish a Saved Slot to Community Blueprints\nMap: %s\n(Tip: Use !publish <slot> <title> for a custom name)\n ", g_cCurrentMap);

	int found = 0;
	for (int iSlot = 1; iSlot <= GetConVarInt(cviStoreSlot); iSlot++)
	{
		if (!DataFileExist(client, iSlot))
			continue;

		char slotStr[8], label[128];
		IntToString(iSlot, slotStr, sizeof(slotStr));
		int props = GetDataProps(client, iSlot);
		if (props < 0) props = 0;
		FormatEx(label, sizeof(label), "Slot %d: %s (%d props)", iSlot, GetDataName(client, iSlot), props);
		menu.AddItem(slotStr, label);
		found++;
	}

	if (found == 0)
		menu.AddItem("none", "You have no saved slots on this map yet!", ITEMDRAW_DISABLED);

	menu.ExitBackButton = true;
	menu.Display(client, 30);
}

public int Handler_PublishSlot(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && selection == MenuCancel_ExitBack)
	{
		Command_BlueprintsMenu(client, -1);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	char info[8];
	menu.GetItem(selection, info, sizeof(info));
	int slot = StringToInt(info);
	if (slot >= 1)
	{
		char title[64];
		strcopy(title, sizeof(title), GetDataName(client, slot));
		TrimString(title);
		if (title[0] == '\0' || StrEqual(title, "Unnamed", false))
			FormatEx(title, sizeof(title), "%N's Build #%d", client, slot);
		PublishSlotAsBlueprint(client, slot, title);
	}
	return 0;
}

public Action Command_PublishBlueprint(int client, int args)
{
	if (!Build_IsClientValid(client, client) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	if (args < 1)
	{
		DisplayPublishSlotMenu(client);
		return Plugin_Handled;
	}

	char slotArg[8];
	GetCmdArg(1, slotArg, sizeof(slotArg));
	int slot = StringToInt(slotArg);
	if (slot < 1 || slot > GetConVarInt(cviStoreSlot))
	{
		Build_PrintToChat(client, "Usage: !publish <slot 1-%d> [title]", GetConVarInt(cviStoreSlot));
		return Plugin_Handled;
	}

	char title[64];
	title[0] = '\0';
	if (args >= 2)
	{
		char fullArgs[128];
		GetCmdArgString(fullArgs, sizeof(fullArgs));
		int spacePos = FindCharInString(fullArgs, ' ');
		if (spacePos != -1)
		{
			strcopy(title, sizeof(title), fullArgs[spacePos + 1]);
			TrimString(title);
			StripQuotes(title);
		}
	}

	if (title[0] == '\0')
	{
		strcopy(title, sizeof(title), GetDataName(client, slot));
		TrimString(title);
	}
	if (title[0] == '\0')
		FormatEx(title, sizeof(title), "%N's Build #%d", client, slot);

	PublishSlotAsBlueprint(client, slot, title);
	return Plugin_Handled;
}

void PublishSlotAsBlueprint(int client, int slot, const char[] rawTitle)
{
	if (g_hBpDB == null)
	{
		Build_PrintToChat(client, "Blueprints database is unavailable.");
		return;
	}

	float now = GetGameTime();
	if (now < g_fNextBpPublish[client] && !CheckCommandAccess(client, "sm_bpdelete", ADMFLAG_GENERIC))
	{
		Build_PrintToChat(client, "Please wait %.0fs before publishing another blueprint.", g_fNextBpPublish[client] - now);
		return;
	}

	if (!DataFileExist(client, slot))
	{
		Build_PrintToChat(client, "Slot %d has no saved build on this map.", slot);
		return;
	}

	int props = GetDataProps(client, slot);
	if (props <= 0)
	{
		Build_PrintToChat(client, "Slot %d has 0 props — save a build first!", slot);
		return;
	}

	char steamId[64], authorName[64], title[64];
	if (!GetClientSteamID(client, steamId, sizeof(steamId)))
		return;
	GetClientName(client, authorName, sizeof(authorName));
	strcopy(title, sizeof(title), rawTitle);
	TrimString(title);

	char srcPath[255], fileName[128], dstPath[255];
	GetBuildPath(client, slot, srcPath);
	FormatEx(fileName, sizeof(fileName), "%s&%s_%d.tf2sb", g_cCurrentMap, steamId, GetTime());
	BuildPath(Path_SM, dstPath, sizeof(dstPath), "data/TF2SBBlueprints/%s", fileName);

	if (!Blueprints_CopyFile(srcPath, dstPath))
	{
		Build_PrintToChat(client, "Failed to copy save file into Blueprints folder.");
		return;
	}

	char escMap[128], escTitle[128], escSteam[128], escAuthor[128], escFile[256], query[1024];
	g_hBpDB.Escape(g_cCurrentMap, escMap, sizeof(escMap));
	g_hBpDB.Escape(title, escTitle, sizeof(escTitle));
	g_hBpDB.Escape(steamId, escSteam, sizeof(escSteam));
	g_hBpDB.Escape(authorName, escAuthor, sizeof(escAuthor));
	g_hBpDB.Escape(fileName, escFile, sizeof(escFile));

	FormatEx(query, sizeof(query),
		"INSERT INTO blueprints (map, title, author_steamid, author_name, prop_count, filename, downloads, upvotes, created_at) "
		... "VALUES ('%s', '%s', '%s', '%s', %d, '%s', 0, 0, %d);",
		escMap, escTitle, escSteam, escAuthor, props, escFile, GetTime());

	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteString(title);
	pack.WriteString(authorName);
	pack.WriteCell(props);

	g_fNextBpPublish[client] = now + 30.0;
	g_hBpDB.Query(SQL_OnBlueprintPublished, query, pack);
}

public void SQL_OnBlueprintPublished(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	char title[64], authorName[64];
	pack.ReadString(title, sizeof(title));
	pack.ReadString(authorName, sizeof(authorName));
	int props = pack.ReadCell();
	delete pack;

	if (results == null)
	{
		LogError("[Blueprints] Publish insert failed: %s", error);
		if (client > 0 && IsClientInGame(client))
			Build_PrintToChat(client, "Failed to publish blueprint.");
		return;
	}

	int bpId = results.InsertId;
	Build_PrintToAll("\x04%s\x01 published a new Community Blueprint: \x04%s\x01 (#%d, %d props)! Type \x04!bp\x01 to browse & load!", authorName, title, bpId, props);

	#if defined _forge_economy_included
	if (client > 0 && IsClientInGame(client) && LibraryExists("forge_economy"))
	{
		Forge_AddCredits(client, 100, "Published Community Blueprint");
		Forge_AddXP(client, 75);
	}
	#endif

	#if defined _server_discord_included
	if (LibraryExists("server_discord") && GetFeatureStatus(FeatureType_Native, "Discord_SendBlueprint") == FeatureStatus_Available)
	{
		char desc[384];
		FormatEx(desc, sizeof(desc), "**Title:** %s\n**Author:** %s\n**Map:** `%s`\n**Props:** %d\n**Blueprint ID:** `#%d`",
			title, authorName, g_cCurrentMap, props, bpId);
		Discord_SendBlueprint("New Sandbox Blueprint Published!", desc, 0x1ABC9C);
	}
	#endif
}

// =========================================================================
// Delete Blueprint (Author or Admin !bpdelete <id>)
// =========================================================================

public Action Command_AdminDeleteBlueprint(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[Blueprints] Usage: !bpdelete <id>");
		return Plugin_Handled;
	}
	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	int bpId = StringToInt(arg);
	if (bpId <= 0)
	{
		ReplyToCommand(client, "[Blueprints] Invalid blueprint ID.");
		return Plugin_Handled;
	}
	DeleteBlueprintById(client, bpId);
	return Plugin_Handled;
}

void DeleteBlueprintById(int client, int bpId)
{
	if (g_hBpDB == null)
		return;

	char query[256];
	FormatEx(query, sizeof(query), "SELECT author_steamid, filename, title FROM blueprints WHERE id=%d LIMIT 1;", bpId);

	DataPack pack = new DataPack();
	pack.WriteCell((client > 0 && IsClientInGame(client)) ? GetClientUserId(client) : 0);
	pack.WriteCell(bpId);
	g_hBpDB.Query(SQL_OnBlueprintDeleteLookup, query, pack);
}

public void SQL_OnBlueprintDeleteLookup(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int userId = pack.ReadCell();
	int bpId = pack.ReadCell();
	delete pack;

	int client = (userId > 0) ? GetClientOfUserId(userId) : 0;

	if (results == null || !results.FetchRow())
	{
		if (client > 0 && IsClientInGame(client))
			Build_PrintToChat(client, "Blueprint #%d not found.", bpId);
		return;
	}

	char authorSteam[64], filename[128], title[64];
	results.FetchString(0, authorSteam, sizeof(authorSteam));
	results.FetchString(1, filename, sizeof(filename));
	results.FetchString(2, title, sizeof(title));

	if (client > 0 && IsClientInGame(client))
	{
		char mySteam[64];
		GetClientSteamID(client, mySteam, sizeof(mySteam));
		if (!StrEqual(mySteam, authorSteam) && !CheckCommandAccess(client, "sm_bpdelete", ADMFLAG_GENERIC))
		{
			Build_PrintToChat(client, "You do not have permission to delete Blueprint #%d.", bpId);
			return;
		}
	}

	char bpPath[255];
	BuildPath(Path_SM, bpPath, sizeof(bpPath), "data/TF2SBBlueprints/%s", filename);
	if (FileExists(bpPath))
		DeleteFile(bpPath);

	char q1[128], q2[128];
	FormatEx(q1, sizeof(q1), "DELETE FROM blueprint_votes WHERE blueprint_id=%d;", bpId);
	FormatEx(q2, sizeof(q2), "DELETE FROM blueprints WHERE id=%d;", bpId);
	g_hBpDB.Query(SQL_OnBlueprintNoOp, q1);
	g_hBpDB.Query(SQL_OnBlueprintNoOp, q2);

	if (client > 0 && IsClientInGame(client))
		Build_PrintToChat(client, "Deleted Blueprint #%d (\x04%s\x01).", bpId, title);
}

public void SQL_OnBlueprintNoOp(Database db, DBResultSet results, const char[] error, any data)
{
	if (results == null && error[0] != '\0')
		LogError("[Blueprints] SQL error: %s", error);
}
