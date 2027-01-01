// =========================================================================
// Menus
// =========================================================================

void GetSlotLabel(int slot, char[] out, int maxlen)
{
	switch (slot)
	{
		case 0: strcopy(out, maxlen, "Primary");
		case 1: strcopy(out, maxlen, "Secondary");
		case 2: strcopy(out, maxlen, "Melee");
		default: strcopy(out, maxlen, "Weapon");
	}
}

void GetProjectileLabel(int projType, char[] out, int maxlen)
{
	switch (projType)
	{
		case 0:  strcopy(out, maxlen, "Default");
		case 1:  strcopy(out, maxlen, "Bullets");
		case 2:  strcopy(out, maxlen, "Rockets");
		case 3:  strcopy(out, maxlen, "Grenade Pills");
		case 5:  strcopy(out, maxlen, "Syringes");
		case 6:  strcopy(out, maxlen, "Flares");
		case 8:  strcopy(out, maxlen, "Huntsman Arrows");
		case 11: strcopy(out, maxlen, "Crossbow Bolts");
		case 12: strcopy(out, maxlen, "Cow Mangler Plasma");
		case 13: strcopy(out, maxlen, "Energy Bolts");
		case 17: strcopy(out, maxlen, "Cannonballs");
		case 18: strcopy(out, maxlen, "Rescue Bolts");
		default: Format(out, maxlen, "Type #%d", projType);
	}
}

void GetKBLabel(int kbMode, char[] out, int maxlen)
{
	switch (view_as<KnockbackMode>(kbMode))
	{
		case KB_None:      strcopy(out, maxlen, "Off");
		case KB_Airblast:  strcopy(out, maxlen, "Airblast Push");
		case KB_SkyLaunch: strcopy(out, maxlen, "Sky Launcher");
		case KB_MegaYeet:  strcopy(out, maxlen, "Mega Yeet");
		default:           strcopy(out, maxlen, "Off");
	}
}

void GetOnHitLabel(int eff, char[] out, int maxlen)
{
	switch (view_as<OnHitEffect>(eff))
	{
		case OnHit_None:       strcopy(out, maxlen, "None");
		case OnHit_Ignite:     strcopy(out, maxlen, "Ignite (3s)");
		case OnHit_Bleed:      strcopy(out, maxlen, "Bleed (4s)");
		case OnHit_Jarate:     strcopy(out, maxlen, "Jarate (5s)");
		case OnHit_MadMilk:    strcopy(out, maxlen, "Mad Milk (5s)");
		case OnHit_SpeedBoost: strcopy(out, maxlen, "Speed Boost (3s)");
		case OnHit_MiniCrits:  strcopy(out, maxlen, "Mini-Crits (3s)");
		default:               strcopy(out, maxlen, "None");
	}
}

void GetAbilityLabel(int ab, char[] out, int maxlen)
{
	switch (view_as<ForgeAbility>(ab))
	{
		case Ability_None:         strcopy(out, maxlen, "None");
		case Ability_LaserBeam:    strcopy(out, maxlen, "Laser Beam (MOUSE3)");
		case Ability_ThrowGrenade: strcopy(out, maxlen, "Throw Grenade (MOUSE3)");
		case Ability_CleaverThrow: strcopy(out, maxlen, "Knife/Cleaver Throw (MOUSE3)");
		case Ability_Fireball:     strcopy(out, maxlen, "Throw Flare/Fireball (MOUSE3)");
		default:                   strcopy(out, maxlen, "None");
	}
}

void GetFireRateLabel(float val, char[] out, int maxlen)
{
	if (FloatAbs(val - 0.20) < 0.02)      strcopy(out, maxlen, "5.0x Faster (Hyper)");
	else if (FloatAbs(val - 0.33) < 0.02) strcopy(out, maxlen, "3.0x Faster (Rapid)");
	else if (FloatAbs(val - 0.50) < 0.02) strcopy(out, maxlen, "2.0x Faster");
	else if (FloatAbs(val - 0.75) < 0.02) strcopy(out, maxlen, "1.3x Faster");
	else if (FloatAbs(val - 1.00) < 0.02) strcopy(out, maxlen, "Normal (1.0x)");
	else if (FloatAbs(val - 1.50) < 0.02) strcopy(out, maxlen, "1.5x Slower");
	else if (FloatAbs(val - 2.00) < 0.02) strcopy(out, maxlen, "2.0x Slower");
	else if (FloatAbs(val - 3.00) < 0.02) strcopy(out, maxlen, "3.0x Slower");
	else if (val < 1.0 && val > 0.01)     FormatEx(out, maxlen, "%.1fx Faster", 1.0 / val);
	else                                  FormatEx(out, maxlen, "%.1fx Slower", val);
}

void GetReloadLabel(float val, char[] out, int maxlen)
{
	if (FloatAbs(val - 0.15) < 0.02)      strcopy(out, maxlen, "Instant (6.5x Faster)");
	else if (FloatAbs(val - 0.25) < 0.02) strcopy(out, maxlen, "4.0x Faster");
	else if (FloatAbs(val - 0.35) < 0.02) strcopy(out, maxlen, "3.0x Faster");
	else if (FloatAbs(val - 0.60) < 0.02) strcopy(out, maxlen, "1.7x Faster");
	else if (FloatAbs(val - 0.80) < 0.02) strcopy(out, maxlen, "1.25x Faster");
	else if (FloatAbs(val - 1.00) < 0.02) strcopy(out, maxlen, "Normal (1.0x)");
	else if (FloatAbs(val - 1.50) < 0.02) strcopy(out, maxlen, "1.5x Slower");
	else if (FloatAbs(val - 2.00) < 0.02) strcopy(out, maxlen, "2.0x Slower");
	else if (FloatAbs(val - 3.00) < 0.02) strcopy(out, maxlen, "3.0x Slower");
	else if (val < 1.0 && val > 0.01)     FormatEx(out, maxlen, "%.1fx Faster", 1.0 / val);
	else                                  FormatEx(out, maxlen, "%.1fx Slower", val);
}

void GetSpreadLabel(float val, char[] out, int maxlen)
{
	if (val <= 0.05)      strcopy(out, maxlen, "Pinpoint (OFF)");
	else if (val < 0.95)  FormatEx(out, maxlen, "Tight (%.1fx)", val);
	else if (val <= 1.05) strcopy(out, maxlen, "Normal (1.0x)");
	else                  FormatEx(out, maxlen, "Wide (%.1fx)", val);
}

void AddMarkedOption(Menu menu, const char[] info, const char[] label, bool selected)
{
	char line[96];
	FormatEx(line, sizeof(line), "%s %s", selected ? "[X]" : "[ ]", label);
	menu.AddItem(info, line);
}

void GetSlotWeaponDisplayTitle(int client, int slot, char[] out, int maxlen)
{
	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));

	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep > MaxClients && IsValidEntity(wep) && HasEntProp(wep, Prop_Send, "m_iItemDefinitionIndex"))
	{
		int defIdx = GetEntProp(wep, Prop_Send, "m_iItemDefinitionIndex");
		#if defined __tf_econ_data_included
		if (g_bHasTF2Econ && defIdx >= 0)
		{
			char wepName[48];
			if (TF2Econ_GetItemName(defIdx, wepName, sizeof(wepName)) && wepName[0] != '\0')
			{
				FormatEx(out, maxlen, "%s: %s", slotName, wepName);
				return;
			}
		}
		#endif
	}
	strcopy(out, maxlen, slotName);
}

void StartInMenuPublishPrompt(int client, int slot)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[client][slot].active)
	{
		PrintToChat(client, "%s This slot has no active Forge modifiers yet. Customize it first!", FORGE_TAG);
		ShowCustomizeMenu(client);
		return;
	}

	float now = GetGameTime();
	if (now < g_fNextPublish[client])
	{
		PrintToChat(client, "%s Please wait %.0fs before publishing another recipe.", FORGE_TAG, g_fNextPublish[client] - now);
		return;
	}

	g_fPublishPromptUntil[client] = now + 20.0;
	g_iPublishPromptSlot[client] = slot;
	PrintToChat(client, "%s Type a name for your recipe in chat within \x0320 seconds\x01 (2-40 chars, or type \x03cancel\x01).", FORGE_TAG);
}

public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Continue;

	float now = GetGameTime();

	// 1. In-menu Community Recipe Search chat prompt
	if (g_fSearchPromptUntil[client] > 0.0)
	{
		if (now > g_fSearchPromptUntil[client])
		{
			g_fSearchPromptUntil[client] = 0.0;
		}
		else
		{
			g_fSearchPromptUntil[client] = 0.0;

			char q[48];
			strcopy(q, sizeof(q), sArgs);
			TrimString(q);
			StripQuotes(q);

			if (q[0] == '!' || q[0] == '/')
				return Plugin_Continue;

			if (StrEqual(q, "cancel", false))
			{
				PrintToChat(client, "%s Search cancelled.", FORGE_TAG);
				ShowCommunityRecipes(client);
				return Plugin_Handled;
			}
			if (StrEqual(q, "clear", false) || q[0] == '\0')
			{
				g_sCommunitySearch[client][0] = '\0';
				ShowCommunityRecipes(client);
				return Plugin_Handled;
			}

			strcopy(g_sCommunitySearch[client], sizeof(g_sCommunitySearch[]), q);
			ShowCommunityRecipes(client);
			return Plugin_Handled;
		}
	}

	// 2. In-menu Publish Weapon chat prompt
	if (g_fPublishPromptUntil[client] <= 0.0)
		return Plugin_Continue;

	if (now > g_fPublishPromptUntil[client])
	{
		g_fPublishPromptUntil[client] = 0.0;
		return Plugin_Continue;
	}

	g_fPublishPromptUntil[client] = 0.0;

	char rawName[64];
	strcopy(rawName, sizeof(rawName), sArgs);
	TrimString(rawName);
	StripQuotes(rawName);

	if (rawName[0] == '!' || rawName[0] == '/')
	{
		return Plugin_Continue;
	}

	if (StrEqual(rawName, "cancel", false))
	{
		PrintToChat(client, "%s Recipe publish cancelled.", FORGE_TAG);
		ShowForgeMainMenu(client);
		return Plugin_Handled;
	}

	if (strlen(rawName) < 2 || strlen(rawName) > 40)
	{
		g_fPublishPromptUntil[client] = now + 20.0;
		PrintToChat(client, "%s Recipe name must be between 2 and 40 characters. Try again in chat (or type \x03cancel\x01).", FORGE_TAG);
		return Plugin_Handled;
	}

	if (!IsForgeAllowed(client, true))
		return Plugin_Handled;

	PromptPublishWithWeaponChoice(client, 0, g_iPublishPromptSlot[client], rawName);
	return Plugin_Handled;
}

void ResetClientForgeSlot(int client, int slot)
{
	bool hadSpec = (g_ClientForge[client][slot].specDefIndex > 0);
	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep != -1 && IsValidEntity(wep))
	{
		StripWeaponForgeAttributes(wep, g_ClientForge[client][slot].touchedFireRate, g_ClientForge[client][slot].touchedProjSpeed);
		if (g_iBaseClipWepRef[client][slot] == EntIndexToEntRef(wep))
		{
			if (g_iBaseClip[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iClip1") && GetEntProp(wep, Prop_Send, "m_iClip1") > g_iBaseClip[client][slot])
				SetEntProp(wep, Prop_Send, "m_iClip1", g_iBaseClip[client][slot]);
			if (g_iBaseAmmo[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iPrimaryAmmoType"))
			{
				int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType");
				if (ammoType > 0 && ammoType < 32 && GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType) > g_iBaseAmmo[client][slot])
					SetEntProp(client, Prop_Send, "m_iAmmo", g_iBaseAmmo[client][slot], _, ammoType);
			}
		}
	}
	g_fAppliedClipMult[client][slot] = 1.0;
	ResetRecipe(g_ClientForge[client][slot]);
	SaveClientForgeSlot(client, slot);
	if (hadSpec && IsPlayerAlive(client))
		TF2_RegeneratePlayer(client);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	PrintToChat(client, "%s Reset %s slot to stock.", FORGE_TAG, slotName);
}

void ShowForgeMainMenu(int client)
{
	int slot = g_iEditSlot[client];
	if (slot < 0 || slot >= MAX_SLOTS)
		slot = 0;

	char slotTitle[64];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_ForgeMain);
	menu.SetTitle("Live Weapon Forge\nTarget: %s", slotTitle);

	menu.AddItem("customize",   "Customize Active Weapon");
	menu.AddItem("summary",     "View Weapon Summary Card");
	menu.AddItem("personal",    "My Personal Save Slots (5)");
	menu.AddItem("publish",     "Publish Current Weapon");
	menu.AddItem("presets",     "Built-In Fun Presets");
	menu.AddItem("community",   "Browse / Search Community Recipes");
	menu.AddItem("inspect",     "Inspect a Player's Weapon...");
	menu.AddItem("manage_mine", "Manage My Published Recipes");

	char switchLabel[64];
	int nextSlot = (slot + 1) % MAX_SLOTS;
	char nextSlotName[16];
	GetSlotLabel(nextSlot, nextSlotName, sizeof(nextSlotName));
	FormatEx(switchLabel, sizeof(switchLabel), "Switch Target Slot -> %s", nextSlotName);
	menu.AddItem("switch_slot", switchLabel);

	menu.AddItem("reset_menu",  "Reset Weapon(s) to Stock...");

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ForgeMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "customize"))
	{
		ShowCustomizeMenu(client);
	}
	else if (StrEqual(info, "summary"))
	{
		ShowWeaponSummaryCard(client);
	}
	else if (StrEqual(info, "personal"))
	{
		ShowPersonalSlotsMenu(client);
	}
	else if (StrEqual(info, "publish"))
	{
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	}
	else if (StrEqual(info, "presets"))
	{
		ShowPresetsMenu(client);
	}
	else if (StrEqual(info, "community"))
	{
		ShowCommunityRecipes(client);
	}
	else if (StrEqual(info, "inspect"))
	{
		ShowInspectPlayerPicker(client);
	}
	else if (StrEqual(info, "manage_mine"))
	{
		ShowMyPublishedRecipes(client);
	}
	else if (StrEqual(info, "switch_slot"))
	{
		g_iEditSlot[client] = (g_iEditSlot[client] + 1) % MAX_SLOTS;
		ShowForgeMainMenu(client);
	}
	else if (StrEqual(info, "reset_menu"))
	{
		ShowResetConfirmMenu(client);
	}

	return 0;
}

void ShowResetConfirmMenu(int client)
{
	int slot = g_iEditSlot[client];
	char slotTitle[64], line[96];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_ResetConfirmMenu);
	menu.SetTitle("Reset Forged Weapons\nCurrent Target: %s", slotTitle);

	FormatEx(line, sizeof(line), "Reset This Slot (%s) to Stock", slotTitle);
	menu.AddItem("reset_slot", line);
	menu.AddItem("reset_all",  "Reset ALL Slots to Stock");
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ResetConfirmMenu(Menu menu, MenuAction action, int client, int item)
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

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "reset_slot"))
	{
		ResetClientForgeSlot(client, g_iEditSlot[client]);
		ShowForgeMainMenu(client);
	}
	else if (StrEqual(info, "reset_all"))
	{
		bool hadSpec = false;
		for (int s = 0; s < MAX_SLOTS; s++)
		{
			if (g_ClientForge[client][s].specDefIndex > 0)
				hadSpec = true;
		}
		StripAllClientForges(client);
		ResetAllClientSlots(client);
		SaveAllClientForgeSlots(client);
		if (hadSpec && IsPlayerAlive(client))
			TF2_RegeneratePlayer(client);
		PrintToChat(client, "%s Reset all weapon slots to stock.", FORGE_TAG);
		ShowForgeMainMenu(client);
	}
	return 0;
}

// =========================================================================
// 5-Category Customize Hub & Weapon Summary Card
// =========================================================================

void ShowCustomizeMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64], abil[40], line[96];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));
	GetAbilityLabel(r.ability, abil, sizeof(abil));

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));

	bool isUtility  = IsUtilityOrNonCombatWeapon(wep);
	bool isMedigun  = (StrContains(wepCls, "medigun", false) != -1);
	bool isRecharge = IsRechargeUtilityWeapon(wepCls);

	Menu menu = new Menu(Handler_CustomizeHub);
	menu.SetTitle("Customize — %s", slotTitle);

	if (isUtility)
	{
		if (isMedigun)
		{
			FormatEx(line, sizeof(line), "Heal & Uber Rate: %.1fx", r.specialStat);
			menu.AddItem("util_special", line);
		}
		else if (isRecharge)
		{
			FormatEx(line, sizeof(line), "Item Recharge Speed: %.1fx", r.specialStat);
			menu.AddItem("util_special", line);
		}
		FormatEx(line, sizeof(line), "Active Ability: %s", abil);
		menu.AddItem("cat_ability", line);
		menu.AddItem("summary",     "View Weapon Summary Card");
		menu.AddItem("publish",     "Publish Current Weapon");
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	menu.AddItem("cat_core",    "Core Stats (Damage, Fire Rate, Reload, Clip)");
	menu.AddItem("cat_proj",    "Projectiles & Ballistics (Override, Model, Homing)");
	menu.AddItem("cat_fx",      "Effects & Perks (On-Hit, Perks, Lifesteal, KB)");

	FormatEx(line, sizeof(line), "Active Ability: %s", abil);
	menu.AddItem("cat_ability", line);

	menu.AddItem("summary",     "View Weapon Summary Card");
	menu.AddItem("publish",     "Publish Current Weapon");

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CustomizeHub(Menu menu, MenuAction action, int client, int item)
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

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "cat_core"))
	{
		ShowCoreStatsMenu(client);
	}
	else if (StrEqual(info, "cat_proj"))
	{
		ShowProjectilesMenu(client);
	}
	else if (StrEqual(info, "cat_fx"))
	{
		ShowEffectsPerksMenu(client);
	}
	else if (StrEqual(info, "cat_ability"))
	{
		g_iPickerReturnCat[client] = 4;
		ShowAbilityPicker(client);
	}
	else if (StrEqual(info, "util_special"))
	{
		g_iPickerReturnCat[client] = 4;
		ShowSpecialStatPicker(client);
	}
	else if (StrEqual(info, "summary"))
	{
		ShowWeaponSummaryCard(client);
	}
	else if (StrEqual(info, "publish"))
	{
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	}

	return 0;
}

void ShowWeaponSummaryCard(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	char body[512];
	FormatEx(body, sizeof(body), "Weapon Summary — %s\n--------------------------------", slotTitle);

	bool anyMod = false;
	if (r.active)
	{
		char tmp[96];
		if (r.projType > 0)
		{
			char pLbl[32];
			GetProjectileLabel(r.projType, pLbl, sizeof(pLbl));
			FormatEx(tmp, sizeof(tmp), "\nProjectile: %s", pLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.projModel > 0)
		{
			char mLbl[32];
			GetCustomProjModelLabel(r.projModel, mLbl, sizeof(mLbl));
			FormatEx(tmp, sizeof(tmp), "\nProj Model: %s", mLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.homing)
		{
			StrCat(body, sizeof(body), "\nHoming: ON [VIP]");
			anyMod = true;
		}
		if (FloatAbs(r.dmgMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nDamage: %.2fx", r.dmgMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.fireRate - 1.0) > 0.02)
		{
			char fLbl[32];
			GetFireRateLabel(r.fireRate, fLbl, sizeof(fLbl));
			FormatEx(tmp, sizeof(tmp), "\nFire Rate: %s", fLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.reloadMult - 1.0) > 0.02)
		{
			char rLbl[32];
			GetReloadLabel(r.reloadMult, rLbl, sizeof(rLbl));
			FormatEx(tmp, sizeof(tmp), "\nReload: %s", rLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.clipMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nClip / Ammo: %.1fx", r.clipMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.pelletsMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nMultishot: %.1fx", r.pelletsMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.spreadMult - 1.0) > 0.02)
		{
			char sLbl[32];
			GetSpreadLabel(r.spreadMult, sLbl, sizeof(sLbl));
			FormatEx(tmp, sizeof(tmp), "\nSpread: %s", sLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.noFalloff)
		{
			StrCat(body, sizeof(body), "\nDamage Falloff: OFF");
			anyMod = true;
		}
		if (FloatAbs(r.projSpeed - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nProj Speed: %.1fx", r.projSpeed);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.blastMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nBlast Radius: %.1fx", r.blastMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.meleeRange - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nMelee Range: %.1fx", r.meleeRange);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.specialStat - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nClass Boost: %.1fx", r.specialStat);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.onHitEffect > 0)
		{
			char eLbl[32];
			GetOnHitLabel(r.onHitEffect, eLbl, sizeof(eLbl));
			FormatEx(tmp, sizeof(tmp), "\nOn-Hit: %s", eLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.perk > 0)
		{
			char pkLbl[40];
			GetPerkLabel(r.perk, pkLbl, sizeof(pkLbl));
			FormatEx(tmp, sizeof(tmp), "\nPerk: %s", pkLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.kbMode > 0)
		{
			char kLbl[32];
			GetKBLabel(r.kbMode, kLbl, sizeof(kLbl));
			FormatEx(tmp, sizeof(tmp), "\nKnockback: %s", kLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.lifesteal > 0)
		{
			FormatEx(tmp, sizeof(tmp), "\nLifesteal: +%d HP/hit", r.lifesteal);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.ammoOnHit > 0)
		{
			FormatEx(tmp, sizeof(tmp), "\nAmmo/Metal On Hit: +%d", r.ammoOnHit);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.ability > 0)
		{
			char aLbl[40];
			GetAbilityLabel(r.ability, aLbl, sizeof(aLbl));
			FormatEx(tmp, sizeof(tmp), "\nAbility: %s", aLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
	}

	if (!anyMod)
	{
		StrCat(body, sizeof(body), "\n(Stock — no modifiers active)");
	}

	Menu menu = new Menu(Handler_WeaponSummaryCard);
	menu.SetTitle("%s\n--------------------------------", body);
	menu.AddItem("customize", "Edit This Weapon");
	menu.AddItem("publish",   "Publish This Weapon", anyMod ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("reset",     "Reset This Slot to Stock", anyMod ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_WeaponSummaryCard(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "customize"))
		ShowCustomizeMenu(client);
	else if (StrEqual(info, "publish"))
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	else if (StrEqual(info, "reset"))
	{
		ResetClientForgeSlot(client, g_iEditSlot[client]);
		ShowWeaponSummaryCard(client);
	}
	return 0;
}

// =========================================================================
// Category 1: Core Stats
// =========================================================================

void ShowCoreStatsMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64], slotTitle[64], line[96], tmp[40];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	bool isMelee        = (slot == 2);
	bool isFlamethrower = (StrContains(wepCls, "flamethrower", false) != -1 || StrContains(wepCls, "rocketlauncher_fireball", false) != -1);
	bool isSniperRifle  = (StrContains(wepCls, "sniperrifle", false) != -1);
	bool isMinigun      = (StrContains(wepCls, "minigun", false) != -1);
	bool isRecharge     = IsRechargeUtilityWeapon(wepCls);

	Menu menu = new Menu(Handler_CoreStatsMenu);
	menu.SetTitle("Core Stats — %s", slotTitle);

	if (IsClientSmallResized(client))
	{
		FormatEx(line, sizeof(line), "Damage: %.2fx (Locked — Size < 0.75x)", r.dmgMult);
		menu.AddItem("dmg", line, ITEMDRAW_DISABLED);
	}
	else
	{
		FormatEx(line, sizeof(line), "Damage: %.2fx", r.dmgMult);
		menu.AddItem("dmg", line);
	}

	if (!isFlamethrower)
	{
		GetFireRateLabel(r.fireRate, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Fire Rate: %s", tmp);
		menu.AddItem("fire", line);
	}

	if (!isMelee && !isFlamethrower && !isMinigun)
	{
		GetReloadLabel(r.reloadMult, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Reload Speed: %s", tmp);
		menu.AddItem("reload", line);
	}

	if (!isMelee)
	{
		FormatEx(line, sizeof(line), "Clip / Ammo Size: %.1fx", r.clipMult);
		menu.AddItem("clip", line);
	}

	if (!isMelee && !isFlamethrower)
	{
		GetSpreadLabel(r.spreadMult, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Weapon Spread: %s", tmp);
		menu.AddItem("spread", line);

		FormatEx(line, sizeof(line), "Damage Falloff: %s", r.noFalloff ? "OFF (No Falloff)" : "Default");
		menu.AddItem("falloff", line);
	}

	if (isMelee)
	{
		FormatEx(line, sizeof(line), "Melee Range: %.1fx", r.meleeRange);
		menu.AddItem("mrange", line);
	}

	if (isFlamethrower)
	{
		FormatEx(line, sizeof(line), "Airblast & Flame Boost: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}
	else if (isSniperRifle)
	{
		FormatEx(line, sizeof(line), "Sniper Charge Rate: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}
	else if (isRecharge)
	{
		FormatEx(line, sizeof(line), "Item Recharge Speed: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CoreStatsMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	int slot = g_iEditSlot[client];
	g_iPickerReturnCat[client] = 1;

	if (StrEqual(info, "dmg"))
		ShowDamagePicker(client);
	else if (StrEqual(info, "fire"))
		ShowFireRatePicker(client);
	else if (StrEqual(info, "reload"))
		ShowReloadPicker(client);
	else if (StrEqual(info, "clip"))
		ShowClipPicker(client);
	else if (StrEqual(info, "spread"))
		ShowSpreadPicker(client);
	else if (StrEqual(info, "mrange"))
		ShowMeleeRangePicker(client);
	else if (StrEqual(info, "special"))
		ShowSpecialStatPicker(client);
	else if (StrEqual(info, "falloff"))
	{
		g_ClientForge[client][slot].noFalloff = !g_ClientForge[client][slot].noFalloff;
		g_ClientForge[client][slot].active = true;
		ApplyForgeToSlot(client, slot);
		SaveClientForgeSlot(client, slot);
		ShowCoreStatsMenu(client);
	}

	return 0;
}

// =========================================================================
// Category 2: Projectiles & Ballistics
// =========================================================================

void ShowProjectilesMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64], slotTitle[64], line[96], tmp[40];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	bool isMelee        = (slot == 2);
	bool isFlamethrower = (StrContains(wepCls, "flamethrower", false) != -1 || StrContains(wepCls, "rocketlauncher_fireball", false) != -1);
	bool isSniperRifle  = (StrContains(wepCls, "sniperrifle", false) != -1);
	bool isNativeProj   = (!isMelee && !isFlamethrower && IsNativeProjectileWeapon(wep, slot));
	bool hasProjActive  = (isNativeProj || r.projType >= 2);

	Menu menu = new Menu(Handler_ProjectilesMenu);
	menu.SetTitle("Projectiles & Ballistics — %s", slotTitle);

	if (isFlamethrower)
	{
		menu.AddItem("none", "(Flamethrowers use Core Stats & Effects instead)", ITEMDRAW_DISABLED);
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	if (!isSniperRifle)
	{
		GetProjectileLabel(r.projType, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Projectile Override: %s", tmp);
		menu.AddItem("proj", line);
	}

	if (hasProjActive)
	{
		GetCustomProjModelLabel(r.projModel, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Custom Projectile Model: %s", tmp);
		menu.AddItem("pmodel", line);

		if (IsVipOrAdmin(client))
			FormatEx(line, sizeof(line), "Homing Projectiles [VIP]: %s", r.homing ? "ON" : "OFF");
		else
			strcopy(line, sizeof(line), "Homing Projectiles [VIP Only]");
		menu.AddItem("homing", line);

		FormatEx(line, sizeof(line), "Projectile Speed: %.1fx", r.projSpeed);
		menu.AddItem("pspeed", line);

		FormatEx(line, sizeof(line), "Blast Radius: %.1fx", r.blastMult);
		menu.AddItem("blast", line);
	}
	else if (StrContains(wepCls, "jar", false) != -1)
	{
		FormatEx(line, sizeof(line), "Splash Radius: %.1fx", r.blastMult);
		menu.AddItem("blast", line);
	}

	if (!isMelee)
	{
		FormatEx(line, sizeof(line), "Bullets / Pellets Per Shot: %.1fx", r.pelletsMult);
		menu.AddItem("pellets", line);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ProjectilesMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	int slot = g_iEditSlot[client];
	g_iPickerReturnCat[client] = 2;

	if (StrEqual(info, "proj"))
		ShowProjectileSubMenu(client);
	else if (StrEqual(info, "pmodel"))
		ShowProjModelPicker(client);
	else if (StrEqual(info, "pspeed"))
		ShowProjSpeedPicker(client);
	else if (StrEqual(info, "blast"))
		ShowBlastPicker(client);
	else if (StrEqual(info, "pellets"))
		ShowPelletsPicker(client);
	else if (StrEqual(info, "homing"))
	{
		if (!IsVipOrAdmin(client))
		{
			PrintToChat(client, "%s Homing Projectiles is restricted to \x03VIP+\x01.", FORGE_TAG);
			ShowProjectilesMenu(client);
			return 0;
		}
		g_ClientForge[client][slot].homing = !g_ClientForge[client][slot].homing;
		g_ClientForge[client][slot].active = true;
		ApplyForgeToSlot(client, slot);
		SaveClientForgeSlot(client, slot);
		ShowProjectilesMenu(client);
	}

	return 0;
}

// =========================================================================
// Category 3: Effects & Perks
// =========================================================================

void ShowEffectsPerksMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64], line[96], tmp[40];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_EffectsPerksMenu);
	menu.SetTitle("Effects & Perks — %s", slotTitle);

	GetOnHitLabel(r.onHitEffect, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "On-Hit Effect: %s", tmp);
	menu.AddItem("onhit", line);

	GetPerkLabel(r.perk, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "Passive / On-Kill Perk: %s", tmp);
	menu.AddItem("perk", line);

	GetKBLabel(r.kbMode, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "Knockback: %s", tmp);
	menu.AddItem("kb", line);

	FormatEx(line, sizeof(line), "Vampire Lifesteal: +%d HP/hit", r.lifesteal);
	menu.AddItem("vamp", line);

	FormatEx(line, sizeof(line), "Ammo / Metal On Hit: +%d/hit", r.ammoOnHit);
	menu.AddItem("ammo_hit", line);

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_EffectsPerksMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	g_iPickerReturnCat[client] = 3;

	if (StrEqual(info, "onhit"))
		ShowOnHitPicker(client);
	else if (StrEqual(info, "perk"))
		ShowPerkPicker(client);
	else if (StrEqual(info, "kb"))
		ShowKBPicker(client);
	else if (StrEqual(info, "vamp"))
		ShowLifestealPicker(client);
	else if (StrEqual(info, "ammo_hit"))
		ShowAmmoOnHitPicker(client);

	return 0;
}

// =========================================================================
// Direct-Pick Submenus (Zero Cycling — [X] Active Markers)
// =========================================================================

void ShowReturnCategoryMenu(int client)
{
	switch (g_iPickerReturnCat[client])
	{
		case 1:  ShowCoreStatsMenu(client);
		case 2:  ShowProjectilesMenu(client);
		case 3:  ShowEffectsPerksMenu(client);
		default: ShowCustomizeMenu(client);
	}
}

public int Handler_ForgeDirectPicker(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowReturnCategoryMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[32];
	menu.GetItem(item, info, sizeof(info));

	int colon = FindCharInString(info, ':');
	if (colon == -1)
		return 0;

	char field[16], valStr[16];
	strcopy(field, colon + 1, info);
	strcopy(valStr, sizeof(valStr), info[colon + 1]);

	int slot = g_iEditSlot[client];

	if (StrEqual(field, "dmg"))
	{
		if (IsClientSmallResized(client))
		{
			PrintToChat(client, "%s You cannot change the Damage Multiplier while resized below 0.75x (!size 1 to reset).", FORGE_TAG);
			ShowReturnCategoryMenu(client);
			return 0;
		}
		g_ClientForge[client][slot].dmgMult = StringToFloat(valStr);
	}
	else if (StrEqual(field, "fire"))   g_ClientForge[client][slot].fireRate = StringToFloat(valStr);
	else if (StrEqual(field, "reload")) g_ClientForge[client][slot].reloadMult = StringToFloat(valStr);
	else if (StrEqual(field, "clip"))   g_ClientForge[client][slot].clipMult = StringToFloat(valStr);
	else if (StrEqual(field, "spread")) g_ClientForge[client][slot].spreadMult = StringToFloat(valStr);
	else if (StrEqual(field, "mrange")) g_ClientForge[client][slot].meleeRange = StringToFloat(valStr);
	else if (StrEqual(field, "spec"))   g_ClientForge[client][slot].specialStat = StringToFloat(valStr);
	else if (StrEqual(field, "pell"))   g_ClientForge[client][slot].pelletsMult = StringToFloat(valStr);
	else if (StrEqual(field, "pspd"))   g_ClientForge[client][slot].projSpeed = StringToFloat(valStr);
	else if (StrEqual(field, "blast"))  g_ClientForge[client][slot].blastMult = StringToFloat(valStr);
	else if (StrEqual(field, "pmdl"))   g_ClientForge[client][slot].projModel = StringToInt(valStr);
	else if (StrEqual(field, "onhit"))  g_ClientForge[client][slot].onHitEffect = StringToInt(valStr);
	else if (StrEqual(field, "perk"))   g_ClientForge[client][slot].perk = StringToInt(valStr);
	else if (StrEqual(field, "kb"))     g_ClientForge[client][slot].kbMode = StringToInt(valStr);
	else if (StrEqual(field, "vamp"))   g_ClientForge[client][slot].lifesteal = StringToInt(valStr);
	else if (StrEqual(field, "ammo"))   g_ClientForge[client][slot].ammoOnHit = StringToInt(valStr);
	else if (StrEqual(field, "abil"))   g_ClientForge[client][slot].ability = StringToInt(valStr);

	g_ClientForge[client][slot].active = true;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);
	ShowReturnCategoryMenu(client);
	return 0;
}

void ShowDamagePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].dmgMult;
	static const float vals[] = { 0.1, 0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0 };
	static const char labels[][] = { "0.10x (Tickle)", "0.25x (Quarter)", "0.50x (Half)", "0.75x", "1.00x (Default)", "1.50x", "2.00x (Double)", "3.00x (Triple)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Damage Multiplier");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "dmg:%.2f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowFireRatePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].fireRate;
	static const float vals[] = { 0.20, 0.33, 0.50, 0.75, 1.00, 1.50, 2.00, 3.00 };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Fire Rate");
	char info[24], lbl[40];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "fire:%.2f", vals[i]);
		GetFireRateLabel(vals[i], lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowReloadPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].reloadMult;
	static const float vals[] = { 0.15, 0.25, 0.35, 0.60, 0.80, 1.00, 1.50, 2.00, 3.00 };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Reload Speed");
	char info[24], lbl[40];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "reload:%.2f", vals[i]);
		GetReloadLabel(vals[i], lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowClipPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].clipMult;
	static const float vals[] = { 0.5, 1.0, 2.0, 3.0, 5.0 };
	static const char labels[][] = { "0.5x (Half Clip)", "1.0x (Default)", "2.0x (Double)", "3.0x (Triple)", "5.0x (Mega Clip)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Clip / Ammo Size");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "clip:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowSpreadPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].spreadMult;
	static const float vals[] = { 0.0, 0.5, 1.0, 2.0, 4.0 };
	static const char labels[][] = { "Pinpoint (OFF)", "Tight (0.5x)", "Normal (1.0x)", "Wide (2.0x)", "Scatter (4.0x)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Weapon Spread");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "spread:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowMeleeRangePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].meleeRange;
	static const float vals[] = { 1.0, 1.5, 2.0, 3.0 };
	static const char labels[][] = { "1.0x (Default)", "1.5x (Extended)", "2.0x (Long Reach)", "3.0x (Sniper Melee)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Melee Range");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "mrange:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowSpecialStatPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].specialStat;
	static const float vals[] = { 1.0, 1.5, 2.0, 3.0, 4.0 };
	static const char labels[][] = { "1.0x (Default)", "1.5x", "2.0x", "3.0x", "4.0x (Max)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Class Utility Boost");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "spec:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowPelletsPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].pelletsMult;
	static const float vals[] = { 1.0, 2.0, 3.0, 5.0 };
	static const char labels[][] = { "1.0x (Default)", "2.0x (Double Volley)", "3.0x (Hitscan Triple)", "5.0x (Hitscan Scatter)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Bullets / Pellets Per Shot\n(Projectiles cap at 2.0x for server stability)");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "pell:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjSpeedPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].projSpeed;
	static const float vals[] = { 0.5, 1.0, 1.5, 2.0 };
	static const char labels[][] = { "0.5x (Slow Motion)", "1.0x (Default)", "1.5x (Fast)", "2.0x (Blazing)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Projectile Speed");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "pspd:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowBlastPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].blastMult;
	static const float vals[] = { 1.0, 1.5, 2.0, 2.5 };
	static const char labels[][] = { "1.0x (Default)", "1.5x (Wide)", "2.0x (Huge)", "2.5x (Massive)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Blast / Splash Radius");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "blast:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjModelPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].projModel;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Custom Projectile Model");
	char info[24], lbl[40];
	for (int i = 0; i < 8; i++)
	{
		FormatEx(info, sizeof(info), "pmdl:%d", i);
		GetCustomProjModelLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowOnHitPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].onHitEffect;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select On-Hit Effect");
	char info[24], lbl[40];
	for (int i = 0; i < 7; i++)
	{
		FormatEx(info, sizeof(info), "onhit:%d", i);
		GetOnHitLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowPerkPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].perk;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Passive / On-Kill Perk");
	char info[24], lbl[48];
	for (int i = 0; i < 14; i++)
	{
		FormatEx(info, sizeof(info), "perk:%d", i);
		GetPerkLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowKBPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].kbMode;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Knockback Mode");
	char info[24], lbl[40];
	for (int i = 0; i < 4; i++)
	{
		FormatEx(info, sizeof(info), "kb:%d", i);
		GetKBLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowLifestealPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].lifesteal;
	static const int vals[] = { 0, 10, 25, 50 };
	static const char labels[][] = { "Off", "+10 HP/hit", "+25 HP/hit", "+50 HP/hit" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Vampire Lifesteal");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "vamp:%d", vals[i]);
		AddMarkedOption(menu, info, labels[i], cur == vals[i]);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowAmmoOnHitPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].ammoOnHit;
	static const int vals[] = { 0, 10, 25, 50 };
	static const char labels[][] = { "Off", "+10 Ammo & Metal/hit", "+25 Ammo & Metal/hit", "+50 Ammo & Metal/hit" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Ammo / Metal On Hit");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "ammo:%d", vals[i]);
		AddMarkedOption(menu, info, labels[i], cur == vals[i]);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowAbilityPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].ability;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Active Ability (MOUSE3 / Special Attack)");
	char info[24], lbl[48];
	for (int i = 0; i < 5; i++)
	{
		FormatEx(info, sizeof(info), "abil:%d", i);
		GetAbilityLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjectileSubMenu(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].projType;
	static const int ids[] = { 0, 2, 3, 8, 11, 17, 6, 5, 18, 1 };
	static const char labels[][] =
	{
		"Default (Weapon Stock)",
		"Rockets",
		"Grenade Pills",
		"Huntsman Arrows",
		"Medic Crossbow Bolts (Heals Allies!)",
		"Loose Cannonballs",
		"Flare Gun Flares",
		"Syringes",
		"Rescue Ranger Bolts",
		"Bullets (Instant Hit)"
	};

	Menu menu = new Menu(Handler_ProjectileSubMenu);
	menu.SetTitle("Select Projectile Override");

	char info[8];
	for (int i = 0; i < sizeof(ids); i++)
	{
		IntToString(ids[i], info, sizeof(info));
		AddMarkedOption(menu, info, labels[i], cur == ids[i]);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ProjectileSubMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowProjectilesMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[8];
	menu.GetItem(item, info, sizeof(info));

	int slot = g_iEditSlot[client];
	int newProj = StringToInt(info);
	g_ClientForge[client][slot].projType = newProj;
	g_ClientForge[client][slot].active = true;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	if (newProj > 0)
	{
		int wep = GetPlayerWeaponSlot(client, slot);
		if (wep != -1 && IsValidEntity(wep))
		{
			char cls[64];
			GetEntityClassname(wep, cls, sizeof(cls));
			if (StrContains(cls, "sniperrifle", false) != -1 || StrContains(cls, "flamethrower", false) != -1)
			{
				PrintToChat(client, "%s Note: Custom projectiles don't apply to Sniper Rifles or Flamethrowers (try Shotguns, SMGs, Pistols, Revolvers, Launchers, or Miniguns!).", FORGE_TAG);
			}
		}
	}

	ShowProjectilesMenu(client);
	return 0;
}

// =========================================================================
// Built-In Presets
// =========================================================================

void ShowPresetsMenu(int client)
{
	Menu menu = new Menu(Handler_PresetsMenu);
	menu.SetTitle("Weapon Forge — Built-In Presets");

	menu.AddItem("rocket_mg",   "Rocket Minigun (Rockets + 3x Fire + 5x Clip)");
	menu.AddItem("vamp_cannon", "Vampire Cannon (Cannonballs + 50 HP/hit + Yeet)");
	menu.AddItem("arrow_storm", "Arrow Storm (Arrows + 3x Fire + Bleed)");
	menu.AddItem("laser_shot",  "Bolt Runner (Rescue Bolts + 2x Fire + Speed)");
	menu.AddItem("sky_pipe",    "Sky Launcher (Grenades + Launch Up + Ignite)");
	menu.AddItem("flare_inferno", "Flare Inferno (Flares + 2x Fire + Mini-Crits)");

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_PresetsMenu(Menu menu, MenuAction action, int client, int item)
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

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	ResetRecipe(r);
	r.active = true;

	char presetName[48];
	if (StrEqual(info, "rocket_mg"))
	{
		strcopy(presetName, sizeof(presetName), "Rocket Minigun");
		r.projType = 2;
		r.fireRate = 0.33;
		r.clipMult = 5.0;
		r.reloadMult = 0.35;
		r.projSpeed = 1.5;
	}
	else if (StrEqual(info, "vamp_cannon"))
	{
		strcopy(presetName, sizeof(presetName), "Vampire Cannon");
		r.projType = 17;
		r.dmgMult = 1.5;
		r.blastMult = 1.5;
		r.kbMode = view_as<int>(KB_MegaYeet);
		r.lifesteal = 50;
	}
	else if (StrEqual(info, "arrow_storm"))
	{
		strcopy(presetName, sizeof(presetName), "Arrow Storm");
		r.projType = 8;
		r.fireRate = 0.33;
		r.clipMult = 5.0;
		r.projSpeed = 1.5;
		r.onHitEffect = view_as<int>(OnHit_Bleed);
	}
	else if (StrEqual(info, "laser_shot"))
	{
		strcopy(presetName, sizeof(presetName), "Bolt Runner");
		r.projType = 18;
		r.fireRate = 0.5;
		r.clipMult = 3.0;
		r.reloadMult = 0.6;
		r.onHitEffect = view_as<int>(OnHit_SpeedBoost);
	}
	else if (StrEqual(info, "sky_pipe"))
	{
		strcopy(presetName, sizeof(presetName), "Sky Launcher");
		r.projType = 3;
		r.blastMult = 2.0;
		r.kbMode = view_as<int>(KB_SkyLaunch);
		r.onHitEffect = view_as<int>(OnHit_Ignite);
	}
	else if (StrEqual(info, "flare_inferno"))
	{
		strcopy(presetName, sizeof(presetName), "Flare Inferno");
		r.projType = 6;
		r.fireRate = 0.5;
		r.clipMult = 3.0;
		r.onHitEffect = view_as<int>(OnHit_MiniCrits);
	}

	g_ClientForge[client][slot] = r;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	PrintToChat(client, "%s Applied preset \x03%s\x01 to your %s weapon!", FORGE_TAG, presetName, slotName);
	ShowForgeMainMenu(client);
	return 0;
}

