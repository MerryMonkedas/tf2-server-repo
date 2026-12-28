#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.1.0"
#define STUCK_TAG "\x0733CCFF[Unstuck]\x01"

float g_fNextStuckTime[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "General Player Unstuck",
	author = "Monkedas Server",
	description = "Detects stuck players (including scaled Giants) and safely nudges them to nearby open space (!stuck / !unstuck)",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	RegConsoleCmd("sm_stuck", Command_Stuck, "Safely unstuck yourself if trapped in geometry, props, or players");
	RegConsoleCmd("sm_unstuck", Command_Stuck, "Safely unstuck yourself if trapped in geometry, props, or players");
}

public void OnClientPutInServer(int client)
{
	g_fNextStuckTime[client] = 0.0;
}

public void OnClientDisconnect(int client)
{
	g_fNextStuckTime[client] = 0.0;
}

public bool TraceFilter_Stuck(int entity, int contentsMask, int client)
{
	if (entity == client)
		return false;

	if (entity > 0 && LibraryExists("dimensions"))
	{
		if (!Dim_IsSameDimension(client, entity))
			return false;
	}
	return true;
}

static bool IsCompetitiveUnstuckMode()
{
	if (!LibraryExists("server_core"))
		return false;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	return (StrEqual(mode, "deathrun", false)
		|| StrEqual(mode, "prophunt", false)
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "dodgeball", false)
		|| StrEqual(mode, "microtf2", false)
		|| StrEqual(mode, "zi", false)
		|| StrEqual(mode, "smashbros", false)
		|| StrEqual(mode, "bowling", false)
		|| StrEqual(mode, "surf", false));
}

static void GetScaledPlayerHull(int client, float mins[3], float maxs[3])
{
	GetClientMins(client, mins);
	GetClientMaxs(client, maxs);

	float scale = 1.0;
	if (HasEntProp(client, Prop_Send, "m_flModelScale"))
	{
		scale = GetEntPropFloat(client, Prop_Send, "m_flModelScale");
		if (scale < 0.35) scale = 0.35;
		if (scale > 3.0)  scale = 3.0;
	}

	if (scale > 1.0)
	{
		mins[0] *= scale;
		mins[1] *= scale;
		maxs[0] *= scale;
		maxs[1] *= scale;
		maxs[2] *= scale;
	}
}

static bool IsHullBlocked(int client, const float pos[3], const float mins[3], const float maxs[3])
{
	float checkPos[3];
	checkPos[0] = pos[0];
	checkPos[1] = pos[1];
	checkPos[2] = pos[2];

	if (TR_PointOutsideWorld(checkPos))
		return true;

	Handle tr = TR_TraceHullFilterEx(checkPos, checkPos, mins, maxs, MASK_PLAYERSOLID, TraceFilter_Stuck, client);
	bool blocked = TR_DidHit(tr);
	delete tr;
	return blocked;
}

public Action Command_Stuck(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use /stuck.", STUCK_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextStuckTime[client])
	{
		PrintToChat(client, "%s Please wait %.1fs before using /stuck again.", STUCK_TAG, g_fNextStuckTime[client] - now);
		return Plugin_Handled;
	}

	float origin[3], mins[3], maxs[3];
	GetClientAbsOrigin(client, origin);
	GetScaledPlayerHull(client, mins, maxs);

	if (!IsHullBlocked(client, origin, mins, maxs))
	{
		PrintToChat(client, "%s You don't appear to be stuck! (Use \x07FFD700/respawn\x01 to return to spawn.)", STUCK_TAG);
		return Plugin_Handled;
	}

	g_fNextStuckTime[client] = now + 3.0;

	// Search expanding rings around the player for the nearest unobstructed open spot
	bool restrictedMode = IsCompetitiveUnstuckMode();
	static const float radii[] = { 28.0, 64.0, 128.0, 200.0 };
	static const float zOffsets[] = { 8.0, 40.0, -24.0 };
	int maxRadii = restrictedMode ? 2 : sizeof(radii);
	float testPos[3];

	// First try straight up slightly (handles floor/doorstep clipping)
	for (int z = 0; z < sizeof(zOffsets); z++)
	{
		testPos[0] = origin[0];
		testPos[1] = origin[1];
		testPos[2] = origin[2] + zOffsets[z];
		if (!IsHullBlocked(client, testPos, mins, maxs))
		{
			float zeroVel[3] = { 0.0, 0.0, 0.0 };
			TeleportEntity(client, testPos, NULL_VECTOR, zeroVel);
			PrintToChat(client, "%s Unstuck! Nudged you to nearby open space.", STUCK_TAG);
			return Plugin_Handled;
		}
	}

	// Expanding horizontal + vertical ring search
	for (int r = 0; r < maxRadii; r++)
	{
		for (int z = 0; z < sizeof(zOffsets); z++)
		{
			for (int a = 0; a < 8; a++)
			{
				float rad = float(a) * (3.14159265 / 4.0);
				testPos[0] = origin[0] + Cosine(rad) * radii[r];
				testPos[1] = origin[1] + Sine(rad) * radii[r];
				testPos[2] = origin[2] + zOffsets[z];

				if (!IsHullBlocked(client, testPos, mins, maxs))
				{
					float zeroVel[3] = { 0.0, 0.0, 0.0 };
					TeleportEntity(client, testPos, NULL_VECTOR, zeroVel);
					PrintToChat(client, "%s Unstuck! Teleported you to nearby open space.", STUCK_TAG);
					return Plugin_Handled;
				}
			}
		}
	}

	if (restrictedMode)
	{
		PrintToChat(client, "%s Could not nudge you free in this gamemode.", STUCK_TAG);
		return Plugin_Handled;
	}

	// Fallback: completely boxed in — teleport safely to active team spawn
	int team = GetClientTeam(client);
	int spawn = -1;
	while ((spawn = FindEntityByClassname(spawn, "info_player_teamspawn")) != -1)
	{
		if (GetEntProp(spawn, Prop_Data, "m_iTeamNum") != team)
			continue;
		if (HasEntProp(spawn, Prop_Data, "m_bDisabled") && GetEntProp(spawn, Prop_Data, "m_bDisabled") != 0)
			continue;

		float sPos[3], sAng[3];
		GetEntPropVector(spawn, Prop_Send, "m_vecOrigin", sPos);
		GetEntPropVector(spawn, Prop_Send, "m_angRotation", sAng);
		if (!IsHullBlocked(client, sPos, mins, maxs))
		{
			float zeroVel[3] = { 0.0, 0.0, 0.0 };
			TeleportEntity(client, sPos, sAng, zeroVel);
			PrintToChat(client, "%s No open space nearby — safely returned you to spawn!", STUCK_TAG);
			return Plugin_Handled;
		}
	}

	// Last resort: if a giant scale blocked even spawn, reset scale briefly and respawn
	if (HasEntProp(client, Prop_Send, "m_flModelScale") && GetEntPropFloat(client, Prop_Send, "m_flModelScale") > 1.0)
		SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);
	TF2_RespawnPlayer(client);
	PrintToChat(client, "%s Completely boxed in — respawned you safely!", STUCK_TAG);
	return Plugin_Handled;
}
