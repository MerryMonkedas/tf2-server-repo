#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2_stocks>

#define PLUGIN_VERSION "1.0.1"
#define HP_PREFIX "\x04[GiveHP]\x01"

public Plugin myinfo =
{
	name = "Quick Give Health",
	author = "Dylan & Assistant",
	description = "Give or set player health temporarily or permanently for quick admin tests/help",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	CreateConVar("sm_givehp_version", PLUGIN_VERSION, "Quick Give Health version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegAdminCmd("sm_givehp", Command_GiveHP, ADMFLAG_GENERIC, "Give or set player health: sm_givehp <target> <amount> [seconds] [exact=0|1]");
	RegAdminCmd("sm_sethp", Command_SetHP, ADMFLAG_GENERIC, "Set exact player health: sm_sethp <target> <amount> [seconds]");
}

public Action Command_GiveHP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[GiveHP] Usage: sm_givehp <target> <amount> [seconds] [exact=0|1]");
		return Plugin_Handled;
	}

	char targetArg[MAX_NAME_LENGTH], amtArg[16], durArg[16], exactArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));

	int amount = StringToInt(amtArg);
	if (amount == 0)
	{
		ReplyToCommand(client, "[GiveHP] Amount must be non-zero.");
		return Plugin_Handled;
	}

	float duration = 0.0;
	if (args >= 3)
	{
		GetCmdArg(3, durArg, sizeof(durArg));
		duration = StringToFloat(durArg);
		if (duration < 0.0)
			duration = 0.0;
	}

	bool exact = false;
	if (args >= 4)
	{
		GetCmdArg(4, exactArg, sizeof(exactArg));
		exact = (StringToInt(exactArg) != 0);
	}

	ApplyHealthToTargets(client, targetArg, amount, duration, exact);
	return Plugin_Handled;
}

public Action Command_SetHP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[GiveHP] Usage: sm_sethp <target> <hp> [seconds]");
		return Plugin_Handled;
	}

	char targetArg[MAX_NAME_LENGTH], hpArg[16], durArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, hpArg, sizeof(hpArg));

	int hp = StringToInt(hpArg);
	if (hp < 1)
	{
		ReplyToCommand(client, "[GiveHP] Health must be at least 1.");
		return Plugin_Handled;
	}

	float duration = 0.0;
	if (args >= 3)
	{
		GetCmdArg(3, durArg, sizeof(durArg));
		duration = StringToFloat(durArg);
		if (duration < 0.0)
			duration = 0.0;
	}

	ApplyHealthToTargets(client, targetArg, hp, duration, true);
	return Plugin_Handled;
}

void ApplyHealthToTargets(int admin, const char[] targetPattern, int amount, float duration, bool exact)
{
	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsML;

	int count = ProcessTargetString(
		targetPattern,
		admin,
		targets,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE | (StrEqual(targetPattern, "@me", false) ? COMMAND_FILTER_NO_IMMUNITY : 0),
		targetName,
		sizeof(targetName),
		tnIsML
	);

	if (count <= 0)
	{
		ReplyToTargetError(admin, count);
		return;
	}

	int appliedCount = 0;
	for (int i = 0; i < count; i++)
	{
		int target = targets[i];
		if (target <= 0 || target > MaxClients || !IsClientInGame(target) || !IsPlayerAlive(target))
			continue;

		int oldHp = GetClientHealth(target);
		int newHp = exact ? amount : (oldHp + amount);
		if (newHp < 1)
			newHp = 1;

		SetEntityHealth(target, newHp);
		appliedCount++;

		if (duration > 0.0)
		{
			DataPack pack;
			CreateDataTimer(duration, Timer_RestoreHP, pack, TIMER_FLAG_NO_MAPCHANGE);
			pack.WriteCell(GetClientUserId(target));
			pack.WriteCell(oldHp);
			pack.WriteCell(newHp);
		}
	}

	if (appliedCount <= 0)
	{
		ReplyToCommand(admin, "[GiveHP] No alive targets matched.");
		return;
	}

	if (duration > 0.0)
	{
		if (tnIsML)
			ShowActivity2(admin, "[GiveHP] ", "%s %d HP to %t for %.1fs.", exact ? "set" : "gave", amount, targetName, duration);
		else
			ShowActivity2(admin, "[GiveHP] ", "%s %d HP to %s for %.1fs.", exact ? "set" : "gave", amount, targetName, duration);
	}
	else
	{
		if (tnIsML)
			ShowActivity2(admin, "[GiveHP] ", "%s %d HP to %t.", exact ? "set" : "gave", amount, targetName);
		else
			ShowActivity2(admin, "[GiveHP] ", "%s %d HP to %s.", exact ? "set" : "gave", amount, targetName);
	}
}

public Action Timer_RestoreHP(Handle timer, DataPack pack)
{
	pack.Reset();
	int userid = pack.ReadCell();
	int oldHp = pack.ReadCell();
	int appliedHp = pack.ReadCell();

	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Stop;

	int currentHp = GetClientHealth(client);
	int maxHp = GetEntProp(client, Prop_Data, "m_iMaxHealth");

	int restoreHp = oldHp;
	if (currentHp > maxHp && currentHp <= appliedHp)
	{
		restoreHp = (oldHp > maxHp) ? maxHp : oldHp;
		SetEntityHealth(client, restoreHp);
		PrintToChat(client, "%s Temporary bonus HP wore off (HP: \x03%d\x01).", HP_PREFIX, restoreHp);
	}
	else if (currentHp == appliedHp)
	{
		if (restoreHp > maxHp && maxHp > 0)
			restoreHp = maxHp;
		SetEntityHealth(client, restoreHp);
		PrintToChat(client, "%s Temporary HP wore off (HP: \x03%d\x01).", HP_PREFIX, restoreHp);
	}

	return Plugin_Stop;
}
