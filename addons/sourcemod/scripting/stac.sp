// see the readme for more info:
// https://github.com/sapphonie/StAC-tf2/blob/master/README.md
// written by steph&

#pragma semicolon 1
#pragma newdecls required

// For json
// if you have to make this any bigger there's probably an evil bug in json parsing code somewhere -sappho
#pragma dynamic 8192 * 8

#include <sourcemod>
#include <regex>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>
#include <dhooks>

// hack for unrestricted maxplayers. sorry.
#if defined (MAXPLAYERS)
    #undef MAXPLAYERS
    #define MAXPLAYERS 101
#endif

#if !defined (AUTOLOAD_EXTENSIONS)
#define AUTOLOAD_EXTENSIONS
#endif
// REQUIRED extensions:
// SteamWorks for being able to make webrequests: https://forums.alliedmods.net/showthread.php?t=229556
// Get latest version from here: https://github.com/alliedmodders/SM-SteamWorks/releases
#include <SteamWorks>
#undef AUTOLOAD_EXTENSIONS
#undef REQUIRE_EXTENSIONS
#tryinclude <connect>
#tryinclude <sourcetvmanager>
#tryinclude <conplex>
#define REQUIRE_EXTENSIONS

// external incs
#include <achievements>
#include <morecolors>
#define MC_PrintToChat    CPrintToChat
#define MC_PrintToChatAll CPrintToChatAll
#define MC_RemoveTags     CRemoveTags
#include <concolors>
#include <autoexecconfig>
#include <json>
#undef REQUIRE_PLUGIN
#tryinclude <updater>
#tryinclude <sourcebanspp>
#tryinclude <materialadmin>
#tryinclude <discord>
#tryinclude <server_core>
#define REQUIRE_PLUGIN

#pragma semicolon 1
#pragma newdecls required

#define PLUGIN_VERSION  "6.4.0"

#define UPDATE_URL      "https://raw.githubusercontent.com/sapphonie/StAC-tf2/master/updatefile.txt"

public Plugin myinfo =
{
    name             =  "Steph's AntiCheat [StAC]",
    author           =  "https://sappho.io",
    description      =  "AntiCheat plugin for TF2 written by https://sappho.io . Originally forked from IntegriTF2 by Miggy, RIP",
    version          =   PLUGIN_VERSION,
    url              =  "https://sappho.io"
}

/********** SUBPLUGINS **********/

// globals
#include "stac/stac_globals.sp"
// misc funcs used around the plugin
#include "stac/stac_stocks.sp"
// stac cvars
#include "stac/stac_cvars.sp"
// admin commands
#include "stac/stac_commands.sp"
// stuff that gets run on map change
#include "stac/stac_mapchange.sp"
// oprc
#include "stac/stac_onplayerruncmd.sp"
// client stuff
#include "stac/stac_client.sp"
// client cvar checks
#include "stac/stac_cvar_checks.sp"
// client netprop etc checks
#include "stac/stac_misc_checks.sp"
// stac livefeed
#include "stac/stac_livefeed.sp"
// gamedata / memory hacking bullshit
#include "stac/stac_memory.sp"
// if it ain't broke, don't fix it. jtanz has written a great backtrack patch.
#include "stac/jay_backtrack_patch.sp"

/********** PLUGIN LOAD & UNLOAD **********/


public void OnPluginStart()
{
    StopIncompatPlugins();
    StacLog("\n\n----> StAC version [%s] loaded\n", PLUGIN_VERSION);
    DoStACGamedata();

    if (!AddCommandListener(OnAllClientCommands))
    {
        SetFailState("Failed to AddCommandListener?");
    }

    LoadTranslations("common.phrases");
    LoadTranslations("stac.phrases.txt");

    checkOS();

    // updater
    #if defined _updater_included
    if (LibraryExists("updater"))
    {
        Updater_AddPlugin(UPDATE_URL);
    }
    #endif

    // reg admin commands
    RegConsoleCmd("sm_stac_checkall",   checkAdmin, "Force check all client convars (ALL CLIENTS) for anticheat stuff");
    RegConsoleCmd("sm_stac_detections", checkAdmin, "Show all current detections on all connected clients");
    RegConsoleCmd("sm_stac_getauth",    checkAdmin, "Print StAC's cached auth for a client");
    RegConsoleCmd("sm_stac_livefeed",   checkAdmin, "Show live feed (debug info etc) for a client. This gets printed to SourceTV too, if available.");

    // steamidRegex = CompileRegex("^STEAM_[0-5]:[0-1]:[0-9]+$");

    // grab round start events for calculating tps
    HookEvent("teamplay_round_start", eRoundStart);
    // grab player spawns
    HookEvent("player_spawn", ePlayerSpawned);
    // hook real player disconnects
    HookEvent("player_connect", ePlayerConnect);

    // hook real player disconnects
    HookEvent("player_disconnect", ePlayerDisconnect);
    // grab player cheevs
    HookEvent("achievement_earned", ePlayerAchievement, EventHookMode_Post);

    // hook sv_cheats so we can instantly unload if cheats get turned on
    HookConVarChange(FindConVar("sv_cheats"), GenericCvarChanged);
    // hook host_timescale so we don't ban ppl if it's not default
    // HookConVarChange(FindConVar("host_timescale"), GenericCvarChanged);
    // hook wait command status for tbot
    HookConVarChange(FindConVar("sv_allow_wait_command"), GenericCvarChanged);

    // Create Stac ConVars for adjusting settings
    initCvars();

    DoTPSMath();

    EngineSanityChecks();

    // redo all client based stuff on plugin reload
    for (int cl = 1; cl <= MaxClients; cl++)
    {
        if (IsValidClientOrBot(cl))
        {
            // Force network settings
            OnClientSettingsChanged(cl);
            OnClientPutInServer(cl);
        }
    }

    // hook bullets fired for aimsnap and triggerbot
    AddTempEntHook("Fire Bullets", Hook_TEFireBullets);

    // create global timer running every couple jiffys for getting all clients' network info
    // This immediately populates the arrays instead of waiting a timer tick
    CreateTimer(0.1, Timer_GetNetInfo, _, TIMER_REPEAT);

    SetUpIPConnectLeakyBucket();


    Timer_GetNetInfo(null);

    // init hud sync stuff for livefeed
    HudSyncRunCmd       = CreateHudSynchronizer();
    HudSyncRunCmdMisc   = CreateHudSynchronizer();
    HudSyncNetwork      = CreateHudSynchronizer();

    // set up our array we'll use for checking cvars
    InitCvarArray();

    // jaypatch
    OnPluginStart_jaypatch();
}


bool g_bInMapChange = false;

public void OnPluginEnd()
{
    // do this to make sure we don't try and fail to send discord messages if the server is restarting
    // we need to use OnLibraryLoad/Unload eventually...
    CheckNatives();

    StacLog("\n\n----> StAC version [%s] unloaded (mapChange=%d)\n", PLUGIN_VERSION, g_bInMapChange ? 1 : 0);

    // Only alert Discord & chat on genuine mid-map unloads, not routine map-change reloads.
    if (!g_bInMapChange)
    {
        MC_PrintToChatAll("{hotpink}StAC{white} version [%s] unloaded!!! If this wasn't intentional, something nefarious is afoot!", PLUGIN_VERSION);
        StacNotify(0, "StAC was just unloaded mid-map!!! Was this intentional??");
    }

    NukeTimers();
    OnMapEnd();
}


/********** ONGAMEFRAME **********/

// monitor server tickrate
public void OnGameFrame()
{
    servertick = GetGameTickCount();

    calcTPSfor(0);

    // LIVEFEED
    if (livefeedActive)
    {
        for (int cl = 1; cl <= MaxClients; cl++)
        {
            if (IsValidClient(cl))
            {
                if (LiveFeedOn[cl])
                {
                    LiveFeed_PlayerCmd(GetClientUserId(cl));
                }
            }
        }
    }

    if (GetEngineTime() - 15.0 < timeSinceMapStart)
    {
        return;
    }

    if (tickspersec[0] < (tps / 2.0))
    {
        // don't bother printing again lol
        if (GetEngineTime() - ServerLagWaitLength < timeSinceLagSpikeFor[0])
        {
            // silently refresh this var
            timeSinceLagSpikeFor[0] = GetEngineTime();
            return;
        }
        timeSinceLagSpikeFor[0] = GetEngineTime();

        StacLog("Server framerate stuttered. Expected: ~%.1f, got %i.\nDisabling OnPlayerRunCmd checks for %.2f seconds.", tps, tickspersec[0], ServerLagWaitLength);
        if (stac_debug.BoolValue)
        {
            PrintToImportant("{hotpink}[StAC]{white} Server framerate stuttered. Expected: {palegreen}~%.1f{white}, got {fullred}%i{white}.\nDisabling OnPlayerRunCmd checks for %f seconds.",
            tps, tickspersec[0], ServerLagWaitLength);
        }
    }
}

void StopIncompatPlugins()
{
    // https://forums.alliedmods.net/showpost.php?p=1744525&postcount=6
    char plName[128];

    // Mama mia
    Handle plugini = GetPluginIterator();
    while (MorePlugins(plugini))
    {
        Handle thisPlug = ReadPlugin(plugini);
        GetPluginInfo(thisPlug, PlInfo_Name, plName, sizeof(plName));
        // Compile it out if you want, I don't care. If you do this shit you're cringe and should feel bad about it.
        // I will not provide any support for you or your annoying server if you do this.
        if
        (
               StrContains(plName, "Simple block",  false)  != -1 /* SM Plugins blocker */
            || StrContains(plName, "Block SM",      false)  != -1 /* wildcard for blocking sm plugins */
        )
        {
            delete plugini;
            SetFailState("[StAC] Refusing to load with malicious plugins.");
            return;
        }
        else if
        (
               StrContains(plName, "Backtrack Patch",       false)  != -1 /* JTanz backtrack fix */
            || StrContains(plName, "Backtrack Elimination", false)  != -1 /* Shavit backtrack fix */
        )
        {
            delete plugini;
            SetFailState("[StAC] Refusing to load with other backtrack fix plugins. StAC contains its own backtrack patch built in, written by J-Tanzanite, author of LilAC. Uninstall them and try again.");
            return;
        }
        /*
            Todo, maybe;
            Scan all SM plugin memory for instances of "rcon" inside plugins to maybe prevent malicious plugins?
            Might be unfeasible and get too many false positives.
        */
    }
    delete plugini;

    if
    (
            LibraryExists("smac") 
        &&  GetFeatureStatus(FeatureType_Capability, "SMAC_Ban"))
    {
        SetFailState("[StAC] Refusing to load with SMAC. SMAC is outdated and is actively harmful to server performance as well as StAC's operation. Uninstall SMAC and try again.");
    }
}


void EngineSanityChecks()
{
    // check if tf2, unload if not
    // strip when sdk13 support
    if (GetEngineVersion() != Engine_TF2)
    {
        SetFailState("[StAC] This plugin is only supported for TF2! Aborting!");
    }

    if ( MaxClients > 33 || GetMaxHumanPlayers() > 33 )
    {
        highPlayerServer = true;
        StacLog("Running StAC with high maxplayers. Things will break!");
    }
}

public void OnAllPluginsLoaded()
{
    ApplySafeStacModeProfile();
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
    ApplySafeStacModeProfile();
}

public void Core_OnLowPopChanged(bool active)
{
    ApplySafeStacModeProfile();
}

// Mode-aware zero-false-ban profile for multi-mode fun server.
// 0 = detect & alert Discord (#anticheat-logs) + admins without auto-banning; -1 = disabled.
void ApplySafeStacModeProfile()
{
    char mode[32] = "";
    bool lowPop = false;
    #if defined _server_core_included
    if (LibraryExists("server_core"))
    {
        Core_GetActiveMode(mode, sizeof(mode));
        lowPop = Core_IsLowPopActive();
    }
    #endif

    // Universal zero-false-ban baseline
    if (stac_ban_for_misccheats != null)      stac_ban_for_misccheats.IntValue = 0;
    if (stac_max_allowed_turn_secs != null)   stac_max_allowed_turn_secs.FloatValue = -1.0;
    if (stac_max_interp_ms != null)           stac_max_interp_ms.IntValue = -1;
    if (stac_max_tbot_detections != null)     stac_max_tbot_detections.IntValue = -1;
    if (stac_max_bhop_detections != null)     stac_max_bhop_detections.IntValue = -1;

    bool isWarioWare = StrEqual(mode, "microtf2", false);
    bool isBareMinimum = (lowPop || StrEqual(mode, "sandbox", false) || isWarioWare || StrEqual(mode, "smashbros", false) || StrEqual(mode, "bowling", false));
    bool isSpecialMoveMode = (
        StrEqual(mode, "vsh", false) ||
        StrEqual(mode, "boss", false) ||
        StrEqual(mode, "deathrun", false) ||
        StrEqual(mode, "dodgeball", false) ||
        StrEqual(mode, "prophunt", false) ||
        StrEqual(mode, "jailbreak", false)
    );

    // WarioWare & Bowling legitimately toggle sv_cheats / host_timescale for microgames & pin bots
    if (stac_work_with_sv_cheats != null)
    {
        stac_work_with_sv_cheats.IntValue = (isWarioWare || StrEqual(mode, "bowling", false)) ? 1 : 0;
    }

    if (isBareMinimum)
    {
        // Sandbox / Low-Pop / WarioWare / Smash / Bowling: bare minimum (no aimsnap/psilent/cvar spam)
        if (stac_max_aimsnap_detections != null) stac_max_aimsnap_detections.IntValue = -1;
        if (stac_max_psilent_detections != null) stac_max_psilent_detections.IntValue = -1;
        if (stac_max_fakeang_detections != null) stac_max_fakeang_detections.IntValue = isWarioWare ? -1 : 0;
        if (stac_max_cmdnum_detections != null)  stac_max_cmdnum_detections.IntValue = isWarioWare ? -1 : 0;
    }
    else if (isSpecialMoveMode)
    {
        // Modes with boosted speeds, super-jumps, flicks, or prop-locking
        if (stac_max_aimsnap_detections != null) stac_max_aimsnap_detections.IntValue = -1;
        if (stac_max_psilent_detections != null) stac_max_psilent_detections.IntValue = 0;
        if (stac_max_fakeang_detections != null) stac_max_fakeang_detections.IntValue = 0;
        if (stac_max_cmdnum_detections != null)  stac_max_cmdnum_detections.IntValue = 0;
    }
    else
    {
        // Standard, x10, DM, Trade, Surf: full log/Discord alert monitoring, zero auto-bans
        if (stac_max_aimsnap_detections != null) stac_max_aimsnap_detections.IntValue = 0;
        if (stac_max_psilent_detections != null) stac_max_psilent_detections.IntValue = 0;
        if (stac_max_fakeang_detections != null) stac_max_fakeang_detections.IntValue = 0;
        if (stac_max_cmdnum_detections != null)  stac_max_cmdnum_detections.IntValue = 0;
    }
}
