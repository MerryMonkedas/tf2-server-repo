#define MSGTAG "\x01[\x04TF2SB\x01]"

//bool
#if defined _SteamWorks_Included
bool steamworks = false;
#endif

bool g_bIN_SCORE[MAXPLAYERS + 1];
bool g_bDisableTips[MAXPLAYERS + 1];
bool g_bDisableTabMenu[MAXPLAYERS + 1];
bool g_bEntIsPhys[MAX_HOOK_ENTITIES];
bool g_bEntIsDoll[MAX_HOOK_ENTITIES];

//Handle
Handle g_hCookieDisableTips = INVALID_HANDLE;
Handle g_hCookieDisableTabMenu = INVALID_HANDLE;
Handle g_hCvarServerTag = INVALID_HANDLE;
Handle g_hCvarGameDesc = INVALID_HANDLE;
Handle g_hBlackListArray;
Handle g_hCvarSwitch = INVALID_HANDLE;
Handle g_hCvarNonOwner = INVALID_HANDLE;
Handle g_hCvarFly = INVALID_HANDLE;
Handle g_hCvarPhysSwitch = INVALID_HANDLE;
Handle g_hCvarTips = INVALID_HANDLE;
Handle g_hCvarClPhysLimit	 = INVALID_HANDLE;
Handle g_hCvarClDonatorLimit = INVALID_HANDLE;
Handle g_hCvarClPropLimit = INVALID_HANDLE;
Handle g_hCvarClDollLimit = INVALID_HANDLE;
Handle g_hCvarServerLimit = INVALID_HANDLE;
Handle g_hTopBannerHud = INVALID_HANDLE;
Handle g_hPropCountHud = INVALID_HANDLE;
Handle g_hEntityInfoHud = INVALID_HANDLE;
Handle g_hHudTimer = INVALID_HANDLE;

//int
int g_iCvarEnabled;
int g_iCvarNonOwner;
int g_iCvarFly;
int g_iCvarPhysEnabled;
int g_iCvarTips;
int g_iCvarClPropLimit;
int g_iCvarClDonatorLimit;
int g_iCvarClPhysLimit;
int g_iCvarClDollLimit;
int g_iCvarServerLimit;
int g_iPropCurrent[MAXPLAYERS + 1];
int g_iPhysCurrent[MAXPLAYERS + 1];
int g_iDollCurrent[MAXPLAYERS + 1];
int g_iServerCurrent;
int g_iEntOwner[MAX_HOOK_ENTITIES] =  { -1, ... };

//char
static const char tips[5][] =  
{
	"tip1",
	"tip2",
	"tip3",
	"tip4",
	"tip5"
};

//float
float g_fCoolDown[MAXPLAYERS + 1];
float g_flLastPropReconcile;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) 
{
	RegPluginLibrary("build_test");
	
	CreateNative("Build_RegisterEntityOwner", Native_RegisterOwner);
	CreateNative("Build_ReturnEntityOwner", Native_ReturnOwner);
	CreateNative("Build_SetLimit", Native_SetLimit);
	CreateNative("Build_AllowToUse", Native_AllowToUse);
	CreateNative("Build_AllowFly", Native_AllowFly);
	CreateNative("Build_IsAdmin", Native_IsAdmin);
	CreateNative("Build_ClientAimEntity", Native_ClientAimEntity);
	CreateNative("Build_IsEntityOwner", Native_IsOwner);
	CreateNative("Build_Logging", Native_LogCmds);
	CreateNative("Build_PrintToChat", Native_PrintToChat);
	CreateNative("Build_PrintToAll", Native_PrintToAll);
	CreateNative("Build_AddBlacklist", Native_AddBlacklist);
	CreateNative("Build_RemoveBlacklist", Native_RemoveBlacklist);
	CreateNative("Build_IsBlacklisted", Native_IsBlacklisted);
	CreateNative("Build_IsClientValid", Native_IsClientValid);
	CreateNative("Build_ResetPhysProps", Native_ResetPhysProps);
	CreateNative("Build_DelPhysProp", Native_DelPhysProp);
	CreateNative("Build_GetCurrentProps", Native_GetCurrentProps);
	CreateNative("Build_GetCurrentPhysProps", Native_GetCurrentPhysProps);
	CreateNative("Build_AddToPropCount", Native_AddToPropCount);
	CreateNative("Build_RemoveFromPropCount", Native_RemoveFromPropCount);

	#if defined _steamtools_included
	MarkNativeAsOptional("Steam_SetGameDescription");
	#endif
	#if defined _SteamWorks_Included
	MarkNativeAsOptional("SteamWorks_SetGameDescription");
	#endif
	
	return APLRes_Success;
}

public void OnLibraryAdded_Protocols(const char[] name)
{
	#if defined _updater_included
	if (StrEqual(name, "updater"))
	{
		Updater_AddPlugin(UPDATE_URL);
	}
	#endif

	#if defined _SteamWorks_Included
		steamworks = true;
	#endif
}

public void OnConfigsExecuted() 
{
	g_iCvarEnabled = GetConVarInt(g_hCvarSwitch);
	if (g_iCvarEnabled >= 1)
	{
		ConVar cvTurbo = FindConVar("sv_turbophysics");
		if (cvTurbo != null && cvTurbo.IntValue != 0)
			cvTurbo.SetInt(0);
		ConfigureAllBouncyBalls();
	}
	if (g_iCvarEnabled == 2 && GetConVarBool(g_hCvarServerTag))
		TagsCheck("tf2sb");
	
	if (g_iCvarEnabled == 2 && GetConVarBool(g_hCvarGameDesc))
	{
		char sBuffer[64];
		Format(sBuffer, sizeof(sBuffer), "TF2: Sandbox %s", BUILDMOD_VER);
		#if defined _SteamWorks_Included
		if (steamworks)
		{
			SteamWorks_SetGameDescription(sBuffer);
		}
		#endif
	}
}

public void OnPluginStart_Protocols() 
{
	#if defined _updater_included
	if (LibraryExists("updater"))
	{
		Updater_AddPlugin(UPDATE_URL);
	}
	#endif

	g_hCvarSwitch = CreateConVar("sbox_enable", "2", "Turn on, off TF2SB, or admins only.\n0 = Off\n1 = Admins Only\n2 = Enabled for everyone", 0, true, 0.0, true, 2.0);
	g_hCvarNonOwner = CreateConVar("sbox_nonowner", "0", "Disable anti-grief", 0, true, 0.0, true, 1.0);
	g_hCvarFly = CreateConVar("sbox_noclip", "1", "Can players can use !fly or noclip to noclip or not?", 0, true, 0.0, true, 1.0);
	g_hCvarTips = CreateConVar("sbox_tips", "1", "Will TF2Sandbox Tips be displayed?", 0, true, 0.0, true, 1.0);
	g_hCvarPhysSwitch = CreateConVar("sbox_enablephysprops", "0", "Allow props with physics", 0, true, 0.0, true, 1.0);
	g_hCvarClPropLimit = CreateConVar("sbox_maxpropsperplayer", "120", "Player prop spawn limit.", 0, true, 0.0);
	g_hCvarClDonatorLimit = CreateConVar("sbox_maxpropsperdonator", "300", "Donator Player prop spawn limit.", 0, true, 0.0);
	g_hCvarClPhysLimit = CreateConVar("sbox_maxphyspropsperplayer", "50", "Player phys prop limit", 0, true, 0.0);
	g_hCvarClDollLimit = CreateConVar("sbox_maxragdolls", "10", "Player doll spawn limit.", 0, true, 0.0);
	g_hCvarServerLimit = CreateConVar("sbox_maxprops", "2000", "Server-side props limit", 0, true, 0.0);
	g_hCvarServerTag = CreateConVar("sbox_tag", "1", "Enable 'tf2sb' tag", 0, true, 1.0);
	g_hCvarGameDesc = CreateConVar("sbox_gamedesc", "1", "Change game name to 'TF2 Sandbox Version'?", 0, true, 1.0);
	RegAdminCmd("sm_version", Command_Version, 0, "Show TF2SB Core version");
	RegAdminCmd("sm_my", Command_SpawnCount, 0, "Show how many entities are you spawned.");
	RegConsoleCmd("sm_tips", Command_ToggleTips, "Toggle TF2Sandbox chat tips");
	RegConsoleCmd("sm_toggletips", Command_ToggleTips, "Toggle TF2Sandbox chat tips");
	RegConsoleCmd("sm_tabmenu", Command_ToggleTabMenu, "Toggle whether pressing TAB opens the /build menu");
	RegConsoleCmd("sm_tabbuild", Command_ToggleTabMenu, "Toggle whether pressing TAB opens the /build menu");

	g_hCookieDisableTips = RegClientCookie("tf2sb_disable_tips", "Disable TF2Sandbox chat tips", CookieAccess_Public);
	g_hCookieDisableTabMenu = RegClientCookie("tf2sb_disable_tab_menu", "Disable TAB opening TF2Sandbox /build menu", CookieAccess_Public);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && AreClientCookiesCached(i))
		{
			OnClientCookiesCached(i);
		}
	}
	
	g_iCvarEnabled = GetConVarInt(g_hCvarSwitch);
	g_iCvarTips = GetConVarBool(g_hCvarTips);
	g_iCvarNonOwner = GetConVarBool(g_hCvarNonOwner);
	g_iCvarFly = GetConVarBool(g_hCvarFly);
	g_iCvarPhysEnabled = GetConVarBool(g_hCvarPhysSwitch);
	g_iCvarClPhysLimit = GetConVarInt(g_hCvarClPhysLimit);
	g_iCvarClPropLimit = GetConVarInt(g_hCvarClPropLimit);
	g_iCvarClDonatorLimit = GetConVarInt(g_hCvarClDonatorLimit);
	g_iCvarClDollLimit = GetConVarInt(g_hCvarClDollLimit);
	g_iCvarServerLimit = GetConVarInt(g_hCvarServerLimit);
	
	HookConVarChange(g_hCvarSwitch, Hook_CvarEnabled);
	HookConVarChange(g_hCvarNonOwner, Hook_CvarNonOwner);
	HookConVarChange(g_hCvarFly, Hook_CvarFly);
	HookConVarChange(g_hCvarPhysSwitch, Hook_CvarPhysEnabled);
	HookConVarChange(g_hCvarTips, Hook_CvarTips);
	HookConVarChange(g_hCvarClPhysLimit, Hook_CvarClPhysLimit);
	HookConVarChange(g_hCvarClPropLimit, Hook_CvarClPropLimit);
	HookConVarChange(g_hCvarClDonatorLimit, Hook_CvarClDonatorLimit);
	HookConVarChange(g_hCvarClDollLimit, Hook_CvarClDollLimit);
	HookConVarChange(g_hCvarServerLimit, Hook_CvarServerLimit);
	
	#if defined _SteamWorks_Included
		steamworks = LibraryExists("SteamWorks");
	#endif

	g_hBlackListArray = CreateArray(ByteCountToCells(128));
	ReadBlackList();
	CreateTimer(90.0, HandleTips, 0, TIMER_REPEAT);

	AutoExecConfig();
	LoadTranslations("tf2sandbox.phrases");

	PrintToServer("%T", "tf2sb1", LANG_SERVER);
	PrintToServer("%T", "tf2sb2", LANG_SERVER, BUILDMOD_VER);
}

public void OnMapStart_Protocols() 
{
	for (int i = 0; i < MAX_HOOK_ENTITIES; i++)
	{
		g_iEntOwner[i] = -1;
		g_bEntIsPhys[i] = false;
		g_bEntIsDoll[i] = false;
	}
	for (int i = 0; i <= MaxClients; i++)
	{
		g_iPropCurrent[i] = 0;
		g_iPhysCurrent[i] = 0;
		g_iDollCurrent[i] = 0;
	}
	g_iServerCurrent = 0;
	g_flLastPropReconcile = GetGameTime();

	if (g_hHudTimer != INVALID_HANDLE)
	{
		KillTimer(g_hHudTimer);
		g_hHudTimer = INVALID_HANDLE;
	}
	g_hHudTimer = CreateTimer(0.1, DisplayHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	Build_FirstRun();
	
	for (int client = 1; client <= MaxClients; client++)
	{
		if(IsClientInGame(client))
		{
			OnClientPutInServer_Protocols(client);
		}
	}
}

public void OnEntityDestroyed(int entity)
{
	if (entity < 0 || entity >= MAX_HOOK_ENTITIES)
		return;

	int owner = g_iEntOwner[entity];
	if (owner > 0 && owner <= MaxClients)
	{
		if (g_bEntIsDoll[entity])
		{
			if (g_iDollCurrent[owner] > 0) g_iDollCurrent[owner]--;
			if (g_iPropCurrent[owner] > 0) g_iPropCurrent[owner]--;
		}
		else if (g_bEntIsPhys[entity])
		{
			if (g_iPhysCurrent[owner] > 0) g_iPhysCurrent[owner]--;
		}
		else
		{
			if (g_iPropCurrent[owner] > 0) g_iPropCurrent[owner]--;
		}

		if (g_iServerCurrent > 0)
			g_iServerCurrent--;
	}

	g_iEntOwner[entity] = -1;
	g_bEntIsPhys[entity] = false;
	g_bEntIsDoll[entity] = false;
}

stock void ReconcilePropCounts()
{
	int propCount[MAXPLAYERS + 1];
	int physCount[MAXPLAYERS + 1];
	int dollCount[MAXPLAYERS + 1];
	int total = 0;

	for (int ent = MaxClients + 1; ent < MAX_HOOK_ENTITIES; ent++)
	{
		int owner = g_iEntOwner[ent];
		if (owner <= 0 || owner > MaxClients || !IsValidEntity(ent) || !IsClientInGame(owner))
		{
			g_iEntOwner[ent] = -1;
			g_bEntIsPhys[ent] = false;
			g_bEntIsDoll[ent] = false;
			continue;
		}

		char cls[64];
		GetEntityClassname(ent, cls, sizeof(cls));
		bool isPhys = false;
		if (!g_bEntIsDoll[ent] && StrContains(cls, "prop_physics", false) == 0)
		{
			// Only count prop_physics* as physics when actually unfrozen / in motion.
			isPhys = (Phys_IsPhysicsObject(ent) && Phys_IsMotionEnabled(ent) && GetEntityMoveType(ent) != MOVETYPE_NONE);
		}
		g_bEntIsPhys[ent] = isPhys;

		if (g_bEntIsDoll[ent])
		{
			dollCount[owner]++;
			propCount[owner]++;
		}
		else if (isPhys)
		{
			physCount[owner]++;
		}
		else
		{
			propCount[owner]++;
		}
		total++;
	}

	for (int client = 1; client <= MaxClients; client++)
	{
		g_iPropCurrent[client] = propCount[client];
		g_iPhysCurrent[client] = physCount[client];
		g_iDollCurrent[client] = dollCount[client];
	}
	g_iServerCurrent = total;
}

public void OnClientPutInServer_Protocols(int client)
{
	g_fCoolDown[client] = 0.0;
	g_iPropCurrent[client] = 0;
	g_iPhysCurrent[client] = 0;
	g_iDollCurrent[client] = 0;
	if (AreClientCookiesCached(client))
	{
		OnClientCookiesCached(client);
	}
	else
	{
		g_bDisableTips[client] = false;
		g_bDisableTabMenu[client] = false;
	}
}

public void OnClientPostAdminCheck(int client)
{
	if (AreClientCookiesCached(client))
	{
		OnClientCookiesCached(client);
	}
}

public void OnClientCookiesCached(int client)
{
	if (IsFakeClient(client))
		return;

	char szVal[8];
	if (g_hCookieDisableTips != INVALID_HANDLE)
	{
		GetClientCookie(client, g_hCookieDisableTips, szVal, sizeof(szVal));
		g_bDisableTips[client] = StrEqual(szVal, "1");
	}
	if (g_hCookieDisableTabMenu != INVALID_HANDLE)
	{
		GetClientCookie(client, g_hCookieDisableTabMenu, szVal, sizeof(szVal));
		g_bDisableTabMenu[client] = StrEqual(szVal, "1");
	}
}

public Action Command_ToggleTabMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bDisableTabMenu[client] = !g_bDisableTabMenu[client];
	if (g_hCookieDisableTabMenu != INVALID_HANDLE)
	{
		SetClientCookie(client, g_hCookieDisableTabMenu, g_bDisableTabMenu[client] ? "1" : "0");
	}

	Build_PrintToChat(client, "TAB -> /build menu is now %s (saved).", g_bDisableTabMenu[client] ? "DISABLED" : "ENABLED");
	return Plugin_Handled;
}

public Action Command_ToggleTips(int client, int args)
{
	if (client <= 0)
	{
		bool newVal = !GetConVarBool(g_hCvarTips);
		SetConVarBool(g_hCvarTips, newVal);
		ReplyToCommand(client, "[TF2SB] Server chat tips %s.", newVal ? "ON" : "OFF");
		return Plugin_Handled;
	}
	if (client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bDisableTips[client] = !g_bDisableTips[client];
	if (g_hCookieDisableTips != INVALID_HANDLE && AreClientCookiesCached(client))
	{
		SetClientCookie(client, g_hCookieDisableTips, g_bDisableTips[client] ? "1" : "0");
	}

	Build_PrintToChat(client, "Chat tips %T", g_bDisableTips[client] ? "off" : "on", client);
	return Plugin_Handled;
}

public Action OnPlayerRunCmd(int client, int &buttons)
{
	if (buttons & IN_SCORE)
	{
		if (g_iCvarEnabled == 2 && IsSandboxModeActive() && !g_bDisableTabMenu[client] && !g_bIN_SCORE[client])
		{
			if (g_fCoolDown[client] <= GetGameTime())
			{
				g_fCoolDown[client] = GetGameTime() + 0.6;

				bool bHandledTarget = false;
				int iAimTarget = Build_ClientAimEntity(client, false, true);
				if (iAimTarget != -1 && IsValidEdict(iAimTarget))
				{
					char szClass[32];
					char szModel[64];
					GetEdictClassname(iAimTarget, szClass, sizeof(szClass));
					GetEntPropString(iAimTarget, Prop_Data, "m_ModelName", szModel, sizeof(szModel));

					if (StrContains(szClass, "prop_door_", false) == 0)
					{
						buttons |= IN_USE;
						g_bIN_SCORE[client] = true;
						return Plugin_Changed;
					}
					else if (StrEqual(szModel, "models/props_lab/teleplatform.mdl"))
					{
						FakeClientCommand(client, "sm_teleporter");
						bHandledTarget = true;
					}
				}

				if (!bHandledTarget && GetClientMenu(client, INVALID_HANDLE) == MenuSource_None)
				{
					DisplayMainMenu(client);
				}
			}
		}

		g_bIN_SCORE[client] = true;
	}
	else
	{
		g_bIN_SCORE[client] = false;
	}
	return Plugin_Continue;
}

bool IsSandboxModeActive()
{
	#if defined _server_core_included
	if (LibraryExists("server_core"))
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		return StrEqual(mode, "sandbox", false);
	}
	#endif
	return (g_iCvarEnabled == 2);
}

public Action DisplayHud(Handle timer)
{
	float now = GetGameTime();
	if (now - g_flLastPropReconcile >= 0.5)
	{
		ReconcilePropCounts();
		g_flLastPropReconcile = now;
	}

	bool showSandboxHud = (g_iCvarEnabled == 2 && IsSandboxModeActive());

	for(int i = 1; i <= MaxClients; i++) if (Build_IsClientValid(i, i))
	{
		if (!showSandboxHud)
		{
			if (g_hTopBannerHud != INVALID_HANDLE)
				ClearSyncHud(i, g_hTopBannerHud);
			if (g_hPropCountHud != INVALID_HANDLE)
				ClearSyncHud(i, g_hPropCountHud);
			continue;
		}
			
		if (!g_bIN_SCORE[i])
		{
			SetHudTextParams(-1.0, 0.01, 0.25, 0, 255, 255, 255, 0, 0.0, 0.0, 0.0);
			if (g_hTopBannerHud != INVALID_HANDLE)
			{
				if (g_bDisableTabMenu[i])
					ShowSyncHudText(i, g_hTopBannerHud, "\nSay !build (!tabmenu to re-enable TAB)");
				else
					ShowSyncHudText(i, g_hTopBannerHud, "\n%T", "hudmsg", i);
			}

			if (CheckCommandAccess(i, "sm_tf2sb_donor", ADMFLAG_RESERVATION))
			{
				if (g_iPropCurrent[i] > 0 || g_iPhysCurrent[i] > 0) {
					SetHudTextParams(0.18, 0.85, 0.25, 0, 255, 255, 255, 0, 0.0, 0.0, 0.0);
					if (g_hPropCountHud != INVALID_HANDLE)
						ShowSyncHudText(i, g_hPropCountHud, "\n%T%i/%i\n%T%i/%i\n%T%i/%i", "hudmsg2", i, g_iPropCurrent[i], g_iCvarClDonatorLimit, "hudmsg3", i, g_iPhysCurrent[i], g_iCvarClPhysLimit, "hudmsg4", i, g_iPhysCurrent[i] + g_iPropCurrent[i], g_iCvarClPhysLimit + g_iCvarClDonatorLimit);
				}
				else if (g_hPropCountHud != INVALID_HANDLE)
					ClearSyncHud(i, g_hPropCountHud);
			}
			else
			{
				if (g_iPropCurrent[i] > 0 || g_iPhysCurrent[i] > 0) {
					SetHudTextParams(0.18, 0.85, 0.25, 0, 255, 255, 255, 0, 0.0, 0.0, 0.0);
					if (g_hPropCountHud != INVALID_HANDLE)
						ShowSyncHudText(i, g_hPropCountHud, "\n%T%i/%i\n%T%i/%i\n%T%i/%i", "hudmsg2", i, g_iPropCurrent[i], g_iCvarClPropLimit, "hudmsg3", i, g_iPhysCurrent[i], g_iCvarClPhysLimit, "hudmsg4", i, g_iPhysCurrent[i] + g_iPropCurrent[i], g_iCvarClPhysLimit + g_iCvarClPropLimit);
				}
				else if (g_hPropCountHud != INVALID_HANDLE)
					ClearSyncHud(i, g_hPropCountHud);
			}
		}
	}
	return Plugin_Continue;
}

public Action HandleTips(Handle timer)
{
	if (g_iCvarTips && g_iCvarEnabled == 2 && IsSandboxModeActive())
	{
		static int s_tipIdx = 0;
		int idx = s_tipIdx % sizeof(tips);
		s_tipIdx = (s_tipIdx + 1) % sizeof(tips);
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && !g_bDisableTips[i])
			{
				Build_PrintToChat(i, "%T", tips[idx], i);
			}
		}
	}
	return Plugin_Continue;
}

public void OnMapEnd() 
{
	g_hHudTimer = INVALID_HANDLE;
	char szFile[128], szData[128];
	BuildPath(Path_SM, szFile, sizeof(szFile), "configs/buildmod/blacklist.ini");
	
	Handle hFile = OpenFile(szFile, "w");
	if (hFile != INVALID_HANDLE)
	{
		for (int i = 0; i < GetArraySize(g_hBlackListArray); i++) 
		{
			GetArrayString(g_hBlackListArray, i, szData, sizeof(szData));
			if (StrContains(szData, "STEAM_") != -1)
				WriteFileString(hFile, szData, false);
		}
		CloseHandle(hFile);
	}
}

public void Hook_CvarEnabled(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarEnabled = GetConVarInt(g_hCvarSwitch);
	if (g_iCvarEnabled >= 1)
	{
		ConVar cvTurbo = FindConVar("sv_turbophysics");
		if (cvTurbo != null && cvTurbo.IntValue != 0)
			cvTurbo.SetInt(0);
		ConfigureAllBouncyBalls();
	}
}

public void Hook_CvarNonOwner(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarNonOwner = GetConVarBool(g_hCvarNonOwner);
}

public void Hook_CvarFly(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarFly = GetConVarBool(g_hCvarFly);
}

public void Hook_CvarPhysEnabled(Handle convar, const char[] oldValue, const char[] newValue)
{
	g_iCvarPhysEnabled = GetConVarBool(g_hCvarPhysSwitch);
}

public void Hook_CvarTips(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarTips = GetConVarBool(g_hCvarTips);
}

public void Hook_CvarClPropLimit(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarClPropLimit = GetConVarInt(g_hCvarClPropLimit);
}

public void Hook_CvarClDonatorLimit(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarClDonatorLimit = GetConVarInt(g_hCvarClDonatorLimit);
}

public void Hook_CvarClPhysLimit(Handle convar, const char[] oldValue, const char[] newValue)
{
	g_iCvarClPhysLimit = GetConVarInt(g_hCvarClPhysLimit);
}

public void Hook_CvarClDollLimit(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarClDollLimit = GetConVarInt(g_hCvarClDollLimit);
}

public void Hook_CvarServerLimit(Handle convar, const char[] oldValue, const char[] newValue) 
{
	g_iCvarServerLimit = GetConVarInt(g_hCvarServerLimit);
}

public Action Command_Version(int client, int args) 
{
	Build_PrintToChat(client, "%s", BUILDMOD_VER);

	return Plugin_Handled;
}

public Action Command_SpawnCount(int client, int args) 
{
	if (!Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	ReconcilePropCounts();
	
	char szTemp[33], szArgs[128];
	for (int i = 0; i <= GetCmdArgs(); i++) 
	{
		GetCmdArg(i, szTemp, sizeof(szTemp));
		Format(szArgs, sizeof(szArgs), "%s %s", szArgs, szTemp);
	}
	Build_Logging(client, "sm_my", szArgs);
	ReconcilePropCounts();

	Build_PrintToChat(client, "Your Limit: %i/%i [Ragdoll: %i/%i] [Phys Props: %i/%i], Server Limit: %i/%i", g_iPropCurrent[client], g_iCvarClPropLimit, g_iDollCurrent[client], g_iCvarClDollLimit, g_iPhysCurrent[client], g_iCvarClPhysLimit, g_iServerCurrent, g_iCvarServerLimit);
	if (Build_IsAdmin(client)) 
	{
		for (int i = 0; i < MaxClients; i++) 
		{
			if (Build_IsClientValid(i, i) && client != i) 
			{
				Build_PrintToChat(client, "%N: %i/%i [Ragdoll: %i/%i]", i, g_iPropCurrent[i], g_iCvarClPropLimit, g_iDollCurrent[i], g_iCvarClDollLimit);
			}
		}
	}
	return Plugin_Handled;
}

bool IsPointInSpawnNoBuildZone(const float pos[3])
{
	int ent = -1;
	float orig[3], mins[3], maxs[3];

	// 1. Inside any func_respawnroom (+48 HU margin so props can't wedge in doorways)
	while ((ent = FindEntityByClassname(ent, "func_respawnroom")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
		if (pos[0] >= orig[0] + mins[0] - 48.0 && pos[0] <= orig[0] + maxs[0] + 48.0
			&& pos[1] >= orig[1] + mins[1] - 48.0 && pos[1] <= orig[1] + maxs[1] + 48.0
			&& pos[2] >= orig[2] + mins[2] - 32.0 && pos[2] <= orig[2] + maxs[2] + 48.0)
		{
			return true;
		}
	}

	// 2. Blocking any func_respawnroomvisualizer (spawn door barrier, +135 HU clearance!)
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_respawnroomvisualizer")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
		if (pos[0] >= orig[0] + mins[0] - 135.0 && pos[0] <= orig[0] + maxs[0] + 135.0
			&& pos[1] >= orig[1] + mins[1] - 135.0 && pos[1] <= orig[1] + maxs[1] + 135.0
			&& pos[2] >= orig[2] + mins[2] - 48.0  && pos[2] <= orig[2] + maxs[2] + 96.0)
		{
			return true;
		}
	}

	// 3. Within 135 HU of any player spawn point (covers maps without func_respawnroom)
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "info_player_teamspawn")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		if (GetVectorDistance(pos, orig, true) <= (135.0 * 135.0))
			return true;
	}

	return false;
}

public int Native_RegisterOwner(Handle hPlugin, int iNumParams) 
{
	int iEnt = GetNativeCell(1);
	int client = GetNativeCell(2);
	bool bIsDoll = false;
	bool bIsPhys = false;
	if (iNumParams >= 3)
		bIsDoll = GetNativeCell(3);
	if(iNumParams >= 4)
		bIsPhys = GetNativeCell(4);
	if (client == -1) {
		if (iEnt >= 0 && iEnt < MAX_HOOK_ENTITIES)
		{
			g_iEntOwner[iEnt] = -1;
			g_bEntIsPhys[iEnt] = false;
			g_bEntIsDoll[iEnt] = false;
		}
		return true;
	}
	if (iEnt >= 0 && iEnt < MAX_HOOK_ENTITIES && IsValidEntity(iEnt) && Build_IsClientValid(client, client)) 
	{
		if (!Build_IsAdmin(client))
		{
			float entPos[3];
			GetEntPropVector(iEnt, Prop_Data, "m_vecAbsOrigin", entPos);
			if (IsPointInSpawnNoBuildZone(entPos))
			{
				ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
				Build_PrintToChat(client, "You cannot spawn props inside spawn rooms or blocking spawn doors!");
				return false;
			}
		}
		if (!bIsDoll)
		{
			char cls[64];
			GetEntityClassname(iEnt, cls, sizeof(cls));
			if (StrContains(cls, "prop_physics", false) == 0)
			{
				bIsPhys = true;
			}
		}

		if (g_iServerCurrent < g_iCvarServerLimit)
		{
			if (bIsDoll) 
			{
				if (g_iDollCurrent[client] < g_iCvarClDollLimit) 
				{
					g_iDollCurrent[client] += 1;
					g_iPropCurrent[client] += 1;
				} 
				else 
				{
					ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
					Build_PrintToChat(client, "%t", "ragdolllimitreached");
					return false;
				}
			}
			else if(bIsPhys)
			{
				if(g_iPhysCurrent[client] < g_iCvarClPhysLimit)
					g_iPhysCurrent[client] += 1;
				else
				{
					ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
					return false;
				}
			}
			else 
			{
				if ((CheckCommandAccess(client, "sm_tf2sb_donor", ADMFLAG_RESERVATION) && g_iPropCurrent[client] < g_iCvarClDonatorLimit) || g_iPropCurrent[client] < g_iCvarClPropLimit)
				{
					g_iPropCurrent[client] += 1;
				}
				else 
				{
					ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
					Build_PrintToChat(client, "%t", "proplimitreached");
					return false;
				}
			}
			g_iEntOwner[iEnt] = client;
			g_bEntIsDoll[iEnt] = bIsDoll;
			g_bEntIsPhys[iEnt] = (!bIsDoll && bIsPhys);
			g_iServerCurrent += 1;
			if (LibraryExists("dimensions"))
				Dim_TagEntityToClient(iEnt, client);
			return true;
		} 
		else 
		{
			ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
			Build_PrintToChat(client, "%t", "globallimitreached");
			return false;
		}
	}
	
	if (!IsValidEntity(iEnt))
		ThrowNativeError(SP_ERROR_NATIVE, "Entity id %i is invalid.", iEnt);
	
	if (!Build_IsClientValid(client, client))
		ThrowNativeError(SP_ERROR_NATIVE, "client id %i is not in game.", client);
	
	return false;
}

public int Native_ReturnOwner(Handle hPlugin, int iNumParams) 
{
	int iEnt = GetNativeCell(1);
	if (iEnt >= 0 && iEnt < MAX_HOOK_ENTITIES && IsValidEntity(iEnt))
		return g_iEntOwner[iEnt];
	else 
	{
		return -1;
	}
}

public int Native_SetLimit(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return 0;
	int Amount = GetNativeCell(2);
	bool bIsDoll = false;
	bool bIsPhys = false;
	
	if (iNumParams >= 3)
		bIsDoll = view_as<bool>(GetNativeCell(3));
	if(iNumParams >= 4)
		bIsPhys = view_as<bool>(GetNativeCell(4));
	
	if (Amount == 0) 
	{
		if (bIsDoll) 
		{
			g_iServerCurrent -= g_iDollCurrent[client];
			g_iPropCurrent[client] -= g_iDollCurrent[client];
			g_iDollCurrent[client] = 0;
		}
		else if (bIsPhys)
		{
			g_iServerCurrent -= g_iPhysCurrent[client];
			g_iPhysCurrent[client] = 0;
		}
		else 
		{
			g_iServerCurrent -= g_iPropCurrent[client];
			g_iPropCurrent[client] = 0;
		}
	} 
	else 
	{
		if (bIsDoll) 
		{
			g_iDollCurrent[client] += Amount;
			g_iPropCurrent[client] += Amount;
		}
		else if (bIsPhys)
		{
			g_iPhysCurrent[client] += Amount;
		}
		else
		{
			g_iPropCurrent[client] += Amount;
		}	
		g_iServerCurrent += Amount;
	}
	if (g_iDollCurrent[client] < 0)
		g_iDollCurrent[client] = 0;
	if (g_iPropCurrent[client] < 0)
		g_iPropCurrent[client] = 0;
	if (g_iPhysCurrent[client] < 0)
		g_iPhysCurrent[client] = 0;
	if (g_iServerCurrent < 0)
		g_iServerCurrent = 0;

	return 0;
}

public int Native_AllowToUse(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client > 0 && client <= MaxClients && IsClientConnected(client)) 
	{
		switch (g_iCvarEnabled) 
		{
			case 0: 
			{
				if (IsClientInGame(client))
				{
					ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
					Build_PrintToChat(client, "TF2SB is not available or disabled!");
				}
				return false;
			}
			case 1: 
			{
				if (!Build_IsAdmin(client)) 
				{
					if (IsClientInGame(client))
					{
						Build_PrintToChat(client, "TF2SB is not available or disabled.");
						ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
					}
					return false;
				} 
				else
					return true;
			}
			default:return true;
		}
	}
	
	return false;
}

public int Native_AllowFly(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client > 0 && client <= MaxClients && IsClientConnected(client)) 
	{
		if (!Build_AllowToUse(client))
		{
			return false;
		}
		if (!g_iCvarFly) {
			if (IsClientInGame(client))
			{
				Build_PrintToChat(client, "Noclip is not available or disabled.");
				ClientCommand(client, "playgamesound \"%s\"", "replay/replaydialog_warn.wav");
			}
			return false;
		} else
			return true;
	}
	
	return false;
}

public int Native_IsAdmin(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client > 0 && client <= MaxClients && IsClientConnected(client)) 
	{
		return CheckCommandAccess(client, "sm_sbox_admin", ADMFLAG_ROOT, true);
	} 
	return false;
}

public int Native_ClientAimEntity(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	bool bShowMsg = GetNativeCell(2);
	bool bIncclient = false;
	float vOrigin[3], vAngles[3];
	GetClientEyePosition(client, vOrigin);
	GetClientEyeAngles(client, vAngles);
	
	if (iNumParams >= 3)
		bIncclient = GetNativeCell(3);
	
	Handle trace = TR_TraceRayFilterEx(vOrigin, vAngles, MASK_SOLID, RayType_Infinite, TraceEntityFilter, client);
	
	if (TR_DidHit(trace)) 
	{
		int iEntity = TR_GetEntityIndex(trace);
		
		if (iEntity > 0 && IsValidEntity(iEntity)) 
		{
			if (!bIncclient) 
			{
				if (!(GetEntityFlags(iEntity) & (FL_CLIENT | FL_FAKECLIENT))) 
				{
					CloseHandle(trace);
					return iEntity;
				}
			} 
			else 
			{
				CloseHandle(trace);
				return iEntity;
			}
		}
	}
	
	if (bShowMsg) 
	{
		Build_PrintToChat(client, "%t", "invalidtarget");
	}
	CloseHandle(trace);
	return -1;
}

public bool TraceEntityFilter(int entity, int mask, any data) 
{
	if (data == entity)
		return false;
	if (data > 0 && data <= MaxClients && entity > 0 && !Dim_IsSameDimension(data, entity))
		return false;
	return true;
}

public int Native_IsOwner(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	int iEnt = GetNativeCell(2);
	bool bIngoreCvar = false;
	
	if (iNumParams >= 3)
		bIngoreCvar = GetNativeCell(3);
	
	if (Build_ReturnEntityOwner(iEnt) != client) 
	{
		if (!Build_IsAdmin(client)) 
		{
			if (GetEntityFlags(iEnt) & (FL_CLIENT | FL_FAKECLIENT)) 
			{
				Build_PrintToChat(client, "%t", "cantuseplayers");
				return false;
			}
			if (Build_ReturnEntityOwner(iEnt) == -1) 
			{
				if (!bIngoreCvar) 
				{
					if (!g_iCvarNonOwner) 
						return false;
					else
						return true;
				} 
				else
					return true;
			} 
			else 
				return false;
		} 
		else
			return true;
	} 
	else
		return true;
}

public int Native_LogCmds(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	char szCmd[33], szArgs[128];
	GetNativeString(2, szCmd, sizeof(szCmd));
	GetNativeString(3, szArgs, sizeof(szArgs));
	
	static char szLogPath[64];
	char szTime[16], szName[33], szAuthid[33];
	
	FormatTime(szTime, sizeof(szTime), "%Y-%m-%d");
	GetClientName(client, szName, sizeof(szName));
	GetClientAuthId(client, AuthId_Steam2, szAuthid, sizeof(szAuthid));
	
	BuildPath(Path_SM, szLogPath, 64, "logs/%s-TF2SB.log", szTime);
	
	if (StrEqual(szArgs, "")) 
	{
		LogToFile(szLogPath, "\"%s\" (%s) Cmd: %s", szName, szAuthid, szCmd);
		LogToGame("\"%s\" (%s) Cmd: %s", szName, szAuthid, szCmd);
	} 
	else 
	{
		LogToFile(szLogPath, "\"%s\" (%s) Cmd: %s, Args:%s", szName, szAuthid, szCmd, szArgs);
		LogToGame("\"%s\" (%s) Cmd: %s, Args:%s", szName, szAuthid, szCmd, szArgs);
	}
	return 0;
}

public int Native_PrintToChat(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		SetGlobalTransTarget(client);
		char szMsg[192];
		int written;
		FormatNativeString(0, 2, 3, sizeof(szMsg), written, szMsg);
		PrintToChat(client, "%s %s", MSGTAG, szMsg);
	}
	return 0;
}

public int Native_PrintToAll(Handle hPlugin, int iNumParams) 
{
	char szMsg[192];
	int written;
	FormatNativeString(0, 1, 2, sizeof(szMsg), written, szMsg);
	PrintToChatAll("%s%s", MSGTAG, szMsg);
	return 0;
}

public int Native_AddBlacklist(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientConnected(client))
		return false;

	char szAuthid[33], szName[33], WriteToArray[128], szData[128];
	if (!GetClientAuthId(client, AuthId_Steam2, szAuthid, sizeof(szAuthid)) || szAuthid[0] == '\0')
		return false;
	GetClientName(client, szName, sizeof(szName));
	
	for (int i = 0; i < GetArraySize(g_hBlackListArray); i++) 
	{
		GetArrayString(g_hBlackListArray, i, szData, sizeof(szData));
		if (StrContains(szData, szAuthid) != -1)
			return true;
	}
	
	Format(WriteToArray, sizeof(WriteToArray), "\"%s\"\t\t// %s\n", szAuthid, szName);
	PushArrayString(g_hBlackListArray, WriteToArray);
	return true;
}

public int Native_RemoveBlacklist(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientConnected(client))
		return false;

	char szAuthid[33], szData[128];
	if (!GetClientAuthId(client, AuthId_Steam2, szAuthid, sizeof(szAuthid)) || szAuthid[0] == '\0')
		return false;
	
	for (int i = 0; i < GetArraySize(g_hBlackListArray); i++) 
	{
		GetArrayString(g_hBlackListArray, i, szData, sizeof(szData));
		if (StrContains(szData, szAuthid) != -1) 
		{
			RemoveFromArray(g_hBlackListArray, i);
			return true;
		}
	}
	return false;
}

public int Native_IsBlacklisted(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client))
		return false;

	char szAuthid[33], szData[128];
	if (!GetClientAuthId(client, AuthId_Steam2, szAuthid, sizeof(szAuthid)) || szAuthid[0] == '\0')
		return false;

	bool BLed = false;
	for (int i = 0; i < GetArraySize(g_hBlackListArray); i++) 
	{
		GetArrayString(g_hBlackListArray, i, szData, sizeof(szData));
		if (szData[0] != '\0' && StrContains(szData, szAuthid) != -1) 
		{
			BLed = true;
			break;
		}
	}
	
	if (BLed) 
	{
		if (IsClientInGame(client))
			Build_PrintToChat(client, "%t", "blacklisted");
		return true;
	}
	return false;
}

public int Native_IsClientValid(Handle hPlugin, int iNumParams) 
{
	int client = GetNativeCell(1);
	int iTarget = GetNativeCell(2);
	
	if(client <= 0) return false; 
	if(client > MaxClients) return false; 
	if(!IsClientConnected(client)) return false;
	if(!IsClientInGame(client)) return false;
	
	if(iTarget <= 0) return false; 
	if(iTarget > MaxClients) return false; 
	if(!IsClientConnected(iTarget)) return false;
	if(!IsClientInGame(iTarget)) return false;
	
	bool IsAlive, ReplyTarget;
	if (iNumParams >= 3)
		IsAlive = GetNativeCell(3);
	if (iNumParams >= 4)
		ReplyTarget = GetNativeCell(4);

	if (IsAlive) 
	{
		if (!IsPlayerAlive(iTarget)) 
		{
			if (ReplyTarget) 
			{
				Build_PrintToChat(client, "%t", "deadtarget");
			} 
			else 
			{
				Build_PrintToChat(client, "%t", "alivetouse");
			}
			return false;
		}
	}
	return true;
}

public int Native_ResetPhysProps(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return 0;
	g_iPhysCurrent[client] = 0;
	return 0;
}

public int Native_DelPhysProp(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return 0;
	if (g_iPhysCurrent[client] > 0)
		g_iPhysCurrent[client] -= 1;
	return 0;
}

public int Native_GetCurrentProps(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return 0;
	return g_iPropCurrent[client];
}

public int Native_GetCurrentPhysProps(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return 0;
	return g_iPhysCurrent[client];
}

public int Native_AddToPropCount(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return 0;
	bool isPhys = GetNativeCell(2);

	if (isPhys)
	{
		g_iPhysCurrent[client] += 1;
		return g_iPhysCurrent[client];
	}
	else
	{
		g_iPropCurrent[client] += 1;
		return g_iPropCurrent[client];
	}
}

public int Native_RemoveFromPropCount(Handle hPlugin, int iNumParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients) return -1;
	bool isPhys = GetNativeCell(2);

	if (isPhys && g_iPhysCurrent[client] > 0)
	{
		g_iPhysCurrent[client] -= 1;
		return g_iPhysCurrent[client];
	}
	else if (g_iPropCurrent[client] > 0)
	{
		g_iPropCurrent[client] -= 1;
		return g_iPropCurrent[client];
	}

	return -1;
}

void ReadBlackList() 
{
	char szFile[128];
	BuildPath(Path_SM, szFile, sizeof(szFile), "configs/buildmod/blacklist.ini");
	
	Handle hFile = OpenFile(szFile, "r");
	if (hFile != INVALID_HANDLE)
	{
		while (!IsEndOfFile(hFile))
		{
			char szLine[128];
			if (!ReadFileLine(hFile, szLine, sizeof(szLine)))
				break;
			
			if (StrContains(szLine, "STEAM_") != -1)
				PushArrayString(g_hBlackListArray, szLine);
		}
		CloseHandle(hFile);
	}
}

stock void TagsCheck(const char[] tag)
{
	ConVar hTags = FindConVar("sv_tags");
	if (hTags == null) return;
	char tags[255];
	hTags.GetString(tags, sizeof(tags));
	
	if (StrContains(tags, tag, false) == -1)
	{
		char newTags[255];
		Format(newTags, sizeof(newTags), "%s,%s", tags, tag);
		hTags.SetString(newTags);
	}
}
