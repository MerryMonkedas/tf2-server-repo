#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

public Plugin myinfo =
{
	name = "Teleport Plugin",
	author = "Chromatik Moniker",
	description = "Brings a Client to You, or Teleports You To A Client",
	version = "1.1",
	url = "N/A"
};

public void OnPluginStart()
{
	LoadTranslations("common.phrases");

	RegAdminCmd("sm_bring", Command_Bring, ADMFLAG_GENERIC, "Teleports target(s) to your position (or @aim). Usage: sm_bring <target> [@aim]");
	RegAdminCmd("sm_goto", Command_GoTo, ADMFLAG_GENERIC, "Teleports you to a target player or @aim. Usage: sm_goto <target|@aim>");
}

public Action Command_Bring(int client, int args)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[SM] %t", "Command is in-game only");
		return Plugin_Handled;
	}

	if (args < 1)
	{
		ReplyToCommand(client, "[SM] Usage: sm_bring <target> [@aim]");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		client,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(client, targetCount);
		return Plugin_Handled;
	}

	float destPos[3];
	bool toAim = false;
	if (args >= 2)
	{
		char destArg[16];
		GetCmdArg(2, destArg, sizeof(destArg));
		if (StrEqual(destArg, "@aim", false))
		{
			if (!GetClientAimPosition(client, destPos))
			{
				ReplyToCommand(client, "[SM] Could not find a valid aim position.");
				return Plugin_Handled;
			}
			toAim = true;
		}
	}

	if (!toAim)
	{
		GetClientAbsOrigin(client, destPos);
	}

	float zeroVel[3] = { 0.0, 0.0, 0.0 };
	int teleported = 0;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!toAim && target == client)
		{
			continue;
		}

		TeleportEntity(target, destPos, NULL_VECTOR, zeroVel);
		teleported++;
	}

	if (teleported == 0)
	{
		ReplyToCommand(client, "[SM] No other alive targets to bring.");
		return Plugin_Handled;
	}

	if (tnIsMl)
	{
		ReplyToCommand(client, "[SM] Teleported %t to %s.", targetName, toAim ? "your aim position" : "your position");
	}
	else
	{
		ReplyToCommand(client, "[SM] Teleported %s to %s.", targetName, toAim ? "your aim position" : "your position");
	}

	return Plugin_Handled;
}

public Action Command_GoTo(int client, int args)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[SM] %t", "Command is in-game only");
		return Plugin_Handled;
	}

	if (args < 1)
	{
		ReplyToCommand(client, "[SM] Usage: sm_goto <target|@aim>");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		client,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE | COMMAND_FILTER_NO_MULTI,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	float zeroVel[3] = { 0.0, 0.0, 0.0 };

	// If @aim did not match a player in the crosshair, teleport to the aimed map location instead
	if (targetCount <= 0 && StrEqual(targetArg, "@aim", false))
	{
		float aimPos[3];
		if (!GetClientAimPosition(client, aimPos))
		{
			ReplyToCommand(client, "[SM] Could not find a valid aim position.");
			return Plugin_Handled;
		}

		TeleportEntity(client, aimPos, NULL_VECTOR, zeroVel);
		ReplyToCommand(client, "[SM] Teleported to your aim position.");
		return Plugin_Handled;
	}

	if (targetCount <= 0)
	{
		ReplyToTargetError(client, targetCount);
		return Plugin_Handled;
	}

	float targetPos[3];
	GetClientAbsOrigin(targetList[0], targetPos);
	TeleportEntity(client, targetPos, NULL_VECTOR, zeroVel);

	if (tnIsMl)
	{
		ReplyToCommand(client, "[SM] Teleported to %t.", targetName);
	}
	else
	{
		ReplyToCommand(client, "[SM] Teleported to %s.", targetName);
	}

	return Plugin_Handled;
}

bool GetClientAimPosition(int client, float outPos[3])
{
	float eyePos[3], eyeAng[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle trace = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_ExcludeClient, client);
	if (trace == null || !TR_DidHit(trace))
	{
		delete trace;
		return false;
	}

	float normal[3];
	TR_GetEndPosition(outPos, trace);
	TR_GetPlaneNormal(trace, normal);
	delete trace;

	// Offset slightly off the hit surface to prevent clipping into walls/floors/ceilings
	if (normal[2] < -0.5)
	{
		outPos[2] -= 85.0;
	}
	else if (normal[2] >= 0.5)
	{
		outPos[2] += 8.0;
	}
	else
	{
		outPos[0] += normal[0] * 32.0;
		outPos[1] += normal[1] * 32.0;
	}

	return true;
}

public bool TraceFilter_ExcludeClient(int entity, int contentsMask, int client)
{
	return entity != client;
}
