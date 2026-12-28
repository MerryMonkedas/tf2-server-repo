// =========================================================================
// Any-Weapon Equipper + Search-by-Name (integrated into /loadout & /weapons)
// =========================================================================

#if !defined MAX_ANYWEP_SLOTS
#define MAX_ANYWEP_SLOTS 5
#endif

enum struct AnyWepInfo
{
	int defIndex;
	int classMask;
	int slotPerClass[10];
	bool isWearable;
	char name[64];
}

ArrayList g_aAnyWepCatalog = null;
ArrayList g_aAnyWepPendingSchema = null;
int g_iAnyWepSchemaCursor = 0;
bool g_bAnyWepCatalogReady = false;
Handle g_hAnyWepEquipWearable = null;
Cookie g_hAnyWepCookies[MAX_CLASSES + 1];

int g_iSlotPrimaryIdx = 0;
int g_iSlotSecondaryIdx = 1;
int g_iSlotMeleeIdx = 2;
int g_iSlotBuildingIdx = 4;
int g_iSlotPDA2Idx = 6;

int g_iAnyWepDef[MAXPLAYERS + 1][MAX_CLASSES + 1][MAX_ANYWEP_SLOTS];
float g_fLastAnyWepApply[MAXPLAYERS + 1];

bool g_bSearchingAnyWep[MAXPLAYERS + 1];
int g_iSearchingAnyWepSlot[MAXPLAYERS + 1];

void AnyWep_OnPluginStart()
{
	g_hAnyWepEquipWearable = AnyWep_LoadEquipWearableSDK();

	RegConsoleCmd("sm_givewep", Command_GiveWep, "Search and equip any TF2 weapon by name: !givewep <name>");
	RegAdminCmd("sm_givew", Command_AdminGiveCrossClassWeapon, ADMFLAG_GENERIC, "Give any TF2 weapon to target(s) regardless of class: !givew <target> <weapon name or id>");
	RegAdminCmd("sm_giveweapon", Command_AdminGiveCrossClassWeapon, ADMFLAG_GENERIC, "Give any TF2 weapon to target(s) regardless of class: !giveweapon <target> <weapon name or id>");
	HookEvent("post_inventory_application", Event_AnyWepPostInventory, EventHookMode_Post);
	HookEvent("player_spawn", Event_AnyWepPlayerSpawn, EventHookMode_Post);

	for (int c = 1; c <= MAX_CLASSES; c++)
	{
		char cookieName[32], cookieDesc[64];
		FormatEx(cookieName, sizeof(cookieName), "tf2_anywep_c%d", c);
		FormatEx(cookieDesc, sizeof(cookieDesc), "Saved Any-Weapon slots for TF2 class %d", c);
		g_hAnyWepCookies[c] = RegClientCookie(cookieName, cookieDesc, CookieAccess_Public);
	}

	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		AnyWep_ResetClient(i);
		if (i <= MaxClients && IsClientInGame(i) && !IsFakeClient(i) && AreClientCookiesCached(i))
		{
			AnyWep_LoadClientCookies(i);
		}
	}

	CreateTimer(1.2, Timer_StartAnyWepCatalogBuild, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_StartAnyWepCatalogBuild(Handle timer)
{
	AnyWep_StartAsyncCatalogBuild();
	return Plugin_Stop;
}

void AnyWep_StartAsyncCatalogBuild()
{
	if (g_bAnyWepCatalogReady || g_aAnyWepPendingSchema != null)
		return;

	delete g_aAnyWepCatalog;
	g_aAnyWepCatalog = new ArrayList(sizeof(AnyWepInfo));
	g_aAnyWepPendingSchema = TF2Econ_GetItemList();
	g_iAnyWepSchemaCursor = 0;

	if (g_aAnyWepPendingSchema == null)
		return;

	RequestFrame(Frame_BuildAnyWepCatalogChunk);
}

int AnyWep_MapLoadoutToWeaponSlot(int cls, int loadoutSlot)
{
	if (cls == view_as<int>(TFClass_Spy))
	{
		if (loadoutSlot == g_iSlotSecondaryIdx) return 0; // Revolver
		if (loadoutSlot == g_iSlotBuildingIdx)  return 1; // Sapper
		if (loadoutSlot == g_iSlotMeleeIdx)     return 2; // Knife
		if (loadoutSlot == g_iSlotPDA2Idx)      return 4; // Invis Watch
		return -1;
	}

	if (loadoutSlot == g_iSlotPrimaryIdx)   return 0;
	if (loadoutSlot == g_iSlotSecondaryIdx) return 1;
	if (loadoutSlot == g_iSlotMeleeIdx)     return 2;
	return -1;
}

public void Frame_BuildAnyWepCatalogChunk()
{
	if (g_aAnyWepPendingSchema == null)
		return;

	char clsName[64], itemName[64];
	int len = g_aAnyWepPendingSchema.Length;
	int end = g_iAnyWepSchemaCursor + 150;
	if (end > len)
		end = len;

	for (int i = g_iAnyWepSchemaCursor; i < end; i++)
	{
		int defIndex = g_aAnyWepPendingSchema.Get(i);
		// Skip invalid, Grappling Hook, and all War Paint / Decorated weapon variants (15000+ or Decorated quality 15)
		if (defIndex <= 0 || defIndex == 1152 || defIndex >= 15000)
			continue;
		if (TF2Econ_GetItemQuality(defIndex) == 15)
			continue;

		if (!TF2Econ_GetItemClassName(defIndex, clsName, sizeof(clsName)))
			continue;

		bool isWep = (StrContains(clsName, "tf_weapon_", false) == 0 || StrEqual(clsName, "saxxy", false));
		bool isWearable = (StrContains(clsName, "tf_wearable", false) == 0);
		if (!isWep && !isWearable)
			continue;

		int classMask = 0;
		int slotPerClass[10];
		for (int c = 0; c < 10; c++)
			slotPerClass[c] = -1;

		for (int c = 1; c <= 9; c++)
		{
			int lSlot = TF2Econ_GetItemLoadoutSlot(defIndex, view_as<TFClassType>(c));
			int wSlot = AnyWep_MapLoadoutToWeaponSlot(c, lSlot);
			if (wSlot != -1)
			{
				classMask |= (1 << c);
				slotPerClass[c] = wSlot;
			}
		}

		if (classMask == 0)
			continue;

		if (!TF2Econ_GetItemName(defIndex, itemName, sizeof(itemName)) || itemName[0] == '\0')
			continue;

		// Skip internal strange/stock duplicates, promo duplicates, and botkiller reskin spam
		if (StrContains(itemName, "Upgradeable", false) != -1
			|| StrContains(itemName, "Botkiller", false) != -1
			|| StrContains(itemName, "TF_WEAPON_", false) != -1
			|| StrContains(itemName, "Deflector", false) != -1
			|| StrContains(itemName, "Promo ", false) == 0
			|| StrContains(itemName, "Beta ", false) == 0)
		{
			continue;
		}

		// Clean trailing year suffixes (e.g., "Festive Force-A-Nature 2013" -> "Festive Force-A-Nature")
		static const char yearSuffixes[][] = { " 2011", " 2012", " 2013", " 2014", " 2015" };
		for (int y = 0; y < sizeof(yearSuffixes); y++)
		{
			int sLen = strlen(itemName);
			int yLen = strlen(yearSuffixes[y]);
			if (sLen > yLen && StrEqual(itemName[sLen - yLen], yearSuffixes[y], false))
			{
				itemName[sLen - yLen] = '\0';
				break;
			}
		}

		// Deduplicate identical cleaned names for the same class set
		bool duplicate = false;
		int curLen = g_aAnyWepCatalog.Length;
		for (int d = 0; d < curLen; d++)
		{
			AnyWepInfo existing;
			g_aAnyWepCatalog.GetArray(d, existing);
			if (existing.classMask == classMask && StrEqual(existing.name, itemName, false))
			{
				duplicate = true;
				break;
			}
		}
		if (duplicate)
			continue;

		AnyWepInfo info;
		info.defIndex = defIndex;
		info.classMask = classMask;
		for (int c = 0; c < 10; c++)
			info.slotPerClass[c] = slotPerClass[c];
		info.isWearable = isWearable;
		strcopy(info.name, sizeof(info.name), itemName);
		g_aAnyWepCatalog.PushArray(info);
	}

	g_iAnyWepSchemaCursor = end;
	if (g_iAnyWepSchemaCursor < len)
	{
		RequestFrame(Frame_BuildAnyWepCatalogChunk);
	}
	else
	{
		delete g_aAnyWepPendingSchema;
		g_aAnyWepCatalog.SortCustom(SortAnyWepCatalog);
		g_bAnyWepCatalogReady = true;
		LogMessage("[Weapons] Cached %d equippable weapons for Any-Weapon equipper.", g_aAnyWepCatalog.Length);
	}
}

public int SortAnyWepCatalog(int idx1, int idx2, Handle array, Handle hndl)
{
	ArrayList list = view_as<ArrayList>(array);
	AnyWepInfo a, b;
	list.GetArray(idx1, a);
	list.GetArray(idx2, b);
	return strcmp(a.name, b.name, false);
}

public void OnClientCookiesCached(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	AnyWep_LoadClientCookies(client);
	if (IsClientInGame(client) && IsPlayerAlive(client))
		AnyWep_ApplyClientWeapons(client);
}

void AnyWep_ResetClient(int client)
{
	if (client <= 0 || client > MAXPLAYERS)
		return;

	g_bSearchingAnyWep[client] = false;
	g_iSearchingAnyWepSlot[client] = 0;
	g_fLastAnyWepApply[client] = 0.0;

	for (int c = 0; c <= MAX_CLASSES; c++)
	{
		for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
		{
			g_iAnyWepDef[client][c][s] = -1;
		}
	}
}

void AnyWep_LoadClientCookies(int client)
{
	char val[64], parts[MAX_ANYWEP_SLOTS][12];
	for (int c = 1; c <= MAX_CLASSES; c++)
	{
		if (g_hAnyWepCookies[c] == null)
			continue;

		val[0] = '\0';
		GetClientCookie(client, g_hAnyWepCookies[c], val, sizeof(val));
		if (val[0] == '\0')
			continue;

		int n = ExplodeString(val, ",", parts, MAX_ANYWEP_SLOTS, sizeof(parts[]));
		for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
		{
			int def = (s < n) ? StringToInt(parts[s]) : -1;
			g_iAnyWepDef[client][c][s] = (def > 0) ? def : -1;
		}
	}
}

void AnyWep_ClearAllClientCookies(int client)
{
	if (client <= 0 || client > MaxClients)
		return;

	for (int c = 1; c <= MAX_CLASSES; c++)
	{
		for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
			g_iAnyWepDef[client][c][s] = -1;
		AnyWep_SaveClassCookie(client, c);
	}
}

public void Frame_GiveAnyWepFromHook(DataPack dp)
{
	dp.Reset();
	int client   = GetClientOfUserId(dp.ReadCell());
	int cls      = dp.ReadCell();
	int slot     = dp.ReadCell();
	int defIndex = dp.ReadCell();
	delete dp;

	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;
	if (TF2_GetPlayerClassInt(client) != cls)
		return;
	if (g_iAnyWepDef[client][cls][slot] != defIndex)
		return;

	AnyWep_GiveSlotWeapon(client, cls, slot, defIndex);
}

void AnyWep_SaveClassCookie(int client, int cls)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client) || !AreClientCookiesCached(client))
		return;
	if (cls < 1 || cls > MAX_CLASSES || g_hAnyWepCookies[cls] == null)
		return;

	char val[64];
	FormatEx(val, sizeof(val), "%d,%d,%d,%d,%d",
		g_iAnyWepDef[client][cls][0],
		g_iAnyWepDef[client][cls][1],
		g_iAnyWepDef[client][cls][2],
		g_iAnyWepDef[client][cls][3],
		g_iAnyWepDef[client][cls][4]);
	SetClientCookie(client, g_hAnyWepCookies[cls], val);
}

Handle AnyWep_LoadEquipWearableSDK()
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

	return null;
}

public void Event_AnyWepPlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		g_fLastAnyWepApply[client] = 0.0;
}

public void Event_AnyWepPostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	RequestFrame(Frame_ApplyAnyWepPostInventory, userid);
}

public void Frame_ApplyAnyWepPostInventory(any userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	// Regular weapons are now swapped natively inside TF2Items_OnGiveNamedItem (zero resupply drop loop!).
	// Here we only equip wearable weapons (Gunboats, Shields, Razorback) or missing slots.
	AnyWep_ApplyClientWeapons(client, true);
}

void AnyWep_ApplyClientWeapons(int client, bool wearablesOnly = false)
{
	if (g_bWeaponsModeBlocked || client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	int cls = TF2_GetPlayerClassInt(client);
	if (cls < 1 || cls > MAX_CLASSES)
		return;

	char clsName[64];
	for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
	{
		int def = g_iAnyWepDef[client][cls][s];
		if (def <= 0)
			continue;

		if (wearablesOnly)
		{
			if (!TF2Econ_GetItemClassName(def, clsName, sizeof(clsName)))
				continue;
			if (StrContains(clsName, "tf_wearable", false) != 0)
				continue;
		}

		// Skip if the player ALREADY has this exact custom weapon equipped in this slot
		int curWep = GetPlayerWeaponSlot(client, s);
		if (curWep > MaxClients && IsValidEntity(curWep) && HasEntProp(curWep, Prop_Send, "m_iItemDefinitionIndex"))
		{
			int curDef = GetEntProp(curWep, Prop_Send, "m_iItemDefinitionIndex");
			int strangeDef = TF2ItemPlugin_GetStrangeVariant(def);
			if (curDef == def || (strangeDef != -1 && curDef == strangeDef))
				continue;
		}

		AnyWep_GiveSlotWeapon(client, cls, s, def);
	}
}

static void AnyWep_RemoveWearableInSlot(int client, int cls, int targetWeaponSlot)
{
	static const char wearableClasses[][] = { "tf_wearable", "tf_wearable_demoshield", "tf_wearable_razorback" };
	for (int k = 0; k < sizeof(wearableClasses); k++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, wearableClasses[k])) != -1)
		{
			if (!IsValidEntity(ent) || GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") != client)
				continue;

			int def = GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex");
			int lSlot = TF2Econ_GetItemLoadoutSlot(def, view_as<TFClassType>(cls));
			if (AnyWep_MapLoadoutToWeaponSlot(cls, lSlot) == targetWeaponSlot)
			{
				TF2_RemoveWearable(client, ent);
			}
		}
	}
}

int AnyWep_GiveSlotWeapon(int client, int cls, int slot, int defIndex)
{
	if (g_bWeaponsModeBlocked || !IsValidClient(client) || !IsPlayerAlive(client))
		return -1;

	if (!TF2Econ_IsValidItemDefinition(defIndex))
		return -1;

	char clsName[64];
	if (!TF2Econ_GetItemClassName(defIndex, clsName, sizeof(clsName)))
		return -1;

	TF2Econ_TranslateWeaponEntForClass(clsName, sizeof(clsName), view_as<TFClassType>(cls));
	bool isWearable = (StrContains(clsName, "tf_wearable", false) == 0);

	if (isWearable && g_hAnyWepEquipWearable == null)
	{
		CPrintToChat(client, "%s Wearable weapons are not available right now.", PLUGIN_CHATTAG);
		return -1;
	}

	// Check if player has active customizations (War Paint / Unusual / Australium / Killstreak / Spells) for this weapon
	int giveDef = defIndex;
	int strangeDef = TF2ItemPlugin_GetStrangeVariant(defIndex);
	bool applyCustom = (
		!isWearable &&
		g_inventories[client][cls][slot].isActiveOverride &&
		(g_inventories[client][cls][slot].weaponDefIndex == defIndex
			|| g_inventories[client][cls][slot].stockWeaponDefIndex == defIndex
			|| (strangeDef != -1 && g_inventories[client][cls][slot].weaponDefIndex == strangeDef))
	);

	if (applyCustom && strangeDef != -1 && strangeDef != defIndex)
		giveDef = strangeDef;

	int flags = applyCustom
		? (OVERRIDE_ALL | PRESERVE_ATTRIBUTES | FORCE_GENERATION)
		: (OVERRIDE_CLASSNAME | OVERRIDE_ITEM_DEF | OVERRIDE_ITEM_LEVEL | OVERRIDE_ITEM_QUALITY | PRESERVE_ATTRIBUTES | FORCE_GENERATION);

	Handle hItem = TF2Items_CreateItem(flags);
	if (hItem == null)
		return -1;

	TF2Items_SetClassname(hItem, clsName);
	TF2Items_SetItemIndex(hItem, giveDef);
	TF2Items_SetLevel(hItem, 5);

	if (applyCustom)
	{
		int quality = TF2ItemPlugin_GetWeaponQuality(client, cls, slot, giveDef);
		TF2Items_SetQuality(hItem, quality != -1 ? quality : (g_inventories[client][cls][slot].warPaintId != -1 ? TF2Quality_Decorated : TF2Quality_Unique));
		TF2Items_SetNumAttributes(hItem, 13);
		TF2ItemPlugin_TF2Items_ApplyAustralium(client, cls, slot, hItem, giveDef);
		TF2ItemPlugin_TF2Items_ApplyFestive(client, cls, slot, hItem, giveDef);
		TF2ItemPlugin_TF2Items_ApplyKillstreak(client, cls, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplySpell(client, cls, slot, hItem);
		TF2ItemPlugin_TF2Items_ApplyUnusualEffect(client, cls, slot, hItem, giveDef);
		TF2ItemPlugin_TF2Items_ApplyWarPaint(client, cls, slot, hItem, giveDef);
	}
	else if (giveDef == 1071)
	{
		// Golden Frying Pan: explicitly apply gold material + turn-to-gold statue attributes
		TF2Items_SetQuality(hItem, TF2Quality_Strange);
		TF2Items_SetFlags(hItem, OVERRIDE_ALL | PRESERVE_ATTRIBUTES | FORCE_GENERATION);
		TF2Items_SetNumAttributes(hItem, 4);
		TF2Items_SetAttribute(hItem, 0, 150, 1.0);   // Turn to gold on kill
		TF2Items_SetAttribute(hItem, 1, 542, 1.0);   // Gold material style
		TF2Items_SetAttribute(hItem, 2, 2027, 1.0);  // Is Australium item
		TF2Items_SetAttribute(hItem, 3, 2022, 1.0);  // Loot rarity
	}
	else
	{
		TF2Items_SetQuality(hItem, TF2Quality_Unique);
	}

	int ent = TF2Items_GiveNamedItem(client, hItem);
	delete hItem;

	if (ent <= MaxClients || !IsValidEntity(ent))
		return -1;

	// Remove the old weapon/wearable in this slot ONLY after the new entity succeeded
	int existing = GetPlayerWeaponSlot(client, slot);
	if (existing > MaxClients && existing != ent && IsValidEntity(existing))
	{
		RemovePlayerItem(client, existing);
		AcceptEntityInput(existing, "Kill");
	}
	AnyWep_RemoveWearableInSlot(client, cls, slot);

	if (HasEntProp(ent, Prop_Send, "m_bValidatedAttachedEntity"))
		SetEntProp(ent, Prop_Send, "m_bValidatedAttachedEntity", 1);

	if (StrEqual(clsName, "tf_weapon_builder", false) && cls == view_as<int>(TFClass_Spy))
	{
		SetEntProp(ent, Prop_Send, "m_iObjectType", 3);
		SetEntProp(ent, Prop_Data, "m_iSubType", 3);
	}

	if (isWearable)
	{
		SDKCall(g_hAnyWepEquipWearable, client, ent);
	}
	else
	{
		EquipPlayerWeapon(client, ent);
		// Use native client weapon switch (triggers Deploy() cleanly so tf_use_min_viewmodels & viewmodel_fov are preserved!)
		int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
		if (active == -1 || !IsValidEntity(active) || active == existing)
		{
			FakeClientCommand(client, "use %s", clsName);
		}
	}

	return ent;
}

// =========================================================================
// Menus & Chat Search for Any-Weapon Equipper
// =========================================================================

void AnyWep_GetSlotLabel(int cls, int slot, char[] buffer, int maxlen)
{
	if (cls == view_as<int>(TFClass_Spy))
	{
		switch (slot)
		{
			case 0: strcopy(buffer, maxlen, "Revolver");
			case 1: strcopy(buffer, maxlen, "Sapper");
			case 2: strcopy(buffer, maxlen, "Knife");
			case 4: strcopy(buffer, maxlen, "Invis Watch");
			default: strcopy(buffer, maxlen, "Weapon");
		}
		return;
	}

	switch (slot)
	{
		case 0: strcopy(buffer, maxlen, "Primary");
		case 1: strcopy(buffer, maxlen, "Secondary");
		case 2: strcopy(buffer, maxlen, "Melee");
		default: strcopy(buffer, maxlen, "Weapon");
	}
}

void AnyWep_DisplaySlotMenu(int client)
{
	if (!IsValidClient(client) || !IsPlayerAlive(client))
		return;

	int cls = TF2_GetPlayerClassInt(client);
	char className[32];
	TF2ItemPlugin_GetTFClassName(view_as<TFClassType>(cls), className, sizeof(className));

	Menu menu = new Menu(MenuHandler_AnyWepSlot);
	menu.SetTitle("Equip Any Weapon / %s\nPick a slot to swap to any TF2 weapon:", className);

	int slots[4];
	int slotCount = 3;
	slots[0] = 0;
	slots[1] = 1;
	slots[2] = 2;
	if (cls == view_as<int>(TFClass_Spy))
	{
		slots[3] = 4;
		slotCount = 4;
	}

	for (int i = 0; i < slotCount; i++)
	{
		int s = slots[i];
		char sLabel[24], curName[64], itemKey[12], display[112];
		AnyWep_GetSlotLabel(cls, s, sLabel, sizeof(sLabel));

		int overDef = g_iAnyWepDef[client][cls][s];
		if (overDef > 0 && TF2Econ_GetItemName(overDef, curName, sizeof(curName)))
		{
			FormatEx(display, sizeof(display), "%s: %s [Custom]", sLabel, curName);
		}
		else
		{
			int wep = GetPlayerWeaponSlot(client, s);
			if (wep != -1 && IsValidEntity(wep) && HasEntProp(wep, Prop_Send, "m_iItemDefinitionIndex"))
			{
				int def = GetEntProp(wep, Prop_Send, "m_iItemDefinitionIndex");
				TF2Econ_GetItemName(def, curName, sizeof(curName));
				FormatEx(display, sizeof(display), "%s: %s", sLabel, curName);
			}
			else
			{
				FormatEx(display, sizeof(display), "%s: (Wearable / Default)", sLabel);
			}
		}

		IntToString(s, itemKey, sizeof(itemKey));
		menu.AddItem(itemKey, display);
	}

	menu.AddItem("reset_class", "Reset All Swapped Weapons (Use My Inventory)");
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_AnyWepSlot(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
	{
		TF2ItemPlugin_Menus_LoadoutHub(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	char info[24];
	menu.GetItem(param, info, sizeof(info));

	if (StrEqual(info, "reset_class"))
	{
		int cls = TF2_GetPlayerClassInt(client);
		for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
			g_iAnyWepDef[client][cls][s] = -1;
		AnyWep_SaveClassCookie(client, cls);
		if (IsPlayerAlive(client))
			SDKCall(hRegen, client, false);
		CPrintToChat(client, "%s Restored your normal inventory weapons for this class.", PLUGIN_CHATTAG);
		AnyWep_DisplaySlotMenu(client);
		return 0;
	}

	int slot = StringToInt(info);
	AnyWep_DisplayPickerMenu(client, slot);
	return 0;
}

void AnyWep_DisplayPickerMenu(int client, int slot, const char[] filter = "")
{
	if (!IsValidClient(client) || !IsPlayerAlive(client))
		return;

	if (!g_bAnyWepCatalogReady || g_aAnyWepCatalog == null)
	{
		AnyWep_StartAsyncCatalogBuild();
		CPrintToChat(client, "%s Loading weapon catalog... try again in a second!", PLUGIN_CHATTAG);
		return;
	}

	int cls = TF2_GetPlayerClassInt(client);
	char className[32], slotName[24];
	TF2ItemPlugin_GetTFClassName(view_as<TFClassType>(cls), className, sizeof(className));
	AnyWep_GetSlotLabel(cls, slot, slotName, sizeof(slotName));

	Menu menu = new Menu(MenuHandler_AnyWepPicker);
	if (filter[0] != '\0')
		menu.SetTitle("Equip Any Weapon / %s / %s\nSearch: \"%s\"", className, slotName, filter);
	else
		menu.SetTitle("Equip Any Weapon / %s / %s", className, slotName);

	char slotStr[8];
	IntToString(slot, slotStr, sizeof(slotStr));
	menu.AddItem(slotStr, "slot", ITEMDRAW_IGNORE);

	menu.AddItem("search", "Search Weapon by Name...");
	if (g_iAnyWepDef[client][cls][slot] > 0)
		menu.AddItem("clear", "Reset to My Own Equipped Weapon");

	int curDef = g_iAnyWepDef[client][cls][slot];
	int len = g_aAnyWepCatalog.Length;
	int added = 0;

	for (int i = 0; i < len; i++)
	{
		AnyWepInfo info;
		g_aAnyWepCatalog.GetArray(i, info);

		if (!(info.classMask & (1 << cls)))
			continue;
		if (info.slotPerClass[cls] != slot)
			continue;
		if (filter[0] != '\0' && StrContains(info.name, filter, false) == -1)
			continue;

		char key[16], label[80];
		IntToString(info.defIndex, key, sizeof(key));
		if (curDef == info.defIndex)
			FormatEx(label, sizeof(label), "[X] %s", info.name);
		else
			strcopy(label, sizeof(label), info.name);

		menu.AddItem(key, label);
		added++;
	}

	if (added == 0 && filter[0] != '\0')
		menu.AddItem("", "No matching weapons found for this slot.", ITEMDRAW_DISABLED);

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_AnyWepPicker(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	char slotStr[8];
	menu.GetItem(0, slotStr, sizeof(slotStr));
	int slot = StringToInt(slotStr);

	if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
	{
		AnyWep_DisplaySlotMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client) || !IsPlayerAlive(client))
		return 0;

	char info[24];
	menu.GetItem(param, info, sizeof(info));

	int cls = TF2_GetPlayerClassInt(client);

	if (StrEqual(info, "search"))
	{
		g_bSearchingAnyWep[client] = true;
		g_iSearchingAnyWepSlot[client] = slot;
		CPrintToChat(client, "%s Type part of a weapon's name in chat to search (or type 'cancel').", PLUGIN_CHATTAG);
		return 0;
	}

	if (StrEqual(info, "clear"))
	{
		g_iAnyWepDef[client][cls][slot] = -1;
		AnyWep_SaveClassCookie(client, cls);
		SDKCall(hRegen, client, false);
		CPrintToChat(client, "%s Restored your own equipped weapon for this slot.", PLUGIN_CHATTAG);
		AnyWep_DisplaySlotMenu(client);
		return 0;
	}

	int defIndex = StringToInt(info);
	if (defIndex <= 0)
		return 0;

	g_iAnyWepDef[client][cls][slot] = defIndex;
	AnyWep_SaveClassCookie(client, cls);

	int ent = AnyWep_GiveSlotWeapon(client, cls, slot, defIndex);
	char wepName[64];
	TF2Econ_GetItemName(defIndex, wepName, sizeof(wepName));
	CPrintToChat(client, "%s Equipped \x0733CCFF%s\x01! You can also customize it in \x07FFD700/loadout\x01.", PLUGIN_CHATTAG, wepName);

	if (ent > MaxClients && IsValidEntity(ent) && !StrEqual(info, "clear"))
	{
		char entCls[64];
		GetEntityClassname(ent, entCls, sizeof(entCls));
		if (StrContains(entCls, "tf_wearable", false) == -1)
		{
			// Open the weapon customization menu directly so they can immediately paint/unusual/killstreak it!
			TF2ItemPlugin_Menus_WeaponMenu(client, slot, wepName, ent);
			return 0;
		}
	}

	AnyWep_DisplaySlotMenu(client);
	return 0;
}

public Action Command_GiveWep(int client, int args)
{
	if (!IsValidClient(client))
		return Plugin_Handled;

	if (g_bWeaponsModeBlocked)
	{
		CPrintToChat(client, "%s Weapon customization is disabled in this gamemode.", PLUGIN_CHATTAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		CPrintToChat(client, "%s You must be alive to equip weapons.", PLUGIN_CHATTAG);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		AnyWep_DisplaySlotMenu(client);
		return Plugin_Handled;
	}

	if (!g_bAnyWepCatalogReady || g_aAnyWepCatalog == null)
	{
		AnyWep_StartAsyncCatalogBuild();
		CPrintToChat(client, "%s Loading weapon catalog... try again in a second!", PLUGIN_CHATTAG);
		return Plugin_Handled;
	}

	char query[64];
	GetCmdArgString(query, sizeof(query));
	TrimString(query);
	StripQuotes(query);

	int cls = TF2_GetPlayerClassInt(client);
	char className[32];
	TF2ItemPlugin_GetTFClassName(view_as<TFClassType>(cls), className, sizeof(className));

	Menu menu = new Menu(MenuHandler_AnyWepGlobalSearch);
	menu.SetTitle("Weapon Search (%s): \"%s\"", className, query);

	int len = g_aAnyWepCatalog.Length;
	int added = 0;
	for (int i = 0; i < len; i++)
	{
		AnyWepInfo info;
		g_aAnyWepCatalog.GetArray(i, info);

		if (!(info.classMask & (1 << cls)))
			continue;
		if (StrContains(info.name, query, false) == -1)
			continue;

		char key[24], sLabel[24], label[96];
		AnyWep_GetSlotLabel(cls, info.slotPerClass[cls], sLabel, sizeof(sLabel));
		FormatEx(key, sizeof(key), "%d:%d", info.slotPerClass[cls], info.defIndex);
		FormatEx(label, sizeof(label), "%s [%s]", info.name, sLabel);
		menu.AddItem(key, label);
		added++;
	}

	if (added == 0)
	{
		delete menu;
		CPrintToChat(client, "%s No weapons matching \"%s\" found for %s.", PLUGIN_CHATTAG, query, className);
		return Plugin_Handled;
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

public int MenuHandler_AnyWepGlobalSearch(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
	{
		AnyWep_DisplaySlotMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client) || !IsPlayerAlive(client))
		return 0;

	char key[24], parts[2][12];
	menu.GetItem(param, key, sizeof(key));
	if (ExplodeString(key, ":", parts, 2, sizeof(parts[])) != 2)
		return 0;

	int slot = StringToInt(parts[0]);
	int defIndex = StringToInt(parts[1]);
	int cls = TF2_GetPlayerClassInt(client);

	g_iAnyWepDef[client][cls][slot] = defIndex;
	AnyWep_SaveClassCookie(client, cls);
	AnyWep_GiveSlotWeapon(client, cls, slot, defIndex);

	char wepName[64];
	TF2Econ_GetItemName(defIndex, wepName, sizeof(wepName));
	CPrintToChat(client, "%s Equipped \x0733CCFF%s\x01!", PLUGIN_CHATTAG, wepName);
	return 0;
}

bool AnyWep_HandleChatSearch(int client, const char[] message)
{
	if (!g_bSearchingAnyWep[client])
		return false;

	g_bSearchingAnyWep[client] = false;
	char query[64];
	strcopy(query, sizeof(query), message);
	TrimString(query);
	StripQuotes(query);

	if (StrEqual(query, "cancel", false) || query[0] == '\0')
	{
		CPrintToChat(client, "%s Weapon search cancelled.", PLUGIN_CHATTAG);
		AnyWep_DisplayPickerMenu(client, g_iSearchingAnyWepSlot[client]);
		return true;
	}

	AnyWep_DisplayPickerMenu(client, g_iSearchingAnyWepSlot[client], query);
	return true;
}

// =========================================================================
// Admin Cross-Class Weapon Giver (!givew / !giveweapon <target> <name|id>)
// =========================================================================

char g_sAdminGiveWepTarget[MAXPLAYERS + 1][MAX_TARGET_LENGTH];

static bool AnyWep_ResolveNativeClassAndSlot(int defIndex, int &outNativeCls, int &outSlot)
{
	for (int c = 1; c <= 9; c++)
	{
		int lSlot = TF2Econ_GetItemLoadoutSlot(defIndex, view_as<TFClassType>(c));
		int wSlot = AnyWep_MapLoadoutToWeaponSlot(c, lSlot);
		if (wSlot >= 0 && wSlot < MAX_ANYWEP_SLOTS)
		{
			outNativeCls = c;
			outSlot = wSlot;
			return true;
		}
	}
	return false;
}

bool AnyWep_GiveCrossClassWeapon(int target, int defIndex)
{
	if (!IsValidClient(target) || !IsPlayerAlive(target))
		return false;

	if (!TF2Econ_IsValidItemDefinition(defIndex))
		return false;

	char clsName[64];
	if (!TF2Econ_GetItemClassName(defIndex, clsName, sizeof(clsName)))
		return false;

	int nativeCls = TF2_GetPlayerClassInt(target);
	int slot = 0;
	if (!AnyWep_ResolveNativeClassAndSlot(defIndex, nativeCls, slot))
		return false;

	TF2Econ_TranslateWeaponEntForClass(clsName, sizeof(clsName), view_as<TFClassType>(nativeCls));
	bool isWearable = (StrContains(clsName, "tf_wearable", false) == 0);
	if (isWearable && g_hAnyWepEquipWearable == null)
		return false;

	int flags = OVERRIDE_CLASSNAME | OVERRIDE_ITEM_DEF | OVERRIDE_ITEM_LEVEL | OVERRIDE_ITEM_QUALITY | PRESERVE_ATTRIBUTES | FORCE_GENERATION;
	Handle hItem = TF2Items_CreateItem(flags);
	if (hItem == null)
		return false;

	TF2Items_SetClassname(hItem, clsName);
	TF2Items_SetItemIndex(hItem, defIndex);
	TF2Items_SetLevel(hItem, 5);

	if (defIndex == 1071)
	{
		TF2Items_SetQuality(hItem, TF2Quality_Strange);
		TF2Items_SetFlags(hItem, OVERRIDE_ALL | PRESERVE_ATTRIBUTES | FORCE_GENERATION);
		TF2Items_SetNumAttributes(hItem, 4);
		TF2Items_SetAttribute(hItem, 0, 150, 1.0);
		TF2Items_SetAttribute(hItem, 1, 542, 1.0);
		TF2Items_SetAttribute(hItem, 2, 2027, 1.0);
		TF2Items_SetAttribute(hItem, 3, 2022, 1.0);
	}
	else
	{
		TF2Items_SetQuality(hItem, TF2Quality_Unique);
	}

	int ent = TF2Items_GiveNamedItem(target, hItem);
	delete hItem;

	if (ent <= MaxClients || !IsValidEntity(ent))
		return false;

	// Remove any existing weapon/wearable in that slot on target only after new entity succeeded
	int existing = GetPlayerWeaponSlot(target, slot);
	if (existing > MaxClients && existing != ent && IsValidEntity(existing))
	{
		RemovePlayerItem(target, existing);
		AcceptEntityInput(existing, "Kill");
	}
	AnyWep_RemoveWearableInSlot(target, TF2_GetPlayerClassInt(target), slot);

	if (HasEntProp(ent, Prop_Send, "m_bValidatedAttachedEntity"))
		SetEntProp(ent, Prop_Send, "m_bValidatedAttachedEntity", 1);

	if (StrEqual(clsName, "tf_weapon_builder", false))
	{
		SetEntProp(ent, Prop_Send, "m_iObjectType", 3);
		SetEntProp(ent, Prop_Data, "m_iSubType", 3);
	}

	if (isWearable)
	{
		SDKCall(g_hAnyWepEquipWearable, target, ent);
	}
	else
	{
		EquipPlayerWeapon(target, ent);
		SetEntPropEnt(target, Prop_Send, "m_hActiveWeapon", ent);
	}
	return true;
}

void AnyWep_ExecuteAdminGive(int admin, const char[] targetPattern, int defIndex)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int count = ProcessTargetString(
		targetPattern,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (count <= 0)
	{
		ReplyToTargetError(admin, count);
		return;
	}

	char wepName[64];
	if (!TF2Econ_GetItemName(defIndex, wepName, sizeof(wepName)))
		FormatEx(wepName, sizeof(wepName), "Weapon #%d", defIndex);

	int given = 0;
	for (int i = 0; i < count; i++)
	{
		int t = targetList[i];
		if (AnyWep_GiveCrossClassWeapon(t, defIndex))
		{
			given++;
			if (t != admin)
				CPrintToChat(t, "%s An admin gave you \x0733CCFF%s\x01!", PLUGIN_CHATTAG, wepName);
		}
	}

	if (given == 0)
	{
		ReplyToCommand(admin, "[Weapons] Failed to give '%s' (ID %d).", wepName, defIndex);
		return;
	}

	if (tnIsMl)
		ShowActivity2(admin, "[Weapons] ", "gave %s to %t.", wepName, targetName);
	else
		ShowActivity2(admin, "[Weapons] ", "gave %s to %s.", wepName, targetName);
}

public Action Command_AdminGiveCrossClassWeapon(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[Weapons] Usage: !givew <target> <weapon name or defindex>  (e.g. !givew @me minigun, !givew @all 1071)");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], query[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	// Combine remaining args into weapon query (so multi-word names work without quotes!)
	query[0] = '\0';
	for (int i = 2; i <= args; i++)
	{
		char part[32];
		GetCmdArg(i, part, sizeof(part));
		if (i > 2) StrCat(query, sizeof(query), " ");
		StrCat(query, sizeof(query), part);
	}
	TrimString(query);
	StripQuotes(query);

	// 1. Numeric definition index?
	int numericDef = StringToInt(query);
	if (numericDef > 0 || StrEqual(query, "0"))
	{
		if (!TF2Econ_IsValidItemDefinition(numericDef))
		{
			ReplyToCommand(client, "[Weapons] Invalid item definition index: %d", numericDef);
			return Plugin_Handled;
		}
		AnyWep_ExecuteAdminGive(client, targetArg, numericDef);
		return Plugin_Handled;
	}

	// 2. Name search across ALL classes in the weapon catalog
	if (!g_bAnyWepCatalogReady || g_aAnyWepCatalog == null)
	{
		AnyWep_StartAsyncCatalogBuild();
		ReplyToCommand(client, "[Weapons] Weapon catalog is still loading — try again in a second.");
		return Plugin_Handled;
	}

	int exactMatch = -1;
	int singleMatch = -1;
	int matchCount = 0;

	Menu menu = (client > 0) ? new Menu(MenuHandler_AdminGiveWep) : null;
	if (menu != null)
		menu.SetTitle("Give Weapon to %s: \"%s\"", targetArg, query);

	int len = g_aAnyWepCatalog.Length;
	for (int i = 0; i < len; i++)
	{
		AnyWepInfo info;
		g_aAnyWepCatalog.GetArray(i, info);

		if (StrEqual(info.name, query, false))
		{
			exactMatch = info.defIndex;
			break;
		}
		if (StrContains(info.name, query, false) != -1)
		{
			singleMatch = info.defIndex;
			matchCount++;
			if (menu != null && matchCount <= 60)
			{
				char idStr[12], label[96];
				IntToString(info.defIndex, idStr, sizeof(idStr));
				FormatEx(label, sizeof(label), "%s (ID %d)", info.name, info.defIndex);
				menu.AddItem(idStr, label);
			}
		}
	}

	if (exactMatch != -1)
	{
		delete menu;
		AnyWep_ExecuteAdminGive(client, targetArg, exactMatch);
		return Plugin_Handled;
	}

	if (matchCount == 0)
	{
		delete menu;
		ReplyToCommand(client, "[Weapons] No weapon matching \"%s\" found.", query);
		return Plugin_Handled;
	}

	if (matchCount == 1 || client == 0)
	{
		delete menu;
		AnyWep_ExecuteAdminGive(client, targetArg, singleMatch);
		return Plugin_Handled;
	}

	strcopy(g_sAdminGiveWepTarget[client], sizeof(g_sAdminGiveWepTarget[]), targetArg);
	menu.ExitButton = true;
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int MenuHandler_AdminGiveWep(Menu menu, MenuAction action, int client, int param)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsValidClient(client))
		return 0;

	char idStr[12];
	menu.GetItem(param, idStr, sizeof(idStr));
	int defIndex = StringToInt(idStr);
	AnyWep_ExecuteAdminGive(client, g_sAdminGiveWepTarget[client], defIndex);
	return 0;
}
