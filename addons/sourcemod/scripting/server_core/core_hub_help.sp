// =========================================================================
// Unified Front-Door Hub Menu (!hub / !menu)
// =========================================================================

public Action Command_HubMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayHubMainMenu(client);
	return Plugin_Handled;
}

void DisplayHubMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_HubMain);
	menu.SetTitle("The Forge | Sandbox & Party (!hub)\nCurrent Mode: %s\n ", g_sActiveMode);

	menu.AddItem("sandbox",   "Build & Sandbox Tools");
	menu.AddItem("forge",     "Weapon Forge & Loadout");
	menu.AddItem("cosmetics", "Style, Pets & Cosmetics");
	menu.AddItem("toys",      "Fun Toys, Gadgets & Chaos");
	menu.AddItem("votes",     "Votes, Modes & Utility");
	menu.AddItem("community", "Community, Rules & Full Help");

	menu.ExitButton = true;
	menu.Display(client, 45);
}

public int MenuHandler_HubMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char cat[24];
	menu.GetItem(item, cat, sizeof(cat));
	DisplayHubCategoryMenu(client, cat);
	return 0;
}

void DisplayHubCategoryMenu(int client, const char[] cat)
{
	Menu menu = new Menu(MenuHandler_HubAction);
	menu.ExitBackButton = true;
	menu.ExitButton = true;

	if (StrEqual(cat, "sandbox"))
	{
		menu.SetTitle("The Forge — Build & Sandbox\n ");
		menu.AddItem("sm_build",       "Spawnlist / Prop Builder (!build)");
		menu.AddItem("sm_physgun",     "Equip Physics Gun (!pg)");
		menu.AddItem("sm_toolgun",     "Equip Tool Gun (!tg)");
		menu.AddItem("sm_dim",         "Dimensions & Private Rooms (!dim)");
		menu.AddItem("sm_contraption", "Contraptions: Thrusters/Welds/Turrets (!contraption)");
		menu.AddItem("sm_cam",         "CCTV Cameras & Monitors (!cam)");
		menu.AddItem("sm_bp",          "Community Blueprints (!bp)");
		menu.AddItem("sm_ss",          "Save / Load Your Builds (!ss)");
		menu.AddItem("sm_teleporter",  "Sandbox Teleporters (!teleporter)");
		menu.AddItem("sm_fly",         "Toggle Flight / Noclip (!fly)");
		menu.AddItem("sm_resupply",    "Instant Resupply (!resupply)");
	}
	else if (StrEqual(cat, "forge"))
	{
		menu.SetTitle("The Forge — Weapon Forge & Loadout\n ");
		menu.AddItem("sm_forge",       "Live Weapon Forge (!forge)");
		menu.AddItem("sm_loadout",     "Unified Loadout Hub (!loadout)");
		menu.AddItem("sm_hats",        "Hats, Unusuals & Spells (!hats)");
		menu.AddItem("sm_weapons",     "War Paints & Killstreaks (!weapons)");
		menu.AddItem("sm_forgereset",  "Reset Forged Weapons (!forgereset)");
	}
	else if (StrEqual(cat, "cosmetics"))
	{
		menu.SetTitle("The Forge — Shop, Profile & Cosmetics\n ");
		menu.AddItem("sm_shop",        "The Forge Cosmetic Shop (!shop)");
		menu.AddItem("sm_profile",     "My Profile, Level & Credits (!profile)");
		menu.AddItem("sm_titles",      "Level-Unlocked Titles (!titles)");
		menu.AddItem("sm_top",         "Top 10 Leaderboard (!top)");
		menu.AddItem("sm_grouptag",    "Toggle [FORGE] Steam Group Tag (!grouptag)");
		menu.AddItem("sm_pet",         "Pet Companions (!pet)");
		menu.AddItem("sm_style",       "Name, Chat & Tag Style (!style)");
		menu.AddItem("sm_trail",       "Player Trails (!trail)");
		menu.AddItem("sm_footprints",  "Halloween Footprints (!footprints)");
		menu.AddItem("sm_killeffect",  "Kill Effects: Dissolve/Gold/Ice (!killeffect)");
		menu.AddItem("sm_ragdoll",     "Ragdoll Physics (!ragdoll)");
		menu.AddItem("sm_models",      "Player & Boss Models (!models)");
		menu.AddItem("sm_color",       "Player Color Tint (!color)");
		menu.AddItem("sm_taunt",       "Any TF2 Taunt (!taunt)");
		menu.AddItem("sm_utaunt",      "Unusual Taunt Effects (!utaunt)");
		menu.AddItem("sm_visor",       "Screen Overlays / Visors (!visor)");
		menu.AddItem("sm_weather",     "Personal Weather & Flashlight (!weather)");
	}
	else if (StrEqual(cat, "toys"))
	{
		menu.SetTitle("The Forge — Fun Toys & Chaos\n ");
		menu.AddItem("sm_portal",      "Portal Gun (!portal)");
		menu.AddItem("sm_gravgun",     "Gravity Gun (!gravgun)");
		menu.AddItem("sm_propcannon",  "Black Box Prop Cannon (!propcannon)");
		menu.AddItem("sm_rtd",         "Roll The Dice (!rtd)");
		menu.AddItem("sm_chaos",       "Chaos Mod Roulette (!chaos)");
		menu.AddItem("sm_multijump",   "Multi-Jump Config (!multijump)");
		menu.AddItem("sm_jumppad",     "Spawn Jump Pads (!jumppad)");
		menu.AddItem("sm_car",         "Driveable Vehicle (!car — Low-Pop)");
		menu.AddItem("sm_kart",        "Halloween Bumper Car (!kart)");
		menu.AddItem("sm_friendly",    "Toggle Friendly Mode (!friendly)");
		menu.AddItem("sm_aiame",       "Infinite Ammo (!aiame — Low-Pop)");
		menu.AddItem("sm_resizeme",    "Resize Yourself (!size — Low-Pop)");
	}
	else if (StrEqual(cat, "votes"))
	{
		menu.SetTitle("The Forge — Votes, Modes & Utility\n ");
		menu.AddItem("sm_rtv",            "Rock The Vote (!rtv)");
		menu.AddItem("sm_nominate",       "Nominate Mode / Map (!nominate)");
		menu.AddItem("sm_modes",          "View Gamemodes (!modes)");
		menu.AddItem("sm_votegrapple",    "Vote Grappling Hooks (!votegrapple)");
		menu.AddItem("sm_votex10",        "Vote TF2x10 (!votex10)");
		menu.AddItem("sm_voterandomizer", "Vote Randomizer (!voterandomizer)");
		menu.AddItem("sm_votelowgrav",    "Vote Low Gravity (!votelowgrav)");
		menu.AddItem("sm_voteextend",     "Vote Extend Map (!voteextend)");
		menu.AddItem("sm_tp",             "Thirdperson View (!tp)");
		menu.AddItem("sm_fp",             "Firstperson View (!fp)");
		menu.AddItem("sm_speed",          "Toggle Speedometer (!speed)");
		menu.AddItem("sm_keys",           "Toggle ShowKeys HUD (!keys)");
		menu.AddItem("sm_stuck",          "Unstuck Yourself (!stuck)");
	}
	else
	{
		menu.SetTitle("The Forge — Community & Help\n ");
		menu.AddItem("sm_discord",     "Join Community Discord (!discord)");
		menu.AddItem("sm_steam",       "Join Steam Group (!steam)");
		menu.AddItem("__rules__",      "Read Server Rules");
		menu.AddItem("__help__",       "Full Command Reference (!help)");
		menu.AddItem("sm_tips",        "Toggle Chat Tips (!tips)");
		menu.AddItem("sm_pmtoggle",    "Toggle Private Whispers (!pmtoggle)");
	}

	menu.Display(client, 45);
}

public int MenuHandler_HubAction(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			DisplayHubMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char cmd[48];
	menu.GetItem(item, cmd, sizeof(cmd));

	if (StrEqual(cmd, "__rules__"))
		DisplayServerRulesMenu(client);
	else if (StrEqual(cmd, "__help__"))
		DisplayHelpMainMenu(client);
	else
		FakeClientCommand(client, "%s", cmd);

	return 0;
}

// =========================================================================
// Speedometer HUD (!speed / !speedo)
// =========================================================================

public Action Command_Speedo(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	g_bSpeedoEnabled[client] = !g_bSpeedoEnabled[client];
	if (g_hCookieSpeedo != null && AreClientCookiesCached(client))
		g_hCookieSpeedo.Set(client, g_bSpeedoEnabled[client] ? "1" : "0");

	if (!g_bSpeedoEnabled[client] && g_hSpeedoHud != null)
		ClearSyncHud(client, g_hSpeedoHud);

	PrintToChat(client, "%s Speedometer HUD is now \x03%s\x01.", CORE_TAG, g_bSpeedoEnabled[client] ? "ON" : "OFF");
	return Plugin_Handled;
}

public Action Timer_SpeedoTick(Handle timer)
{
	if (g_hSpeedoHud == null)
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_bSpeedoEnabled[i] || !IsClientInGame(i) || IsFakeClient(i))
			continue;

		int target = i;
		if (!IsPlayerAlive(i))
		{
			int obs = GetEntPropEnt(i, Prop_Send, "m_hObserverTarget");
			if (obs > 0 && obs <= MaxClients && IsClientInGame(obs) && IsPlayerAlive(obs))
				target = obs;
			else
				continue;
		}

		float vel[3];
		GetEntPropVector(target, Prop_Data, "m_vecVelocity", vel);
		float horiz = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
		float total = GetVectorLength(vel);

		float speedoY = (StrEqual(g_sActiveMode, "smashbros", false) || StrEqual(g_sActiveMode, "dodgeball", false)) ? 0.78 : 0.88;
		SetHudTextParams(-1.0, speedoY, 0.25, 100, 235, 255, 255, 0, 0.0, 0.0, 0.0);
		ShowSyncHudText(i, g_hSpeedoHud, "Speed: %d u/s (3D: %d)", RoundToNearest(horiz), RoundToNearest(total));
	}
	return Plugin_Continue;
}

// =========================================================================
// Teleport Request (!tpa / !tpaccept / !tpdeny)
// =========================================================================

public Action Command_TPA(int client, int args)
{
	if (!CanRunSelfFunCommand(client))
		return Plugin_Handled;

	bool allowedMode = (StrEqual(g_sActiveMode, "sandbox", false) || StrContains(g_sCurrentMap, "trade_", false) == 0 || g_bLowPopFreedomActive);
	if (!allowedMode)
	{
		PrintToChat(client, "%s !tpa is only available in Sandbox and Trade maps.", CORE_TAG);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!tpa <player>\x01", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now - g_fLastTpaRequest[client] < 15.0)
	{
		PrintToChat(client, "%s Please wait %.0fs before sending another teleport request.", CORE_TAG, 15.0 - (now - g_fLastTpaRequest[client]));
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArgString(targetArg, sizeof(targetArg));
	TrimString(targetArg);

	int target = FindTarget(client, targetArg, true, false);
	if (target <= 0 || target == client || !IsClientInGame(target) || IsFakeClient(target))
	{
		PrintToChat(client, "%s Could not find a valid player matching '%s'.", CORE_TAG, targetArg);
		return Plugin_Handled;
	}

	g_iTpaRequesterUserId[target] = GetClientUserId(client);
	g_fTpaExpiresAt[target] = now + 30.0;
	g_fLastTpaRequest[client] = now;

	PrintToChat(client, "%s Teleport request sent to \x03%N\x01 (expires in 30s).", CORE_TAG, target);
	PrintToChat(target, "%s \x03%N\x01 wants to teleport to you! Type \x03!tpaccept\x01 or \x03!tpdeny\x01 (30s).", CORE_TAG, client);
	return Plugin_Handled;
}

bool IsPosInOrNearTeamSpawn(const float pos[3], int team)
{
	int room = -1;
	float origin[3], mins[3], maxs[3];
	while ((room = FindEntityByClassname(room, "func_respawnroom")) != -1)
	{
		if (!IsValidEntity(room))
			continue;
		int roomTeam = GetEntProp(room, Prop_Data, "m_iTeamNum");
		if (team > 1 && roomTeam > 1 && roomTeam != team)
			continue;

		GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", origin);
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);

		if (pos[0] >= origin[0] + mins[0] - 180.0 && pos[0] <= origin[0] + maxs[0] + 180.0 &&
			pos[1] >= origin[1] + mins[1] - 180.0 && pos[1] <= origin[1] + maxs[1] + 180.0 &&
			pos[2] >= origin[2] + mins[2] - 96.0  && pos[2] <= origin[2] + maxs[2] + 96.0)
		{
			return true;
		}
	}

	int sp = -1;
	float spPos[3];
	while ((sp = FindEntityByClassname(sp, "info_player_teamspawn")) != -1)
	{
		if (!IsValidEntity(sp))
			continue;
		int spTeam = GetEntProp(sp, Prop_Data, "m_iTeamNum");
		if (team > 1 && spTeam > 1 && spTeam != team)
			continue;

		GetEntPropVector(sp, Prop_Data, "m_vecAbsOrigin", spPos);
		if (GetVectorDistance(pos, spPos) <= 320.0)
			return true;
	}

	return false;
}

public Action Timer_RestoreTPACollision(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
	{
		if (GetEntProp(client, Prop_Data, "m_CollisionGroup") == 2)
			SetEntProp(client, Prop_Data, "m_CollisionGroup", 5); // COLLISION_GROUP_PLAYER
	}
	return Plugin_Stop;
}

public Action Command_TPAccept(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int requester = GetClientOfUserId(g_iTpaRequesterUserId[client]);
	if (requester <= 0 || !IsClientInGame(requester) || GetGameTime() > g_fTpaExpiresAt[client])
	{
		g_iTpaRequesterUserId[client] = 0;
		PrintToChat(client, "%s You have no pending teleport requests.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client) || !IsPlayerAlive(requester))
	{
		g_iTpaRequesterUserId[client] = 0;
		PrintToChat(client, "%s Both players must be alive to complete the teleport.", CORE_TAG);
		return Plugin_Handled;
	}

	float pos[3], ang[3];
	GetClientAbsOrigin(client, pos);
	GetClientAbsAngles(client, ang);

	// Disallow teleporting an opposing-team player into/near your spawn room (keep request pending so they can step outside!)
	if (GetClientTeam(client) != GetClientTeam(requester))
	{
		if (GetGameTime() <= g_fInOwnSpawnUntil[client] || IsPosInOrNearTeamSpawn(pos, GetClientTeam(client)))
		{
			PrintToChat(client, "%s You are too close to your spawn to accept a teleport from the opposing team! Head outside into an open area first, then type \x03!tpaccept\x01 again.", CORE_TAG);
			return Plugin_Handled;
		}
	}

	g_iTpaRequesterUserId[client] = 0;
	pos[2] += 10.0;

	// Sync requester into target's dimension if they are in different dimensions
	if (LibraryExists("dimensions"))
	{
		int targetDim = Dim_GetClientDimension(client);
		if (Dim_GetClientDimension(requester) != targetDim)
		{
			Dim_SetClientDimension(requester, targetDim, false);
		}
	}

	// Brief no-player-collision window (1.5s) so players on opposing teams don't get stuck inside each other
	if (GetEntProp(requester, Prop_Data, "m_CollisionGroup") == 5)
	{
		SetEntProp(requester, Prop_Data, "m_CollisionGroup", 2); // COLLISION_GROUP_DEBRIS_TRIGGER (collides with world, not players)
		CreateTimer(1.5, Timer_RestoreTPACollision, GetClientUserId(requester), TIMER_FLAG_NO_MAPCHANGE);
	}
	if (GetEntProp(client, Prop_Data, "m_CollisionGroup") == 5)
	{
		SetEntProp(client, Prop_Data, "m_CollisionGroup", 2);
		CreateTimer(1.5, Timer_RestoreTPACollision, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	}

	TeleportEntity(requester, pos, ang, view_as<float>({0.0, 0.0, 0.0}));
	PrintToChat(client, "%s Accepted teleport request from \x03%N\x01.", CORE_TAG, requester);
	PrintToChat(requester, "%s Teleported to \x03%N\x01!", CORE_TAG, client);
	return Plugin_Handled;
}

public Action Command_TPDeny(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int requester = GetClientOfUserId(g_iTpaRequesterUserId[client]);
	g_iTpaRequesterUserId[client] = 0;

	if (requester > 0 && IsClientInGame(requester))
	{
		PrintToChat(requester, "%s \x03%N\x01 denied your teleport request.", CORE_TAG, client);
	}
	PrintToChat(client, "%s Teleport request denied.", CORE_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Bumper Cars (!kart / !bumpercar)
// =========================================================================

public Action Command_Kart(int client, int args)
{
	if (!CanRunSelfFunCommand(client))
		return Plugin_Handled;

	bool allowed = (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC) || g_bLowPopFreedomActive || StrEqual(g_sActiveMode, "sandbox", false));
	if (!allowed)
	{
		PrintToChat(client, "%s Bumper Cars are public in Sandbox & Trade, or for Admins.", CORE_TAG);
		return Plugin_Handled;
	}

	if (TF2_IsPlayerInCondition(client, TFCond_HalloweenKart))
	{
		TF2_RemoveCondition(client, TFCond_HalloweenKart);
		PrintToChat(client, "%s Exited Bumper Car.", CORE_TAG);
	}
	else
	{
		TF2_AddCondition(client, TFCond_HalloweenKart, TFCondDuration_Infinite);
		PrintToChat(client, "%s Entered Bumper Car! Type \x03!kart\x01 again to exit.", CORE_TAG);
	}
	return Plugin_Handled;
}

// =========================================================================
// Quick Mini-Events (!event <lowgrav|hotpotato|classswap|stop>)
// =========================================================================

public Action Command_MiniEvent(int client, int args)
{
	// Merged into Chaos Mod (!chaos) which now includes Moon Gravity, Class Roulette, Hot Potato, and 12+ other mutators!
	if (client > 0 && IsClientInGame(client))
	{
		if (args >= 1)
		{
			char arg[32];
			GetCmdArg(1, arg, sizeof(arg));
			FakeClientCommand(client, "sm_chaos %s", arg);
		}
		else
		{
			FakeClientCommand(client, "sm_chaos");
		}
		return Plugin_Handled;
	}

	ReplyToCommand(client, "[The Forge] !event has been merged into !chaos (use !chaos in-game).");
	return Plugin_Handled;
}

