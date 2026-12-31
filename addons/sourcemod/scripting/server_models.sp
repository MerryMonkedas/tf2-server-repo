#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#tryinclude <server_core>
#tryinclude <tf_econ_data>
#tryinclude <tf2attributes>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "2.0.0"
#define MODEL_PREFIX "\x04[Models]\x01"
#define EF_NODRAW (1 << 5)

enum ModelCategory
{
	ModelCat_Bosses = 0,
	ModelCat_Robots = 1,
	ModelCat_Giants = 2,
	ModelCat_Classes = 3,
	ModelCat_Props = 4
};

enum struct StockModelInfo
{
	ModelCategory category;
	char label[48];
	char path[PLATFORM_MAX_PATH];
	float scale;
	bool useClassAnims;
	bool hideCosmetics;
	bool hideWeapons;
}

static StockModelInfo g_Models[] =
{
	// Bosses & Halloween (stock TF2) — Skeletons keep hats & weapons; HHH/Merasmus hide cosmetics; Monoculus hides cosmetics & weapons
	{ ModelCat_Bosses,  "Horseless Headless Horsemann", "models/bots/headless_hatman.mdl",                      1.0,  true,  true,  false },
	{ ModelCat_Bosses,  "Merasmus",                     "models/bots/merasmus/merasmus.mdl",                    1.0,  true,  true,  false },
	{ ModelCat_Bosses,  "Monoculus",                    "models/props_halloween/eyeball_boss.mdl",              1.0,  false, true,  true  },
	{ ModelCat_Bosses,  "Skeleton",                     "models/bots/skeleton_sniper/skeleton_sniper.mdl",      1.0,  true,  false, false },
	{ ModelCat_Bosses,  "Skeleton King",                "models/bots/skeleton_sniper_boss/skeleton_sniper_boss.mdl", 1.55, true, false, false },

	// MvM Robots (stock TF2) — keep hats & weapons visible!
	{ ModelCat_Robots,  "Scout Bot",                    "models/bots/scout/bot_scout.mdl",                      1.0,  true,  false, false },
	{ ModelCat_Robots,  "Soldier Bot",                  "models/bots/soldier/bot_soldier.mdl",                  1.0,  true,  false, false },
	{ ModelCat_Robots,  "Pyro Bot",                     "models/bots/pyro/bot_pyro.mdl",                        1.0,  true,  false, false },
	{ ModelCat_Robots,  "Demoman Bot",                  "models/bots/demo/bot_demo.mdl",                        1.0,  true,  false, false },
	{ ModelCat_Robots,  "Heavy Bot",                    "models/bots/heavy/bot_heavy.mdl",                      1.0,  true,  false, false },
	{ ModelCat_Robots,  "Engineer Bot",                 "models/bots/engineer/bot_engineer.mdl",                1.0,  true,  false, false },
	{ ModelCat_Robots,  "Medic Bot",                    "models/bots/medic/bot_medic.mdl",                      1.0,  true,  false, false },
	{ ModelCat_Robots,  "Sniper Bot",                   "models/bots/sniper/bot_sniper.mdl",                    1.0,  true,  false, false },
	{ ModelCat_Robots,  "Spy Bot",                      "models/bots/spy/bot_spy.mdl",                          1.0,  true,  false, false },
	{ ModelCat_Robots,  "Sentry Buster",                "models/bots/demo/bot_sentry_buster.mdl",               1.35, true,  true,  false },

	// MvM Giant Bots (stock TF2) — true 1.75x Giant scale + giant footsteps/voice + hats & weapons visible!
	{ ModelCat_Giants,  "Giant Scout Bot",              "models/bots/scout_boss/bot_scout_boss.mdl",            1.75, true,  false, false },
	{ ModelCat_Giants,  "Giant Soldier Bot",            "models/bots/soldier_boss/bot_soldier_boss.mdl",        1.75, true,  false, false },
	{ ModelCat_Giants,  "Giant Pyro Bot",               "models/bots/pyro_boss/bot_pyro_boss.mdl",              1.75, true,  false, false },
	{ ModelCat_Giants,  "Giant Demo Bot",               "models/bots/demo_boss/bot_demo_boss.mdl",              1.75, true,  false, false },
	{ ModelCat_Giants,  "Giant Heavy Bot",              "models/bots/heavy_boss/bot_heavy_boss.mdl",            1.75, true,  false, false },

	// TF2 Mercs (stock TF2)
	{ ModelCat_Classes, "Scout",                        "models/player/scout.mdl",                              1.0,  true,  false, false },
	{ ModelCat_Classes, "Soldier",                      "models/player/soldier.mdl",                            1.0,  true,  false, false },
	{ ModelCat_Classes, "Pyro",                         "models/player/pyro.mdl",                               1.0,  true,  false, false },
	{ ModelCat_Classes, "Demoman",                      "models/player/demo.mdl",                               1.0,  true,  false, false },
	{ ModelCat_Classes, "Heavy",                        "models/player/heavy.mdl",                              1.0,  true,  false, false },
	{ ModelCat_Classes, "Engineer",                     "models/player/engineer.mdl",                           1.0,  true,  false, false },
	{ ModelCat_Classes, "Medic",                        "models/player/medic.mdl",                              1.0,  true,  false, false },
	{ ModelCat_Classes, "Sniper",                       "models/player/sniper.mdl",                             1.0,  true,  false, false },
	{ ModelCat_Classes, "Spy",                          "models/player/spy.mdl",                                1.0,  true,  false, false },

	// Props & Oddities (100% stock TF2, 0 FastDL!)
	{ ModelCat_Props,   "Level 3 Sentry Gun",           "models/buildables/sentry3.mdl",                        1.0,  false, true,  true  },
	{ ModelCat_Props,   "Level 3 Dispenser",            "models/buildables/dispenser_lvl3.mdl",                 1.0,  false, true,  true  },
	{ ModelCat_Props,   "Payload Bomb Cart",            "models/props_trainyard/bomb_cart.mdl",                 0.85, false, true,  true  },
	{ ModelCat_Props,   "Mini MvM Tank",                "models/bots/boss_bot/boss_tank.mdl",                   0.35, false, true,  true  },
	{ ModelCat_Props,   "2Fort Wooden Cow",             "models/props_2fort/cow001_reference.mdl",              0.80, false, true,  true  },
	{ ModelCat_Props,   "2Fort Frog",                   "models/props_2fort/frog.mdl",                          2.20, false, true,  true  },
	{ ModelCat_Props,   "Halloween Ghost",              "models/props_halloween/ghost.mdl",                     1.0,  false, true,  true  },
	{ ModelCat_Props,   "Explosive Pumpkin",            "models/props_halloween/pumpkin_explode.mdl",           1.20, false, true,  true  },
	{ ModelCat_Props,   "Jack-o'-Lantern",              "models/props_halloween/jackolantern_01.mdl",           1.20, false, true,  true  },
	{ ModelCat_Props,   "Oil Drum",                     "models/props_2fort/oildrum.mdl",                       1.0,  false, true,  true  },
	{ ModelCat_Props,   "Hay Bale",                     "models/props_farm/haypile001.mdl",                     0.85, false, true,  true  },
	{ ModelCat_Props,   "Resupply Locker",              "models/props_gameplay/resupply_locker.mdl",            0.85, false, true,  true  },
	{ ModelCat_Props,   "Control Point",                "models/props_gameplay/cap_point_base.mdl",             0.65, false, true,  true  },
	{ ModelCat_Props,   "Australium Container",         "models/props_doomsday/australium_container.mdl",       1.40, false, true,  true  },
	{ ModelCat_Props,   "Large Medkit",                 "models/items/medkit_large.mdl",                        1.50, false, true,  true  },
	{ ModelCat_Props,   "Large Ammo Pack",              "models/items/ammopack_large.mdl",                      1.50, false, true,  true  },
	{ ModelCat_Props,   "Spytech Computer",             "models/props_spytech/terminal_node01.mdl",             0.90, false, true,  true  },
	{ ModelCat_Props,   "Manor Gargoyle",               "models/props_manor/gargoyle_01.mdl",                   1.10, false, true,  true  },
	{ ModelCat_Props,   "MvM Skull",                    "models/props_mvm/mvm_human_skull.mdl",                 2.40, false, true,  true  },
	{ ModelCat_Props,   "Bonus Duck",                   "models/player/items/all_class/all_class_duck.mdl",     2.50, false, true,  true  }
};

char g_sClientModel[MAXPLAYERS + 1][PLATFORM_MAX_PATH];
int g_iClientModelIdx[MAXPLAYERS + 1];
bool g_bClientScaledByModel[MAXPLAYERS + 1];
bool g_bHasServerCore = false;
bool g_bHasTF2Attrib = false;

public Plugin myinfo =
{
	name = "TF2 Server Player Models",
	author = "Monkedas",
	description = "Session-based TF2 player model manager with mode gating",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("TF2Attrib_SetByName");
	MarkNativeAsOptional("TF2Attrib_RemoveByName");
	MarkNativeAsOptional("TF2Attrib_ClearCache");
	RegPluginLibrary("server_models");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	CreateConVar("sm_servermodels_version", PLUGIN_VERSION, "TF2 Server Player Models version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_model", Command_Models, "Open the player model menu");
	RegConsoleCmd("sm_models", Command_Models, "Open the player model menu");
	RegAdminCmd("sm_forcemodel", Command_ForceModel, ADMFLAG_GENERIC, "Force a stock TF2 model on target(s): sm_forcemodel <target> <name|reset>");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);

	g_bHasServerCore = LibraryExists("server_core");
	g_bHasTF2Attrib = LibraryExists("tf2attributes");
	PrecacheGiantFootsteps();

	for (int i = 1; i <= MaxClients; i++)
	{
		g_sClientModel[i][0] = '\0';
		g_iClientModelIdx[i] = -1;
		g_bClientScaledByModel[i] = false;
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_WeaponSwitchPost, Hook_ModelWeaponSwitchPost);
	}
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "server_core", false))
		g_bHasServerCore = true;
	else if (StrEqual(name, "tf2attributes", false))
		g_bHasTF2Attrib = true;
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "server_core", false))
		g_bHasServerCore = false;
	else if (StrEqual(name, "tf2attributes", false))
		g_bHasTF2Attrib = false;
}

void PrecacheGiantFootsteps()
{
	static const char scriptSounds[][] = {
		"MVM.GiantCommonStep",
		"MVM.GiantHeavyStep",
		"MVM.GiantSoldierStep",
		"MVM.GiantDemomanStep",
		"MVM.GiantScoutStep",
		"MVM.GiantPyroStep",
		"MVM.SentryBusterStep"
	};
	for (int i = 0; i < sizeof(scriptSounds); i++)
		PrecacheScriptSound(scriptSounds[i]);

	char path[96];
	for (int n = 1; n <= 8; n++)
	{
		FormatEx(path, sizeof(path), "mvm/giant_common/giant_common_step_0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/giant_common/giant_common_step_0%d.wav", n);
		PrecacheSound(path, true);
	}
	for (int n = 1; n <= 4; n++)
	{
		FormatEx(path, sizeof(path), "^mvm/giant_heavy/giant_heavy_step0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/giant_soldier/giant_soldier_step0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/giant_demoman/giant_demoman_step_0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/giant_scout/giant_scout_step_0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/giant_pyro/giant_pyro_step_0%d.wav", n);
		PrecacheSound(path, true);
		FormatEx(path, sizeof(path), "^mvm/sentrybuster/mvm_sentrybuster_step_0%d.wav", n);
		PrecacheSound(path, true);
	}
}

public void OnMapStart()
{
	PrecacheGiantFootsteps();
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
	g_iClientModelIdx[client] = -1;
	g_bClientScaledByModel[client] = false;
	SDKHook(client, SDKHook_WeaponSwitchPost, Hook_ModelWeaponSwitchPost);
}

public void OnClientDisconnect(int client)
{
	g_sClientModel[client][0] = '\0';
	g_iClientModelIdx[client] = -1;
	g_bClientScaledByModel[client] = false;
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
		|| StrEqual(mode, "vsh", false)
		|| StrEqual(mode, "boss", false)
		|| StrEqual(mode, "microtf2", false)
		|| StrEqual(mode, "zi", false)
		|| StrEqual(mode, "smashbros", false)
		|| StrEqual(mode, "bowling", false)
		|| StrEqual(mode, "surf", false));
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

	return true;
}

int FindStockModelIndex(const char[] path)
{
	for (int i = 0; i < sizeof(g_Models); i++)
	{
		if (StrEqual(g_Models[i].path, path, false))
			return i;
	}
	return -1;
}

bool IsValidStockModel(const char[] path)
{
	return (FindStockModelIndex(path) != -1);
}

bool ModelNeedsCosmeticsHidden(const char[] modelPath)
{
	int idx = FindStockModelIndex(modelPath);
	if (idx != -1)
		return g_Models[idx].hideCosmetics;
	return false;
}

bool ModelNeedsWeaponsHidden(const char[] modelPath)
{
	int idx = FindStockModelIndex(modelPath);
	if (idx != -1)
		return g_Models[idx].hideWeapons;
	return false;
}

void SetClientWeaponsHidden(int client, bool hide)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	for (int slot = 0; slot <= 5; slot++)
	{
		int wep = GetPlayerWeaponSlot(client, slot);
		if (wep > MaxClients && IsValidEntity(wep))
		{
			int fx = GetEntProp(wep, Prop_Send, "m_fEffects");
			if (hide)
				SetEntProp(wep, Prop_Send, "m_fEffects", fx | EF_NODRAW);
			else
				SetEntProp(wep, Prop_Send, "m_fEffects", fx & ~EF_NODRAW);
		}
	}
}

public void Hook_ModelWeaponSwitchPost(int client, int weapon)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;
	if (g_iClientModelIdx[client] >= 0 && g_Models[g_iClientModelIdx[client]].hideWeapons)
	{
		SetClientWeaponsHidden(client, true);
	}
}

bool IsWearableWeaponDefIndex(int defIndex, int client)
{
	#if defined __tf_econ_data_included
	if (LibraryExists("tf_econ_data") && client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		int slot = TF2Econ_GetItemLoadoutSlot(defIndex, TF2_GetPlayerClass(client));
		if (slot >= 0 && slot <= 2)
			return true;
	}
	#endif

	switch (defIndex)
	{
		case 57, 133, 231, 405, 444, 608, 642, 1101:
			return true;
	}
	return false;
}

void SetClientCosmeticsHidden(int client, bool hide)
{
	static const char wearableClasses[][] = { "tf_wearable", "tf_powerup_bottle" };
	for (int c = 0; c < sizeof(wearableClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, wearableClasses[c])) != -1)
		{
			if (GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") != client)
				continue;

			int defIndex = GetEntProp(ent, Prop_Send, "m_iItemDefinitionIndex");
			if (IsWearableWeaponDefIndex(defIndex, client))
				continue;

			int fx = GetEntProp(ent, Prop_Send, "m_fEffects");
			if (hide)
				SetEntProp(ent, Prop_Send, "m_fEffects", fx | EF_NODRAW);
			else
				SetEntProp(ent, Prop_Send, "m_fEffects", fx & ~EF_NODRAW);
		}
	}
}

void ApplyModelAudioAttributes(int client, const char[] modelPath)
{
	#if defined _tf2attributes_included
	if (!g_bHasTF2Attrib || GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetByName") != FeatureStatus_Available)
		return;

	TF2Attrib_RemoveByName(client, "override footstep sound set");
	TF2Attrib_RemoveByName(client, "voice pitch scale");

	if (modelPath[0] != '\0')
	{
		if (StrContains(modelPath, "bot_heavy_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 2.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.78);
		}
		else if (StrContains(modelPath, "bot_soldier_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 3.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.78);
		}
		else if (StrContains(modelPath, "bot_demo_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 4.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.78);
		}
		else if (StrContains(modelPath, "bot_scout_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 5.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.82);
		}
		else if (StrContains(modelPath, "bot_pyro_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 6.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.78);
		}
		else if (StrContains(modelPath, "bot_sentry_buster", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 7.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.75);
		}
		else if (StrContains(modelPath, "headless_hatman", false) != -1
			|| StrContains(modelPath, "merasmus", false) != -1
			|| StrContains(modelPath, "skeleton_sniper_boss", false) != -1)
		{
			TF2Attrib_SetByName(client, "override footstep sound set", 2.0);
			TF2Attrib_SetByName(client, "voice pitch scale", 0.75);
		}
	}

	TF2Attrib_ClearCache(client);
	#else
	#pragma unused client, modelPath
	#endif
}

void EmitModelTransformFX(int client)
{
	int table = FindStringTable("ParticleEffectNames");
	if (table == INVALID_STRING_TABLE)
		return;

	char pName[32];
	strcopy(pName, sizeof(pName), (GetClientTeam(client) == 2) ? "teleported_red" : "teleported_blue");
	int idx = FindStringIndex(table, pName);
	if (idx == INVALID_STRING_INDEX)
		return;

	float pos[3];
	GetClientAbsOrigin(client, pos);

	TE_Start("TFParticleEffect");
	TE_WriteFloat("m_vecOrigin[0]", pos[0]);
	TE_WriteFloat("m_vecOrigin[1]", pos[1]);
	TE_WriteFloat("m_vecOrigin[2]", pos[2] + 32.0);
	TE_WriteNum("m_iParticleSystemIndex", idx);
	TE_WriteNum("m_bResetParticles", 0);
	TE_SendToAllInRange(pos, RangeType_Visibility);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && g_sClientModel[i][0] != '\0')
		{
			g_sClientModel[i][0] = '\0';
			ApplyClientModel(i, "");
		}
	}
}

void ApplyClientModel(int client, const char[] modelPath, bool showFX = false)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (modelPath[0] == '\0')
	{
		g_iClientModelIdx[client] = -1;
		SetVariantString("");
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 0);
		if (g_bClientScaledByModel[client])
		{
			g_bClientScaledByModel[client] = false;
			SetVariantString("1.0");
			AcceptEntityInput(client, "SetModelScale");
			SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);
		}
		SetClientCosmeticsHidden(client, false);
		SetClientWeaponsHidden(client, false);
		ApplyModelAudioAttributes(client, "");
	}
	else if (FileExists(modelPath, true))
	{
		int idx = FindStockModelIndex(modelPath);
		g_iClientModelIdx[client] = idx;

		PrecacheModel(modelPath, true);
		SetVariantString(modelPath);
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", (idx != -1 && g_Models[idx].useClassAnims) ? 1 : 0);

		float targetScale = (idx != -1) ? g_Models[idx].scale : 1.0;
		if (FloatAbs(targetScale - 1.0) > 0.01)
		{
			char scaleStr[16];
			FormatEx(scaleStr, sizeof(scaleStr), "%.2f", targetScale);
			SetVariantString(scaleStr);
			AcceptEntityInput(client, "SetModelScale");
			SetEntPropFloat(client, Prop_Send, "m_flModelScale", targetScale);
			g_bClientScaledByModel[client] = true;
		}
		else if (g_bClientScaledByModel[client])
		{
			SetVariantString("1.0");
			AcceptEntityInput(client, "SetModelScale");
			SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);
			g_bClientScaledByModel[client] = false;
		}

		SetClientCosmeticsHidden(client, ModelNeedsCosmeticsHidden(modelPath));
		SetClientWeaponsHidden(client, ModelNeedsWeaponsHidden(modelPath));
		ApplyModelAudioAttributes(client, modelPath);
	}

	if (showFX)
		EmitModelTransformFX(client);
}

public void Event_PostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_sClientModel[client][0] != '\0' && IsModeAllowedForModels())
	{
		RequestFrame(Frame_RehideBossCosmetics, GetClientUserId(client));
	}
}

public void Frame_RehideBossCosmetics(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (g_sClientModel[client][0] != '\0')
	{
		if (ModelNeedsCosmeticsHidden(g_sClientModel[client]))
			SetClientCosmeticsHidden(client, true);
		if (ModelNeedsWeaponsHidden(g_sClientModel[client]))
			SetClientWeaponsHidden(client, true);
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
	menu.SetTitle("Player Models");
	menu.AddItem("reset", "Reset to Default Class Model");
	menu.AddItem("0", "Bosses & Halloween");
	menu.AddItem("1", "MvM Robots");
	menu.AddItem("2", "MvM Giant Bots (1.75x Giant!)");
	menu.AddItem("3", "TF2 Mercenary Classes");
	menu.AddItem("4", "Props & Oddities (20 Stock Models)");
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
		case ModelCat_Props:   menu.SetTitle("Models — Props & Oddities");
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

		ApplyClientModel(param1, path, true);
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

public Action Command_ForceModel(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[Models] Usage: !forcemodel <target> <model name|reset>  (e.g. !forcemodel @all skeleton)");
		return Plugin_Handled;
	}

	char targetArg[64], query[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, query, sizeof(query));

	bool isReset = (StrEqual(query, "reset", false) || StrEqual(query, "off", false) || StrEqual(query, "default", false));
	int matchIdx = -1;
	if (!isReset)
	{
		for (int i = 0; i < sizeof(g_Models); i++)
		{
			if (StrContains(g_Models[i].label, query, false) != -1 && FileExists(g_Models[i].path, true))
			{
				matchIdx = i;
				break;
			}
		}
		if (matchIdx == -1)
		{
			ReplyToCommand(client, "[Models] No model matched '%s'. Try: merasmus, monoculus, horsemann, skeleton, sentry buster, giant heavy, scout bot, etc.", query);
			return Plugin_Handled;
		}
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_ALIVE, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t) || !IsPlayerAlive(t))
			continue;

		if (isReset)
		{
			g_sClientModel[t][0] = '\0';
			ApplyClientModel(t, "", true);
		}
		else
		{
			strcopy(g_sClientModel[t], sizeof(g_sClientModel[]), g_Models[matchIdx].path);
			ApplyClientModel(t, g_Models[matchIdx].path, true);
		}
	}

	if (tnIsMl)
		ShowActivity2(client, "[Models] ", "set model to %s on %t.", isReset ? "Default" : g_Models[matchIdx].label, targetName);
	else
		ShowActivity2(client, "[Models] ", "set model to %s on %s.", isReset ? "Default" : g_Models[matchIdx].label, targetName);
	return Plugin_Handled;
}
