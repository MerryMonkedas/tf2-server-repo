#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <tf2>
#include <tf2_stocks>
#include <tf2attributes>
#include <SteamWorks>
#undef REQUIRE_PLUGIN
#include <server_core>
#include <weapon_forge>
#define REQUIRE_PLUGIN

native void Cosmetics_OpenMainMenu(int client);
native void Cosmetics_ResetClassToStock(int client);

#define MAX_ANYWEP_SLOTS 5

bool g_bWeaponsModeBlocked = false;
bool g_bWeaponPrefsLoaded[MAXPLAYERS + 1];

#include "tf2itemplugin/tf2itemplugin_base.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_base.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_sqlite.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_data.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_menus.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_requests.sp"
#include "tf2itemplugin/tf2itemplugin_weapon_anywep.sp"

#pragma semicolon 1
#pragma newdecls required

#define PLUGIN_VERSION "4.0.3"
#define DEBUG          false

public Plugin myinfo =
{
    name        = "TF2 Item Plugins - Weapons Manager",
    author      = "Lucas 'punteroo' Maza",
    description = "Customize your weapons and manage your server inventory.",
    version     = PLUGIN_VERSION,
    url         = "https://github.com/punteroo/TF2-Item-Plugins"
};

/**
 * Load the "Regenerate" SDK call to refresh player inventories.
 *
 * @return Handle to the "Regenerate" SDK call.
 */
Handle TF2ItemPlugin_LoadRegenerateSDK()
{
    Handle hGameConf = LoadGameConfigFile("sm-tf2.games");
    
    StartPrepSDKCall(SDKCall_Player);
    PrepSDKCall_SetFromConf(hGameConf, SDKConf_Signature, "Regenerate");
    PrepSDKCall_AddParameter(SDKType_Bool, SDKPass_Plain);
    
    Handle call = EndPrepSDKCall();
    delete hGameConf;
    return call;
}

/**
 * Uses hooks to attach into the maps' `func_respawnroom` entities to determine if a player is within a spawn room.
 *
 * @return void
 */
void TF2ItemPlugin_AttachSpawnRoomHooks()
{
    int trigger = -1;
    while ((trigger = FindEntityByClassname(trigger, "func_respawnroom")) != -1)
    {
        SDKHook(trigger, SDKHook_StartTouch, OnStartTouchSpawnRoom);
        SDKHook(trigger, SDKHook_EndTouch, OnEndTouchSpawnRoom);
    }
}

public Action OnStartTouchSpawnRoom(int entity, int other)
{
    if (IsValidClient(other))
        g_bInSpawnRoom[other] = true;
    return Plugin_Continue;
}

public Action OnEndTouchSpawnRoom(int entity, int other)
{
    if (IsValidClient(other))
        g_bInSpawnRoom[other] = false;
    return Plugin_Continue;
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    CreateNative("Loadout_OpenMainMenu", Native_LoadoutOpenMainMenu);
    MarkNativeAsOptional("Cosmetics_OpenMainMenu");
    MarkNativeAsOptional("Cosmetics_ResetClassToStock");
    RegPluginLibrary("tf2item_weapons");
    return APLRes_Success;
}

public int Native_LoadoutOpenMainMenu(Handle plugin, int numParams)
{
    int client = GetNativeCell(1);
    if (IsValidClient(client))
        TF2ItemPlugin_Menus_LoadoutHub(client);
    return 0;
}

public void OnPluginStart()
{
    g_cvar_weapons_onlySpawn = CreateConVar("tf2items_weapons_spawnonly", "0", "If enabled, weapon changes are only allowed when the player is within a spawn room.", _, true, 0.0, true, 1.0);
    g_cvar_weapons_paintKitsUrl = CreateConVar("tf2items_weapons_paintkits_url", "https://raw.githubusercontent.com/punteroo/TF2-Item-Plugins/production/tf2_protos.json", "The URL to the JSON file containing the War Paints and their IDs. Must be a valid JSON array.");
    g_cvar_weapons_searchTimeout = CreateConVar("tf2items_weapons_search_timeout", "20.0", "The amount of time in seconds to wait for a search to complete before timing out.", _, true, 5.0, true, 60.0);
    g_cvar_weapons_databaseCooldown = CreateConVar("tf2items_weapons_database_cooldown", "3.0", "The amount of time in seconds to wait before a player can perform a database action. -1 disables the cooldown.", _, true, -1.0);

    hRegen = TF2ItemPlugin_LoadRegenerateSDK();
    clipOff = FindSendPropInfo("CTFWeaponBase", "m_iClip1");
    ammoOff = FindSendPropInfo("CTFPlayer", "m_iAmmo");

    RegConsoleCmd("sm_loadout", CMD_TF2ItemPlugin_LoadoutHub, "Open the unified Weapons & Cosmetics Loadout menu.");
    RegConsoleCmd("sm_lo", CMD_TF2ItemPlugin_LoadoutHub, "Open the unified Weapons & Cosmetics Loadout menu.");
    RegConsoleCmd("sm_items", CMD_TF2ItemPlugin_LoadoutHub, "Open the unified Weapons & Cosmetics Loadout menu.");

    RegConsoleCmd("sm_weapons", CMD_TF2ItemPlugin_WeaponManager, "Manage weapons on the server.");
    RegConsoleCmd("sm_weapon", CMD_TF2ItemPlugin_WeaponManager, "Manage weapons on the server.");
    RegConsoleCmd("sm_wep", CMD_TF2ItemPlugin_WeaponManager, "Manage weapons on the server.");
    RegConsoleCmd("sm_weps", CMD_TF2ItemPlugin_WeaponManager, "Manage weapons on the server.");

    Database.Connect(TF2ItemPlugin_SQL_ConnectToDatabase, "tf2itemplugins_db");

    AnyWep_OnPluginStart();

#if DEBUG
    RegAdminCmd("sm_weapons_debug", CMD_TF2ItemPlugin_DebugInventory, ADMFLAG_ROOT, "Print the player's inventory state.");
    RegAdminCmd("sm_weapons_debug_current", CMD_TF2ItemPlugin_DebugCurrent, ADMFLAG_ROOT, "Print the player's current weapon state.");
    RegAdminCmd("sm_weapons_debug_force_call", CMD_TF2ItemPlugin_ForceCall, ADMFLAG_ROOT, "Force a call to the Regenerate function.");
#endif
}

public void OnMapStart()
{
    TF2ItemPlugin_AttachSpawnRoomHooks();

    // Only fetch War Paint data once per server session (avoid re-fetching & rebuilding StringMaps every map)
    if (g_paintKits[0] == null)
    {
        char url[512];
        g_cvar_weapons_paintKitsUrl.GetString(url, sizeof(url));
        LogMessage("Requesting paint kit data from %s", url);
        TF2ItemPlugin_RequestPaintKitData(url);
    }
}

public void OnAllPluginsLoaded()
{
    if (LibraryExists("server_core"))
    {
        char mode[32];
        Core_GetActiveMode(mode, sizeof(mode));
        UpdateWeaponsModeBlock(mode);
    }
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
    UpdateWeaponsModeBlock(newMode);
}

void UpdateWeaponsModeBlock(const char[] mode)
{
    g_bWeaponsModeBlocked = (
        StrEqual(mode, "prophunt", false) ||
        StrEqual(mode, "deathrun", false) ||
        StrEqual(mode, "dodgeball", false) ||
        StrEqual(mode, "vsh", false) ||
        StrEqual(mode, "microtf2", false) ||
        StrEqual(mode, "zi", false) ||
        StrEqual(mode, "smashbros", false) ||
        StrEqual(mode, "bowling", false) ||
        StrEqual(mode, "surf", false) ||
        StrEqual(mode, "x10", false)
    );
}

public void OnClientAuthorized(int client, const char[] auth)
{
    if (IsFakeClient(client))
        return;

    g_bWeaponPrefsLoaded[client] = false;
    TF2ItemPlugin_InitializeInventory(client);
    TF2ItemPlugin_SQL_SearchPlayerPreferences(client);
    g_bIsOnDatabaseCooldown[client] = false;
}

public void OnClientDisconnect(int client)
{
    if (client > 0 && client <= MaxClients && !IsFakeClient(client) && g_bWeaponPrefsLoaded[client])
    {
        TF2ItemPlugin_SQL_SavePlayerPreferences(client, true);
    }
    if (client > 0 && client <= MaxClients)
    {
        g_bWeaponPrefsLoaded[client] = false;
    }
    AnyWep_ResetClient(client);
}

public Action CMD_TF2ItemPlugin_LoadoutHub(int client, int args)
{
    if (!IsValidClient(client))
        return Plugin_Handled;

    if (!g_bInSpawnRoom[client] && g_cvar_weapons_onlySpawn.BoolValue)
    {
        CPrintToChat(client, "%s You must be in a spawn room to manage your loadout.", PLUGIN_CHATTAG);
        return Plugin_Handled;
    }

    TF2ItemPlugin_Menus_LoadoutHub(client);
    return Plugin_Handled;
}

void TF2ItemPlugin_Menus_LoadoutHub(int client)
{
    if (!IsValidClient(client))
        return;

    char className[32];
    TF2ItemPlugin_GetTFClassName(TF2_GetPlayerClass(client), className, sizeof(className));

    Menu menu = new Menu(MenuHandler_LoadoutHub);
    menu.SetTitle("Loadout Manager / %s", className);

    menu.AddItem("anywep",  "Equip Any Weapon (Use Unowned Weapons)", g_bWeaponsModeBlocked ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
    menu.AddItem("weapons", "Customize Weapons (War Paints, Unusuals, Australium, KS)", g_bWeaponsModeBlocked ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);

    bool hasCosmetics = (GetFeatureStatus(FeatureType_Native, "Cosmetics_OpenMainMenu") == FeatureStatus_Available);
    menu.AddItem("hats", "Cosmetics & Hats (Any Hat, Unusuals, Styles, Paint)", hasCosmetics ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

    bool isTP = (HasEntProp(client, Prop_Send, "m_nForceTauntCam") && GetEntProp(client, Prop_Send, "m_nForceTauntCam") != 0);
    menu.AddItem("tp_preview", isTP ? "3rd-Person Preview: ON (Click for 1st-Person)" : "3rd-Person Preview: OFF (Click for 3rd-Person)");
    menu.AddItem("reset_class", "Reset This Class Loadout to Stock");

    menu.AddItem("", "Tip: You can also use !givewep <name> or !givehat <name>", ITEMDRAW_DISABLED);
    menu.ExitButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

public int MenuHandler_LoadoutHub(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action != MenuAction_Select || !IsValidClient(client))
        return 0;

    char option[16];
    menu.GetItem(param, option, sizeof(option));

    if (StrEqual(option, "anywep"))
    {
        if (g_bWeaponsModeBlocked)
        {
            CPrintToChat(client, "%s Weapon customization is disabled in this gamemode.", PLUGIN_CHATTAG);
            return 0;
        }
        AnyWep_DisplaySlotMenu(client);
    }
    else if (StrEqual(option, "weapons"))
    {
        if (g_bWeaponsModeBlocked)
        {
            CPrintToChat(client, "%s Weapon customization is disabled in this gamemode.", PLUGIN_CHATTAG);
            return 0;
        }
        TF2ItemPlugin_Menus_MainMenu(client);
    }
    else if (StrEqual(option, "hats"))
    {
        if (GetFeatureStatus(FeatureType_Native, "Cosmetics_OpenMainMenu") == FeatureStatus_Available)
            Cosmetics_OpenMainMenu(client);
        else
            FakeClientCommand(client, "sm_hats");
    }
    else if (StrEqual(option, "tp_preview"))
    {
        bool isTP = (HasEntProp(client, Prop_Send, "m_nForceTauntCam") && GetEntProp(client, Prop_Send, "m_nForceTauntCam") != 0);
        FakeClientCommand(client, isTP ? "sm_fp" : "sm_tp");
        TF2ItemPlugin_Menus_LoadoutHub(client);
    }
    else if (StrEqual(option, "reset_class"))
    {
        int cls = TF2_GetPlayerClassInt(client);
        if (cls >= 1 && cls <= MAX_CLASSES)
        {
            for (int s = 0; s < MAX_WEAPONS; s++)
                g_inventories[client][cls][s].Reset(true);
            for (int s = 0; s < MAX_ANYWEP_SLOTS; s++)
                g_iAnyWepDef[client][cls][s] = -1;
            AnyWep_SaveClassCookie(client, cls);
            if (g_bWeaponPrefsLoaded[client])
                TF2ItemPlugin_SQL_SavePlayerPreferences(client, true);
            if (GetFeatureStatus(FeatureType_Native, "Cosmetics_ResetClassToStock") == FeatureStatus_Available)
                Cosmetics_ResetClassToStock(client);
            else if (IsPlayerAlive(client))
                TF2ItemPlugin_RegenerateLoadout(client, hRegen, clipOff, ammoOff);

            char className[32];
            TF2ItemPlugin_GetTFClassName(TF2_GetPlayerClass(client), className, sizeof(className));
            CPrintToChat(client, "%s Reset your \x03%s\x01 weapons & cosmetics back to stock.", PLUGIN_CHATTAG, className);
        }
        TF2ItemPlugin_Menus_LoadoutHub(client);
    }

    return 0;
}

public Action CMD_TF2ItemPlugin_WeaponManager(int client, int args)
{
    if (!IsValidClient(client))
        return Plugin_Handled;

    if (g_bWeaponsModeBlocked)
    {
        CPrintToChat(client, "%s Weapon customization is disabled in this gamemode.", PLUGIN_CHATTAG);
        return Plugin_Handled;
    }

    if (!g_bInSpawnRoom[client] && g_cvar_weapons_onlySpawn.BoolValue)
    {
        CPrintToChat(client, "%s You must be in a spawn room to manage your weapons.", PLUGIN_CHATTAG);
        return Plugin_Handled;
    }

    TF2ItemPlugin_Menus_MainMenu(client);
    return Plugin_Handled;
}

#if defined DEBUG
void Print_Slot(int client, int class, int slot)
{
    PrintToConsole(client, "Slot %d:\n"
        ... "Client ID: %d\n"
        ... "Class ID: %d\n"
        ... "Slot ID: %d\n"
        ... "Active Override: %d\n"
        ... "Weapon Def Index: %d\n"
        ... "Stock Def Index: %d\n"
        ... "Quality: %d\n"
        ... "Level: %d\n"
        ... "Australium: %d\n"
        ... "Festive: %d\n"
        ... "Unusual Effect: %d\n"
        ... "War Paint ID: %d\n"
        ... "War Paint Wear: %f\n"
        ... "- Killstreak:\n"
        ... "  - Active: %d\n"
        ... "  - Tier: %d\n"
        ... "  - Sheen: %d\n"
        ... "  - Killstreaker: %d\n"
        ... "Spells Bitfield: %d\n"
        ... "\n\n",
        slot, g_inventories[client][class][slot].client,
        g_inventories[client][class][slot].class, g_inventories[client][class][slot].slotId,
        g_inventories[client][class][slot].isActiveOverride, g_inventories[client][class][slot].weaponDefIndex, g_inventories[client][class][slot].stockWeaponDefIndex,
        g_inventories[client][class][slot].quality, g_inventories[client][class][slot].level,
        g_inventories[client][class][slot].isAustralium, g_inventories[client][class][slot].isFestive,
        g_inventories[client][class][slot].unusualEffectId, g_inventories[client][class][slot].warPaintId,
        g_inventories[client][class][slot].warPaintWear, g_inventories[client][class][slot].killstreak.isActive,
        g_inventories[client][class][slot].killstreak.tier, g_inventories[client][class][slot].killstreak.sheen,
        g_inventories[client][class][slot].killstreak.killstreaker, g_inventories[client][class][slot].halloweenSpell.spells);
}

public Action CMD_TF2ItemPlugin_DebugInventory(int client, int args)
{
    if (!IsValidClient(client))
        return Plugin_Handled;

    PrintToConsole(client, "Inventory Debug\n\n\n");

    if (args >= 1)
    {
        char class[2];
        GetCmdArg(1, class, sizeof(class));
        int iclass = StringToInt(class);

        if (args >= 2)
        {
            char slot[2];
            GetCmdArg(2, slot, sizeof(slot));
            int islot = StringToInt(slot);

            PrintToConsole(client, "For class %d, slot %d\n", iclass, islot);
            Print_Slot(client, iclass, islot);
            return Plugin_Handled;
        }

        PrintToConsole(client, "For class %d\n", iclass);
        for (int j = 0; j < MAX_WEAPONS; j++)
            Print_Slot(client, iclass, j);

        return Plugin_Handled;
    }

    for (int i = 0; i < MAX_CLASSES; i++)
    {
        PrintToConsole(client, "For class %d\n", i);
        for (int j = 0; j < MAX_WEAPONS; j++)
        {
            Print_Slot(client, i, j);
        }
    }

    return Plugin_Handled;
}

public Action CMD_TF2ItemPlugin_DebugCurrent(int client, int args)
{
    if (!IsValidClient(client))
        return Plugin_Handled;

    int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");

    if (!IsValidEntity(weapon))
    {
        PrintToConsole(client, "No weapon found.");
        return Plugin_Handled;
    }

    int defIndex = GetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex");

    int indexes[16];
    float values[16];
    TF2Attrib_GetSOCAttribs(weapon, indexes, values);

    PrintToConsole(client, "Current Weapon: %d\n"
        ... "Item Definition Index: %d\n\n", weapon, defIndex);

    PrintToConsole(client, "SOC Attributes\n\n");
    for (int i = 0; i < 16; i++)
    {
        if (indexes[i] == 0)
            break;

        PrintToConsole(client, "SOC Attribute %d: %d = %f", i, indexes[i], values[i]);
    }

    PrintToConsole(client, "Attributes\n\n");

    int attributes[16];
    int count = TF2Attrib_ListDefIndices(weapon, attributes);

    for (int i = 0; i < count; i++)
    {
        if (attributes[i] == 0)
            continue;

        Address attrib = TF2Attrib_GetByDefIndex(weapon, attributes[i]);
        float value = TF2Attrib_GetValue(attrib);

        PrintToConsole(client, "Attribute %d: %d = %f", i, attributes[i], value);
    }

    return Plugin_Handled;
}

public Action CMD_TF2ItemPlugin_ForceCall(int client, int args)
{
    if (!IsValidClient(client))
        return Plugin_Handled;

    SDKCall(hRegen, client, false);
    return Plugin_Handled;
}
#endif

bool IsValidClient(int client)
{
    return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsClientSourceTV(client) && !IsClientReplay(client));
}
