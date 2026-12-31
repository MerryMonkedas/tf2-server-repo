bool CanRunSelfFunCommand(int client, bool allowCosmeticInRestricted = false, bool requireAlive = true)
{
	if (!IsValidHumanOrBot(client))
		return false;

	if (requireAlive && !IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use that command.", CORE_TAG);
		return false;
	}

	if (!allowCosmeticInRestricted && IsRestrictedFunMode())
	{
		PrintToChat(client, "%s That command is disabled during \x03%s\x01.", CORE_TAG, g_sActiveMode);
		return false;
	}

	return true;
}

public Action Timer_FunEffectsTick(Handle timer)
{
	static int s_tick = 0;
	s_tick++;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;

		if (g_bRainbowMode[i])
		{
			static const int colors[][3] =
			{
				{255, 60, 60},
				{255, 165, 0},
				{255, 255, 60},
				{60, 255, 60},
				{60, 255, 255},
				{80, 120, 255},
				{220, 80, 255}
			};
			int idx = g_iRainbowStep[i] % sizeof(colors);
			SetEntityRenderMode(i, RENDER_TRANSCOLOR);
			SetEntityRenderColor(i, colors[idx][0], colors[idx][1], colors[idx][2], 255);
			g_iRainbowStep[i]++;
		}

		if (g_bRegenMode[i] && (s_tick % 2 == 0))
		{
			int maxHp = GetEntProp(i, Prop_Data, "m_iMaxHealth");
			int hp = GetClientHealth(i);
			if (hp < maxHp)
			{
				int nextHp = hp + 5;
				if (nextHp > maxHp)
					nextHp = maxHp;
				SetEntityHealth(i, nextHp);
			}
		}
	}

	return Plugin_Continue;
}

public Action Command_Friendly(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now - g_fLastFriendlyToggle[client] < 5.0)
	{
		PrintToChat(client, "%s Please wait %.1fs before toggling Friendly Mode again.", CORE_TAG, 5.0 - (now - g_fLastFriendlyToggle[client]));
		return Plugin_Handled;
	}

	g_fLastFriendlyToggle[client] = now;
	g_bFriendlyMode[client] = !g_bFriendlyMode[client];

	if (g_bFriendlyMode[client])
	{
		SetEntityRenderMode(client, RENDER_TRANSCOLOR);
		SetEntityRenderColor(client, 150, 255, 150, 255);
	}
	else if (!g_bRainbowMode[client])
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}
	SyncClientTakeDamage(client);

	PrintToChat(client, "%s Friendly Mode \x03%s\x01 (you cannot deal or take damage).", CORE_TAG, g_bFriendlyMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Robot(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRobotMode[client] = !g_bRobotMode[client];
	if (g_bRobotMode[client])
	{
		char model[PLATFORM_MAX_PATH];
		switch (TF2_GetPlayerClass(client))
		{
			case TFClass_Scout:    strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
			case TFClass_Soldier:  strcopy(model, sizeof(model), "models/bots/soldier/bot_soldier.mdl");
			case TFClass_Pyro:     strcopy(model, sizeof(model), "models/bots/pyro/bot_pyro.mdl");
			case TFClass_DemoMan:  strcopy(model, sizeof(model), "models/bots/demo/bot_demo.mdl");
			case TFClass_Heavy:    strcopy(model, sizeof(model), "models/bots/heavy/bot_heavy.mdl");
			case TFClass_Engineer: strcopy(model, sizeof(model), "models/bots/engineer/bot_engineer.mdl");
			case TFClass_Medic:    strcopy(model, sizeof(model), "models/bots/medic/bot_medic.mdl");
			case TFClass_Sniper:   strcopy(model, sizeof(model), "models/bots/sniper/bot_sniper.mdl");
			case TFClass_Spy:      strcopy(model, sizeof(model), "models/bots/spy/bot_spy.mdl");
			default:               strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
		}
		PrecacheModel(model, true);
		SetVariantString(model);
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 1);
	}
	else
	{
		SetVariantString("");
		AcceptEntityInput(client, "SetCustomModel");
	}

	PrintToChat(client, "%s Robot mode \x03%s\x01.", CORE_TAG, g_bRobotMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Ghost(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bGhostMode[client] = !g_bGhostMode[client];
	if (g_bGhostMode[client])
		TF2_AddCondition(client, TFCond_HalloweenGhostMode, TFCondDuration_Infinite);
	else
		TF2_RemoveCondition(client, TFCond_HalloweenGhostMode);

	PrintToChat(client, "%s Spooky Ghost mode \x03%s\x01.", CORE_TAG, g_bGhostMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Rainbow(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRainbowMode[client] = !g_bRainbowMode[client];
	if (g_bRainbowMode[client])
	{
		g_bCustomColor[client] = false;
	}
	else
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}

	PrintToChat(client, "%s Rainbow glow \x03%s\x01.", CORE_TAG, g_bRainbowMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Regen(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bRegenMode[client] = !g_bRegenMode[client];
	PrintToChat(client, "%s Passive HP regen \x03%s\x01.", CORE_TAG, g_bRegenMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Civilian(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s You are now a \x03Civilian\x01 (A-pose).", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StripMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s Stripped all weapons.", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_FireMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_IgnitePlayer(client, client, 5.0);
	PrintToChat(client, "%s You set yourself on fire!", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StunMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_SMALLBONK, 0);
	PrintToChat(client, "%s Stunned yourself for \x03%.1fs\x01.", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_ScareMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_GHOSTSCARE, 0);
	PrintToChat(client, "%s Spooked yourself for \x03%.1fs\x01!", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_Yeet(int client, int args)
{
	if (args >= 1)
	{
		char t[MAX_TARGET_LENGTH];
		GetCmdArg(1, t, sizeof(t));
		ApplyAdminFunToPattern(client, t, "yeet");
		return Plugin_Handled;
	}

	if (!IsValidHumanOrBot(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	float ang[3], fwd[3], vel[3];
	GetClientEyeAngles(client, ang);
	GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
	fwd[2] = 0.0;
	if (GetVectorLength(fwd) < 0.01) { fwd[0] = 1.0; fwd[1] = 0.0; }
	NormalizeVector(fwd, fwd);
	vel[0] = fwd[0] * 2400.0;
	vel[1] = fwd[1] * 2400.0;
	vel[2] = 1150.0;
	TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vel);
	PrintToChat(client, "%s \x07FFAA00MEGA YEET!\x01", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_RespawnMe(int client, int args)
{
	bool isSurf = (StrEqual(g_sActiveMode, "surf", false) || StrContains(g_sCurrentMap, "surf_", false) == 0);
	if (!CanRunSelfFunCommand(client, isSurf, false))
		return Plugin_Handled;

	if (GetClientTeam(client) < 2)
	{
		PrintToChat(client, "%s Join RED or BLU first to respawn.", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now - g_fLastRespawnMe[client] < 2.0)
	{
		PrintToChat(client, "%s Respawn cooldown: %.1fs.", CORE_TAG, 2.0 - (now - g_fLastRespawnMe[client]));
		return Plugin_Handled;
	}

	g_fLastRespawnMe[client] = now;
	TF2_RespawnPlayer(client);
	return Plugin_Handled;
}

TFClassType ParseTFClassArg(const char[] arg, char[] prettyName, int maxlen, bool &isRandom)
{
	isRandom = false;
	if (StrContains(arg, "rand", false) == 0)
	{
		isRandom = true;
		strcopy(prettyName, maxlen, "Random");
		return TFClass_Unknown;
	}
	if (StrContains(arg, "scout", false) == 0) { strcopy(prettyName, maxlen, "Scout"); return TFClass_Scout; }
	if (StrContains(arg, "sol", false) == 0)   { strcopy(prettyName, maxlen, "Soldier"); return TFClass_Soldier; }
	if (StrContains(arg, "pyro", false) == 0)  { strcopy(prettyName, maxlen, "Pyro"); return TFClass_Pyro; }
	if (StrContains(arg, "demo", false) == 0)  { strcopy(prettyName, maxlen, "Demoman"); return TFClass_DemoMan; }
	if (StrContains(arg, "heav", false) == 0)  { strcopy(prettyName, maxlen, "Heavy"); return TFClass_Heavy; }
	if (StrContains(arg, "eng", false) == 0)   { strcopy(prettyName, maxlen, "Engineer"); return TFClass_Engineer; }
	if (StrContains(arg, "med", false) == 0)   { strcopy(prettyName, maxlen, "Medic"); return TFClass_Medic; }
	if (StrContains(arg, "snip", false) == 0)  { strcopy(prettyName, maxlen, "Sniper"); return TFClass_Sniper; }
	if (StrContains(arg, "spy", false) == 0)   { strcopy(prettyName, maxlen, "Spy"); return TFClass_Spy; }
	return TFClass_Unknown;
}

public Action Command_Class(int client, int args)
{
	if (args < 1)
	{
		if (client == 0 || CheckCommandAccess(client, "sm_class_target", ADMFLAG_GENERIC))
			ReplyToCommand(client, "%s Usage: !class [target] <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>", CORE_TAG);
		else
			PrintToChat(client, "%s Usage: \x03!class <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>\x01", CORE_TAG);
		return Plugin_Handled;
	}

	// Targeted mode: !class <target> <class> (Admins / Console)
	if (args >= 2)
	{
		if (client > 0 && !CheckCommandAccess(client, "sm_class_target", ADMFLAG_GENERIC))
		{
			PrintToChat(client, "%s Only admins can change other players' classes.", CORE_TAG);
			return Plugin_Handled;
		}

		char targetArg[64], classArg[32], prettyName[16];
		GetCmdArg(1, targetArg, sizeof(targetArg));
		GetCmdArg(2, classArg, sizeof(classArg));

		bool isRandom = false;
		TFClassType cls = ParseTFClassArg(classArg, prettyName, sizeof(prettyName), isRandom);
		if (cls == TFClass_Unknown && !isRandom)
		{
			ReplyToCommand(client, "%s Unknown class '%s'.", CORE_TAG, classArg);
			return Plugin_Handled;
		}

		char targetName[MAX_TARGET_LENGTH];
		int targetList[MAXPLAYERS];
		bool tnIsMl;

		int targetCount = ProcessTargetString(
			targetArg,
			client,
			targetList,
			MAXPLAYERS,
			COMMAND_FILTER_CONNECTED,
			targetName,
			sizeof(targetName),
			tnIsMl
		);

		if (targetCount <= 0)
		{
			ReplyToTargetError(client, targetCount);
			return Plugin_Handled;
		}

		int changed = 0;
		for (int i = 0; i < targetCount; i++)
		{
			int target = targetList[i];
			if (!IsValidHumanOrBot(target) || GetClientTeam(target) < 2)
				continue;

			TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
			TF2_SetPlayerClass(target, applyCls, false, true);
			if (IsPlayerAlive(target))
				TF2_RegeneratePlayer(target);
			changed++;
		}

		if (changed == 0)
		{
			ReplyToCommand(client, "%s No eligible players on RED/BLU matched '%s'.", CORE_TAG, targetArg);
			return Plugin_Handled;
		}

		if (tnIsMl)
			ReplyToCommand(client, "%s Switched %t (%d) to %s.", CORE_TAG, targetName, changed, prettyName);
		else
			ReplyToCommand(client, "%s Switched %s (%d) to %s.", CORE_TAG, targetName, changed, prettyName);
		return Plugin_Handled;
	}

	// Self mode: !class <class>
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	char arg[32], prettyName[16];
	GetCmdArg(1, arg, sizeof(arg));
	bool isRandom = false;
	TFClassType cls = ParseTFClassArg(arg, prettyName, sizeof(prettyName), isRandom);

	if (cls == TFClass_Unknown && !isRandom)
	{
		PrintToChat(client, "%s Unknown class '%s'.", CORE_TAG, arg);
		return Plugin_Handled;
	}

	TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
	TF2_SetPlayerClass(client, applyCls, false, true);
	TF2_RegeneratePlayer(client);
	PrintToChat(client, "%s Switched class to \x03%s\x01.", CORE_TAG, prettyName);
	return Plugin_Handled;
}

public int Native_GetActiveMode(Handle plugin, int numParams)
{
	int maxlen = GetNativeCell(2);
	SetNativeString(1, g_sActiveMode, maxlen);
	return 1;
}

public int Native_IsGrappleAllowed(Handle plugin, int numParams)
{
	return (!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0;
}

public int Native_IsGrappleEnabled(Handle plugin, int numParams)
{
	return g_bGrappleEnabled ? 1 : 0;
}

public int Native_IsLowPopActive(Handle plugin, int numParams)
{
	return g_bLowPopFreedomActive ? 1 : 0;
}

// =========================================================================
// Player Private Whispers (!whisper / !w / !pm / !re / !pmtoggle)
// =========================================================================

#define WHISPER_TAG "\x07CC88FF[Whisper]\x01"
int g_iLastWhisperFrom[MAXPLAYERS + 1];
bool g_bWhispersBlocked[MAXPLAYERS + 1];
float g_fLastWhisperTime[MAXPLAYERS + 1];

void SendPrivateWhisper(int sender, int target, const char[] msg)
{
	if (sender <= 0 || sender > MaxClients || !IsClientInGame(sender))
		return;

	#if defined _basecomm_included
	if (LibraryExists("basecomm") && BaseComm_IsClientGagged(sender))
	{
		PrintToChat(sender, "%s You are gagged and cannot send whispers.", WHISPER_TAG);
		return;
	}
	#endif

	if (target <= 0 || target > MaxClients || !IsClientInGame(target) || IsFakeClient(target))
	{
		PrintToChat(sender, "%s Target player is no longer online.", WHISPER_TAG);
		return;
	}

	if (target == sender)
	{
		PrintToChat(sender, "%s You can't whisper to yourself!", WHISPER_TAG);
		return;
	}

	bool senderIsAdmin = CheckCommandAccess(sender, "sm_admin", ADMFLAG_GENERIC, true);
	if (g_bWhispersBlocked[target] && !senderIsAdmin)
	{
		PrintToChat(sender, "%s \x03%N\x01 has private whispers disabled.", WHISPER_TAG, target);
		return;
	}

	float now = GetGameTime();
	if (!senderIsAdmin && now < g_fLastWhisperTime[sender] + 1.0)
	{
		PrintToChat(sender, "%s Please wait a moment before sending another whisper.", WHISPER_TAG);
		return;
	}
	g_fLastWhisperTime[sender] = now;

	g_iLastWhisperFrom[target] = GetClientUserId(sender);
	g_iLastWhisperFrom[sender] = GetClientUserId(target);

	PrintToChat(sender, "\x07CC88FF[Whisper -> %N]\x01 %s", target, msg);
	PrintToChat(target, "\x07CC88FF[Whisper from %N]\x01 %s \x07AAAAAA(!re to reply)\x01", sender, msg);
	EmitSoundToClient(target, "buttons/blip1.wav", SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.45, 115);
}

public Action Command_Whisper(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 2)
	{
		PrintToChat(client, "%s Usage: \x03!whisper <player> <message>\x01 (or \x03!w\x01, \x03!re\x01 to reply)", WHISPER_TAG);
		return Plugin_Handled;
	}

	char targetArg[64], fullArgs[256];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArgString(fullArgs, sizeof(fullArgs));

	// Strip first argument (target) from fullArgs to preserve spaces cleanly
	int pos = 0;
	while (fullArgs[pos] == ' ') pos++;
	if (fullArgs[pos] == '"')
	{
		pos++;
		while (fullArgs[pos] != '\0' && fullArgs[pos] != '"') pos++;
		if (fullArgs[pos] == '"') pos++;
	}
	else
	{
		while (fullArgs[pos] != '\0' && fullArgs[pos] != ' ') pos++;
	}
	while (fullArgs[pos] == ' ') pos++;

	if (fullArgs[pos] == '\0')
	{
		PrintToChat(client, "%s Usage: \x03!whisper <player> <message>\x01", WHISPER_TAG);
		return Plugin_Handled;
	}

	int target = FindTarget(client, targetArg, true, false);
	if (target == -1)
		return Plugin_Handled;

	SendPrivateWhisper(client, target, fullArgs[pos]);
	return Plugin_Handled;
}

public Action Command_WhisperReply(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!re <message>\x01 (or \x03!reply <message>\x01)", WHISPER_TAG);
		return Plugin_Handled;
	}

	int target = GetClientOfUserId(g_iLastWhisperFrom[client]);
	if (target <= 0 || !IsClientInGame(target))
	{
		PrintToChat(client, "%s You have no recent whisper to reply to.", WHISPER_TAG);
		return Plugin_Handled;
	}

	char msg[256];
	GetCmdArgString(msg, sizeof(msg));
	TrimString(msg);
	if (msg[0] == '\0')
		return Plugin_Handled;

	SendPrivateWhisper(client, target, msg);
	return Plugin_Handled;
}

public Action Command_WhisperToggle(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bWhispersBlocked[client] = !g_bWhispersBlocked[client];
	PrintToChat(client, "%s Incoming private whispers are now \x03%s\x01.", WHISPER_TAG, g_bWhispersBlocked[client] ? "DISABLED" : "ENABLED");
	return Plugin_Handled;
}

// =========================================================================
// Custom Vote (!customvote / !cvote) & Low Gravity Vote (!votelowgrav)
// =========================================================================

char g_sCustomVoteQuestion[128];
char g_sCustomVoteOptions[5][64];
int g_iCustomVoteOptionCount = 0;

float g_fNextLowGravVoteTime = 0.0;
bool g_bLowGravVoteTargetLow = true;

public Action Command_CustomVote(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !customvote <question> [| Option 1 | Option 2 ... | Option 5]");
		return Plugin_Handled;
	}

	if (IsVoteInProgress())
	{
		ReplyToCommand(client, "[The Forge] A vote is already in progress.");
		return Plugin_Handled;
	}

	char raw[384];
	GetCmdArgString(raw, sizeof(raw));
	TrimString(raw);

	char parts[6][128];
	int count = ExplodeString(raw, "|", parts, sizeof(parts), sizeof(parts[]));
	for (int i = 0; i < count; i++)
		TrimString(parts[i]);

	if (parts[0][0] == '\0')
	{
		ReplyToCommand(client, "[The Forge] Please provide a vote question.");
		return Plugin_Handled;
	}

	strcopy(g_sCustomVoteQuestion, sizeof(g_sCustomVoteQuestion), parts[0]);
	g_iCustomVoteOptionCount = 0;

	if (count >= 3)
	{
		for (int i = 1; i < count && g_iCustomVoteOptionCount < 5; i++)
		{
			if (parts[i][0] != '\0')
			{
				strcopy(g_sCustomVoteOptions[g_iCustomVoteOptionCount], sizeof(g_sCustomVoteOptions[]), parts[i]);
				g_iCustomVoteOptionCount++;
			}
		}
	}

	if (g_iCustomVoteOptionCount < 2)
	{
		strcopy(g_sCustomVoteOptions[0], sizeof(g_sCustomVoteOptions[]), "Yes");
		strcopy(g_sCustomVoteOptions[1], sizeof(g_sCustomVoteOptions[]), "No");
		g_iCustomVoteOptionCount = 2;
	}

	Menu vote = new Menu(MenuHandler_CustomVote);
	vote.SetTitle("%s", g_sCustomVoteQuestion);
	char idxStr[4];
	for (int i = 0; i < g_iCustomVoteOptionCount; i++)
	{
		IntToString(i, idxStr, sizeof(idxStr));
		vote.AddItem(idxStr, g_sCustomVoteOptions[i]);
	}
	vote.ExitButton = false;
	vote.DisplayVoteToAll(20);

	ShowActivity2(client, "[The Forge] ", "started a custom vote: \"%s\"", g_sCustomVoteQuestion);
	return Plugin_Handled;
}

public int MenuHandler_CustomVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_VoteCancel)
	{
		PrintToChatAll("%s Custom vote cancelled (no votes received).", CORE_TAG);
	}
	else if (action == MenuAction_VoteEnd)
	{
		char info[8];
		int votes = 0, total = 0;
		menu.GetItem(param1, info, sizeof(info));
		GetMenuVoteInfo(param2, votes, total);
		int winIdx = StringToInt(info);
		if (winIdx >= 0 && winIdx < g_iCustomVoteOptionCount)
		{
			int pct = (total > 0) ? RoundToNearest((float(votes) / float(total)) * 100.0) : 0;
			PrintToChatAll("%s Vote \"\x03%s\x01\" finished! Winner: \x07FFD700%s\x01 (%d%%, %d/%d votes).",
				CORE_TAG, g_sCustomVoteQuestion, g_sCustomVoteOptions[winIdx], pct, votes, total);
		}
	}
	return 0;
}

public Action Command_VoteLowGrav(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsRestrictedFunMode())
	{
		PrintToChat(client, "%s Gravity votes are disabled in this gamemode.", CORE_TAG);
		return Plugin_Handled;
	}

	if (IsVoteInProgress())
	{
		PrintToChat(client, "%s A vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextLowGravVoteTime && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Gravity vote cooldown: %.0fs remaining.", CORE_TAG, g_fNextLowGravVoteTime - now);
		return Plugin_Handled;
	}

	if (g_cvGravity == null)
		g_cvGravity = FindConVar("sv_gravity");
	if (g_cvGravity == null)
		return Plugin_Handled;

	g_bLowGravVoteTargetLow = (g_cvGravity.IntValue > 400);
	g_fNextLowGravVoteTime = now + 60.0;

	Menu vote = new Menu(MenuHandler_LowGravVote);
	vote.SetTitle("%s Low Gravity (%s)?", g_bLowGravVoteTargetLow ? "Enable" : "Disable", g_bLowGravVoteTargetLow ? "250" : "800");
	vote.AddItem("yes", "Yes");
	vote.AddItem("no", "No");
	vote.ExitButton = false;
	vote.DisplayVoteToAll(15);

	PrintToChatAll("%s \x03%N\x01 started a vote to %s Low Gravity!", CORE_TAG, client, g_bLowGravVoteTargetLow ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_LowGravVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_VoteEnd)
	{
		char info[8];
		int votes = 0, total = 0;
		menu.GetItem(param1, info, sizeof(info));
		GetMenuVoteInfo(param2, votes, total);

		float ratio = (total > 0) ? (float(votes) / float(total)) : 0.0;
		if (StrEqual(info, "yes") && ratio >= 0.60 && g_cvGravity != null)
		{
			int newGrav = g_bLowGravVoteTargetLow ? 250 : 800;
			g_cvGravity.SetInt(newGrav);
			PrintToChatAll("%s Gravity vote passed! Gravity set to \x03%d\x01.", CORE_TAG, newGrav);
		}
		else
		{
			PrintToChatAll("%s Gravity vote failed (need 60%% Yes).", CORE_TAG);
		}
	}
	return 0;
}

