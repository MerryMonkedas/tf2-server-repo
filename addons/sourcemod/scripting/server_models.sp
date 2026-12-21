#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.1"
#define MODEL_PREFIX "\x04[Models]\x01"
#define EF_NODRAW (1 << 5)

enum ModelCategory
{
	ModelCat_Bosses = 0,
	ModelCat_Robots = 1,
	ModelCat_Giants = 2,
	ModelCat_Classes = 3
};

enum struct StockModelInfo
{
	ModelCategory category;
	char label[48];
	char path[PLATFORM_MAX_PATH];
}

static StockModelInfo g_Models[] =
{
	// Bosses & Halloween (stock TF2)
	{ ModelCat_Bosses, "Horseless Headless Horsemann", "models/bots/headless_hatman.mdl" },
	{ ModelCat_Bosses, "Merasmus",                     "models/bots/merasmus/merasmus.mdl" },
	{ ModelCat_Bosses, "Monoculus",                    "models/props_halloween/eyeball_boss.mdl" },
	{ ModelCat_Bosses, "Skeleton",                     "models/bots/skeleton_sniper/skeleton_sniper.mdl" },
	{ ModelCat_Bosses, "Skeleton King",                "models/bots/skeleton_sniper_boss/skeleton_sniper_boss.mdl" },

	// MvM Robots (stock TF2)
	{ ModelCat_Robots, "Scout Bot",                    "models/bots/scout/bot_scout.mdl" },
	{ ModelCat_Robots, "Soldier Bot",                  "models/bots/soldier/bot_soldier.mdl" },
	{ ModelCat_Robots, "Pyro Bot",                     "models/bots/pyro/bot_pyro.mdl" },
	{ ModelCat_Robots, "Demoman Bot",                  "models/bots/demo/bot_demo.mdl" },
	{ ModelCat_Robots, "Heavy Bot",                    "models/bots/heavy/bot_heavy.mdl" },
	{ ModelCat_Robots, "Engineer Bot",                 "models/bots/engineer/bot_engineer.mdl" },
	{ ModelCat_Robots, "Medic Bot",                    "models/bots/medic/bot_medic.mdl" },
	{ ModelCat_Robots, "Sniper Bot",                   "models/bots/sniper/bot_sniper.mdl" },
	{ ModelCat_Robots, "Spy Bot",                      "models/bots/spy/bot_spy.mdl" },
	{ ModelCat_Robots, "Sentry Buster",                "models/bots/demo/bot_sentry_buster.mdl" },

	// MvM Giant Bots (stock TF2)
	{ ModelCat_Giants, "Giant Scout Bot",              "models/bots/scout_boss/bot_scout_boss.mdl" },
	{ ModelCat_Giants, "Giant Soldier Bot",            "models/bots/soldier_boss/bot_soldier_boss.mdl" },
	{ ModelCat_Giants, "Giant Pyro Bot",               "models/bots/pyro_boss/bot_pyro_boss.mdl" },
	{ ModelCat_Giants, "Giant Demo Bot",               "models/bots/demo_boss/bot_demo_boss.mdl" },
	{ ModelCat_Giants, "Giant Heavy Bot",              "models/bots/heavy_boss/bot_heavy_boss.mdl" },

	// TF2 Mercs (stock TF2)
	{ ModelCat_Classes, "Scout",                       "models/player/scout.mdl" },
	{ ModelCat_Classes, "Soldier",                     "models/player/soldier.mdl" },
	{ ModelCat_Classes, "Pyro",                        "models/player/pyro.mdl" },
	{ ModelCat_Classes, "Demoman",                     "models/player/demo.mdl" },
	{ ModelCat_Classes, "Heavy",                       "models/player/heavy.mdl" },
	{ ModelCat_Classes, "Engineer",                    "models/player/engineer.mdl" },
	{ ModelCat_Classes, "Medic",                       "models/player/medic.mdl" },
	{ ModelCat_Classes, "Sniper",                      "models/player/sniper.mdl" },
	{ ModelCat_Classes, "Spy",                         "models/player/spy.mdl" }
};

Cookie g_hCookieModel;
char g_sClientModel[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
bool g_bHasServerCore = false;

public Plugin myinfo =
{
	name = "TF2 Server Stock Models",
	author = "Monkedas",
	description = "Zero-FastDL stock TF2 model manager with ServerCore mode gating",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	RegPluginLibrary("server_models");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_servermodels_version", PLUGIN_VERSION, "TF2 Server Stock Models version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	g_hCookieModel = RegClientCookie("sm_servermodels_model", "Selected stock TF2 player model", CookieAccess_Protected);

	RegConsoleCmd("sm_model", Command_Models, "Open the stock TF2 player model menu");
	RegConsoleCmd("sm_models", Command_Models, "Open the stock TF2 player model menu");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);

	g_bHasServerCore = LibraryExists("server_core");

	for (int i = 1; i <= MaxClients; i++)
	{
		g_sClientModel[i][0] = '\0';
		if (IsClientInGame(i) && AreClientCookiesCached(i))
		{
			LoadClientModelCookie(i);
		}
	}
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "server_core", false))
		g_bHasServerCore = true;
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "server_core", false))
		g_bHasServerCore = false;
}

public void OnMapStart()
{
	for (int i = 0; i < sizeof(g_Models); i++)
	{
		if (FileExists(g_Models[i].path, true))
		{
			PrecacheModel(g_Models[i].path, true);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_sClientModel[client][0] = '\0';
	if (AreClientCookiesCached(client))
	{
		LoadClientModelCookie(client);
	}
}

public void OnClientCookiesCached(int client)
{
	if (IsClientInGame(client))
	{
		LoadClientModelCookie(client);
	}
}

public void OnClientDisconnect(int client)
{
	g_sClientModel[client][0] = '\0';
}

bool IsModeAllowedForModels()
{
	char mode[64];
	mode[0] = '\0';

	#if defined _server_core_included
	if (g_bHasServerCore && GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		Core_GetActiveMode(mode, sizeof(mode));
	}
	#endif

	if (mode[0] == '\0')
		return true;

	return !(StrEqual(mode, "deathrun", false)
		|| StrEqual(mode, "prophunt", false)
		|| StrEqual(mode, "dodgeball", false)
		|| StrEqual(mode, "jailbreak", false)
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "boss", false));
}

bool CanUseModels(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;

	if (!IsModeAllowedForModels())
	{
		PrintToChat(client, "%s Player models are disabled in this gamemode.", MODEL_PREFIX);
		return false;
	}

	if (CheckCommandAccess(client, "sm_model", 0))
	{
		ConVar cvSbox = FindConVar("sbox_enable");
		if (cvSbox != null && cvSbox.IntValue == 2)
			return true;

		if (CheckCommandAccess(client, "sm_sbox_admin", ADMFLAG_GENERIC))
			return true;

		#if defined _server_core_included
		if (g_bHasServerCore && GetFeatureStatus(FeatureType_Native, "Core_IsLowPopActive") == FeatureStatus_Available && Core_IsLowPopActive())
			return true;
		#endif
	}

	// Allow in trade/x10/default modes as well when not restricted
	return true;
}

bool IsValidStockModel(const char[] path)
{
	for (int i = 0; i < sizeof(g_Models); i++)
	{
		if (StrEqual(g_Models[i].path, path, false))
			return true;
	}
	return false;
}

void LoadClientModelCookie(int client)
{
	if (IsFakeClient(client))
		return;

	char buf[PLATFORM_MAX_PATH];
	GetClientCookie(client, g_hCookieModel, buf, sizeof(buf));
	if (buf[0] != '\0' && IsValidStockModel(buf))
	{
		strcopy(g_sClientModel[client], sizeof(g_sClientModel[]), buf);
		if (IsPlayerAlive(client) && IsModeAllowedForModels())
		{
			ApplyClientModel(client, g_sClientModel[client]);
		}
	}
}

bool ModelNeedsCosmeticsHidden(const char[] modelPath)
{
	return (
		StrContains(modelPath, "merasmus", false) != -1 ||
		StrContains(modelPath, "headless_hatman", false) != -1 ||
		StrContains(modelPath, "eyeball_boss", false) != -1 ||
		StrContains(modelPath, "skeleton_sniper", false) != -1 ||
		StrContains(modelPath, "sentry_buster", false) != -1
	);
}

bool IsWearableWeaponDefIndex(int defIndex)
{
	switch (defIndex)
	{
		case 133, 444, 405, 608, 231, 642:
			return true;
	}
	return false;
}

void SetClientCosmeticsHidden(int client, bool hide)
{
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "tf_wearable")) != -1)
	{
		if (GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") != client)
			continue;

		int defIndex = GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex");
		if (IsWearableWeaponDefIndex(defIndex))
			continue;

		int fx = GetEntProp(ent, Prop_Send, "m_fEffects");
		if (hide)
			SetEntProp(ent, Prop_Send, "m_fEffects", fx | EF_NODRAW);
		else
			SetEntProp(ent, Prop_Send, "m_fEffects", fx & ~EF_NODRAW);
	}
}

void ApplyClientModel(int client, const char[] modelPath)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (modelPath[0] == '\0')
	{
		SetVariantString("");
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 0);
		SetClientCosmeticsHidden(client, false);
	}
	else if (FileExists(modelPath, true))
	{
		PrecacheModel(modelPath, true);
		SetVariantString(modelPath);
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 1);
		SetClientCosmeticsHidden(client, ModelNeedsCosmeticsHidden(modelPath));
	}
}

public void Event_PostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_sClientModel[client][0] != '\0' && IsModeAllowedForModels() && ModelNeedsCosmeticsHidden(g_sClientModel[client]))
	{
		RequestFrame(Frame_RehideBossCosmetics, GetClientUserId(client));
	}
}

public void Frame_RehideBossCosmetics(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (g_sClientModel[client][0] != '\0' && ModelNeedsCosmeticsHidden(g_sClientModel[client]))
	{
		SetClientCosmeticsHidden(client, true);
	}
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_sClientModel[client][0] != '\0' && IsModeAllowedForModels())
	{
		ApplyClientModel(client, g_sClientModel[client]);
	}
}

#if defined _server_core_included
public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!IsModeAllowedForModels())
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && g_sClientModel[i][0] != '\0')
			{
				ApplyClientModel(i, "");
			}
		}
	}
}
#endif

public Action Command_Models(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!CanUseModels(client))
		return Plugin_Handled;

	DisplayModelCategoryMenu(client);
	return Plugin_Handled;
}

void DisplayModelCategoryMenu(int client)
{
	Menu menu = new Menu(MenuHandler_ModelCategory);
	menu.SetTitle("Stock TF2 Models (Zero FastDL)");
	menu.AddItem("reset", "Reset to Default Class Model");
	menu.AddItem("0", "Bosses & Halloween");
	menu.AddItem("1", "MvM Robots");
	menu.AddItem("2", "MvM Giant Bots");
	menu.AddItem("3", "TF2 Mercenary Classes");
	menu.Display(client, 30);
}

public int MenuHandler_ModelCategory(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		if (!CanUseModels(param1))
			return 0;

		char info[16];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "reset"))
		{
			g_sClientModel[param1][0] = '\0';
			if (AreClientCookiesCached(param1))
				SetClientCookie(param1, g_hCookieModel, "");
			ApplyClientModel(param1, "");
			PrintToChat(param1, "%s Reset to your default class model.", MODEL_PREFIX);
			DisplayModelCategoryMenu(param1);
		}
		else
		{
			DisplayModelListMenu(param1, view_as<ModelCategory>(StringToInt(info)));
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayModelListMenu(int client, ModelCategory cat)
{
	Menu menu = new Menu(MenuHandler_ModelList);
	menu.ExitBackButton = true;

	switch (cat)
	{
		case ModelCat_Bosses:  menu.SetTitle("Models — Bosses & Halloween");
		case ModelCat_Robots:  menu.SetTitle("Models — MvM Robots");
		case ModelCat_Giants:  menu.SetTitle("Models — MvM Giant Bots");
		case ModelCat_Classes: menu.SetTitle("Models — TF2 Classes");
	}

	for (int i = 0; i < sizeof(g_Models); i++)
	{
		if (g_Models[i].category == cat && FileExists(g_Models[i].path, true))
		{
			menu.AddItem(g_Models[i].path, g_Models[i].label);
		}
	}

	menu.Display(client, 30);
}

public int MenuHandler_ModelList(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		if (!CanUseModels(param1))
			return 0;

		char path[PLATFORM_MAX_PATH], display[64];
		menu.GetItem(param2, path, sizeof(path), _, display, sizeof(display));

		if (!IsValidStockModel(path))
			return 0;

		strcopy(g_sClientModel[param1], sizeof(g_sClientModel[]), path);
		if (AreClientCookiesCached(param1))
			SetClientCookie(param1, g_hCookieModel, path);

		ApplyClientModel(param1, path);
		PrintToChat(param1, "%s Model set to \x03%s\x01.", MODEL_PREFIX, display);
		DisplayModelCategoryMenu(param1);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayModelCategoryMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}
