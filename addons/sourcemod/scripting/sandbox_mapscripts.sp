#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define MS_TAG "\x0755DDFF[MapScripts]\x01"

ConVar g_cvEnabled;
char g_sLoadedScript[128];
bool g_bDamageHooked[2048];
bool g_bDimTagged[2048];
int g_iLastButtons[MAXPLAYERS + 1];
float g_flGadgetActiveUntil[MAXPLAYERS + 1];
float g_flLastUseCall[MAXPLAYERS + 1];
char g_sLastLightStyle[4] = "m";

public Plugin myinfo =
{
	name = "TF2 Sandbox Map VScripts Bridge",
	author = "Monkedas Server",
	description = "Auto-loads per-map VScripts (scripts/vscripts/sandbox_maps/<map>.nut), isolates entities to Dim #1, and provides !msreload / !mspos",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	RegPluginLibrary("sandbox_mapscripts");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_mapscripts_enabled", "1", "Enable per-map Sandbox VScripts (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	RegAdminCmd("sm_msreload", Command_ReloadMapScript, ADMFLAG_GENERIC, "Reload the current map's VScript live");
	RegAdminCmd("sm_mspos",    Command_PrintVScriptPos, ADMFLAG_GENERIC, "Print your exact VScript Vector(x, y, z) coordinates for map scripting");
	RegAdminCmd("sm_mstest",   Command_MapScriptTest,   ADMFLAG_GENERIC, "Toggle or trigger VScript R&D prototypes (!mstest [env|strike|auto|envreset|drones|pinatas])");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	AddCommandListener(Listener_VoiceMenuUse, "voicemenu");
}

void TriggerMapScriptUse(int client)
{
	float now = GetGameTime();
	// 0.35s debounce prevents voicemenu 0 0 + vehicles.sp's injected IN_USE from double-firing on the same E press!
	if (now < g_flLastUseCall[client] + 0.35)
		return;

	g_flLastUseCall[client] = now;
	g_flGadgetActiveUntil[client] = now + 60.0;
	char code[128];
	FormatEx(code, sizeof(code), "if (\"MS_OnPlayerUse\" in getroottable()) ::MS_OnPlayerUse(%d);", client);
	SetVariantString(code);
	AcceptEntityInput(0, "RunScriptCode");
}

public Action Listener_VoiceMenuUse(int client, const char[] command, int argc)
{
	if (g_sLoadedScript[0] == '\0' || client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	if (argc >= 2)
	{
		char arg1[4], arg2[4];
		GetCmdArg(1, arg1, sizeof(arg1));
		GetCmdArg(2, arg2, sizeof(arg2));
		if (arg1[0] == '0' && arg2[0] == '0') // Default TF2 E key (Call Medic)
		{
			TriggerMapScriptUse(client);
		}
	}
	return Plugin_Continue;
}

public void OnMapStart()
{
	g_sLoadedScript[0] = '\0';
	strcopy(g_sLastLightStyle, sizeof(g_sLastLightStyle), "m");
	SetLightStyle(0, "m");
	for (int i = 0; i < 2048; i++)
	{
		g_bDamageHooked[i] = false;
		g_bDimTagged[i] = false;
	}
	for (int c = 0; c <= MaxClients; c++)
	{
		g_iLastButtons[c] = 0;
		g_flGadgetActiveUntil[c] = 0.0;
		g_flLastUseCall[c] = 0.0;
	}
	CreateTimer(1.5, Timer_AutoLoadMapScript, _, TIMER_FLAG_NO_MAPCHANGE);
	CreateTimer(5.0, Timer_KeepMapScriptEntitiesIsolated, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public Action OnPlayerRunCmd(int client, int &buttons)
{
	if (g_sLoadedScript[0] == '\0' || client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int prev = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	int newlyPressed = buttons & ~prev;
	if (newlyPressed == 0)
		return Plugin_Continue;

	if (newlyPressed & IN_USE)
	{
		TriggerMapScriptUse(client);
	}
	if ((newlyPressed & (IN_JUMP | IN_DUCK)) && (!(GetEntityFlags(client) & FL_ONGROUND) || g_flGadgetActiveUntil[client] > GetGameTime()))
	{
		char code[128];
		FormatEx(code, sizeof(code), "if (\"MS_OnPlayerDismount\" in getroottable()) ::MS_OnPlayerDismount(%d, %d);", client, (newlyPressed & IN_JUMP) ? 1 : 0);
		SetVariantString(code);
		AcceptEntityInput(0, "RunScriptCode");
	}
	if ((newlyPressed & IN_ATTACK) && g_flGadgetActiveUntil[client] > GetGameTime())
	{
		char code[128];
		FormatEx(code, sizeof(code), "if (\"MS_OnPlayerAttack\" in getroottable()) ::MS_OnPlayerAttack(%d);", client);
		SetVariantString(code);
		AcceptEntityInput(0, "RunScriptCode");
	}
	return Plugin_Continue;
}

public void OnEntityDestroyed(int entity)
{
	if (entity > 0 && entity < 2048)
	{
		g_bDamageHooked[entity] = false;
		g_bDimTagged[entity] = false;
	}
}

void TryHookShootableMapEntity(int ent, const char[] tname)
{
	if (ent <= MaxClients || ent >= 2048 || g_bDamageHooked[ent])
		return;

	if (StrEqual(tname, "ms_drone", false) || StrEqual(tname, "ms_pinata", false))
	{
		SDKHook(ent, SDKHook_OnTakeDamage, Hook_MSPropTakeDamage);
		g_bDamageHooked[ent] = true;
	}
}

public Action Hook_MSPropTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (victim <= MaxClients || !IsValidEntity(victim))
		return Plugin_Continue;

	int atk = (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker)) ? attacker : 0;
	char code[128];
	FormatEx(code, sizeof(code), "if (\"MS_DamageTarget\" in getroottable()) ::MS_DamageTarget(%d, %d, %.1f);", victim, atk, damage);
	SetVariantString(code);
	AcceptEntityInput(0, "RunScriptCode");
	return Plugin_Continue;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	CreateTimer(1.0, Timer_AutoLoadMapScript, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_AutoLoadMapScript(Handle timer)
{
	LoadCurrentMapScript(false);
	return Plugin_Stop;
}

bool IsSandboxOrTradeMode()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (!LibraryExists("server_core"))
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	return (StrEqual(mode, "sandbox", false)
		|| StrEqual(mode, "trade", false)
		|| StrEqual(mode, "idle", false));
}

bool ResolveMapScriptPath(char[] scriptRelPath, int maxlen)
{
	char mapName[PLATFORM_MAX_PATH], diskPath[PLATFORM_MAX_PATH];
	GetCurrentMap(mapName, sizeof(mapName));

	// Strip workshop prefix if present
	int slash = FindCharInString(mapName, '/', true);
	if (slash != -1)
		strcopy(mapName, sizeof(mapName), mapName[slash + 1]);

	// 1. Exact match: scripts/vscripts/sandbox_maps/<mapname>.nut
	FormatEx(scriptRelPath, maxlen, "sandbox_maps/%s.nut", mapName);
	FormatEx(diskPath, sizeof(diskPath), "scripts/vscripts/%s", scriptRelPath);
	if (FileExists(diskPath, true))
		return true;

	// 2. Fallback for BigCity variants (e.g. bigcity_tf -> pk_bigcity_tf.nut)
	if (StrContains(mapName, "bigcity", false) != -1)
	{
		strcopy(scriptRelPath, maxlen, "sandbox_maps/pk_bigcity_tf.nut");
		FormatEx(diskPath, sizeof(diskPath), "scripts/vscripts/%s", scriptRelPath);
		if (FileExists(diskPath, true))
			return true;
	}

	scriptRelPath[0] = '\0';
	return false;
}

void LoadCurrentMapScript(bool announce)
{
	if (!IsSandboxOrTradeMode())
		return;

	char scriptPath[128];
	if (!ResolveMapScriptPath(scriptPath, sizeof(scriptPath)))
		return;

	strcopy(g_sLoadedScript, sizeof(g_sLoadedScript), scriptPath);

	// Execute the .nut file on worldspawn (entity 0)
	SetVariantString(scriptPath);
	AcceptEntityInput(0, "RunScriptFile");

	LogMessage("[MapScripts] Loaded VScript: scripts/vscripts/%s", scriptPath);
	if (announce)
		PrintToChatAll("%s Reloaded map VScript: \x07FFCC00%s\x01", MS_TAG, scriptPath);

	// Tag all VScript-spawned entities (targetname prefix "ms_") to Dimension #1 so private dims stay clean
	CreateTimer(0.5, Timer_TagMapScriptEntities, _, TIMER_FLAG_NO_MAPCHANGE);
}

void SweepMapScriptEntities(bool logCount)
{
	bool hasDim = LibraryExists("dimensions");
	char tname[64], cls[48];
	int newlyTagged = 0;

	for (int ent = MaxClients + 1; ent < 2048; ent++)
	{
		if (g_bDimTagged[ent])
			continue;
		if (!IsValidEntity(ent) || !HasEntProp(ent, Prop_Data, "m_iName"))
			continue;

		GetEntPropString(ent, Prop_Data, "m_iName", tname, sizeof(tname));
		if (StrContains(tname, "ms_", false) != 0)
			continue;

		TryHookShootableMapEntity(ent, tname);

		if (hasDim)
		{
			GetEntityClassname(ent, cls, sizeof(cls));
			// Only hook SetTransmit on visible networked props/beams (never invisible info_target/controllers)
			if (StrEqual(cls, "prop_dynamic", false) || StrEqual(cls, "env_beam", false) || StrEqual(cls, "info_particle_system", false))
			{
				Dim_SetEntityDimension(ent, 1);
				newlyTagged++;
			}
		}
		g_bDimTagged[ent] = true;
	}

	if (logCount && newlyTagged > 0)
		LogMessage("[MapScripts] Isolated %d map-script entities to Dimension #1.", newlyTagged);
}

public Action Timer_TagMapScriptEntities(Handle timer)
{
	SyncWorldLightStyleFromFog();
	SweepMapScriptEntities(true);
	return Plugin_Stop;
}

void SyncWorldLightStyleFromFog()
{
	int fogEnt = -1;
	char tname[64];
	while ((fogEnt = FindEntityByClassname(fogEnt, "env_fog_controller")) != -1)
	{
		GetEntPropString(fogEnt, Prop_Data, "m_iName", tname, sizeof(tname));
		if (StrEqual(tname, "ms_env_fog", false))
			break;
	}

	char desired[4] = "m";
	if (fogEnt != -1 && IsValidEntity(fogEnt) && GetEntProp(fogEnt, Prop_Send, "m_fog.enable") != 0)
	{
		int col = GetEntProp(fogEnt, Prop_Send, "m_fog.colorPrimary");
		int r = col & 0xFF;
		if (r >= 180)
			strcopy(desired, sizeof(desired), "i"); // Golden Sunset (warm dusk)
		else if (r >= 25)
			strcopy(desired, sizeof(desired), "d"); // Thunder Storm (dark overcast)
		else
			strcopy(desired, sizeof(desired), "b"); // Neon Midnight (deep night)
	}

	if (!StrEqual(desired, g_sLastLightStyle))
	{
		strcopy(g_sLastLightStyle, sizeof(g_sLastLightStyle), desired);
		SetLightStyle(0, desired);
	}
}

public Action Timer_KeepMapScriptEntitiesIsolated(Handle timer)
{
	if (g_sLoadedScript[0] == '\0')
		return Plugin_Continue;

	SyncWorldLightStyleFromFog();
	SweepMapScriptEntities(false);
	return Plugin_Continue;
}

void RunMapScriptCode(const char[] code)
{
	SetVariantString(code);
	AcceptEntityInput(0, "RunScriptCode");
	CreateTimer(0.25, Timer_TagMapScriptEntities, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Command_MapScriptTest(int client, int args)
{
	if (g_sLoadedScript[0] == '\0')
	{
		ReplyToCommand(client, "[MapScripts] No VScript is currently loaded on this map.");
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		if (!ExecuteMapScriptTestAction(client, arg))
			ReplyToCommand(client, "[MapScripts] Usage: !mstest [env | strike | auto | envreset | drones | pinatas]");
		return Plugin_Handled;
	}

	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
	{
		ReplyToCommand(client, "[MapScripts] Usage: sm_mstest <env|strike|auto|envreset|drones|pinatas>");
		return Plugin_Handled;
	}

	DisplayMapScriptTestMenu(client);
	return Plugin_Handled;
}

bool ExecuteMapScriptTestAction(int client, const char[] action)
{
	if (StrEqual(action, "env", false))
	{
		RunMapScriptCode("if (\"MS_EnvCycle\" in getroottable()) ::MS_EnvCycle();");
		return true;
	}
	if (StrEqual(action, "strike", false))
	{
		if (client > 0 && client <= MaxClients && IsClientInGame(client))
		{
			float pos[3];
			GetClientAbsOrigin(client, pos);
			char code[160];
			FormatEx(code, sizeof(code), "if (\"MS_TriggerLightning\" in getroottable()) ::MS_TriggerLightning(Vector(%.1f, %.1f, %.1f));", pos[0], pos[1], pos[2]);
			RunMapScriptCode(code);
		}
		else
		{
			RunMapScriptCode("if (\"MS_TriggerLightning\" in getroottable()) ::MS_TriggerLightning(null);");
		}
		return true;
	}
	if (StrEqual(action, "auto", false))
	{
		RunMapScriptCode("if (\"MS_EnvToggleAuto\" in getroottable()) ::MS_EnvToggleAuto();");
		return true;
	}
	if (StrEqual(action, "envreset", false))
	{
		RunMapScriptCode("if (\"MS_EnvReset\" in getroottable()) ::MS_EnvReset();");
		return true;
	}
	if (StrEqual(action, "drones", false))
	{
		RunMapScriptCode("if (\"MS_ToggleDrones\" in getroottable()) ::MS_ToggleDrones();");
		return true;
	}
	if (StrEqual(action, "pinatas", false))
	{
		RunMapScriptCode("if (\"MS_TogglePinatas\" in getroottable()) ::MS_TogglePinatas();");
		return true;
	}
	if (StrEqual(action, "flyby", false))
	{
		if (client > 0 && client <= MaxClients && IsClientInGame(client))
		{
			g_flGadgetActiveUntil[client] = GetGameTime() + 120.0;
			char code[128];
			FormatEx(code, sizeof(code), "if (\"MS_StartFlyby\" in getroottable()) ::MS_StartFlyby(%d);", client);
			RunMapScriptCode(code);
		}
		return true;
	}
	return false;
}

void DisplayMapScriptTestMenu(int client)
{
	Menu menu = new Menu(MenuHandler_MapScriptTest);
	menu.SetTitle("BigCity VScript R&D Controls");
	menu.AddItem("env",      "Cycle Environment (Day/Sunset/Storm/Night)");
	menu.AddItem("strike",   "Trigger Lightning Strike (at your pos)");
	menu.AddItem("auto",     "Toggle Environment Auto-Cycle (45s)");
	menu.AddItem("envreset", "Reset Environment to Clear Day");
	menu.AddItem("drones",   "Toggle Autonomous Patrol Drones (4)");
	menu.AddItem("pinatas",  "Toggle Floating Shootable Pinatas (6)");
	menu.AddItem("flyby",    "Start/Stop Cinematic Skyline Flyby Camera");
	menu.AddItem("reload",   "Reload Map VScript (!msreload)");
	menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_MapScriptTest(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return 0;

	char info[32];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "reload"))
	{
		Command_ReloadMapScript(client, 0);
	}
	else
	{
		ExecuteMapScriptTestAction(client, info);
	}

	DisplayMapScriptTestMenu(client);
	return 0;
}

public Action Command_ReloadMapScript(int client, int args)
{
	if (!g_cvEnabled.BoolValue)
	{
		ReplyToCommand(client, "[MapScripts] Map scripts are disabled (sm_mapscripts_enabled 0).");
		return Plugin_Handled;
	}

	// Clean up previous ms_* entities before re-running
	char tname[64], cls[48];
	for (int ent = MaxClients + 1; ent < 2048; ent++)
	{
		if (!IsValidEntity(ent) || !HasEntProp(ent, Prop_Data, "m_iName"))
			continue;
		GetEntPropString(ent, Prop_Data, "m_iName", tname, sizeof(tname));
		if (StrContains(tname, "ms_", false) == 0)
		{
			// Disable active viewcontrol cameras before killing so riders don't get stuck
			GetEntityClassname(ent, cls, sizeof(cls));
			if (StrEqual(cls, "point_viewcontrol", false))
				AcceptEntityInput(ent, "Disable");
			AcceptEntityInput(ent, "Kill");
		}
	}

	LoadCurrentMapScript(true);
	return Plugin_Handled;
}

public Action Command_PrintVScriptPos(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	float pos[3], ang[3];
	GetClientAbsOrigin(client, pos);
	GetClientEyeAngles(client, ang);

	PrintToChat(client, "%s Pos: \x07FFCC00Vector(%.1f, %.1f, %.1f)\x01 (also printed in console)", MS_TAG, pos[0], pos[1], pos[2]);
	PrintToConsole(client, "[MapScripts] Vector(%.1f, %.1f, %.1f)  // EyeAngles: QAngle(%.1f, %.1f, 0.0)", pos[0], pos[1], pos[2], ang[0], ang[1]);
	return Plugin_Handled;
}
