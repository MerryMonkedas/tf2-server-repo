#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#undef REQUIRE_PLUGIN
#include <server_core>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define KEYS_TAG "\x0700D4FF[Keys]\x01"

ConVar g_cvEnabled = null;

int g_iButtons[MAXPLAYERS + 1];
float g_fLastYaw[MAXPLAYERS + 1];
int g_iMouseDir[MAXPLAYERS + 1]; // -1 = left, 0 = none, 1 = right

// Per-client preference: 0 = auto (show when spectating on surf), 1 = always on (self + spec), -1 = always off
int g_iPref[MAXPLAYERS + 1];
bool g_bHudVisible[MAXPLAYERS + 1];

bool g_bIsSurfMap = false;
Handle g_hHud = null;
Handle g_hTimer = null;

public Plugin myinfo =
{
	name = "TF2 Surf Spectator ShowKeys",
	author = "Monkedas Server",
	description = "Displays live WASD, Jump, Duck, mouse strafe direction, and speed when spectating on Surf (or via !keys)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_showkeys_enabled", "1", "Enable Surf Spectator ShowKeys HUD (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	RegConsoleCmd("sm_keys", Command_ToggleKeys, "Toggle live keypress HUD (Auto / Always On / Off)");
	RegConsoleCmd("sm_showkeys", Command_ToggleKeys, "Toggle live keypress HUD (Auto / Always On / Off)");

	g_hHud = CreateHudSynchronizer();

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iButtons[i] = 0;
		g_fLastYaw[i] = 0.0;
		g_iMouseDir[i] = 0;
		g_iPref[i] = 0;
		g_bHudVisible[i] = false;
	}

	RefreshSurfState();
	g_hTimer = CreateTimer(0.10, Timer_UpdateKeysHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ClearAllHuds();
	delete g_hTimer;
	delete g_hHud;
}

public void OnMapStart()
{
	RefreshSurfState();
	delete g_hTimer;
	g_hTimer = CreateTimer(0.10, Timer_UpdateKeysHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_hTimer = null;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	RefreshSurfState();
}

public void OnClientPutInServer(int client)
{
	g_iButtons[client] = 0;
	g_fLastYaw[client] = 0.0;
	g_iMouseDir[client] = 0;
	g_iPref[client] = 0;
	g_bHudVisible[client] = false;
}

public void OnClientDisconnect(int client)
{
	g_iButtons[client] = 0;
	g_iMouseDir[client] = 0;
	g_bHudVisible[client] = false;
}

void RefreshSurfState()
{
	g_bIsSurfMap = false;

	if (LibraryExists("server_core"))
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		if (StrEqual(mode, "surf", false))
		{
			g_bIsSurfMap = true;
			return;
		}
	}

	char map[64];
	GetCurrentMap(map, sizeof(map));
	if (StrContains(map, "surf_", false) == 0)
		g_bIsSurfMap = true;
}

void ClearAllHuds()
{
	if (g_hHud == null)
		return;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bHudVisible[i] && IsClientInGame(i) && !IsFakeClient(i))
			ClearSyncHud(i, g_hHud);
		g_bHudVisible[i] = false;
	}
}

public Action Command_ToggleKeys(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	// Cycle: Auto (0) -> Always On (1) -> Off (-1) -> Auto (0)
	if (g_iPref[client] == 0)
	{
		g_iPref[client] = 1;
		PrintToChat(client, "%s Keypress HUD set to \x0755FF55ALWAYS ON\x01 (shows your keys & spectated player's keys).", KEYS_TAG);
	}
	else if (g_iPref[client] == 1)
	{
		g_iPref[client] = -1;
		if (g_bHudVisible[client] && g_hHud != null)
		{
			ClearSyncHud(client, g_hHud);
			g_bHudVisible[client] = false;
		}
		PrintToChat(client, "%s Keypress HUD set to \x07FF5555OFF\x01.", KEYS_TAG);
	}
	else
	{
		g_iPref[client] = 0;
		PrintToChat(client, "%s Keypress HUD set to \x0700D4FFAUTO\x01 (shows automatically when spectating on Surf).", KEYS_TAG);
	}

	return Plugin_Handled;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	g_iButtons[client] = buttons;

	float yaw = angles[1];
	float diff = yaw - g_fLastYaw[client];
	while (diff > 180.0) diff -= 360.0;
	while (diff < -180.0) diff += 360.0;
	g_fLastYaw[client] = yaw;

	if (diff > 0.25)
		g_iMouseDir[client] = -1; // turning left (yaw increases in Source)
	else if (diff < -0.25)
		g_iMouseDir[client] = 1;  // turning right (yaw decreases in Source)
	else
		g_iMouseDir[client] = 0;

	return Plugin_Continue;
}

int GetSpectatedPlayer(int client)
{
	if (IsPlayerAlive(client))
		return 0;

	int obsMode = GetEntProp(client, Prop_Send, "m_iObserverMode");
	// 4 = OBS_MODE_IN_EYE (1st person), 5 = OBS_MODE_CHASE (3rd person)
	if (obsMode != 4 && obsMode != 5)
		return 0;

	int target = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget");
	if (target > 0 && target <= MaxClients && IsClientInGame(target) && IsPlayerAlive(target))
		return target;

	return 0;
}

public Action Timer_UpdateKeysHud(Handle timer)
{
	if (g_cvEnabled == null || !g_cvEnabled.BoolValue || g_hHud == null)
	{
		ClearAllHuds();
		return Plugin_Continue;
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;

		int target = 0;
		bool isSpec = false;

		if (g_iPref[i] == -1)
		{
			target = 0;
		}
		else if (g_iPref[i] == 1)
		{
			if (IsPlayerAlive(i))
				target = i;
			else
			{
				target = GetSpectatedPlayer(i);
				isSpec = (target > 0);
			}
		}
		else // Auto (0): show when spectating someone on Surf
		{
			if (g_bIsSurfMap)
			{
				target = GetSpectatedPlayer(i);
				isSpec = (target > 0);
			}
		}

		if (target <= 0)
		{
			if (g_bHudVisible[i])
			{
				ClearSyncHud(i, g_hHud);
				g_bHudVisible[i] = false;
			}
			continue;
		}

		int btns = g_iButtons[target];
		bool w = (btns & IN_FORWARD) != 0;
		bool a = (btns & IN_MOVELEFT) != 0;
		bool s = (btns & IN_BACK) != 0;
		bool d = (btns & IN_MOVERIGHT) != 0;
		bool jmp = (btns & IN_JUMP) != 0;
		bool duck = (btns & IN_DUCK) != 0;

		int mdir = g_iMouseDir[target];
		char mouseStr[16];
		if (mdir < 0)
			strcopy(mouseStr, sizeof(mouseStr), "<<<");
		else if (mdir > 0)
			strcopy(mouseStr, sizeof(mouseStr), ">>>");
		else
			strcopy(mouseStr, sizeof(mouseStr), " - ");

		float vel[3];
		GetEntPropVector(target, Prop_Data, "m_vecVelocity", vel);
		int speed = RoundToNearest(SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]));

		SetHudTextParams(-1.0, 0.68, 0.20, 120, 240, 255, 255, 0, 0.0, 0.0, 0.0);
		if (isSpec)
		{
			ShowSyncHudText(i, g_hHud,
				"      %s\n  %s   %s   %s\n%s   %s\nMouse: %s  |  %d u/s  (%N)",
				w ? "[W]" : " _ ",
				a ? "[A]" : " _ ",
				s ? "[S]" : " _ ",
				d ? "[D]" : " _ ",
				jmp ? "[JUMP]" : " ---- ",
				duck ? "[DUCK]" : " ---- ",
				mouseStr, speed, target);
		}
		else
		{
			ShowSyncHudText(i, g_hHud,
				"      %s\n  %s   %s   %s\n%s   %s\nMouse: %s  |  %d u/s",
				w ? "[W]" : " _ ",
				a ? "[A]" : " _ ",
				s ? "[S]" : " _ ",
				d ? "[D]" : " _ ",
				jmp ? "[JUMP]" : " ---- ",
				duck ? "[DUCK]" : " ---- ",
				mouseStr, speed);
		}

		g_bHudVisible[i] = true;
	}

	return Plugin_Continue;
}
