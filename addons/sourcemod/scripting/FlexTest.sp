#include <sourcemod>
#include <sdktools>

#pragma semicolon 1
#pragma newdecls required

#define PLUGIN_VERSION "0.1.0"
#define CHAT_TAG "\x05[FlexTest]\x01 "

public Plugin myinfo =
{
	name        = "FlexTest",
	author      = "Dylan & Assistant",
	description = "Probe m_flexWeight array length, values, and client clamping on TF2 players",
	version     = PLUGIN_VERSION,
	url         = ""
};

int g_iFlexNumWeights = -1;
bool g_bFlexLockActive[MAXPLAYERS + 1];
float g_fFlexLockValue[MAXPLAYERS + 1];
int g_iFlexLockIndex[MAXPLAYERS + 1];

public void OnPluginStart()
{
	CreateConVar("sm_flextest_version", PLUGIN_VERSION, "FlexTest version", FCVAR_SPONLY | FCVAR_NOTIFY);

	RegAdminCmd("sm_flexinfo",  Cmd_FlexInfo,  ADMFLAG_GENERIC, "Show m_flexWeight prop availability and array size on self");
	RegAdminCmd("sm_flexdump",  Cmd_FlexDump,  ADMFLAG_GENERIC, "Dump non-zero m_flexWeight indices on self or target: sm_flexdump [#userid|name]");
	RegAdminCmd("sm_flexset",   Cmd_FlexSet,   ADMFLAG_CHEATS,  "Set m_flexWeight on self or target: sm_flexset <target> <index> <value>");
	RegAdminCmd("sm_flexall",   Cmd_FlexAll,   ADMFLAG_CHEATS,  "Set ALL m_flexWeight slots to <value> on target: sm_flexall <target> <value>");
	RegAdminCmd("sm_flexlock",  Cmd_FlexLock,  ADMFLAG_CHEATS,  "Lock/unlock a flex index on target every frame: sm_flexlock <target> <index> <value|off>");
	RegAdminCmd("sm_flexreset", Cmd_FlexReset, ADMFLAG_CHEATS,  "Zero m_flexWeight and unlock on target: sm_flexreset <target>");

	HookEvent("player_spawn", Event_PlayerSpawn);
}

public void OnMapStart()
{
	g_iFlexNumWeights = FindSendPropInfo("CBaseFlex", "m_flexWeight");
	if (g_iFlexNumWeights == -1)
	{
		LogMessage("%sWarning: m_flexWeight not found on CBaseFlex.", CHAT_TAG);
	}
	else
	{
		LogMessage("%sDetected m_flexWeight on CBaseFlex (prop info/size token: %d).", CHAT_TAG, g_iFlexNumWeights);
	}
}

public void OnClientDisconnect(int client)
{
	g_bFlexLockActive[client] = false;
	g_fFlexLockValue[client] = 0.0;
	g_iFlexLockIndex[client] = 0;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidFlexClient(client))
	{
		g_bFlexLockActive[client] = false;
	}
}

public void OnGameFrame()
{
	if (!HasFlexProp())
	{
		return;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bFlexLockActive[i] && IsValidFlexClient(i) && IsPlayerAlive(i))
		{
			SetEntPropFloat(i, Prop_Send, "m_flexWeight", g_fFlexLockValue[i], g_iFlexLockIndex[i]);
		}
	}
}

bool HasFlexProp()
{
	return (FindSendPropInfo("CBaseFlex", "m_flexWeight") != -1);
}

bool IsValidFlexClient(int client)
{
	return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsClientReplay(client) && !IsClientSourceTV(client));
}

public Action Cmd_FlexInfo(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available on CBaseFlex in this game.", CHAT_TAG);
		return Plugin_Handled;
	}

	int propSize = GetEntPropArraySize(client > 0 ? client : 1, Prop_Send, "m_flexWeight");
	char modelName[PLATFORM_MAX_PATH] = "<none>";
	if (client > 0 && IsValidFlexClient(client))
	{
		GetEntPropString(client, Prop_Data, "m_ModelName", modelName, sizeof(modelName));
	}

	ReplyToCommand(client, "%sm_flexWeight available! Array size: \x05%d\x01 | Model: \x05%s\x01", CHAT_TAG, propSize, modelName);
	return Plugin_Handled;
}

public Action Cmd_FlexDump(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available.", CHAT_TAG);
		return Plugin_Handled;
	}

	int target = client;
	if (args >= 1)
	{
		char arg1[MAX_NAME_LENGTH];
		GetCmdArg(1, arg1, sizeof(arg1));
		target = FindTarget(client, arg1, true, false);
		if (target == -1)
		{
			return Plugin_Handled;
		}
	}

	if (!IsValidFlexClient(target))
	{
		ReplyToCommand(client, "%sTarget must be an in-game player.", CHAT_TAG);
		return Plugin_Handled;
	}

	int size = GetEntPropArraySize(target, Prop_Send, "m_flexWeight");
	char summary[256];
	int nonZero = 0;

	for (int idx = 0; idx < size; idx++)
	{
		float val = GetEntPropFloat(target, Prop_Send, "m_flexWeight", idx);
		if (FloatAbs(val) > 0.001)
		{
			nonZero++;
			char entry[32];
			Format(entry, sizeof(entry), "[%d]=%.2f ", idx, val);
			if (strlen(summary) + strlen(entry) < sizeof(summary) - 1)
			{
				StrCat(summary, sizeof(summary), entry);
			}
		}
	}

	if (nonZero == 0)
	{
		ReplyToCommand(client, "%sNo non-zero m_flexWeight slots on %N (checked 0..%d).", CHAT_TAG, target, size - 1);
	}
	else
	{
		ReplyToCommand(client, "%s%N non-zero (%d): %s", CHAT_TAG, target, nonZero, summary);
	}

	return Plugin_Handled;
}

public Action Cmd_FlexSet(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available.", CHAT_TAG);
		return Plugin_Handled;
	}

	if (args < 3)
	{
		ReplyToCommand(client, "%sUsage: sm_flexset <target> <index> <value>", CHAT_TAG);
		return Plugin_Handled;
	}

	char argTarget[MAX_NAME_LENGTH], argIndex[16], argValue[16];
	GetCmdArg(1, argTarget, sizeof(argTarget));
	GetCmdArg(2, argIndex, sizeof(argIndex));
	GetCmdArg(3, argValue, sizeof(argValue));

	int target = FindTarget(client, argTarget, true, false);
	if (target == -1)
	{
		return Plugin_Handled;
	}

	int idx = StringToInt(argIndex);
	float val = StringToFloat(argValue);
	int size = GetEntPropArraySize(target, Prop_Send, "m_flexWeight");

	if (idx < 0 || idx >= size)
	{
		ReplyToCommand(client, "%sIndex %d out of range (0..%d).", CHAT_TAG, idx, size - 1);
		return Plugin_Handled;
	}

	SetEntPropFloat(target, Prop_Send, "m_flexWeight", val, idx);
	float readBack = GetEntPropFloat(target, Prop_Send, "m_flexWeight", idx);
	ReplyToCommand(client, "%sSet %N flex[%d] -> requested %.2f | server readback %.2f", CHAT_TAG, target, idx, val, readBack);
	return Plugin_Handled;
}

public Action Cmd_FlexAll(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available.", CHAT_TAG);
		return Plugin_Handled;
	}

	if (args < 2)
	{
		ReplyToCommand(client, "%sUsage: sm_flexall <target> <value>", CHAT_TAG);
		return Plugin_Handled;
	}

	char argTarget[MAX_NAME_LENGTH], argValue[16];
	GetCmdArg(1, argTarget, sizeof(argTarget));
	GetCmdArg(2, argValue, sizeof(argValue));

	int target = FindTarget(client, argTarget, true, false);
	if (target == -1)
	{
		return Plugin_Handled;
	}

	float val = StringToFloat(argValue);
	int size = GetEntPropArraySize(target, Prop_Send, "m_flexWeight");
	for (int idx = 0; idx < size; idx++)
	{
		SetEntPropFloat(target, Prop_Send, "m_flexWeight", val, idx);
	}

	ReplyToCommand(client, "%sSet all %d m_flexWeight slots on %N to %.2f.", CHAT_TAG, size, target, val);
	return Plugin_Handled;
}

public Action Cmd_FlexLock(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available.", CHAT_TAG);
		return Plugin_Handled;
	}

	if (args < 2)
	{
		ReplyToCommand(client, "%sUsage: sm_flexlock <target> <index> <value|off>", CHAT_TAG);
		return Plugin_Handled;
	}

	char argTarget[MAX_NAME_LENGTH], argIndex[16], argValue[16];
	GetCmdArg(1, argTarget, sizeof(argTarget));
	GetCmdArg(2, argIndex, sizeof(argIndex));
	if (args >= 3)
	{
		GetCmdArg(3, argValue, sizeof(argValue));
	}
	else
	{
		strcopy(argValue, sizeof(argValue), "off");
	}

	int target = FindTarget(client, argTarget, true, false);
	if (target == -1)
	{
		return Plugin_Handled;
	}

	if (StrEqual(argValue, "off", false))
	{
		g_bFlexLockActive[target] = false;
		ReplyToCommand(client, "%sUnlocked m_flexWeight on %N.", CHAT_TAG, target);
		return Plugin_Handled;
	}

	int idx = StringToInt(argIndex);
	float val = StringToFloat(argValue);
	int size = GetEntPropArraySize(target, Prop_Send, "m_flexWeight");

	if (idx < 0 || idx >= size)
	{
		ReplyToCommand(client, "%sIndex %d out of range (0..%d).", CHAT_TAG, idx, size - 1);
		return Plugin_Handled;
	}

	g_bFlexLockActive[target] = true;
	g_iFlexLockIndex[target] = idx;
	g_fFlexLockValue[target] = val;
	ReplyToCommand(client, "%sLocked %N flex[%d] to %.2f every tick (use 'off' to stop).", CHAT_TAG, target, idx, val);
	return Plugin_Handled;
}

public Action Cmd_FlexReset(int client, int args)
{
	if (!HasFlexProp())
	{
		ReplyToCommand(client, "%sm_flexWeight is NOT available.", CHAT_TAG);
		return Plugin_Handled;
	}

	int target = client;
	if (args >= 1)
	{
		char arg1[MAX_NAME_LENGTH];
		GetCmdArg(1, arg1, sizeof(arg1));
		target = FindTarget(client, arg1, true, false);
		if (target == -1)
		{
			return Plugin_Handled;
		}
	}

	if (!IsValidFlexClient(target))
	{
		ReplyToCommand(client, "%sTarget must be an in-game player.", CHAT_TAG);
		return Plugin_Handled;
	}

	g_bFlexLockActive[target] = false;
	int size = GetEntPropArraySize(target, Prop_Send, "m_flexWeight");
	for (int idx = 0; idx < size; idx++)
	{
		SetEntPropFloat(target, Prop_Send, "m_flexWeight", 0.0, idx);
	}

	ReplyToCommand(client, "%sReset and unlocked m_flexWeight on %N.", CHAT_TAG, target);
	return Plugin_Handled;
}
