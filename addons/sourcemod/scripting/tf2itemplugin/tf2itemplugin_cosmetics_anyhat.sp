// =========================================================================
// Any-Hat Equipper + Search-by-Name (integrated into /hats & /givehat)
// =========================================================================

#define MAX_ANYHAT_SLOTS 3

enum struct AnyHatInfo
{
	int defIndex;
	int classMask;
	char name[64];
}

ArrayList g_aAnyHatCatalog = null;
ArrayList g_aPendingSchemaItems = null;
int g_iPendingSchemaCursor = 0;
bool g_bCatalogReady = false;
Handle g_hEquipWearable = null;
Cookie g_hAnyHatCookies[MAX_CLASSES + 1];

int g_iAnyHatDef[MAXPLAYERS + 1][MAX_CLASSES + 1][MAX_ANYHAT_SLOTS];
int g_iAnyHatOrigDef[MAXPLAYERS + 1][MAX_CLASSES + 1][MAX_ANYHAT_SLOTS];
int g_iAnyHatEntRef[MAXPLAYERS + 1][MAX_ANYHAT_SLOTS];
bool g_bStripSteamHats[MAXPLAYERS + 1][MAX_CLASSES + 1];

bool g_bSearchingAnyHat[MAXPLAYERS + 1];
int g_iSearchingAnyHatSlot[MAXPLAYERS + 1];
int g_iSearchingAnyHatOrigDef[MAXPLAYERS + 1];

void AnyHat_OnPluginStart()
{
	g_hEquipWearable = AnyHat_LoadEquipWearableSDK();

	RegConsoleCmd("sm_givehat", Command_GiveHat, "Search and equip any TF2 cosmetic by name: !givehat <name>");
	HookEvent("post_inventory_application", Event_AnyHatPostInventory, EventHookMode_Post);

	for (int c = 1; c <= MAX_CLASSES; c++)
	{
		char cookieName[32], cookieDesc[64];
		FormatEx(cookieName, sizeof(cookieName), "tf2_anyhat_c%d", c);
		FormatEx(cookieDesc, sizeof(cookieDesc), "Saved Any-Hat slots for TF2 class %d", c);
		g_hAnyHatCookies[c] = RegClientCookie(cookieName, cookieDesc, CookieAccess_Protected);
	}

	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		AnyHat_ResetClient(i);
		if (i <= MaxClients && IsClientInGame(i) && !IsFakeClient(i) && AreClientCookiesCached(i))
		{
			AnyHat_LoadClientCookies(i);
		}
	}

	// Pre-build the cosmetic catalog asynchronously in small chunks so client menu clicks take <1ms!
	CreateTimer(1.0, Timer_StartAnyHatCatalogBuild, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_StartAnyHatCatalogBuild(Handle timer)
{
	AnyHat_StartAsyncCatalogBuild();
	return Plugin_Stop;
}

void AnyHat_StartAsyncCatalogBuild()
{
	if (g_bCatalogReady || g_aPendingSchemaItems != null)
		return;

	delete g_aAnyHatCatalog;
	g_aAnyHatCatalog = new ArrayList(sizeof(AnyHatInfo));
	g_aPendingSchemaItems = TF2Econ_GetItemList();
	g_iPendingSchemaCursor = 0;

	if (g_aPendingSchemaItems == null)
		return;

	RequestFrame(Frame_BuildAnyHatCatalogChunk);
}

static bool AnyHat_IsExcludedMedal(int defIndex, const char[] itemName)
{
	char buf[64];
	if (TF2Econ_GetItemDefinitionString(defIndex, "equip_region", buf, sizeof(buf)) && StrEqual(buf, "medal", false))
		return true;

	if (TF2Econ_GetItemDefinitionString(defIndex, "equip_regions/medal", buf, sizeof(buf)) && buf[0] != '\0')
		return true;

	if (TF2Econ_GetItemDefinitionString(defIndex, "item_type_name", buf, sizeof(buf)))
	{
		if (StrContains(buf, "TournamentMedal", false) != -1
			|| StrContains(buf, "CompetitiveMedal", false) != -1
			|| StrContains(buf, "Medal", false) != -1)
		{
			return true;
		}
	}

	if (TF2Econ_GetItemDefinitionString(defIndex, "prefab", buf, sizeof(buf)))
	{
		if (StrContains(buf, "tournament_medal", false) != -1)
			return true;
	}

	if (StrContains(itemName, "Tournament Medal", false) != -1
		|| StrContains(itemName, "ETF2L ", false) != -1
		|| StrContains(itemName, "UGC ", false) != -1
		|| StrContains(itemName, "RGL ", false) != -1
		|| StrContains(itemName, "RGL.gg", false) != -1
		|| StrContains(itemName, "OzFortress", false) != -1
		|| StrContains(itemName, "AsiaFortress", false) != -1
		|| StrContains(itemName, "LBTF2", false) != -1
		|| StrContains(itemName, "Ready Steady Pan", false) != -1)
	{
		return true;
	}

	return false;
}

public void Frame_BuildAnyHatCatalogChunk()
{
	if (g_aPendingSchemaItems == null)
		return;

	char clsName[64], itemName[64];
	int len = g_aPendingSchemaItems.Length;
	int end = g_iPendingSchemaCursor + 150;
	if (end > len)
		end = len;

	for (int i = g_iPendingSchemaCursor; i < end; i++)
	{
		int defIndex = g_aPendingSchemaItems.Get(i);
		if (defIndex <= 0 || TF2ItemPlugin_IsCosmeticWearableWeapon(defIndex))
			continue;

		if (!TF2Econ_GetItemClassName(defIndex, clsName, sizeof(clsName)))
			continue;
		if (!StrEqual(clsName, "tf_wearable", false))
			continue;

		int classMask = 0;
		for (int c = 1; c <= 9; c++)
		{
			int slot = TF2Econ_GetItemLoadoutSlot(defIndex, view_as<TFClassType>(c));
			if (slot == 7 || slot == 8 || slot == 10)
				classMask |= (1 << c);
		}
		if (classMask == 0)
			continue;

		if (!TF2Econ_GetItemName(defIndex, itemName, sizeof(itemName)) || itemName[0] == '\0')
			continue;

		if (AnyHat_IsExcludedMedal(defIndex, itemName))
			continue;

		AnyHatInfo info;
		info.defIndex = defIndex;
		info.classMask = classMask;
		strcopy(info.name, sizeof(info.name), itemName);
		g_aAnyHatCatalog.PushArray(info);
	}

	g_iPendingSchemaCursor = end;
	if (g_iPendingSchemaCursor < len)
	{
		RequestFrame(Frame_BuildAnyHatCatalogChunk);
	}
	else
	{
		delete g_aPendingSchemaItems;
		g_aAnyHatCatalog.SortCustom(SortAnyHatCatalog);
		g_bCatalogReady = true;
		LogMessage("[Cosmetics] Cached %d wearable cosmetics for Any-Hat equipper.", g_aAnyHatCatalog.Length);
	}
}

public void OnClientCookiesCached(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	AnyHat_LoadClientCookies(client);
	if (IsClientInGame(client) && IsPlayerAlive(client))
		AnyHat_ApplyClientHats(client);
}

void AnyHat_LoadClientCookies(int client)
{
	char val[96], parts[MAX_ANYHAT_SLOTS][24], pair[2][12];
	for (int c = 1; c <= MAX_CLASSES; c++)
	{
		if (g_hAnyHatCookies[c] == null)
			continue;

		val[0] = '\0';
		GetClientCookie(client, g_hAnyHatCookies[c], val, sizeof(val));
		if (val[0] == '\0')
			continue;

		int n = ExplodeString(val, ",", parts, MAX_ANYHAT_SLOTS, sizeof(parts[]));
		for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
		{
			if (s < n && StrContains(parts[s], ":") != -1)
			{
				ExplodeString(parts[s], ":", pair, 2, sizeof(pair[]));
				int oDef = StringToInt(pair[0]);
				int nDef = StringToInt(pair[1]);
				g_iAnyHatOrigDef[client][c][s] = (oDef > 0) ? oDef : -1;
				g_iAnyHatDef[client][c][s]     = (nDef > 0) ? nDef : -1;
			}
			else
			{
				int def = (s < n) ? StringToInt(parts[s]) : -1;
				g_iAnyHatOrigDef[client][c][s] = -1;
				g_iAnyHatDef[client][c][s]     = (def > 0) ? def : -1;
			}
		}
	}
}

void AnyHat_SaveClassCookie(int client, int cls)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;
	if (cls < 1 || cls > MAX_CLASSES || g_hAnyHatCookies[cls] == null)
		return;

	char val[96];
	FormatEx(val, sizeof(val), "%d:%d,%d:%d,%d:%d",
		g_iAnyHatOrigDef[client][cls][0], g_iAnyHatDef[client][cls][0],
		g_iAnyHatOrigDef[client][cls][1], g_iAnyHatDef[client][cls][1],
		g_iAnyHatOrigDef[client][cls][2], g_iAnyHatDef[client][cls][2]);
	SetClientCookie(client, g_hAnyHatCookies[cls], val);
}

Handle AnyHat_LoadEquipWearableSDK()
{
	static const char gamedataFiles[][] = { "randomizer", "tf2items.randomizer", "microtf2" };
	static const char offsetNames[][]   = { "CBasePlayer::EquipWearable", "CTFPlayer::EquipWearable", "CBasePlayer::EquipWearable" };

	for (int i = 0; i < sizeof(gamedataFiles); i++)
	{
		GameData gd = new GameData(gamedataFiles[i]);
		if (gd == null)
			continue;

		StartPrepSDKCall(SDKCall_Player);
		if (PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, offsetNames[i]))
		{
			PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
			Handle call = EndPrepSDKCall();
			delete gd;
			if (call != null)
				return call;
		}
		else
		{
			delete gd;
		}
	}

	LogError("[Cosmetics] Failed to load EquipWearable SDKCall from gamedata!");
	return null;
}

void AnyHat_ResetClient(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;

	g_bSearchingAnyHat[client] = false;
	g_iSearchingAnyHatSlot[client] = 0;
	g_iSearchingAnyHatOrigDef[client] = -1;

	AnyHat_RemoveSpawnedWearables(client);

	for (int c = 0; c <= MAX_CLASSES; c++)
	{
		for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
		{
			g_iAnyHatDef[client][c][s] = -1;
			g_iAnyHatOrigDef[client][c][s] = -1;
		}
	}
}

void AnyHat_RemoveSpawnedWearables(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;

	for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
	{
		int ref = g_iAnyHatEntRef[client][s];
		if (ref != 0 && ref != INVALID_ENT_REFERENCE)
		{
			int ent = EntRefToEntIndex(ref);
			if (ent > MaxClients && IsValidEntity(ent))
			{
				if (IsClientInGame(client))
					TF2_RemoveWearable(client, ent);
				if (IsValidEntity(ent))
					AcceptEntityInput(ent, "Kill");
			}
		}
		g_iAnyHatEntRef[client][s] = INVALID_ENT_REFERENCE;
	}
}

public int SortAnyHatCatalog(int idx1, int idx2, Handle array, Handle hndl)
{
	ArrayList list = view_as<ArrayList>(array);
	AnyHatInfo a, b;
	list.GetArray(idx1, a);
	list.GetArray(idx2, b);
	return strcmp(a.name, b.name, false);
}

public void Event_AnyHatPostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int userId = event.GetInt("userid");
	RequestFrame(Frame_ApplyAnyHats, userId);
}

public void Frame_ApplyAnyHats(int userId)
{
	int client = GetClientOfUserId(userId);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	AnyHat_ApplyClientHats(client);
}

void AnyHat_ApplyClientHats(int client)
{
	AnyHat_RemoveSpawnedWearables(client);

	if (g_bCosmeticsModeBlocked || g_hEquipWearable == null)
		return;
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int cls = TF2_GetPlayerClassInt(client);
	if (cls < 1 || cls > MAX_CLASSES)
		return;

	// Strip personal Steam cosmetics whenever Web Studio or saved standalone AnyHats own this class
	// (survives plugin reloads, map changes, and reconnects; preserves wearable weapons!)
	bool shouldStripSteam = g_bStripSteamHats[client][cls];
	if (!shouldStripSteam)
	{
		for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
		{
			if (g_iAnyHatDef[client][cls][s] > 0 && g_iAnyHatOrigDef[client][cls][s] <= 0)
			{
				shouldStripSteam = true;
				break;
			}
		}
	}

	if (shouldStripSteam)
	{
		int w = -1;
		while ((w = FindEntityByClassname(w, "tf_wearable")) != -1)
		{
			if (GetEntPropEnt(w, Prop_Send, "m_hOwnerEntity") != client)
				continue;
			int wDef = GetEntProp(w, Prop_Send, "m_iItemDefinitionIndex");
			if (TF2ItemPlugin_IsCosmeticWearableWeapon(wDef))
				continue;
			TF2_RemoveWearable(client, w);
			AcceptEntityInput(w, "Kill");
		}
	}

	// Spawn standalone wearables for empty slots (origDef <= 0).
	// Also self-heal any previously corrupted slot where origDef > 0 but the player doesn't
	// actually own a Steam cosmetic matching defIndex (e.g. hatless user who swapped a hat).
	bool cookieRepaired = false;
	for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
	{
		int defIndex = g_iAnyHatDef[client][cls][s];
		if (defIndex <= 0)
			continue;

		if (g_iAnyHatOrigDef[client][cls][s] > 0)
		{
			if (AnyHat_ClientHasWearableDef(client, defIndex))
				continue;

			// Self-heal: player didn't receive this hat via Steam loadout replacement
			g_iAnyHatOrigDef[client][cls][s] = -1;
			cookieRepaired = true;
		}

		int wearable = AnyHat_SpawnWearable(client, cls, s, defIndex);
		if (wearable != -1)
			g_iAnyHatEntRef[client][s] = EntIndexToEntRef(wearable);
	}

	if (cookieRepaired)
		AnyHat_SaveClassCookie(client, cls);
}

bool AnyHat_ClientHasWearableDef(int client, int defIndex)
{
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "tf_wearable")) != -1)
	{
		if (GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") == client
			&& GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex") == defIndex)
		{
			return true;
		}
	}
	return false;
}

int AnyHat_SpawnWearable(int client, int cls, int slot, int defIndex)
{
	Handle hItem = TF2Items_CreateItem(OVERRIDE_ALL | FORCE_GENERATION);
	if (hItem == null)
		return -1;

	TF2Items_SetClassname(hItem, "tf_wearable");
	TF2Items_SetItemIndex(hItem, defIndex);
	TF2Items_SetLevel(hItem, 50);

	bool hasOverride = (slot >= 0 && slot < MAX_COSMETICS && g_inventories[client][cls][slot].isActiveOverride);
	bool hasUnusual  = (hasOverride && g_inventories[client][cls][slot].unusualEffect != -1);
	TF2Items_SetQuality(hItem, hasUnusual ? 5 : 6);

	if (hasOverride)
	{
		TF2Items_SetNumAttributes(hItem, 9);
		TF2ItemPlugin_TF2Items_ApplyCosmeticSlotUnusualEffect(client, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplyCosmeticSlotPaint(client, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplyCosmeticSlotHalloweenSpellPaint(client, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplyCosmeticSlotHalloweenOptions(client, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplyCosmeticSlotStyle(client, slot, hItem);
	}
	else
	{
		TF2Items_SetNumAttributes(hItem, 0);
	}

	int wearable = TF2Items_GiveNamedItem(client, hItem);
	delete hItem;

	if (wearable == -1 || !IsValidEntity(wearable))
		return -1;

	if (HasEntProp(wearable, Prop_Send, "m_bValidatedAttachedEntity"))
		SetEntProp(wearable, Prop_Send, "m_bValidatedAttachedEntity", 1);

	SDKCall(g_hEquipWearable, client, wearable);
	return wearable;
}

void AnyHat_SetSlotHat(int client, int slot, int defIndex, int origDef = -1)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;
	if (slot < 0 || slot >= MAX_ANYHAT_SLOTS)
		return;

	int cls = TF2_GetPlayerClassInt(client);
	if (cls < 1 || cls > MAX_CLASSES)
		return;

	if (defIndex <= 0)
	{
		// Restore original hat in this slot
		int restoredDef = g_iAnyHatOrigDef[client][cls][slot];
		g_iAnyHatDef[client][cls][slot] = -1;
		g_iAnyHatOrigDef[client][cls][slot] = -1;
		if (restoredDef > 0)
			g_inventories[client][cls][slot].itemDefIndex = restoredDef;
		g_inventories[client][cls][slot].styleIndex = -1;
		AnyHat_SaveClassCookie(client, cls);
		TF2ItemPlugin_Cosmetics_RegenerateLoadout(client);
		CPrintToChat(client, "%s Restored original cosmetic in Slot %d.", PLUGIN_CHATTAG, slot + 1);
		return;
	}

	// Only record origDef when replacing a real Steam-owned cosmetic (not an already-standalone AnyHat slot!)
	bool wasStandaloneAnyHat = (g_iAnyHatDef[client][cls][slot] > 0 && g_iAnyHatOrigDef[client][cls][slot] <= 0);
	if (!wasStandaloneAnyHat && g_iAnyHatOrigDef[client][cls][slot] <= 0 && origDef > 0)
		g_iAnyHatOrigDef[client][cls][slot] = origDef;

	g_iAnyHatDef[client][cls][slot] = defIndex;
	g_inventories[client][cls][slot].itemDefIndex = defIndex;
	g_inventories[client][cls][slot].styleIndex = -1;
	// Auto-enable active changes so Unusuals & Paint are immediately unlocked on newly equipped hats!
	g_inventories[client][cls][slot].isActiveOverride = true;
	AnyHat_SaveClassCookie(client, cls);
	if (g_bCosmeticPrefsLoaded[client])
		TF2ItemPlugin_SQL_SavePlayerPreferences(client, true);
	TF2ItemPlugin_Cosmetics_RegenerateLoadout(client);

	char hatName[64];
	TF2Econ_GetItemName(defIndex, hatName, sizeof(hatName));
	CPrintToChat(client, "%s Equipped \x03%s\x01 in Hat Slot %d! Click it in \x03/hats\x01 to add Unusuals or Paint.", PLUGIN_CHATTAG, hatName, slot + 1);
	CreateTimer(0.15, Timer_ReopenHatsMenu, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ReopenHatsMenu(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
		TF2ItemPlugin_Menus_MainMenu(client);
	return Plugin_Stop;
}

// =========================================================================
// Hat Browser & Search Menus (integrated into /hats)
// =========================================================================

void AnyHat_DisplayPickerMenu(int client, int slot, int origDef = -1)
{
	if (!g_bCatalogReady)
	{
		AnyHat_StartAsyncCatalogBuild();
		CPrintToChat(client, "%s Still indexing TF2 hats... try again in 2 seconds!", PLUGIN_CHATTAG);
		return;
	}

	int cls = TF2_GetPlayerClassInt(client);
	char className[32];
	TF2ItemPlugin_GetTFClassName(view_as<TFClassType>(cls), className, sizeof(className));

	Menu menu = new Menu(Handler_AnyHatPicker);
	menu.SetTitle("Equip Any Hat — %s (Slot %d)", className, slot + 1);

	char metaStr[24];
	FormatEx(metaStr, sizeof(metaStr), "%d:%d", slot, origDef);
	menu.AddItem(metaStr, "meta", ITEMDRAW_IGNORE);

	menu.AddItem("search", "[Search Hat by Name...]");
	menu.AddItem("clear",  "[Restore Original Hat / Clear Slot]");

	int bit = (1 << cls);
	int total = (g_aAnyHatCatalog != null) ? g_aAnyHatCatalog.Length : 0;
	for (int i = 0; i < total; i++)
	{
		AnyHatInfo info;
		g_aAnyHatCatalog.GetArray(i, info);
		if (!(info.classMask & bit))
			continue;

		char defStr[12];
		IntToString(info.defIndex, defStr, sizeof(defStr));
		menu.AddItem(defStr, info.name);
	}

	menu.ExitBackButton = true;
	menu.Display(client, 45);
}

public int Handler_AnyHatPicker(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	char metaStr[24], parts[2][12];
	menu.GetItem(0, metaStr, sizeof(metaStr));
	int n = ExplodeString(metaStr, ":", parts, 2, sizeof(parts[]));
	int slot = StringToInt(parts[0]);
	int origDef = (n >= 2) ? StringToInt(parts[1]) : -1;

	if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			TF2ItemPlugin_Menus_MainMenu(client);
		return 0;
	}

	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char option[16];
	menu.GetItem(param, option, sizeof(option));

	if (StrEqual(option, "search"))
	{
		g_bSearchingAnyHat[client] = true;
		g_iSearchingAnyHatSlot[client] = slot;
		g_iSearchingAnyHatOrigDef[client] = origDef;
		float timeout = g_cvar_cosmetics_searchTimeout.FloatValue;
		g_fAnyHatSearchExpiresAt[client] = GetGameTime() + timeout;
		CreateTimer(timeout, Timer_AnyHatSearchTimeout, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		CPrintToChat(client, "%s Type part of a hat's name in chat (e.g. \x03backwards\x01) — you have %d second(s).", PLUGIN_CHATTAG, RoundToNearest(timeout));
		return 0;
	}

	if (StrEqual(option, "clear"))
	{
		AnyHat_SetSlotHat(client, slot, -1, -1);
		return 0;
	}

	int defIndex = StringToInt(option);
	if (defIndex > 0)
	{
		AnyHat_SetSlotHat(client, slot, defIndex, origDef);
	}
	return 0;
}

static float g_fAnyHatSearchExpiresAt[MAXPLAYERS + 1];

public Action Timer_AnyHatSearchTimeout(Handle timer, int userId)
{
	int client = GetClientOfUserId(userId);
	if (client <= 0 || !g_bSearchingAnyHat[client])
		return Plugin_Stop;
	if (GetGameTime() < g_fAnyHatSearchExpiresAt[client] - 0.1)
		return Plugin_Stop;

	g_bSearchingAnyHat[client] = false;
	if (IsClientInGame(client))
		CPrintToChat(client, "%s Your hat search has timed out.", PLUGIN_CHATTAG);
	return Plugin_Stop;
}

void AnyHat_RunSearch(int client, int slot, const char[] query, int origDef = -1)
{
	if (!g_bCatalogReady)
	{
		AnyHat_StartAsyncCatalogBuild();
		CPrintToChat(client, "%s Still indexing TF2 hats... try again in 2 seconds!", PLUGIN_CHATTAG);
		return;
	}

	int cls = TF2_GetPlayerClassInt(client);
	int bit = (1 << cls);

	int firstMatchDef = -1;
	int matchCount = 0;

	Menu results = new Menu(Handler_AnyHatPicker);
	results.SetTitle("Hat Search: \"%s\" (Slot %d)", query, slot + 1);

	char metaStr[24];
	FormatEx(metaStr, sizeof(metaStr), "%d:%d", slot, origDef);
	results.AddItem(metaStr, "meta", ITEMDRAW_IGNORE);

	int total = (g_aAnyHatCatalog != null) ? g_aAnyHatCatalog.Length : 0;
	for (int i = 0; i < total; i++)
	{
		AnyHatInfo info;
		g_aAnyHatCatalog.GetArray(i, info);
		if (!(info.classMask & bit))
			continue;

		if (StrContains(info.name, query, false) != -1)
		{
			if (matchCount == 0)
				firstMatchDef = info.defIndex;
			matchCount++;

			char defStr[12];
			IntToString(info.defIndex, defStr, sizeof(defStr));
			results.AddItem(defStr, info.name);
		}
	}

	if (matchCount == 0)
	{
		delete results;
		CPrintToChat(client, "%s No hats matching \"\x03%s\x01\" were found for your current class.", PLUGIN_CHATTAG, query);
		AnyHat_DisplayPickerMenu(client, slot, origDef);
		return;
	}

	// Single match? Equip immediately! (e.g. typing "backwards" -> Backwards Ballcap)
	if (matchCount == 1)
	{
		delete results;
		AnyHat_SetSlotHat(client, slot, firstMatchDef, origDef);
		return;
	}

	results.ExitBackButton = true;
	results.Display(client, 30);
}

public Action Command_GiveHat(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (g_bCosmeticsModeBlocked)
	{
		CPrintToChat(client, "%s Cosmetic customization is disabled in this gamemode.", PLUGIN_CHATTAG);
		return Plugin_Handled;
	}

	int cls = TF2_GetPlayerClassInt(client);
	// Pick first free slot, or slot 0 if all 3 are filled
	int targetSlot = 0;
	for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
	{
		if (g_iAnyHatDef[client][cls][s] <= 0)
		{
			targetSlot = s;
			break;
		}
	}

	if (args < 1)
	{
		AnyHat_DisplayPickerMenu(client, targetSlot);
		return Plugin_Handled;
	}

	char query[64];
	GetCmdArgString(query, sizeof(query));
	TrimString(query);
	StripQuotes(query);

	if (query[0] == '\0')
	{
		AnyHat_DisplayPickerMenu(client, targetSlot);
		return Plugin_Handled;
	}

	AnyHat_RunSearch(client, targetSlot, query);
	return Plugin_Handled;
}
