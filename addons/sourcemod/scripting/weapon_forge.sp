#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#tryinclude <tf2items>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#include <tf2attributes>
#tryinclude <tf_econ_data>
#tryinclude <forge_economy>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define FORGE_TAG "\x07FF6A00[Weapon Forge]\x01"

#define MAX_SLOTS 3 // 0 = Primary, 1 = Secondary, 2 = Melee

enum OnHitEffect
{
	OnHit_None = 0,
	OnHit_Ignite,
	OnHit_Bleed,
	OnHit_Jarate,
	OnHit_MadMilk,
	OnHit_SpeedBoost,
	OnHit_MiniCrits
}

enum KnockbackMode
{
	KB_None = 0,
	KB_Airblast,
	KB_SkyLaunch,
	KB_MegaYeet
}

enum ForgeAbility
{
	Ability_None = 0,
	Ability_LaserBeam,
	Ability_ThrowGrenade,
	Ability_CleaverThrow,
	Ability_Fireball
}

enum struct ForgeRecipe
{
	bool active;
	int projType;       // 0 = default, else TF2 override projectile type
	float dmgMult;      // 1.0 = default
	float fireRate;     // 1.0 = default (<1.0 faster)
	float clipMult;     // 1.0 = default
	float reloadMult;   // 1.0 = default (<1.0 faster)
	float blastMult;    // 1.0 = default
	float projSpeed;    // 1.0 = default
	int kbMode;         // KnockbackMode
	int lifesteal;      // 0, 10, 25, 50 HP/hit
	int ammoOnHit;      // 0, 10, 25, 50 Ammo & Metal/hit
	int onHitEffect;    // OnHitEffect
	bool homing;        // Homing projectiles toggle
	float spreadMult;   // 1.0 = default, 0.0 = pinpoint/off, >1.0 = wider
	bool noFalloff;     // true = disable distance damage falloff
	float pelletsMult;  // 1.0 = default, >1.0 = multishot
	int ability;        // ForgeAbility (triggered via MOUSE3 / Special Attack)
	float meleeRange;   // 1.0 = default, >1.0 = extended melee reach
	float specialStat;  // 1.0 = default (Airblast/Flame, Medigun Heal/Uber, Sniper Charge, Utility Recharge)
	int projModel;      // 0 = default, 1..7 = stock TF2 custom projectile model
	int perk;           // 0 = none, 1..9 = native TF2 passive / on-kill perk
	bool touchedFireRate;
	bool touchedProjSpeed;
	int specDefIndex;        // >0 when a community recipe's specified weapon is equipped in this slot (sticks on respawn until reset)
	char specClassname[64];
}

enum struct PendingRecipeChoice
{
	bool valid;
	int recipeId;
	char name[64];
	char author[48];
	bool hadHoming;
	int specDefIndex;
	char specClassname[64];
	char specWepName[64];
	ForgeRecipe recipe;
}

enum struct ForgeHomingEntry
{
	int entRef;
	int ownerUserId;
	int ownerTeam;
	float createdAt;
}

// =========================================================================
// Globals
// =========================================================================

ConVar g_cvEnabled = null;
ConVar g_cvX10Enable = null;
ConVar g_cvRandomizerEnable = null;
ConVar g_cvTimeoutKills = null;
ConVar g_cvTimeoutWindow = null;
ConVar g_cvTimeoutDuration = null;

Database g_hDB = null;
bool g_bHasTF2Attrib = false;
bool g_bHasTF2Items = false;
bool g_bHasTF2Econ = false;
int g_iBeamSprite = -1;

enum struct PendingPublishInfo
{
	bool valid;
	int updateRecipeId; // 0 = new !forgepublish, >0 = updating existing recipe
	int slot;
	char name[64];
	int specDef;
	char specCls[64];
	char specWepName[64];
}

ForgeRecipe g_ClientForge[MAXPLAYERS + 1][MAX_SLOTS];
int g_iBaseClipWepRef[MAXPLAYERS + 1][MAX_SLOTS];
int g_iBaseClip[MAXPLAYERS + 1][MAX_SLOTS];
int g_iBaseAmmo[MAXPLAYERS + 1][MAX_SLOTS];
float g_fAppliedClipMult[MAXPLAYERS + 1][MAX_SLOTS];
int g_iEditSlot[MAXPLAYERS + 1];
int g_iPickerReturnCat[MAXPLAYERS + 1]; // 1 = Core, 2 = Projectiles, 3 = Effects, 4 = Hub
float g_fPublishPromptUntil[MAXPLAYERS + 1];
int g_iPublishPromptSlot[MAXPLAYERS + 1];
PendingPublishInfo g_PendingPublish[MAXPLAYERS + 1];
PendingRecipeChoice g_PendingChoice[MAXPLAYERS + 1];
float g_fNextPublish[MAXPLAYERS + 1];
float g_fNextLifesteal[MAXPLAYERS + 1];
float g_fNextAmmoGain[MAXPLAYERS + 1];
float g_fNextAbility[MAXPLAYERS + 1];
float g_fLastAbilityProj[MAXPLAYERS + 1];
float g_fNextMeleeProj[MAXPLAYERS + 1];
float g_fNextHitscanShot[MAXPLAYERS + 1];
int g_iLastButtons[MAXPLAYERS + 1];
float g_fNextOnHit[MAXPLAYERS + 1][MAXPLAYERS + 1];
float g_fForgeKillTimes[MAXPLAYERS + 1][20];
int g_iForgeKillCount[MAXPLAYERS + 1];
float g_fForgeTimeoutUntil[MAXPLAYERS + 1];
enum struct CustomProjData
{
	int entRef;
	int ownerUserId;
	int ownerTeam;
	int kind;        // 1 = Grenade blast, 2 = Cleaver, 3 = Fireball/Flare, 4 = Direct override projectile (rockets/pills/arrows/etc.)
	float damage;
	float blastRadius;
	bool ignite;
	bool healAllies;
	bool exploded;
}

ArrayList g_aHomingProjs = null;
ArrayList g_aCustomProjs = null;
bool g_bInForgeDamagePost = false;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "Live Weapon Forge",
	author = "Monkedas Server",
	description = "Real-time custom weapon modifier & community recipe database (!forge)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Core_IsLowPopActive");
	MarkNativeAsOptional("Dim_IsSameDimension");
	MarkNativeAsOptional("TF2Attrib_SetByName");
	MarkNativeAsOptional("TF2Attrib_RemoveByName");
	MarkNativeAsOptional("TF2Attrib_ClearCache");
	MarkNativeAsOptional("TF2Attrib_SetFromStringValue");
	MarkNativeAsOptional("TF2Attrib_AddCustomPlayerAttribute");
	MarkNativeAsOptional("TF2Attrib_IsValidAttributeName");
	MarkNativeAsOptional("TF2Items_CreateItem");
	MarkNativeAsOptional("TF2Items_SetClassname");
	MarkNativeAsOptional("TF2Items_SetItemIndex");
	MarkNativeAsOptional("TF2Items_SetLevel");
	MarkNativeAsOptional("TF2Items_SetQuality");
	MarkNativeAsOptional("TF2Items_GiveNamedItem");
	MarkNativeAsOptional("TF2Econ_GetItemName");

	CreateNative("Forge_HasSpecWeapon", Native_ForgeHasSpecWeapon);
	RegPluginLibrary("weapon_forge");
	return APLRes_Success;
}

public int Native_ForgeHasSpecWeapon(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	int slot = GetNativeCell(2);
	if (client <= 0 || client > MaxClients || slot < 0 || slot >= MAX_SLOTS)
		return false;
	return (g_ClientForge[client][slot].active && g_ClientForge[client][slot].specDefIndex > 0);
}

public void OnPluginStart()
{
	g_cvEnabled = CreateConVar("sm_forge_enabled", "1", "Enable Live Weapon Forge (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvTimeoutKills = CreateConVar("sm_forge_timeout_kills", "8", "PvP kills within timeout window before putting Forge on temporary time-out (0 = disabled)", FCVAR_NOTIFY, true, 0.0, true, 20.0);
	g_cvTimeoutWindow = CreateConVar("sm_forge_timeout_window", "60.0", "Rolling window in seconds for Forge kill-rate timeout", FCVAR_NOTIFY, true, 10.0, true, 300.0);
	g_cvTimeoutDuration = CreateConVar("sm_forge_timeout_duration", "60.0", "Duration in seconds of a Forge kill-rate timeout", FCVAR_NOTIFY, true, 10.0, true, 300.0);

	RegConsoleCmd("sm_forge", Command_Forge, "Open the Live Weapon Forge menu");
	RegConsoleCmd("sm_weaponforge", Command_Forge, "Open the Live Weapon Forge menu");
	RegConsoleCmd("sm_forgereset", Command_ForgeReset, "Reset your forged weapons back to stock");
	RegConsoleCmd("sm_forgepublish", Command_ForgePublish, "Publish your active weapon recipe: !forgepublish <name>");
	RegAdminCmd("sm_forgedelete", Command_ForgeDelete, ADMFLAG_GENERIC, "Delete a community recipe by ID: !forgedelete <id>");

	HookEvent("post_inventory_application", Event_PostInventory, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("player_changeclass", Event_PlayerChangeClass, EventHookMode_Post);

	g_aHomingProjs = new ArrayList(sizeof(ForgeHomingEntry));
	g_aCustomProjs = new ArrayList(sizeof(CustomProjData));

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetAllClientSlots(i);
		g_fNextLifesteal[i] = 0.0;
		if (IsClientInGame(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
			SDKHook(i, SDKHook_OnTakeDamagePost, Hook_OnTakeDamagePost);
		}
	}

	InitDatabase();
}

public void OnAllPluginsLoaded()
{
	g_bHasTF2Attrib = (GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetByName") == FeatureStatus_Available);
	g_bHasAttribValidator = (GetFeatureStatus(FeatureType_Native, "TF2Attrib_IsValidAttributeName") == FeatureStatus_Available);
	g_bHasTF2Items = (GetFeatureStatus(FeatureType_Native, "TF2Items_CreateItem") == FeatureStatus_Available);
	g_bHasTF2Econ = (GetFeatureStatus(FeatureType_Native, "TF2Econ_GetItemName") == FeatureStatus_Available);

	if (g_bHasTF2Attrib && g_bHasAttribValidator)
	{
		for (int i = 0; i < sizeof(g_sForgeManagedAttribs); i++)
		{
			if (!TF2Attrib_IsValidAttributeName(g_sForgeManagedAttribs[i]))
				LogError("[Weapon Forge] WARNING: Attribute '%s' is not valid in TF2 schema and will be skipped.", g_sForgeManagedAttribs[i]);
		}
	}

	g_cvX10Enable = FindConVar("tf2x10_enabled");
	if (g_cvX10Enable != null)
		g_cvX10Enable.AddChangeHook(OnModifierCvarChanged);

	g_cvRandomizerEnable = FindConVar("randomizer_enabled");
	if (g_cvRandomizerEnable != null)
		g_cvRandomizerEnable.AddChangeHook(OnModifierCvarChanged);
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "tf2attributes"))
		g_bHasTF2Attrib = true;
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "tf2attributes"))
		g_bHasTF2Attrib = false;
}

public void OnMapStart()
{
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	PrecacheModel("models/weapons/w_models/w_flaregun_shell.mdl", true);
	PrecacheModel("models/weapons/w_models/w_arrow.mdl", true);
	PrecacheModel("models/weapons/w_models/w_syringe_proj.mdl", true);
	PrecacheModel("models/weapons/w_models/w_repair_claw.mdl", true);
	PrecacheModel("models/props_2fort/oildrum.mdl", true);
	PrecacheModel("models/props_gameplay/ball001.mdl", true);
	PrecacheModel("models/items/plate.mdl", true);
	PrecacheModel("models/items/medkit_medium.mdl", true);
	PrecacheModel("models/weapons/c_models/c_frying_pan/c_frying_pan.mdl", true);
	PrecacheModel("models/props_coalmines/boulder1.mdl", true);
	PrecacheModel("models/props_2fort/propane_tank_tall01.mdl", true);
	PrecacheSound("weapons/cow_mangler_main_shot.wav", true);
	PrecacheSound("weapons/grenade_launcher_shoot.wav", true);
	PrecacheSound("weapons/cleaver_throw.wav", true);
	PrecacheSound("weapons/flaregun_shoot.wav", true);
	PrecacheSound("weapons/shotgun_shoot.wav", true);
	PrecacheSound("weapons/explode1.wav", true);
	PrecacheSound("items/medshot4.wav", true);

	if (g_aHomingProjs != null)
		g_aHomingProjs.Clear();
	if (g_aCustomProjs != null)
		g_aCustomProjs.Clear();

	for (int i = 1; i <= MaxClients; i++)
	{
		g_fNextPublish[i] = 0.0;
		g_fPublishPromptUntil[i] = 0.0;
		g_iPublishPromptSlot[i] = 0;
		g_fNextLifesteal[i] = 0.0;
		g_fNextAmmoGain[i] = 0.0;
		g_fNextAbility[i] = 0.0;
		g_fLastAbilityProj[i] = 0.0;
		g_fNextMeleeProj[i] = 0.0;
		g_fNextHitscanShot[i] = 0.0;
		g_iLastButtons[i] = 0;
		g_iForgeKillCount[i] = 0;
		g_fForgeTimeoutUntil[i] = 0.0;
		g_PendingChoice[i].valid = false;
		for (int j = 1; j <= MaxClients; j++)
			g_fNextOnHit[i][j] = 0.0;
	}
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
			StripAllClientForges(i);
	}
	delete g_aHomingProjs;
	delete g_aCustomProjs;
	delete g_hDB;
}

public void OnClientPutInServer(int client)
{
	ResetAllClientSlots(client);
	g_iEditSlot[client] = 0;
	g_iPickerReturnCat[client] = 1;
	g_fPublishPromptUntil[client] = 0.0;
	g_iPublishPromptSlot[client] = 0;
	g_PendingPublish[client].valid = false;
	g_PendingChoice[client].valid = false;
	g_fNextPublish[client] = 0.0;
	g_fNextLifesteal[client] = 0.0;
	g_fNextAmmoGain[client] = 0.0;
	g_fNextAbility[client] = 0.0;
	g_fLastAbilityProj[client] = 0.0;
	g_fNextMeleeProj[client] = 0.0;
	g_fNextHitscanShot[client] = 0.0;
	g_iLastButtons[client] = 0;
	g_iForgeKillCount[client] = 0;
	g_fForgeTimeoutUntil[client] = 0.0;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_fNextOnHit[client][i] = 0.0;
		g_fNextOnHit[i][client] = 0.0;
	}
	SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	SDKHook(client, SDKHook_OnTakeDamagePost, Hook_OnTakeDamagePost);
}

public void OnClientDisconnect(int client)
{
	ResetAllClientSlots(client);
	g_fPublishPromptUntil[client] = 0.0;
	g_PendingChoice[client].valid = false;
	g_iForgeKillCount[client] = 0;
	g_fForgeTimeoutUntil[client] = 0.0;
}

public void OnClientPostAdminCheck(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	LoadClientForgeAutosave(client);
}

public void OnModifierCvarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (StringToInt(newValue) != 0)
	{
		bool strippedAny = false;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && HasAnyActiveForge(i))
			{
				StripAllClientForges(i);
				strippedAny = true;
			}
		}
		if (strippedAny)
		{
			PrintToChatAll("%s Auto-paused while x10 / Randomizer is active.", FORGE_TAG);
		}
	}
}

// =========================================================================
// Mode & Conflict Gating
// =========================================================================

bool IsVipOrAdmin(int client)
{
	return (CheckCommandAccess(client, "sm_funextras_vip", ADMFLAG_RESERVATION, true)
		|| CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));
}

bool IsForgeAllowed(int client, bool notify)
{
	if (g_cvEnabled == null || !g_cvEnabled.BoolValue)
	{
		if (notify)
			PrintToChat(client, "%s Weapon Forge is currently disabled.", FORGE_TAG);
		return false;
	}

	if (!g_bHasTF2Attrib)
	{
		if (notify)
			PrintToChat(client, "%s Weapon Forge is currently unavailable.", FORGE_TAG);
		return false;
	}

	if (g_cvX10Enable != null && g_cvX10Enable.BoolValue)
	{
		if (notify)
			PrintToChat(client, "%s Weapon Forge is paused while \x03TF2x10\x01 is active.", FORGE_TAG);
		return false;
	}

	if (g_cvRandomizerEnable != null && g_cvRandomizerEnable.BoolValue)
	{
		if (notify)
			PrintToChat(client, "%s Weapon Forge is paused while \x03Randomizer\x01 is active.", FORGE_TAG);
		return false;
	}

	if (client > 0 && client <= MaxClients && GetGameTime() < g_fForgeTimeoutUntil[client])
	{
		if (notify)
		{
			int rem = RoundToCeil(g_fForgeTimeoutUntil[client] - GetGameTime());
			PrintToChat(client, "%s Your Weapon Forge is on temporary time-out for \x03%ds\x01 due to rapid kills.", FORGE_TAG, rem);
		}
		return false;
	}

	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));

		if (StrEqual(mode, "deathrun", false)
			|| StrEqual(mode, "prophunt", false)
			|| StrEqual(mode, "vsh", false)
			|| StrEqual(mode, "dodgeball", false)
			|| StrEqual(mode, "jailbreak", false)
			|| StrEqual(mode, "microtf2", false)
			|| StrEqual(mode, "zi", false)
			|| StrEqual(mode, "smashbros", false)
			|| StrEqual(mode, "bowling", false)
			|| StrEqual(mode, "surf", false))
		{
			if (notify)
				PrintToChat(client, "%s Weapon Forge is disabled in \x03%s\x01 mode.", FORGE_TAG, mode);
			return false;
		}
	}

	return true;
}

// =========================================================================
// Recipe Defaults & Application
// =========================================================================

void ResetRecipe(ForgeRecipe recipe)
{
	recipe.active = false;
	recipe.projType = 0;
	recipe.dmgMult = 1.0;
	recipe.fireRate = 1.0;
	recipe.clipMult = 1.0;
	recipe.reloadMult = 1.0;
	recipe.blastMult = 1.0;
	recipe.projSpeed = 1.0;
	recipe.kbMode = view_as<int>(KB_None);
	recipe.lifesteal = 0;
	recipe.ammoOnHit = 0;
	recipe.onHitEffect = view_as<int>(OnHit_None);
	recipe.homing = false;
	recipe.spreadMult = 1.0;
	recipe.noFalloff = false;
	recipe.pelletsMult = 1.0;
	recipe.ability = view_as<int>(Ability_None);
	recipe.meleeRange = 1.0;
	recipe.specialStat = 1.0;
	recipe.projModel = 0;
	recipe.perk = 0;
	recipe.touchedFireRate = false;
	recipe.touchedProjSpeed = false;
	recipe.specDefIndex = -1;
	recipe.specClassname[0] = '\0';
}

void ResetAllClientSlots(int client)
{
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		ResetRecipe(g_ClientForge[client][s]);
		g_iBaseClipWepRef[client][s] = INVALID_ENT_REFERENCE;
		g_iBaseClip[client][s] = -1;
		g_iBaseAmmo[client][s] = -1;
		g_fAppliedClipMult[client][s] = 1.0;
	}
}

bool HasAnyActiveForge(int client)
{
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		if (g_ClientForge[client][s].active)
			return true;
	}
	return false;
}

int GetActiveWeaponSlot(int client)
{
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (active == -1 || !IsValidEntity(active))
		return 0;

	for (int s = 0; s < MAX_SLOTS; s++)
	{
		if (GetPlayerWeaponSlot(client, s) == active)
			return s;
	}
	return 0;
}

static const char g_sForgeManagedAttribs[][] =
{
	"override projectile type",
	"damage bonus",
	"clip size bonus",
	"maxammo primary increased",
	"maxammo secondary increased",
	"Reload time decreased",
	"Blast radius increased",
	"damage causes airblast",
	"apply z velocity on damage",
	"apply look velocity on damage",
	"weapon spread bonus",
	"bullets per shot bonus",
	"melee range multiplier",
	"melee bounds multiplier",
	"airblast pushback scale",
	"mult airblast refire time",
	"flame_speed",
	"weapon burn dmg increased",
	"heal rate bonus",
	"ubercharge rate bonus",
	"overheal bonus",
	"SRifle Charge rate increased",
	"effect bar recharge rate increased",
	"custom projectile model",
	"critboost on kill",
	"crit vs burning players",
	"crit vs wet players",
	"restore health on kill",
	"speed_boost_on_kill",
	"projectile penetration",
	"mod see enemy health",
	"turn to gold",
	"centerfire projectile",
	"use large smoke explosion",
	"move speed bonus"
};

bool g_bHasAttribValidator = false;

bool IsForgeAttribSafe(const char[] attrName)
{
	if (!g_bHasTF2Attrib)
		return false;
	if (g_bHasAttribValidator)
		return TF2Attrib_IsValidAttributeName(attrName);
	return true;
}

void SafeForgeAttribSet(int weapon, const char[] attrName, float val)
{
	if (IsForgeAttribSafe(attrName))
		TF2Attrib_SetByName(weapon, attrName, val);
}

void SafeForgeAttribRemove(int weapon, const char[] attrName)
{
	if (IsForgeAttribSafe(attrName))
		TF2Attrib_RemoveByName(weapon, attrName);
}

void StripWeaponForgeAttributes(int weapon, bool stripFireRate = true, bool stripProjSpeed = true)
{
	if (!g_bHasTF2Attrib || weapon <= MaxClients || !IsValidEntity(weapon))
		return;

	for (int i = 0; i < sizeof(g_sForgeManagedAttribs); i++)
		SafeForgeAttribRemove(weapon, g_sForgeManagedAttribs[i]);

	if (stripFireRate)
		SafeForgeAttribRemove(weapon, "fire rate bonus");
	if (stripProjSpeed)
		SafeForgeAttribRemove(weapon, "Projectile speed increased");

	TF2Attrib_ClearCache(weapon);
}

void StripAllClientForges(int client)
{
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		int wep = GetPlayerWeaponSlot(client, s);
		if (wep != -1 && IsValidEntity(wep))
			StripWeaponForgeAttributes(wep, g_ClientForge[client][s].touchedFireRate, g_ClientForge[client][s].touchedProjSpeed);
	}
}

int SanitizeProjType(int projType)
{
	switch (projType)
	{
		case 0, 1, 2, 3, 5, 6, 8, 11, 17, 18: return projType;
		case 12, 13: return 18; // Safe Rescue Ranger Bolts (replaces crashing Energy Bolts / Plasma)
		default: return 0;
	}
}

void GetCustomProjModelPath(int modelIdx, char[] out, int maxlen)
{
	switch (modelIdx)
	{
		case 1:  strcopy(out, maxlen, "models/props_2fort/oildrum.mdl");
		case 2:  strcopy(out, maxlen, "models/props_gameplay/ball001.mdl");
		case 3:  strcopy(out, maxlen, "models/items/plate.mdl");
		case 4:  strcopy(out, maxlen, "models/items/medkit_medium.mdl");
		case 5:  strcopy(out, maxlen, "models/weapons/c_models/c_frying_pan/c_frying_pan.mdl");
		case 6:  strcopy(out, maxlen, "models/props_coalmines/boulder1.mdl");
		case 7:  strcopy(out, maxlen, "models/props_2fort/propane_tank_tall01.mdl");
		default: out[0] = '\0';
	}
}

void GetCustomProjModelLabel(int modelIdx, char[] out, int maxlen)
{
	switch (modelIdx)
	{
		case 1:  strcopy(out, maxlen, "Explosive Barrel");
		case 2:  strcopy(out, maxlen, "Beach Ball");
		case 3:  strcopy(out, maxlen, "Sandvich");
		case 4:  strcopy(out, maxlen, "Medkit");
		case 5:  strcopy(out, maxlen, "Frying Pan");
		case 6:  strcopy(out, maxlen, "Boulder");
		case 7:  strcopy(out, maxlen, "Propane Tank");
		default: strcopy(out, maxlen, "Default");
	}
}

void GetPerkLabel(int perk, char[] out, int maxlen)
{
	switch (perk)
	{
		case 1:  strcopy(out, maxlen, "Crits on Kill (3s)");
		case 2:  strcopy(out, maxlen, "Crit vs Burning");
		case 3:  strcopy(out, maxlen, "Crit vs Wet / Milked");
		case 4:  strcopy(out, maxlen, "Heal +50 on Kill");
		case 5:  strcopy(out, maxlen, "Speed Boost on Kill (4s)");
		case 6:  strcopy(out, maxlen, "Piercing Shots");
		case 7:  strcopy(out, maxlen, "See Enemy Health");
		case 8:  strcopy(out, maxlen, "Super Jump on Kill (5s)");
		case 9:  strcopy(out, maxlen, "+75 Max HP on Kill (8s)");
		case 10: strcopy(out, maxlen, "Turn Victims to Gold");
		case 11: strcopy(out, maxlen, "Center-Fire Projectiles");
		case 12: strcopy(out, maxlen, "Giant Smoke Explosions");
		case 13: strcopy(out, maxlen, "Speed Boost While Held (+30%)");
		default: strcopy(out, maxlen, "None");
	}
}

bool IsRechargeUtilityWeapon(const char[] wepCls)
{
	return (StrContains(wepCls, "lunchbox", false) != -1
		|| StrContains(wepCls, "jar", false) != -1
		|| StrContains(wepCls, "cleaver", false) != -1
		|| StrContains(wepCls, "bat_wood", false) != -1
		|| StrContains(wepCls, "bat_giftwrap", false) != -1
		|| StrContains(wepCls, "rocketpack", false) != -1);
}

bool IsSpecWeaponCompatibleWithClient(int client, int defIndex, const char[] classname)
{
	if (defIndex <= 0 || classname[0] == '\0')
		return false;
	if (strncmp(classname, "tf_wearable", 11, false) == 0)
		return false;

	#if defined __tf_econ_data_included
	if (g_bHasTF2Econ && GetFeatureStatus(FeatureType_Native, "TF2Econ_GetItemLoadoutSlot") == FeatureStatus_Available)
	{
		int s = TF2Econ_GetItemLoadoutSlot(defIndex, TF2_GetPlayerClass(client));
		return (s >= 0 && s < MAX_SLOTS);
	}
	#endif
	return true;
}

bool IsUtilityOrNonCombatWeapon(int weapon)
{
	if (weapon <= MaxClients || !IsValidEntity(weapon))
		return true;

	char cls[64];
	GetEntityClassname(weapon, cls, sizeof(cls));
	return (StrContains(cls, "medigun", false) != -1
		|| StrContains(cls, "pda", false) != -1
		|| StrContains(cls, "builder", false) != -1
		|| StrContains(cls, "sapper", false) != -1
		|| StrContains(cls, "lunchbox", false) != -1
		|| StrContains(cls, "buff_item", false) != -1
		|| StrContains(cls, "parachute", false) != -1
		|| StrContains(cls, "invis", false) != -1
		|| StrContains(cls, "rocketpack", false) != -1
		|| strncmp(cls, "tf_wearable", 11, false) == 0);
}

bool IsNativeProjectileWeapon(int weapon, int slot)
{
	if (slot == 2)
		return true;
	if (weapon <= MaxClients || !IsValidEntity(weapon))
		return false;

	char cls[64];
	GetEntityClassname(weapon, cls, sizeof(cls));
	return (StrContains(cls, "rocketlauncher", false) != -1
		|| StrContains(cls, "grenadelauncher", false) != -1
		|| StrContains(cls, "pipebomblauncher", false) != -1
		|| StrContains(cls, "cannon", false) != -1
		|| StrContains(cls, "flaregun", false) != -1
		|| StrContains(cls, "crossbow", false) != -1
		|| StrContains(cls, "compound_bow", false) != -1
		|| StrContains(cls, "syringegun", false) != -1
		|| StrContains(cls, "particle_cannon", false) != -1
		|| StrContains(cls, "drg_pomson", false) != -1
		|| StrContains(cls, "raygun", false) != -1
		|| StrContains(cls, "shotgun_building_rescue", false) != -1);
}

void ApplyForgeToSlot(int client, int slot)
{
	if (slot < 0 || slot >= MAX_SLOTS)
		return;

	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (!IsForgeAllowed(client, false))
		return;

	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep == -1 || !IsValidEntity(wep))
		return;

	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	// Preserve server_core !firespeed / !projspeed unless Weapon Forge actually modified them
	StripWeaponForgeAttributes(wep, r.touchedFireRate, r.touchedProjSpeed);

	if (!r.active)
	{
		g_ClientForge[client][slot].touchedFireRate = false;
		g_ClientForge[client][slot].touchedProjSpeed = false;
		return;
	}

	// Safety sanitize: only allow curated crash-free projectile override IDs
	int safeProj = SanitizeProjType(r.projType);
	if (safeProj != r.projType)
	{
		r.projType = safeProj;
		g_ClientForge[client][slot].projType = safeProj;
	}

	bool isUtility = IsUtilityOrNonCombatWeapon(wep);

	// For projType == 1 (Bullets) on native projectile/melee weapons, we fire synthetic hitscan volleys
	// in TF2_CalcIsAttackCritical and suppress the native projectile so launchers never break or go silent!
	if (!isUtility && (r.projType >= 2 || (r.projType == 1 && !IsNativeProjectileWeapon(wep, slot))))
		TF2Attrib_SetByName(wep, "override projectile type", float(r.projType));

	if (r.dmgMult != 1.0)
		TF2Attrib_SetByName(wep, "damage bonus", r.dmgMult);

	if (r.fireRate != 1.0)
	{
		TF2Attrib_SetByName(wep, "fire rate bonus", r.fireRate);
		g_ClientForge[client][slot].touchedFireRate = true;
	}
	else
	{
		g_ClientForge[client][slot].touchedFireRate = false;
	}

	if (!isUtility && r.clipMult != 1.0)
	{
		// Only apply clip size bonus to weapons that actually have a clip (avoids Medic HUD overflow on clip-less weapons)
		bool hasClip = (HasEntProp(wep, Prop_Send, "m_iClip1") && GetEntProp(wep, Prop_Send, "m_iClip1") >= 0);
		if (hasClip)
			TF2Attrib_SetByName(wep, "clip size bonus", r.clipMult);

		// Cap reserve ammo multiplier at 2.4x so 200-ammo weapons (Minigun, Flamethrower, Engie Pistol)
		// stay at <= 480 and never trigger TF2's "Heal Target: ClipSize Data Limit Exceeded (max 500)" spam
		float reserveMult = (r.clipMult > 2.4) ? 2.4 : r.clipMult;
		if (slot == 0)
			TF2Attrib_SetByName(wep, "maxammo primary increased", reserveMult);
		else if (slot == 1)
			TF2Attrib_SetByName(wep, "maxammo secondary increased", reserveMult);
	}

	if (r.reloadMult != 1.0)
		TF2Attrib_SetByName(wep, "Reload time decreased", r.reloadMult);

	if (r.blastMult != 1.0)
		TF2Attrib_SetByName(wep, "Blast radius increased", r.blastMult);

	if (r.projSpeed != 1.0)
	{
		TF2Attrib_SetByName(wep, "Projectile speed increased", r.projSpeed);
		g_ClientForge[client][slot].touchedProjSpeed = true;
	}
	else
	{
		g_ClientForge[client][slot].touchedProjSpeed = false;
	}

	if (r.kbMode == view_as<int>(KB_Airblast))
		TF2Attrib_SetByName(wep, "damage causes airblast", 1.0);
	else if (r.kbMode == view_as<int>(KB_SkyLaunch))
		TF2Attrib_SetByName(wep, "apply z velocity on damage", 450.0);
	else if (r.kbMode == view_as<int>(KB_MegaYeet))
		TF2Attrib_SetByName(wep, "apply look velocity on damage", 800.0);

	if (r.spreadMult != 1.0)
		TF2Attrib_SetByName(wep, "weapon spread bonus", r.spreadMult);

	if (!isUtility && r.pelletsMult != 1.0)
	{
		// Safety brake: cap multishot projectiles at 2.0x to prevent rapid-fire rocket/pipe edict floods
		float effPellets = r.pelletsMult;
		if ((r.projType >= 2 || IsNativeProjectileWeapon(wep, slot)) && effPellets > 2.0)
			effPellets = 2.0;
		SafeForgeAttribSet(wep, "bullets per shot bonus", effPellets);
	}

	if (slot == 2 && r.meleeRange != 1.0)
	{
		TF2Attrib_SetByName(wep, "melee range multiplier", r.meleeRange);
		TF2Attrib_SetByName(wep, "melee bounds multiplier", 1.0 + (r.meleeRange - 1.0) * 0.5);
	}

	// Class / special weapon native attributes (Flamethrower, Medigun, Sniper Rifle, Recharge Utilities)
	if (r.specialStat != 1.0)
	{
		char wepCls[64];
		GetEntityClassname(wep, wepCls, sizeof(wepCls));
		if (StrContains(wepCls, "flamethrower", false) != -1 || StrContains(wepCls, "rocketlauncher_fireball", false) != -1)
		{
			TF2Attrib_SetByName(wep, "airblast pushback scale", r.specialStat);
			TF2Attrib_SetByName(wep, "mult airblast refire time", 1.0 / r.specialStat);
			TF2Attrib_SetByName(wep, "flame_speed", r.specialStat);
			TF2Attrib_SetByName(wep, "weapon burn dmg increased", r.specialStat);
		}
		else if (StrContains(wepCls, "medigun", false) != -1)
		{
			TF2Attrib_SetByName(wep, "heal rate bonus", r.specialStat);
			TF2Attrib_SetByName(wep, "ubercharge rate bonus", r.specialStat);
			TF2Attrib_SetByName(wep, "overheal bonus", 1.0 + (r.specialStat - 1.0) * 0.5);
		}
		else if (StrContains(wepCls, "sniperrifle", false) != -1)
		{
			TF2Attrib_SetByName(wep, "SRifle Charge rate increased", r.specialStat);
		}
		else if (IsRechargeUtilityWeapon(wepCls))
		{
			TF2Attrib_SetByName(wep, "effect bar recharge rate increased", 1.0 / r.specialStat);
		}
	}

	// Custom stock-TF2 projectile model (server-read string attribute — 100% crash-free!)
	if (!isUtility && r.projModel > 0 && GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetFromStringValue") == FeatureStatus_Available)
	{
		char mdlPath[96];
		GetCustomProjModelPath(r.projModel, mdlPath, sizeof(mdlPath));
		if (mdlPath[0] != '\0')
		{
			PrecacheModel(mdlPath, true);
			TF2Attrib_SetFromStringValue(wep, "custom projectile model", mdlPath);
		}
	}

	// Native passive / on-kill weapon perks (zero SDKHooks overhead!)
	if (!isUtility)
	{
		switch (r.perk)
		{
			case 1: TF2Attrib_SetByName(wep, "critboost on kill", 3.0);
			case 2: TF2Attrib_SetByName(wep, "crit vs burning players", 1.0);
			case 3: TF2Attrib_SetByName(wep, "crit vs wet players", 1.0);
			case 4: TF2Attrib_SetByName(wep, "restore health on kill", 50.0);
			case 5: TF2Attrib_SetByName(wep, "speed_boost_on_kill", 4.0);
			case 6: TF2Attrib_SetByName(wep, "projectile penetration", 1.0);
			case 7: TF2Attrib_SetByName(wep, "mod see enemy health", 1.0);
			case 10: TF2Attrib_SetByName(wep, "turn to gold", 1.0);
			case 11: TF2Attrib_SetByName(wep, "centerfire projectile", 1.0);
			case 12: TF2Attrib_SetByName(wep, "use large smoke explosion", 1.0);
			case 13: TF2Attrib_SetByName(wep, "move speed bonus", 1.30);
		}
	}

	TF2Attrib_ClearCache(wep);

	// Track stock base clip & reserve ammo once per weapon instance so editing other stats
	// (e.g. reload speed, damage, fire rate) NEVER compounds clip/ammo exponentially!
	if (!isUtility)
	{
		int wepRef = EntIndexToEntRef(wep);
		bool isNewWep = (g_iBaseClipWepRef[client][slot] != wepRef);
		if (isNewWep)
		{
			g_iBaseClipWepRef[client][slot] = wepRef;
			g_iBaseClip[client][slot] = (HasEntProp(wep, Prop_Send, "m_iClip1")) ? GetEntProp(wep, Prop_Send, "m_iClip1") : -1;
			g_iBaseAmmo[client][slot] = -1;
			if (HasEntProp(wep, Prop_Send, "m_iPrimaryAmmoType"))
			{
				int aType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType");
				if (aType > 0 && aType < 32)
					g_iBaseAmmo[client][slot] = GetEntProp(client, Prop_Send, "m_iAmmo", _, aType);
			}
			g_fAppliedClipMult[client][slot] = 1.0;
		}

		bool clipChanged = (isNewWep || FloatAbs(g_fAppliedClipMult[client][slot] - r.clipMult) > 0.02);
		if (clipChanged)
		{
			g_fAppliedClipMult[client][slot] = r.clipMult;

			if (g_iBaseClip[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iClip1"))
			{
				int targetClip = RoundToFloor(float(g_iBaseClip[client][slot]) * r.clipMult);
				if (targetClip < 1) targetClip = 1;
				if (targetClip > 200) targetClip = 200;
				int curClip = GetEntProp(wep, Prop_Send, "m_iClip1");
				if ((r.clipMult > 1.0 && targetClip > curClip) || (curClip > targetClip))
					SetEntProp(wep, Prop_Send, "m_iClip1", targetClip);
			}

			if (g_iBaseAmmo[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iPrimaryAmmoType"))
			{
				int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType");
				if (ammoType > 0 && ammoType < 32)
				{
					float reserveMult = (r.clipMult > 2.4) ? 2.4 : r.clipMult;
					int targetAmmo = RoundToFloor(float(g_iBaseAmmo[client][slot]) * reserveMult);
					if (targetAmmo > 400) targetAmmo = 400;
					int curAmmo = GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType);
					if ((reserveMult > 1.0 && targetAmmo > curAmmo) || (curAmmo > targetAmmo))
						SetEntProp(client, Prop_Send, "m_iAmmo", targetAmmo, _, ammoType);
				}
			}
		}
	}
}

public void Event_PlayerChangeClass(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	// Clear any class-specific custom recipe weapon on class switch so respawn never tries to force-equip a cross-class weapon
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		g_ClientForge[client][s].specDefIndex = -1;
		g_ClientForge[client][s].specClassname[0] = '\0';
	}
}

public void Event_PostInventory(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (!HasAnyActiveForge(client))
		return;

	if (!IsForgeAllowed(client, false))
		return;

	RequestFrame(Frame_ReapplyForges, GetClientUserId(client));
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (g_cvTimeoutKills == null)
		return;

	int threshold = g_cvTimeoutKills.IntValue;
	if (threshold <= 0)
		return;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	int attacker = GetClientOfUserId(event.GetInt("attacker"));

	if (attacker <= 0 || attacker > MaxClients || attacker == victim || !IsClientInGame(attacker) || IsFakeClient(attacker))
		return;
	if (!HasAnyActiveForge(attacker))
		return;

	// Apply native timed player buffs on kill via TF2Attrib_AddCustomPlayerAttribute (auto-expires via TF2 engine!)
	int killSlot = GetActiveWeaponSlot(attacker);
	if (killSlot >= 0 && killSlot < MAX_SLOTS && g_ClientForge[attacker][killSlot].active && IsPlayerAlive(attacker)
		&& GetFeatureStatus(FeatureType_Native, "TF2Attrib_AddCustomPlayerAttribute") == FeatureStatus_Available)
	{
		int perk = g_ClientForge[attacker][killSlot].perk;
		if (perk == 8)
			TF2Attrib_AddCustomPlayerAttribute(attacker, "increased jump height", 1.75, 5.0);
		else if (perk == 9)
			TF2Attrib_AddCustomPlayerAttribute(attacker, "hidden maxhealth non buffed", 75.0, 8.0);
	}
	if (CheckCommandAccess(attacker, "sm_admin", ADMFLAG_GENERIC, true))
		return;

	float now = GetGameTime();
	if (now < g_fForgeTimeoutUntil[attacker])
		return;

	if (threshold > 20)
		threshold = 20;

	if (g_iForgeKillCount[attacker] < threshold)
	{
		g_fForgeKillTimes[attacker][g_iForgeKillCount[attacker]] = now;
		g_iForgeKillCount[attacker]++;
	}
	else
	{
		for (int k = 0; k < threshold - 1; k++)
			g_fForgeKillTimes[attacker][k] = g_fForgeKillTimes[attacker][k + 1];
		g_fForgeKillTimes[attacker][threshold - 1] = now;
	}

	float window = g_cvTimeoutWindow.FloatValue;
	if (g_iForgeKillCount[attacker] >= threshold && (now - g_fForgeKillTimes[attacker][0]) <= window)
	{
		float dur = g_cvTimeoutDuration.FloatValue;
		g_iForgeKillCount[attacker] = 0;
		g_fForgeTimeoutUntil[attacker] = now + dur;
		StripAllClientForges(attacker);
		PrintToChat(attacker, "%s Too many kills in %.0fs! Your Forge adjustments are on time-out for \x03%.0fs\x01 (your build is saved and will return automatically).", FORGE_TAG, window, dur);
		CreateTimer(dur + 0.1, Timer_RestoreAfterTimeout, GetClientUserId(attacker), TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_RestoreAfterTimeout(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Stop;

	if (GetGameTime() < g_fForgeTimeoutUntil[client] - 0.5)
		return Plugin_Stop;

	if (HasAnyActiveForge(client) && IsForgeAllowed(client, false))
	{
		if (IsPlayerAlive(client))
		{
			for (int s = 0; s < MAX_SLOTS; s++)
			{
				if (g_ClientForge[client][s].active)
					ApplyForgeToSlot(client, s);
			}
		}
		PrintToChat(client, "%s Your Forge time-out has ended — adjustments restored!", FORGE_TAG);
	}
	return Plugin_Stop;
}

public Action OnPlayerRunCmd(int client, int &buttons)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client) || IsFakeClient(client))
		return Plugin_Continue;

	int prev = g_iLastButtons[client];
	g_iLastButtons[client] = buttons;

	if (!((buttons & IN_ATTACK3) && !(prev & IN_ATTACK3)))
		return Plugin_Continue;

	if (!IsForgeAllowed(client, false))
		return Plugin_Continue;

	// Edict safety brake: never spawn extra synthetic volleys or projectiles near TF2's 2048 edict cap
	if (GetEntityCount() > 1750)
		return Plugin_Continue;

	int slot = GetActiveWeaponSlot(client);
	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[client][slot].active)
		return Plugin_Continue;

	ForgeAbility ab = view_as<ForgeAbility>(g_ClientForge[client][slot].ability);
	if (ab == Ability_None)
		return Plugin_Continue;

	float now = GetGameTime();
	if (now < g_fNextAbility[client])
		return Plugin_Continue;

	TriggerForgeAbility(client, slot, ab);
	return Plugin_Continue;
}

public bool TraceFilter_ExcludeSelf(int entity, int contentsMask, any client)
{
	return (entity != client);
}

void TriggerForgeAbility(int client, int slot, ForgeAbility ab)
{
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	float now = GetGameTime();
	int team = GetClientTeam(client);

	if (ab == Ability_LaserBeam)
	{
		g_fNextAbility[client] = now + 1.5;
		Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SHOT, RayType_Infinite, TraceFilter_ExcludeSelf, client);
		float endPos[3];
		int hitEnt = -1;
		if (TR_DidHit(tr))
		{
			TR_GetEndPosition(endPos, tr);
			hitEnt = TR_GetEntityIndex(tr);
		}
		else
		{
			endPos[0] = eyePos[0] + fwd[0] * 4096.0;
			endPos[1] = eyePos[1] + fwd[1] * 4096.0;
			endPos[2] = eyePos[2] + fwd[2] * 4096.0;
		}
		delete tr;

		float startPos[3];
		startPos[0] = eyePos[0] + fwd[0] * 16.0;
		startPos[1] = eyePos[1] + fwd[1] * 16.0;
		startPos[2] = eyePos[2] + fwd[2] * 16.0 - 4.0;

		if (g_iBeamSprite != -1)
		{
			int col[4];
			if (team == 2)      { col[0] = 255; col[1] = 60;  col[2] = 60;  col[3] = 255; }
			else if (team == 3) { col[0] = 70;  col[1] = 170; col[2] = 255; col[3] = 255; }
			else                { col[0] = 255; col[1] = 220; col[2] = 60;  col[3] = 255; }

			TE_SetupBeamPoints(startPos, endPos, g_iBeamSprite, 0, 0, 0, 0.25, 4.0, 1.5, 0, 0.0, col, 0);
			TE_SendToAll();
		}
		EmitSoundToAll("weapons/cow_mangler_main_shot.wav", client, SNDCHAN_WEAPON);

		if (hitEnt > 0 && hitEnt <= MaxClients && IsClientInGame(hitEnt) && IsPlayerAlive(hitEnt) && GetClientTeam(hitEnt) != team)
		{
			bool sameDim = true;
			if (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available)
				sameDim = Dim_IsSameDimension(client, hitEnt);

			if (sameDim)
			{
				SDKHooks_TakeDamage(hitEnt, client, client, 65.0 * r.dmgMult, DMG_ENERGYBEAM | DMG_ALWAYSGIB);
			}
		}
	}
	else if (ab == Ability_ThrowGrenade || ab == Ability_CleaverThrow || ab == Ability_Fireball)
	{
		g_fLastAbilityProj[client] = now;
		char cls[32];
		float speed = 1200.0;
		float upArc = 160.0;
		int projKind = 1;
		float projDmg = 135.0 * r.dmgMult;
		float projRad = 220.0 * r.blastMult;
		bool projIgnite = false;

		if (ab == Ability_ThrowGrenade)
		{
			g_fNextAbility[client] = now + 1.75;
			strcopy(cls, sizeof(cls), "tf_projectile_pipe");
			speed = 1250.0 * (r.projSpeed > 0.1 ? r.projSpeed : 1.0);
			upArc = 180.0;
			projKind = 1;
			projDmg = 135.0 * r.dmgMult;
			projRad = 220.0 * r.blastMult;
			EmitSoundToAll("weapons/grenade_launcher_shoot.wav", client, SNDCHAN_WEAPON);
		}
		else if (ab == Ability_CleaverThrow)
		{
			g_fNextAbility[client] = now + 1.5;
			strcopy(cls, sizeof(cls), "tf_projectile_cleaver");
			speed = 1950.0 * (r.projSpeed > 0.1 ? r.projSpeed : 1.0);
			upArc = 120.0;
			projKind = 2;
			projDmg = 65.0 * r.dmgMult;
			projRad = 0.0;
			EmitSoundToAll("weapons/cleaver_throw.wav", client, SNDCHAN_WEAPON);
		}
		else
		{
			g_fNextAbility[client] = now + 1.5;
			strcopy(cls, sizeof(cls), "tf_projectile_rocket");
			speed = 1900.0 * (r.projSpeed > 0.1 ? r.projSpeed : 1.0);
			upArc = 25.0;
			projKind = 3;
			projDmg = 55.0 * r.dmgMult;
			projRad = 135.0 * r.blastMult;
			projIgnite = true;
			PrecacheSound("weapons/flaregun_shoot.wav", true);
			PrecacheModel("models/weapons/w_models/w_flaregun_shell.mdl", true);
			EmitSoundToAll("weapons/flaregun_shoot.wav", client, SNDCHAN_WEAPON);
		}

		int proj = CreateEntityByName(cls);
		if (proj == -1)
			return;

		float spawnPos[3], vel[3];
		spawnPos[0] = eyePos[0] + fwd[0] * 48.0;
		spawnPos[1] = eyePos[1] + fwd[1] * 48.0;
		spawnPos[2] = eyePos[2] + fwd[2] * 48.0;

		vel[0] = fwd[0] * speed;
		vel[1] = fwd[1] * speed;
		vel[2] = fwd[2] * speed + upArc;

		if (HasEntProp(proj, Prop_Send, "m_iTeamNum"))
			SetEntProp(proj, Prop_Send, "m_iTeamNum", team);
		if (HasEntProp(proj, Prop_Send, "m_hOwnerEntity"))
			SetEntPropEnt(proj, Prop_Send, "m_hOwnerEntity", client);
		if (HasEntProp(proj, Prop_Send, "m_hThrower"))
			SetEntPropEnt(proj, Prop_Send, "m_hThrower", client);
		if (ab == Ability_Fireball && HasEntProp(proj, Prop_Send, "m_CollisionGroup"))
			SetEntProp(proj, Prop_Send, "m_CollisionGroup", 24);
		if (ab == Ability_ThrowGrenade && HasEntProp(proj, Prop_Send, "m_iType"))
			SetEntProp(proj, Prop_Send, "m_iType", 0);

		DispatchSpawn(proj);
		if (ab == Ability_Fireball)
		{
			SetEntityModel(proj, "models/weapons/w_models/w_flaregun_shell.mdl");
			SetEntityRenderMode(proj, RENDER_TRANSCOLOR);
			SetEntityRenderColor(proj, 255, 110, 20, 255);
			IgniteEntity(proj, 4.0);
		}
		if (HasEntProp(proj, Prop_Send, "m_vInitialVelocity"))
			SetEntPropVector(proj, Prop_Send, "m_vInitialVelocity", vel);
		TeleportEntity(proj, spawnPos, eyeAng, vel);

		RegisterCustomForgeProjectile(proj, client, projKind, projDmg, projRad, projIgnite);
		if (ab == Ability_ThrowGrenade)
		{
			CreateTimer(1.6, Timer_DetonateCustomGrenade, EntIndexToEntRef(proj), TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

void RegisterCustomForgeProjectile(int proj, int owner, int kind, float dmg, float blastRad, bool ignite, bool healAllies = false)
{
	if (g_aCustomProjs == null || proj <= MaxClients || !IsValidEntity(proj))
		return;

	// Prune dead references & cap array size to prevent unbounded growth
	for (int i = g_aCustomProjs.Length - 1; i >= 0; i--)
	{
		CustomProjData old;
		g_aCustomProjs.GetArray(i, old);
		if (EntRefToEntIndex(old.entRef) == INVALID_ENT_REFERENCE)
			g_aCustomProjs.Erase(i);
	}
	if (g_aCustomProjs.Length >= 64)
		g_aCustomProjs.Erase(0);

	CustomProjData cp;
	cp.entRef = EntIndexToEntRef(proj);
	cp.ownerUserId = GetClientUserId(owner);
	cp.ownerTeam = GetClientTeam(owner);
	cp.kind = kind;
	cp.damage = dmg;
	cp.blastRadius = blastRad;
	cp.ignite = ignite;
	cp.healAllies = healAllies;
	cp.exploded = false;
	g_aCustomProjs.PushArray(cp);

	SDKHook(proj, SDKHook_StartTouch, Hook_CustomForgeProjTouch);
	if (kind == 4)
	{
		CreateTimer(6.0, Timer_CleanupCustomProj, cp.entRef, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_CleanupCustomProj(Handle timer, int entRef)
{
	int idx = FindCustomProjIndex(entRef);
	if (idx != -1)
		g_aCustomProjs.Erase(idx);

	int proj = EntRefToEntIndex(entRef);
	if (proj != INVALID_ENT_REFERENCE && IsValidEntity(proj))
		RemoveEntity(proj);
	return Plugin_Stop;
}

int FindCustomProjIndex(int entRef)
{
	if (g_aCustomProjs == null)
		return -1;
	for (int i = g_aCustomProjs.Length - 1; i >= 0; i--)
	{
		CustomProjData cp;
		g_aCustomProjs.GetArray(i, cp);
		if (cp.entRef == entRef)
			return i;
		if (EntRefToEntIndex(cp.entRef) == INVALID_ENT_REFERENCE)
			g_aCustomProjs.Erase(i);
	}
	return -1;
}

void DetonateCustomBlast(int proj, CustomProjData cp)
{
	float pos[3];
	GetEntPropVector(proj, Prop_Send, "m_vecOrigin", pos);

	int owner = GetClientOfUserId(cp.ownerUserId);
	bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available);

	int exp = CreateEntityByName("env_explosion");
	if (exp != -1)
	{
		DispatchKeyValueVector(exp, "origin", pos);
		DispatchKeyValue(exp, "iMagnitude", "0");
		DispatchKeyValue(exp, "iRadiusOverride", "180");
		DispatchSpawn(exp);
		AcceptEntityInput(exp, "Explode");
		AcceptEntityInput(exp, "Kill");
	}
	EmitSoundToAll("weapons/explode1.wav", proj, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8);

	float pPos[3], push[3];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;
		if (i == owner || GetClientTeam(i) == cp.ownerTeam)
			continue;
		if (GetEntProp(i, Prop_Data, "m_takedamage") == 0)
			continue;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(i))
			continue;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(i))
			continue;
		if (hasDim && owner > 0 && IsClientInGame(owner) && !Dim_IsSameDimension(owner, i))
			continue;

		GetClientAbsOrigin(i, pPos);
		float dist = GetVectorDistance(pPos, pos);
		if (dist > cp.blastRadius)
			continue;

		float dmg = cp.damage * (1.0 - (dist / (cp.blastRadius * 1.4)));
		if (dmg < cp.damage * 0.45)
			dmg = cp.damage * 0.45;

		int att = (owner > 0 && IsClientInGame(owner)) ? owner : 0;
		SDKHooks_TakeDamage(i, proj, att, dmg, DMG_BLAST | (cp.ignite ? DMG_BURN : 0));
		if (cp.ignite && att > 0)
			TF2_IgnitePlayer(i, att, 5.5);

		SubtractVectors(pPos, pos, push);
		if (GetVectorLength(push) < 1.0) { push[0] = 0.0; push[1] = 0.0; push[2] = 1.0; }
		NormalizeVector(push, push);
		ScaleVector(push, 620.0);
		push[2] = 320.0;
		TeleportEntity(i, NULL_VECTOR, NULL_VECTOR, push);
	}

	RemoveEntity(proj);
}

public Action Timer_DetonateCustomGrenade(Handle timer, int entRef)
{
	int proj = EntRefToEntIndex(entRef);
	int idx = FindCustomProjIndex(entRef);
	if (idx == -1)
		return Plugin_Stop;

	CustomProjData cp;
	g_aCustomProjs.GetArray(idx, cp);
	g_aCustomProjs.Erase(idx);

	if (proj != INVALID_ENT_REFERENCE && IsValidEntity(proj) && !cp.exploded)
	{
		DetonateCustomBlast(proj, cp);
	}
	return Plugin_Stop;
}

public Action Hook_CustomForgeProjTouch(int proj, int other)
{
	int entRef = EntIndexToEntRef(proj);
	int idx = FindCustomProjIndex(entRef);
	if (idx == -1)
		return Plugin_Continue;

	CustomProjData cp;
	g_aCustomProjs.GetArray(idx, cp);
	if (cp.exploded)
		return Plugin_Continue;

	int owner = GetClientOfUserId(cp.ownerUserId);
	if (other == owner)
		return Plugin_Continue;

	bool isAllyPlayer = (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && GetClientTeam(other) == cp.ownerTeam);
	if (isAllyPlayer)
	{
		if (cp.kind == 4 && cp.healAllies)
		{
			bool sameDim = true;
			if (owner > 0 && IsClientInGame(owner) && GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available)
				sameDim = Dim_IsSameDimension(owner, other);

			if (sameDim)
			{
				int curHp = GetClientHealth(other);
				int maxHp = GetEntProp(other, Prop_Data, "m_iMaxHealth");
				if (curHp < maxHp)
				{
					int newHp = curHp + RoundToNearest(cp.damage * 1.25);
					if (newHp > maxHp)
						newHp = maxHp;
					SetEntityHealth(other, newHp);
					EmitSoundToAll("items/medshot4.wav", other, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75);
				}
			}
			SDKUnhook(proj, SDKHook_StartTouch, Hook_CustomForgeProjTouch);
			g_aCustomProjs.Erase(idx);
			RemoveEntity(proj);
			return Plugin_Handled;
		}
		return Plugin_Continue;
	}

	bool isEnemyPlayer = (other > 0 && other <= MaxClients && IsClientInGame(other) && IsPlayerAlive(other) && GetClientTeam(other) != cp.ownerTeam);

	if (cp.kind == 1) // Throw Grenade: explode on enemy hit, bounce off walls until fuse
	{
		if (!isEnemyPlayer)
			return Plugin_Continue;
		SDKUnhook(proj, SDKHook_StartTouch, Hook_CustomForgeProjTouch);
		g_aCustomProjs.Erase(idx);
		DetonateCustomBlast(proj, cp);
		return Plugin_Handled;
	}

	if (cp.kind == 2) // Cleaver Throw
	{
		SDKUnhook(proj, SDKHook_StartTouch, Hook_CustomForgeProjTouch);
		g_aCustomProjs.Erase(idx);
		if (isEnemyPlayer)
		{
			bool ok = (GetEntProp(other, Prop_Data, "m_takedamage") != 0);
			if (ok && GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(other)) ok = false;
			if (ok && GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(other)) ok = false;
			if (ok && owner > 0 && IsClientInGame(owner) && GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available && !Dim_IsSameDimension(owner, other)) ok = false;

			if (ok)
			{
				int att = (owner > 0 && IsClientInGame(owner)) ? owner : 0;
				SDKHooks_TakeDamage(other, proj, att, cp.damage, DMG_SLASH);
				if (att > 0 && !TF2_IsPlayerInCondition(other, TFCond_Bleeding))
					TF2_MakeBleed(other, att, 4.0);
			}
		}
		RemoveEntity(proj);
		return Plugin_Handled;
	}

	if (cp.kind == 3 || cp.kind == 4) // Fireball/Flare OR Melee-fired override projectile
	{
		SDKUnhook(proj, SDKHook_StartTouch, Hook_CustomForgeProjTouch);
		g_aCustomProjs.Erase(idx);
		if (cp.blastRadius > 10.0)
		{
			DetonateCustomBlast(proj, cp);
			return Plugin_Handled;
		}
		if (isEnemyPlayer)
		{
			bool ok = (GetEntProp(other, Prop_Data, "m_takedamage") != 0);
			if (ok && GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(other)) ok = false;
			if (ok && GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(other)) ok = false;
			if (ok && owner > 0 && IsClientInGame(owner) && GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available && !Dim_IsSameDimension(owner, other)) ok = false;

			if (ok)
			{
				int att = (owner > 0 && IsClientInGame(owner)) ? owner : 0;
				SDKHooks_TakeDamage(other, proj, att, cp.damage, cp.ignite ? (DMG_IGNITE | DMG_BURN) : DMG_BULLET);
				if (cp.ignite && att > 0)
					TF2_IgnitePlayer(other, att, 5.5);
			}
		}
		else if (other == 0 || other > MaxClients)
		{
			float hitPos[3];
			GetEntPropVector(proj, Prop_Send, "m_vecOrigin", hitPos);
			float upDir[3] = { 0.0, 0.0, 1.0 };
			TE_SetupMetalSparks(hitPos, upDir);
			TE_SendToAll();
		}
		RemoveEntity(proj);
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

int ResolveSpecWeaponSlot(int client, int defIndex, int fallbackSlot)
{
	#if defined __tf_econ_data_included
	if (defIndex > 0)
	{
		if (GetFeatureStatus(FeatureType_Native, "TF2Econ_GetItemLoadoutSlot") == FeatureStatus_Available)
		{
			int s = TF2Econ_GetItemLoadoutSlot(defIndex, TF2_GetPlayerClass(client));
			if (s >= 0 && s < MAX_SLOTS)
				return s;
		}
		if (GetFeatureStatus(FeatureType_Native, "TF2Econ_GetItemDefaultLoadoutSlot") == FeatureStatus_Available)
		{
			int s = TF2Econ_GetItemDefaultLoadoutSlot(defIndex);
			if (s >= 0 && s < MAX_SLOTS)
				return s;
		}
	}
	#endif

	return (fallbackSlot >= 0 && fallbackSlot < MAX_SLOTS) ? fallbackSlot : 0;
}

bool GiveForgeSpecWeapon(int client, int targetSlot, int defIndex, const char[] classname, bool switchTo)
{
	if (!g_bHasTF2Items || defIndex <= 0 || classname[0] == '\0' || !IsPlayerAlive(client))
		return false;

	#if defined _tf2items_included
	// Check if the player already holds this exact weapon defindex in targetSlot
	int existing = GetPlayerWeaponSlot(client, targetSlot);
	if (existing > MaxClients && IsValidEntity(existing) && HasEntProp(existing, Prop_Send, "m_iItemDefinitionIndex"))
	{
		if (GetEntProp(existing, Prop_Send, "m_iItemDefinitionIndex") == defIndex)
		{
			if (switchTo)
				ClientCommand(client, "slot%d", targetSlot + 1);
			return true;
		}
	}

	char clsBuf[64];
	strcopy(clsBuf, sizeof(clsBuf), classname);
	// Never pass a wearable (shield/boots/razorback) to EquipPlayerWeapon — that segfaults TF2!
	if (strncmp(clsBuf, "tf_wearable", 11, false) == 0)
		return false;
	#if defined __tf_econ_data_included
	if (g_bHasTF2Econ && GetFeatureStatus(FeatureType_Native, "TF2Econ_TranslateWeaponEntForClass") == FeatureStatus_Available)
		TF2Econ_TranslateWeaponEntForClass(clsBuf, sizeof(clsBuf), TF2_GetPlayerClass(client));
	#endif

	Handle hItem = TF2Items_CreateItem(OVERRIDE_CLASSNAME | OVERRIDE_ITEM_DEF | OVERRIDE_ITEM_LEVEL | OVERRIDE_ITEM_QUALITY | PRESERVE_ATTRIBUTES | FORCE_GENERATION);
	if (hItem == null)
		return false;

	TF2Items_SetClassname(hItem, clsBuf);
	TF2Items_SetItemIndex(hItem, defIndex);
	TF2Items_SetLevel(hItem, 5);
	TF2Items_SetQuality(hItem, 6);
	int wep = TF2Items_GiveNamedItem(client, hItem);
	delete hItem;

	if (wep <= MaxClients || !IsValidEntity(wep))
		return false;

	// Only remove the old weapon in targetSlot AFTER GiveNamedItem succeeded so the player is never left weaponless!
	existing = GetPlayerWeaponSlot(client, targetSlot);
	if (existing > MaxClients && existing != wep && IsValidEntity(existing))
	{
		RemovePlayerItem(client, existing);
		AcceptEntityInput(existing, "Kill");
	}

	if (HasEntProp(wep, Prop_Send, "m_bValidatedAttachedEntity"))
		SetEntProp(wep, Prop_Send, "m_bValidatedAttachedEntity", 1);

	EquipPlayerWeapon(client, wep);
	if (switchTo)
		ClientCommand(client, "slot%d", targetSlot + 1);
	return true;
	#else
	return false;
	#endif
}

public void Frame_ReapplyForges(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	if (!IsForgeAllowed(client, false))
		return;

	for (int s = 0; s < MAX_SLOTS; s++)
	{
		if (!g_ClientForge[client][s].active)
			continue;

		if (g_ClientForge[client][s].specDefIndex > 0 && g_ClientForge[client][s].specClassname[0] != '\0')
			GiveForgeSpecWeapon(client, s, g_ClientForge[client][s].specDefIndex, g_ClientForge[client][s].specClassname, false);

		ApplyForgeToSlot(client, s);
	}
}

// =========================================================================
// Projectile Launch Velocity Fix + Damage Floor + On-Hit Effects
// =========================================================================

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity > MaxClients && strncmp(classname, "tf_projectile_", 14) == 0 && !StrEqual(classname, "tf_projectile_grapplinghook", false))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
	}
}

public void Hook_ProjectileSpawnPost(int entity)
{
	if (!IsValidEntity(entity))
		return;

	// Defer 1 frame so TF2 finishes assigning m_hOwnerEntity / m_hThrower and initial velocity
	RequestFrame(Frame_OnProjectileSpawned, EntIndexToEntRef(entity));
}

public void Frame_OnProjectileSpawned(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity))
		return;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(entity, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hThrower");

	if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner) || !IsPlayerAlive(owner))
		return;

	if (!IsForgeAllowed(owner, false))
		return;

	int slot = GetActiveWeaponSlot(owner);
	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[owner][slot].active)
		return;

	ForgeRecipe r;
	r = g_ClientForge[owner][slot];

	// If this weapon is overridden to Bullets (Hitscan), suppress its native projectile (but keep MOUSE3 ability projectiles!)
	if (r.projType == 1)
	{
		if (GetGameTime() > g_fLastAbilityProj[owner] + 0.15)
			AcceptEntityInput(entity, "Kill");
		return;
	}

	// Apply custom stock-TF2 projectile model directly on the spawned entity so it works on ALL projectiles
	// (TF2's "custom projectile model" attribute is ignored by most launchers and overridden projectiles)
	// Preserve original m_vecMins / m_vecMaxs so large models (Boulder, Propane Tank, Barrel) never expand
	// the rocket's collision hull and detonate in the shooter's face!
	if (r.projModel > 0 && GetGameTime() > g_fLastAbilityProj[owner] + 0.15)
	{
		char mdlPath[96];
		GetCustomProjModelPath(r.projModel, mdlPath, sizeof(mdlPath));
		if (mdlPath[0] != '\0')
		{
			float origMins[3], origMaxs[3];
			bool hasBounds = (HasEntProp(entity, Prop_Send, "m_vecMins") && HasEntProp(entity, Prop_Send, "m_vecMaxs"));
			if (hasBounds)
			{
				GetEntPropVector(entity, Prop_Send, "m_vecMins", origMins);
				GetEntPropVector(entity, Prop_Send, "m_vecMaxs", origMaxs);
			}
			PrecacheModel(mdlPath, true);
			SetEntityModel(entity, mdlPath);
			if (hasBounds)
			{
				SetEntPropVector(entity, Prop_Send, "m_vecMins", origMins);
				SetEntPropVector(entity, Prop_Send, "m_vecMaxs", origMaxs);
			}
		}
	}

	// Track homing projectile if enabled on this forged slot (VIP+ only), capped at 64 active entries
	if (r.homing && IsVipOrAdmin(owner) && g_aHomingProjs != null)
	{
		if (g_aHomingProjs.Length >= 64)
			g_aHomingProjs.Erase(0);
		ForgeHomingEntry entry;
		entry.entRef = entRef;
		entry.ownerUserId = GetClientUserId(owner);
		entry.ownerTeam = GetClientTeam(owner);
		entry.createdAt = GetGameTime();
		g_aHomingProjs.PushArray(entry);
	}

	// Prevent rapid-fire / high-speed forged ROCKETS ONLY from colliding with each other right in front of the shooter
	// (Never touch m_CollisionGroup on VPhysics projectiles like cleaver, wrap assassin bauble, sandman ball, or jars!)
	if ((r.fireRate < 0.95 || r.projSpeed > 1.05 || r.projType >= 2) && HasEntProp(entity, Prop_Send, "m_CollisionGroup"))
	{
		char entCls[32];
		GetEntityClassname(entity, entCls, sizeof(entCls));
		if (StrEqual(entCls, "tf_projectile_rocket", false))
			SetEntProp(entity, Prop_Send, "m_CollisionGroup", 24); // TFCOLLISION_GROUP_ROCKETS
	}

	int projType = r.projType;
	if (projType <= 1)
		return;

	// Fix team, thrower, and explosion damage on overridden grenades/cannonballs
	int team = GetClientTeam(owner);
	if (HasEntProp(entity, Prop_Send, "m_iTeamNum"))
		SetEntProp(entity, Prop_Send, "m_iTeamNum", team);
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		SetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity", owner);
	if (HasEntProp(entity, Prop_Send, "m_hThrower"))
		SetEntPropEnt(entity, Prop_Send, "m_hThrower", owner);

	if (projType == 3 || projType == 17)
	{
		float dmg = 100.0 * r.dmgMult;
		float rad = 146.0 * r.blastMult;
		if (HasEntProp(entity, Prop_Data, "m_flDamage"))
			SetEntPropFloat(entity, Prop_Data, "m_flDamage", dmg);
		if (HasEntProp(entity, Prop_Send, "m_flDamage"))
			SetEntPropFloat(entity, Prop_Send, "m_flDamage", dmg);
		if (HasEntProp(entity, Prop_Data, "m_DmgRadius"))
			SetEntPropFloat(entity, Prop_Data, "m_DmgRadius", rad);
		if (HasEntProp(entity, Prop_Send, "m_DmgRadius"))
			SetEntPropFloat(entity, Prop_Send, "m_DmgRadius", rad);
		if (HasEntProp(entity, Prop_Send, "m_iType"))
			SetEntProp(entity, Prop_Send, "m_iType", 0); // Normal exploding grenade
	}

	// Hitscan/other weapons firing overridden projectiles (pipes, cannonballs, arrows, bolts, plasma)
	// often spawn them with 0 or tiny velocity so they drop at the shooter's feet.
	float curVel[3];
	GetEntPropVector(entity, Prop_Data, "m_vecAbsVelocity", curVel);
	if (GetVectorLength(curVel) >= 400.0)
		return;

	float baseSpeed = 1200.0;
	float upwardArc = 0.0;
	switch (projType)
	{
		case 2:  { baseSpeed = 1100.0; upwardArc = 0.0; }   // Rockets
		case 3:  { baseSpeed = 1215.0; upwardArc = 180.0; } // Grenade Pills
		case 5:  { baseSpeed = 1000.0; upwardArc = 60.0; }  // Syringes
		case 6:  { baseSpeed = 2000.0; upwardArc = 40.0; }  // Flares
		case 8:  { baseSpeed = 2300.0; upwardArc = 40.0; }  // Huntsman Arrows
		case 12: { baseSpeed = 1100.0; upwardArc = 0.0; }   // Cow Mangler Plasma
		case 13: { baseSpeed = 1200.0; upwardArc = 0.0; }   // Energy Bolts
		case 17: { baseSpeed = 1450.0; upwardArc = 160.0; } // Loose Cannonballs
		case 18: { baseSpeed = 2400.0; upwardArc = 0.0; }   // Rescue Ranger Bolts
	}

	float speedMult = r.projSpeed;
	if (speedMult <= 0.1)
		speedMult = 1.0;

	float eyePos[3], eyeAng[3], fwd[3], launchVel[3];
	GetClientEyePosition(owner, eyePos);
	GetClientEyeAngles(owner, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	launchVel[0] = fwd[0] * (baseSpeed * speedMult);
	launchVel[1] = fwd[1] * (baseSpeed * speedMult);
	launchVel[2] = fwd[2] * (baseSpeed * speedMult) + upwardArc;

	// If the projectile dropped into the ground/feet on frame 0, re-place it cleanly in front of the player's eyes
	float spawnPos[3];
	spawnPos[0] = eyePos[0] + fwd[0] * 32.0;
	spawnPos[1] = eyePos[1] + fwd[1] * 32.0;
	spawnPos[2] = eyePos[2] + fwd[2] * 32.0;

	if (HasEntProp(entity, Prop_Send, "m_vInitialVelocity"))
		SetEntPropVector(entity, Prop_Send, "m_vInitialVelocity", launchVel);

	TeleportEntity(entity, spawnPos, eyeAng, launchVel);
}

public void OnGameFrame()
{
	if (g_aHomingProjs == null || g_aHomingProjs.Length == 0)
		return;

	float now = GetGameTime();
	bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available);

	for (int i = g_aHomingProjs.Length - 1; i >= 0; i--)
	{
		ForgeHomingEntry entry;
		g_aHomingProjs.GetArray(i, entry);

		int ent = EntRefToEntIndex(entry.entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent) || (now - entry.createdAt) > 20.0)
		{
			g_aHomingProjs.Erase(i);
			continue;
		}

		int owner = GetClientOfUserId(entry.ownerUserId);
		if (owner <= 0 || !IsClientInGame(owner))
		{
			g_aHomingProjs.Erase(i);
			continue;
		}

		float projPos[3], vel[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", projPos);
		GetEntPropVector(ent, Prop_Data, "m_vecAbsVelocity", vel);
		float speed = GetVectorLength(vel);
		if (speed < 50.0)
			continue;

		int bestTarget = -1;
		float bestDist = 5000.0;
		float targetPos[3], bestPos[3];

		for (int c = 1; c <= MaxClients; c++)
		{
			if (c == owner || !IsClientInGame(c) || !IsPlayerAlive(c))
				continue;
			if (GetClientTeam(c) == entry.ownerTeam)
				continue;
			if (TF2_IsPlayerInCondition(c, TFCond_Cloaked) || TF2_IsPlayerInCondition(c, TFCond_Disguised))
				continue;
			if (hasDim && !Dim_IsSameDimension(owner, c))
				continue;

			GetClientEyePosition(c, targetPos);
			targetPos[2] -= 18.0; // Aim for torso
			float dist = GetVectorDistance(projPos, targetPos);
			if (dist < bestDist)
			{
				bestDist = dist;
				bestTarget = c;
				bestPos = targetPos;
			}
		}

		if (bestTarget != -1)
		{
			float desired[3], curDir[3], newDir[3], newVel[3], newAng[3];
			SubtractVectors(bestPos, projPos, desired);
			NormalizeVector(desired, desired);

			curDir = vel;
			NormalizeVector(curDir, curDir);

			// Smooth steering blend
			const float turnRate = 0.18;
			newDir[0] = curDir[0] * (1.0 - turnRate) + desired[0] * turnRate;
			newDir[1] = curDir[1] * (1.0 - turnRate) + desired[1] * turnRate;
			newDir[2] = curDir[2] * (1.0 - turnRate) + desired[2] * turnRate;
			NormalizeVector(newDir, newDir);

			ScaleVector(newDir, speed);
			newVel = newDir;
			GetVectorAngles(newVel, newAng);
			TeleportEntity(ent, NULL_VECTOR, newAng, newVel);
		}
	}
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (attacker <= 0 || attacker > MaxClients || victim <= 0 || victim > MaxClients || attacker == victim)
		return Plugin_Continue;

	if (!IsClientInGame(attacker) || !IsClientInGame(victim) || damage <= 0.0)
		return Plugin_Continue;

	if (!IsForgeAllowed(attacker, false))
		return Plugin_Continue;

	if (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available)
	{
		if (!Dim_IsSameDimension(attacker, victim))
			return Plugin_Continue;
	}

	int slot = ResolveDamageSlot(attacker, weapon);
	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[attacker][slot].active)
		return Plugin_Continue;

	bool changed = false;

	if (g_ClientForge[attacker][slot].noFalloff)
	{
		if ((damagetype & (DMG_USEDISTANCEMOD | DMG_HALF_FALLOFF)) != 0)
		{
			damagetype &= ~(DMG_USEDISTANCEMOD | DMG_HALF_FALLOFF);
			changed = true;
		}
		if ((damagetype & DMG_BLAST) != 0 && (damagetype & DMG_RADIUS_MAX) == 0)
		{
			damagetype |= DMG_RADIUS_MAX;
			changed = true;
		}
	}

	int projType = g_ClientForge[attacker][slot].projType;
	if (projType == 1 && (damagetype & DMG_BULLET) != 0)
	{
		float baseFloor = (g_ClientForge[attacker][slot].pelletsMult > 1.05) ? 16.0 : 45.0;
		float targetMin = baseFloor * g_ClientForge[attacker][slot].dmgMult;
		if (damage < targetMin)
		{
			damage = targetMin;
			changed = true;
		}
	}
	else if (projType >= 2 && inflictor > MaxClients && IsValidEntity(inflictor))
	{
		char cls[32];
		GetEntityClassname(inflictor, cls, sizeof(cls));
		if (strncmp(cls, "tf_projectile_", 14) == 0)
		{
			// Overridden projectiles fired from pellet/rapidfire weapons inherit tiny per-pellet damage.
			// Apply a proper projectile base damage floor scaled by the recipe's dmgMult.
			float baseFloor = 0.0;
			switch (projType)
			{
				case 2, 3, 8, 17: baseFloor = 85.0; // Rockets, Pills, Arrows, Cannonballs
				case 6, 11, 13, 18: baseFloor = 45.0; // Flares, Crossbow Bolts, Rescue Bolts
				case 12:          baseFloor = 30.0; // Festive Ornaments
				case 5:           baseFloor = 15.0; // Syringes
			}

			float targetMin = baseFloor * g_ClientForge[attacker][slot].dmgMult;
			if (damage < targetMin)
			{
				damage = targetMin;
				changed = true;
			}
		}
	}

	return changed ? Plugin_Changed : Plugin_Continue;
}

int ResolveDamageSlot(int attacker, int weapon)
{
	if (weapon > MaxClients && IsValidEntity(weapon))
	{
		for (int s = 0; s < MAX_SLOTS; s++)
		{
			if (GetPlayerWeaponSlot(attacker, s) == weapon)
				return s;
		}
	}
	return GetActiveWeaponSlot(attacker);
}

void FireForgeHitscanVolley(int client, ForgeRecipe r)
{
	float eyePos[3], eyeAng[3], fwd[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	int pellets = RoundToNearest(r.pelletsMult);
	if (pellets < 1) pellets = 1;
	if (pellets > 12) pellets = 12;

	float spreadDeg = 0.0;
	if (r.spreadMult > 0.05)
	{
		spreadDeg = (pellets > 1 ? 3.2 : 1.2) * r.spreadMult;
		if (spreadDeg > 18.0) spreadDeg = 18.0;
	}

	float baseDmg = (pellets > 1) ? 20.0 : 55.0;
	int team = GetClientTeam(client);
	bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available);

	float startPos[3];
	startPos[0] = eyePos[0] + fwd[0] * 18.0;
	startPos[1] = eyePos[1] + fwd[1] * 18.0;
	startPos[2] = eyePos[2] + fwd[2] * 18.0 - 4.0;

	int col[4] = { 255, 225, 110, 210 };
	EmitSoundToAll("weapons/shotgun_shoot.wav", client, SNDCHAN_WEAPON, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75);

	for (int p = 0; p < pellets; p++)
	{
		float shotAng[3];
		shotAng[0] = eyeAng[0] + GetRandomFloat(-spreadDeg, spreadDeg);
		shotAng[1] = eyeAng[1] + GetRandomFloat(-spreadDeg, spreadDeg);
		shotAng[2] = 0.0;

		Handle tr = TR_TraceRayFilterEx(eyePos, shotAng, MASK_SHOT, RayType_Infinite, TraceFilter_ExcludeSelf, client);
		float endPos[3], normal[3];
		int hitEnt = -1;
		if (TR_DidHit(tr))
		{
			TR_GetEndPosition(endPos, tr);
			TR_GetPlaneNormal(tr, normal);
			hitEnt = TR_GetEntityIndex(tr);
		}
		else
		{
			float sFwd[3];
			GetAngleVectors(shotAng, sFwd, NULL_VECTOR, NULL_VECTOR);
			endPos[0] = eyePos[0] + sFwd[0] * 4096.0;
			endPos[1] = eyePos[1] + sFwd[1] * 4096.0;
			endPos[2] = eyePos[2] + sFwd[2] * 4096.0;
		}
		delete tr;

		if (g_iBeamSprite != -1 && p < 6)
		{
			TE_SetupBeamPoints(startPos, endPos, g_iBeamSprite, 0, 0, 0, 0.08, 1.3, 0.4, 0, 0.0, col, 0);
			TE_SendToAll();
		}

		if (hitEnt > 0 && hitEnt <= MaxClients && IsClientInGame(hitEnt) && IsPlayerAlive(hitEnt) && GetClientTeam(hitEnt) != team)
		{
			if (!hasDim || Dim_IsSameDimension(client, hitEnt))
			{
				float finalDmg = baseDmg * r.dmgMult;
				if (!r.noFalloff)
				{
					float dist = GetVectorDistance(eyePos, endPos);
					if (dist > 512.0)
					{
						float falloff = 1.0 - ((dist - 512.0) / 1536.0) * 0.45;
						if (falloff < 0.55) falloff = 0.55;
						finalDmg *= falloff;
					}
				}
				SDKHooks_TakeDamage(hitEnt, client, client, finalDmg, DMG_BULLET);
			}
		}
		else if (hitEnt == 0 && p < 3)
		{
			TE_SetupSparks(endPos, normal, 1, 1);
			TE_SendToAll();
		}
	}
}

public Action TF2_CalcIsAttackCritical(int client, int weapon, char[] weaponname, bool &result)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	if (weapon <= MaxClients || !IsValidEntity(weapon))
		return Plugin_Continue;

	int slot = -1;
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		if (GetPlayerWeaponSlot(client, s) == weapon)
		{
			slot = s;
			break;
		}
	}
	if (slot == -1 || !g_ClientForge[client][slot].active)
		return Plugin_Continue;

	if (!IsForgeAllowed(client, false))
		return Plugin_Continue;

	// Edict safety brake: never spawn extra synthetic volleys or projectiles near TF2's 2048 edict cap
	if (GetEntityCount() > 1750)
		return Plugin_Continue;

	float now = GetGameTime();

	// 1. Projectile/Melee weapon overridden to Bullets (Hitscan): defer 1 frame out of CalcIsAttackCritical!
	if (g_ClientForge[client][slot].projType == 1 && IsNativeProjectileWeapon(weapon, slot))
	{
		if (now >= g_fNextHitscanShot[client])
		{
			g_fNextHitscanShot[client] = now + 0.04;
			DataPack dp = new DataPack();
			dp.WriteCell(GetClientUserId(client));
			dp.WriteCell(slot);
			RequestFrame(Frame_FireHitscanVolley, dp);
		}
		return Plugin_Continue;
	}

	// 2. Melee weapon overridden to a projectile: defer 1 frame out of CalcIsAttackCritical!
	if (slot == 2 && g_ClientForge[client][2].projType >= 2)
	{
		if (now >= g_fNextMeleeProj[client])
		{
			g_fNextMeleeProj[client] = now + 0.08;
			RequestFrame(Frame_FireMeleeProjectile, GetClientUserId(client));
		}
	}
	return Plugin_Continue;
}

public void Frame_FireHitscanVolley(DataPack dp)
{
	dp.Reset();
	int client = GetClientOfUserId(dp.ReadCell());
	int slot = dp.ReadCell();
	delete dp;

	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client) || slot < 0 || slot >= MAX_SLOTS)
		return;
	if (!g_ClientForge[client][slot].active || g_ClientForge[client][slot].projType != 1 || !IsForgeAllowed(client, false))
		return;

	FireForgeHitscanVolley(client, g_ClientForge[client][slot]);
}

public void Frame_FireMeleeProjectile(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;
	if (!g_ClientForge[client][2].active || g_ClientForge[client][2].projType < 2 || !IsForgeAllowed(client, false))
		return;

	FireMeleeOverrideProjectile(client, g_ClientForge[client][2]);
}

void FireMeleeOverrideProjectile(int client, ForgeRecipe r)
{
	char cls[36];
	float baseSpeed = 1200.0;
	float upArc = 0.0;
	float baseDmg = 65.0;

	switch (r.projType)
	{
		case 2:  { strcopy(cls, sizeof(cls), "tf_projectile_rocket");       baseSpeed = 1100.0; upArc = 0.0;   baseDmg = 90.0; }
		case 3:  { strcopy(cls, sizeof(cls), "tf_projectile_pipe");         baseSpeed = 1215.0; upArc = 180.0; baseDmg = 100.0; }
		case 5:  { strcopy(cls, sizeof(cls), "tf_projectile_syringe");      baseSpeed = 1000.0; upArc = 60.0;  baseDmg = 20.0; }
		case 6:  { strcopy(cls, sizeof(cls), "tf_projectile_rocket");       baseSpeed = 1900.0; upArc = 25.0;  baseDmg = 45.0; }
		case 8:  { strcopy(cls, sizeof(cls), "tf_projectile_arrow");        baseSpeed = 2300.0; upArc = 40.0;  baseDmg = 85.0; }
		case 11: { strcopy(cls, sizeof(cls), "tf_projectile_healing_bolt"); baseSpeed = 2400.0; upArc = 0.0;   baseDmg = 65.0; }
		case 17: { strcopy(cls, sizeof(cls), "tf_projectile_pipe");         baseSpeed = 1450.0; upArc = 160.0; baseDmg = 100.0; }
		case 18: { strcopy(cls, sizeof(cls), "tf_projectile_arrow");        baseSpeed = 2400.0; upArc = 0.0;   baseDmg = 55.0; }
		default: return;
	}

	int proj = CreateEntityByName(cls);
	if (proj == -1)
		return;

	int team = GetClientTeam(client);
	int meleeWep = GetPlayerWeaponSlot(client, 2);
	float eyePos[3], eyeAng[3], fwd[3], spawnPos[3], vel[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
	NormalizeVector(fwd, fwd);

	float speedMult = (r.projSpeed > 0.1) ? r.projSpeed : 1.0;
	spawnPos[0] = eyePos[0] + fwd[0] * 48.0;
	spawnPos[1] = eyePos[1] + fwd[1] * 48.0;
	spawnPos[2] = eyePos[2] + fwd[2] * 48.0;

	vel[0] = fwd[0] * (baseSpeed * speedMult);
	vel[1] = fwd[1] * (baseSpeed * speedMult);
	vel[2] = fwd[2] * (baseSpeed * speedMult) + upArc;

	bool isBoltOrArrow = (r.projType == 8 || r.projType == 11 || r.projType == 18);

	if (HasEntProp(proj, Prop_Send, "m_CollisionGroup"))
		SetEntProp(proj, Prop_Send, "m_CollisionGroup", 24); // TFCOLLISION_GROUP_ROCKETS

	if (HasEntProp(proj, Prop_Send, "m_iTeamNum"))
		SetEntProp(proj, Prop_Send, "m_iTeamNum", team);
	if (HasEntProp(proj, Prop_Send, "m_hOwnerEntity"))
		SetEntPropEnt(proj, Prop_Send, "m_hOwnerEntity", client);
	if (HasEntProp(proj, Prop_Send, "m_hThrower"))
		SetEntPropEnt(proj, Prop_Send, "m_hThrower", client);
	if (meleeWep > MaxClients && IsValidEntity(meleeWep) && HasEntProp(proj, Prop_Send, "m_hLauncher"))
		SetEntPropEnt(proj, Prop_Send, "m_hLauncher", meleeWep);
	if (HasEntProp(proj, Prop_Data, "m_flDamage"))
		SetEntPropFloat(proj, Prop_Data, "m_flDamage", baseDmg * r.dmgMult);
	if (HasEntProp(proj, Prop_Send, "m_flDamage"))
		SetEntPropFloat(proj, Prop_Send, "m_flDamage", baseDmg * r.dmgMult);
	if (HasEntProp(proj, Prop_Data, "m_DmgRadius"))
		SetEntPropFloat(proj, Prop_Data, "m_DmgRadius", 146.0 * r.blastMult);
	if (HasEntProp(proj, Prop_Send, "m_DmgRadius"))
		SetEntPropFloat(proj, Prop_Send, "m_DmgRadius", 146.0 * r.blastMult);
	if ((r.projType == 3 || r.projType == 17) && HasEntProp(proj, Prop_Send, "m_iType"))
		SetEntProp(proj, Prop_Send, "m_iType", 0);

	DispatchSpawn(proj);

	// Bare CreateEntityByName("tf_projectile_arrow" / "tf_projectile_healing_bolt") skips TF2's InitArrow(),
	// leaving them model-less (invisible) and SOLID_NONE (passing through map geometry). Initialize both explicitly!
	if (r.projType == 6)
	{
		PrecacheModel("models/weapons/w_models/w_flaregun_shell.mdl", true);
		SetEntityModel(proj, "models/weapons/w_models/w_flaregun_shell.mdl");
		SetEntityRenderMode(proj, RENDER_TRANSCOLOR);
		SetEntityRenderColor(proj, 255, 110, 20, 255);
		IgniteEntity(proj, 4.0);
	}
	else if (isBoltOrArrow)
	{
		int skin = (team == 3) ? 1 : 0;
		if (r.projType == 8)
		{
			SetEntityModel(proj, "models/weapons/w_models/w_arrow.mdl");
			SetEntityGravity(proj, 0.25);
		}
		else if (r.projType == 11)
		{
			SetEntityModel(proj, "models/weapons/w_models/w_syringe_proj.mdl");
			if (HasEntProp(proj, Prop_Send, "m_flModelScale"))
				SetEntPropFloat(proj, Prop_Send, "m_flModelScale", 1.9);
			SetEntityGravity(proj, 0.20);
		}
		else if (r.projType == 18)
		{
			SetEntityModel(proj, "models/weapons/w_models/w_repair_claw.mdl");
			SetEntityGravity(proj, 0.15);
		}

		if (HasEntProp(proj, Prop_Send, "m_nSkin"))
			SetEntProp(proj, Prop_Send, "m_nSkin", skin);

		SetEntityMoveType(proj, MOVETYPE_FLYGRAVITY);
		SetEntProp(proj, Prop_Send, "m_nSolidType", 2);    // SOLID_BBOX
		SetEntProp(proj, Prop_Send, "m_usSolidFlags", 12); // FSOLID_NOT_SOLID | FSOLID_TRIGGER
		float mins[3] = { -2.0, -2.0, -2.0 };
		float maxs[3] = {  2.0,  2.0,  2.0 };
		SetEntPropVector(proj, Prop_Send, "m_vecMins", mins);
		SetEntPropVector(proj, Prop_Send, "m_vecMaxs", maxs);

		// Crisp 0-edict tracer trail so arrows, Crossbow bolts & Rescue Ranger claws read clearly in flight
		if (g_iBeamSprite != -1)
		{
			int trailCol[4];
			if (r.projType == 8)
			{
				trailCol = { 245, 235, 200, 175 };
			}
			else if (r.projType == 11)
			{
				if (team == 3) trailCol = { 80, 185, 255, 225 };
				else           trailCol = { 255, 90, 90, 225 };
			}
			else
			{
				if (team == 3) trailCol = { 65, 225, 255, 235 };
				else           trailCol = { 255, 165, 50, 235 };
			}
			TE_SetupBeamFollow(proj, g_iBeamSprite, 0, 0.28, (r.projType == 8) ? 1.8 : 2.6, 0.4, 1, trailCol);
			TE_SendToAll();
		}
	}

	if (HasEntProp(proj, Prop_Send, "m_vInitialVelocity"))
		SetEntPropVector(proj, Prop_Send, "m_vInitialVelocity", vel);
	TeleportEntity(proj, spawnPos, eyeAng, vel);

	// Register impact damage handler so melee-fired projectiles (e.g. Third Degree), flares, arrows & bolts always deal real damage / heal!
	float blastRad = (r.projType == 2 || r.projType == 3 || r.projType == 17) ? (160.0 * r.blastMult) : 0.0;
	bool ignite = (r.projType == 6);
	bool healAllies = (r.projType == 11);
	RegisterCustomForgeProjectile(proj, client, 4, baseDmg * r.dmgMult, blastRad, ignite, healAllies);
}

public void Hook_OnTakeDamagePost(int victim, int attacker, int inflictor, float damage, int damagetype, int weapon, const float damageForce[3], const float damagePosition[3])
{
	if (g_bInForgeDamagePost)
		return;

	if (attacker <= 0 || attacker > MaxClients || victim <= 0 || victim > MaxClients || attacker == victim)
		return;

	if (!IsClientInGame(attacker) || !IsClientInGame(victim) || !IsPlayerAlive(victim))
		return;

	// Never trigger Forge on-hit debuffs (Jarate/Milk/Ignite/Bleed) or Lifesteal/Ammo on teammates!
	if (GetClientTeam(attacker) == GetClientTeam(victim))
		return;

	// Also skip /friendly, /god, or invulnerable targets
	if (GetEntProp(victim, Prop_Data, "m_takedamage") == 0)
		return;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(victim))
		return;
	if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(victim))
		return;

	if (damage <= 0.0 || !IsForgeAllowed(attacker, false))
		return;

	// Never re-trigger On-Hit effects or lifesteal from Burn/Bleed DoT ticks!
	// Note: Bleed DoT has DMG_SLASH with weapon == -1 (<= MaxClients), whereas bladed melee swings have a valid weapon entity!
	if ((damagetype & DMG_BURN) != 0 || ((damagetype & DMG_SLASH) != 0 && weapon <= MaxClients))
		return;

	if (GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available)
	{
		if (!Dim_IsSameDimension(attacker, victim))
			return;
	}

	int slot = ResolveDamageSlot(attacker, weapon);
	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[attacker][slot].active)
		return;

	float now = GetGameTime();

	// Exact Vampire Lifesteal (+10/+25/+50 HP per hit, up to 150% overheal cap)
	int steal = g_ClientForge[attacker][slot].lifesteal;
	if (steal > 0 && IsPlayerAlive(attacker))
	{
		if (now >= g_fNextLifesteal[attacker])
		{
			g_fNextLifesteal[attacker] = now + 0.05;
			int curHp = GetClientHealth(attacker);
			int maxHp = GetEntProp(attacker, Prop_Data, "m_iMaxHealth");
			int overhealCap = RoundToFloor(float(maxHp) * 1.5);
			if (curHp < overhealCap)
			{
				int newHp = curHp + steal;
				if (newHp > overhealCap)
					newHp = overhealCap;
				SetEntityHealth(attacker, newHp);
			}
		}
	}

	// Ammo / Metal (Scrap) On Hit (+10/+25/+50 reserve ammo & Engineer metal + small clip refund)
	int ammoGain = g_ClientForge[attacker][slot].ammoOnHit;
	if (ammoGain > 0 && IsPlayerAlive(attacker))
	{
		if (now >= g_fNextAmmoGain[attacker])
		{
			g_fNextAmmoGain[attacker] = now + 0.05;

			// Engineer Metal / Scrap (m_iAmmo index 3, capped at 200)
			if (TF2_GetPlayerClass(attacker) == TFClass_Engineer)
			{
				int curMetal = GetEntProp(attacker, Prop_Send, "m_iAmmo", _, 3);
				if (curMetal < 200)
				{
					int newMetal = curMetal + ammoGain;
					if (newMetal > 200)
						newMetal = 200;
					SetEntProp(attacker, Prop_Send, "m_iAmmo", newMetal, _, 3);
				}
			}

			// Active slot reserve ammo + clip refill
			int wep = GetPlayerWeaponSlot(attacker, slot);
			if (wep > MaxClients && IsValidEntity(wep))
			{
				if (HasEntProp(wep, Prop_Send, "m_iPrimaryAmmoType"))
				{
					int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType");
					if (ammoType > 0 && ammoType < 32)
					{
						int curAmmo = GetEntProp(attacker, Prop_Send, "m_iAmmo", _, ammoType);
						if (curAmmo < 200)
						{
							int newAmmo = curAmmo + ammoGain;
							if (newAmmo > 200)
								newAmmo = 200;
							SetEntProp(attacker, Prop_Send, "m_iAmmo", newAmmo, _, ammoType);
						}
					}
				}
				if (HasEntProp(wep, Prop_Send, "m_iClip1"))
				{
					int curClip = GetEntProp(wep, Prop_Send, "m_iClip1");
					if (curClip >= 0 && curClip < 50)
					{
						int clipAdd = (ammoGain >= 50) ? 4 : ((ammoGain >= 25) ? 2 : 1);
						SetEntProp(wep, Prop_Send, "m_iClip1", curClip + clipAdd);
					}
				}
			}
		}
	}

	// Reliable Mega Yeet knockback (works on every weapon, including Flamethrower/Dragon's Fury/Hitscan/Melee)
	if (g_ClientForge[attacker][slot].kbMode == view_as<int>(KB_MegaYeet))
	{
		float eyeAng[3], fwd[3];
		GetClientEyeAngles(attacker, eyeAng);
		GetAngleVectors(eyeAng, fwd, NULL_VECTOR, NULL_VECTOR);
		NormalizeVector(fwd, fwd);
		ScaleVector(fwd, 950.0);
		fwd[2] = 420.0;
		TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, fwd);
	}

	// Overridden Flare projectile (projType == 6) always ignites on hit
	if (g_ClientForge[attacker][slot].projType == 6 && inflictor > MaxClients && IsValidEntity(inflictor))
	{
		char infCls[32];
		GetEntityClassname(inflictor, infCls, sizeof(infCls));
		if (StrEqual(infCls, "tf_projectile_flare", false))
		{
			DataPack dpFlare = new DataPack();
			dpFlare.WriteCell(GetClientUserId(victim));
			dpFlare.WriteCell(GetClientUserId(attacker));
			dpFlare.WriteCell(view_as<int>(OnHit_Ignite));
			RequestFrame(Frame_ApplyDeferredOnHit, dpFlare);
		}
	}

	// Guard against multi-pellet shotgun hits stacking DoT (especially TF2_MakeBleed!)
	if (now < g_fNextOnHit[attacker][victim])
		return;
	g_fNextOnHit[attacker][victim] = now + 0.35;

	OnHitEffect eff = view_as<OnHitEffect>(g_ClientForge[attacker][slot].onHitEffect);
	if (eff != OnHit_None)
	{
		// Defer on-hit conditions by 1 frame so nested Third Degree Medic-beam damage transfers never corrupt TF2's damage stack!
		DataPack dp = new DataPack();
		dp.WriteCell(GetClientUserId(victim));
		dp.WriteCell(GetClientUserId(attacker));
		dp.WriteCell(view_as<int>(eff));
		RequestFrame(Frame_ApplyDeferredOnHit, dp);
	}
}

public void Frame_ApplyDeferredOnHit(DataPack dp)
{
	dp.Reset();
	int victim = GetClientOfUserId(dp.ReadCell());
	int attacker = GetClientOfUserId(dp.ReadCell());
	OnHitEffect eff = view_as<OnHitEffect>(dp.ReadCell());
	delete dp;

	if (attacker <= 0 || !IsClientInGame(attacker) || victim <= 0 || !IsClientInGame(victim) || !IsPlayerAlive(victim))
		return;

	g_bInForgeDamagePost = true;
	switch (eff)
	{
		case OnHit_Ignite:
			TF2_IgnitePlayer(victim, attacker, 3.0);
		case OnHit_Bleed:
		{
			if (!TF2_IsPlayerInCondition(victim, TFCond_Bleeding))
				TF2_MakeBleed(victim, attacker, 4.0);
		}
		case OnHit_Jarate:
			TF2_AddCondition(victim, TFCond_Jarated, 5.0, attacker);
		case OnHit_MadMilk:
			TF2_AddCondition(victim, TFCond_Milked, 5.0, attacker);
		case OnHit_SpeedBoost:
			TF2_AddCondition(attacker, TFCond_SpeedBuffAlly, 3.0);
		case OnHit_MiniCrits:
			TF2_AddCondition(attacker, TFCond_Buffed, 3.0);
	}
	g_bInForgeDamagePost = false;
}

// =========================================================================
// Commands
// =========================================================================

public Action Command_Forge(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsForgeAllowed(client, true))
		return Plugin_Handled;

	g_iEditSlot[client] = GetActiveWeaponSlot(client);
	ShowForgeMainMenu(client);
	return Plugin_Handled;
}

public Action Command_ForgeReset(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	bool hadSpecWeapon = false;
	for (int s = 0; s < MAX_SLOTS; s++)
	{
		if (g_ClientForge[client][s].specDefIndex > 0)
			hadSpecWeapon = true;
	}

	StripAllClientForges(client);
	ResetAllClientSlots(client);
	SaveAllClientForgeSlots(client);
	if (hadSpecWeapon && IsPlayerAlive(client))
		TF2_RegeneratePlayer(client);

	PrintToChat(client, "%s All forged weapons and custom stats reset to stock.", FORGE_TAG);
	return Plugin_Handled;
}

public Action Command_ForgePublish(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsForgeAllowed(client, true))
		return Plugin_Handled;

	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return Plugin_Handled;
	}

	int slot = GetActiveWeaponSlot(client);
	if (!g_ClientForge[client][slot].active)
	{
		PrintToChat(client, "%s Your current weapon has no active forge modifiers. Use \x03!forge\x01 first!", FORGE_TAG);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!forgepublish <Recipe Name>\x01 (e.g. !forgepublish Rocket Sniper)", FORGE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextPublish[client])
	{
		PrintToChat(client, "%s Please wait %.0fs before publishing another recipe.", FORGE_TAG, g_fNextPublish[client] - now);
		return Plugin_Handled;
	}

	char rawName[64];
	GetCmdArgString(rawName, sizeof(rawName));
	TrimString(rawName);
	StripQuotes(rawName);

	if (strlen(rawName) < 2 || strlen(rawName) > 40)
	{
		PrintToChat(client, "%s Recipe name must be between 2 and 40 characters.", FORGE_TAG);
		return Plugin_Handled;
	}

	PromptPublishWithWeaponChoice(client, 0, slot, rawName);
	return Plugin_Handled;
}

void PromptPublishWithWeaponChoice(int client, int updateRecipeId, int slot, const char[] recipeName)
{
	int specDef = -1;
	char specCls[64], specWepName[64];
	specCls[0] = '\0';
	specWepName[0] = '\0';

	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep > MaxClients && IsValidEntity(wep) && HasEntProp(wep, Prop_Send, "m_iItemDefinitionIndex"))
	{
		specDef = GetEntProp(wep, Prop_Send, "m_iItemDefinitionIndex");
		GetEntityClassname(wep, specCls, sizeof(specCls));
		#if defined __tf_econ_data_included
		if (!g_bHasTF2Econ || !TF2Econ_GetItemName(specDef, specWepName, sizeof(specWepName)) || specWepName[0] == '\0')
			strcopy(specWepName, sizeof(specWepName), specCls);
		#else
		strcopy(specWepName, sizeof(specWepName), specCls);
		#endif
	}

	g_PendingPublish[client].valid = true;
	g_PendingPublish[client].updateRecipeId = updateRecipeId;
	g_PendingPublish[client].slot = slot;
	strcopy(g_PendingPublish[client].name, sizeof(g_PendingPublish[].name), recipeName);
	g_PendingPublish[client].specDef = specDef;
	strcopy(g_PendingPublish[client].specCls, sizeof(g_PendingPublish[].specCls), specCls);
	strcopy(g_PendingPublish[client].specWepName, sizeof(g_PendingPublish[].specWepName), specWepName);

	if (specDef <= 0 || specCls[0] == '\0')
	{
		ExecutePendingPublish(client, false);
		return;
	}

	Menu menu = new Menu(Handler_PublishAttachPrompt);
	if (updateRecipeId > 0)
		menu.SetTitle("Update Recipe: \"%s\"\nAttach your current weapon (%s)?", recipeName, specWepName);
	else
		menu.SetTitle("Publish Recipe: \"%s\"\nAttach your current weapon (%s)?", recipeName, specWepName);

	char yesLine[96];
	FormatEx(yesLine, sizeof(yesLine), "Yes — Attach %s to this recipe", specWepName);
	menu.AddItem("yes", yesLine);
	menu.AddItem("no", "No — Publish Forge Stats Only (any weapon)");
	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_PublishAttachPrompt(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (client > 0 && client <= MaxClients)
			g_PendingPublish[client].valid = false;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[8];
	menu.GetItem(item, info, sizeof(info));
	ExecutePendingPublish(client, StrEqual(info, "yes"));
	return 0;
}

void ExecutePendingPublish(int client, bool attachWeapon)
{
	if (!g_PendingPublish[client].valid || g_hDB == null || !IsClientInGame(client))
		return;

	PendingPublishInfo p;
	p = g_PendingPublish[client];
	g_PendingPublish[client].valid = false;

	int slot = p.slot;
	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[client][slot].active)
	{
		PrintToChat(client, "%s Your selected weapon slot no longer has active forge modifiers.", FORGE_TAG);
		return;
	}

	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	int specDef = attachWeapon ? p.specDef : -1;
	char escSpecCls[128], escSpecWepName[128];
	if (attachWeapon)
	{
		g_hDB.Escape(p.specCls, escSpecCls, sizeof(escSpecCls));
		g_hDB.Escape(p.specWepName, escSpecWepName, sizeof(escSpecWepName));
	}
	else
	{
		escSpecCls[0] = '\0';
		escSpecWepName[0] = '\0';
	}

	char steamId[32], escSteam[64];
	GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	if (p.updateRecipeId > 0)
	{
		char query[1280];
		Format(query, sizeof(query),
			"UPDATE weapon_forge_recipes SET "
			... "proj_type = %d, dmg_mult = %.2f, fire_rate = %.2f, clip_mult = %.2f, reload_mult = %.2f, "
			... "blast_mult = %.2f, proj_speed = %.2f, kb_mode = %d, lifesteal = %d, ammo_on_hit = %d, onhit_effect = %d, "
			... "homing = %d, spread_mult = %.2f, no_falloff = %d, pellets_mult = %.2f, ability = %d, melee_range = %.2f, "
			... "special_stat = %.2f, proj_model = %d, perk = %d, "
			... "spec_defindex = %d, spec_classname = '%s', spec_wepname = '%s' "
			... "WHERE id = %d AND author_steamid = '%s';",
			r.projType, r.dmgMult, r.fireRate, r.clipMult, r.reloadMult,
			r.blastMult, r.projSpeed, r.kbMode, r.lifesteal, r.ammoOnHit, r.onHitEffect,
			r.homing ? 1 : 0, r.spreadMult, r.noFalloff ? 1 : 0, r.pelletsMult, r.ability, r.meleeRange,
			r.specialStat, r.projModel, r.perk,
			specDef, escSpecCls, escSpecWepName, p.updateRecipeId, escSteam);
		g_hDB.Query(SQL_OnGenericResult, query);
		PrintToChat(client, "%s Updated your published recipe \x03%s\x01 with your current active weapon build!", FORGE_TAG, p.name);
		ShowMyPublishedRecipes(client);
		return;
	}

	g_fNextPublish[client] = GetGameTime() + 15.0;

	char authorName[64], escName[128], escAuthor[128];
	GetClientName(client, authorName, sizeof(authorName));
	g_hDB.Escape(p.name, escName, sizeof(escName));
	g_hDB.Escape(authorName, escAuthor, sizeof(escAuthor));

	char query[1280];
	Format(query, sizeof(query),
		"INSERT INTO weapon_forge_recipes "
		... "(name, author_name, author_steamid, uses, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, spec_defindex, spec_classname, spec_wepname, special_stat, proj_model, perk, created_at) "
		... "VALUES ('%s', '%s', '%s', 0, %d, %.2f, %.2f, %.2f, %.2f, %.2f, %.2f, %d, %d, %d, %d, %d, %.2f, %d, %.2f, %d, %.2f, %d, '%s', '%s', %.2f, %d, %d, %d);",
		escName, escAuthor, escSteam,
		r.projType, r.dmgMult, r.fireRate, r.clipMult, r.reloadMult, r.blastMult, r.projSpeed,
		r.kbMode, r.lifesteal, r.ammoOnHit, r.onHitEffect, r.homing ? 1 : 0, r.spreadMult, r.noFalloff ? 1 : 0, r.pelletsMult, r.ability, r.meleeRange,
		specDef, escSpecCls, escSpecWepName, r.specialStat, r.projModel, r.perk, GetTime());

	DataPack dp = new DataPack();
	dp.WriteCell(GetClientUserId(client));
	dp.WriteString(p.name);
	g_hDB.Query(SQL_OnPublishRecipe, query, dp);
}

public Action Command_ForgeDelete(int client, int args)
{
	if (g_hDB == null)
		return Plugin_Handled;

	if (args < 1)
	{
		ReplyToCommand(client, "[Weapon Forge] Usage: !forgedelete <recipe_id>");
		return Plugin_Handled;
	}

	char arg[16];
	GetCmdArg(1, arg, sizeof(arg));
	int id = StringToInt(arg);
	if (id <= 0)
	{
		ReplyToCommand(client, "[Weapon Forge] Invalid recipe ID.");
		return Plugin_Handled;
	}

	char query[128];
	Format(query, sizeof(query), "DELETE FROM weapon_forge_recipes WHERE id = %d;", id);
	g_hDB.Query(SQL_OnGenericResult, query);
	ReplyToCommand(client, "[Weapon Forge] Deleted community recipe #%d (if it existed).", id);
	return Plugin_Handled;
}

// =========================================================================
// Menus
// =========================================================================

void GetSlotLabel(int slot, char[] out, int maxlen)
{
	switch (slot)
	{
		case 0: strcopy(out, maxlen, "Primary");
		case 1: strcopy(out, maxlen, "Secondary");
		case 2: strcopy(out, maxlen, "Melee");
		default: strcopy(out, maxlen, "Weapon");
	}
}

void GetProjectileLabel(int projType, char[] out, int maxlen)
{
	switch (projType)
	{
		case 0:  strcopy(out, maxlen, "Default");
		case 1:  strcopy(out, maxlen, "Bullets");
		case 2:  strcopy(out, maxlen, "Rockets");
		case 3:  strcopy(out, maxlen, "Grenade Pills");
		case 5:  strcopy(out, maxlen, "Syringes");
		case 6:  strcopy(out, maxlen, "Flares");
		case 8:  strcopy(out, maxlen, "Huntsman Arrows");
		case 11: strcopy(out, maxlen, "Crossbow Bolts");
		case 12: strcopy(out, maxlen, "Cow Mangler Plasma");
		case 13: strcopy(out, maxlen, "Energy Bolts");
		case 17: strcopy(out, maxlen, "Cannonballs");
		case 18: strcopy(out, maxlen, "Rescue Bolts");
		default: Format(out, maxlen, "Type #%d", projType);
	}
}

void GetKBLabel(int kbMode, char[] out, int maxlen)
{
	switch (view_as<KnockbackMode>(kbMode))
	{
		case KB_None:      strcopy(out, maxlen, "Off");
		case KB_Airblast:  strcopy(out, maxlen, "Airblast Push");
		case KB_SkyLaunch: strcopy(out, maxlen, "Sky Launcher");
		case KB_MegaYeet:  strcopy(out, maxlen, "Mega Yeet");
		default:           strcopy(out, maxlen, "Off");
	}
}

void GetOnHitLabel(int eff, char[] out, int maxlen)
{
	switch (view_as<OnHitEffect>(eff))
	{
		case OnHit_None:       strcopy(out, maxlen, "None");
		case OnHit_Ignite:     strcopy(out, maxlen, "Ignite (3s)");
		case OnHit_Bleed:      strcopy(out, maxlen, "Bleed (4s)");
		case OnHit_Jarate:     strcopy(out, maxlen, "Jarate (5s)");
		case OnHit_MadMilk:    strcopy(out, maxlen, "Mad Milk (5s)");
		case OnHit_SpeedBoost: strcopy(out, maxlen, "Speed Boost (3s)");
		case OnHit_MiniCrits:  strcopy(out, maxlen, "Mini-Crits (3s)");
		default:               strcopy(out, maxlen, "None");
	}
}

void GetAbilityLabel(int ab, char[] out, int maxlen)
{
	switch (view_as<ForgeAbility>(ab))
	{
		case Ability_None:         strcopy(out, maxlen, "None");
		case Ability_LaserBeam:    strcopy(out, maxlen, "Laser Beam (MOUSE3)");
		case Ability_ThrowGrenade: strcopy(out, maxlen, "Throw Grenade (MOUSE3)");
		case Ability_CleaverThrow: strcopy(out, maxlen, "Knife/Cleaver Throw (MOUSE3)");
		case Ability_Fireball:     strcopy(out, maxlen, "Throw Flare/Fireball (MOUSE3)");
		default:                   strcopy(out, maxlen, "None");
	}
}

void GetFireRateLabel(float val, char[] out, int maxlen)
{
	if (FloatAbs(val - 0.20) < 0.02)      strcopy(out, maxlen, "5.0x Faster (Hyper)");
	else if (FloatAbs(val - 0.33) < 0.02) strcopy(out, maxlen, "3.0x Faster (Rapid)");
	else if (FloatAbs(val - 0.50) < 0.02) strcopy(out, maxlen, "2.0x Faster");
	else if (FloatAbs(val - 0.75) < 0.02) strcopy(out, maxlen, "1.3x Faster");
	else if (FloatAbs(val - 1.00) < 0.02) strcopy(out, maxlen, "Normal (1.0x)");
	else if (FloatAbs(val - 1.50) < 0.02) strcopy(out, maxlen, "1.5x Slower");
	else if (FloatAbs(val - 2.00) < 0.02) strcopy(out, maxlen, "2.0x Slower");
	else if (FloatAbs(val - 3.00) < 0.02) strcopy(out, maxlen, "3.0x Slower");
	else if (val < 1.0 && val > 0.01)     FormatEx(out, maxlen, "%.1fx Faster", 1.0 / val);
	else                                  FormatEx(out, maxlen, "%.1fx Slower", val);
}

void GetReloadLabel(float val, char[] out, int maxlen)
{
	if (FloatAbs(val - 0.15) < 0.02)      strcopy(out, maxlen, "Instant (6.5x Faster)");
	else if (FloatAbs(val - 0.25) < 0.02) strcopy(out, maxlen, "4.0x Faster");
	else if (FloatAbs(val - 0.35) < 0.02) strcopy(out, maxlen, "3.0x Faster");
	else if (FloatAbs(val - 0.60) < 0.02) strcopy(out, maxlen, "1.7x Faster");
	else if (FloatAbs(val - 0.80) < 0.02) strcopy(out, maxlen, "1.25x Faster");
	else if (FloatAbs(val - 1.00) < 0.02) strcopy(out, maxlen, "Normal (1.0x)");
	else if (FloatAbs(val - 1.50) < 0.02) strcopy(out, maxlen, "1.5x Slower");
	else if (FloatAbs(val - 2.00) < 0.02) strcopy(out, maxlen, "2.0x Slower");
	else if (FloatAbs(val - 3.00) < 0.02) strcopy(out, maxlen, "3.0x Slower");
	else if (val < 1.0 && val > 0.01)     FormatEx(out, maxlen, "%.1fx Faster", 1.0 / val);
	else                                  FormatEx(out, maxlen, "%.1fx Slower", val);
}

void GetSpreadLabel(float val, char[] out, int maxlen)
{
	if (val <= 0.05)      strcopy(out, maxlen, "Pinpoint (OFF)");
	else if (val < 0.95)  FormatEx(out, maxlen, "Tight (%.1fx)", val);
	else if (val <= 1.05) strcopy(out, maxlen, "Normal (1.0x)");
	else                  FormatEx(out, maxlen, "Wide (%.1fx)", val);
}

void AddMarkedOption(Menu menu, const char[] info, const char[] label, bool selected)
{
	char line[96];
	FormatEx(line, sizeof(line), "%s %s", selected ? "[X]" : "[ ]", label);
	menu.AddItem(info, line);
}

void GetSlotWeaponDisplayTitle(int client, int slot, char[] out, int maxlen)
{
	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));

	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep > MaxClients && IsValidEntity(wep) && HasEntProp(wep, Prop_Send, "m_iItemDefinitionIndex"))
	{
		int defIdx = GetEntProp(wep, Prop_Send, "m_iItemDefinitionIndex");
		#if defined __tf_econ_data_included
		if (g_bHasTF2Econ && defIdx >= 0)
		{
			char wepName[48];
			if (TF2Econ_GetItemName(defIdx, wepName, sizeof(wepName)) && wepName[0] != '\0')
			{
				FormatEx(out, maxlen, "%s: %s", slotName, wepName);
				return;
			}
		}
		#endif
	}
	strcopy(out, maxlen, slotName);
}

void StartInMenuPublishPrompt(int client, int slot)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	if (slot < 0 || slot >= MAX_SLOTS || !g_ClientForge[client][slot].active)
	{
		PrintToChat(client, "%s This slot has no active Forge modifiers yet. Customize it first!", FORGE_TAG);
		ShowCustomizeMenu(client);
		return;
	}

	float now = GetGameTime();
	if (now < g_fNextPublish[client])
	{
		PrintToChat(client, "%s Please wait %.0fs before publishing another recipe.", FORGE_TAG, g_fNextPublish[client] - now);
		return;
	}

	g_fPublishPromptUntil[client] = now + 20.0;
	g_iPublishPromptSlot[client] = slot;
	PrintToChat(client, "%s Type a name for your recipe in chat within \x0320 seconds\x01 (2-40 chars, or type \x03cancel\x01).", FORGE_TAG);
}

public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Continue;

	if (g_fPublishPromptUntil[client] <= 0.0)
		return Plugin_Continue;

	float now = GetGameTime();
	if (now > g_fPublishPromptUntil[client])
	{
		g_fPublishPromptUntil[client] = 0.0;
		return Plugin_Continue;
	}

	g_fPublishPromptUntil[client] = 0.0;

	char rawName[64];
	strcopy(rawName, sizeof(rawName), sArgs);
	TrimString(rawName);
	StripQuotes(rawName);

	if (rawName[0] == '!' || rawName[0] == '/')
	{
		return Plugin_Continue;
	}

	if (StrEqual(rawName, "cancel", false))
	{
		PrintToChat(client, "%s Recipe publish cancelled.", FORGE_TAG);
		ShowForgeMainMenu(client);
		return Plugin_Handled;
	}

	if (strlen(rawName) < 2 || strlen(rawName) > 40)
	{
		g_fPublishPromptUntil[client] = now + 20.0;
		PrintToChat(client, "%s Recipe name must be between 2 and 40 characters. Try again in chat (or type \x03cancel\x01).", FORGE_TAG);
		return Plugin_Handled;
	}

	if (!IsForgeAllowed(client, true))
		return Plugin_Handled;

	PromptPublishWithWeaponChoice(client, 0, g_iPublishPromptSlot[client], rawName);
	return Plugin_Handled;
}

void ResetClientForgeSlot(int client, int slot)
{
	bool hadSpec = (g_ClientForge[client][slot].specDefIndex > 0);
	int wep = GetPlayerWeaponSlot(client, slot);
	if (wep != -1 && IsValidEntity(wep))
	{
		StripWeaponForgeAttributes(wep, g_ClientForge[client][slot].touchedFireRate, g_ClientForge[client][slot].touchedProjSpeed);
		if (g_iBaseClipWepRef[client][slot] == EntIndexToEntRef(wep))
		{
			if (g_iBaseClip[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iClip1") && GetEntProp(wep, Prop_Send, "m_iClip1") > g_iBaseClip[client][slot])
				SetEntProp(wep, Prop_Send, "m_iClip1", g_iBaseClip[client][slot]);
			if (g_iBaseAmmo[client][slot] > 0 && HasEntProp(wep, Prop_Send, "m_iPrimaryAmmoType"))
			{
				int ammoType = GetEntProp(wep, Prop_Send, "m_iPrimaryAmmoType");
				if (ammoType > 0 && ammoType < 32 && GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType) > g_iBaseAmmo[client][slot])
					SetEntProp(client, Prop_Send, "m_iAmmo", g_iBaseAmmo[client][slot], _, ammoType);
			}
		}
	}
	g_fAppliedClipMult[client][slot] = 1.0;
	ResetRecipe(g_ClientForge[client][slot]);
	SaveClientForgeSlot(client, slot);
	if (hadSpec && IsPlayerAlive(client))
		TF2_RegeneratePlayer(client);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	PrintToChat(client, "%s Reset %s slot to stock.", FORGE_TAG, slotName);
}

void ShowForgeMainMenu(int client)
{
	int slot = g_iEditSlot[client];
	if (slot < 0 || slot >= MAX_SLOTS)
		slot = 0;

	char slotTitle[64];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_ForgeMain);
	menu.SetTitle("Live Weapon Forge\nTarget: %s", slotTitle);

	menu.AddItem("customize",   "Customize Active Weapon");
	menu.AddItem("summary",     "View Weapon Summary Card");
	menu.AddItem("publish",     "Publish Current Weapon");
	menu.AddItem("presets",     "Built-In Fun Presets");
	menu.AddItem("community",   "Browse Community Recipes");
	menu.AddItem("manage_mine", "Manage My Published Recipes");

	char switchLabel[64];
	int nextSlot = (slot + 1) % MAX_SLOTS;
	char nextSlotName[16];
	GetSlotLabel(nextSlot, nextSlotName, sizeof(nextSlotName));
	FormatEx(switchLabel, sizeof(switchLabel), "Switch Target Slot -> %s", nextSlotName);
	menu.AddItem("switch_slot", switchLabel);

	menu.AddItem("reset_menu",  "Reset Weapon(s) to Stock...");

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ForgeMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "customize"))
	{
		ShowCustomizeMenu(client);
	}
	else if (StrEqual(info, "summary"))
	{
		ShowWeaponSummaryCard(client);
	}
	else if (StrEqual(info, "publish"))
	{
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	}
	else if (StrEqual(info, "presets"))
	{
		ShowPresetsMenu(client);
	}
	else if (StrEqual(info, "community"))
	{
		ShowCommunityRecipes(client);
	}
	else if (StrEqual(info, "manage_mine"))
	{
		ShowMyPublishedRecipes(client);
	}
	else if (StrEqual(info, "switch_slot"))
	{
		g_iEditSlot[client] = (g_iEditSlot[client] + 1) % MAX_SLOTS;
		ShowForgeMainMenu(client);
	}
	else if (StrEqual(info, "reset_menu"))
	{
		ShowResetConfirmMenu(client);
	}

	return 0;
}

void ShowResetConfirmMenu(int client)
{
	int slot = g_iEditSlot[client];
	char slotTitle[64], line[96];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_ResetConfirmMenu);
	menu.SetTitle("Reset Forged Weapons\nCurrent Target: %s", slotTitle);

	FormatEx(line, sizeof(line), "Reset This Slot (%s) to Stock", slotTitle);
	menu.AddItem("reset_slot", line);
	menu.AddItem("reset_all",  "Reset ALL Slots to Stock");
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ResetConfirmMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "reset_slot"))
	{
		ResetClientForgeSlot(client, g_iEditSlot[client]);
		ShowForgeMainMenu(client);
	}
	else if (StrEqual(info, "reset_all"))
	{
		bool hadSpec = false;
		for (int s = 0; s < MAX_SLOTS; s++)
		{
			if (g_ClientForge[client][s].specDefIndex > 0)
				hadSpec = true;
		}
		StripAllClientForges(client);
		ResetAllClientSlots(client);
		SaveAllClientForgeSlots(client);
		if (hadSpec && IsPlayerAlive(client))
			TF2_RegeneratePlayer(client);
		PrintToChat(client, "%s Reset all weapon slots to stock.", FORGE_TAG);
		ShowForgeMainMenu(client);
	}
	return 0;
}

// =========================================================================
// 5-Category Customize Hub & Weapon Summary Card
// =========================================================================

void ShowCustomizeMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64], abil[40], line[96];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));
	GetAbilityLabel(r.ability, abil, sizeof(abil));

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));

	bool isUtility  = IsUtilityOrNonCombatWeapon(wep);
	bool isMedigun  = (StrContains(wepCls, "medigun", false) != -1);
	bool isRecharge = IsRechargeUtilityWeapon(wepCls);

	Menu menu = new Menu(Handler_CustomizeHub);
	menu.SetTitle("Customize — %s", slotTitle);

	if (isUtility)
	{
		if (isMedigun)
		{
			FormatEx(line, sizeof(line), "Heal & Uber Rate: %.1fx", r.specialStat);
			menu.AddItem("util_special", line);
		}
		else if (isRecharge)
		{
			FormatEx(line, sizeof(line), "Item Recharge Speed: %.1fx", r.specialStat);
			menu.AddItem("util_special", line);
		}
		FormatEx(line, sizeof(line), "Active Ability: %s", abil);
		menu.AddItem("cat_ability", line);
		menu.AddItem("summary",     "View Weapon Summary Card");
		menu.AddItem("publish",     "Publish Current Weapon");
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	menu.AddItem("cat_core",    "Core Stats (Damage, Fire Rate, Reload, Clip)");
	menu.AddItem("cat_proj",    "Projectiles & Ballistics (Override, Model, Homing)");
	menu.AddItem("cat_fx",      "Effects & Perks (On-Hit, Perks, Lifesteal, KB)");

	FormatEx(line, sizeof(line), "Active Ability: %s", abil);
	menu.AddItem("cat_ability", line);

	menu.AddItem("summary",     "View Weapon Summary Card");
	menu.AddItem("publish",     "Publish Current Weapon");

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CustomizeHub(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "cat_core"))
	{
		ShowCoreStatsMenu(client);
	}
	else if (StrEqual(info, "cat_proj"))
	{
		ShowProjectilesMenu(client);
	}
	else if (StrEqual(info, "cat_fx"))
	{
		ShowEffectsPerksMenu(client);
	}
	else if (StrEqual(info, "cat_ability"))
	{
		g_iPickerReturnCat[client] = 4;
		ShowAbilityPicker(client);
	}
	else if (StrEqual(info, "util_special"))
	{
		g_iPickerReturnCat[client] = 4;
		ShowSpecialStatPicker(client);
	}
	else if (StrEqual(info, "summary"))
	{
		ShowWeaponSummaryCard(client);
	}
	else if (StrEqual(info, "publish"))
	{
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	}

	return 0;
}

void ShowWeaponSummaryCard(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	char body[512];
	FormatEx(body, sizeof(body), "Weapon Summary — %s\n--------------------------------", slotTitle);

	bool anyMod = false;
	if (r.active)
	{
		char tmp[96];
		if (r.projType > 0)
		{
			char pLbl[32];
			GetProjectileLabel(r.projType, pLbl, sizeof(pLbl));
			FormatEx(tmp, sizeof(tmp), "\nProjectile: %s", pLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.projModel > 0)
		{
			char mLbl[32];
			GetCustomProjModelLabel(r.projModel, mLbl, sizeof(mLbl));
			FormatEx(tmp, sizeof(tmp), "\nProj Model: %s", mLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.homing)
		{
			StrCat(body, sizeof(body), "\nHoming: ON [VIP]");
			anyMod = true;
		}
		if (FloatAbs(r.dmgMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nDamage: %.2fx", r.dmgMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.fireRate - 1.0) > 0.02)
		{
			char fLbl[32];
			GetFireRateLabel(r.fireRate, fLbl, sizeof(fLbl));
			FormatEx(tmp, sizeof(tmp), "\nFire Rate: %s", fLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.reloadMult - 1.0) > 0.02)
		{
			char rLbl[32];
			GetReloadLabel(r.reloadMult, rLbl, sizeof(rLbl));
			FormatEx(tmp, sizeof(tmp), "\nReload: %s", rLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.clipMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nClip / Ammo: %.1fx", r.clipMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.pelletsMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nMultishot: %.1fx", r.pelletsMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.spreadMult - 1.0) > 0.02)
		{
			char sLbl[32];
			GetSpreadLabel(r.spreadMult, sLbl, sizeof(sLbl));
			FormatEx(tmp, sizeof(tmp), "\nSpread: %s", sLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.noFalloff)
		{
			StrCat(body, sizeof(body), "\nDamage Falloff: OFF");
			anyMod = true;
		}
		if (FloatAbs(r.projSpeed - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nProj Speed: %.1fx", r.projSpeed);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.blastMult - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nBlast Radius: %.1fx", r.blastMult);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.meleeRange - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nMelee Range: %.1fx", r.meleeRange);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (FloatAbs(r.specialStat - 1.0) > 0.02)
		{
			FormatEx(tmp, sizeof(tmp), "\nClass Boost: %.1fx", r.specialStat);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.onHitEffect > 0)
		{
			char eLbl[32];
			GetOnHitLabel(r.onHitEffect, eLbl, sizeof(eLbl));
			FormatEx(tmp, sizeof(tmp), "\nOn-Hit: %s", eLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.perk > 0)
		{
			char pkLbl[40];
			GetPerkLabel(r.perk, pkLbl, sizeof(pkLbl));
			FormatEx(tmp, sizeof(tmp), "\nPerk: %s", pkLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.kbMode > 0)
		{
			char kLbl[32];
			GetKBLabel(r.kbMode, kLbl, sizeof(kLbl));
			FormatEx(tmp, sizeof(tmp), "\nKnockback: %s", kLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.lifesteal > 0)
		{
			FormatEx(tmp, sizeof(tmp), "\nLifesteal: +%d HP/hit", r.lifesteal);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.ammoOnHit > 0)
		{
			FormatEx(tmp, sizeof(tmp), "\nAmmo/Metal On Hit: +%d", r.ammoOnHit);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
		if (r.ability > 0)
		{
			char aLbl[40];
			GetAbilityLabel(r.ability, aLbl, sizeof(aLbl));
			FormatEx(tmp, sizeof(tmp), "\nAbility: %s", aLbl);
			StrCat(body, sizeof(body), tmp);
			anyMod = true;
		}
	}

	if (!anyMod)
	{
		StrCat(body, sizeof(body), "\n(Stock — no modifiers active)");
	}

	Menu menu = new Menu(Handler_WeaponSummaryCard);
	menu.SetTitle("%s\n--------------------------------", body);
	menu.AddItem("customize", "Edit This Weapon");
	menu.AddItem("publish",   "Publish This Weapon", anyMod ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("reset",     "Reset This Slot to Stock", anyMod ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_WeaponSummaryCard(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "customize"))
		ShowCustomizeMenu(client);
	else if (StrEqual(info, "publish"))
		StartInMenuPublishPrompt(client, g_iEditSlot[client]);
	else if (StrEqual(info, "reset"))
	{
		ResetClientForgeSlot(client, g_iEditSlot[client]);
		ShowWeaponSummaryCard(client);
	}
	return 0;
}

// =========================================================================
// Category 1: Core Stats
// =========================================================================

void ShowCoreStatsMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64], slotTitle[64], line[96], tmp[40];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	bool isMelee        = (slot == 2);
	bool isFlamethrower = (StrContains(wepCls, "flamethrower", false) != -1 || StrContains(wepCls, "rocketlauncher_fireball", false) != -1);
	bool isSniperRifle  = (StrContains(wepCls, "sniperrifle", false) != -1);
	bool isMinigun      = (StrContains(wepCls, "minigun", false) != -1);
	bool isRecharge     = IsRechargeUtilityWeapon(wepCls);

	Menu menu = new Menu(Handler_CoreStatsMenu);
	menu.SetTitle("Core Stats — %s", slotTitle);

	FormatEx(line, sizeof(line), "Damage: %.2fx", r.dmgMult);
	menu.AddItem("dmg", line);

	if (!isFlamethrower)
	{
		GetFireRateLabel(r.fireRate, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Fire Rate: %s", tmp);
		menu.AddItem("fire", line);
	}

	if (!isMelee && !isFlamethrower && !isMinigun)
	{
		GetReloadLabel(r.reloadMult, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Reload Speed: %s", tmp);
		menu.AddItem("reload", line);
	}

	if (!isMelee)
	{
		FormatEx(line, sizeof(line), "Clip / Ammo Size: %.1fx", r.clipMult);
		menu.AddItem("clip", line);
	}

	if (!isMelee && !isFlamethrower)
	{
		GetSpreadLabel(r.spreadMult, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Weapon Spread: %s", tmp);
		menu.AddItem("spread", line);

		FormatEx(line, sizeof(line), "Damage Falloff: %s", r.noFalloff ? "OFF (No Falloff)" : "Default");
		menu.AddItem("falloff", line);
	}

	if (isMelee)
	{
		FormatEx(line, sizeof(line), "Melee Range: %.1fx", r.meleeRange);
		menu.AddItem("mrange", line);
	}

	if (isFlamethrower)
	{
		FormatEx(line, sizeof(line), "Airblast & Flame Boost: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}
	else if (isSniperRifle)
	{
		FormatEx(line, sizeof(line), "Sniper Charge Rate: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}
	else if (isRecharge)
	{
		FormatEx(line, sizeof(line), "Item Recharge Speed: %.1fx", r.specialStat);
		menu.AddItem("special", line);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CoreStatsMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	int slot = g_iEditSlot[client];
	g_iPickerReturnCat[client] = 1;

	if (StrEqual(info, "dmg"))
		ShowDamagePicker(client);
	else if (StrEqual(info, "fire"))
		ShowFireRatePicker(client);
	else if (StrEqual(info, "reload"))
		ShowReloadPicker(client);
	else if (StrEqual(info, "clip"))
		ShowClipPicker(client);
	else if (StrEqual(info, "spread"))
		ShowSpreadPicker(client);
	else if (StrEqual(info, "mrange"))
		ShowMeleeRangePicker(client);
	else if (StrEqual(info, "special"))
		ShowSpecialStatPicker(client);
	else if (StrEqual(info, "falloff"))
	{
		g_ClientForge[client][slot].noFalloff = !g_ClientForge[client][slot].noFalloff;
		g_ClientForge[client][slot].active = true;
		ApplyForgeToSlot(client, slot);
		SaveClientForgeSlot(client, slot);
		ShowCoreStatsMenu(client);
	}

	return 0;
}

// =========================================================================
// Category 2: Projectiles & Ballistics
// =========================================================================

void ShowProjectilesMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	int wep = GetPlayerWeaponSlot(client, slot);
	char wepCls[64], slotTitle[64], line[96], tmp[40];
	wepCls[0] = '\0';
	if (wep > MaxClients && IsValidEntity(wep))
		GetEntityClassname(wep, wepCls, sizeof(wepCls));
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	bool isMelee        = (slot == 2);
	bool isFlamethrower = (StrContains(wepCls, "flamethrower", false) != -1 || StrContains(wepCls, "rocketlauncher_fireball", false) != -1);
	bool isSniperRifle  = (StrContains(wepCls, "sniperrifle", false) != -1);
	bool isNativeProj   = (!isMelee && !isFlamethrower && IsNativeProjectileWeapon(wep, slot));
	bool hasProjActive  = (isNativeProj || r.projType >= 2);

	Menu menu = new Menu(Handler_ProjectilesMenu);
	menu.SetTitle("Projectiles & Ballistics — %s", slotTitle);

	if (isFlamethrower)
	{
		menu.AddItem("none", "(Flamethrowers use Core Stats & Effects instead)", ITEMDRAW_DISABLED);
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	if (!isSniperRifle)
	{
		GetProjectileLabel(r.projType, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Projectile Override: %s", tmp);
		menu.AddItem("proj", line);
	}

	if (hasProjActive)
	{
		GetCustomProjModelLabel(r.projModel, tmp, sizeof(tmp));
		FormatEx(line, sizeof(line), "Custom Projectile Model: %s", tmp);
		menu.AddItem("pmodel", line);

		if (IsVipOrAdmin(client))
			FormatEx(line, sizeof(line), "Homing Projectiles [VIP]: %s", r.homing ? "ON" : "OFF");
		else
			strcopy(line, sizeof(line), "Homing Projectiles [VIP Only]");
		menu.AddItem("homing", line);

		FormatEx(line, sizeof(line), "Projectile Speed: %.1fx", r.projSpeed);
		menu.AddItem("pspeed", line);

		FormatEx(line, sizeof(line), "Blast Radius: %.1fx", r.blastMult);
		menu.AddItem("blast", line);
	}
	else if (StrContains(wepCls, "jar", false) != -1)
	{
		FormatEx(line, sizeof(line), "Splash Radius: %.1fx", r.blastMult);
		menu.AddItem("blast", line);
	}

	if (!isMelee)
	{
		FormatEx(line, sizeof(line), "Bullets / Pellets Per Shot: %.1fx", r.pelletsMult);
		menu.AddItem("pellets", line);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ProjectilesMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	int slot = g_iEditSlot[client];
	g_iPickerReturnCat[client] = 2;

	if (StrEqual(info, "proj"))
		ShowProjectileSubMenu(client);
	else if (StrEqual(info, "pmodel"))
		ShowProjModelPicker(client);
	else if (StrEqual(info, "pspeed"))
		ShowProjSpeedPicker(client);
	else if (StrEqual(info, "blast"))
		ShowBlastPicker(client);
	else if (StrEqual(info, "pellets"))
		ShowPelletsPicker(client);
	else if (StrEqual(info, "homing"))
	{
		if (!IsVipOrAdmin(client))
		{
			PrintToChat(client, "%s Homing Projectiles is restricted to \x03VIP+\x01.", FORGE_TAG);
			ShowProjectilesMenu(client);
			return 0;
		}
		g_ClientForge[client][slot].homing = !g_ClientForge[client][slot].homing;
		g_ClientForge[client][slot].active = true;
		ApplyForgeToSlot(client, slot);
		SaveClientForgeSlot(client, slot);
		ShowProjectilesMenu(client);
	}

	return 0;
}

// =========================================================================
// Category 3: Effects & Perks
// =========================================================================

void ShowEffectsPerksMenu(int client)
{
	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char slotTitle[64], line[96], tmp[40];
	GetSlotWeaponDisplayTitle(client, slot, slotTitle, sizeof(slotTitle));

	Menu menu = new Menu(Handler_EffectsPerksMenu);
	menu.SetTitle("Effects & Perks — %s", slotTitle);

	GetOnHitLabel(r.onHitEffect, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "On-Hit Effect: %s", tmp);
	menu.AddItem("onhit", line);

	GetPerkLabel(r.perk, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "Passive / On-Kill Perk: %s", tmp);
	menu.AddItem("perk", line);

	GetKBLabel(r.kbMode, tmp, sizeof(tmp));
	FormatEx(line, sizeof(line), "Knockback: %s", tmp);
	menu.AddItem("kb", line);

	FormatEx(line, sizeof(line), "Vampire Lifesteal: +%d HP/hit", r.lifesteal);
	menu.AddItem("vamp", line);

	FormatEx(line, sizeof(line), "Ammo / Metal On Hit: +%d/hit", r.ammoOnHit);
	menu.AddItem("ammo_hit", line);

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_EffectsPerksMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowCustomizeMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	g_iPickerReturnCat[client] = 3;

	if (StrEqual(info, "onhit"))
		ShowOnHitPicker(client);
	else if (StrEqual(info, "perk"))
		ShowPerkPicker(client);
	else if (StrEqual(info, "kb"))
		ShowKBPicker(client);
	else if (StrEqual(info, "vamp"))
		ShowLifestealPicker(client);
	else if (StrEqual(info, "ammo_hit"))
		ShowAmmoOnHitPicker(client);

	return 0;
}

// =========================================================================
// Direct-Pick Submenus (Zero Cycling — [X] Active Markers)
// =========================================================================

void ShowReturnCategoryMenu(int client)
{
	switch (g_iPickerReturnCat[client])
	{
		case 1:  ShowCoreStatsMenu(client);
		case 2:  ShowProjectilesMenu(client);
		case 3:  ShowEffectsPerksMenu(client);
		default: ShowCustomizeMenu(client);
	}
}

public int Handler_ForgeDirectPicker(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowReturnCategoryMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[32];
	menu.GetItem(item, info, sizeof(info));

	int colon = FindCharInString(info, ':');
	if (colon == -1)
		return 0;

	char field[16], valStr[16];
	strcopy(field, colon + 1, info);
	strcopy(valStr, sizeof(valStr), info[colon + 1]);

	int slot = g_iEditSlot[client];

	if (StrEqual(field, "dmg"))         g_ClientForge[client][slot].dmgMult = StringToFloat(valStr);
	else if (StrEqual(field, "fire"))   g_ClientForge[client][slot].fireRate = StringToFloat(valStr);
	else if (StrEqual(field, "reload")) g_ClientForge[client][slot].reloadMult = StringToFloat(valStr);
	else if (StrEqual(field, "clip"))   g_ClientForge[client][slot].clipMult = StringToFloat(valStr);
	else if (StrEqual(field, "spread")) g_ClientForge[client][slot].spreadMult = StringToFloat(valStr);
	else if (StrEqual(field, "mrange")) g_ClientForge[client][slot].meleeRange = StringToFloat(valStr);
	else if (StrEqual(field, "spec"))   g_ClientForge[client][slot].specialStat = StringToFloat(valStr);
	else if (StrEqual(field, "pell"))   g_ClientForge[client][slot].pelletsMult = StringToFloat(valStr);
	else if (StrEqual(field, "pspd"))   g_ClientForge[client][slot].projSpeed = StringToFloat(valStr);
	else if (StrEqual(field, "blast"))  g_ClientForge[client][slot].blastMult = StringToFloat(valStr);
	else if (StrEqual(field, "pmdl"))   g_ClientForge[client][slot].projModel = StringToInt(valStr);
	else if (StrEqual(field, "onhit"))  g_ClientForge[client][slot].onHitEffect = StringToInt(valStr);
	else if (StrEqual(field, "perk"))   g_ClientForge[client][slot].perk = StringToInt(valStr);
	else if (StrEqual(field, "kb"))     g_ClientForge[client][slot].kbMode = StringToInt(valStr);
	else if (StrEqual(field, "vamp"))   g_ClientForge[client][slot].lifesteal = StringToInt(valStr);
	else if (StrEqual(field, "ammo"))   g_ClientForge[client][slot].ammoOnHit = StringToInt(valStr);
	else if (StrEqual(field, "abil"))   g_ClientForge[client][slot].ability = StringToInt(valStr);

	g_ClientForge[client][slot].active = true;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);
	ShowReturnCategoryMenu(client);
	return 0;
}

void ShowDamagePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].dmgMult;
	static const float vals[] = { 0.1, 0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0 };
	static const char labels[][] = { "0.10x (Tickle)", "0.25x (Quarter)", "0.50x (Half)", "0.75x", "1.00x (Default)", "1.50x", "2.00x (Double)", "3.00x (Triple)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Damage Multiplier");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "dmg:%.2f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowFireRatePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].fireRate;
	static const float vals[] = { 0.20, 0.33, 0.50, 0.75, 1.00, 1.50, 2.00, 3.00 };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Fire Rate");
	char info[24], lbl[40];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "fire:%.2f", vals[i]);
		GetFireRateLabel(vals[i], lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowReloadPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].reloadMult;
	static const float vals[] = { 0.15, 0.25, 0.35, 0.60, 0.80, 1.00, 1.50, 2.00, 3.00 };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Reload Speed");
	char info[24], lbl[40];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "reload:%.2f", vals[i]);
		GetReloadLabel(vals[i], lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowClipPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].clipMult;
	static const float vals[] = { 0.5, 1.0, 2.0, 3.0, 5.0 };
	static const char labels[][] = { "0.5x (Half Clip)", "1.0x (Default)", "2.0x (Double)", "3.0x (Triple)", "5.0x (Mega Clip)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Clip / Ammo Size");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "clip:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowSpreadPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].spreadMult;
	static const float vals[] = { 0.0, 0.5, 1.0, 2.0, 4.0 };
	static const char labels[][] = { "Pinpoint (OFF)", "Tight (0.5x)", "Normal (1.0x)", "Wide (2.0x)", "Scatter (4.0x)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Weapon Spread");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "spread:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowMeleeRangePicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].meleeRange;
	static const float vals[] = { 1.0, 1.5, 2.0, 3.0 };
	static const char labels[][] = { "1.0x (Default)", "1.5x (Extended)", "2.0x (Long Reach)", "3.0x (Sniper Melee)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Melee Range");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "mrange:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowSpecialStatPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].specialStat;
	static const float vals[] = { 1.0, 1.5, 2.0, 3.0, 4.0 };
	static const char labels[][] = { "1.0x (Default)", "1.5x", "2.0x", "3.0x", "4.0x (Max)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Class Utility Boost");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "spec:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowPelletsPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].pelletsMult;
	static const float vals[] = { 1.0, 2.0, 3.0, 5.0 };
	static const char labels[][] = { "1.0x (Default)", "2.0x (Double Volley)", "3.0x (Hitscan Triple)", "5.0x (Hitscan Scatter)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Bullets / Pellets Per Shot\n(Projectiles cap at 2.0x for server stability)");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "pell:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjSpeedPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].projSpeed;
	static const float vals[] = { 0.5, 1.0, 1.5, 2.0 };
	static const char labels[][] = { "0.5x (Slow Motion)", "1.0x (Default)", "1.5x (Fast)", "2.0x (Blazing)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Projectile Speed");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "pspd:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowBlastPicker(int client)
{
	float cur = g_ClientForge[client][g_iEditSlot[client]].blastMult;
	static const float vals[] = { 1.0, 1.5, 2.0, 2.5 };
	static const char labels[][] = { "1.0x (Default)", "1.5x (Wide)", "2.0x (Huge)", "2.5x (Massive)" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Blast / Splash Radius");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "blast:%.1f", vals[i]);
		AddMarkedOption(menu, info, labels[i], FloatAbs(cur - vals[i]) < 0.02);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjModelPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].projModel;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Custom Projectile Model");
	char info[24], lbl[40];
	for (int i = 0; i < 8; i++)
	{
		FormatEx(info, sizeof(info), "pmdl:%d", i);
		GetCustomProjModelLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowOnHitPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].onHitEffect;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select On-Hit Effect");
	char info[24], lbl[40];
	for (int i = 0; i < 7; i++)
	{
		FormatEx(info, sizeof(info), "onhit:%d", i);
		GetOnHitLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowPerkPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].perk;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Passive / On-Kill Perk");
	char info[24], lbl[48];
	for (int i = 0; i < 14; i++)
	{
		FormatEx(info, sizeof(info), "perk:%d", i);
		GetPerkLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowKBPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].kbMode;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Knockback Mode");
	char info[24], lbl[40];
	for (int i = 0; i < 4; i++)
	{
		FormatEx(info, sizeof(info), "kb:%d", i);
		GetKBLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowLifestealPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].lifesteal;
	static const int vals[] = { 0, 10, 25, 50 };
	static const char labels[][] = { "Off", "+10 HP/hit", "+25 HP/hit", "+50 HP/hit" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Vampire Lifesteal");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "vamp:%d", vals[i]);
		AddMarkedOption(menu, info, labels[i], cur == vals[i]);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowAmmoOnHitPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].ammoOnHit;
	static const int vals[] = { 0, 10, 25, 50 };
	static const char labels[][] = { "Off", "+10 Ammo & Metal/hit", "+25 Ammo & Metal/hit", "+50 Ammo & Metal/hit" };

	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Ammo / Metal On Hit");
	char info[24];
	for (int i = 0; i < sizeof(vals); i++)
	{
		FormatEx(info, sizeof(info), "ammo:%d", vals[i]);
		AddMarkedOption(menu, info, labels[i], cur == vals[i]);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowAbilityPicker(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].ability;
	Menu menu = new Menu(Handler_ForgeDirectPicker);
	menu.SetTitle("Select Active Ability (MOUSE3 / Special Attack)");
	char info[24], lbl[48];
	for (int i = 0; i < 5; i++)
	{
		FormatEx(info, sizeof(info), "abil:%d", i);
		GetAbilityLabel(i, lbl, sizeof(lbl));
		AddMarkedOption(menu, info, lbl, cur == i);
	}
	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

void ShowProjectileSubMenu(int client)
{
	int cur = g_ClientForge[client][g_iEditSlot[client]].projType;
	static const int ids[] = { 0, 2, 3, 8, 11, 17, 6, 5, 18, 1 };
	static const char labels[][] =
	{
		"Default (Weapon Stock)",
		"Rockets",
		"Grenade Pills",
		"Huntsman Arrows",
		"Medic Crossbow Bolts (Heals Allies!)",
		"Loose Cannonballs",
		"Flare Gun Flares",
		"Syringes",
		"Rescue Ranger Bolts",
		"Bullets (Instant Hit)"
	};

	Menu menu = new Menu(Handler_ProjectileSubMenu);
	menu.SetTitle("Select Projectile Override");

	char info[8];
	for (int i = 0; i < sizeof(ids); i++)
	{
		IntToString(ids[i], info, sizeof(info));
		AddMarkedOption(menu, info, labels[i], cur == ids[i]);
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_ProjectileSubMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowProjectilesMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[8];
	menu.GetItem(item, info, sizeof(info));

	int slot = g_iEditSlot[client];
	int newProj = StringToInt(info);
	g_ClientForge[client][slot].projType = newProj;
	g_ClientForge[client][slot].active = true;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	if (newProj > 0)
	{
		int wep = GetPlayerWeaponSlot(client, slot);
		if (wep != -1 && IsValidEntity(wep))
		{
			char cls[64];
			GetEntityClassname(wep, cls, sizeof(cls));
			if (StrContains(cls, "sniperrifle", false) != -1 || StrContains(cls, "flamethrower", false) != -1)
			{
				PrintToChat(client, "%s Note: Custom projectiles don't apply to Sniper Rifles or Flamethrowers (try Shotguns, SMGs, Pistols, Revolvers, Launchers, or Miniguns!).", FORGE_TAG);
			}
		}
	}

	ShowProjectilesMenu(client);
	return 0;
}

// =========================================================================
// Built-In Presets
// =========================================================================

void ShowPresetsMenu(int client)
{
	Menu menu = new Menu(Handler_PresetsMenu);
	menu.SetTitle("Weapon Forge — Built-In Presets");

	menu.AddItem("rocket_mg",   "Rocket Minigun (Rockets + 3x Fire + 5x Clip)");
	menu.AddItem("vamp_cannon", "Vampire Cannon (Cannonballs + 50 HP/hit + Yeet)");
	menu.AddItem("arrow_storm", "Arrow Storm (Arrows + 3x Fire + Bleed)");
	menu.AddItem("laser_shot",  "Bolt Runner (Rescue Bolts + 2x Fire + Speed)");
	menu.AddItem("sky_pipe",    "Sky Launcher (Grenades + Launch Up + Ignite)");
	menu.AddItem("flare_inferno", "Flare Inferno (Flares + 2x Fire + Mini-Crits)");

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_PresetsMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	int slot = g_iEditSlot[client];
	ForgeRecipe r;
	ResetRecipe(r);
	r.active = true;

	char presetName[48];
	if (StrEqual(info, "rocket_mg"))
	{
		strcopy(presetName, sizeof(presetName), "Rocket Minigun");
		r.projType = 2;
		r.fireRate = 0.33;
		r.clipMult = 5.0;
		r.reloadMult = 0.35;
		r.projSpeed = 1.5;
	}
	else if (StrEqual(info, "vamp_cannon"))
	{
		strcopy(presetName, sizeof(presetName), "Vampire Cannon");
		r.projType = 17;
		r.dmgMult = 1.5;
		r.blastMult = 1.5;
		r.kbMode = view_as<int>(KB_MegaYeet);
		r.lifesteal = 50;
	}
	else if (StrEqual(info, "arrow_storm"))
	{
		strcopy(presetName, sizeof(presetName), "Arrow Storm");
		r.projType = 8;
		r.fireRate = 0.33;
		r.clipMult = 5.0;
		r.projSpeed = 1.5;
		r.onHitEffect = view_as<int>(OnHit_Bleed);
	}
	else if (StrEqual(info, "laser_shot"))
	{
		strcopy(presetName, sizeof(presetName), "Bolt Runner");
		r.projType = 18;
		r.fireRate = 0.5;
		r.clipMult = 3.0;
		r.reloadMult = 0.6;
		r.onHitEffect = view_as<int>(OnHit_SpeedBoost);
	}
	else if (StrEqual(info, "sky_pipe"))
	{
		strcopy(presetName, sizeof(presetName), "Sky Launcher");
		r.projType = 3;
		r.blastMult = 2.0;
		r.kbMode = view_as<int>(KB_SkyLaunch);
		r.onHitEffect = view_as<int>(OnHit_Ignite);
	}
	else if (StrEqual(info, "flare_inferno"))
	{
		strcopy(presetName, sizeof(presetName), "Flare Inferno");
		r.projType = 6;
		r.fireRate = 0.5;
		r.clipMult = 3.0;
		r.onHitEffect = view_as<int>(OnHit_MiniCrits);
	}

	g_ClientForge[client][slot] = r;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	PrintToChat(client, "%s Applied preset \x03%s\x01 to your %s weapon!", FORGE_TAG, presetName, slotName);
	ShowForgeMainMenu(client);
	return 0;
}

// =========================================================================
// SQLite Community Recipes
// =========================================================================

void InitDatabase()
{
	Database.Connect(SQL_OnDatabaseConnect, "storage-local");
}

public void SQL_OnDatabaseConnect(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("[Weapon Forge] Failed to connect to storage-local SQLite DB: %s", error);
		return;
	}

	g_hDB = db;

	char query[1024];
	Format(query, sizeof(query),
		"CREATE TABLE IF NOT EXISTS weapon_forge_recipes ("
		... "id INTEGER PRIMARY KEY AUTOINCREMENT, "
		... "name TEXT NOT NULL, "
		... "author_name TEXT NOT NULL, "
		... "author_steamid TEXT NOT NULL, "
		... "uses INTEGER DEFAULT 0, "
		... "proj_type INTEGER DEFAULT 0, "
		... "dmg_mult REAL DEFAULT 1.0, "
		... "fire_rate REAL DEFAULT 1.0, "
		... "clip_mult REAL DEFAULT 1.0, "
		... "reload_mult REAL DEFAULT 1.0, "
		... "blast_mult REAL DEFAULT 1.0, "
		... "proj_speed REAL DEFAULT 1.0, "
		... "kb_mode INTEGER DEFAULT 0, "
		... "lifesteal INTEGER DEFAULT 0, "
		... "onhit_effect INTEGER DEFAULT 0, "
		... "homing INTEGER DEFAULT 0, "
		... "created_at INTEGER DEFAULT 0"
		... ");");

	g_hDB.Query(SQL_OnGenericResult, query);
	// Safe schema migrations for existing DBs
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN homing INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spread_mult REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN no_falloff INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN pellets_mult REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN ability INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN melee_range REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN ammo_on_hit INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_defindex INTEGER DEFAULT -1;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_classname TEXT DEFAULT '';");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN spec_wepname TEXT DEFAULT '';");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN special_stat REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN proj_model INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_recipes ADD COLUMN perk INTEGER DEFAULT 0;");

	char autoQuery[1024];
	Format(autoQuery, sizeof(autoQuery),
		"CREATE TABLE IF NOT EXISTS weapon_forge_autosave ("
		... "steamid TEXT NOT NULL, "
		... "slot INTEGER NOT NULL, "
		... "active INTEGER DEFAULT 0, "
		... "proj_type INTEGER DEFAULT 0, "
		... "dmg_mult REAL DEFAULT 1.0, "
		... "fire_rate REAL DEFAULT 1.0, "
		... "clip_mult REAL DEFAULT 1.0, "
		... "reload_mult REAL DEFAULT 1.0, "
		... "blast_mult REAL DEFAULT 1.0, "
		... "proj_speed REAL DEFAULT 1.0, "
		... "kb_mode INTEGER DEFAULT 0, "
		... "lifesteal INTEGER DEFAULT 0, "
		... "onhit_effect INTEGER DEFAULT 0, "
		... "homing INTEGER DEFAULT 0, "
		... "spread_mult REAL DEFAULT 1.0, "
		... "no_falloff INTEGER DEFAULT 0, "
		... "pellets_mult REAL DEFAULT 1.0, "
		... "ability INTEGER DEFAULT 0, "
		... "PRIMARY KEY (steamid, slot)"
		... ");");
	g_hDB.Query(SQL_OnGenericResult, autoQuery);
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN ability INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN melee_range REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN ammo_on_hit INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN special_stat REAL DEFAULT 1.0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN proj_model INTEGER DEFAULT 0;");
	g_hDB.Query(SQL_OnSilentMigration, "ALTER TABLE weapon_forge_autosave ADD COLUMN perk INTEGER DEFAULT 0;");

	// Restore autosaved forge loadouts for any players already connected on late load
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i) && !IsFakeClient(i))
			LoadClientForgeAutosave(i);
	}
}

void SaveClientForgeSlot(int client, int slot)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;
	if (slot < 0 || slot >= MAX_SLOTS)
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	ForgeRecipe r;
	r = g_ClientForge[client][slot];

	char query[1024];
	Format(query, sizeof(query),
		"INSERT OR REPLACE INTO weapon_forge_autosave "
		... "(steamid, slot, active, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk) "
		... "VALUES ('%s', %d, %d, %d, %.2f, %.2f, %.2f, %.2f, %.2f, %.2f, %d, %d, %d, %d, %d, %.2f, %d, %.2f, %d, %.2f, %.2f, %d, %d);",
		escSteam, slot, r.active ? 1 : 0, r.projType, r.dmgMult, r.fireRate, r.clipMult, r.reloadMult, r.blastMult, r.projSpeed,
		r.kbMode, r.lifesteal, r.ammoOnHit, r.onHitEffect, r.homing ? 1 : 0, r.spreadMult, r.noFalloff ? 1 : 0, r.pelletsMult, r.ability, r.meleeRange, r.specialStat, r.projModel, r.perk);

	g_hDB.Query(SQL_OnGenericResult, query);
}

void SaveAllClientForgeSlots(int client)
{
	for (int s = 0; s < MAX_SLOTS; s++)
		SaveClientForgeSlot(client, s);
}

void LoadClientForgeAutosave(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[512];
	Format(query, sizeof(query),
		"SELECT slot, active, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, special_stat, proj_model, perk "
		... "FROM weapon_forge_autosave WHERE steamid = '%s';", escSteam);

	g_hDB.Query(SQL_OnLoadAutosave, query, GetClientUserId(client));
}

public void SQL_OnLoadAutosave(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	bool restoredAny = false;
	while (results.FetchRow())
	{
		int slot = results.FetchInt(0);
		if (slot < 0 || slot >= MAX_SLOTS)
			continue;

		bool active = (results.FetchInt(1) != 0);
		if (!active)
			continue;

		ForgeRecipe r;
		ResetRecipe(r);
		r.active = true;
		r.projType = SanitizeProjType(results.FetchInt(2));
		r.dmgMult = results.FetchFloat(3);
		r.fireRate = results.FetchFloat(4);
		r.clipMult = results.FetchFloat(5);
		r.reloadMult = results.FetchFloat(6);
		r.blastMult = results.FetchFloat(7);
		r.projSpeed = results.FetchFloat(8);
		r.kbMode = results.FetchInt(9);
		r.lifesteal = results.FetchInt(10);
		r.ammoOnHit = results.FetchInt(11);
		r.onHitEffect = results.FetchInt(12);
		r.homing = (results.FetchInt(13) != 0) && IsVipOrAdmin(client);
		r.spreadMult = results.FetchFloat(14);
		r.noFalloff = (results.FetchInt(15) != 0);
		r.pelletsMult = results.FetchFloat(16);
		if (r.pelletsMult < 0.5)
			r.pelletsMult = 1.0;
		r.ability = results.FetchInt(17);
		r.meleeRange = results.FetchFloat(18);
		if (r.meleeRange < 0.5)
			r.meleeRange = 1.0;
		r.specialStat = (results.FieldCount > 19 && !results.IsFieldNull(19)) ? results.FetchFloat(19) : 1.0;
		if (r.specialStat < 0.5)
			r.specialStat = 1.0;
		r.projModel = (results.FieldCount > 20 && !results.IsFieldNull(20)) ? results.FetchInt(20) : 0;
		r.perk = (results.FieldCount > 21 && !results.IsFieldNull(21)) ? results.FetchInt(21) : 0;

		g_ClientForge[client][slot] = r;
		restoredAny = true;
	}

	if (restoredAny && IsForgeAllowed(client, false))
	{
		if (IsPlayerAlive(client))
		{
			for (int s = 0; s < MAX_SLOTS; s++)
			{
				if (g_ClientForge[client][s].active)
					ApplyForgeToSlot(client, s);
			}
		}
		PrintToChat(client, "%s Restored your autosaved Weapon Forge loadout! Use \x03!forgereset\x01 to clear.", FORGE_TAG);
	}
}

public void SQL_OnSilentMigration(Database db, DBResultSet results, const char[] error, any data)
{
	// Ignore duplicate column name errors on already-migrated DBs
}

public void SQL_OnGenericResult(Database db, DBResultSet results, const char[] error, any data)
{
	if (error[0] != '\0')
	{
		LogError("[Weapon Forge] SQL error: %s", error);
	}
}

public void SQL_OnPublishRecipe(Database db, DBResultSet results, const char[] error, DataPack dp)
{
	dp.Reset();
	int client = GetClientOfUserId(dp.ReadCell());
	char recipeName[64];
	dp.ReadString(recipeName, sizeof(recipeName));
	delete dp;

	if (error[0] != '\0')
	{
		LogError("[Weapon Forge] Failed to publish recipe: %s", error);
		if (client > 0 && IsClientInGame(client))
			PrintToChat(client, "%s Failed to publish recipe (database error).", FORGE_TAG);
		return;
	}

	if (client > 0 && IsClientInGame(client))
	{
		PrintToChatAll("%s \x03%N\x01 published a new weapon recipe: \x03%s\x01! Type \x03!forge\x01 to try it.", FORGE_TAG, client, recipeName);
		#if defined _forge_economy_included
		if (LibraryExists("forge_economy"))
		{
			Forge_AddCredits(client, 100, "Published Forge Recipe");
			Forge_AddXP(client, 75);
		}
		#endif
	}
}

int g_iCommunityFilter[MAXPLAYERS + 1]; // 0 = All, 1 = My Recipes, 2 = Other Players' Recipes

void ShowCommunityRecipes(int client)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	int mode = g_iCommunityFilter[client];
	char query[256];

	if (mode == 1 || mode == 2)
	{
		char steamId[32], escSteam[64];
		GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId));
		g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes WHERE author_steamid %s '%s' ORDER BY uses DESC, id DESC LIMIT 40;",
			(mode == 1) ? "=" : "!=", escSteam);
	}
	else
	{
		Format(query, sizeof(query),
			"SELECT id, name, author_name, uses FROM weapon_forge_recipes ORDER BY uses DESC, id DESC LIMIT 40;");
	}

	g_hDB.Query(SQL_OnListRecipes, query, GetClientUserId(client));
}

public void SQL_OnListRecipes(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (error[0] != '\0' || results == null)
	{
		PrintToChat(client, "%s Could not load community recipes.", FORGE_TAG);
		return;
	}

	int mode = g_iCommunityFilter[client];
	char filterLabel[32];
	switch (mode)
	{
		case 1:  strcopy(filterLabel, sizeof(filterLabel), "My Recipes Only");
		case 2:  strcopy(filterLabel, sizeof(filterLabel), "Other Players Only");
		default: strcopy(filterLabel, sizeof(filterLabel), "All Recipes");
	}

	Menu menu = new Menu(Handler_CommunityList);
	menu.SetTitle("Community Weapon Recipes\nFilter: %s", filterLabel);

	char toggleLine[80];
	Format(toggleLine, sizeof(toggleLine), "[Filter: %s] (Click to Switch)", filterLabel);
	menu.AddItem("toggle_filter", toggleLine);

	if (results.RowCount == 0)
	{
		menu.AddItem("empty", "(No recipes match this filter)", ITEMDRAW_DISABLED);
	}
	else
	{
		char idStr[16], name[64], author[48], line[128];
		while (results.FetchRow())
		{
			int id = results.FetchInt(0);
			results.FetchString(1, name, sizeof(name));
			results.FetchString(2, author, sizeof(author));
			int uses = results.FetchInt(3);

			IntToString(id, idStr, sizeof(idStr));
			Format(line, sizeof(line), "#%d %s by %s (%d uses)", id, name, author, uses);
			menu.AddItem(idStr, line);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_CommunityList(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || g_hDB == null)
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char idStr[16];
	menu.GetItem(item, idStr, sizeof(idStr));
	if (StrEqual(idStr, "toggle_filter"))
	{
		g_iCommunityFilter[client] = (g_iCommunityFilter[client] + 1) % 3;
		ShowCommunityRecipes(client);
		return 0;
	}

	int id = StringToInt(idStr);

	char query[448];
	Format(query, sizeof(query),
		"SELECT name, author_name, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, spec_defindex, spec_classname, spec_wepname, special_stat, proj_model, perk "
		... "FROM weapon_forge_recipes WHERE id = %d;", id);

	DataPack dp = new DataPack();
	dp.WriteCell(GetClientUserId(client));
	dp.WriteCell(id);
	g_hDB.Query(SQL_OnLoadRecipe, query, dp);
	return 0;
}

void FinalizeCommunityRecipeEquip(int client, bool equipSpecWeapon)
{
	if (!g_PendingChoice[client].valid || !IsClientInGame(client))
		return;

	PendingRecipeChoice ch;
	ch = g_PendingChoice[client];
	g_PendingChoice[client].valid = false;

	int slot = g_iEditSlot[client];

	if (equipSpecWeapon && ch.specDefIndex > 0 && ch.specClassname[0] != '\0' && g_bHasTF2Items && IsPlayerAlive(client)
		&& IsSpecWeaponCompatibleWithClient(client, ch.specDefIndex, ch.specClassname))
	{
		// Always equip the specified weapon into its TRUE loadout slot (Primary/Secondary/Melee)
		// and ONLY when natively compatible with the player's current class (prevents cross-class crashes!)
		slot = ResolveSpecWeaponSlot(client, ch.specDefIndex, slot);
		g_iEditSlot[client] = slot;

		ch.recipe.specDefIndex = ch.specDefIndex;
		strcopy(ch.recipe.specClassname, sizeof(ch.recipe.specClassname), ch.specClassname);
		GiveForgeSpecWeapon(client, slot, ch.specDefIndex, ch.specClassname, true);
	}
	else
	{
		ch.recipe.specDefIndex = -1;
		ch.recipe.specClassname[0] = '\0';
	}

	g_ClientForge[client][slot] = ch.recipe;
	ApplyForgeToSlot(client, slot);
	SaveClientForgeSlot(client, slot);

	char upd[128];
	Format(upd, sizeof(upd), "UPDATE weapon_forge_recipes SET uses = uses + 1 WHERE id = %d;", ch.recipeId);
	g_hDB.Query(SQL_OnGenericResult, upd);

	char slotName[16];
	GetSlotLabel(slot, slotName, sizeof(slotName));
	if (ch.hadHoming && !ch.recipe.homing)
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot! (Homing disabled: VIP+ only)", FORGE_TAG, ch.name, ch.author, slotName);
	else if (ch.specDefIndex <= 0)
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot! (No specified weapon for this build)", FORGE_TAG, ch.name, ch.author, slotName);
	else
		PrintToChat(client, "%s Equipped \x03%s\x01 (by %s) onto your %s slot!", FORGE_TAG, ch.name, ch.author, slotName);
	ShowForgeMainMenu(client);
}

public int Handler_SpecWeaponPrompt(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (IsClientInGame(client))
		{
			g_PendingChoice[client].valid = false;
			if (item == MenuCancel_ExitBack)
				ShowCommunityRecipes(client);
		}
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	if (!IsForgeAllowed(client, true))
		return 0;

	char info[8];
	menu.GetItem(item, info, sizeof(info));
	FinalizeCommunityRecipeEquip(client, StrEqual(info, "yes"));
	return 0;
}

public void SQL_OnLoadRecipe(Database db, DBResultSet results, const char[] error, DataPack dp)
{
	dp.Reset();
	int client = GetClientOfUserId(dp.ReadCell());
	int id = dp.ReadCell();
	delete dp;

	if (client <= 0 || !IsClientInGame(client) || results == null || !results.FetchRow())
		return;

	if (!IsForgeAllowed(client, true))
		return;

	char name[64], author[48], specCls[64], specWepName[64];
	results.FetchString(0, name, sizeof(name));
	results.FetchString(1, author, sizeof(author));

	ForgeRecipe r;
	ResetRecipe(r);
	r.active = true;
	r.projType = SanitizeProjType(results.FetchInt(2));
	r.dmgMult = results.FetchFloat(3);
	r.fireRate = results.FetchFloat(4);
	r.clipMult = results.FetchFloat(5);
	r.reloadMult = results.FetchFloat(6);
	r.blastMult = results.FetchFloat(7);
	r.projSpeed = results.FetchFloat(8);
	r.kbMode = results.FetchInt(9);
	r.lifesteal = results.FetchInt(10);
	r.ammoOnHit = results.FetchInt(11);
	r.onHitEffect = results.FetchInt(12);
	bool hadHoming = (results.FetchInt(13) != 0);
	r.homing = hadHoming && IsVipOrAdmin(client);
	r.spreadMult = results.FetchFloat(14);
	r.noFalloff = (results.FetchInt(15) != 0);
	r.pelletsMult = results.FetchFloat(16);
	if (r.pelletsMult < 0.5)
		r.pelletsMult = 1.0;
	r.ability = results.FetchInt(17);
	r.meleeRange = results.FetchFloat(18);
	if (r.meleeRange < 0.5)
		r.meleeRange = 1.0;
	int specDef = (results.FieldCount > 19 && !results.IsFieldNull(19)) ? results.FetchInt(19) : -1;
	specCls[0] = '\0';
	specWepName[0] = '\0';
	if (results.FieldCount > 20 && !results.IsFieldNull(20))
		results.FetchString(20, specCls, sizeof(specCls));
	if (results.FieldCount > 21 && !results.IsFieldNull(21))
		results.FetchString(21, specWepName, sizeof(specWepName));
	r.specialStat = (results.FieldCount > 22 && !results.IsFieldNull(22)) ? results.FetchFloat(22) : 1.0;
	if (r.specialStat < 0.5)
		r.specialStat = 1.0;
	r.projModel = (results.FieldCount > 23 && !results.IsFieldNull(23)) ? results.FetchInt(23) : 0;
	r.perk = (results.FieldCount > 24 && !results.IsFieldNull(24)) ? results.FetchInt(24) : 0;

	g_PendingChoice[client].valid = true;
	g_PendingChoice[client].recipeId = id;
	strcopy(g_PendingChoice[client].name, sizeof(g_PendingChoice[].name), name);
	strcopy(g_PendingChoice[client].author, sizeof(g_PendingChoice[].author), author);
	g_PendingChoice[client].hadHoming = hadHoming;
	g_PendingChoice[client].specDefIndex = specDef;
	strcopy(g_PendingChoice[client].specClassname, sizeof(g_PendingChoice[].specClassname), specCls);
	strcopy(g_PendingChoice[client].specWepName, sizeof(g_PendingChoice[].specWepName), specWepName[0] ? specWepName : specCls);
	g_PendingChoice[client].recipe = r;

	if (specDef > 0 && specCls[0] != '\0' && g_bHasTF2Items)
	{
		bool compatible = IsSpecWeaponCompatibleWithClient(client, specDef, specCls);
		Menu menu = new Menu(Handler_SpecWeaponPrompt);
		if (compatible)
		{
			menu.SetTitle("%s (by %s)\nSpecified Weapon: %s\n\nUse the weapon specified for this build?", name, author, g_PendingChoice[client].specWepName);
			char yesLine[96];
			Format(yesLine, sizeof(yesLine), "Yes — Equip %s + Forge Stats", g_PendingChoice[client].specWepName);
			menu.AddItem("yes", yesLine);
		}
		else
		{
			menu.SetTitle("%s (by %s)\nSpecified Weapon: %s (different class)\n\nSwitch to the matching class to equip that weapon, or apply the Forge stats to your current weapon:", name, author, g_PendingChoice[client].specWepName);
			char disLine[96];
			Format(disLine, sizeof(disLine), "Equip %s [Switch to matching class first]", g_PendingChoice[client].specWepName);
			menu.AddItem("yes", disLine, ITEMDRAW_DISABLED);
		}
		menu.AddItem("no", "Apply Forge Stats to My Current Weapon");
		menu.ExitBackButton = true;
		menu.Display(client, MENU_TIME_FOREVER);
		return;
	}

	FinalizeCommunityRecipeEquip(client, false);
}

// =========================================================================
// Manage My Published Recipes (Equip / Update / Delete Own Builds)
// =========================================================================

int g_iManageRecipeId[MAXPLAYERS + 1];
char g_sManageRecipeName[MAXPLAYERS + 1][64];

void ShowMyPublishedRecipes(int client)
{
	if (g_hDB == null)
	{
		PrintToChat(client, "%s Community recipe database is not ready yet.", FORGE_TAG);
		return;
	}

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[256];
	Format(query, sizeof(query),
		"SELECT id, name, uses FROM weapon_forge_recipes WHERE author_steamid = '%s' ORDER BY id DESC LIMIT 40;",
		escSteam);
	g_hDB.Query(SQL_OnListMyRecipes, query, GetClientUserId(client));
}

public void SQL_OnListMyRecipes(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client))
		return;

	if (error[0] != '\0' || results == null)
	{
		PrintToChat(client, "%s Could not load your published recipes.", FORGE_TAG);
		return;
	}

	Menu menu = new Menu(Handler_MyPublishedList);
	menu.SetTitle("Manage My Published Recipes");

	if (results.RowCount == 0)
	{
		menu.AddItem("empty", "(You haven't published any recipes yet — use !forgepublish <name>)", ITEMDRAW_DISABLED);
	}
	else
	{
		char idStr[16], name[64], line[128];
		while (results.FetchRow())
		{
			int id = results.FetchInt(0);
			results.FetchString(1, name, sizeof(name));
			int uses = results.FetchInt(2);

			IntToString(id, idStr, sizeof(idStr));
			Format(line, sizeof(line), "#%d %s (%d uses)", id, name, uses);
			menu.AddItem(idStr, line);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_MyPublishedList(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowForgeMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char idStr[16], disp[128];
	menu.GetItem(item, idStr, sizeof(idStr), _, disp, sizeof(disp));
	int id = StringToInt(idStr);
	if (id <= 0)
		return 0;

	g_iManageRecipeId[client] = id;
	strcopy(g_sManageRecipeName[client], sizeof(g_sManageRecipeName[]), disp);

	Menu act = new Menu(Handler_ManageRecipeAction);
	act.SetTitle("Manage Recipe: %s", disp);
	act.AddItem("equip",  "Equip This Recipe");
	act.AddItem("update", "Update With My Current Active Weapon Forge");
	act.AddItem("delete", "Delete This Published Recipe");
	act.ExitBackButton = true;
	act.Display(client, MENU_TIME_FOREVER);
	return 0;
}

public int Handler_ManageRecipeAction(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel)
	{
		if (item == MenuCancel_ExitBack && IsClientInGame(client))
			ShowMyPublishedRecipes(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client) || g_hDB == null)
		return 0;

	int id = g_iManageRecipeId[client];
	if (id <= 0)
		return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return 0;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	if (StrEqual(info, "equip"))
	{
		if (!IsForgeAllowed(client, true))
			return 0;

		char query[448];
		Format(query, sizeof(query),
			"SELECT name, author_name, proj_type, dmg_mult, fire_rate, clip_mult, reload_mult, blast_mult, proj_speed, kb_mode, lifesteal, ammo_on_hit, onhit_effect, homing, spread_mult, no_falloff, pellets_mult, ability, melee_range, spec_defindex, spec_classname, spec_wepname, special_stat, proj_model, perk "
			... "FROM weapon_forge_recipes WHERE id = %d;", id);

		DataPack dp = new DataPack();
		dp.WriteCell(GetClientUserId(client));
		dp.WriteCell(id);
		g_hDB.Query(SQL_OnLoadRecipe, query, dp);
	}
	else if (StrEqual(info, "update"))
	{
		int slot = GetActiveWeaponSlot(client);
		if (!g_ClientForge[client][slot].active)
		{
			PrintToChat(client, "%s Your active weapon has no active Forge modifiers to save. Customize it first!", FORGE_TAG);
			ShowMyPublishedRecipes(client);
			return 0;
		}

		PromptPublishWithWeaponChoice(client, id, slot, g_sManageRecipeName[client]);
		return 0;
	}
	else if (StrEqual(info, "delete"))
	{
		char query[192];
		Format(query, sizeof(query),
			"DELETE FROM weapon_forge_recipes WHERE id = %d AND author_steamid = '%s';",
			id, escSteam);
		g_hDB.Query(SQL_OnGenericResult, query);
		PrintToChat(client, "%s Deleted your published recipe \x03%s\x01.", FORGE_TAG, g_sManageRecipeName[client]);
		ShowMyPublishedRecipes(client);
	}

	return 0;
}
