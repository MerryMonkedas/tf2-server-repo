// =========================================================================================================
// TF2 Building Attributes (Standalone)
// Modifies Engineer building attributes (Sentry, Dispenser, Teleporter) through ConVars or per-rank CFG.
// No external attribute plugin required: everything is done with netprops and SDKHooks.
// The server owner picks the config mode: simple ConVars, or CFG-based per-rank permissions.
// =========================================================================================================

#pragma semicolon 1
#pragma newdecls required

// =========================================================================================================
// Imports
// =========================================================================================================

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <dhooks>
#include <adminmenu>
#include <tf2>
#include <tf2_stocks>

// =========================================================================================================
// Constants
// =========================================================================================================

#define PLUGIN_VERSION      "1.0.0"

// m_iObjectType on obj_* entities.
#define OBJ_DISPENSER       0
#define OBJ_TELEPORTER      1
#define OBJ_SENTRYGUN       2

// A build cost of 0 is a legitimate setting (free buildings), so "unset" has to be a value the game
// can never charge.
#define BUILD_COST_UNSET        -1

#define TF_AMMO_METAL_INDEX     3
#define TF_ENGINEER_MAX_METAL   200

// Both of TeleporterThink's recharge recomputes end in this state, so it's what marks a fresh one.
#define TELEPORTER_STATE_RECHARGING 6

#define CONFIG_FILE         "configs/tf_building_attributes.cfg"
#define GAMEDATA_FILE       "tf_building_attributes"
#define TRANSLATIONS_FILE   "tf_building_attributes.phrases"

#define SEC_SETTINGS        "settings"
#define SEC_MAPS            "map_whitelist"
#define SEC_RANKS           "ranks"

#define MAX_RANKS           16
#define MAX_MAP_PREFIXES    64
#define MAX_PREFIX_LEN      64
#define MAX_FLAG_STRING     32

// SentryThink recomputes m_flFireRate every tick (wrangler, crit canteen), so we reassert ours.
#define FIRERATE_REFRESH_INTERVAL   0.25

// UpgradeLevel() recomputes m_iMaxHealth from objects.txt, ignoring what we wrote, so per-level
// scaling is reapplied from the configured level-1 base instead.
#define TF_UPGRADE_HEALTH_PER_LEVEL 1.2

// CBaseEntity::m_aThinkFunctions entry layout, for rescheduling the dispenser refill think by raw
// offset. Stride is fixed at 0x10 bytes; context ptr and next-tick sit at these in-entry offsets.
#define THINKFUNC_SIZE            0x10
#define THINKFUNC_CONTEXT_OFFSET  0x04
#define THINKFUNC_NEXTTICK_OFFSET 0x08

// =========================================================================================================
// Types
// =========================================================================================================

enum struct SentryConfig
{
    float range;
    float health;
    float knockback;
    float damage;
    float firerate;
    float buildSpeed;
    bool targetDisguised;
    bool targetCloaked;
    bool canTarget;
}

enum struct DispenserConfig
{
    float range;
    int maxMetal;
    float refillTime;
    float healRate;
    float health;
    float buildSpeed;
}

enum struct TeleporterConfig
{
    float rechargeTime;
    float health;
    float buildSpeed;
}

// 0 = leave the game default (130 to build, 25 per wrench hit).
enum struct EconomyConfig
{
    int sentryBuildCost;
    int dispenserBuildCost;
    int teleporterBuildCost;
    int upgradeCostValue;
    int upgradeMetalRequired;
}

enum struct RankConfig
{
    char flag[MAX_FLAG_STRING];
    SentryConfig sentry;
    DispenserConfig dispenser;
    TeleporterConfig teleporter;
    EconomyConfig economy;
    bool hasSentry;
    bool hasDispenser;
    bool hasTeleporter;
    bool hasEconomy;
}

// Per-player building attributes (defaulting to vanilla stock so changes only affect targeted players).
enum struct PlayerProfile
{
    SentryConfig sentry;
    DispenserConfig dispenser;
    TeleporterConfig teleporter;
    EconomyConfig economy;
}

// =========================================================================================================
// Global State
// =========================================================================================================

ConVar g_cvUseCfg;
ConVar g_cvEnabled;
ConVar g_cvUseWhitelist;
ConVar g_cvSentryStartDisabled;
ConVar g_cvUpgradeCostValue;

// Metal charged at build start, indexed by OBJ_* (dispenser 100, teleporter 50, sentry 130).
int g_iDefaultBuildCost[] = { 100, 50, 130 };

RankConfig g_Ranks[MAX_RANKS];
int g_iRankCount;

char g_szMapPrefixes[MAX_MAP_PREFIXES][MAX_PREFIX_LEN];
int g_iMapPrefixCount;

bool g_bMapAllowed;

float g_flSentryDamageMult[2049];
float g_flSentryFireRateMult[2049];

// Stock fire rate captured once, so refreshes scale from it instead of compounding.
float g_flSentryBaseFireRate[2049];

Handle g_hFireRateTimer;

// 1.0 = stock. Applied in Detour_GetDispenserRadius / Hook_GetDispenserRadius.
float g_flDispenserRangeMult[2049];
DynamicDetour g_hDispenserRadiusDetour;
DynamicHook g_hDispenserRadiusHook;

// 1.0 = stock. Applied in Detour_FindTarget (PRE) or Hook_SentryStudioFrameAdvance (x64).
float g_flSentryRangeMult[2049];
DynamicDetour g_hSentryFindTargetDetour;
DynamicDetour g_hSentryAttackDetour;
DynamicDetour g_hSentryRotateDetour;
DynamicHook g_hSentryStudioAdvanceHook;

// Raw offset of m_flSentryRange (no netprop name). -1 = disabled.
int g_iSentryRangeOffset = -1;

// Raw offset of CObjectSentrygun::m_flNextAttack (x64 fire-rate scaling in Attack post-detour). -1 = disabled.
int g_iSentryNextAttackOffset = -1;
float g_flPreAttackNextAttack[2049];

// Per-sentry spy-detection toggles. Enforced in RevealSpiesForSentry / Detour_FindTarget_Post.
bool g_bSentryTargetDisguised[2049];
bool g_bSentryTargetCloaked[2049];

// false = Detour_FindTarget supersedes the call, so the sentry never targets or fires.
bool g_bSentryCanTarget[2049];

// Per-player VIP override of the sentry targeting flag, set by sm_togglesentrytarget. Survives rebuilds
// and ConVar changes: g_bVipOverrideSet marks that g_bVipCanTarget should win over the ConVar/rank value.
// Indexed by client, so it outlives the building's entity index (which gets recycled).
bool g_bVipOverrideSet[MAXPLAYERS + 1];
bool g_bVipCanTarget[MAXPLAYERS + 1];

// Absolute offset of CTFPlayerShared::m_flInvisibility, derived at load. -1 = cloak detection disabled.
int g_iInvisibilityOffset = -1;

// Spies revealed in one FindTarget PRE, restored in POST. Parallel arrays hold what to undo per spy.
int g_iSpyRevealList[MAXPLAYERS + 1];
int g_iSpyRevealDisguiseTeam[MAXPLAYERS + 1];
float g_flSpyRevealInvis[MAXPLAYERS + 1];
int g_iSpyRevealCount = 0;

// 1.0 = stock. Applied in Detour_GetHealRate / Hook_GetHealRate.
float g_flDispenserHealRateMult[2049];
DynamicDetour g_hDispenserHealRateDetour;
DynamicHook g_hDispenserHealRateHook;

// 0 = keep the game's 400 cap. Applied in Detour_RefillThink / Hook_RefillThink.
int g_iDispenserMaxMetal[2049];
DynamicDetour g_hDispenserRefillDetour;
DynamicHook g_hDispenserRefillHook;

// Seconds between metal regens. <= 0 keeps the stock 6s. Applied in ApplyRefillInterval.
float g_flDispenserRefillTime[2049];

// m_aThinkFunctions offsets (from gamedata) for rescheduling the refill think. -1 = disabled.
int g_iThinkFuncsOffset = -1;
int g_iThinkFuncsCountOffset = -1;

// SDKCall to CBaseEntity::SetNextThink(float, const char*), preferred over raw m_aThinkFunctions (x64-safe).
Handle g_hSetNextThink;

// Recharge seconds. 0 = per-level default. Reapplied in Detour_TeleporterThink after each recompute.
float g_flTeleporterRecharge[2049];
DynamicDetour g_hTeleporterThinkDetour;

// Guards against running duplicate build-speed frame trackers on the same building.
bool g_bTrackingBuildSpeed[2049];
int g_iTotalTimeOffset = -1;
int g_iStartTimeOffset = -1;

// Per-player building profiles (vanilla defaults until explicitly edited for that player).
PlayerProfile g_PlayerProfiles[MAXPLAYERS + 1];

// Per-admin menu targeting state (stores UserIDs so disconnects never leak to a recycled slot).
int g_iAdminTargetUserIds[MAXPLAYERS + 1][MAXPLAYERS];
int g_iAdminTargetCount[MAXPLAYERS + 1];
bool g_bAdminTargetIsAll[MAXPLAYERS + 1];
bool g_bAdminFromTopMenu[MAXPLAYERS + 1];
char g_szAdminTargetLabel[MAXPLAYERS + 1][MAX_TARGET_LENGTH];
char g_szAdminEditCategory[MAXPLAYERS + 1][32];

// SDKCall to CBaseObject::SetHealth, the authoritative health writer. Null if the signature failed.
Handle g_hSetHealth;

// Null until adminmenu is available; sm_buildings works without it.
TopMenu g_hAdminMenu;

ConVar g_cvGameUpgradePerHit;
int g_iStockUpgradePerHit = 25;

// =========================================================================================================
// Plugin Info
// =========================================================================================================

public Plugin myinfo =
{
    name = "TF2 Building Attributes",
    author = "SummerTYT",
    description = "Modifies Engineer building attributes via ConVars or per-rank CFG. Standalone.",
    version = PLUGIN_VERSION,
    url = "https://github.com/vicentefelipechile"
};

// =========================================================================================================
// Helpers: Localization
// =========================================================================================================

// %T needs a client id; console/server replies use LANG_SERVER (0), which SetGlobalTransTarget accepts.
stock int TransTarget(int client)
{
    return (client > 0 && client <= MaxClients) ? client : LANG_SERVER;
}

void GetPrefix(int client, char[] buffer, int maxlength)
{
    Format(buffer, maxlength, "%T", "Prefix", TransTarget(client));
}

// For single-line replies whose only format argument is the prefix.
void ReplyTranslated(int client, const char[] phrase)
{
    char prefix[32];
    GetPrefix(client, prefix, sizeof(prefix));
    ReplyToCommand(client, "%T", phrase, TransTarget(client), prefix);
}

// =========================================================================================================
// Helpers: Config Resolution
// =========================================================================================================

bool IsUsingCfg()
{
    return g_cvUseCfg.BoolValue;
}

// The first match in file order wins, so the CFG must list stronger ranks (admin) before weaker
// ones (vip). Returns -1 when the client qualifies for none.
int ResolveClientRank(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        return -1;
    }

    for (int i = 0; i < g_iRankCount; i++)
    {
        // An empty flag means "everyone".
        if (g_Ranks[i].flag[0] == '\0')
        {
            return i;
        }

        AdminFlag flag;
        if (FindFlagByChar(g_Ranks[i].flag[0], flag) && CheckCommandAccess(client, "", FlagToBit(flag), true))
        {
            return i;
        }
    }

    return -1;
}

// =========================================================================================================
// Helpers: Map Whitelist
// =========================================================================================================

bool EvaluateMapWhitelist()
{
    if (!g_cvUseWhitelist.BoolValue)
    {
        return true;
    }

    char mapName[PLATFORM_MAX_PATH];
    GetCurrentMap(mapName, sizeof(mapName));

    // workshop/cp_foo.ugc12345 -> cp_foo
    char shortName[PLATFORM_MAX_PATH];
    GetMapDisplayName(mapName, shortName, sizeof(shortName));

    for (int i = 0; i < g_iMapPrefixCount; i++)
    {
        if (StrContains(shortName, g_szMapPrefixes[i]) == 0)
        {
            return true;
        }
    }

    return false;
}

// =========================================================================================================
// Helpers: Building Identity
// =========================================================================================================

int GetObjectType(int building)
{
    if (!HasEntProp(building, Prop_Send, "m_iObjectType"))
    {
        return -1;
    }
    return GetEntProp(building, Prop_Send, "m_iObjectType");
}

// Entity indices get recycled, so a rebuilt building must not inherit the old one's multipliers.
void ClearBuildingCache(int building)
{
    if (building < 0 || building >= sizeof(g_flSentryDamageMult))
    {
        return;
    }
    g_flSentryDamageMult[building] = 1.0;
    g_flSentryFireRateMult[building] = 1.0;
    g_flSentryBaseFireRate[building] = 0.0;
    g_flSentryRangeMult[building] = 1.0;
    g_bSentryTargetDisguised[building] = false;
    g_bSentryTargetCloaked[building] = false;
    g_bSentryCanTarget[building] = true;
    g_flDispenserRangeMult[building] = 1.0;
    g_flDispenserHealRateMult[building] = 1.0;
    g_iDispenserMaxMetal[building] = 0;
    g_flDispenserRefillTime[building] = 0.0;
    g_flTeleporterRecharge[building] = 0.0;
}

// =========================================================================================================
// Helpers: Netprop Tweaks
// =========================================================================================================

// StartUpgrading() does SetMaxHealth(GetMaxHealthForCurrentLevel()) then SetHealth(same) AFTER the
// player_upgradedobject event fires, so on an upgrade the game has already refilled to ITS max and the
// old/new ratio is a meaningless 100%. Matching Valve, an upgrade heals to full; only a plain rescale
// (a live cvar change on an existing building) preserves the damage taken.
void ApplyBuildingHealth(int building, float health, bool healToFull = false)
{
    if (health <= 0.0)
    {
        return;
    }

    int level = 1;
    if (HasEntProp(building, Prop_Send, "m_iUpgradeLevel"))
    {
        level = GetEntProp(building, Prop_Send, "m_iUpgradeLevel");
        if (level < 1)
        {
            level = 1;
        }
    }

    float scaled = health;
    for (int i = 1; i < level; i++)
    {
        scaled *= TF_UPGRADE_HEALTH_PER_LEVEL;
    }

    int newMax = RoundToNearest(scaled);
    if (newMax < 1)
    {
        newMax = 1;
    }

    int newHealth = newMax;
    if (!healToFull)
    {
        int oldMax = GetEntProp(building, Prop_Data, "m_iMaxHealth");
        int oldHealth = GetEntProp(building, Prop_Data, "m_iHealth");

        if (oldMax > 0 && oldHealth < oldMax)
        {
            newHealth = RoundToNearest(float(oldHealth) / float(oldMax) * float(newMax));
            if (newHealth < 1)
            {
                newHealth = 1;
            }
        }
    }

    // Max health has no authoritative float, so the netprop write is enough. Current health must go
    // through CBaseObject::SetHealth: it updates m_flHealth (the value OnTakeDamage decrements), which
    // the netprop write alone leaves stale -- causing the health to snap down on the first hit.
    SetEntProp(building, Prop_Data, "m_iMaxHealth", newMax);
    SetEntProp(building, Prop_Send, "m_iMaxHealth", newMax);

    if (g_hSetHealth != null)
    {
        SDKCall(g_hSetHealth, building, float(newHealth));
    }
    else
    {
        // Fallback when the signature failed to load: at least the HUD/clamp reflect the value, even
        // though m_flHealth stays stale and the first hit will drop it.
        SetEntProp(building, Prop_Data, "m_iHealth", newHealth);
        SetEntProp(building, Prop_Send, "m_iHealth", newHealth);
    }
}

void ApplySentryKnockback(int building, float scale)
{
    if (scale == 1.0)
    {
        return;
    }

    if (HasEntProp(building, Prop_Send, "m_flPushForce"))
    {
        float current = GetEntPropFloat(building, Prop_Send, "m_flPushForce");
        SetEntPropFloat(building, Prop_Send, "m_flPushForce", current * scale);
    }
}

// m_flFireRate is a delay: lower means faster, so a multiplier > 1 divides it.
void ApplySentryFireRate(int building, float multiplier)
{
    if (!HasEntProp(building, Prop_Send, "m_flFireRate"))
    {
        return;
    }

    if (g_flSentryBaseFireRate[building] <= 0.0)
    {
        g_flSentryBaseFireRate[building] = GetEntPropFloat(building, Prop_Send, "m_flFireRate");
    }

    if (multiplier == 1.0 || multiplier <= 0.0)
    {
        SetEntPropFloat(building, Prop_Send, "m_flFireRate", g_flSentryBaseFireRate[building]);
        return;
    }

    SetEntPropFloat(building, Prop_Send, "m_flFireRate", g_flSentryBaseFireRate[building] / multiplier);
}

void EnsureFireRateTimer(float multiplier)
{
    if (multiplier == 1.0 || multiplier <= 0.0)
    {
        return;
    }

    if (g_hFireRateTimer != null)
    {
        return;
    }

    g_hFireRateTimer = CreateTimer(FIRERATE_REFRESH_INTERVAL, Timer_RefreshFireRate, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

// Stops itself once no modified sentry is left alive.
public Action Timer_RefreshFireRate(Handle timer)
{
    bool anyActive = false;

    int ent = -1;
    while ((ent = FindEntityByClassname(ent, "obj_sentrygun")) != -1)
    {
        if (ent < 0 || ent >= sizeof(g_flSentryFireRateMult))
        {
            continue;
        }

        float mult = g_flSentryFireRateMult[ent];
        if (mult == 1.0 || mult <= 0.0)
        {
            continue;
        }

        anyActive = true;
        ApplySentryFireRate(ent, mult);
    }

    if (!anyActive)
    {
        g_hFireRateTimer = null;
        return Plugin_Stop;
    }

    return Plugin_Continue;
}

// The 6s refill re-clips m_iAmmoMetal to a hardcoded 400, so the value is recorded for the
// RefillThink detour to reassert, and seeded here so it shows up immediately.
void ApplyDispenserMetal(int building, int maxMetal)
{
    if (maxMetal <= 0)
    {
        return;
    }

    if (building >= 0 && building < sizeof(g_iDispenserMaxMetal))
    {
        g_iDispenserMaxMetal[building] = maxMetal;
    }

    if (HasEntProp(building, Prop_Send, "m_iAmmoMetal"))
    {
        SetEntProp(building, Prop_Send, "m_iAmmoMetal", maxMetal);
    }
}

void ApplyDispenserHealRate(int building, float multiplier)
{
    if (building < 0 || building >= sizeof(g_flDispenserHealRateMult))
    {
        return;
    }
    if (multiplier <= 0.0)
    {
        multiplier = 1.0;
    }
    g_flDispenserHealRateMult[building] = multiplier;
}

// seconds is the absolute time between metal regenerations (stock 6.0). <= 0 keeps the game default.
// The refill post-detour applies it by rewriting the RefillContext think tick after each refill.
void ApplyDispenserRefillTime(int building, float seconds)
{
    if (building < 0 || building >= sizeof(g_flDispenserRefillTime))
    {
        return;
    }
    if (seconds < 0.0)
    {
        seconds = 0.0;
    }
    g_flDispenserRefillTime[building] = seconds;
}

void ApplyDispenserRange(int building, float multiplier)
{
    if (building < 0 || building >= sizeof(g_flDispenserRangeMult))
    {
        return;
    }
    if (multiplier <= 0.0)
    {
        multiplier = 1.0;
    }
    g_flDispenserRangeMult[building] = multiplier;
}

void ApplySentryRange(int building, float multiplier)
{
    if (building < 0 || building >= sizeof(g_flSentryRangeMult))
    {
        return;
    }
    if (multiplier <= 0.0)
    {
        multiplier = 1.0;
    }
    g_flSentryRangeMult[building] = multiplier;
}

void ApplySentrySpyDetection(int building, bool disguised, bool cloaked)
{
    if (building < 0 || building >= sizeof(g_bSentryTargetDisguised))
    {
        return;
    }
    g_bSentryTargetDisguised[building] = disguised;
    g_bSentryTargetCloaked[building] = cloaked;
}

void ApplySentryCanTarget(int building, bool canTarget)
{
    if (building < 0 || building >= sizeof(g_bSentryCanTarget))
    {
        return;
    }
    g_bSentryCanTarget[building] = canTarget;
}

// Resolves the three layers that decide whether one sentry may target, in precedence order:
//   1. The global ConVar / rank value is the master switch. When it denies targeting nothing can grant
//      it back, so both layers below are skipped -- that is what makes sm_tf_sentry_start_disabled
//      meaningful only while targeting is allowed.
//   2. The owner's VIP toggle (sm_togglesentrytarget), which persists across rebuilds.
//   3. sm_tf_sentry_start_disabled, which only decides the state a fresh sentry is born in.
// `builder` may be 0/invalid (world-spawned buildings): then only layers 1 and 3 apply.
bool ResolveSentryCanTarget(int builder, bool baseCanTarget)
{
    if (!baseCanTarget)
    {
        return false;
    }

    if (builder > 0 && builder <= MAXPLAYERS && g_bVipOverrideSet[builder])
    {
        return g_bVipCanTarget[builder];
    }

    return !g_cvSentryStartDisabled.BoolValue;
}

// Pushes the owner's current VIP override onto every sentry they own. Used by the command so the toggle
// takes effect on already-built sentries, not just the next one.
void RefreshOwnedSentries(int client)
{
    if (client <= 0 || client > MAXPLAYERS)
    {
        return;
    }

    int sentry = -1;
    while ((sentry = FindEntityByClassname(sentry, "obj_sentrygun")) != -1)
    {
        if (GetBuildingOwner(sentry) != client)
        {
            continue;
        }
        // The master switch still wins, so a server with targeting off stays off.
        ApplySentryCanTarget(sentry, ResolveSentryCanTarget(client, BaseSentryCanTarget(client)));
    }
}

// The master-switch value for this builder: their rank's flag in CFG mode, their per-player profile otherwise.
bool BaseSentryCanTarget(int builder)
{
    if (!IsUsingCfg())
    {
        if (builder > 0 && builder <= MaxClients)
        {
            return g_PlayerProfiles[builder].sentry.canTarget;
        }
        return true;
    }

    int rank = (builder > 0) ? ResolveClientRank(builder) : -1;
    if (rank < 0 || !g_Ranks[rank].hasSentry)
    {
        return true;
    }
    return g_Ranks[rank].sentry.canTarget;
}

// m_hBuilder is the player who placed the building; -1/invalid for anything the map spawned.
int GetBuildingOwner(int building)
{
    if (!IsValidEntity(building) || !HasEntProp(building, Prop_Send, "m_hBuilder"))
    {
        return 0;
    }

    int builder = GetEntPropEnt(building, Prop_Send, "m_hBuilder");
    if (builder < 1 || builder > MaxClients || !IsClientInGame(builder))
    {
        return 0;
    }
    return builder;
}

// Total metal to reach the next level, distinct from tf_obj_upgrade_per_hit (metal per wrench hit).
// Spawn() caches GetUpgradeMetalRequired() into this SendProp once and CheckUpgradeOnHit only ever
// reads the member, so writing it here sticks for the building's whole life: no detour needed.
// The value survives an upgrade (the game resets m_iUpgradeMetal, not the requirement), so it
// applies to every level.
void ApplyUpgradeMetalRequired(int building, int metal)
{
    if (metal <= 0)
    {
        return;
    }

    if (!HasEntProp(building, Prop_Send, "m_iUpgradeMetalRequired"))
    {
        return;
    }

    SetEntProp(building, Prop_Send, "m_iUpgradeMetalRequired", metal);

    // Already-banked metal above the new requirement would leave the building unable to ever
    // finish, since CheckUpgradeOnHit only compares on a hit.
    if (HasEntProp(building, Prop_Send, "m_iUpgradeMetal"))
    {
        int banked = GetEntProp(building, Prop_Send, "m_iUpgradeMetal");
        if (banked > metal)
        {
            SetEntProp(building, Prop_Send, "m_iUpgradeMetal", metal);
        }
    }
}

// m_flRechargeTime is an absolute timestamp (curtime + duration), not a duration, and TeleporterThink
// recomputes it on every teleport -- so writing it here would be both wrong and immediately discarded.
// We only record the desired duration; Detour_TeleporterThink applies it after each recompute.
void ApplyTeleporterRecharge(int building, float seconds)
{
    if (building < 0 || building >= sizeof(g_flTeleporterRecharge))
    {
        return;
    }

    g_flTeleporterRecharge[building] = (seconds > 0.0) ? seconds : 0.0;
}

// =========================================================================================================
// Helpers: Economy (Upgrade Cost)
// =========================================================================================================

// Global rather than per-object/per-rank because the game reads the ConVar directly on each hit.
void ApplyUpgradeCostValue(int perHit)
{
    if (g_cvGameUpgradePerHit == null)
    {
        return;
    }

    g_cvGameUpgradePerHit.SetInt(perHit > 0 ? perHit : g_iStockUpgradePerHit);
}

// BUILD_COST_UNSET = leave the game default; 0 is a real "free" setting.
int ResolveBuildCost(int builder, int objectType)
{
    if (!IsUsingCfg())
    {
        if (builder <= 0 || builder > MaxClients)
        {
            return BUILD_COST_UNSET;
        }
        switch (objectType)
        {
            case OBJ_SENTRYGUN:  return g_PlayerProfiles[builder].economy.sentryBuildCost;
            case OBJ_DISPENSER:  return g_PlayerProfiles[builder].economy.dispenserBuildCost;
            case OBJ_TELEPORTER: return g_PlayerProfiles[builder].economy.teleporterBuildCost;
        }
        return BUILD_COST_UNSET;
    }

    int rank = ResolveClientRank(builder);
    if (rank < 0 || !g_Ranks[rank].hasEconomy)
    {
        return BUILD_COST_UNSET;
    }

    switch (objectType)
    {
        case OBJ_SENTRYGUN:  return g_Ranks[rank].economy.sentryBuildCost;
        case OBJ_DISPENSER:  return g_Ranks[rank].economy.dispenserBuildCost;
        case OBJ_TELEPORTER: return g_Ranks[rank].economy.teleporterBuildCost;
    }
    return BUILD_COST_UNSET;
}

// CalculateObjectCost is inlined in the live binary, so there is no function to detour: instead the
// game charges its own price and we refund the difference on the same tick. A carry redeploy (Eureka)
// re-fires the build event without charging metal, so it must not be reconciled.
void ApplyBuildCost(int building, int builder, int objectType)
{
    // The Spy's sapper is an object too and fires this event; it has no build cost to reconcile.
    if (objectType < 0 || objectType >= sizeof(g_iDefaultBuildCost))
    {
        return;
    }

    int desired = ResolveBuildCost(builder, objectType);
    int charged = g_iDefaultBuildCost[objectType];
    if (desired == BUILD_COST_UNSET || desired == charged)
    {
        return;
    }

    if (HasEntProp(building, Prop_Send, "m_bCarryDeploy")
        && GetEntProp(building, Prop_Send, "m_bCarryDeploy"))
    {
        return;
    }

    int metal = GetEntProp(builder, Prop_Send, "m_iAmmo", 4, TF_AMMO_METAL_INDEX);
    int adjusted = metal + (charged - desired);
    if (adjusted < 0)
    {
        adjusted = 0;
    }
    else if (adjusted > TF_ENGINEER_MAX_METAL)
    {
        adjusted = TF_ENGINEER_MAX_METAL;
    }
    SetEntProp(builder, Prop_Send, "m_iAmmo", adjusted, 4, TF_AMMO_METAL_INDEX);
}

// In CFG mode the first rank with an economy block wins (upgrade cost can't be per-rank).
void RefreshUpgradeCost()
{
    if (!IsUsingCfg())
    {
        ApplyUpgradeCostValue(g_cvUpgradeCostValue.IntValue);
        return;
    }

    for (int i = 0; i < g_iRankCount; i++)
    {
        if (g_Ranks[i].hasEconomy)
        {
            ApplyUpgradeCostValue(g_Ranks[i].economy.upgradeCostValue);
            return;
        }
    }

    ApplyUpgradeCostValue(0);
}

// =========================================================================================================
// Helpers: Per-Player Profiles & Config Application
// =========================================================================================================

void ResetPlayerProfile(int client)
{
    if (client <= 0 || client > MAXPLAYERS)
    {
        return;
    }

    g_PlayerProfiles[client].sentry.range = 1.0;
    g_PlayerProfiles[client].sentry.health = -1.0;
    g_PlayerProfiles[client].sentry.knockback = 1.0;
    g_PlayerProfiles[client].sentry.damage = 1.0;
    g_PlayerProfiles[client].sentry.firerate = 1.0;
    g_PlayerProfiles[client].sentry.buildSpeed = 1.0;
    g_PlayerProfiles[client].sentry.targetDisguised = false;
    g_PlayerProfiles[client].sentry.targetCloaked = false;
    g_PlayerProfiles[client].sentry.canTarget = true;

    g_PlayerProfiles[client].dispenser.range = 1.0;
    g_PlayerProfiles[client].dispenser.maxMetal = -1;
    g_PlayerProfiles[client].dispenser.refillTime = 6.0;
    g_PlayerProfiles[client].dispenser.healRate = 1.0;
    g_PlayerProfiles[client].dispenser.health = -1.0;
    g_PlayerProfiles[client].dispenser.buildSpeed = 1.0;

    g_PlayerProfiles[client].teleporter.rechargeTime = -1.0;
    g_PlayerProfiles[client].teleporter.health = -1.0;
    g_PlayerProfiles[client].teleporter.buildSpeed = 1.0;

    g_PlayerProfiles[client].economy.sentryBuildCost = BUILD_COST_UNSET;
    g_PlayerProfiles[client].economy.dispenserBuildCost = BUILD_COST_UNSET;
    g_PlayerProfiles[client].economy.teleporterBuildCost = BUILD_COST_UNSET;
    g_PlayerProfiles[client].economy.upgradeCostValue = -1;
    g_PlayerProfiles[client].economy.upgradeMetalRequired = -1;
}

bool IsProfileModified(int client)
{
    if (client <= 0 || client > MAXPLAYERS)
    {
        return false;
    }

    return g_PlayerProfiles[client].sentry.range != 1.0
        || g_PlayerProfiles[client].sentry.health > 0.0
        || g_PlayerProfiles[client].sentry.knockback != 1.0
        || g_PlayerProfiles[client].sentry.damage != 1.0
        || g_PlayerProfiles[client].sentry.firerate != 1.0
        || g_PlayerProfiles[client].sentry.buildSpeed != 1.0
        || g_PlayerProfiles[client].sentry.targetDisguised
        || g_PlayerProfiles[client].sentry.targetCloaked
        || !g_PlayerProfiles[client].sentry.canTarget
        || g_PlayerProfiles[client].dispenser.range != 1.0
        || g_PlayerProfiles[client].dispenser.maxMetal > 0
        || g_PlayerProfiles[client].dispenser.refillTime != 6.0
        || g_PlayerProfiles[client].dispenser.healRate != 1.0
        || g_PlayerProfiles[client].dispenser.health > 0.0
        || g_PlayerProfiles[client].dispenser.buildSpeed != 1.0
        || g_PlayerProfiles[client].teleporter.rechargeTime > 0.0
        || g_PlayerProfiles[client].teleporter.health > 0.0
        || g_PlayerProfiles[client].teleporter.buildSpeed != 1.0
        || g_PlayerProfiles[client].economy.sentryBuildCost != BUILD_COST_UNSET
        || g_PlayerProfiles[client].economy.dispenserBuildCost != BUILD_COST_UNSET
        || g_PlayerProfiles[client].economy.teleporterBuildCost != BUILD_COST_UNSET
        || g_PlayerProfiles[client].economy.upgradeMetalRequired > 0;
}

float ResolveBuildSpeed(int builder, int objectType)
{
    if (!g_cvEnabled.BoolValue || !g_bMapAllowed || builder <= 0 || builder > MaxClients)
    {
        return 1.0;
    }

    if (IsUsingCfg())
    {
        int rank = ResolveClientRank(builder);
        if (rank < 0)
        {
            return 1.0;
        }
        switch (objectType)
        {
            case OBJ_SENTRYGUN:  return g_Ranks[rank].hasSentry ? g_Ranks[rank].sentry.buildSpeed : 1.0;
            case OBJ_DISPENSER:  return g_Ranks[rank].hasDispenser ? g_Ranks[rank].dispenser.buildSpeed : 1.0;
            case OBJ_TELEPORTER: return g_Ranks[rank].hasTeleporter ? g_Ranks[rank].teleporter.buildSpeed : 1.0;
        }
        return 1.0;
    }

    switch (objectType)
    {
        case OBJ_SENTRYGUN:  return g_PlayerProfiles[builder].sentry.buildSpeed;
        case OBJ_DISPENSER:  return g_PlayerProfiles[builder].dispenser.buildSpeed;
        case OBJ_TELEPORTER: return g_PlayerProfiles[builder].teleporter.buildSpeed;
    }
    return 1.0;
}

void RestoreStockBuildingHealth(int building)
{
    float baseHealth = 150.0;
    if (HasEntProp(building, Prop_Send, "m_bMiniBuilding")
        && GetEntProp(building, Prop_Send, "m_bMiniBuilding") != 0)
    {
        baseHealth = 100.0;
    }
    ApplyBuildingHealth(building, baseHealth, false);
}

void RefreshPlayerBuildings(int client, bool restoreDefaultHealth = false)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        return;
    }

    static const char sClasses[][] = { "obj_sentrygun", "obj_dispenser", "obj_teleporter" };
    for (int c = 0; c < sizeof(sClasses); c++)
    {
        int ent = -1;
        while ((ent = FindEntityByClassname(ent, sClasses[c])) != -1)
        {
            if (GetBuildingOwner(ent) != client)
            {
                continue;
            }
            ApplyConfigToBuilding(ent, client, false);
            if (restoreDefaultHealth)
            {
                int objType = GetObjectType(ent);
                float cfgHealth = -1.0;
                if (objType == OBJ_SENTRYGUN) cfgHealth = g_PlayerProfiles[client].sentry.health;
                else if (objType == OBJ_DISPENSER) cfgHealth = g_PlayerProfiles[client].dispenser.health;
                else if (objType == OBJ_TELEPORTER) cfgHealth = g_PlayerProfiles[client].teleporter.health;
                if (cfgHealth <= 0.0)
                {
                    RestoreStockBuildingHealth(ent);
                }
                if (objType == OBJ_DISPENSER && g_PlayerProfiles[client].dispenser.maxMetal <= 0
                    && HasEntProp(ent, Prop_Send, "m_iAmmoMetal")
                    && GetEntProp(ent, Prop_Send, "m_iAmmoMetal") > 400)
                {
                    SetEntProp(ent, Prop_Send, "m_iAmmoMetal", 400);
                }
                if (g_PlayerProfiles[client].economy.upgradeMetalRequired <= 0)
                {
                    ApplyUpgradeMetalRequired(ent, 200);
                }
            }
        }
    }
}

void ApplyConfigToBuilding(int building, int builder, bool healToFull = false)
{
    int objectType = GetObjectType(building);
    if (objectType < 0)
    {
        return;
    }

    ClearBuildingCache(building);

    if (IsUsingCfg())
    {
        int rank = ResolveClientRank(builder);
        if (rank < 0)
        {
            return;
        }
        ApplyRankConfig(building, objectType, g_Ranks[rank], healToFull);
        return;
    }

    if (builder > 0 && builder <= MaxClients)
    {
        ApplyPlayerProfileConfig(building, builder, objectType, healToFull);
        StartBuildingSpeedTracker(building, builder);
    }
}

void ApplyPlayerProfileConfig(int building, int builder, int objectType, bool healToFull = false)
{
    ApplyUpgradeMetalRequired(building, g_PlayerProfiles[builder].economy.upgradeMetalRequired);

    switch (objectType)
    {
        case OBJ_SENTRYGUN:
        {
            g_flSentryDamageMult[building] = g_PlayerProfiles[builder].sentry.damage;
            g_flSentryFireRateMult[building] = g_PlayerProfiles[builder].sentry.firerate;
            ApplyBuildingHealth(building, g_PlayerProfiles[builder].sentry.health, healToFull);
            ApplySentryKnockback(building, g_PlayerProfiles[builder].sentry.knockback);
            ApplySentryFireRate(building, g_PlayerProfiles[builder].sentry.firerate);
            ApplySentryRange(building, g_PlayerProfiles[builder].sentry.range);
            ApplySentrySpyDetection(building,
                g_PlayerProfiles[builder].sentry.targetDisguised,
                g_PlayerProfiles[builder].sentry.targetCloaked);
            ApplySentryCanTarget(building,
                ResolveSentryCanTarget(builder, g_PlayerProfiles[builder].sentry.canTarget));
            EnsureFireRateTimer(g_PlayerProfiles[builder].sentry.firerate);
        }
        case OBJ_DISPENSER:
        {
            ApplyBuildingHealth(building, g_PlayerProfiles[builder].dispenser.health, healToFull);
            ApplyDispenserMetal(building, g_PlayerProfiles[builder].dispenser.maxMetal);
            ApplyDispenserRange(building, g_PlayerProfiles[builder].dispenser.range);
            ApplyDispenserHealRate(building, g_PlayerProfiles[builder].dispenser.healRate);
            ApplyDispenserRefillTime(building, g_PlayerProfiles[builder].dispenser.refillTime);
        }
        case OBJ_TELEPORTER:
        {
            ApplyBuildingHealth(building, g_PlayerProfiles[builder].teleporter.health, healToFull);
            ApplyTeleporterRecharge(building, g_PlayerProfiles[builder].teleporter.rechargeTime);
        }
    }
}

void ApplyRankConfig(int building, int objectType, RankConfig rank, bool healToFull = false)
{
    if (rank.hasEconomy)
    {
        ApplyUpgradeMetalRequired(building, rank.economy.upgradeMetalRequired);
    }

    switch (objectType)
    {
        case OBJ_SENTRYGUN:
        {
            if (!rank.hasSentry)
            {
                return;
            }
            g_flSentryDamageMult[building] = rank.sentry.damage;
            g_flSentryFireRateMult[building] = rank.sentry.firerate;
            ApplyBuildingHealth(building, rank.sentry.health, healToFull);
            ApplySentryKnockback(building, rank.sentry.knockback);
            ApplySentryFireRate(building, rank.sentry.firerate);
            ApplySentryRange(building, rank.sentry.range);
            ApplySentrySpyDetection(building, rank.sentry.targetDisguised, rank.sentry.targetCloaked);
            ApplySentryCanTarget(building,
                ResolveSentryCanTarget(GetBuildingOwner(building), rank.sentry.canTarget));
            EnsureFireRateTimer(rank.sentry.firerate);
        }
        case OBJ_DISPENSER:
        {
            if (!rank.hasDispenser)
            {
                return;
            }
            ApplyBuildingHealth(building, rank.dispenser.health, healToFull);
            ApplyDispenserMetal(building, rank.dispenser.maxMetal);
            ApplyDispenserRange(building, rank.dispenser.range);
            ApplyDispenserHealRate(building, rank.dispenser.healRate);
            ApplyDispenserRefillTime(building, rank.dispenser.refillTime);
        }
        case OBJ_TELEPORTER:
        {
            if (!rank.hasTeleporter)
            {
                return;
            }
            ApplyBuildingHealth(building, rank.teleporter.health, healToFull);
            ApplyTeleporterRecharge(building, rank.teleporter.rechargeTime);
        }
    }
}

// =========================================================================================================
// Helpers: CFG Parsing
// =========================================================================================================

bool LoadConfig()
{
    g_iRankCount = 0;
    g_iMapPrefixCount = 0;

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), CONFIG_FILE);

    if (!FileExists(path))
    {
        LogError("Config file not found at '%s'. Generating a default one.", path);
        WriteDefaultConfig(path);
    }

    KeyValues kv = new KeyValues("BuildingAttributes");
    if (!kv.ImportFromFile(path))
    {
        LogError("Failed to parse config file '%s'.", path);
        delete kv;
        return false;
    }

    ParseSettings(kv);
    ParseMapWhitelist(kv);
    ParseRanks(kv);

    delete kv;
    return true;
}

void ParseSettings(KeyValues kv)
{
    kv.Rewind();
    if (!kv.JumpToKey(SEC_SETTINGS))
    {
        return;
    }

    int useWhitelist = kv.GetNum("use_whitelist", g_cvUseWhitelist.IntValue);
    g_cvUseWhitelist.SetInt(useWhitelist);

    kv.Rewind();
}

void ParseMapWhitelist(KeyValues kv)
{
    kv.Rewind();
    if (!kv.JumpToKey(SEC_MAPS))
    {
        return;
    }

    if (kv.GotoFirstSubKey(false))
    {
        do
        {
            if (g_iMapPrefixCount >= MAX_MAP_PREFIXES)
            {
                break;
            }

            char value[MAX_PREFIX_LEN];
            kv.GetSectionName(value, sizeof(value));
            strcopy(g_szMapPrefixes[g_iMapPrefixCount], MAX_PREFIX_LEN, value);
            g_iMapPrefixCount++;
        }
        while (kv.GotoNextKey(false));
    }

    kv.Rewind();
}

void ParseRanks(KeyValues kv)
{
    kv.Rewind();
    if (!kv.JumpToKey(SEC_RANKS))
    {
        return;
    }

    if (!kv.GotoFirstSubKey())
    {
        kv.Rewind();
        return;
    }

    do
    {
        if (g_iRankCount >= MAX_RANKS)
        {
            break;
        }

        RankConfig rank;
        ParseSingleRank(kv, rank);
        g_Ranks[g_iRankCount] = rank;
        g_iRankCount++;
    }
    while (kv.GotoNextKey());

    kv.Rewind();
}

// The cursor must already be positioned on a rank subkey.
void ParseSingleRank(KeyValues kv, RankConfig rank)
{
    kv.GetString("flag", rank.flag, sizeof(rank.flag), "");

    if (kv.JumpToKey("sentry"))
    {
        rank.hasSentry = true;
        rank.sentry.range = kv.GetFloat("range", 1.0);
        rank.sentry.health = kv.GetFloat("health", -1.0);
        rank.sentry.knockback = kv.GetFloat("knockback", 1.0);
        rank.sentry.damage = kv.GetFloat("damage", 1.0);
        rank.sentry.firerate = kv.GetFloat("firerate", 1.0);
        rank.sentry.buildSpeed = kv.GetFloat("build_speed", 1.0);
        rank.sentry.targetDisguised = (kv.GetNum("target_disguised_spy", 0) != 0);
        rank.sentry.targetCloaked = (kv.GetNum("target_cloaked_spy", 0) != 0);
        rank.sentry.canTarget = (kv.GetNum("can_target", 1) != 0);
        kv.GoBack();
    }

    if (kv.JumpToKey("dispenser"))
    {
        rank.hasDispenser = true;
        rank.dispenser.range = kv.GetFloat("range", 1.0);
        rank.dispenser.maxMetal = kv.GetNum("max_metal", -1);
        rank.dispenser.refillTime = kv.GetFloat("refill_time", 6.0);
        rank.dispenser.healRate = kv.GetFloat("heal_rate", 1.0);
        rank.dispenser.health = kv.GetFloat("health", -1.0);
        rank.dispenser.buildSpeed = kv.GetFloat("build_speed", 1.0);
        kv.GoBack();
    }

    if (kv.JumpToKey("teleporter"))
    {
        rank.hasTeleporter = true;
        rank.teleporter.rechargeTime = kv.GetFloat("recharge_time", -1.0);
        rank.teleporter.health = kv.GetFloat("health", -1.0);
        rank.teleporter.buildSpeed = kv.GetFloat("build_speed", 1.0);
        kv.GoBack();
    }

    if (kv.JumpToKey("economy"))
    {
        rank.hasEconomy = true;
        rank.economy.sentryBuildCost = kv.GetNum("sentry_build_cost", BUILD_COST_UNSET);
        rank.economy.dispenserBuildCost = kv.GetNum("dispenser_build_cost", BUILD_COST_UNSET);
        rank.economy.teleporterBuildCost = kv.GetNum("teleporter_build_cost", BUILD_COST_UNSET);
        rank.economy.upgradeCostValue = kv.GetNum("upgrade_cost_value", -1);
        rank.economy.upgradeMetalRequired = kv.GetNum("upgrade_metal_required", -1);
        kv.GoBack();
    }
}

void WriteDefaultConfig(const char[] path)
{
    KeyValues kv = BuildDefaultConfigTree();

    if (!kv.ExportToFile(path))
    {
        LogError("Could not export default config to '%s'.", path);
    }

    delete kv;
}

// Multipliers are floats (1.0 = unchanged); absolute values (health, metal) are whole numbers.
KeyValues BuildDefaultConfigTree()
{
    KeyValues kv = new KeyValues("BuildingAttributes");

    kv.JumpToKey(SEC_SETTINGS, true);
    kv.SetNum("use_whitelist", 1);
    kv.Rewind();

    kv.JumpToKey(SEC_MAPS, true);
    kv.SetNum("cp_", 1);
    kv.SetNum("pl_", 1);
    kv.SetNum("td_", 1);
    kv.SetNum("mvm_", 1);
    kv.Rewind();

    kv.JumpToKey(SEC_RANKS, true);

    kv.JumpToKey("admin", true);
    kv.SetString("flag", "z");
    WriteSentryDefaults(kv, 1.5, 300, 1.5, 1.5, 1.25, 1, 1);
    WriteDispenserDefaults(kv, 1.5, 600, 3.0, 1.5, 200);
    WriteTeleporterDefaults(kv, 5.0, 200);
    WriteEconomyDefaults(kv, 100, 100, 100, 50, 150);
    kv.GoBack();

    kv.JumpToKey("vip", true);
    kv.SetString("flag", "a");
    WriteSentryDefaults(kv, 1.25, 200, 1.0, 1.25, 1.0);
    WriteDispenserDefaults(kv, 1.25, 500, 6.0, 1.0, -1);
    kv.GoBack();

    kv.Rewind();
    return kv;
}

void WriteSentryDefaults(KeyValues kv, float range, int health, float knockback, float damage, float firerate, int targetDisguised = 0, int targetCloaked = 0, int canTarget = 1)
{
    kv.JumpToKey("sentry", true);
    kv.SetFloat("range", range);
    kv.SetNum("health", health);
    kv.SetFloat("knockback", knockback);
    kv.SetFloat("damage", damage);
    kv.SetFloat("firerate", firerate);
    kv.SetNum("target_disguised_spy", targetDisguised);
    kv.SetNum("target_cloaked_spy", targetCloaked);
    kv.SetNum("can_target", canTarget);
    kv.GoBack();
}

void WriteDispenserDefaults(KeyValues kv, float range, int maxMetal, float refillTime, float healRate, int health)
{
    kv.JumpToKey("dispenser", true);
    kv.SetFloat("range", range);
    kv.SetNum("max_metal", maxMetal);
    kv.SetFloat("refill_time", refillTime);
    kv.SetFloat("heal_rate", healRate);
    kv.SetNum("health", health);
    kv.GoBack();
}

void WriteTeleporterDefaults(KeyValues kv, float rechargeTime, int health)
{
    kv.JumpToKey("teleporter", true);
    kv.SetFloat("recharge_time", rechargeTime);
    kv.SetNum("health", health);
    kv.GoBack();
}

void WriteEconomyDefaults(KeyValues kv, int sentryBuildCost, int dispenserBuildCost,
    int teleporterBuildCost, int upgradeCostValue, int upgradeMetalRequired)
{
    kv.JumpToKey("economy", true);
    kv.SetNum("sentry_build_cost", sentryBuildCost);
    kv.SetNum("dispenser_build_cost", dispenserBuildCost);
    kv.SetNum("teleporter_build_cost", teleporterBuildCost);
    kv.SetNum("upgrade_cost_value", upgradeCostValue);
    kv.SetNum("upgrade_metal_required", upgradeMetalRequired);
    kv.GoBack();
}

// =========================================================================================================
// Helpers: Admin Menu (Per-User Targeting)
// =========================================================================================================

void ClearAdminTargetSession(int admin)
{
    if (admin <= 0 || admin > MAXPLAYERS)
    {
        return;
    }
    g_iAdminTargetCount[admin] = 0;
    g_bAdminTargetIsAll[admin] = false;
    g_bAdminFromTopMenu[admin] = false;
    g_szAdminTargetLabel[admin][0] = '\0';
    g_szAdminEditCategory[admin][0] = '\0';
}

void SetAdminSingleTarget(int admin, int target)
{
    g_bAdminTargetIsAll[admin] = false;
    g_iAdminTargetCount[admin] = 1;
    g_iAdminTargetUserIds[admin][0] = GetClientUserId(target);
    GetClientName(target, g_szAdminTargetLabel[admin], sizeof(g_szAdminTargetLabel[]));
}

void SetAdminAllTargets(int admin)
{
    g_bAdminTargetIsAll[admin] = true;
    g_iAdminTargetCount[admin] = 0;
    strcopy(g_szAdminTargetLabel[admin], sizeof(g_szAdminTargetLabel[]), "All Players (@all)");
}

void SetAdminMultiTargets(int admin, const int[] targets, int count, const char[] label)
{
    g_bAdminTargetIsAll[admin] = false;
    int stored = 0;
    for (int i = 0; i < count && stored < MAXPLAYERS; i++)
    {
        if (targets[i] > 0 && targets[i] <= MaxClients && IsClientInGame(targets[i]))
        {
            g_iAdminTargetUserIds[admin][stored++] = GetClientUserId(targets[i]);
        }
    }
    g_iAdminTargetCount[admin] = stored;
    strcopy(g_szAdminTargetLabel[admin], sizeof(g_szAdminTargetLabel[]), label);
}

int ResolveAdminActiveTargets(int admin, int outTargets[MAXPLAYERS])
{
    int count = 0;
    if (g_bAdminTargetIsAll[admin])
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i))
            {
                outTargets[count++] = i;
            }
        }
        return count;
    }

    for (int i = 0; i < g_iAdminTargetCount[admin]; i++)
    {
        int target = GetClientOfUserId(g_iAdminTargetUserIds[admin][i]);
        if (target > 0 && target <= MaxClients && IsClientInGame(target))
        {
            outTargets[count++] = target;
        }
    }
    return count;
}

int GetAdminPreviewTarget(int admin)
{
    int targets[MAXPLAYERS];
    int count = ResolveAdminActiveTargets(admin, targets);
    if (count == 1)
    {
        return targets[0];
    }
    return 0;
}

void OpenTargetMenu(int client)
{
    if (IsUsingCfg())
    {
        ReplyTranslated(client, "Cfg Mode Menu Blocked");
        return;
    }

    Menu menu = new Menu(MenuHandler_Target);
    menu.SetTitle("Building Attributes - Select Target");

    char selfItem[96], selfName[MAX_NAME_LENGTH];
    GetClientName(client, selfName, sizeof(selfName));
    if (IsProfileModified(client))
    {
        Format(selfItem, sizeof(selfItem), "Yourself (%s) [Modified]", selfName);
    }
    else
    {
        Format(selfItem, sizeof(selfItem), "Yourself (%s)", selfName);
    }

    menu.AddItem("self", selfItem);
    menu.AddItem("aim", "Target Under Crosshair (@aim)");
    menu.AddItem("all", "All Players (@all)");
    menu.AddItem("players", "Select a Player...");
    menu.AddItem("reset_all", "Reset All Players to Default");

    menu.ExitButton = true;
    menu.ExitBackButton = g_bAdminFromTopMenu[client];
    menu.Display(client, MENU_TIME_FOREVER);
}

void OpenPlayerPickerMenu(int client)
{
    Menu menu = new Menu(MenuHandler_PlayerPicker);
    menu.SetTitle("Building Attributes - Choose Player");

    int added = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
        {
            continue;
        }

        char info[16], display[96], name[MAX_NAME_LENGTH];
        IntToString(GetClientUserId(i), info, sizeof(info));
        GetClientName(i, name, sizeof(name));

        if (IsProfileModified(i))
        {
            Format(display, sizeof(display), "%s%s [Modified]", name, (i == client) ? " (You)" : "");
        }
        else
        {
            Format(display, sizeof(display), "%s%s", name, (i == client) ? " (You)" : "");
        }

        menu.AddItem(info, display);
        added++;
    }

    if (added == 0)
    {
        menu.AddItem("", "No players available", ITEMDRAW_DISABLED);
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

void OpenMainMenu(int client)
{
    if (IsUsingCfg())
    {
        ReplyTranslated(client, "Cfg Mode Menu Blocked");
        return;
    }

    int targets[MAXPLAYERS];
    if (ResolveAdminActiveTargets(client, targets) == 0)
    {
        OpenTargetMenu(client);
        return;
    }

    char title[192], item[64];

    Menu menu = new Menu(MenuHandler_Main);

    Format(title, sizeof(title), "Building Attributes\nTarget: %s", g_szAdminTargetLabel[client]);
    menu.SetTitle(title);

    Format(item, sizeof(item), "%T", "Sentry Name", client);
    menu.AddItem("sentry", item);
    Format(item, sizeof(item), "%T", "Dispenser Name", client);
    menu.AddItem("dispenser", item);
    Format(item, sizeof(item), "%T", "Teleporter Name", client);
    menu.AddItem("teleporter", item);
    Format(item, sizeof(item), "%T", "Economy Settings", client);
    menu.AddItem("economy", item);
    menu.AddItem("reset_target", "Reset Target to Default");

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

void OpenCategoryMenu(int client, const char[] category)
{
    int targets[MAXPLAYERS];
    if (ResolveAdminActiveTargets(client, targets) == 0)
    {
        PrintToChat(client, "[Buildings] Selected target is no longer in-game.");
        OpenTargetMenu(client);
        return;
    }

    strcopy(g_szAdminEditCategory[client], sizeof(g_szAdminEditCategory[]), category);

    Menu menu = new Menu(MenuHandler_Category);

    char label[64], title[192];
    if (StrEqual(category, "sentry"))
    {
        Format(label, sizeof(label), "%T", "Sentry Name", client);
    }
    else if (StrEqual(category, "dispenser"))
    {
        Format(label, sizeof(label), "%T", "Dispenser Name", client);
    }
    else if (StrEqual(category, "teleporter"))
    {
        Format(label, sizeof(label), "%T", "Teleporter Name", client);
    }
    else if (StrEqual(category, "economy"))
    {
        Format(label, sizeof(label), "%T", "Economy Settings", client);
    }
    else
    {
        strcopy(label, sizeof(label), category);
    }

    Format(title, sizeof(title), "%s\nTarget: %s", label, g_szAdminTargetLabel[client]);
    menu.SetTitle(title);

    if (StrEqual(category, "sentry"))
    {
        AddProfileAttrItem(menu, "sm_tf_sentry_range", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_health", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_damage", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_firerate", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_build_speed", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_target_disguised", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_target_cloaked", client);
        AddProfileAttrItem(menu, "sm_tf_sentry_can_target", client);
    }
    else if (StrEqual(category, "dispenser"))
    {
        AddProfileAttrItem(menu, "sm_tf_dispenser_range", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_max_metal", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_refill_time", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_heal_rate", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_health", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_build_speed", client);
    }
    else if (StrEqual(category, "teleporter"))
    {
        AddProfileAttrItem(menu, "sm_tf_teleporter_recharge", client);
        AddProfileAttrItem(menu, "sm_tf_teleporter_health", client);
        AddProfileAttrItem(menu, "sm_tf_teleporter_build_speed", client);
    }
    else if (StrEqual(category, "economy"))
    {
        AddProfileAttrItem(menu, "sm_tf_sentry_build_cost", client);
        AddProfileAttrItem(menu, "sm_tf_dispenser_build_cost", client);
        AddProfileAttrItem(menu, "sm_tf_teleporter_build_cost", client);
        AddProfileAttrItem(menu, "sm_tf_upgrade_metal_required", client);
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

void FormatProfileAttrValue(int target, const char[] attrName, char[] out, int maxlen)
{
    if (target <= 0 || target > MaxClients)
    {
        strcopy(out, maxlen, "...");
        return;
    }

    if (StrEqual(attrName, "sm_tf_sentry_range"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].sentry.range);
    else if (StrEqual(attrName, "sm_tf_sentry_health"))
    {
        if (g_PlayerProfiles[target].sentry.health <= 0.0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%.0f", g_PlayerProfiles[target].sentry.health);
    }
    else if (StrEqual(attrName, "sm_tf_sentry_damage"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].sentry.damage);
    else if (StrEqual(attrName, "sm_tf_sentry_firerate"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].sentry.firerate);
    else if (StrEqual(attrName, "sm_tf_sentry_build_speed"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].sentry.buildSpeed);
    else if (StrEqual(attrName, "sm_tf_dispenser_range"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].dispenser.range);
    else if (StrEqual(attrName, "sm_tf_dispenser_max_metal"))
    {
        if (g_PlayerProfiles[target].dispenser.maxMetal <= 0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%d", g_PlayerProfiles[target].dispenser.maxMetal);
    }
    else if (StrEqual(attrName, "sm_tf_dispenser_refill_time"))
        Format(out, maxlen, "%.2gs", g_PlayerProfiles[target].dispenser.refillTime);
    else if (StrEqual(attrName, "sm_tf_dispenser_heal_rate"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].dispenser.healRate);
    else if (StrEqual(attrName, "sm_tf_dispenser_health"))
    {
        if (g_PlayerProfiles[target].dispenser.health <= 0.0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%.0f", g_PlayerProfiles[target].dispenser.health);
    }
    else if (StrEqual(attrName, "sm_tf_dispenser_build_speed"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].dispenser.buildSpeed);
    else if (StrEqual(attrName, "sm_tf_teleporter_recharge"))
    {
        if (g_PlayerProfiles[target].teleporter.rechargeTime <= 0.0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%.2gs", g_PlayerProfiles[target].teleporter.rechargeTime);
    }
    else if (StrEqual(attrName, "sm_tf_teleporter_health"))
    {
        if (g_PlayerProfiles[target].teleporter.health <= 0.0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%.0f", g_PlayerProfiles[target].teleporter.health);
    }
    else if (StrEqual(attrName, "sm_tf_teleporter_build_speed"))
        Format(out, maxlen, "%.2gx", g_PlayerProfiles[target].teleporter.buildSpeed);
    else if (StrEqual(attrName, "sm_tf_sentry_build_cost"))
    {
        if (g_PlayerProfiles[target].economy.sentryBuildCost == BUILD_COST_UNSET) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%d", g_PlayerProfiles[target].economy.sentryBuildCost);
    }
    else if (StrEqual(attrName, "sm_tf_dispenser_build_cost"))
    {
        if (g_PlayerProfiles[target].economy.dispenserBuildCost == BUILD_COST_UNSET) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%d", g_PlayerProfiles[target].economy.dispenserBuildCost);
    }
    else if (StrEqual(attrName, "sm_tf_teleporter_build_cost"))
    {
        if (g_PlayerProfiles[target].economy.teleporterBuildCost == BUILD_COST_UNSET) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%d", g_PlayerProfiles[target].economy.teleporterBuildCost);
    }
    else if (StrEqual(attrName, "sm_tf_upgrade_metal_required"))
    {
        if (g_PlayerProfiles[target].economy.upgradeMetalRequired <= 0) strcopy(out, maxlen, "Default");
        else Format(out, maxlen, "%d", g_PlayerProfiles[target].economy.upgradeMetalRequired);
    }
    else
    {
        strcopy(out, maxlen, "?");
    }
}

bool GetProfileAttrBool(int target, const char[] attrName)
{
    if (target <= 0 || target > MaxClients)
    {
        return false;
    }

    if (StrEqual(attrName, "sm_tf_sentry_target_disguised"))
        return g_PlayerProfiles[target].sentry.targetDisguised;
    if (StrEqual(attrName, "sm_tf_sentry_target_cloaked"))
        return g_PlayerProfiles[target].sentry.targetCloaked;
    if (StrEqual(attrName, "sm_tf_sentry_can_target"))
        return g_PlayerProfiles[target].sentry.canTarget;
    return false;
}

void ApplyProfileAttrValue(int target, const char[] attrName, const char[] rawValue)
{
    if (target <= 0 || target > MaxClients)
    {
        return;
    }

    float fVal = StringToFloat(rawValue);
    int iVal = StringToInt(rawValue);
    bool restoreHealth = false;

    if (StrEqual(attrName, "sm_tf_sentry_range"))
        g_PlayerProfiles[target].sentry.range = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_sentry_health"))
    {
        g_PlayerProfiles[target].sentry.health = (fVal > 0.0) ? fVal : -1.0;
        restoreHealth = (fVal <= 0.0);
    }
    else if (StrEqual(attrName, "sm_tf_sentry_damage"))
        g_PlayerProfiles[target].sentry.damage = (fVal >= 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_sentry_firerate"))
        g_PlayerProfiles[target].sentry.firerate = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_sentry_build_speed"))
        g_PlayerProfiles[target].sentry.buildSpeed = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_sentry_target_disguised"))
        g_PlayerProfiles[target].sentry.targetDisguised = (iVal != 0);
    else if (StrEqual(attrName, "sm_tf_sentry_target_cloaked"))
        g_PlayerProfiles[target].sentry.targetCloaked = (iVal != 0);
    else if (StrEqual(attrName, "sm_tf_sentry_can_target"))
        g_PlayerProfiles[target].sentry.canTarget = (iVal != 0);
    else if (StrEqual(attrName, "sm_tf_dispenser_range"))
        g_PlayerProfiles[target].dispenser.range = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_dispenser_max_metal"))
    {
        g_PlayerProfiles[target].dispenser.maxMetal = (iVal > 0) ? iVal : -1;
        restoreHealth = (iVal <= 0);
    }
    else if (StrEqual(attrName, "sm_tf_dispenser_refill_time"))
        g_PlayerProfiles[target].dispenser.refillTime = (fVal > 0.0) ? fVal : 6.0;
    else if (StrEqual(attrName, "sm_tf_dispenser_heal_rate"))
        g_PlayerProfiles[target].dispenser.healRate = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_dispenser_health"))
    {
        g_PlayerProfiles[target].dispenser.health = (fVal > 0.0) ? fVal : -1.0;
        restoreHealth = (fVal <= 0.0);
    }
    else if (StrEqual(attrName, "sm_tf_dispenser_build_speed"))
        g_PlayerProfiles[target].dispenser.buildSpeed = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_teleporter_recharge"))
        g_PlayerProfiles[target].teleporter.rechargeTime = (fVal > 0.0) ? fVal : -1.0;
    else if (StrEqual(attrName, "sm_tf_teleporter_health"))
    {
        g_PlayerProfiles[target].teleporter.health = (fVal > 0.0) ? fVal : -1.0;
        restoreHealth = (fVal <= 0.0);
    }
    else if (StrEqual(attrName, "sm_tf_teleporter_build_speed"))
        g_PlayerProfiles[target].teleporter.buildSpeed = (fVal > 0.0) ? fVal : 1.0;
    else if (StrEqual(attrName, "sm_tf_sentry_build_cost"))
        g_PlayerProfiles[target].economy.sentryBuildCost = iVal;
    else if (StrEqual(attrName, "sm_tf_dispenser_build_cost"))
        g_PlayerProfiles[target].economy.dispenserBuildCost = iVal;
    else if (StrEqual(attrName, "sm_tf_teleporter_build_cost"))
        g_PlayerProfiles[target].economy.teleporterBuildCost = iVal;
    else if (StrEqual(attrName, "sm_tf_upgrade_metal_required"))
    {
        g_PlayerProfiles[target].economy.upgradeMetalRequired = (iVal > 0) ? iVal : -1;
        restoreHealth = (iVal <= 0);
    }

    RefreshPlayerBuildings(target, restoreHealth);
}

void AddProfileAttrItem(Menu menu, const char[] attrName, int client)
{
    char label[64];
    GetConVarLabel(attrName, label, sizeof(label), client);

    int preview = GetAdminPreviewTarget(client);
    char display[128];

    if (IsBoolConVar(attrName))
    {
        if (preview > 0)
        {
            char state[16];
            Format(state, sizeof(state), "%T", GetProfileAttrBool(preview, attrName) ? "Toggle On" : "Toggle Off", client);
            Format(display, sizeof(display), "%s: %s", label, state);
        }
        else
        {
            Format(display, sizeof(display), "%s: Toggle", label);
        }
    }
    else
    {
        char value[32];
        FormatProfileAttrValue(preview, attrName, value, sizeof(value));
        Format(display, sizeof(display), "%s = %s", label, value);
    }

    menu.AddItem(attrName, display);
}

// Maps each editable attribute key to a friendly label shown in the menu.
void GetConVarLabel(const char[] cvarName, char[] out, int maxlen, int client = LANG_SERVER)
{
    char key[32];

    if (StrEqual(cvarName, "sm_tf_sentry_build_speed")
        || StrEqual(cvarName, "sm_tf_dispenser_build_speed")
        || StrEqual(cvarName, "sm_tf_teleporter_build_speed"))
    {
        strcopy(out, maxlen, "Build speed");
        return;
    }

    if (StrEqual(cvarName, "sm_tf_sentry_range") || StrEqual(cvarName, "sm_tf_dispenser_range"))
        strcopy(key, sizeof(key), "Attr Range");
    else if (StrEqual(cvarName, "sm_tf_sentry_health") || StrEqual(cvarName, "sm_tf_dispenser_health")
        || StrEqual(cvarName, "sm_tf_teleporter_health"))
        strcopy(key, sizeof(key), "Attr Health");
    else if (StrEqual(cvarName, "sm_tf_sentry_knockback"))
        strcopy(key, sizeof(key), "Attr Knockback");
    else if (StrEqual(cvarName, "sm_tf_sentry_damage"))
        strcopy(key, sizeof(key), "Attr Damage");
    else if (StrEqual(cvarName, "sm_tf_sentry_firerate"))
        strcopy(key, sizeof(key), "Attr Fire Rate");
    else if (StrEqual(cvarName, "sm_tf_sentry_target_disguised"))
        strcopy(key, sizeof(key), "Attr Target Disguised");
    else if (StrEqual(cvarName, "sm_tf_sentry_target_cloaked"))
        strcopy(key, sizeof(key), "Attr Target Cloaked");
    else if (StrEqual(cvarName, "sm_tf_sentry_can_target"))
        strcopy(key, sizeof(key), "Attr Can Target");
    else if (StrEqual(cvarName, "sm_tf_dispenser_max_metal"))
        strcopy(key, sizeof(key), "Attr Max Metal");
    else if (StrEqual(cvarName, "sm_tf_dispenser_refill_time"))
        strcopy(key, sizeof(key), "Attr Refill Time");
    else if (StrEqual(cvarName, "sm_tf_dispenser_heal_rate"))
        strcopy(key, sizeof(key), "Attr Heal Rate");
    else if (StrEqual(cvarName, "sm_tf_teleporter_recharge"))
        strcopy(key, sizeof(key), "Attr Recharge");
    else if (StrEqual(cvarName, "sm_tf_sentry_build_cost"))
        strcopy(key, sizeof(key), "Attr Cost Sentry");
    else if (StrEqual(cvarName, "sm_tf_dispenser_build_cost"))
        strcopy(key, sizeof(key), "Attr Cost Dispenser");
    else if (StrEqual(cvarName, "sm_tf_teleporter_build_cost"))
        strcopy(key, sizeof(key), "Attr Cost Teleporter");
    else if (StrEqual(cvarName, "sm_tf_upgrade_cost_value"))
        strcopy(key, sizeof(key), "Attr Upgrade Cost");
    else if (StrEqual(cvarName, "sm_tf_upgrade_metal_required"))
        strcopy(key, sizeof(key), "Attr Upgrade Metal");
    else
    {
        strcopy(out, maxlen, cvarName);
        return;
    }

    Format(out, maxlen, "%T", key, client);
}

// SourceMod menus can't take free text, so each attribute gets a curated value list.
void PromptConVarEdit(int client, const char[] cvarName)
{
    Menu menu = new Menu(MenuHandler_Edit);

    char label[64];
    GetConVarLabel(cvarName, label, sizeof(label), client);

    char title[256];
    if (IsHealthConVar(cvarName))
    {
        Format(title, sizeof(title), "Set %s for %s\n(level 1 base, +20%% per level above it)", label, g_szAdminTargetLabel[client]);
    }
    else
    {
        Format(title, sizeof(title), "Set %s for %s", label, g_szAdminTargetLabel[client]);
    }
    menu.SetTitle(title);

    char values[8][16];
    int count = GetConVarValueChoices(cvarName, values);

    char info[96], display[32];
    for (int i = 0; i < count; i++)
    {
        Format(info, sizeof(info), "%s|%s", cvarName, values[i]);
        if ((IsHealthConVar(cvarName) || StrEqual(cvarName, "sm_tf_dispenser_max_metal")
            || StrEqual(cvarName, "sm_tf_teleporter_recharge") || StrEqual(cvarName, "sm_tf_upgrade_metal_required"))
            && StrEqual(values[i], "0"))
        {
            strcopy(display, sizeof(display), "Default");
        }
        else if ((StrEqual(cvarName, "sm_tf_sentry_build_cost")
            || StrEqual(cvarName, "sm_tf_dispenser_build_cost")
            || StrEqual(cvarName, "sm_tf_teleporter_build_cost"))
            && StrEqual(values[i], "-1"))
        {
            strcopy(display, sizeof(display), "Default");
        }
        else if (StrEqual(cvarName, "sm_tf_sentry_build_speed")
            || StrEqual(cvarName, "sm_tf_dispenser_build_speed")
            || StrEqual(cvarName, "sm_tf_teleporter_build_speed"))
        {
            Format(display, sizeof(display), "%sx%s", values[i], StrEqual(values[i], "25.0") ? " (Near-Instant)" : "");
        }
        else
        {
            strcopy(display, sizeof(display), values[i]);
        }
        menu.AddItem(info, display);
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

bool IsHealthConVar(const char[] cvarName)
{
    return StrEqual(cvarName, "sm_tf_sentry_health")
        || StrEqual(cvarName, "sm_tf_dispenser_health")
        || StrEqual(cvarName, "sm_tf_teleporter_health");
}

// Toggles that flip in place from the category menu instead of opening a value submenu.
bool IsBoolConVar(const char[] cvarName)
{
    return StrEqual(cvarName, "sm_tf_sentry_target_disguised")
        || StrEqual(cvarName, "sm_tf_sentry_target_cloaked")
        || StrEqual(cvarName, "sm_tf_sentry_can_target");
}

// The category an attribute belongs to, so edits/toggles return to the same category menu.
void GetCvarCategory(const char[] cvarName, char[] out, int maxlen)
{
    if (StrEqual(cvarName, "sm_tf_sentry_build_cost")
        || StrEqual(cvarName, "sm_tf_dispenser_build_cost")
        || StrEqual(cvarName, "sm_tf_teleporter_build_cost")
        || StrEqual(cvarName, "sm_tf_upgrade_metal_required"))
    {
        strcopy(out, maxlen, "economy");
    }
    else if (StrContains(cvarName, "sm_tf_sentry_") == 0)
        strcopy(out, maxlen, "sentry");
    else if (StrContains(cvarName, "sm_tf_dispenser_") == 0)
        strcopy(out, maxlen, "dispenser");
    else if (StrContains(cvarName, "sm_tf_teleporter_") == 0)
        strcopy(out, maxlen, "teleporter");
    else
        strcopy(out, maxlen, "");
}

// Classified by name so each attribute only offers values that make sense for it.
int GetConVarValueChoices(const char[] cvarName, char[][] out)
{
    if (IsHealthConVar(cvarName))
    {
        return FillChoices(out, "0", "150", "200", "300", "450", "600", "1000", "");
    }

    if (StrEqual(cvarName, "sm_tf_sentry_build_speed")
        || StrEqual(cvarName, "sm_tf_dispenser_build_speed")
        || StrEqual(cvarName, "sm_tf_teleporter_build_speed"))
    {
        return FillChoices(out, "0.5", "1.0", "1.5", "2.0", "3.0", "5.0", "10.0", "25.0");
    }

    if (StrEqual(cvarName, "sm_tf_sentry_firerate"))
    {
        return FillChoices(out, "0.5", "0.75", "1.0", "1.5", "2.0", "3.0", "5.0", "");
    }

    if (StrEqual(cvarName, "sm_tf_dispenser_max_metal"))
    {
        return FillChoices(out, "0", "200", "300", "400", "500", "600", "", "");
    }

    if (StrEqual(cvarName, "sm_tf_teleporter_recharge"))
    {
        return FillChoices(out, "0", "1", "3", "5", "7", "10", "", "");
    }

    // Seconds between metal regenerations (default 6.0), not a multiplier. Lower = faster.
    if (StrEqual(cvarName, "sm_tf_dispenser_refill_time"))
    {
        return FillChoices(out, "0.5", "1", "2", "3", "6", "10", "", "");
    }

    // -1, not 0, is the default here: 0 builds for free.
    if (StrEqual(cvarName, "sm_tf_sentry_build_cost")
        || StrEqual(cvarName, "sm_tf_dispenser_build_cost")
        || StrEqual(cvarName, "sm_tf_teleporter_build_cost"))
    {
        return FillChoices(out, "-1", "0", "50", "75", "100", "130", "200", "");
    }

    if (StrEqual(cvarName, "sm_tf_upgrade_cost_value"))
    {
        return FillChoices(out, "0", "10", "25", "50", "75", "100", "", "");
    }

    if (StrEqual(cvarName, "sm_tf_upgrade_metal_required"))
    {
        return FillChoices(out, "0", "50", "100", "150", "200", "300", "400", "");
    }

    // Everything else is a multiplier, centered on 1.0.
    return FillChoices(out, "0.5", "0.75", "1.0", "1.25", "1.5", "2.0", "3.0", "");
}

// An empty string terminates the list, so callers can pass fewer than 8 without a count argument.
int FillChoices(char[][] out, const char[] v0, const char[] v1, const char[] v2, const char[] v3,
    const char[] v4, const char[] v5, const char[] v6, const char[] v7)
{
    char temp[8][16];
    strcopy(temp[0], sizeof(temp[]), v0);
    strcopy(temp[1], sizeof(temp[]), v1);
    strcopy(temp[2], sizeof(temp[]), v2);
    strcopy(temp[3], sizeof(temp[]), v3);
    strcopy(temp[4], sizeof(temp[]), v4);
    strcopy(temp[5], sizeof(temp[]), v5);
    strcopy(temp[6], sizeof(temp[]), v6);
    strcopy(temp[7], sizeof(temp[]), v7);

    int count = 0;
    for (int i = 0; i < 8; i++)
    {
        if (temp[i][0] == '\0')
        {
            break;
        }
        strcopy(out[count], 16, temp[i]);
        count++;
    }

    return count;
}

// =========================================================================================================
// Helpers: Detours
// =========================================================================================================

// Each detour degrades independently: a signature that stops matching after a game update disables
// only its own feature, leaving the netprop-based attributes working.
void SetupBuildingDetours()
{
    GameData gd = new GameData(GAMEDATA_FILE);
    if (gd == null)
    {
        LogError("Gamedata '%s.txt' not found. Dispenser and sentry range multipliers disabled.", GAMEDATA_FILE);
        return;
    }

    SetupDispenserRadiusDetour(gd);
    SetupSentryRangeDetour(gd);
    SetupDispenserHealRateDetour(gd);
    SetupDispenserRefillDetour(gd);
    SetupTeleporterThinkDetour(gd);
    SetupSetHealthCall(gd);

    g_iTotalTimeOffset = gd.GetOffset("CBaseObject::m_flTotalTime");
    g_iStartTimeOffset = gd.GetOffset("CBaseObject::m_flStartTime");

    delete gd;
}

void SetupSetHealthCall(GameData gd)
{
    StartPrepSDKCall(SDKCall_Entity);
    if (!PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CBaseObject::SetHealth"))
    {
        LogError("Signature 'CBaseObject::SetHealth' not found in gamedata. Custom building health falls back to netprops (drops on first hit).");
        return;
    }
    PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
    g_hSetHealth = EndPrepSDKCall();
    if (g_hSetHealth == null)
    {
        LogError("Failed to prepare the CBaseObject::SetHealth SDKCall. Custom building health falls back to netprops (drops on first hit).");
    }
}

void HookSentryVirtuals(int sentry)
{
    if (!IsValidEntity(sentry))
    {
        return;
    }

    if (g_hSentryStudioAdvanceHook != null)
    {
        g_hSentryStudioAdvanceHook.HookEntity(Hook_Post, sentry, Hook_SentryStudioFrameAdvance);
    }
}

void HookDispenserVirtuals(int dispenser)
{
    if (!IsValidEntity(dispenser))
    {
        return;
    }

    if (g_hDispenserRadiusHook != null)
    {
        g_hDispenserRadiusHook.HookEntity(Hook_Post, dispenser, Hook_GetDispenserRadius);
    }
    if (g_hDispenserHealRateHook != null)
    {
        g_hDispenserHealRateHook.HookEntity(Hook_Post, dispenser, Hook_GetHealRate);
    }
    if (g_hDispenserRefillHook != null)
    {
        g_hDispenserRefillHook.HookEntity(Hook_Post, dispenser, Hook_RefillThink);
    }
}

void SetupDispenserRadiusDetour(GameData gd)
{
    g_hDispenserRadiusHook = DynamicHook.FromConf(gd, "CObjectDispenser::GetDispenserRadius_Virtual");
    if (g_hDispenserRadiusHook != null)
    {
        int ent = -1;
        while ((ent = FindEntityByClassname(ent, "obj_dispenser")) != -1)
        {
            g_hDispenserRadiusHook.HookEntity(Hook_Post, ent, Hook_GetDispenserRadius);
        }
        return;
    }

    g_hDispenserRadiusDetour = DynamicDetour.FromConf(gd, "CObjectDispenser::GetDispenserRadius");
    if (g_hDispenserRadiusDetour == null)
    {
        LogError("Signature 'CObjectDispenser::GetDispenserRadius' not found in gamedata. Dispenser range multiplier disabled.");
        return;
    }

    if (!g_hDispenserRadiusDetour.Enable(Hook_Post, Detour_GetDispenserRadius))
    {
        LogError("Failed to enable the GetDispenserRadius detour. Dispenser range multiplier disabled.");
        delete g_hDispenserRadiusDetour;
        g_hDispenserRadiusDetour = null;
    }
}

// PRE, not post: SentryThink writes m_flSentryRange and calls SentryRotate/Attack (which call FindTarget)
// within the same think, so hooking the think afterwards is both too late and undone on the next one.
void SetupSentryRangeDetour(GameData gd)
{
    g_iSentryRangeOffset = gd.GetOffset("CObjectSentrygun::m_flSentryRange");
    g_iSentryNextAttackOffset = gd.GetOffset("CObjectSentrygun::m_flNextAttack");
    if (g_iSentryRangeOffset <= 0)
    {
        LogError("Offset 'CObjectSentrygun::m_flSentryRange' missing in gamedata. Sentry range multiplier disabled.");
        g_iSentryRangeOffset = -1;
    }

    // Derive m_flInvisibility's absolute entity offset from m_Shared's base (m_nPlayerCond SendProp minus
    // its in-Shared offset) plus m_flInvisibility's in-Shared offset. Missing gamedata disables cloak only.
    int invisInShared = gd.GetOffset("CTFPlayerShared::m_flInvisibility");
    int condInShared = gd.GetOffset("CTFPlayerShared::m_nPlayerCond_offset");
    int condAbs = FindSendPropInfo("CTFPlayer", "m_nPlayerCond");
    if (invisInShared > 0 && condInShared > 0 && condAbs > 0)
    {
        g_iInvisibilityOffset = (condAbs - condInShared) + invisInShared;
    }
    else
    {
        LogError("Could not derive m_flInvisibility offset (gamedata/netprop missing). Sentry cloak detection disabled.");
        g_iInvisibilityOffset = -1;
    }

    // Prefer pure virtual DynamicHook on CObjectSentrygun::StudioFrameAdvance (slot 201),
    // which both Attack() and SentryRotate() call right after SentryThink resets m_flSentryRange
    // and right before FindTarget()/Fire() -- avoids all x64 DynamicDetour heap corruption bugs.
    g_hSentryStudioAdvanceHook = DynamicHook.FromConf(gd, "CObjectSentrygun::StudioFrameAdvance_Virtual");
    if (g_hSentryStudioAdvanceHook != null)
    {
        int ent = -1;
        while ((ent = FindEntityByClassname(ent, "obj_sentrygun")) != -1)
        {
            g_hSentryStudioAdvanceHook.HookEntity(Hook_Post, ent, Hook_SentryStudioFrameAdvance);
        }
        return;
    }

    // Prefer void-returning Attack + SentryRotate detours (Windows x64 safe: avoids SM 1.12.0.7265
    // DHooks x64 bug that clobbers RAX on bool/int-returning DynamicDetours like FindTarget).
    g_hSentryAttackDetour = DynamicDetour.FromConf(gd, "CObjectSentrygun::Attack");
    g_hSentryRotateDetour = DynamicDetour.FromConf(gd, "CObjectSentrygun::SentryRotate");
    if (g_hSentryAttackDetour != null && g_hSentryRotateDetour != null)
    {
        bool ok = g_hSentryAttackDetour.Enable(Hook_Pre, Detour_SentryAttack_Pre)
            && g_hSentryAttackDetour.Enable(Hook_Post, Detour_SentryAttack_Post)
            && g_hSentryRotateDetour.Enable(Hook_Pre, Detour_SentryRotate_Pre)
            && g_hSentryRotateDetour.Enable(Hook_Post, Detour_SentryRotate_Post);
        if (ok)
        {
            return;
        }
        LogError("Failed to enable Attack/SentryRotate detours; falling back to FindTarget.");
        delete g_hSentryAttackDetour;
        delete g_hSentryRotateDetour;
        g_hSentryAttackDetour = null;
        g_hSentryRotateDetour = null;
    }
    else
    {
        delete g_hSentryAttackDetour;
        delete g_hSentryRotateDetour;
        g_hSentryAttackDetour = null;
        g_hSentryRotateDetour = null;
    }

    if (g_iSentryRangeOffset <= 0)
    {
        return;
    }

    g_hSentryFindTargetDetour = DynamicDetour.FromConf(gd, "CObjectSentrygun::FindTarget");
    if (g_hSentryFindTargetDetour == null)
    {
        LogError("Signature 'CObjectSentrygun::FindTarget' not found in gamedata. Sentry range multiplier disabled.");
        g_iSentryRangeOffset = -1;
        return;
    }

    if (!g_hSentryFindTargetDetour.Enable(Hook_Pre, Detour_FindTarget))
    {
        LogError("Failed to enable the FindTarget detour. Sentry range multiplier disabled.");
        delete g_hSentryFindTargetDetour;
        g_hSentryFindTargetDetour = null;
        g_iSentryRangeOffset = -1;
        return;
    }

    // Spy detection reveals enemy spies in the PRE and undoes it in the POST, so the same detour needs
    // both phases. Range scaling only uses the PRE; a failed POST enable just disables spy detection.
    if (!g_hSentryFindTargetDetour.Enable(Hook_Post, Detour_FindTarget_Post))
    {
        LogError("Failed to enable the FindTarget post-detour. Sentry spy detection disabled.");
    }
}

void SetupDispenserHealRateDetour(GameData gd)
{
    g_hDispenserHealRateHook = DynamicHook.FromConf(gd, "CObjectDispenser::GetHealRate_Virtual");
    if (g_hDispenserHealRateHook != null)
    {
        int ent = -1;
        while ((ent = FindEntityByClassname(ent, "obj_dispenser")) != -1)
        {
            g_hDispenserHealRateHook.HookEntity(Hook_Post, ent, Hook_GetHealRate);
        }
        return;
    }

    g_hDispenserHealRateDetour = DynamicDetour.FromConf(gd, "CObjectDispenser::GetHealRate");
    if (g_hDispenserHealRateDetour == null)
    {
        LogError("Signature 'CObjectDispenser::GetHealRate' not found in gamedata. Dispenser heal-rate multiplier disabled.");
        return;
    }

    if (!g_hDispenserHealRateDetour.Enable(Hook_Post, Detour_GetHealRate))
    {
        LogError("Failed to enable the GetHealRate detour. Dispenser heal-rate multiplier disabled.");
        delete g_hDispenserHealRateDetour;
        g_hDispenserHealRateDetour = null;
    }
}

void SetupDispenserRefillDetour(GameData gd)
{
    g_hDispenserRefillHook = DynamicHook.FromConf(gd, "CObjectDispenser::RefillThink_Virtual");
    if (g_hDispenserRefillHook != null)
    {
        int ent = -1;
        while ((ent = FindEntityByClassname(ent, "obj_dispenser")) != -1)
        {
            g_hDispenserRefillHook.HookEntity(Hook_Post, ent, Hook_RefillThink);
        }
    }
    else
    {
        g_hDispenserRefillDetour = DynamicDetour.FromConf(gd, "CObjectDispenser::RefillThink");
        if (g_hDispenserRefillDetour == null)
        {
            LogError("Signature 'CObjectDispenser::RefillThink' not found in gamedata. Dispenser max-metal above 400 disabled.");
            return;
        }

        if (!g_hDispenserRefillDetour.Enable(Hook_Post, Detour_RefillThink))
        {
            LogError("Failed to enable the RefillThink detour. Dispenser max-metal above 400 disabled.");
            delete g_hDispenserRefillDetour;
            g_hDispenserRefillDetour = null;
            return;
        }
    }

    // Prefer CBaseEntity::SetNextThink SDKCall (64-bit safe) when present in gamedata.
    StartPrepSDKCall(SDKCall_Entity);
    if (PrepSDKCall_SetFromConf(gd, SDKConf_Signature, "CBaseEntity::SetNextThink"))
    {
        PrepSDKCall_AddParameter(SDKType_Float, SDKPass_Plain);
        PrepSDKCall_AddParameter(SDKType_String, SDKPass_Pointer);
        g_hSetNextThink = EndPrepSDKCall();
    }

    if (g_hSetNextThink != null)
    {
        return;
    }

    // Fallback for 32-bit builds without a CBaseEntity::SetNextThink signature.
    g_iThinkFuncsOffset = gd.GetOffset("CBaseEntity::m_aThinkFunctions");
    g_iThinkFuncsCountOffset = gd.GetOffset("CBaseEntity::m_aThinkFunctionsCount");
    if (g_iThinkFuncsOffset <= 0 || g_iThinkFuncsCountOffset <= 0)
    {
        LogError("Offsets 'CBaseEntity::m_aThinkFunctions[Count]' missing in gamedata. Dispenser refill time disabled.");
        g_iThinkFuncsOffset = -1;
        g_iThinkFuncsCountOffset = -1;
    }
}

void SetupTeleporterThinkDetour(GameData gd)
{
    // On Windows x64 (where g_hSentryStudioAdvanceHook is active), teleporter recharge is handled
    // in OnGameFrame with zero DynamicDetours to avoid SM 1.13 x64 CDetour heap corruption.
    if (g_hSentryStudioAdvanceHook != null)
    {
        return;
    }

    g_hTeleporterThinkDetour = DynamicDetour.FromConf(gd, "CObjectTeleporter::TeleporterThink");
    if (g_hTeleporterThinkDetour == null)
    {
        LogError("Signature 'CObjectTeleporter::TeleporterThink' not found in gamedata. Teleporter recharge time disabled.");
        return;
    }

    if (!g_hTeleporterThinkDetour.Enable(Hook_Post, Detour_TeleporterThink))
    {
        LogError("Failed to enable the TeleporterThink detour. Teleporter recharge time disabled.");
        delete g_hTeleporterThinkDetour;
        g_hTeleporterThinkDetour = null;
    }
}

void StartBuildingSpeedTracker(int building, int builder)
{
    if (g_iTotalTimeOffset <= 0 || g_iStartTimeOffset <= 0)
    {
        return;
    }

    if (building <= 0 || building >= sizeof(g_bTrackingBuildSpeed) || g_bTrackingBuildSpeed[building])
    {
        return;
    }

    if (!IsValidEntity(building) || !HasEntProp(building, Prop_Send, "m_bBuilding"))
    {
        return;
    }

    if (GetEntProp(building, Prop_Send, "m_bBuilding") == 0)
    {
        return;
    }

    int objType = GetObjectType(building);
    float speed = ResolveBuildSpeed(builder, objType);
    if (speed <= 0.0 || speed == 1.0)
    {
        return;
    }

    g_bTrackingBuildSpeed[building] = true;

    DataPack pack = new DataPack();
    pack.WriteCell(EntIndexToEntRef(building));
    pack.WriteCell(GetClientUserId(builder));
    pack.WriteFloat(-1.0); // lastAppliedTotal
    pack.WriteFloat(1.0);  // lastAppliedSpeed
    RequestFrame(Frame_TrackBuildSpeed, pack);
}

public void Frame_TrackBuildSpeed(DataPack pack)
{
    pack.Reset();
    int entRef = pack.ReadCell();
    int builderUserId = pack.ReadCell();
    float lastAppliedTotal = pack.ReadFloat();
    float lastAppliedSpeed = pack.ReadFloat();

    int building = EntRefToEntIndex(entRef);
    int builder = GetClientOfUserId(builderUserId);

    if (building == INVALID_ENT_REFERENCE || !IsValidEntity(building) || building >= sizeof(g_bTrackingBuildSpeed))
    {
        delete pack;
        return;
    }

    if (GetEntProp(building, Prop_Send, "m_bBuilding") == 0)
    {
        g_bTrackingBuildSpeed[building] = false;
        delete pack;
        return;
    }

    int objType = GetObjectType(building);
    float speed = ResolveBuildSpeed(builder, objType);
    if (speed <= 0.0)
    {
        speed = 1.0;
    }

    float curTotal = GetEntDataFloat(building, g_iTotalTimeOffset);
    float startTime = GetEntDataFloat(building, g_iStartTimeOffset);
    float now = GetGameTime();

    bool engineReset = (lastAppliedTotal < 0.0 || FloatAbs(curTotal - lastAppliedTotal) > 0.002);
    bool speedChanged = (FloatAbs(speed - lastAppliedSpeed) > 0.001);

    if (curTotal > 0.01 && (engineReset || speedChanged))
    {
        float pct = (now - startTime) / curTotal;
        if (pct < 0.0) pct = 0.0;
        if (pct > 0.999) pct = 0.999;

        // If the engine just wrote a fresh unscaled total (initial placement or wrench boost),
        // scale from curTotal directly; if only the admin's speed changed, undo lastAppliedSpeed first.
        float rawTotal = engineReset ? curTotal : (curTotal * lastAppliedSpeed);
        float newTotal = rawTotal / speed;
        if (newTotal < 0.1)
        {
            newTotal = 0.1;
        }

        float newStart = now - pct * newTotal;

        SetEntDataFloat(building, g_iTotalTimeOffset, newTotal);
        SetEntDataFloat(building, g_iTotalTimeOffset + 4, newTotal);
        SetEntDataFloat(building, g_iStartTimeOffset, newStart);

        if (HasEntProp(building, Prop_Send, "m_flPlaybackRate"))
        {
            float rate = speed;
            if (rate > 10.0) rate = 10.0;
            SetEntPropFloat(building, Prop_Send, "m_flPlaybackRate", rate);
        }

        lastAppliedTotal = newTotal;
        lastAppliedSpeed = speed;
    }

    pack.Reset();
    pack.WriteCell(entRef);
    pack.WriteCell(builderUserId);
    pack.WriteFloat(lastAppliedTotal);
    pack.WriteFloat(lastAppliedSpeed);
    RequestFrame(Frame_TrackBuildSpeed, pack);
}

public MRESReturn Hook_GetDispenserRadius(int dispenser, DHookReturn hReturn)
{
    return Detour_GetDispenserRadius(dispenser, hReturn, null);
}

public MRESReturn Detour_GetDispenserRadius(int dispenser, DHookReturn hReturn, DHookParam hParams)
{
    if (dispenser < 0 || dispenser >= sizeof(g_flDispenserRangeMult))
    {
        return MRES_Ignored;
    }

    float mult = g_flDispenserRangeMult[dispenser];
    if (mult == 1.0 || mult <= 0.0)
    {
        return MRES_Ignored;
    }

    float radius = hReturn.Value;
    hReturn.Value = radius * mult;
    return MRES_Supercede;
}

void ScaleSentryRange(int sentry)
{
    if (g_iSentryRangeOffset < 0 || sentry < 0 || sentry >= sizeof(g_flSentryRangeMult))
    {
        return;
    }

    float mult = g_flSentryRangeMult[sentry];
    if (mult != 1.0 && mult > 0.0)
    {
        float range = GetEntDataFloat(sentry, g_iSentryRangeOffset);
        if (range > 0.0)
        {
            SetEntDataFloat(sentry, g_iSentryRangeOffset, range * mult);
        }
    }
}

public void Frame_RestoreRevealedSpies()
{
    RestoreRevealedSpies();
}

public MRESReturn Hook_SentryStudioFrameAdvance(int sentry)
{
    if (sentry < 0 || sentry >= sizeof(g_flSentryRangeMult))
    {
        return MRES_Ignored;
    }

    if (sentry < sizeof(g_bSentryCanTarget) && !g_bSentryCanTarget[sentry])
    {
        if (g_iSentryRangeOffset >= 0)
        {
            SetEntDataFloat(sentry, g_iSentryRangeOffset, 0.0);
        }
        return MRES_Ignored;
    }

    ScaleSentryRange(sentry);
    if ((sentry < sizeof(g_bSentryTargetDisguised) && g_bSentryTargetDisguised[sentry])
        || (sentry < sizeof(g_bSentryTargetCloaked) && g_bSentryTargetCloaked[sentry]))
    {
        RevealSpiesForSentry(sentry);
        if (g_iSpyRevealCount > 0)
        {
            RequestFrame(Frame_RestoreRevealedSpies);
        }
    }

    return MRES_Ignored;
}

public MRESReturn Detour_SentryRotate_Pre(int sentry, DHookParam hParams)
{
    if (sentry < 0 || sentry >= sizeof(g_flSentryRangeMult))
    {
        return MRES_Ignored;
    }

    if (sentry < sizeof(g_bSentryCanTarget) && !g_bSentryCanTarget[sentry])
    {
        if (g_iSentryRangeOffset >= 0)
        {
            SetEntDataFloat(sentry, g_iSentryRangeOffset, 0.0);
        }
        return MRES_Ignored;
    }

    ScaleSentryRange(sentry);
    RevealSpiesForSentry(sentry);
    return MRES_Ignored;
}

public MRESReturn Detour_SentryRotate_Post(int sentry, DHookParam hParams)
{
    RestoreRevealedSpies();
    return MRES_Ignored;
}

public MRESReturn Detour_SentryAttack_Pre(int sentry, DHookParam hParams)
{
    if (sentry < 0 || sentry >= sizeof(g_flSentryRangeMult))
    {
        return MRES_Ignored;
    }

    if (sentry < sizeof(g_bSentryCanTarget) && !g_bSentryCanTarget[sentry])
    {
        return MRES_Supercede;
    }

    ScaleSentryRange(sentry);
    if (g_iSentryNextAttackOffset >= 0)
    {
        g_flPreAttackNextAttack[sentry] = GetEntDataFloat(sentry, g_iSentryNextAttackOffset);
    }

    RevealSpiesForSentry(sentry);
    return MRES_Ignored;
}

public MRESReturn Detour_SentryAttack_Post(int sentry, DHookParam hParams)
{
    RestoreRevealedSpies();

    if (g_iSentryNextAttackOffset < 0 || sentry < 0 || sentry >= sizeof(g_flSentryFireRateMult))
    {
        return MRES_Ignored;
    }

    float mult = g_flSentryFireRateMult[sentry];
    if (mult != 1.0 && mult > 0.0)
    {
        float after = GetEntDataFloat(sentry, g_iSentryNextAttackOffset);
        if (after != g_flPreAttackNextAttack[sentry])
        {
            float now = GetGameTime();
            float delay = after - now;
            if (delay > 0.0)
            {
                float newDelay = delay / mult;
                float minDelay = GetTickInterval();
                if (newDelay < minDelay)
                {
                    newDelay = minDelay;
                }
                SetEntDataFloat(sentry, g_iSentryNextAttackOffset, now + newDelay);
            }
        }
    }

    return MRES_Ignored;
}

// Scales the value the game just computed rather than writing a fixed number, so mult_sentry_range
// and anything else the game applied survives.
public MRESReturn Detour_FindTarget(int sentry, DHookReturn hReturn, DHookParam hParams)
{
    if (sentry < 0 || sentry >= sizeof(g_flSentryRangeMult))
    {
        return MRES_Ignored;
    }

    if (sentry < sizeof(g_bSentryCanTarget) && !g_bSentryCanTarget[sentry])
    {
        // Skip the game's own search entirely so the sentry never acquires or fires at anything.
        hReturn.Value = false;
        return MRES_Supercede;
    }

    // Range scaling (independent of spy detection): scale the value SentryThink just wrote.
    ScaleSentryRange(sentry);

    RevealSpiesForSentry(sentry);
    return MRES_Ignored;
}

// Strip the hiding state from every enemy spy this sentry is allowed to see, recording what to undo so
// the post-detour restores exactly those. Only enemy spies are touched, and only for the search window.
//   - DISGUISE: ValidTargetPlayer only spares a spy whose GetDisguiseTeam() == the sentry's team, so we
//     don't touch TFCond_Disguised (which would re-trigger the 4s disguise animation on restore) -- we
//     just flip m_nDisguiseTeam to the sentry's own team for the search. Any non-matching team defeats
//     the check; using the sentry team is a safe sentinel that we overwrite back immediately.
//     (Valve stores the ENEMY team the spy imitates, so it never legitimately equals the sentry's team.)
//   - CLOAK: zero m_flInvisibility so GetPercentInvisible() falls under 0.5; restored in POST.
void RevealSpiesForSentry(int sentry)
{
    g_iSpyRevealCount = 0;

    bool doDisguised = g_bSentryTargetDisguised[sentry];
    bool doCloaked = g_bSentryTargetCloaked[sentry] && g_iInvisibilityOffset >= 0;
    if (!doDisguised && !doCloaked)
    {
        return;
    }

    int sentryTeam = GetEntProp(sentry, Prop_Send, "m_iTeamNum");

    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client) || !IsPlayerAlive(client))
        {
            continue;
        }
        if (GetClientTeam(client) == sentryTeam)
        {
            continue;
        }
        if (TF2_GetPlayerClass(client) != TFClass_Spy)
        {
            continue;
        }

        int savedDisguiseTeam = -1;
        float savedInvis = 0.0;
        bool revealed = false;

        if (doDisguised && TF2_IsPlayerInCondition(client, TFCond_Disguised))
        {
            int disguiseTeam = GetEntProp(client, Prop_Send, "m_nDisguiseTeam");
            if (disguiseTeam == sentryTeam)
            {
                savedDisguiseTeam = disguiseTeam;
                // Any value != sentryTeam defeats the GetDisguiseTeam()==GetTeamNumber() check.
                SetEntProp(client, Prop_Send, "m_nDisguiseTeam", (sentryTeam == 2) ? 3 : 2);
                revealed = true;
            }
        }

        if (doCloaked)
        {
            float invis = GetEntDataFloat(client, g_iInvisibilityOffset);
            if (invis > 0.0)
            {
                savedInvis = invis;
                SetEntDataFloat(client, g_iInvisibilityOffset, 0.0);
                revealed = true;
            }
        }

        if (revealed)
        {
            g_iSpyRevealList[g_iSpyRevealCount] = client;
            g_iSpyRevealDisguiseTeam[g_iSpyRevealCount] = savedDisguiseTeam;
            g_flSpyRevealInvis[g_iSpyRevealCount] = savedInvis;
            g_iSpyRevealCount++;
        }
    }
}

// Restore every spy the PRE-detour revealed, so their real state is unchanged for everyone else.
void RestoreRevealedSpies()
{
    for (int i = 0; i < g_iSpyRevealCount; i++)
    {
        int client = g_iSpyRevealList[i];
        if (client < 1 || client > MaxClients || !IsClientInGame(client))
        {
            continue;
        }

        if (g_iSpyRevealDisguiseTeam[i] != -1)
        {
            SetEntProp(client, Prop_Send, "m_nDisguiseTeam", g_iSpyRevealDisguiseTeam[i]);
        }

        if (g_iInvisibilityOffset >= 0 && g_flSpyRevealInvis[i] > 0.0)
        {
            SetEntDataFloat(client, g_iInvisibilityOffset, g_flSpyRevealInvis[i]);
        }
    }
    g_iSpyRevealCount = 0;
}

public MRESReturn Detour_FindTarget_Post(int sentry, DHookReturn hReturn, DHookParam hParams)
{
    RestoreRevealedSpies();
    return MRES_Ignored;
}

public MRESReturn Hook_GetHealRate(int dispenser, DHookReturn hReturn)
{
    return Detour_GetHealRate(dispenser, hReturn, null);
}

public MRESReturn Detour_GetHealRate(int dispenser, DHookReturn hReturn, DHookParam hParams)
{
    if (dispenser < 0 || dispenser >= sizeof(g_flDispenserHealRateMult))
    {
        return MRES_Ignored;
    }

    float mult = g_flDispenserHealRateMult[dispenser];
    if (mult == 1.0 || mult <= 0.0)
    {
        return MRES_Ignored;
    }

    float rate = hReturn.Value;
    hReturn.Value = rate * mult;
    return MRES_Supercede;
}

// m_flCurrentRechargeDuration also drives the spin animation (and thus sound pitch), so it moves with the
// deadline -- but only on the recompute tick, or rewriting it mid-interpolation makes pitch overflow.
public MRESReturn Detour_TeleporterThink(int teleporter, DHookParam hParams)
{
    if (teleporter < 0 || teleporter >= sizeof(g_flTeleporterRecharge))
    {
        return MRES_Ignored;
    }

    float desired = g_flTeleporterRecharge[teleporter];
    if (desired <= 0.0)
    {
        return MRES_Ignored;
    }

    if (!HasEntProp(teleporter, Prop_Send, "m_iState")
        || !HasEntProp(teleporter, Prop_Send, "m_flRechargeTime")
        || !HasEntProp(teleporter, Prop_Send, "m_flCurrentRechargeDuration")
        || !HasEntProp(teleporter, Prop_Data, "m_flLastStateChangeTime"))
    {
        return MRES_Ignored;
    }

    if (GetEntProp(teleporter, Prop_Send, "m_iState") != TELEPORTER_STATE_RECHARGING)
    {
        return MRES_Ignored;
    }

    // SetState stamps this to curtime on the recompute; a stale stamp means an idle tick to skip.
    float changed = GetEntPropFloat(teleporter, Prop_Data, "m_flLastStateChangeTime");
    if (changed != GetGameTime())
    {
        return MRES_Ignored;
    }

    // Only a send's deadline carries the fade; recover whichever it was from the deadline just written.
    float applied = GetEntPropFloat(teleporter, Prop_Send, "m_flCurrentRechargeDuration");
    float deadline = GetEntPropFloat(teleporter, Prop_Send, "m_flRechargeTime");
    float fade = (deadline - changed) - applied;
    if (fade < 0.0)
    {
        fade = 0.0;
    }

    SetEntPropFloat(teleporter, Prop_Send, "m_flRechargeTime", changed + fade + desired);
    SetEntPropFloat(teleporter, Prop_Send, "m_flCurrentRechargeDuration", desired);
    return MRES_Ignored;
}

// Post-detour: RefillThink has just topped up metal (capped at 400) and rescheduled its own
// RefillContext think to curtime+6. We raise the cap above 400 and, independently, override the 6s
// interval by rewriting that think's next tick -- both are no-ops unless the dispenser has an override.
public MRESReturn Hook_RefillThink(int dispenser)
{
    return Detour_RefillThink(dispenser, null);
}

public MRESReturn Detour_RefillThink(int dispenser, DHookParam hParams)
{
    if (dispenser < 0 || dispenser >= sizeof(g_iDispenserMaxMetal))
    {
        return MRES_Ignored;
    }

    // Max-metal cap: only raises, never clips, so a dispenser with no override keeps stock behaviour.
    int desired = g_iDispenserMaxMetal[dispenser];
    if (desired > 400 && HasEntProp(dispenser, Prop_Send, "m_iAmmoMetal"))
    {
        int current = GetEntProp(dispenser, Prop_Send, "m_iAmmoMetal");
        if (current < desired)
        {
            SetEntProp(dispenser, Prop_Send, "m_iAmmoMetal", desired);
        }
    }

    ApplyRefillInterval(dispenser);
    return MRES_Ignored;
}

// Compares a NUL-terminated C string at a raw address against expected, byte by byte, without reading
// past the first mismatch or terminator. Used to identify the "RefillContext" think entry by its context.
bool AddressStringEquals(Address addr, const char[] expected)
{
    int i = 0;
    for (;; i++)
    {
        int c = LoadFromAddress(addr + view_as<Address>(i), NumberType_Int8);
        if (expected[i] == '\0')
        {
            return c == 0;
        }
        if (c != expected[i])
        {
            return false;
        }
    }
}

// Rewrites the "RefillContext" think's next-tick so the metal regen fires at our interval instead of the
// hardcoded 6s. Called from the refill post-detour, right after the game rescheduled itself to curtime+6.
void ApplyRefillInterval(int dispenser)
{
    float seconds = g_flDispenserRefillTime[dispenser];
    if (seconds <= 0.0 || seconds == 6.0)
    {
        return;
    }

    if (g_hSetNextThink != null)
    {
        SDKCall(g_hSetNextThink, dispenser, GetGameTime() + seconds, "RefillContext");
        return;
    }

    if (g_iThinkFuncsOffset < 0 || g_iThinkFuncsCountOffset < 0)
    {
        return;
    }

    // Fallback disabled on x64 builds because GetEntData/NumberType_Int32 truncates 64-bit pointers.
    // Rely on g_hSetNextThink SDKCall when available.
    return;
}

// =========================================================================================================
// Main: Plugin Lifecycle
// =========================================================================================================

public void OnPluginStart()
{
    LoadTranslations(TRANSLATIONS_FILE);
    LoadTranslations("common.phrases");

    CreateConVar("sm_tf_buildings_version", PLUGIN_VERSION, "Plugin version.", FCVAR_NOTIFY | FCVAR_DONTRECORD);

    g_cvEnabled = CreateConVar("sm_tf_buildings_enabled", "1", "Master switch for the plugin.", _, true, 0.0, true, 1.0);
    g_cvUseCfg = CreateConVar("sm_tf_buildings_usecfg", "0", "0 = use the simple ConVar values below. 1 = use per-rank permissions from the CFG file.", _, true, 0.0, true, 1.0);
    g_cvUseWhitelist = CreateConVar("sm_tf_buildings_use_whitelist", "1", "Enforce the map whitelist.", _, true, 0.0, true, 1.0);

    CreateConVar("sm_tf_sentry_range", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.1);
    CreateConVar("sm_tf_sentry_health", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    CreateConVar("sm_tf_sentry_knockback", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.0);
    CreateConVar("sm_tf_sentry_damage", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.0);
    CreateConVar("sm_tf_sentry_firerate", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.1);
    CreateConVar("sm_tf_sentry_target_disguised", "0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.0, true, 1.0);
    CreateConVar("sm_tf_sentry_target_cloaked", "0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.0, true, 1.0);
    CreateConVar("sm_tf_sentry_can_target", "1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.0, true, 1.0);
    g_cvSentryStartDisabled = CreateConVar("sm_tf_sentry_start_disabled", "0", "1 = sentries are built with targeting off; the owner turns it on with sm_togglesentrytarget. Has no effect while targeting is disabled.", _, true, 0.0, true, 1.0);

    CreateConVar("sm_tf_dispenser_range", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.1);
    CreateConVar("sm_tf_dispenser_max_metal", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    CreateConVar("sm_tf_dispenser_refill_time", "6.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.1);
    CreateConVar("sm_tf_dispenser_heal_rate", "1.0", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, 0.1);
    CreateConVar("sm_tf_dispenser_health", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);

    CreateConVar("sm_tf_teleporter_recharge", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    CreateConVar("sm_tf_teleporter_health", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);

    CreateConVar("sm_tf_sentry_build_cost", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    CreateConVar("sm_tf_dispenser_build_cost", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    CreateConVar("sm_tf_teleporter_build_cost", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);
    g_cvUpgradeCostValue = CreateConVar("sm_tf_upgrade_cost_value", "-1", "Metal per wrench hit to upgrade a building in normal play (-1 = game default 25). Doubled during setup, like vanilla.", _, true, -1.0);
    g_cvUpgradeCostValue.AddChangeHook(OnUpgradeCostChanged);
    CreateConVar("sm_tf_upgrade_metal_required", "-1", "Legacy ConVar (attributes are now per-player via sm_buildings).", _, true, -1.0);

    g_cvGameUpgradePerHit = FindConVar("tf_obj_upgrade_per_hit");
    if (g_cvGameUpgradePerHit != null)
    {
        g_iStockUpgradePerHit = g_cvGameUpgradePerHit.IntValue;
    }

    RegAdminCmd("sm_buildings", Command_Menu, ADMFLAG_CONFIG, "Opens the per-player building attributes menu. Usage: sm_buildings [target]");
    RegAdminCmd("sm_buildings_reload", Command_Reload, ADMFLAG_CONFIG, "Reloads the CFG file.");

    RegAdminCmd("sm_togglesentrytarget", Command_ToggleSentryTarget, ADMFLAG_RESERVATION, "Toggles whether your own sentries acquire targets.");
    RegAdminCmd("sm_tst", Command_ToggleSentryTarget, ADMFLAG_RESERVATION, "Alias of sm_togglesentrytarget.");

    SetupBuildingDetours();

    // Seed all per-player profiles to vanilla defaults so no player gets boosted unless targeted.
    for (int i = 1; i <= MAXPLAYERS; i++)
    {
        ResetPlayerProfile(i);
        ClearAdminTargetSession(i);
    }

    // The arrays start at 0.0 / false, which the detours would read as a multiplier or disabled targeting: seed them neutral.
    for (int i = 0; i < sizeof(g_flDispenserRangeMult); i++)
    {
        g_flDispenserRangeMult[i] = 1.0;
        g_flSentryRangeMult[i] = 1.0;
        g_flSentryDamageMult[i] = 1.0;
        g_flSentryFireRateMult[i] = 1.0;
        g_bSentryCanTarget[i] = true;
        g_flDispenserHealRateMult[i] = 1.0;
        g_iDispenserMaxMetal[i] = 0;
    }

    HookEvent("player_builtobject", Event_BuiltObject);
    HookEvent("player_upgradedobject", Event_UpgradedObject);
    HookEvent("player_dropobject", Event_DropObject);

    // These change the enemy-spy set the sentry spy-detection detour reveals, so the cache is rebuilt
    // on each rather than looped fresh every FindTarget.
    // Late load: hook clients already connected.
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i))
        {
            OnClientPutInServer(i);
        }
    }

    AutoExecConfig(true, "tf_building_attributes");
}

public void OnConfigsExecuted()
{
    // Loaded even in ConVar mode: it writes the default CFG template and both modes use the whitelist.
    LoadConfig();

    g_bMapAllowed = EvaluateMapWhitelist();
    RefreshUpgradeCost();
}

public void OnUpgradeCostChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    RefreshUpgradeCost();
}

public void OnEntityCreated(int entity, const char[] classname)
{
    if (StrEqual(classname, "obj_dispenser"))
    {
        HookDispenserVirtuals(entity);
    }
    else if (StrEqual(classname, "obj_sentrygun"))
    {
        HookSentryVirtuals(entity);
    }
}

public void OnGameFrame()
{
    if (g_hSentryStudioAdvanceHook == null)
    {
        return;
    }

    // Scale sentry bullet fire rate (both auto-fire and Wrangler) via m_flNextAttack without detours.
    if (g_iSentryNextAttackOffset >= 0)
    {
        float now = GetGameTime();
        int sentry = -1;
        while ((sentry = FindEntityByClassname(sentry, "obj_sentrygun")) != -1)
        {
            if (sentry < 0 || sentry >= sizeof(g_flSentryFireRateMult))
            {
                continue;
            }
            float mult = g_flSentryFireRateMult[sentry];
            if (mult <= 0.0 || mult == 1.0)
            {
                continue;
            }
            float nextAtk = GetEntDataFloat(sentry, g_iSentryNextAttackOffset);
            if (nextAtk > g_flPreAttackNextAttack[sentry] + 0.001 && nextAtk > now)
            {
                float scaled = now + (nextAtk - now) / mult;
                SetEntDataFloat(sentry, g_iSentryNextAttackOffset, scaled);
                g_flPreAttackNextAttack[sentry] = scaled;
            }
            else
            {
                g_flPreAttackNextAttack[sentry] = nextAtk;
            }
        }
    }

    // Apply custom teleporter recharge times without detours.
    int tele = -1;
    while ((tele = FindEntityByClassname(tele, "obj_teleporter")) != -1)
    {
        if (tele >= 0 && tele < sizeof(g_flTeleporterRecharge) && g_flTeleporterRecharge[tele] > 0.0)
        {
            Detour_TeleporterThink(tele, null);
        }
    }
}

public void OnMapStart()
{
    g_bMapAllowed = EvaluateMapWhitelist();
}

// SourceMod invalidates repeating timers on map change, so the stale handle must be dropped.
public void OnMapEnd()
{
    g_hFireRateTimer = null;
    for (int i = 0; i < sizeof(g_bTrackingBuildSpeed); i++)
    {
        g_bTrackingBuildSpeed[i] = false;
    }
}

// tf_obj_upgrade_per_hit is the game's own ConVar, so our override must not outlive the plugin.
public void OnPluginEnd()
{
    ApplyUpgradeCostValue(0);
}

// =========================================================================================================
// Main: Damage Hook (Sentry Damage Scaling)
// =========================================================================================================

public void OnClientPutInServer(int client)
{
    ResetPlayerProfile(client);
    ClearAdminTargetSession(client);
    SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
}

// Client indices are recycled, so per-player profiles and overrides must not carry over to whoever connects next.
public void OnClientDisconnect(int client)
{
    if (client > 0 && client <= MAXPLAYERS)
    {
        ResetPlayerProfile(client);
        ClearAdminTargetSession(client);
        g_bVipOverrideSet[client] = false;
        g_bVipCanTarget[client] = false;
    }
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage,
    int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
    if (inflictor <= MaxClients || !IsValidEntity(inflictor))
    {
        return Plugin_Continue;
    }

    // Sentry bullets use the sentry as inflictor; rockets are separate entities owned by it.
    int sentry = -1;

    char class[64];
    GetEntityClassname(inflictor, class, sizeof(class));

    if (StrEqual(class, "obj_sentrygun"))
    {
        sentry = inflictor;
    }
    else if (StrEqual(class, "tf_projectile_sentryrocket"))
    {
        if (HasEntProp(inflictor, Prop_Send, "m_hOwnerEntity"))
        {
            sentry = GetEntPropEnt(inflictor, Prop_Send, "m_hOwnerEntity");
        }
    }

    if (sentry <= 0 || sentry >= sizeof(g_flSentryDamageMult))
    {
        return Plugin_Continue;
    }

    float mult = g_flSentryDamageMult[sentry];
    if (mult == 1.0 || mult <= 0.0)
    {
        return Plugin_Continue;
    }

    damage *= mult;
    return Plugin_Changed;
}

// =========================================================================================================
// Main: Event Handlers
// =========================================================================================================

public void Event_BuiltObject(Event event, const char[] name, bool dontBroadcast)
{
    HandleBuildingEvent(event, true);
}

public void Event_UpgradedObject(Event event, const char[] name, bool dontBroadcast)
{
    HandleBuildingEvent(event, false);
}

// A carry redeploy (Eureka / pick-up + re-place) preserves m_iUpgradeLevel but fires NEITHER
// player_builtobject NOR player_upgradedobject -- only player_dropobject. Without re-applying here,
// StartBuilding() rebuilds the building with the game's own m_iMaxHealth (base objects.txt x level),
// discarding our scaled max (a level-3 sentry snaps from 864 back to the vanilla ~648). We can't apply
// on this frame though: while m_bCarryDeploy is true SetHealth() clamps to m_iHealthOnPickup, so the
// re-apply has to wait until the redeploy finishes and BaseObjectThink() clears the flag.
public void Event_DropObject(Event event, const char[] name, bool dontBroadcast)
{
    if (!g_cvEnabled.BoolValue || !g_bMapAllowed)
    {
        return;
    }

    int builder = GetClientOfUserId(event.GetInt("userid"));
    int building = event.GetInt("index");

    if (builder <= 0 || building <= 0 || !IsValidEntity(building))
    {
        return;
    }

    StartBuildingSpeedTracker(building, builder);

    DataPack pack = new DataPack();
    pack.WriteCell(EntIndexToEntRef(building));
    pack.WriteCell(GetClientUserId(builder));
    RequestFrame(Frame_WaitCarryDeploy, pack);
}

// Re-enqueues itself each frame until the carry redeploy completes (m_bCarryDeploy back to false), then
// re-applies the config so the scaled max health is restored on the preserved upgrade level.
public void Frame_WaitCarryDeploy(DataPack pack)
{
    pack.Reset();
    int building = EntRefToEntIndex(pack.ReadCell());
    int builder = GetClientOfUserId(pack.ReadCell());

    if (building == INVALID_ENT_REFERENCE || !IsValidEntity(building))
    {
        delete pack;
        return;
    }

    // Still redeploying: SetHealth would be clamped to the pickup value, so wait another frame.
    if (HasEntProp(building, Prop_Send, "m_bCarryDeploy")
        && GetEntProp(building, Prop_Send, "m_bCarryDeploy"))
    {
        pack.Reset();
        RequestFrame(Frame_WaitCarryDeploy, pack);
        return;
    }

    delete pack;

    // The builder may have disconnected mid-redeploy; ResolveClientRank tolerates an invalid client.
    ApplyConfigToBuilding(building, builder, false);
}

// Config is applied a frame later, once the building's netprops are initialized.
void HandleBuildingEvent(Event event, bool isBuild)
{
    if (!g_cvEnabled.BoolValue || !g_bMapAllowed)
    {
        return;
    }

    int builder = GetClientOfUserId(event.GetInt("userid"));
    int building = event.GetInt("index");

    if (builder <= 0 || building <= 0)
    {
        return;
    }

    // Refund on this tick, not the deferred frame: the game has already charged its price, and letting
    // a frame pass would network the pre-refund metal and flash the full cost on the builder's HUD.
    // Only the building's config needs to wait for its netprops; the builder's metal is ready now.
    if (isBuild && IsValidEntity(building))
    {
        ApplyBuildCost(building, builder, event.GetInt("object"));
    }

    DataPack pack = new DataPack();
    pack.WriteCell(EntIndexToEntRef(building));
    pack.WriteCell(GetClientUserId(builder));
    pack.WriteCell(isBuild);
    RequestFrame(Frame_ApplyConfig, pack);
}

public void Frame_ApplyConfig(DataPack pack)
{
    pack.Reset();
    int building = EntRefToEntIndex(pack.ReadCell());
    int builder = GetClientOfUserId(pack.ReadCell());
    bool isBuild = pack.ReadCell() != 0;
    delete pack;

    if (building == INVALID_ENT_REFERENCE || !IsValidEntity(building))
    {
        return;
    }

    // An upgrade heals to full in StartUpgrading(), so rescaling must land on full health too.
    ApplyConfigToBuilding(building, builder, !isBuild);
}

// =========================================================================================================
// Main: Commands
// =========================================================================================================

public Action Command_Menu(int client, int args)
{
    if (client == 0)
    {
        ReplyTranslated(client, "Ingame Only");
        return Plugin_Handled;
    }

    if (IsUsingCfg())
    {
        ReplyTranslated(client, "Cfg Mode Menu Blocked");
        return Plugin_Handled;
    }

    if (args < 1)
    {
        g_bAdminFromTopMenu[client] = false;
        OpenTargetMenu(client);
        return Plugin_Handled;
    }

    g_bAdminFromTopMenu[client] = false;

    char targetArg[MAX_TARGET_LENGTH];
    GetCmdArg(1, targetArg, sizeof(targetArg));

    if (StrEqual(targetArg, "@all", false))
    {
        SetAdminAllTargets(client);
        OpenMainMenu(client);
        return Plugin_Handled;
    }

    if (StrEqual(targetArg, "@me", false))
    {
        SetAdminSingleTarget(client, client);
        OpenMainMenu(client);
        return Plugin_Handled;
    }

    if (StrEqual(targetArg, "@aim", false))
    {
        int aimed = GetClientAimTarget(client, true);
        if (aimed <= 0 || aimed > MaxClients || !IsClientInGame(aimed))
        {
            ReplyToCommand(client, "[Buildings] No player found under your crosshair.");
            return Plugin_Handled;
        }
        SetAdminSingleTarget(client, aimed);
        OpenMainMenu(client);
        return Plugin_Handled;
    }

    char targetName[MAX_TARGET_LENGTH];
    int targetList[MAXPLAYERS];
    bool tnIsMl;

    int targetCount = ProcessTargetString(
        targetArg,
        client,
        targetList,
        MAXPLAYERS,
        COMMAND_FILTER_CONNECTED,
        targetName,
        sizeof(targetName),
        tnIsMl
    );

    if (targetCount <= 0)
    {
        ReplyToTargetError(client, targetCount);
        return Plugin_Handled;
    }

    if (targetCount == 1)
    {
        SetAdminSingleTarget(client, targetList[0]);
    }
    else
    {
        char label[MAX_TARGET_LENGTH];
        if (tnIsMl)
        {
            Format(label, sizeof(label), "%T (%d players)", targetName, client, targetCount);
        }
        else
        {
            Format(label, sizeof(label), "%s (%d players)", targetName, targetCount);
        }
        SetAdminMultiTargets(client, targetList, targetCount, label);
    }

    OpenMainMenu(client);
    return Plugin_Handled;
}

public Action Command_Reload(int client, int args)
{
    char prefix[32];
    GetPrefix(client, prefix, sizeof(prefix));

    if (LoadConfig())
    {
        g_bMapAllowed = EvaluateMapWhitelist();
        ReplyToCommand(client, "%T", "Config Reloaded", TransTarget(client), prefix, g_iRankCount, g_iMapPrefixCount);
    }
    else
    {
        ReplyToCommand(client, "%T", "Config Reload Failed", TransTarget(client), prefix);
    }

    return Plugin_Handled;
}

// Flips the caller's persistent targeting override and pushes it onto their live sentries. The override
// is stored per client rather than per building so it survives rebuilds and entity-index recycling.
public Action Command_ToggleSentryTarget(int client, int args)
{
    char prefix[32];
    GetPrefix(client, prefix, sizeof(prefix));

    if (client <= 0 || !IsClientInGame(client))
    {
        ReplyToCommand(client, "%T", "Ingame Only", TransTarget(client), prefix);
        return Plugin_Handled;
    }

    if (!g_cvEnabled.BoolValue || !g_bMapAllowed)
    {
        ReplyToCommand(client, "%T", "Sentry Target Unavailable", TransTarget(client), prefix);
        return Plugin_Handled;
    }

    // The master switch denies targeting outright, so there is nothing for the toggle to grant back.
    if (!BaseSentryCanTarget(client))
    {
        ReplyToCommand(client, "%T", "Sentry Target Locked", TransTarget(client), prefix);
        return Plugin_Handled;
    }

    // First use starts from whatever a fresh sentry would be born as, so the toggle flips what the
    // player actually sees rather than silently re-asserting the current state.
    bool current = g_bVipOverrideSet[client]
        ? g_bVipCanTarget[client]
        : !g_cvSentryStartDisabled.BoolValue;

    g_bVipOverrideSet[client] = true;
    g_bVipCanTarget[client] = !current;

    RefreshOwnedSentries(client);

    // The phrase name has to be a literal: %T resolves the argument count at compile time, so a
    // ternary here leaves the {1} placeholder unsubstituted.
    if (g_bVipCanTarget[client])
    {
        ReplyToCommand(client, "%T", "Sentry Target On", TransTarget(client), prefix);
    }
    else
    {
        ReplyToCommand(client, "%T", "Sentry Target Off", TransTarget(client), prefix);
    }

    return Plugin_Handled;
}

// =========================================================================================================
// Main: Admin Menu Integration (/admin)
// =========================================================================================================

// OnAdminMenuReady only fires for plugins already loaded when adminmenu builds its menu: a late load
// or a `sm plugins reload` misses it forever, so the menu is also claimed directly on these paths.
public void OnAllPluginsLoaded()
{
    if (LibraryExists("adminmenu"))
    {
        RegisterAdminMenuItem(GetAdminTopMenu());
    }
}

public void OnLibraryAdded(const char[] name)
{
    if (StrEqual(name, "adminmenu"))
    {
        RegisterAdminMenuItem(GetAdminTopMenu());
    }
}

// The handle is invalidated when adminmenu unloads; keeping it would re-register onto a dead menu.
public void OnLibraryRemoved(const char[] name)
{
    if (StrEqual(name, "adminmenu"))
    {
        g_hAdminMenu = null;
    }
}

public void OnAdminMenuReady(Handle topmenu)
{
    RegisterAdminMenuItem(TopMenu.FromHandle(topmenu));
}

void RegisterAdminMenuItem(TopMenu menu)
{
    if (menu == null)
    {
        return;
    }

    // A menu rebuild re-fires this; re-registering the same handle would duplicate the item.
    if (menu == g_hAdminMenu)
    {
        return;
    }
    g_hAdminMenu = menu;

    TopMenuObject serverCommands = menu.FindCategory(ADMINMENU_SERVERCOMMANDS);
    if (serverCommands == INVALID_TOPMENUOBJECT)
    {
        LogError("Admin menu category '%s' not found; the Building Attributes entry will not appear in /admin.", ADMINMENU_SERVERCOMMANDS);
        return;
    }

    menu.AddItem("sm_buildings", AdminMenu_Buildings, serverCommands, "sm_buildings", ADMFLAG_CONFIG);
}

public void AdminMenu_Buildings(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id,
    int param, char[] buffer, int maxlength)
{
    if (action == TopMenuAction_DisplayOption)
    {
        Format(buffer, maxlength, "%T", "Menu Item", param);
    }
    else if (action == TopMenuAction_SelectOption)
    {
        g_bAdminFromTopMenu[param] = true;
        OpenTargetMenu(param);
    }
}

// =========================================================================================================
// Main: Menu Handlers
// =========================================================================================================

public int MenuHandler_Target(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
    {
        if (g_hAdminMenu != null)
        {
            g_hAdminMenu.Display(client, TopMenuPosition_LastCategory);
        }
        return 0;
    }

    if (action == MenuAction_Select)
    {
        char choice[32];
        menu.GetItem(param, choice, sizeof(choice));

        if (StrEqual(choice, "self"))
        {
            SetAdminSingleTarget(client, client);
            OpenMainMenu(client);
        }
        else if (StrEqual(choice, "aim"))
        {
            int aimed = GetClientAimTarget(client, true);
            if (aimed <= 0 || aimed > MaxClients || !IsClientInGame(aimed))
            {
                PrintToChat(client, "[Buildings] No player found under your crosshair.");
                OpenTargetMenu(client);
                return 0;
            }
            SetAdminSingleTarget(client, aimed);
            OpenMainMenu(client);
        }
        else if (StrEqual(choice, "all"))
        {
            SetAdminAllTargets(client);
            OpenMainMenu(client);
        }
        else if (StrEqual(choice, "players"))
        {
            OpenPlayerPickerMenu(client);
        }
        else if (StrEqual(choice, "reset_all"))
        {
            for (int i = 1; i <= MaxClients; i++)
            {
                ResetPlayerProfile(i);
                if (IsClientInGame(i))
                {
                    RefreshPlayerBuildings(i, true);
                }
            }
            PrintToChat(client, "[Buildings] Reset building attributes to default for all players.");
            OpenTargetMenu(client);
        }
    }

    return 0;
}

public int MenuHandler_PlayerPicker(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
    {
        OpenTargetMenu(client);
        return 0;
    }

    if (action == MenuAction_Select)
    {
        char info[16];
        menu.GetItem(param, info, sizeof(info));
        int target = GetClientOfUserId(StringToInt(info));
        if (target <= 0 || target > MaxClients || !IsClientInGame(target))
        {
            PrintToChat(client, "[Buildings] That player is no longer in-game.");
            OpenPlayerPickerMenu(client);
            return 0;
        }

        SetAdminSingleTarget(client, target);
        OpenMainMenu(client);
    }

    return 0;
}

public int MenuHandler_Main(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
    {
        OpenTargetMenu(client);
        return 0;
    }

    if (action == MenuAction_Select)
    {
        char category[32];
        menu.GetItem(param, category, sizeof(category));

        if (StrEqual(category, "reset_target"))
        {
            int targets[MAXPLAYERS];
            int count = ResolveAdminActiveTargets(client, targets);
            for (int i = 0; i < count; i++)
            {
                ResetPlayerProfile(targets[i]);
                RefreshPlayerBuildings(targets[i], true);
            }
            PrintToChat(client, "[Buildings] Reset building attributes to default for %s.", g_szAdminTargetLabel[client]);
            OpenMainMenu(client);
            return 0;
        }

        OpenCategoryMenu(client, category);
    }

    return 0;
}

public int MenuHandler_Category(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
    {
        OpenMainMenu(client);
        return 0;
    }

    if (action == MenuAction_Select)
    {
        char attrName[64];
        menu.GetItem(param, attrName, sizeof(attrName));

        // A two-value toggle flips in place for the selected target(s) and redraws the same category.
        if (IsBoolConVar(attrName))
        {
            int targets[MAXPLAYERS];
            int count = ResolveAdminActiveTargets(client, targets);
            if (count == 0)
            {
                PrintToChat(client, "[Buildings] Selected target is no longer in-game.");
                OpenTargetMenu(client);
                return 0;
            }

            bool newState = !GetProfileAttrBool(targets[0], attrName);
            char valStr[4];
            strcopy(valStr, sizeof(valStr), newState ? "1" : "0");

            for (int i = 0; i < count; i++)
            {
                ApplyProfileAttrValue(targets[i], attrName, valStr);
            }

            char label[64];
            GetConVarLabel(attrName, label, sizeof(label), client);
            PrintToChat(client, "[Buildings] %s set to %s for %s.", label, newState ? "Enabled" : "Disabled", g_szAdminTargetLabel[client]);

            char category[32];
            GetCvarCategory(attrName, category, sizeof(category));
            OpenCategoryMenu(client, category);
            return 0;
        }

        PromptConVarEdit(client, attrName);
    }

    return 0;
}

public int MenuHandler_Edit(Menu menu, MenuAction action, int client, int param)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }

    if (action == MenuAction_Cancel && param == MenuCancel_ExitBack)
    {
        if (g_szAdminEditCategory[client][0] != '\0')
        {
            OpenCategoryMenu(client, g_szAdminEditCategory[client]);
        }
        else
        {
            OpenMainMenu(client);
        }
        return 0;
    }

    if (action == MenuAction_Select)
    {
        char info[96];
        menu.GetItem(param, info, sizeof(info));

        char parts[2][64];
        ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

        int targets[MAXPLAYERS];
        int count = ResolveAdminActiveTargets(client, targets);
        if (count == 0)
        {
            PrintToChat(client, "[Buildings] Selected target is no longer in-game.");
            OpenTargetMenu(client);
            return 0;
        }

        for (int i = 0; i < count; i++)
        {
            ApplyProfileAttrValue(targets[i], parts[0], parts[1]);
        }

        char label[64];
        GetConVarLabel(parts[0], label, sizeof(label), client);
        PrintToChat(client, "[Buildings] %s set to %s for %s.", label, parts[1], g_szAdminTargetLabel[client]);

        char category[32];
        GetCvarCategory(parts[0], category, sizeof(category));
        if (category[0] != '\0')
        {
            OpenCategoryMenu(client, category);
        }
        else
        {
            OpenMainMenu(client);
        }
    }

    return 0;
}
