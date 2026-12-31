// =========================================================================
// Admin Vanish / Stealth Invisibility (!vanish / !invis)
// Hidden from all players, weapons, wearables, footsteps, Sandbox & Hover HUD
// =========================================================================

public Action Hook_VanishSetTransmit(int entity, int client)
{
	if (entity > 0 && entity <= MaxClients && g_bVanished[entity] && client != entity)
		return Plugin_Handled;
	return Plugin_Continue;
}

public Action Hook_VanishChildSetTransmit(int entity, int client)
{
	if (!IsValidEntity(entity))
		return Plugin_Continue;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");

	if (owner > 0 && owner <= MaxClients && g_bVanished[owner] && client != owner)
		return Plugin_Handled;

	return Plugin_Continue;
}

void ApplyVanishChildHooks(int client)
{
	if (!IsClientInGame(client))
		return;

	for (int s = 0; s <= 5; s++)
	{
		int wep = GetPlayerWeaponSlot(client, s);
		if (wep > MaxClients && IsValidEntity(wep))
		{
			SDKUnhook(wep, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
			if (g_bVanished[client])
				SDKHook(wep, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
		}
	}

	static const char vanishClasses[][] = { "tf_wearable*", "tf_powerup_bottle" };
	for (int c = 0; c < sizeof(vanishClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, vanishClasses[c])) != -1)
		{
			if (ent <= MaxClients)
				continue;
			if (HasEntProp(ent, Prop_Send, "m_hOwnerEntity") && GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") == client)
			{
				SDKUnhook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
				if (g_bVanished[client])
					SDKHook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
			}
		}
	}
}

void RecalcAnyVanished()
{
	g_bAnyVanished = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bVanished[i] && IsClientInGame(i))
		{
			g_bAnyVanished = true;
			return;
		}
	}
}

public void Frame_CheckVanishChild(int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent == INVALID_ENT_REFERENCE || ent <= MaxClients || !IsValidEntity(ent))
		return;
	if (!HasEntProp(ent, Prop_Send, "m_hOwnerEntity"))
		return;
	int owner = GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity");
	if (owner > 0 && owner <= MaxClients && g_bVanished[owner])
	{
		SDKUnhook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
		SDKHook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
	}
}

void SetClientVanish(int client, bool enable)
{
	bool changed = (g_bVanished[client] != enable);
	g_bVanished[client] = enable;
	RecalcAnyVanished();

	if (IsClientInGame(client))
	{
		SDKUnhook(client, SDKHook_SetTransmit, Hook_VanishSetTransmit);
		if (enable)
			SDKHook(client, SDKHook_SetTransmit, Hook_VanishSetTransmit);

		ApplyVanishChildHooks(client);
	}

	if (changed && g_fwdOnClientVanishChanged != null)
	{
		Call_StartForward(g_fwdOnClientVanishChanged);
		Call_PushCell(client);
		Call_PushCell(enable);
		Call_Finish();
	}
}

public void Frame_ReapplyVanish(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && g_bVanished[client])
		SetClientVanish(client, true);
}

public Action Command_AdminVanish(int client, int args)
{
	if (args < 1)
	{
		if (!IsValidHumanOrBot(client))
			return Plugin_Handled;
		bool next = !g_bVanished[client];
		SetClientVanish(client, next);
		PrintToChat(client, "%s Stealth Vanish \x03%s\x01%s", CORE_TAG,
			next ? "ENABLED" : "DISABLED",
			next ? " (completely hidden from players, footsteps, Sandbox & sightline HUD)." : ".");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		bool next = !g_bVanished[t];
		SetClientVanish(t, next);
		PrintToChat(t, "%s Stealth Vanish \x03%s\x01.", CORE_TAG, next ? "ENABLED" : "DISABLED");
	}

	if (tnIsMl)
		ReplyToCommand(client, "[The Forge] Toggled Stealth Vanish on %t.", targetName);
	else
		ReplyToCommand(client, "[The Forge] Toggled Stealth Vanish on %s.", targetName);
	return Plugin_Handled;
}

// =========================================================================
// Player Color Hue (!color / !colour & Admin !forcecolor)
// =========================================================================

bool ParseColorPreset(const char[] name, int rgb[3], char[] prettyName, int maxlen)
{
	if (StrEqual(name, "red", false))         { rgb[0] = 255; rgb[1] = 65;  rgb[2] = 65;  strcopy(prettyName, maxlen, "Red"); return true; }
	if (StrEqual(name, "blue", false) || StrEqual(name, "blu", false)) { rgb[0] = 70; rgb[1] = 135; rgb[2] = 255; strcopy(prettyName, maxlen, "Blue"); return true; }
	if (StrEqual(name, "green", false))       { rgb[0] = 65;  rgb[1] = 235; rgb[2] = 85;  strcopy(prettyName, maxlen, "Green"); return true; }
	if (StrEqual(name, "lime", false))        { rgb[0] = 165; rgb[1] = 255; rgb[2] = 60;  strcopy(prettyName, maxlen, "Lime"); return true; }
	if (StrEqual(name, "cyan", false) || StrEqual(name, "aqua", false)) { rgb[0] = 55; rgb[1] = 240; rgb[2] = 255; strcopy(prettyName, maxlen, "Cyan"); return true; }
	if (StrEqual(name, "teal", false))        { rgb[0] = 40;  rgb[1] = 190; rgb[2] = 175; strcopy(prettyName, maxlen, "Teal"); return true; }
	if (StrEqual(name, "purple", false) || StrEqual(name, "violet", false)) { rgb[0] = 185; rgb[1] = 80; rgb[2] = 255; strcopy(prettyName, maxlen, "Purple"); return true; }
	if (StrEqual(name, "pink", false) || StrEqual(name, "magenta", false)) { rgb[0] = 255; rgb[1] = 105; rgb[2] = 210; strcopy(prettyName, maxlen, "Pink"); return true; }
	if (StrEqual(name, "gold", false) || StrEqual(name, "yellow", false)) { rgb[0] = 255; rgb[1] = 220; rgb[2] = 55; strcopy(prettyName, maxlen, "Gold"); return true; }
	if (StrEqual(name, "orange", false))      { rgb[0] = 255; rgb[1] = 140; rgb[2] = 40;  strcopy(prettyName, maxlen, "Orange"); return true; }
	if (StrEqual(name, "black", false) || StrEqual(name, "dark", false)) { rgb[0] = 45; rgb[1] = 45; rgb[2] = 50; strcopy(prettyName, maxlen, "Dark"); return true; }
	if (StrEqual(name, "white", false))       { rgb[0] = 255; rgb[1] = 255; rgb[2] = 255; strcopy(prettyName, maxlen, "Normal"); return true; }
	return false;
}

void ApplyPlayerColorTint(int client, bool enable, int r = 255, int g = 255, int b = 255)
{
	if (enable)
	{
		g_bRainbowMode[client] = false;
		g_bCustomColor[client] = true;
		g_iCustomColor[client][0] = r;
		g_iCustomColor[client][1] = g;
		g_iCustomColor[client][2] = b;
		if (IsClientInGame(client))
		{
			SetEntityRenderMode(client, RENDER_TRANSCOLOR);
			SetEntityRenderColor(client, r, g, b, 255);
		}
	}
	else
	{
		g_bCustomColor[client] = false;
		if (IsClientInGame(client) && !g_bRainbowMode[client])
		{
			if (g_bFriendlyMode[client])
			{
				SetEntityRenderMode(client, RENDER_TRANSCOLOR);
				SetEntityRenderColor(client, 150, 255, 150, 255);
			}
			else
			{
				SetEntityRenderMode(client, RENDER_NORMAL);
				SetEntityRenderColor(client, 255, 255, 255, 255);
			}
		}
	}
}

void DisplayColorMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Color);
	menu.SetTitle("Player Color Tint (!color)\n ");
	menu.AddItem("reset",  "Reset to Normal");
	menu.AddItem("red",    "Red");
	menu.AddItem("blue",   "Blue");
	menu.AddItem("green",  "Green");
	menu.AddItem("lime",   "Lime");
	menu.AddItem("cyan",   "Cyan");
	menu.AddItem("teal",   "Teal");
	menu.AddItem("purple", "Purple");
	menu.AddItem("pink",   "Pink");
	menu.AddItem("gold",   "Gold / Yellow");
	menu.AddItem("orange", "Orange");
	menu.AddItem("black",  "Dark / Black");
	menu.Display(client, 30);
}

public int MenuHandler_Color(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(param1))
			return 0;

		char info[24];
		menu.GetItem(param2, info, sizeof(info));
		if (StrEqual(info, "reset"))
		{
			ApplyPlayerColorTint(param1, false);
			PrintToChat(param1, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		}
		else
		{
			int rgb[3];
			char pretty[24];
			if (ParseColorPreset(info, rgb, pretty, sizeof(pretty)))
			{
				ApplyPlayerColorTint(param1, true, rgb[0], rgb[1], rgb[2]);
				PrintToChat(param1, "%s Player color set to \x03%s\x01.", CORE_TAG, pretty);
			}
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_Color(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	if (args < 1)
	{
		DisplayColorMenu(client);
		return Plugin_Handled;
	}

	char arg1[32];
	GetCmdArg(1, arg1, sizeof(arg1));

	if (StrEqual(arg1, "reset", false) || StrEqual(arg1, "off", false) || StrEqual(arg1, "none", false) || StrEqual(arg1, "normal", false))
	{
		ApplyPlayerColorTint(client, false);
		PrintToChat(client, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		return Plugin_Handled;
	}

	if (args >= 3)
	{
		char arg2[16], arg3[16];
		GetCmdArg(2, arg2, sizeof(arg2));
		GetCmdArg(3, arg3, sizeof(arg3));
		int r = ClampInt(StringToInt(arg1), 0, 255);
		int g = ClampInt(StringToInt(arg2), 0, 255);
		int b = ClampInt(StringToInt(arg3), 0, 255);
		ApplyPlayerColorTint(client, true, r, g, b);
		PrintToChat(client, "%s Player color set to RGB \x03(%d, %d, %d)\x01.", CORE_TAG, r, g, b);
		return Plugin_Handled;
	}

	int rgb[3];
	char pretty[24];
	if (ParseColorPreset(arg1, rgb, pretty, sizeof(pretty)))
	{
		if (StrEqual(arg1, "white", false))
		{
			ApplyPlayerColorTint(client, false);
			PrintToChat(client, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		}
		else
		{
			ApplyPlayerColorTint(client, true, rgb[0], rgb[1], rgb[2]);
			PrintToChat(client, "%s Player color set to \x03%s\x01.", CORE_TAG, pretty);
		}
		return Plugin_Handled;
	}

	PrintToChat(client, "%s Unknown color '\x03%s\x01'. Type \x03!color\x01 for the menu or use \x03!color <red|blue|green|cyan|purple|pink|gold|orange|lime|teal|dark|reset>\x01 or \x03!color <R> <G> <B>\x01.", CORE_TAG, arg1);
	return Plugin_Handled;
}

public Action Command_AdminForceColor(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forcecolor <target> <color|reset>");
		return Plugin_Handled;
	}

	char targetArg[64], colorArg[32];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, colorArg, sizeof(colorArg));

	bool isReset = (StrEqual(colorArg, "reset", false) || StrEqual(colorArg, "off", false) || StrEqual(colorArg, "normal", false));
	int rgb[3];
	char pretty[24];
	if (!isReset && !ParseColorPreset(colorArg, rgb, pretty, sizeof(pretty)))
	{
		ReplyToCommand(client, "[The Forge] Unknown color '%s'. Use red, blue, green, lime, cyan, teal, purple, pink, gold, orange, dark, or reset.", colorArg);
		return Plugin_Handled;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		if (isReset)
			ApplyPlayerColorTint(t, false);
		else
			ApplyPlayerColorTint(t, true, rgb[0], rgb[1], rgb[2]);
	}

	if (tnIsMl)
		ReplyToCommand(client, "[The Forge] Set color to %s on %t.", isReset ? "Normal" : pretty, targetName);
	else
		ReplyToCommand(client, "[The Forge] Set color to %s on %s.", isReset ? "Normal" : pretty, targetName);
	return Plugin_Handled;
}

int ClampInt(int val, int minVal, int maxVal)
{
	if (val < minVal) return minVal;
	if (val > maxVal) return maxVal;
	return val;
}

// =========================================================================
// Admin Team Switch, Swap, Force Respawn, Force Class, Reset, Spec, Announce
// =========================================================================

public Action Command_AdminTeam(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !team <target> <red|blu|spec|swap>");
		return Plugin_Handled;
	}

	char targetArg[64], teamArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, teamArg, sizeof(teamArg));

	int desiredTeam = -1; // -2 = swap
	char teamLabel[16];
	if (StrEqual(teamArg, "red", false) || StrEqual(teamArg, "2"))
	{
		desiredTeam = 2;
		strcopy(teamLabel, sizeof(teamLabel), "RED");
	}
	else if (StrEqual(teamArg, "blu", false) || StrEqual(teamArg, "blue", false) || StrEqual(teamArg, "3"))
	{
		desiredTeam = 3;
		strcopy(teamLabel, sizeof(teamLabel), "BLU");
	}
	else if (StrEqual(teamArg, "spec", false) || StrEqual(teamArg, "spectator", false) || StrEqual(teamArg, "1"))
	{
		desiredTeam = 1;
		strcopy(teamLabel, sizeof(teamLabel), "Spectator");
	}
	else if (StrEqual(teamArg, "swap", false))
	{
		desiredTeam = -2;
		strcopy(teamLabel, sizeof(teamLabel), "opposite team");
	}
	else
	{
		ReplyToCommand(client, "[The Forge] Invalid team '%s'. Use red, blu, spec, or swap.", teamArg);
		return Plugin_Handled;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;

		int curTeam = GetClientTeam(t);
		int newTeam = desiredTeam;
		if (desiredTeam == -2)
		{
			if (curTeam == 2) newTeam = 3;
			else if (curTeam == 3) newTeam = 2;
			else continue;
		}

		if (curTeam == newTeam)
			continue;

		ChangeClientTeam(t, newTeam);
		if (newTeam == 2 || newTeam == 3)
		{
			if (TF2_GetPlayerClass(t) == TFClass_Unknown)
				TF2_SetPlayerClass(t, TFClass_Scout, false, true);
			TF2_RespawnPlayer(t);
		}
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "moved %t to %s.", targetName, teamLabel);
	else
		ShowActivity2(client, "[The Forge] ", "moved %s to %s.", targetName, teamLabel);
	return Plugin_Handled;
}

public Action Command_AdminSwap(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !swap <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		int curTeam = GetClientTeam(t);
		int newTeam = (curTeam == 2) ? 3 : ((curTeam == 3) ? 2 : 0);
		if (newTeam == 0)
			continue;
		ChangeClientTeam(t, newTeam);
		TF2_RespawnPlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "swapped %t's team.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "swapped %s's team.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminForceRespawn(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forcerespawn <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		int team = GetClientTeam(t);
		if (team == 2 || team == 3)
			TF2_RespawnPlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "respawned %t.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "respawned %s.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminForceClass(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forceclass <target> <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>");
		return Plugin_Handled;
	}

	char targetArg[64], classArg[32], prettyName[24];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, classArg, sizeof(classArg));

	bool isRandom = false;
	TFClassType cls = ParseTFClassArg(classArg, prettyName, sizeof(prettyName), isRandom);
	if (cls == TFClass_Unknown && !isRandom)
	{
		ReplyToCommand(client, "[The Forge] Unknown class '%s'.", classArg);
		return Plugin_Handled;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_ALIVE, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t) || !IsPlayerAlive(t))
			continue;
		TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
		TF2_SetPlayerClass(t, applyCls, false, true);
		TF2_RegeneratePlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "forced %t to %s.", targetName, isRandom ? "a random class" : prettyName);
	else
		ShowActivity2(client, "[The Forge] ", "forced %s to %s.", targetName, isRandom ? "a random class" : prettyName);
	return Plugin_Handled;
}

public Action Command_AdminResetPlayer(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !resetplayer <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;

		ResetClientFunStates(t, false);
		if (GetFeatureStatus(FeatureType_Native, "TF2Attrib_RemoveByName") == FeatureStatus_Available)
		{
			TF2Attrib_RemoveByName(t, "max health additive bonus");
			TF2Attrib_ClearCache(t);
		}
		g_fProjSpeed[t] = 1.0;
		g_fProjSize[t] = 1.0;
		g_fFireSpeed[t] = 1.0;
		g_iVoicePitch[t] = 100;

		if (IsPlayerAlive(t))
		{
			SetEntityGravity(t, 1.0);
			SetEntityMoveType(t, MOVETYPE_WALK);
			SetEntityRenderMode(t, RENDER_NORMAL);
			SetEntityRenderColor(t, 255, 255, 255, 255);
			TF2_RegeneratePlayer(t);
		}
		PrintToChat(t, "%s An admin reset your active effects back to normal.", CORE_TAG);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "reset all effects on %t.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "reset all effects on %s.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminSpec(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int target = -1;
	if (args >= 1)
	{
		char targetArg[64];
		GetCmdArg(1, targetArg, sizeof(targetArg));
		target = FindTarget(client, targetArg, false, false);
		if (target == -1)
			return Plugin_Handled;
	}

	if (GetClientTeam(client) != 1)
		ChangeClientTeam(client, 1);

	if (target > 0 && target != client && IsClientInGame(target) && IsPlayerAlive(target))
	{
		SetEntProp(client, Prop_Send, "m_iObserverMode", 4); // OBS_MODE_IN_EYE
		SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", target);
		PrintToChat(client, "%s Now spectating \x03%N\x01.", CORE_TAG, target);
	}
	else
	{
		PrintToChat(client, "%s Moved to \x03Spectator\x01.", CORE_TAG);
	}
	return Plugin_Handled;
}

public Action Command_AdminAnnounce(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !announce <message>");
		return Plugin_Handled;
	}

	char msg[220];
	GetCmdArgString(msg, sizeof(msg));
	StripQuotes(msg);
	TrimString(msg);
	if (msg[0] == '\0')
		return Plugin_Handled;

	PrintToChatAll("\x07FFAA00[Announcement]\x01 \x07FFFFFF%s\x01", msg);
	PrintCenterTextAll("[Announcement] %s", msg);
	EmitSoundToAll("buttons/blip1.wav");
	return Plugin_Handled;
}
