#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>
#include <clientprefs>
#include <server_core>

#undef REQUIRE_EXTENSIONS
#tryinclude <SteamWorks>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <adminmenu>
#include <dimensions>
#tryinclude <tf2attributes>
#tryinclude <basecomm>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "0.4.2"
#define CORE_TAG "\x04[The Forge]\x01"
#define HP_PREFIX "\x04[HP]\x01"

enum CoreMenuActionKind
{
	CoreMenu_God = 0,
	CoreMenu_Buddha = 1,
	CoreMenu_HP = 2,
	CoreMenu_Fun = 3
};

public Plugin myinfo =
{
	name = "TF2 Server Core",
	author = "Monkedas",
	description = "Central mode/map resolver, grapple & x10 policy/voting, god/buddha, /hp, admin menu entries, and shared natives/forwards",
	version = PLUGIN_VERSION,
	url = ""
};

char g_sActiveMode[64] = "none";
char g_sCurrentMap[PLATFORM_MAX_PATH] = "";

bool g_bGrappleHardBlocked = false;
bool g_bGrappleAllowedByRule = true;
bool g_bGrappleEnabled = false;
bool g_bGrappleVoteInProgress = false;

bool g_bX10Enabled = false;
bool g_bX10VoteInProgress = false;

bool g_bRandomizerEnabled = false;
bool g_bRandomizerVoteInProgress = false;

bool g_bGodMode[MAXPLAYERS + 1];
bool g_bBuddhaMode[MAXPLAYERS + 1];
bool g_bFriendlyMode[MAXPLAYERS + 1];
bool g_bRobotMode[MAXPLAYERS + 1];
bool g_bGhostMode[MAXPLAYERS + 1];
bool g_bRainbowMode[MAXPLAYERS + 1];
bool g_bRegenMode[MAXPLAYERS + 1];
bool g_bVanished[MAXPLAYERS + 1];
bool g_bCustomColor[MAXPLAYERS + 1];
int g_iCustomColor[MAXPLAYERS + 1][3];

float g_fLastFriendlyToggle[MAXPLAYERS + 1];
float g_fLastRespawnMe[MAXPLAYERS + 1];
float g_fLastYeet[MAXPLAYERS + 1];
float g_fLastSpawnBounceNotice[MAXPLAYERS + 1];
float g_fInOwnSpawnUntil[MAXPLAYERS + 1];
int g_iRainbowStep[MAXPLAYERS + 1];
int g_iVoicePitch[MAXPLAYERS + 1];
float g_fProjSpeed[MAXPLAYERS + 1];
float g_fProjSize[MAXPLAYERS + 1];
float g_fFireSpeed[MAXPLAYERS + 1];

// Speedometer HUD
Cookie g_hCookieSpeedo;
bool g_bSpeedoEnabled[MAXPLAYERS + 1];
Handle g_hSpeedoHud = null;

// First-time player Welcome Pop-Up
Cookie g_hCookieWelcomed;
bool g_bWelcomed[MAXPLAYERS + 1];
bool g_bWelcomeScheduled[MAXPLAYERS + 1];

// Teleport Request (!tpa)
int g_iTpaRequesterUserId[MAXPLAYERS + 1];
float g_fTpaExpiresAt[MAXPLAYERS + 1];
float g_fLastTpaRequest[MAXPLAYERS + 1];

// Mini-Events (!event)
enum MiniEventType
{
	MiniEvent_None = 0,
	MiniEvent_LowGrav = 1,
	MiniEvent_HotPotato = 2,
	MiniEvent_ClassSwap = 3
};

MiniEventType g_eActiveEvent = MiniEvent_None;
float g_fEventEndsAt = 0.0;
int g_iHotPotatoUserId = 0;
float g_fHotPotatoExplodeAt = 0.0;
float g_fNextClassSwapAt = 0.0;
Handle g_hEventTimer = null;
ConVar g_cvGravity;

int g_iMenuTargetUserId[MAXPLAYERS + 1];
CoreMenuActionKind g_eMenuKind[MAXPLAYERS + 1];

float g_fLastGrappleVoteTime = -999.0;
float g_fLastX10VoteTime = -999.0;
float g_fLastX10CreditTime = -999.0;
float g_fLastRandomizerVoteTime = -999.0;

int g_iGrappleVotesYes = 0;
int g_iGrappleVotesNo = 0;
int g_iX10VotesYes = 0;
int g_iX10VotesNo = 0;
int g_iRandomizerVotesYes = 0;
int g_iRandomizerVotesNo = 0;

TopMenu g_hAdminMenu = null;

ConVar g_cvGrappleHookEnable;
ConVar g_cvDefaultAllowGrapple;
ConVar g_cvGrappleVoteEnabled;
ConVar g_cvGrappleVoteCooldown;
ConVar g_cvGrappleVoteMinPlayers;
ConVar g_cvGrappleVotePassRatio;
ConVar g_cvGrappleVoteDuration;

ConVar g_cvX10Enable;
ConVar g_cvX10VoteEnabled;
ConVar g_cvX10VoteCooldown;
ConVar g_cvX10VoteMinPlayers;
ConVar g_cvX10VotePassRatio;
ConVar g_cvX10VoteDuration;
ConVar g_cvX10CreditInterval;

ConVar g_cvRandomizerEnable;
ConVar g_cvRandomizerVoteEnabled;
ConVar g_cvRandomizerVoteCooldown;
ConVar g_cvRandomizerVoteMinPlayers;
ConVar g_cvRandomizerVotePassRatio;
ConVar g_cvRandomizerVoteDuration;
ConVar g_cvLowPopThreshold;
ConVar g_cvVoiceSpam;
ConVar g_cvVoiceHideChat;
ConVar g_cvMaxVoiceDelay;
ConVar g_cvAdvertInterval;
ConVar g_cvFlyNoCombat;
Database g_hFlyBanDB = null;
int g_iFlyBanExpires[MAXPLAYERS + 1]; // 0 = not banned, -1 = permanent, >0 = unix timestamp
float g_fLastFlyNoCombatNotice[MAXPLAYERS + 1];
int g_iAdvertIndex = 0;
int g_iModeTipIndex = 0;
Cookie g_hCookieDisableTips = null;

bool g_bLowPopFreedomActive = false;
int g_iNextSpeakTimeOffset = -1;

GlobalForward g_fwdOnModeChanged;
GlobalForward g_fwdOnGrappleStateChanged;
GlobalForward g_fwdOnLowPopChanged;
GlobalForward g_fwdOnClientVanishChanged;
bool g_bAnyVanished = false;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("Core_GetActiveMode", Native_GetActiveMode);
	CreateNative("Core_IsGrappleAllowed", Native_IsGrappleAllowed);
	CreateNative("Core_IsGrappleEnabled", Native_IsGrappleEnabled);
	CreateNative("Core_IsLowPopActive", Native_IsLowPopActive);
	CreateNative("Core_IsGodMode", Native_IsGodMode);
	CreateNative("Core_IsFriendlyMode", Native_IsFriendlyMode);
	CreateNative("Core_IsClientVanished", Native_IsClientVanished);

	g_fwdOnModeChanged = CreateGlobalForward("Core_OnModeChanged", ET_Ignore, Param_String, Param_String, Param_String);
	g_fwdOnGrappleStateChanged = CreateGlobalForward("Core_OnGrappleStateChanged", ET_Ignore, Param_Cell, Param_Cell);
	g_fwdOnLowPopChanged = CreateGlobalForward("Core_OnLowPopChanged", ET_Ignore, Param_Cell);
	g_fwdOnClientVanishChanged = CreateGlobalForward("Core_OnClientVanishChanged", ET_Ignore, Param_Cell, Param_Cell);

	RegPluginLibrary("server_core");
	return APLRes_Success;
}

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	CreateConVar("sm_servercore_version", PLUGIN_VERSION, "TF2 Server Core version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	g_cvDefaultAllowGrapple   = CreateConVar("sm_core_grapple_default_allow", "1", "Allow grappling by default when not hard-blocked by mode/map (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvGrappleVoteEnabled    = CreateConVar("sm_core_grapple_vote_enable", "1", "Allow players to vote to toggle grapple hooks when not hard-blocked (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvGrappleVoteCooldown   = CreateConVar("sm_core_grapple_vote_cooldown", "60.0", "Cooldown in seconds between grapple votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvGrappleVoteMinPlayers = CreateConVar("sm_core_grapple_vote_minplayers", "1", "Minimum human players required to start a grapple vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvGrappleVotePassRatio  = CreateConVar("sm_core_grapple_vote_ratio", "0.60", "Fraction of votes needed to pass a grapple vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvGrappleVoteDuration   = CreateConVar("sm_core_grapple_vote_duration", "15", "Seconds a grapple vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);

	g_cvX10VoteEnabled      = CreateConVar("sm_core_x10_vote_enable", "1", "Allow players to vote to toggle x10 (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvX10VoteCooldown     = CreateConVar("sm_core_x10_vote_cooldown", "90.0", "Cooldown in seconds between x10 votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvX10VoteMinPlayers   = CreateConVar("sm_core_x10_vote_minplayers", "1", "Minimum human players required to start an x10 vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvX10VotePassRatio    = CreateConVar("sm_core_x10_vote_ratio", "0.60", "Fraction of votes needed to pass an x10 vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvX10VoteDuration     = CreateConVar("sm_core_x10_vote_duration", "15", "Seconds an x10 vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);
	g_cvX10CreditInterval   = CreateConVar("sm_core_x10_credit_interval", "0.0", "Minimum seconds between x10 developer credit chat messages (0 = block)", FCVAR_NOTIFY, true, 0.0, false);

	g_cvRandomizerVoteEnabled    = CreateConVar("sm_core_randomizer_vote_enable", "1", "Allow players to vote to toggle Randomizer (0 = No, 1 = Yes)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvRandomizerVoteCooldown   = CreateConVar("sm_core_randomizer_vote_cooldown", "90.0", "Cooldown in seconds between Randomizer votes", FCVAR_NOTIFY, true, 0.0, false);
	g_cvRandomizerVoteMinPlayers = CreateConVar("sm_core_randomizer_vote_minplayers", "1", "Minimum human players required to start a Randomizer vote", FCVAR_NOTIFY, true, 0.0, false);
	g_cvRandomizerVotePassRatio  = CreateConVar("sm_core_randomizer_vote_ratio", "0.60", "Fraction of votes needed to pass a Randomizer vote (0.05 - 1.0)", FCVAR_NOTIFY, true, 0.05, true, 1.0);
	g_cvRandomizerVoteDuration   = CreateConVar("sm_core_randomizer_vote_duration", "15", "Seconds a Randomizer vote stays open", FCVAR_NOTIFY, true, 5.0, true, 60.0);
	g_cvLowPopThreshold     = CreateConVar("sm_core_lowpop_threshold", "10", "Enable low-pop freedom (public sandbox/vehicles/perks) when human players < threshold (0 = disabled)", FCVAR_NOTIFY, true, 0.0, true, 32.0);
	g_cvVoiceSpam           = CreateConVar("sm_core_voicespam", "1", "Allow players to spam voice commands (voicemenu) without cooldown (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvVoiceSpam.AddChangeHook(OnVoiceSpamChanged);
	g_cvVoiceHideChat       = CreateConVar("sm_core_voice_hidechat", "1", "Hide (Voice) callout lines from chat while keeping voice audio & Medic bubbles (0 = Show, 1 = Hide)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvAdvertInterval      = CreateConVar("sm_core_advert_interval", "120.0", "Seconds between rotating colored server adverts (0 = Off)", FCVAR_NONE, true, 0.0, false);
	g_cvFlyNoCombat         = CreateConVar("sm_core_fly_nocombat", "1", "Block non-admins from dealing PvP damage while noclipping/flying (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_hCookieDisableTips    = RegClientCookie("tf2sb_disable_tips", "Disable chat tips", CookieAccess_Public);

	g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	g_cvX10Enable = FindConVar("tf2x10_enabled");
	g_cvRandomizerEnable = FindConVar("randomizer_enabled");
	g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	ApplyVoiceSpamSetting();

	RegConsoleCmd("sm_votegrapple", Command_VoteGrapple, "Vote to toggle grappling hooks on or off");
	RegConsoleCmd("sm_votex10", Command_VoteX10, "Vote to toggle x10 on or off");
	RegConsoleCmd("sm_voterandomizer", Command_VoteRandomizer, "Vote to toggle Randomizer on or off");
	RegConsoleCmd("sm_votelowgrav", Command_VoteLowGrav, "Vote to toggle Low Gravity (250 vs 800) in Sandbox/Trade");
	RegAdminCmd("sm_customvote", Command_CustomVote, ADMFLAG_VOTE, "Start a custom vote: sm_customvote <question> [| Opt1 | Opt2 ... | Opt5]");
	RegAdminCmd("sm_cvote", Command_CustomVote, ADMFLAG_VOTE, "Start a custom vote: sm_cvote <question> [| Opt1 | Opt2 ... | Opt5]");
	RegConsoleCmd("sm_whisper", Command_Whisper, "Send a private whisper to another player: sm_whisper <player> <message>");
	RegConsoleCmd("sm_w", Command_Whisper, "Send a private whisper to another player: sm_w <player> <message>");
	RegConsoleCmd("sm_pm", Command_Whisper, "Send a private whisper to another player: sm_pm <player> <message>");
	RegConsoleCmd("sm_msg", Command_Whisper, "Send a private whisper to another player: sm_msg <player> <message>");
	RegConsoleCmd("sm_reply", Command_WhisperReply, "Reply to the last player who whispered you: sm_reply <message>");
	RegConsoleCmd("sm_re", Command_WhisperReply, "Reply to the last player who whispered you: sm_re <message>");
	RegConsoleCmd("sm_pmtoggle", Command_WhisperToggle, "Toggle accepting private whispers on or off");
	RegConsoleCmd("sm_whispers", Command_WhisperToggle, "Toggle accepting private whispers on or off");
	RegConsoleCmd("sm_hub", Command_HubMenu, "Open The Forge main hub menu");
	RegConsoleCmd("sm_menu", Command_HubMenu, "Open The Forge main hub menu");
	RegConsoleCmd("sm_commands", Command_Help, "Open the categorized server commands menu");
	RegConsoleCmd("sm_cmds", Command_Help, "Open the categorized server commands menu");
	RegConsoleCmd("sm_welcome", Command_Welcome, "Open the New Player Quick-Start Welcome menu");
	RegConsoleCmd("sm_pitch", Command_VoicePitch, "Set your character voice pitch (25-255, 100 = normal): sm_pitch [value|reset]");
	RegConsoleCmd("sm_voicepitch", Command_VoicePitch, "Set your character voice pitch (25-255, 100 = normal): sm_voicepitch [value|reset]");
	AddCommandListener(CommandListener_Help, "sm_help");
	AddCommandListener(CommandListener_Voicemenu, "voicemenu");
	AddNormalSoundHook(Hook_NormalSound);

	// Self-fun & folded utility commands (mode-gated)
	RegConsoleCmd("sm_friendly", Command_Friendly, "Toggle Friendly Mode (no damage dealt or taken)");
	RegConsoleCmd("sm_robot", Command_Robot, "Toggle MvM Robot model");
	RegConsoleCmd("sm_robotize", Command_Robot, "Toggle MvM Robot model");
	RegConsoleCmd("sm_ghost", Command_Ghost, "Toggle Halloween Ghost mode");
	RegConsoleCmd("sm_spooky", Command_Ghost, "Toggle Halloween Ghost mode");
	RegConsoleCmd("sm_rainbow", Command_Rainbow, "Toggle rainbow player glow/color");
	RegConsoleCmd("sm_disco", Command_Rainbow, "Toggle rainbow player glow/color");
	RegConsoleCmd("sm_color", Command_Color, "Tint your character a custom color: sm_color [color|r g b|reset]");
	RegConsoleCmd("sm_colour", Command_Color, "Tint your character a custom color: sm_colour [color|r g b|reset]");
	RegConsoleCmd("sm_regen", Command_Regen, "Toggle passive health regeneration");
	RegConsoleCmd("sm_civilian", Command_Civilian, "Enter Civilian (A-pose) by stripping weapons");
	RegConsoleCmd("sm_apose", Command_Civilian, "Enter Civilian (A-pose) by stripping weapons");
	RegConsoleCmd("sm_tpose", Command_Civilian, "Enter Civilian (A-pose) by stripping weapons");
	RegConsoleCmd("sm_stripme", Command_StripMe, "Strip all your weapons");
	RegConsoleCmd("sm_fireme", Command_FireMe, "Ignite yourself briefly");
	RegConsoleCmd("sm_stunme", Command_StunMe, "Bonk-stun yourself briefly");
	RegConsoleCmd("sm_scareme", Command_ScareMe, "Ghost-scare yourself briefly");
	RegAdminCmd("sm_yeet", Command_Yeet, ADMFLAG_GENERIC, "Launch yourself or target(s) flying: sm_yeet [target]");
	RegConsoleCmd("sm_respawnme", Command_RespawnMe, "Respawn yourself immediately");
	RegConsoleCmd("sm_respawn", Command_RespawnMe, "Respawn yourself immediately (works on Surf too)");
	RegConsoleCmd("sm_class", Command_Class, "Switch class in-place: sm_class [target] <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>");
	RegConsoleCmd("sm_projspeed", Command_ProjSpeed, "Set projectile speed multiplier (0.25-3.0, or reset): sm_projspeed [value|reset]");
	RegConsoleCmd("sm_projsize", Command_ProjSize, "Set projectile size multiplier (0.25-4.0, or reset): sm_projsize [value|reset]");
	RegConsoleCmd("sm_firespeed", Command_FireSpeed, "Set weapon fire speed multiplier (0.2-3.0, or reset): sm_firespeed [value|reset]");
	RegConsoleCmd("sm_speed", Command_Speedo, "Toggle the speedometer HUD (u/s)");
	RegConsoleCmd("sm_speedo", Command_Speedo, "Toggle the speedometer HUD (u/s)");
	RegConsoleCmd("sm_tpa", Command_TPA, "Request to teleport to another player (Sandbox/Trade): sm_tpa <player>");
	RegConsoleCmd("sm_tpaccept", Command_TPAccept, "Accept a pending teleport request");
	RegConsoleCmd("sm_tpyes", Command_TPAccept, "Accept a pending teleport request");
	RegConsoleCmd("sm_tpdeny", Command_TPDeny, "Deny a pending teleport request");
	RegConsoleCmd("sm_tpno", Command_TPDeny, "Deny a pending teleport request");
	RegConsoleCmd("sm_kart", Command_Kart, "Toggle Halloween Bumper Car (Sandbox/Low-Pop/Admin)");
	RegConsoleCmd("sm_bumpercar", Command_Kart, "Toggle Halloween Bumper Car (Sandbox/Low-Pop/Admin)");
	RegConsoleCmd("sm_discord", Command_OpenDiscord, "Open the community Discord invite in-game");
	RegConsoleCmd("sm_steam", Command_OpenSteamGroup, "Open the community Steam Group in-game");
	RegConsoleCmd("sm_group", Command_OpenSteamGroup, "Open the community Steam Group in-game");
	RegAdminCmd("sm_event", Command_MiniEvent, ADMFLAG_GENERIC, "Open Chaos Mod events (merged with !chaos): sm_event [start|stop|roll]");

	g_hCookieSpeedo = RegClientCookie("sm_core_speedo", "Toggle ServerCore speedometer HUD", CookieAccess_Protected);
	g_hCookieWelcomed = RegClientCookie("sm_core_welcomed", "Tracks whether a player has seen the first-time welcome pop-up", CookieAccess_Protected);
	g_hSpeedoHud = CreateHudSynchronizer();
	g_cvGravity = FindConVar("sv_gravity");

	CreateTimer(0.25, Timer_FunEffectsTick, _, TIMER_REPEAT);
	CreateTimer(0.15, Timer_SpeedoTick, _, TIMER_REPEAT);
	CreateTimer(120.0, Timer_ServerAdverts, _, TIMER_REPEAT);

	RegAdminCmd("sm_grapple", Command_AdminGrapple, ADMFLAG_GENERIC, "Toggle or set grappling hooks: sm_grapple [0|1|toggle]");
	RegAdminCmd("sm_x10", Command_AdminX10, ADMFLAG_GENERIC, "Toggle or set x10: sm_x10 [0|1|toggle]");
	RegAdminCmd("sm_randomizer", Command_AdminRandomizer, ADMFLAG_GENERIC, "Toggle or set Randomizer: sm_randomizer [0|1|toggle]");
	RegConsoleCmd("sm_god", Command_God, "Toggle or set god mode on self or target(s): sm_god [target] [0|1|toggle]");
	RegConsoleCmd("sm_buddha", Command_Buddha, "Toggle or set buddha mode on self or target(s): sm_buddha [target] [0|1|toggle]");
	RegAdminCmd("sm_hp", Command_PermHP, ADMFLAG_GENERIC, "Set or add permanent HP (persists across death/class): sm_hp <target> <amount|+amount|reset>");
	RegAdminCmd("sm_permhp", Command_PermHP, ADMFLAG_GENERIC, "Set or add permanent HP (persists across death/class): sm_permhp <target> <amount|+amount|reset>");
	RegAdminCmd("sm_sethp", Command_PermHP, ADMFLAG_GENERIC, "Set exact permanent HP: sm_sethp <target> <amount|reset>");
	RegAdminCmd("sm_temphp", Command_TempHP, ADMFLAG_GENERIC, "Set or add temporary overheal HP (decays, resets on death/class): sm_temphp <target> <amount|+amount> [seconds]");
	RegAdminCmd("sm_givehp", Command_TempHP, ADMFLAG_GENERIC, "Give temporary overheal HP (decays, resets on death/class): sm_givehp <target> <amount> [seconds]");
	RegAdminCmd("sm_strip", Command_AdminStrip, ADMFLAG_GENERIC, "Strip all weapons from target(s): sm_strip <target>");
	RegAdminCmd("sm_stun", Command_AdminStun, ADMFLAG_GENERIC, "Bonk-stun target(s): sm_stun <target> [seconds]");
	RegAdminCmd("sm_scare", Command_AdminScare, ADMFLAG_GENERIC, "Ghost-scare target(s): sm_scare <target> [seconds]");
	RegAdminCmd("sm_fire", Command_AdminFire, ADMFLAG_GENERIC, "Ignite target(s): sm_fire <target>");
	RegAdminCmd("sm_yeetplayer", Command_AdminYeet, ADMFLAG_GENERIC, "Launch target(s) into the air: sm_yeetplayer <target>");
	RegAdminCmd("sm_civilianize", Command_AdminCivilian, ADMFLAG_GENERIC, "Force Civilian A-pose on target(s): sm_civilianize <target>");
	RegAdminCmd("sm_forcerobot", Command_AdminRobot, ADMFLAG_GENERIC, "Toggle MvM Robot mode on target(s): sm_forcerobot <target>");
	RegAdminCmd("sm_forceghost", Command_AdminGhost, ADMFLAG_GENERIC, "Toggle Ghost mode on target(s): sm_forceghost <target>");
	RegAdminCmd("sm_forcerainbow", Command_AdminRainbow, ADMFLAG_GENERIC, "Toggle Rainbow mode on target(s): sm_forcerainbow <target>");
	RegAdminCmd("sm_forcefriendly", Command_AdminFriendly, ADMFLAG_GENERIC, "Toggle Friendly mode on target(s): sm_forcefriendly <target>");
	RegAdminCmd("sm_flyban", Command_FlyBan, ADMFLAG_GENERIC, "Blacklist player(s) from using !fly: sm_flyban <target> [minutes|0=perm]");
	RegAdminCmd("sm_flyunban", Command_FlyUnban, ADMFLAG_GENERIC, "Remove player(s) from the !fly blacklist: sm_flyunban <target>");
	RegAdminCmd("sm_team", Command_AdminTeam, ADMFLAG_GENERIC, "Switch target(s) team: sm_team <target> <red|blu|spec|swap>");
	RegAdminCmd("sm_swap", Command_AdminSwap, ADMFLAG_GENERIC, "Swap target(s) between RED and BLU: sm_swap <target>");
	RegAdminCmd("sm_forcerespawn", Command_AdminForceRespawn, ADMFLAG_GENERIC, "Force respawn target(s): sm_forcerespawn <target>");
	RegAdminCmd("sm_forceclass", Command_AdminForceClass, ADMFLAG_GENERIC, "Force TF2 class on target(s): sm_forceclass <target> <class|random>");
	RegAdminCmd("sm_resetplayer", Command_AdminResetPlayer, ADMFLAG_GENERIC, "Reset all active fun/admin effects on target(s): sm_resetplayer <target>");
	RegAdminCmd("sm_spec", Command_AdminSpec, ADMFLAG_GENERIC, "Move yourself to Spectator (optionally spectate a target): sm_spec [target]");
	RegAdminCmd("sm_announce", Command_AdminAnnounce, ADMFLAG_GENERIC, "Send a server-wide banner announcement: sm_announce <message>");
	RegAdminCmd("sm_vanish", Command_AdminVanish, ADMFLAG_GENERIC, "Toggle complete stealth invisibility (hidden from players, Sandbox & HUD): sm_vanish [target]");
	RegAdminCmd("sm_invis", Command_AdminVanish, ADMFLAG_GENERIC, "Toggle complete stealth invisibility (hidden from players, Sandbox & HUD): sm_invis [target]");
	RegAdminCmd("sm_forcecolor", Command_AdminForceColor, ADMFLAG_GENERIC, "Tint target(s) a custom color: sm_forcecolor <target> <color|reset>");
	RegAdminCmd("sm_corestatus", Command_CoreStatus, ADMFLAG_GENERIC, "Show active mode, map, grapple, and x10 status");

	AddCommandListener(Listener_FlyCommand, "sm_fly");
	InitFlyBanDB();

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("post_inventory_application", Event_PostInventoryApplication, EventHookMode_Post);

	HookRespawnRooms();

	UserMsg sayText2 = GetUserMessageId("SayText2");
	if (sayText2 != INVALID_MESSAGE_ID)
	{
		HookUserMessage(sayText2, UserMsg_SayText2, true);
	}

	UserMsg voiceSub = GetUserMessageId("VoiceSubtitle");
	if (voiceSub != INVALID_MESSAGE_ID)
	{
		HookUserMessage(voiceSub, UserMsg_VoiceSubtitle, true);
	}

	TopMenu topmenu;
	if (LibraryExists("adminmenu") && ((topmenu = GetAdminTopMenu()) != null))
	{
		OnAdminMenuReady(topmenu);
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientFunStates(i);
		g_iMenuTargetUserId[i] = 0;
		if (IsValidHumanOrBot(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
		}
	}

	RefreshModeAndRules(false);
}

public void OnAdminMenuReady(Handle aTopMenu)
{
	TopMenu topmenu = TopMenu.FromHandle(aTopMenu);
	if (topmenu == g_hAdminMenu)
		return;

	g_hAdminMenu = topmenu;

	TopMenuObject playerCommands = g_hAdminMenu.FindCategory(ADMINMENU_PLAYERCOMMANDS);
	if (playerCommands != INVALID_TOPMENUOBJECT)
	{
		g_hAdminMenu.AddItem("sm_god", AdminMenuHandler_TopItem, playerCommands, "sm_god", ADMFLAG_GENERIC);
		g_hAdminMenu.AddItem("sm_buddha", AdminMenuHandler_TopItem, playerCommands, "sm_buddha", ADMFLAG_GENERIC);
		g_hAdminMenu.AddItem("sm_hp", AdminMenuHandler_TopItem, playerCommands, "sm_hp", ADMFLAG_GENERIC);
		g_hAdminMenu.AddItem("sm_funtarget", AdminMenuHandler_TopItem, playerCommands, "sm_strip", ADMFLAG_GENERIC);
	}
}

public void AdminMenuHandler_TopItem(TopMenu topmenu, TopMenuAction action, TopMenuObject object_id, int param, char[] buffer, int maxlength)
{
	if (action == TopMenuAction_DisplayOption)
	{
		char info[32];
		topmenu.GetObjName(object_id, info, sizeof(info));
		if (StrEqual(info, "sm_god"))
			FormatEx(buffer, maxlength, "God Mode");
		else if (StrEqual(info, "sm_buddha"))
			FormatEx(buffer, maxlength, "Buddha Mode");
		else if (StrEqual(info, "sm_hp"))
			FormatEx(buffer, maxlength, "Give / Set HP");
		else if (StrEqual(info, "sm_funtarget"))
			FormatEx(buffer, maxlength, "Fun Commands (Target)");
	}
	else if (action == TopMenuAction_SelectOption)
	{
		char info[32];
		topmenu.GetObjName(object_id, info, sizeof(info));

		if (StrEqual(info, "sm_god"))
			g_eMenuKind[param] = CoreMenu_God;
		else if (StrEqual(info, "sm_buddha"))
			g_eMenuKind[param] = CoreMenu_Buddha;
		else if (StrEqual(info, "sm_hp"))
			g_eMenuKind[param] = CoreMenu_HP;
		else if (StrEqual(info, "sm_funtarget"))
			g_eMenuKind[param] = CoreMenu_Fun;

		DisplayCoreTargetMenu(param);
	}
}

void DisplayCoreTargetMenu(int admin)
{
	Menu menu = new Menu(MenuHandler_CoreTarget);
	menu.ExitBackButton = true;

	switch (g_eMenuKind[admin])
	{
		case CoreMenu_God:    menu.SetTitle("God Mode — Select Target");
		case CoreMenu_Buddha: menu.SetTitle("Buddha Mode — Select Target");
		case CoreMenu_HP:     menu.SetTitle("Give / Set HP — Select Target");
		case CoreMenu_Fun:    menu.SetTitle("Fun Commands — Select Target");
	}

	menu.AddItem("@me", "Self (@me)");
	menu.AddItem("@all", "All Alive Players (@all)");
	menu.AddItem("@red", "Alive RED Team (@red)");
	menu.AddItem("@blue", "Alive BLU Team (@blue)");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;

		char uidStr[16], label[MAX_NAME_LENGTH + 32];
		IntToString(GetClientUserId(i), uidStr, sizeof(uidStr));
		FormatEx(label, sizeof(label), "%N (%d HP)", i, GetClientHealth(i));
		menu.AddItem(uidStr, label);
	}

	menu.Display(admin, 30);
}

public int MenuHandler_CoreTarget(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[32];
		menu.GetItem(param2, info, sizeof(info));

		if (info[0] == '@')
		{
			g_iMenuTargetUserId[param1] = 0;
			if (g_eMenuKind[param1] == CoreMenu_HP)
				DisplayCoreHPActionMenu(param1, info);
			else if (g_eMenuKind[param1] == CoreMenu_Fun)
				DisplayCoreFunActionMenu(param1, info);
			else
				DisplayCoreToggleActionMenu(param1, info);
		}
		else
		{
			int uid = StringToInt(info);
			int target = GetClientOfUserId(uid);
			if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			{
				ReplyToCommand(param1, "[SM] Target is no longer available or alive.");
				DisplayCoreTargetMenu(param1);
				return 0;
			}

			g_iMenuTargetUserId[param1] = uid;
			char targetArg[16];
			FormatEx(targetArg, sizeof(targetArg), "#%d", uid);
			if (g_eMenuKind[param1] == CoreMenu_HP)
				DisplayCoreHPActionMenu(param1, targetArg);
			else if (g_eMenuKind[param1] == CoreMenu_Fun)
				DisplayCoreFunActionMenu(param1, targetArg);
			else
				DisplayCoreToggleActionMenu(param1, targetArg);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		if (g_hAdminMenu != null)
			g_hAdminMenu.Display(param1, TopMenuPosition_LastCategory);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayCoreToggleActionMenu(int admin, const char[] targetArg)
{
	Menu menu = new Menu(MenuHandler_ToggleAction);
	menu.ExitBackButton = true;
	menu.SetTitle("%s — %s", (g_eMenuKind[admin] == CoreMenu_God) ? "God Mode" : "Buddha Mode", targetArg);

	char cmdYes[64], cmdNo[64], cmdTog[64];
	FormatEx(cmdYes, sizeof(cmdYes), "%s|%s|1", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");
	FormatEx(cmdNo, sizeof(cmdNo), "%s|%s|0", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");
	FormatEx(cmdTog, sizeof(cmdTog), "%s|%s|toggle", targetArg, (g_eMenuKind[admin] == CoreMenu_God) ? "god" : "buddha");

	menu.AddItem(cmdTog, "Toggle");
	menu.AddItem(cmdYes, "Enable (ON)");
	menu.AddItem(cmdNo, "Disable (OFF)");

	menu.Display(admin, 30);
}

public int MenuHandler_ToggleAction(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64], parts[3][24];
		menu.GetItem(param2, info, sizeof(info));
		ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

		if (StrEqual(parts[1], "god"))
			ApplyGodToPattern(param1, parts[0], parts[2]);
		else
			ApplyBuddhaToPattern(param1, parts[0], parts[2]);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayCoreTargetMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayCoreHPActionMenu(int admin, const char[] targetArg)
{
	Menu menu = new Menu(MenuHandler_HPAction);
	menu.ExitBackButton = true;
	menu.SetTitle("HP — %s", targetArg);

	char t1[64], t2[64], p1[64], p2[64], p3[64], r1[64];
	FormatEx(t1, sizeof(t1), "%s|500|0|0|0", targetArg);   // temp +500
	FormatEx(t2, sizeof(t2), "%s|1000|0|1|0", targetArg);  // temp set 1000
	FormatEx(p1, sizeof(p1), "%s|500|0|1|1", targetArg);   // perm set 500
	FormatEx(p2, sizeof(p2), "%s|2000|0|1|1", targetArg);  // perm set 2000
	FormatEx(p3, sizeof(p3), "%s|10000|0|1|1", targetArg); // perm set 10000
	FormatEx(r1, sizeof(r1), "%s|0|0|1|2", targetArg);     // reset perm HP

	menu.AddItem(t1, "Temp HP: +500 (Overheal decay)");
	menu.AddItem(t2, "Temp HP: Set 1000 (Overheal decay)");
	menu.AddItem(p1, "Perm HP: Set 500 (No decay)");
	menu.AddItem(p2, "Perm HP: Set 2000 (No decay)");
	menu.AddItem(p3, "Perm HP: Set 10000 (No decay)");
	menu.AddItem(r1, "Reset Perm HP to Default");

	menu.Display(admin, 30);
}

public int MenuHandler_HPAction(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64], parts[5][24];
		menu.GetItem(param2, info, sizeof(info));
		ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

		int modeFlag = StringToInt(parts[4]);
		bool isPerm = (modeFlag == 1);
		bool isReset = (modeFlag == 2);
		ApplyHPToPattern(param1, parts[0], StringToInt(parts[1]), StringToFloat(parts[2]), StringToInt(parts[3]) != 0, isReset, isPerm);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayCoreTargetMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayCoreFunActionMenu(int admin, const char[] targetArg)
{
	Menu menu = new Menu(MenuHandler_FunAction);
	menu.ExitBackButton = true;
	menu.SetTitle("Fun Commands — %s", targetArg);

	char item[64];
	FormatEx(item, sizeof(item), "%s|strip", targetArg);     menu.AddItem(item, "Strip Weapons");
	FormatEx(item, sizeof(item), "%s|stun", targetArg);      menu.AddItem(item, "Bonk Stun (5s)");
	FormatEx(item, sizeof(item), "%s|scare", targetArg);     menu.AddItem(item, "Ghost Scare (5s)");
	FormatEx(item, sizeof(item), "%s|fire", targetArg);      menu.AddItem(item, "Ignite");
	FormatEx(item, sizeof(item), "%s|yeet", targetArg);      menu.AddItem(item, "Yeet (Launch)");
	FormatEx(item, sizeof(item), "%s|civilian", targetArg);  menu.AddItem(item, "Civilian A-Pose");
	FormatEx(item, sizeof(item), "%s|robot", targetArg);     menu.AddItem(item, "Toggle MvM Robot");
	FormatEx(item, sizeof(item), "%s|ghost", targetArg);     menu.AddItem(item, "Toggle Ghost");
	FormatEx(item, sizeof(item), "%s|rainbow", targetArg);   menu.AddItem(item, "Toggle Rainbow Glow");
	FormatEx(item, sizeof(item), "%s|friendly", targetArg);  menu.AddItem(item, "Toggle Friendly Mode");

	menu.Display(admin, 30);
}

public int MenuHandler_FunAction(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[64], parts[2][32];
		menu.GetItem(param2, info, sizeof(info));
		ExplodeString(info, "|", parts, sizeof(parts), sizeof(parts[]));

		ApplyAdminFunToPattern(param1, parts[0], parts[1], 5.0);
		DisplayCoreFunActionMenu(param1, parts[0]);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayCoreTargetMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public void OnMapStart()
{
	g_bGrappleVoteInProgress = false;
	g_iGrappleVotesYes = 0;
	g_iGrappleVotesNo = 0;

	g_bX10VoteInProgress = false;
	g_iX10VotesYes = 0;
	g_iX10VotesNo = 0;

	g_bRandomizerVoteInProgress = false;
	g_iRandomizerVotesYes = 0;
	g_iRandomizerVotesNo = 0;

	g_fLastGrappleVoteTime = -999.0;
	g_fLastX10VoteTime = -999.0;
	g_fLastX10CreditTime = -999.0;
	g_fLastRandomizerVoteTime = -999.0;

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClientFunStates(i);
		g_fLastFriendlyToggle[i] = 0.0;
		g_fLastRespawnMe[i] = 0.0;
		g_fLastYeet[i] = 0.0;
		g_fLastSpawnBounceNotice[i] = 0.0;
		g_fLastTpaRequest[i] = -999.0;
		g_iTpaRequesterUserId[i] = 0;
		g_fTpaExpiresAt[i] = 0.0;
		g_fInOwnSpawnUntil[i] = 0.0;
	}

	RefreshModeAndRules(true);
	ClampAllLightGlows();
	PrecacheBumperCarSounds();
	CreateTimer(0.2, Timer_EnforceNoclipSpawnBuffer, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void PrecacheBumperCarSounds()
{
	PrecacheSound("buttons/blip1.wav", true);
	PrecacheSound("weapons/bumper_car_jump.wav", true);
	PrecacheSound("weapons/bumper_car_jump_land.wav", true);
	PrecacheSound("weapons/bumper_car_speed_boost_start.wav", true);
	PrecacheSound("weapons/bumper_car_speed_boost_stop.wav", true);
	PrecacheSound("weapons/bumper_car_go_loop.wav", true);
	PrecacheSound("weapons/bumper_car_screech.wav", true);
	char hitSound[48];
	for (int i = 1; i <= 8; i++)
	{
		Format(hitSound, sizeof(hitSound), "weapons/bumper_car_hit%d.wav", i);
		PrecacheSound(hitSound, true);
	}
}

void ClampAllLightGlows()
{
	int entity = -1;
	while ((entity = FindEntityByClassname(entity, "env_lightglow")) != -1)
	{
		ClampLightGlow(entity);
	}
}

void ClampLightGlow(int entity)
{
	if (HasEntProp(entity, Prop_Send, "m_flGlowProxySize"))
	{
		float val = GetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize");
		if (val > 64.0)
			SetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize", 64.0);
		else if (val < 0.0)
			SetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize", 0.0);
	}
}

public void Frame_ClampLightGlow(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity != INVALID_ENT_REFERENCE && IsValidEntity(entity))
		ClampLightGlow(entity);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (StrEqual(classname, "func_respawnroom", false))
	{
		SDKHook(entity, SDKHook_StartTouch, Hook_RespawnRoomTouch);
		SDKHook(entity, SDKHook_Touch, Hook_RespawnRoomTouch);
	}
	else if (StrEqual(classname, "env_lightglow", false))
	{
		RequestFrame(Frame_ClampLightGlow, EntIndexToEntRef(entity));
	}
	else if (entity > MaxClients && StrContains(classname, "tf_projectile_", false) == 0 && !StrEqual(classname, "tf_projectile_grapplinghook", false))
	{
		SDKHook(entity, SDKHook_SpawnPost, Hook_ProjectileSpawnPost);
	}
	else if (g_bAnyVanished && entity > MaxClients && (strncmp(classname, "tf_wearable", 11, false) == 0 || strncmp(classname, "tf_weapon_", 10, false) == 0 || StrEqual(classname, "tf_powerup_bottle", false) || StrEqual(classname, "saxxy", false)))
	{
		RequestFrame(Frame_CheckVanishChild, EntIndexToEntRef(entity));
	}
}

public void OnConfigsExecuted()
{
	if (g_cvGrappleHookEnable == null)
	{
		g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	}
	if (g_cvX10Enable == null)
	{
		g_cvX10Enable = FindConVar("tf2x10_enabled");
	}
	if (g_cvMaxVoiceDelay == null)
	{
		g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	}
	ApplyVoiceSpamSetting();

	HookRespawnRooms();
	RefreshModeAndRules(true);
}

public void OnClientPutInServer(int client)
{
	g_bGodMode[client] = false;
	g_bBuddhaMode[client] = false;
	g_iMenuTargetUserId[client] = 0;
	g_fInOwnSpawnUntil[client] = 0.0;
	g_iFlyBanExpires[client] = 0;
	g_fLastFlyNoCombatNotice[client] = 0.0;
	g_iVoicePitch[client] = 100;
	g_fProjSpeed[client] = 1.0;
	g_fProjSize[client] = 1.0;
	g_fFireSpeed[client] = 1.0;
	g_bSpeedoEnabled[client] = false;
	g_bWelcomed[client] = false;
	g_bWelcomeScheduled[client] = false;
	g_iTpaRequesterUserId[client] = 0;
	g_fTpaExpiresAt[client] = 0.0;
	g_fLastTpaRequest[client] = -999.0;
	if (AreClientCookiesCached(client))
		OnClientCookiesCached(client);
	if (IsValidHumanOrBot(client))
	{
		SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	}
	EvaluateLowPopFreedom(true);
}

public void OnClientDisconnect(int client)
{
	g_bGodMode[client] = false;
	g_bBuddhaMode[client] = false;
	g_iFlyBanExpires[client] = 0;
	ResetClientFunStates(client);
	g_fLastFriendlyToggle[client] = 0.0;
	g_fLastRespawnMe[client] = 0.0;
	g_fLastYeet[client] = 0.0;
	g_fLastSpawnBounceNotice[client] = 0.0;
	g_iMenuTargetUserId[client] = 0;
	g_iVoicePitch[client] = 100;
	g_fProjSpeed[client] = 1.0;
	g_fProjSize[client] = 1.0;
	g_fFireSpeed[client] = 1.0;
	g_bSpeedoEnabled[client] = false;
	g_bWelcomed[client] = false;
	g_bWelcomeScheduled[client] = false;
	g_iTpaRequesterUserId[client] = 0;
	g_fTpaExpiresAt[client] = 0.0;
	g_fLastTpaRequest[client] = -999.0;

	RequestFrame(Frame_EvaluateLowPop);
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
		return Plugin_Continue;

	if (g_bFriendlyMode[victim] || (attacker > 0 && attacker <= MaxClients && IsClientInGame(attacker) && g_bFriendlyMode[attacker]))
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	// No-Combat Flight: block non-admins from dealing PvP damage while flying/noclipping
	if (g_cvFlyNoCombat != null && g_cvFlyNoCombat.BoolValue
		&& attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker))
	{
		if (GetEntityMoveType(attacker) == MOVETYPE_NOCLIP && !CheckCommandAccess(attacker, "sm_admin", ADMFLAG_GENERIC, true))
		{
			float now = GetGameTime();
			if (now - g_fLastFlyNoCombatNotice[attacker] >= 2.0)
			{
				g_fLastFlyNoCombatNotice[attacker] = now;
				PrintCenterText(attacker, "You cannot deal damage while flying! Turn off !fly to fight.");
			}
			damage = 0.0;
			return Plugin_Handled;
		}
	}

	// Sandbox/Trade/Idle spawn room safe zone: prevents shooting through spawn windows (e.g. while flying on BigCity)
	// and prevents invulnerable shooting out from inside spawn.
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker))
	{
		if (StrEqual(g_sActiveMode, "sandbox", false) || StrEqual(g_sActiveMode, "trade", false) || StrEqual(g_sActiveMode, "idle", false))
		{
			float now = GetGameTime();
			if (now <= g_fInOwnSpawnUntil[victim] || now <= g_fInOwnSpawnUntil[attacker])
			{
				damage = 0.0;
				return Plugin_Handled;
			}
		}
	}

	if (g_bGodMode[victim])
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	// Cap percentage-scaled fall damage for !hp-boosted players (so 5M HP doesn't take 100k fall damage)
	if ((damagetype & DMG_FALL) != 0 && GetClientHealth(victim) > 600 && damage > 60.0)
	{
		damage = 60.0;
		return Plugin_Changed;
	}

	// Hot Potato mini-event: damaging another player passes the potato!
	if (g_eActiveEvent == MiniEvent_HotPotato && attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker))
	{
		if (GetClientOfUserId(g_iHotPotatoUserId) == attacker && IsPlayerAlive(victim))
		{
			SetHotPotatoHolder(victim, attacker);
		}
	}

	if (g_bBuddhaMode[victim])
	{
		int hp = GetClientHealth(victim);
		if (hp <= 1 || float(hp) - damage <= 1.0)
		{
			SetEntityHealth(victim, 1);
			damage = 0.0;
			return Plugin_Changed;
		}
	}

	return Plugin_Continue;
}

public Action UserMsg_SayText2(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init)
{
	char msgName[64], param1[128], param2[128];
	msg.ReadByte();
	msg.ReadByte();
	msg.ReadString(msgName, sizeof(msgName));
	msg.ReadString(param1, sizeof(param1));
	msg.ReadString(param2, sizeof(param2));

	if (IsX10CreditSpam(param1) || IsX10CreditSpam(param2))
	{
		if (g_cvX10CreditInterval.FloatValue <= 0.0)
		{
			return Plugin_Handled;
		}
		float now = GetGameTime();
		if (now - g_fLastX10CreditTime < g_cvX10CreditInterval.FloatValue)
		{
			return Plugin_Handled;
		}
		g_fLastX10CreditTime = now;
	}

	return Plugin_Continue;
}

bool IsX10CreditSpam(const char[] text)
{
	if (text[0] == '\0')
		return false;

	return (StrContains(text, "TF2x10", false) != -1 &&
		(StrContains(text, "created by", false) != -1 ||
		 StrContains(text, "developed by", false) != -1 ||
		 StrContains(text, "author", false) != -1 ||
		 StrContains(text, "credits", false) != -1));
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidHumanOrBot(client))
	{
		EnforceGrappleConVar();
		EnforceX10ConVar();
		SyncClientTakeDamage(client);
		if ((g_fFireSpeed[client] > 0.0 && g_fFireSpeed[client] != 1.0) || (g_fProjSpeed[client] > 0.0 && g_fProjSpeed[client] != 1.0))
			RequestFrame(Frame_ApplyWeaponModifiers, GetClientUserId(client));

		// Re-apply persistent Friendly Mode or custom color tint on respawn
		if (g_bCustomColor[client] && !g_bRainbowMode[client])
		{
			SetEntityRenderMode(client, RENDER_TRANSCOLOR);
			SetEntityRenderColor(client, g_iCustomColor[client][0], g_iCustomColor[client][1], g_iCustomColor[client][2], 255);
		}
		else if (g_bFriendlyMode[client] && !g_bRainbowMode[client])
		{
			SetEntityRenderMode(client, RENDER_TRANSCOLOR);
			SetEntityRenderColor(client, 150, 255, 150, 255);
		}
		if (g_bVanished[client])
		{
			RequestFrame(Frame_ReapplyVanish, GetClientUserId(client));
		}
		SyncClientTakeDamage(client);

		if (!IsFakeClient(client) && AreClientCookiesCached(client) && !g_bWelcomed[client] && !g_bWelcomeScheduled[client])
		{
			g_bWelcomeScheduled[client] = true;
			CreateTimer(5.0, Timer_ShowFirstTimeWelcome, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
	{
		// Preserve Godmode, Buddha, and Friendly Mode across death!
		ResetClientFunStates(client, true);

		// Instant respawn in Surf mode ONLY (skips TF2's ~4s deathcam delay)
		if (StrEqual(g_sActiveMode, "surf", false) && IsClientInGame(client))
		{
			int team = GetClientTeam(client);
			if (team == 2 || team == 3)
			{
				CreateTimer(0.1, Timer_SurfInstantRespawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
			}
		}
	}
}

public Action Timer_SurfInstantRespawn(Handle timer, int userid)
{
	if (!StrEqual(g_sActiveMode, "surf", false))
		return Plugin_Stop;

	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && !IsPlayerAlive(client))
	{
		int team = GetClientTeam(client);
		if (team == 2 || team == 3)
		{
			TF2_RespawnPlayer(client);
		}
	}
	return Plugin_Stop;
}

public void Event_PostInventoryApplication(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsValidHumanOrBot(client))
	{
		EnforceGrappleConVar();
		EnforceX10ConVar();
		SyncClientTakeDamage(client);
		if ((g_fFireSpeed[client] > 0.0 && g_fFireSpeed[client] != 1.0) || (g_fProjSpeed[client] > 0.0 && g_fProjSpeed[client] != 1.0))
			RequestFrame(Frame_ApplyWeaponModifiers, GetClientUserId(client));

		if (!IsFakeClient(client) && AreClientCookiesCached(client) && !g_bWelcomed[client] && !g_bWelcomeScheduled[client])
		{
			g_bWelcomeScheduled[client] = true;
			CreateTimer(5.0, Timer_ShowFirstTimeWelcome, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

void RefreshModeAndRules(bool fireModeForward)
{
	char prevMode[64];
	strcopy(prevMode, sizeof(prevMode), g_sActiveMode);

	GetCurrentMap(g_sCurrentMap, sizeof(g_sCurrentMap));
	ResolveActiveMode(g_sActiveMode, sizeof(g_sActiveMode), g_sCurrentMap);

	bool prevAllowed = g_bGrappleAllowedByRule;
	bool prevHardBlocked = g_bGrappleHardBlocked;
	bool prevEnabled = g_bGrappleEnabled;

	EvaluateGrappleRules(g_sActiveMode, g_sCurrentMap, g_bGrappleHardBlocked, g_bGrappleAllowedByRule);

	if (g_bGrappleHardBlocked)
	{
		g_bGrappleEnabled = false;
	}
	else if (fireModeForward || !StrEqual(prevMode, g_sActiveMode, false) || prevAllowed != g_bGrappleAllowedByRule || prevHardBlocked != g_bGrappleHardBlocked)
	{
		g_bGrappleEnabled = g_bGrappleAllowedByRule;
	}

	bool defaultX10 = IsExplicitX10Context(g_sActiveMode, g_sCurrentMap);
	if (fireModeForward || !StrEqual(prevMode, g_sActiveMode, false))
	{
		g_bX10Enabled = defaultX10;
		g_bRandomizerEnabled = false;
	}

	EnforceGrappleConVar();
	EnforceX10ConVar();
	EnforceRandomizerConVar();
	EvaluateLowPopFreedom(false);
	UpdateServerGameDescription();

	if (fireModeForward && !StrEqual(prevMode, g_sActiveMode, false))
	{
		bool restricted = IsRestrictedFunMode();
		for (int i = 1; i <= MaxClients; i++)
		{
			ResetClientFunStates(i);
			if (restricted)
				ResetClientWeaponModifiers(i);
		}

		Call_StartForward(g_fwdOnModeChanged);
		Call_PushString(prevMode);
		Call_PushString(g_sActiveMode);
		Call_PushString(g_sCurrentMap);
		Call_Finish();
	}

	if (prevAllowed != g_bGrappleAllowedByRule || prevEnabled != g_bGrappleEnabled)
	{
		Call_StartForward(g_fwdOnGrappleStateChanged);
		Call_PushCell((!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0);
		Call_PushCell(g_bGrappleEnabled ? 1 : 0);
		Call_Finish();
	}
}

bool IsBossContext(const char[] mode, const char[] mapName)
{
	return (StrEqual(mode, "boss", false) || StrContains(mapName, "boss_", false) == 0);
}

bool IsExplicitX10Context(const char[] mode, const char[] mapName)
{
	if (IsBossContext(mode, mapName))
		return false;

	if (StrEqual(mode, "sandbox", false) || StrEqual(mode, "sbox", false))
		return false;

	if (StrEqual(mode, "x10", false) || StrEqual(mode, "tf2x10", false))
		return true;

	if (StrContains(mapName, "x10_", false) == 0 || StrContains(mapName, "_x10", false) != -1)
		return true;

	return false;
}

void ResolveActiveMode(char[] outMode, int maxlen, const char[] mapName)
{
	char statePath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, statePath, sizeof(statePath), "data/multimode_state.cfg");

	if (FileExists(statePath))
	{
		KeyValues kv = new KeyValues("MultiModeState");
		if (kv.ImportFromFile(statePath))
		{
			char active[64], pending[64];
			kv.GetString("active_mode", active, sizeof(active), "");
			kv.GetString("pending_mode", pending, sizeof(pending), "");
			delete kv;

			if (pending[0] != '\0' && !StrEqual(pending, "none", false))
			{
				strcopy(outMode, maxlen, pending);
				return;
			}
			if (active[0] != '\0' && !StrEqual(active, "none", false))
			{
				strcopy(outMode, maxlen, active);
				return;
			}
		}
		else
		{
			delete kv;
		}
	}

	if (StrContains(mapName, "boss_", false) == 0)
		strcopy(outMode, maxlen, "boss");
	else if (StrContains(mapName, "vsh_", false) == 0 || StrContains(mapName, "arena_", false) == 0)
		strcopy(outMode, maxlen, "vsh");
	else if (StrContains(mapName, "ph_", false) == 0 || StrContains(mapName, "prophunt_", false) == 0)
		strcopy(outMode, maxlen, "prophunt");
	else if (StrContains(mapName, "jb_", false) == 0 || StrContains(mapName, "jail_", false) == 0 || StrContains(mapName, "ba_", false) == 0)
		strcopy(outMode, maxlen, "jailbreak");
	else if (StrContains(mapName, "dr_", false) == 0 || StrContains(mapName, "deathrun_", false) == 0)
		strcopy(outMode, maxlen, "deathrun");
	else if (StrContains(mapName, "trade_", false) == 0)
		strcopy(outMode, maxlen, "trade");
	else
		strcopy(outMode, maxlen, "none");
}

void EvaluateGrappleRules(const char[] mode, const char[] mapName, bool &hardBlocked, bool &allowedByDefault)
{
	hardBlocked = false;
	allowedByDefault = g_cvDefaultAllowGrapple.BoolValue;

	if (IsBossContext(mode, mapName) ||
		StrEqual(mode, "vsh", false) ||
		StrEqual(mode, "ff2", false) ||
		StrEqual(mode, "prophunt", false) ||
		StrEqual(mode, "ph", false) ||
		StrEqual(mode, "deathrun", false) ||
		StrEqual(mode, "dr", false) ||
		StrEqual(mode, "smashbros", false) ||
		StrEqual(mode, "bowling", false) ||
		StrEqual(mode, "microtf2", false) ||
		StrEqual(mode, "dodgeball", false) ||
		StrEqual(mode, "zi", false) ||
		StrEqual(mode, "arena", false) ||
		StrEqual(mode, "surf", false))
	{
		hardBlocked = true;
		allowedByDefault = false;
		return;
	}

	if (StrContains(mapName, "vsh_", false) == 0 ||
		StrContains(mapName, "ph_", false) == 0 ||
		StrContains(mapName, "prophunt_", false) == 0 ||
		StrContains(mapName, "dr_", false) == 0 ||
		StrContains(mapName, "deathrun_", false) == 0 ||
		StrContains(mapName, "sb_", false) == 0 ||
		StrContains(mapName, "bowl_", false) == 0 ||
		StrContains(mapName, "warioware_", false) == 0 ||
		StrContains(mapName, "tfdb_", false) == 0 ||
		StrContains(mapName, "zi_", false) == 0 ||
		StrContains(mapName, "surf_", false) == 0)
	{
		hardBlocked = true;
		allowedByDefault = false;
		return;
	}

	if (StrEqual(mode, "sandbox", false) ||
		StrEqual(mode, "sbox", false) ||
		StrEqual(mode, "trade", false) ||
		StrEqual(mode, "x10", false) ||
		StrEqual(mode, "tf2x10", false))
	{
		hardBlocked = false;
		allowedByDefault = true;
	}
}

void SetGrappleState(bool enabled, bool announce = false)
{
	if (g_bGrappleHardBlocked)
	{
		enabled = false;
	}

	bool changed = (g_bGrappleEnabled != enabled);
	g_bGrappleEnabled = enabled;
	EnforceGrappleConVar();

	if (changed)
	{
		Call_StartForward(g_fwdOnGrappleStateChanged);
		Call_PushCell((!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0);
		Call_PushCell(g_bGrappleEnabled ? 1 : 0);
		Call_Finish();
	}

	if (announce)
	{
		PrintToChatAll("%s Grappling hooks are now \x03%s\x01.", CORE_TAG, g_bGrappleEnabled ? "ENABLED" : "DISABLED");
	}
}

void EnforceGrappleConVar()
{
	if (g_cvGrappleHookEnable == null)
	{
		g_cvGrappleHookEnable = FindConVar("tf_grapplinghook_enable");
	}

	int desired = (g_bGrappleEnabled && !g_bGrappleHardBlocked) ? 1 : 0;

	if (g_cvGrappleHookEnable != null)
	{
		if (g_cvGrappleHookEnable.IntValue != desired)
		{
			g_cvGrappleHookEnable.IntValue = desired;
		}
	}

	if (desired == 1)
	{
		ApplyGrappleTuning();
	}
}

void ApplyGrappleTuning()
{
	static ConVar cvDist = null;
	static ConVar cvAccel = null;
	static ConVar cvMove = null;
	static ConVar cvProj = null;

	if (cvDist == null)  cvDist  = FindConVar("tf_grapplinghook_max_distance");
	if (cvAccel == null) cvAccel = FindConVar("tf_grapplinghook_acceleration");
	if (cvMove == null)  cvMove  = FindConVar("tf_grapplinghook_move_speed");
	if (cvProj == null)  cvProj  = FindConVar("tf_grapplinghook_projectile_speed");

	if (cvDist != null && cvDist.FloatValue != 32768.0)   cvDist.SetFloat(32768.0);
	if (cvAccel != null && cvAccel.FloatValue != 25000.0) cvAccel.SetFloat(25000.0);
	if (cvMove != null && cvMove.FloatValue != 1150.0)    cvMove.SetFloat(1150.0);
	if (cvProj != null && cvProj.FloatValue != 2400.0)    cvProj.SetFloat(2400.0);
}

void SetX10State(bool enabled, bool announce = false)
{
	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		enabled = false;
	}

	g_bX10Enabled = enabled;
	EnforceX10ConVar();
	UpdateServerGameDescription();

	if (announce)
	{
		PrintToChatAll("%s TF2x10 is now \x03%s\x01.", CORE_TAG, g_bX10Enabled ? "ENABLED" : "DISABLED");
	}
}

bool IsRandomizerBlockedMode(const char[] mode, const char[] mapName)
{
	return (
		IsBossContext(mode, mapName) ||
		StrEqual(mode, "deathrun", false) ||
		StrEqual(mode, "prophunt", false) ||
		StrEqual(mode, "dodgeball", false) ||
		StrEqual(mode, "vsh", false) ||
		StrEqual(mode, "zi", false) ||
		StrEqual(mode, "microtf2", false) ||
		StrEqual(mode, "smashbros", false) ||
		StrEqual(mode, "bowling", false) ||
		StrEqual(mode, "arena", false) ||
		StrEqual(mode, "surf", false)
	);
}

void SetRandomizerState(bool enabled, bool announce = false)
{
	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		enabled = false;
	}

	g_bRandomizerEnabled = enabled;
	EnforceRandomizerConVar();
	UpdateServerGameDescription();

	if (announce)
	{
		PrintToChatAll("%s Randomizer is now \x03%s\x01.", CORE_TAG, g_bRandomizerEnabled ? "ENABLED" : "DISABLED");
	}
}

public void TF2_OnWaitingForPlayersStart()
{
	if (StrEqual(g_sActiveMode, "sandbox", false)
		|| StrEqual(g_sActiveMode, "trade", false)
		|| StrEqual(g_sActiveMode, "idle", false)
		|| StrContains(g_sCurrentMap, "trade_", false) == 0
		|| StrContains(g_sCurrentMap, "gm_", false) == 0
		|| StrContains(g_sCurrentMap, "sandbox_", false) == 0)
	{
		ServerCommand("mp_waitingforplayers_cancel 1");
		RequestFrame(Frame_CancelWaitingForPlayers);
	}
}

public void Frame_CancelWaitingForPlayers()
{
	ServerCommand("mp_waitingforplayers_cancel 1");
}

void UpdateServerGameDescription()
{
	#if defined _SteamWorks_Included
	if (GetFeatureStatus(FeatureType_Native, "SteamWorks_SetGameDescription") != FeatureStatus_Available)
		return;

	char desc[64];
	if (StrEqual(g_sActiveMode, "sandbox", false))        strcopy(desc, sizeof(desc), "TF2Sandbox");
	else if (StrEqual(g_sActiveMode, "dodgeball", false)) strcopy(desc, sizeof(desc), "TF2 Dodgeball");
	else if (StrEqual(g_sActiveMode, "deathrun", false))  strcopy(desc, sizeof(desc), "TF2 Deathrun");
	else if (StrEqual(g_sActiveMode, "prophunt", false))  strcopy(desc, sizeof(desc), "TF2 Prop Hunt");
	else if (StrEqual(g_sActiveMode, "vsh", false))       strcopy(desc, sizeof(desc), "Versus Saxton Hale");
	else if (StrEqual(g_sActiveMode, "jailbreak", false)) strcopy(desc, sizeof(desc), "TF2 Jailbreak");
	else if (StrEqual(g_sActiveMode, "boss", false))      strcopy(desc, sizeof(desc), "TF2 Boss Fight");
	else if (StrEqual(g_sActiveMode, "microtf2", false))  strcopy(desc, sizeof(desc), "WarioWare TF2");
	else if (StrEqual(g_sActiveMode, "zi", false))        strcopy(desc, sizeof(desc), "Zombie Infection");
	else if (StrEqual(g_sActiveMode, "smashbros", false)) strcopy(desc, sizeof(desc), "Super Smash Bros");
	else if (StrEqual(g_sActiveMode, "bowling", false))   strcopy(desc, sizeof(desc), "TF2 Bowling");
	else if (StrEqual(g_sActiveMode, "surf", false))      strcopy(desc, sizeof(desc), "TF2 Surf");
	else if (StrEqual(g_sActiveMode, "x10", false))       strcopy(desc, sizeof(desc), "TF2 x10");
	else                                                  strcopy(desc, sizeof(desc), "Team Fortress");

	if (g_bX10Enabled && !StrEqual(g_sActiveMode, "x10", false))
		StrCat(desc, sizeof(desc), " [x10]");
	if (g_bRandomizerEnabled)
		StrCat(desc, sizeof(desc), " [Rand]");

	SteamWorks_SetGameDescription(desc);
	#endif
}

void EnforceRandomizerConVar()
{
	if (g_cvRandomizerEnable == null)
	{
		g_cvRandomizerEnable = FindConVar("randomizer_enabled");
	}

	if (g_cvRandomizerEnable != null)
	{
		int desired = g_bRandomizerEnabled ? 1 : 0;
		if (g_cvRandomizerEnable.IntValue != desired)
		{
			g_cvRandomizerEnable.IntValue = desired;
		}
	}
}

void EnforceX10ConVar()
{
	if (g_cvX10Enable == null)
	{
		g_cvX10Enable = FindConVar("tf2x10_enabled");
	}
	if (g_cvMaxVoiceDelay == null)
	{
		g_cvMaxVoiceDelay = FindConVar("tf_max_voice_speak_delay");
	}
	ApplyVoiceSpamSetting();

	if (g_cvX10Enable != null)
	{
		int desired = g_bX10Enabled ? 1 : 0;
		if (g_cvX10Enable.IntValue != desired)
		{
			g_cvX10Enable.IntValue = desired;
		}
	}
}

public Action Command_AdminGrapple(int client, int args)
{
	if (g_bGrappleHardBlocked)
	{
		ReplyToCommand(client, "[The Forge] Grappling hooks are hard-blocked on mode '%s' / map '%s'.", g_sActiveMode, g_sCurrentMap);
		return Plugin_Handled;
	}

	bool nextState = !g_bGrappleEnabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetGrappleState(nextState, true);
	ShowActivity2(client, "[The Forge] ", "%s grappling hooks.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_AdminX10(int client, int args)
{
	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		ReplyToCommand(client, "[The Forge] TF2x10 is disabled during Boss Fight mode/maps.");
		return Plugin_Handled;
	}

	bool nextState = !g_bX10Enabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetX10State(nextState, true);
	ShowActivity2(client, "[The Forge] ", "%s x10 mode.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_AdminRandomizer(int client, int args)
{
	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		ReplyToCommand(client, "[The Forge] Randomizer is disabled during mode '%s'.", g_sActiveMode);
		return Plugin_Handled;
	}

	bool nextState = !g_bRandomizerEnabled;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "1", false) || StrEqual(arg, "on", false) || StrEqual(arg, "enable", false))
			nextState = true;
		else if (StrEqual(arg, "0", false) || StrEqual(arg, "off", false) || StrEqual(arg, "disable", false))
			nextState = false;
	}

	SetRandomizerState(nextState, true);
	ShowActivity2(client, "[The Forge] ", "%s Randomizer.", nextState ? "enabled" : "disabled");
	return Plugin_Handled;
}

public Action Command_VoteRandomizer(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsRandomizerBlockedMode(g_sActiveMode, g_sCurrentMap))
	{
		PrintToChat(client, "%s Randomizer votes are disabled during this gamemode.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!g_cvRandomizerVoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s Randomizer votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (IsVoteInProgress() || g_bRandomizerVoteInProgress)
	{
		PrintToChat(client, "%s A vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastRandomizerVoteTime;
	if (elapsed < g_cvRandomizerVoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another Randomizer vote.", CORE_TAG, g_cvRandomizerVoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvRandomizerVoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start a Randomizer vote.", CORE_TAG, g_cvRandomizerVoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bRandomizerVoteInProgress = true;
	g_fLastRandomizerVoteTime = GetGameTime();
	g_iRandomizerVotesYes = 0;
	g_iRandomizerVotesNo = 0;

	bool targetState = !g_bRandomizerEnabled;
	Menu vote = new Menu(MenuHandler_RandomizerVote);
	vote.SetTitle(targetState ? "Enable Randomizer?" : "Disable Randomizer?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable Randomizer" : "Yes — Disable Randomizer");
	vote.AddItem("no", "No — Keep Current");
	if (!vote.DisplayVoteToAll(g_cvRandomizerVoteDuration.IntValue))
	{
		delete vote;
		g_bRandomizerVoteInProgress = false;
		PrintToChat(client, "%s Could not start Randomizer vote right now.", CORE_TAG);
		return Plugin_Handled;
	}

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 Randomizer.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_RandomizerVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bRandomizerVoteInProgress = false;
		bool targetState = !g_bRandomizerEnabled;

		int totalVotes = g_iRandomizerVotesYes + g_iRandomizerVotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvRandomizerVotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iRandomizerVotesYes >= needed && g_iRandomizerVotesYes > 0)
			SetRandomizerState(targetState, true);
		else
			PrintToChatAll("%s Randomizer vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iRandomizerVotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iRandomizerVotesYes++;
		else g_iRandomizerVotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bRandomizerVoteInProgress = false;
		PrintToChatAll("%s Randomizer vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_VoteGrapple(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!g_cvGrappleVoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s Grapple hook votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (g_bGrappleHardBlocked)
	{
		PrintToChat(client, "%s Grappling hooks are not allowed in \x03%s\x01.", CORE_TAG, g_sActiveMode);
		return Plugin_Handled;
	}

	if (IsVoteInProgress() || g_bGrappleVoteInProgress)
	{
		PrintToChat(client, "%s A vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastGrappleVoteTime;
	if (elapsed < g_cvGrappleVoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another grapple vote.", CORE_TAG, g_cvGrappleVoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvGrappleVoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start a grapple vote.", CORE_TAG, g_cvGrappleVoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bGrappleVoteInProgress = true;
	g_fLastGrappleVoteTime = GetGameTime();
	g_iGrappleVotesYes = 0;
	g_iGrappleVotesNo = 0;

	bool targetState = !g_bGrappleEnabled;
	Menu vote = new Menu(MenuHandler_GrappleVote);
	vote.SetTitle(targetState ? "Enable Grappling Hooks?" : "Disable Grappling Hooks?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable Grapple" : "Yes — Disable Grapple");
	vote.AddItem("no", "No — Keep Current");
	if (!vote.DisplayVoteToAll(g_cvGrappleVoteDuration.IntValue))
	{
		delete vote;
		g_bGrappleVoteInProgress = false;
		PrintToChat(client, "%s Could not start grapple vote right now.", CORE_TAG);
		return Plugin_Handled;
	}

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 grappling hooks.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_GrappleVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bGrappleVoteInProgress = false;
		bool targetState = !g_bGrappleEnabled;

		int totalVotes = g_iGrappleVotesYes + g_iGrappleVotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvGrappleVotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iGrappleVotesYes >= needed && g_iGrappleVotesYes > 0)
			SetGrappleState(targetState, true);
		else
			PrintToChatAll("%s Grapple vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iGrappleVotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
		g_iGrappleVotesYes = 0;
		g_iGrappleVotesNo = 0;
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iGrappleVotesYes++;
		else g_iGrappleVotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bGrappleVoteInProgress = false;
		PrintToChatAll("%s Grapple vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_VoteX10(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsBossContext(g_sActiveMode, g_sCurrentMap))
	{
		PrintToChat(client, "%s X10 votes are disabled during Boss Fight mode/maps.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!g_cvX10VoteEnabled.BoolValue)
	{
		PrintToChat(client, "%s X10 votes are currently disabled.", CORE_TAG);
		return Plugin_Handled;
	}

	if (IsVoteInProgress() || g_bX10VoteInProgress)
	{
		PrintToChat(client, "%s A vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float elapsed = GetGameTime() - g_fLastX10VoteTime;
	if (elapsed < g_cvX10VoteCooldown.FloatValue)
	{
		PrintToChat(client, "%s Please wait %.0fs before starting another x10 vote.", CORE_TAG, g_cvX10VoteCooldown.FloatValue - elapsed);
		return Plugin_Handled;
	}

	int humans = CountHumanPlayers();
	if (humans < g_cvX10VoteMinPlayers.IntValue)
	{
		PrintToChat(client, "%s At least %d player(s) required to start an x10 vote.", CORE_TAG, g_cvX10VoteMinPlayers.IntValue);
		return Plugin_Handled;
	}

	g_bX10VoteInProgress = true;
	g_fLastX10VoteTime = GetGameTime();
	g_iX10VotesYes = 0;
	g_iX10VotesNo = 0;

	bool targetState = !g_bX10Enabled;
	Menu vote = new Menu(MenuHandler_X10Vote);
	vote.SetTitle(targetState ? "Enable TF2x10?" : "Disable TF2x10?");
	vote.ExitButton = false;
	vote.AddItem("yes", targetState ? "Yes — Enable X10" : "Yes — Disable X10");
	vote.AddItem("no", "No — Keep Current");
	if (!vote.DisplayVoteToAll(g_cvX10VoteDuration.IntValue))
	{
		delete vote;
		g_bX10VoteInProgress = false;
		PrintToChat(client, "%s Could not start x10 vote right now.", CORE_TAG);
		return Plugin_Handled;
	}

	PrintToChatAll("%s \x03%N\x01 started a vote to \x03%s\x01 TF2x10.", CORE_TAG, client, targetState ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_X10Vote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_VoteEnd)
	{
		g_bX10VoteInProgress = false;
		bool targetState = !g_bX10Enabled;

		int totalVotes = g_iX10VotesYes + g_iX10VotesNo;
		int needed = (totalVotes > 0) ? RoundToCeil(float(totalVotes) * g_cvX10VotePassRatio.FloatValue) : 1;
		if (needed < 1)
			needed = 1;

		if (g_iX10VotesYes >= needed && g_iX10VotesYes > 0)
			SetX10State(targetState, true);
		else
			PrintToChatAll("%s X10 vote failed (%d/%d Yes votes needed).", CORE_TAG, g_iX10VotesYes, needed);
	}
	else if (action == MenuAction_VoteStart)
	{
		g_iX10VotesYes = 0;
		g_iX10VotesNo = 0;
	}
	else if (action == MenuAction_Select)
	{
		if (param2 == 0) g_iX10VotesYes++;
		else g_iX10VotesNo++;
	}
	else if (action == MenuAction_VoteCancel)
	{
		g_bX10VoteInProgress = false;
		PrintToChatAll("%s X10 vote cancelled.", CORE_TAG);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

bool ResolveTargetArgOrSelf(int admin, int args, char[] outTargetArg, int targetMaxlen, char[] outStateArg, int stateMaxlen, const char[] defaultState = "toggle")
{
	strcopy(outStateArg, stateMaxlen, defaultState);

	if (args <= 0)
	{
		if (admin <= 0 || !IsValidHumanOrBot(admin))
		{
			ReplyToCommand(admin, "[SM] Specify a target when running from console.");
			return false;
		}
		FormatEx(outTargetArg, targetMaxlen, "#%d", GetClientUserId(admin));
		return true;
	}

	char arg1[MAX_TARGET_LENGTH];
	GetCmdArg(1, arg1, sizeof(arg1));

	// Allow /god on, /god off, /god toggle, /god 1, /god 0 to apply directly to self
	if (args == 1 && IsToggleOrBoolKeyword(arg1))
	{
		if (admin <= 0 || !IsValidHumanOrBot(admin))
		{
			ReplyToCommand(admin, "[SM] Specify a target when running from console.");
			return false;
		}
		FormatEx(outTargetArg, targetMaxlen, "#%d", GetClientUserId(admin));
		strcopy(outStateArg, stateMaxlen, arg1);
		return true;
	}

	strcopy(outTargetArg, targetMaxlen, arg1);
	if (args >= 2)
	{
		GetCmdArg(2, outStateArg, stateMaxlen);
	}
	return true;
}

bool IsToggleOrBoolKeyword(const char[] s)
{
	return (StrEqual(s, "0", false) ||
		StrEqual(s, "1", false) ||
		StrEqual(s, "on", false) ||
		StrEqual(s, "off", false) ||
		StrEqual(s, "toggle", false));
}

void ApplyGodToPattern(int admin, const char[] targetArg, const char[] stateArg)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	int modeOverride = -1;
	if (StrEqual(stateArg, "1", false) || StrEqual(stateArg, "on", false))
		modeOverride = 1;
	else if (StrEqual(stateArg, "0", false) || StrEqual(stateArg, "off", false))
		modeOverride = 0;

	int changed = 0;
	bool lastState = false;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		bool next = (modeOverride == -1) ? !g_bGodMode[target] : (modeOverride == 1);
		g_bGodMode[target] = next;
		if (next)
		{
			g_bBuddhaMode[target] = false;
		}
		SyncClientTakeDamage(target);
		lastState = next;
		changed++;
	}

	if (changed <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (changed == 1 && modeOverride == -1)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] Set god mode to %s for %t.", lastState ? "ON" : "OFF", targetName);
		else ReplyToCommand(admin, "[SM] Set god mode to %s for %s.", lastState ? "ON" : "OFF", targetName);
	}
	else
	{
		char stateLabel[16];
		strcopy(stateLabel, sizeof(stateLabel), (modeOverride == 1) ? "ON" : ((modeOverride == 0) ? "OFF" : "TOGGLED"));
		if (tnIsMl) ReplyToCommand(admin, "[SM] God mode %s for %t.", stateLabel, targetName);
		else ReplyToCommand(admin, "[SM] God mode %s for %s.", stateLabel, targetName);
	}
}

void ApplyBuddhaToPattern(int admin, const char[] targetArg, const char[] stateArg)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	int modeOverride = -1;
	if (StrEqual(stateArg, "1", false) || StrEqual(stateArg, "on", false))
		modeOverride = 1;
	else if (StrEqual(stateArg, "0", false) || StrEqual(stateArg, "off", false))
		modeOverride = 0;

	int changed = 0;
	bool lastState = false;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		bool next = (modeOverride == -1) ? !g_bBuddhaMode[target] : (modeOverride == 1);
		g_bBuddhaMode[target] = next;
		if (next)
		{
			g_bGodMode[target] = false;
		}
		SyncClientTakeDamage(target);
		lastState = next;
		changed++;
	}

	if (changed <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (changed == 1 && modeOverride == -1)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] Set buddha mode to %s for %t.", lastState ? "ON" : "OFF", targetName);
		else ReplyToCommand(admin, "[SM] Set buddha mode to %s for %s.", lastState ? "ON" : "OFF", targetName);
	}
	else
	{
		char stateLabel[16];
		strcopy(stateLabel, sizeof(stateLabel), (modeOverride == 1) ? "ON" : ((modeOverride == 0) ? "OFF" : "TOGGLED"));
		if (tnIsMl) ReplyToCommand(admin, "[SM] Buddha mode %s for %t.", stateLabel, targetName);
		else ReplyToCommand(admin, "[SM] Buddha mode %s for %s.", stateLabel, targetName);
	}
}

int GetClassBaseMaxHealth(TFClassType cls)
{
	switch (cls)
	{
		case TFClass_Scout, TFClass_Engineer, TFClass_Sniper, TFClass_Spy: return 125;
		case TFClass_Soldier: return 200;
		case TFClass_Pyro, TFClass_DemoMan: return 175;
		case TFClass_Heavy: return 300;
		case TFClass_Medic: return 150;
	}
	return 125;
}

void ApplyHPToPattern(int admin, const char[] targetArg, int amount, float duration, bool exact, bool resetHp = false, bool permanent = true)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	#if defined _tf2attributes_included
	bool hasAttrib = (LibraryExists("tf2attributes") && GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetByName") == FeatureStatus_Available);
	#endif

	int appliedCount = 0;
	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		int oldHp = GetClientHealth(target);
		int baseMax = GetClassBaseMaxHealth(TF2_GetPlayerClass(target));

		if (resetHp)
		{
			#if defined _tf2attributes_included
			if (hasAttrib)
				TF2Attrib_RemoveByName(target, "max health additive bonus");
			#endif
			SetEntityHealth(target, baseMax);
			appliedCount++;
			continue;
		}

		int newHp = exact ? amount : (oldHp + amount);
		if (newHp < 1)
			newHp = 1;

		if (permanent)
		{
			// Permanent HP: raise Max Health via TF2Attributes (no overheal decay, persists across death/class)
			#if defined _tf2attributes_included
			if (hasAttrib)
			{
				int bonus = newHp - baseMax;
				if (bonus != 0)
					TF2Attrib_SetByName(target, "max health additive bonus", float(bonus));
				else
					TF2Attrib_RemoveByName(target, "max health additive bonus");
			}
			#endif
		}

		SetEntityHealth(target, newHp);
		appliedCount++;

		if (duration > 0.0)
		{
			DataPack pack;
			CreateDataTimer(duration, Timer_GiveHP_Restore, pack, TIMER_FLAG_NO_MAPCHANGE);
			pack.WriteCell(GetClientUserId(target));
			pack.WriteCell(oldHp);
			pack.WriteCell(permanent ? 1 : 0);
		}
	}

	if (appliedCount <= 0)
	{
		ReplyToCommand(admin, "[SM] No valid alive targets found.");
		return;
	}

	if (resetHp)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] Reset permanent HP to default for %t.", targetName);
		else ReplyToCommand(admin, "[SM] Reset permanent HP to default for %s.", targetName);
		return;
	}

	char kindLabel[40];
	strcopy(kindLabel, sizeof(kindLabel), permanent ? "permanent HP (no decay)" : "temporary HP (overheal decay)");
	if (duration > 0.0)
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] %s %d %s for %t (%.1fs).", exact ? "Set" : "Added", amount, kindLabel, targetName, duration);
		else ReplyToCommand(admin, "[SM] %s %d %s for %s (%.1fs).", exact ? "Set" : "Added", amount, kindLabel, targetName, duration);
	}
	else
	{
		if (tnIsMl) ReplyToCommand(admin, "[SM] %s %d %s for %t.", exact ? "Set" : "Added", amount, kindLabel, targetName);
		else ReplyToCommand(admin, "[SM] %s %d %s for %s.", exact ? "Set" : "Added", amount, kindLabel, targetName);
	}
}

public Action Command_God(int client, int args)
{
	if (client > 0 && !CheckCommandAccess(client, "sm_god", ADMFLAG_ROOT))
	{
		ReplyToCommand(client, "%s God mode is admin-only. Use \x03!friendly\x01 or \x03!buddha\x01 (in low-pop) instead!", CORE_TAG);
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], stateArg[16];
	if (!ResolveTargetArgOrSelf(client, args, targetArg, sizeof(targetArg), stateArg, sizeof(stateArg), "toggle"))
		return Plugin_Handled;

	ApplyGodToPattern(client, targetArg, stateArg);
	return Plugin_Handled;
}

public Action Command_Buddha(int client, int args)
{
	if (args == 0 && g_bLowPopFreedomActive && IsValidHumanOrBot(client))
	{
		ApplyBuddhaToPattern(client, "@me", "toggle");
		return Plugin_Handled;
	}

	if (client > 0 && !CheckCommandAccess(client, "sm_buddha", ADMFLAG_ROOT))
	{
		ReplyToCommand(client, "%s Buddha mode is only available to admins or in low-pop Sandbox/Trade (< %d players).", CORE_TAG, g_cvLowPopThreshold.IntValue);
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], stateArg[16];
	if (!ResolveTargetArgOrSelf(client, args, targetArg, sizeof(targetArg), stateArg, sizeof(stateArg), "toggle"))
		return Plugin_Handled;

	ApplyBuddhaToPattern(client, targetArg, stateArg);
	return Plugin_Handled;
}

public Action Command_PermHP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[SM] Usage: !permhp <target> <amount|+amount|reset> [seconds]");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], amtArg[16], durArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));

	if (StrEqual(amtArg, "reset", false))
	{
		ApplyHPToPattern(client, targetArg, 0, 0.0, true, true, true);
		return Plugin_Handled;
	}

	bool exact = true;
	int amount = 0;
	if (amtArg[0] == '+')
	{
		exact = false;
		amount = StringToInt(amtArg[1]);
	}
	else
	{
		amount = StringToInt(amtArg);
	}

	if (amount <= 0)
	{
		ReplyToCommand(client, "[SM] HP amount must be greater than 0 (or use 'reset').");
		return Plugin_Handled;
	}

	float duration = 0.0;
	if (args >= 3)
	{
		GetCmdArg(3, durArg, sizeof(durArg));
		duration = StringToFloat(durArg);
		if (duration < 0.0)
			duration = 0.0;
	}

	ApplyHPToPattern(client, targetArg, amount, duration, exact, false, true);
	return Plugin_Handled;
}

public Action Command_TempHP(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[SM] Usage: !temphp <target> <amount|+amount> [seconds]");
		return Plugin_Handled;
	}

	char targetArg[MAX_TARGET_LENGTH], amtArg[16], durArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, amtArg, sizeof(amtArg));

	bool exact = true;
	int amount = 0;
	if (amtArg[0] == '+')
	{
		exact = false;
		amount = StringToInt(amtArg[1]);
	}
	else
	{
		amount = StringToInt(amtArg);
	}

	if (amount <= 0)
	{
		ReplyToCommand(client, "[SM] HP amount must be greater than 0.");
		return Plugin_Handled;
	}

	float duration = 0.0;
	if (args >= 3)
	{
		GetCmdArg(3, durArg, sizeof(durArg));
		duration = StringToFloat(durArg);
		if (duration < 0.0)
			duration = 0.0;
	}

	ApplyHPToPattern(client, targetArg, amount, duration, exact, false, false);
	return Plugin_Handled;
}

public Action Timer_GiveHP_Restore(Handle timer, DataPack pack)
{
	pack.Reset();
	int userid = pack.ReadCell();
	int oldHp = pack.ReadCell();
	bool wasPerm = (pack.ReadCell() != 0);

	int client = GetClientOfUserId(userid);
	if (!IsValidHumanOrBot(client) || !IsPlayerAlive(client))
		return Plugin_Stop;

	if (wasPerm)
	{
		#if defined _tf2attributes_included
		if (LibraryExists("tf2attributes") && GetFeatureStatus(FeatureType_Native, "TF2Attrib_RemoveByName") == FeatureStatus_Available)
			TF2Attrib_RemoveByName(client, "max health additive bonus");
		#endif
	}

	int baseMax = GetClassBaseMaxHealth(TF2_GetPlayerClass(client));
	int restoreHp = (oldHp > baseMax) ? baseMax : oldHp;
	if (restoreHp < 1) restoreHp = 1;
	SetEntityHealth(client, restoreHp);
	PrintToChat(client, "%s Temporary HP wore off (HP: \x03%d\x01).", HP_PREFIX, restoreHp);

	return Plugin_Stop;
}

void ApplyAdminFunToPattern(int admin, const char[] targetArg, const char[] actionName, float duration = 5.0)
{
	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;

	int targetCount = ProcessTargetString(
		targetArg,
		admin,
		targetList,
		MAXPLAYERS,
		COMMAND_FILTER_ALIVE,
		targetName,
		sizeof(targetName),
		tnIsMl
	);

	if (targetCount <= 0)
	{
		ReplyToTargetError(admin, targetCount);
		return;
	}

	for (int i = 0; i < targetCount; i++)
	{
		int target = targetList[i];
		if (!IsValidHumanOrBot(target) || !IsPlayerAlive(target))
			continue;

		if (StrEqual(actionName, "strip"))
		{
			for (int slot = 0; slot <= 5; slot++)
				TF2_RemoveWeaponSlot(target, slot);
		}
		else if (StrEqual(actionName, "stun"))
		{
			TF2_StunPlayer(target, duration, 0.0, TF_STUNFLAGS_LOSERSTATE | TF_STUNFLAG_THIRDPERSON, admin);
		}
		else if (StrEqual(actionName, "scare"))
		{
			TF2_StunPlayer(target, duration, 0.0, TF_STUNFLAGS_GHOSTSCARE, admin);
		}
		else if (StrEqual(actionName, "fire"))
		{
			TF2_IgnitePlayer(target, (admin > 0 && IsClientInGame(admin)) ? admin : target);
		}
		else if (StrEqual(actionName, "yeet"))
		{
			float ang[3], fwd[3];
			GetClientEyeAngles(target, ang);
			GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
			fwd[2] = 0.0;
			if (GetVectorLength(fwd) < 0.01) { fwd[0] = 1.0; fwd[1] = 0.0; }
			NormalizeVector(fwd, fwd);
			ScaleVector(fwd, 2400.0);
			fwd[2] = 1150.0;
			TeleportEntity(target, NULL_VECTOR, NULL_VECTOR, fwd);
		}
		else if (StrEqual(actionName, "civilian"))
		{
			for (int slot = 0; slot <= 5; slot++)
				TF2_RemoveWeaponSlot(target, slot);
		}
		else if (StrEqual(actionName, "robot"))
		{
			Command_Robot(target, 0);
		}
		else if (StrEqual(actionName, "ghost"))
		{
			Command_Ghost(target, 0);
		}
		else if (StrEqual(actionName, "rainbow"))
		{
			Command_Rainbow(target, 0);
		}
		else if (StrEqual(actionName, "friendly"))
		{
			g_fLastFriendlyToggle[target] = 0.0;
			Command_Friendly(target, 0);
		}
	}

	if (tnIsMl) ReplyToCommand(admin, "[The Forge] Applied '%s' to %t.", actionName, targetName);
	else ReplyToCommand(admin, "[The Forge] Applied '%s' to %s.", actionName, targetName);
}

public Action Command_AdminStrip(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !strip <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "strip");
	return Plugin_Handled;
}

public Action Command_AdminStun(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !stun <target> [seconds]"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	float dur = 5.0;
	if (args >= 2) { char d[16]; GetCmdArg(2, d, sizeof(d)); dur = StringToFloat(d); if (dur <= 0.0) dur = 5.0; }
	ApplyAdminFunToPattern(client, t, "stun", dur);
	return Plugin_Handled;
}

public Action Command_AdminScare(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !scare <target> [seconds]"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	float dur = 5.0;
	if (args >= 2) { char d[16]; GetCmdArg(2, d, sizeof(d)); dur = StringToFloat(d); if (dur <= 0.0) dur = 5.0; }
	ApplyAdminFunToPattern(client, t, "scare", dur);
	return Plugin_Handled;
}

public Action Command_AdminFire(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !fire <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "fire");
	return Plugin_Handled;
}

public Action Command_AdminYeet(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !yeetplayer <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "yeet");
	return Plugin_Handled;
}

public Action Command_AdminCivilian(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !civilianize <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "civilian");
	return Plugin_Handled;
}

public Action Command_AdminRobot(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !forcerobot <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "robot");
	return Plugin_Handled;
}

public Action Command_AdminGhost(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !forceghost <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "ghost");
	return Plugin_Handled;
}

public Action Command_AdminRainbow(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !forcerainbow <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "rainbow");
	return Plugin_Handled;
}

public Action Command_AdminFriendly(int client, int args)
{
	if (args < 1) { ReplyToCommand(client, "[The Forge] Usage: !forcefriendly <target>"); return Plugin_Handled; }
	char t[MAX_TARGET_LENGTH]; GetCmdArg(1, t, sizeof(t));
	ApplyAdminFunToPattern(client, t, "friendly");
	return Plugin_Handled;
}

void HookRespawnRooms()
{
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_respawnroom")) != -1)
	{
		SDKHook(ent, SDKHook_StartTouch, Hook_RespawnRoomTouch);
		SDKHook(ent, SDKHook_Touch, Hook_RespawnRoomTouch);
	}
}

void BounceNoclipperAwayFromPoint(int client, const float center[3])
{
	float clientPos[3], pushDir[3], newPos[3], vel[3];
	GetClientAbsOrigin(client, clientPos);
	SubtractVectors(clientPos, center, pushDir);
	pushDir[2] = 0.0;
	if (GetVectorLength(pushDir, true) < 1.0)
	{
		pushDir[0] = 1.0;
		pushDir[1] = 0.0;
	}
	NormalizeVector(pushDir, pushDir);

	newPos[0] = clientPos[0] + pushDir[0] * 72.0;
	newPos[1] = clientPos[1] + pushDir[1] * 72.0;
	newPos[2] = clientPos[2];
	vel[0] = pushDir[0] * 450.0;
	vel[1] = pushDir[1] * 450.0;
	vel[2] = 0.0;
	TeleportEntity(client, newPos, NULL_VECTOR, vel);

	float now = GetGameTime();
	if (now - g_fLastSpawnBounceNotice[client] >= 0.75)
	{
		g_fLastSpawnBounceNotice[client] = now;
		PrintCenterText(client, "You cannot noclip near spawn rooms!");
	}
}

public Action Timer_EnforceNoclipSpawnBuffer(Handle timer)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;
		if (GetEntityMoveType(i) != MOVETYPE_NOCLIP)
			continue;
		if (CheckCommandAccess(i, "sm_admin", ADMFLAG_GENERIC, true))
			continue;

		if (IsClientFlyBanned(i))
		{
			SetEntityMoveType(i, MOVETYPE_WALK);
			continue;
		}

		int clientTeam = GetClientTeam(i);
		if (clientTeam <= 1)
			continue;

		float pos[3];
		GetClientAbsOrigin(i, pos);
		bool bounced = false;

		// 1. Check widened enemy func_respawnroom bounds (+220 HU X/Y, +120 HU Z)
		int room = -1;
		float origin[3], mins[3], maxs[3], center[3];
		while ((room = FindEntityByClassname(room, "func_respawnroom")) != -1)
		{
			if (!IsValidEntity(room))
				continue;
			int roomTeam = GetEntProp(room, Prop_Data, "m_iTeamNum");
			if (roomTeam <= 1 || roomTeam == clientTeam)
				continue;

			GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", origin);
			GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
			GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);

			if (pos[0] >= origin[0] + mins[0] - 220.0 && pos[0] <= origin[0] + maxs[0] + 220.0 &&
				pos[1] >= origin[1] + mins[1] - 220.0 && pos[1] <= origin[1] + maxs[1] + 220.0 &&
				pos[2] >= origin[2] + mins[2] - 120.0 && pos[2] <= origin[2] + maxs[2] + 120.0)
			{
				center[0] = origin[0] + (mins[0] + maxs[0]) * 0.5;
				center[1] = origin[1] + (mins[1] + maxs[1]) * 0.5;
				center[2] = origin[2] + (mins[2] + maxs[2]) * 0.5;
				BounceNoclipperAwayFromPoint(i, center);
				bounced = true;
				break;
			}
		}

		if (bounced)
			continue;

		// 2. Also check proximity to enemy info_player_teamspawn entities (360 HU radius)
		int sp = -1;
		float spPos[3];
		while ((sp = FindEntityByClassname(sp, "info_player_teamspawn")) != -1)
		{
			if (!IsValidEntity(sp))
				continue;
			int spTeam = GetEntProp(sp, Prop_Data, "m_iTeamNum");
			if (spTeam <= 1 || spTeam == clientTeam)
				continue;

			GetEntPropVector(sp, Prop_Data, "m_vecAbsOrigin", spPos);
			if (GetVectorDistance(pos, spPos) <= 360.0)
			{
				BounceNoclipperAwayFromPoint(i, spPos);
				break;
			}
		}
	}
	return Plugin_Continue;
}

public Action Hook_RespawnRoomTouch(int room, int other)
{
	if (!IsValidHumanOrBot(other) || !IsPlayerAlive(other))
		return Plugin_Continue;

	int roomTeam = GetEntProp(room, Prop_Data, "m_iTeamNum");
	int clientTeam = GetClientTeam(other);

	// Track when a player is inside their own team's spawn room (used for Sandbox/Trade spawn-window protection)
	if (roomTeam > 1 && clientTeam == roomTeam)
	{
		g_fInOwnSpawnUntil[other] = GetGameTime() + 0.25;
		return Plugin_Continue;
	}

	if (GetEntityMoveType(other) != MOVETYPE_NOCLIP)
		return Plugin_Continue;

	if (roomTeam > 1 && clientTeam > 1 && roomTeam != clientTeam)
	{
		float mins[3], maxs[3], roomOrigin[3], roomCenter[3], clientPos[3], pushDir[3], newPos[3], vel[3];
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);
		GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", roomOrigin);
		roomCenter[0] = roomOrigin[0] + (mins[0] + maxs[0]) * 0.5;
		roomCenter[1] = roomOrigin[1] + (mins[1] + maxs[1]) * 0.5;
		roomCenter[2] = roomOrigin[2] + (mins[2] + maxs[2]) * 0.5;

		GetClientAbsOrigin(other, clientPos);
		SubtractVectors(clientPos, roomCenter, pushDir);
		pushDir[2] = 0.0;
		if (GetVectorLength(pushDir, true) < 1.0)
		{
			pushDir[0] = 1.0;
			pushDir[1] = 0.0;
		}
		NormalizeVector(pushDir, pushDir);

		newPos[0] = clientPos[0] + pushDir[0] * 48.0;
		newPos[1] = clientPos[1] + pushDir[1] * 48.0;
		newPos[2] = clientPos[2];
		vel[0] = pushDir[0] * 400.0;
		vel[1] = pushDir[1] * 400.0;
		vel[2] = 0.0;
		TeleportEntity(other, newPos, NULL_VECTOR, vel);

		float now = GetGameTime();
		if (now - g_fLastSpawnBounceNotice[other] >= 0.75)
		{
			g_fLastSpawnBounceNotice[other] = now;
			PrintToChat(other, "%s You cannot noclip into enemy spawn rooms.", CORE_TAG);
		}
	}

	return Plugin_Continue;
}

public void Frame_EvaluateLowPop()
{
	EvaluateLowPopFreedom(true);
}

bool IsSandboxOrTradeMode()
{
	return (StrEqual(g_sActiveMode, "sandbox", false)
		|| StrEqual(g_sActiveMode, "trade", false)
		|| StrContains(g_sCurrentMap, "trade_", false) == 0);
}

void EvaluateLowPopFreedom(bool announce)
{
	int threshold = (g_cvLowPopThreshold != null) ? g_cvLowPopThreshold.IntValue : 0;
	int humans = CountHumanPlayers();
	bool isSandboxMode = StrEqual(g_sActiveMode, "sandbox", false);
	bool isSandboxOrTrade = IsSandboxOrTradeMode();
	bool shouldEnable = (isSandboxOrTrade && threshold > 0 && humans > 0 && humans < threshold);

	ConVar cvSbox = FindConVar("sbox_enable");
	if (isSandboxMode && cvSbox != null && cvSbox.IntValue != 2)
	{
		cvSbox.SetInt(2);
	}

	ConVar cvVeh = FindConVar("sm_vehicle_public");
	if (cvVeh != null)
	{
		int desiredVeh = shouldEnable ? 1 : 0;
		if (cvVeh.IntValue != desiredVeh)
			cvVeh.SetInt(desiredVeh);
	}

	if (shouldEnable == g_bLowPopFreedomActive)
		return;

	g_bLowPopFreedomActive = shouldEnable;

	if (shouldEnable)
	{
		if (cvSbox != null) cvSbox.SetInt(2);
		if (announce)
			PrintToChatAll("%s Low-pop freedom \x03ENABLED\x01 (< %d players): Vehicles (\x03!car\x01), Resize (\x03!size\x01), Infinite Ammo (\x03!aiame\x01), Airstrike (\x03!airstrike\x01) & \x03!buddha\x01 unlocked!", CORE_TAG, threshold);
	}
	else
	{
		if (!isSandboxMode && cvSbox != null) cvSbox.SetInt(1);
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsValidHumanOrBot(i))
			{
				bool changed = false;
				if (g_bGodMode[i] && !CheckCommandAccess(i, "sm_god", ADMFLAG_ROOT))
				{
					g_bGodMode[i] = false;
					changed = true;
				}
				if (g_bBuddhaMode[i] && !CheckCommandAccess(i, "sm_buddha", ADMFLAG_ROOT))
				{
					g_bBuddhaMode[i] = false;
					changed = true;
				}
				if (changed)
					SyncClientTakeDamage(i);
			}
		}
		if (announce && isSandboxOrTrade && humans >= threshold && threshold > 0)
			PrintToChatAll("%s Low-pop freedom \x03DISABLED\x01 (%d+ players): restored standard permissions.", CORE_TAG, threshold);
	}

	Call_StartForward(g_fwdOnLowPopChanged);
	Call_PushCell(shouldEnable ? 1 : 0);
	Call_Finish();
}

public void OnVoiceSpamChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	ApplyVoiceSpamSetting();
}

void ApplyVoiceSpamSetting()
{
	if (g_cvMaxVoiceDelay == null)
		return;

	if (g_cvVoiceSpam != null && g_cvVoiceSpam.BoolValue)
	{
		g_cvMaxVoiceDelay.SetBounds(ConVarBound_Lower, false);
		g_cvMaxVoiceDelay.SetFloat(-1.0);
	}
	else
	{
		g_cvMaxVoiceDelay.SetBounds(ConVarBound_Lower, true, 0.1);
		g_cvMaxVoiceDelay.SetFloat(0.5);
	}
}

public Action UserMsg_VoiceSubtitle(UserMsg msg_id, BfRead msg, const int[] players, int playersNum, bool reliable, bool init)
{
	if (g_cvVoiceHideChat != null && g_cvVoiceHideChat.BoolValue)
		return Plugin_Handled;
	return Plugin_Continue;
}

public Action CommandListener_Voicemenu(int client, const char[] command, int argc)
{
	if (g_cvVoiceSpam == null || !g_cvVoiceSpam.BoolValue)
		return Plugin_Continue;

	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	if (g_iNextSpeakTimeOffset == -1)
		g_iNextSpeakTimeOffset = FindDataMapInfo(client, "m_flNextSpeakTime");

	if (g_iNextSpeakTimeOffset != -1)
		SetEntDataFloat(client, g_iNextSpeakTimeOffset, 0.0);

	return Plugin_Continue;
}

bool IsHelpVIP(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return (GetAdminFlag(admin, Admin_Reservation) || GetAdminFlag(admin, Admin_Custom1) || GetAdminFlag(admin, Admin_Generic) || GetAdminFlag(admin, Admin_Ban) || GetAdminFlag(admin, Admin_Root));
}

bool IsHelpAdmin(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return (GetAdminFlag(admin, Admin_Generic) || GetAdminFlag(admin, Admin_Kick) || GetAdminFlag(admin, Admin_Ban) || GetAdminFlag(admin, Admin_Slay) || GetAdminFlag(admin, Admin_Root));
}

bool IsHelpRoot(int client)
{
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID)
		return false;
	return GetAdminFlag(admin, Admin_Root);
}

public Action CommandListener_Help(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	DisplayHelpMainMenu(client);
	return Plugin_Stop;
}

public Action Command_Help(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayHelpMainMenu(client);
	return Plugin_Handled;
}

enum struct HelpCmdEntry
{
	char cat[12];
	char label[48];
	char desc[96];
	char usage[64];
	char example[64];
	char execCmd[32];
}

static HelpCmdEntry g_HelpCommands[] =
{
	// Regular Player Commands (one command per line; true aliases grouped)
	{ "regular", "!hub / !menu",         "Open The Forge Hub — every feature & tool in one menu!",        "!hub / !menu",              "!hub",                    "sm_hub" },
	{ "regular", "!shop / !store",       "Spend Forge Credits on Pets, Trails, Footprints & Titles!",     "!shop",                     "!shop",                   "sm_shop" },
	{ "regular", "!profile / !rank",     "View your Level, XP, Credits, Title, Quote & Playtime.",        "!profile [player]",         "!profile",                "sm_profile" },
	{ "regular", "!titles / !quote",     "Equip free Level Titles (!titles) & set hover quote (!quote).", "!titles / !quote <text>",   "!titles",                 "sm_titles" },
	{ "regular", "!top / !grouptag",     "View Top 10 Leaderboard (!top) or toggle [FORGE] Steam tag.",   "!top / !grouptag",          "!top",                    "sm_top" },
	{ "regular", "!welcome",             "Open the New Player Quick-Start Welcome guide.",                "!welcome",                  "!welcome",                "sm_welcome" },
	{ "regular", "!style / !colors",     "Open your Name, Chat, Tag, Trail & Footprint style menu.",      "!style",                    "!style",                  "sm_style" },
	{ "regular", "!trail / !trails",     "Equip a colored player trail behind your feet.",                "!trail",                    "!trail",                  "sm_trail" },
	{ "regular", "!footprints",          "Equip Halloween spell footprints.",                             "!footprints",               "!footprints",             "sm_footprints" },
	{ "regular", "!pitch / !voicepitch", "Change your character voice pitch (25-255, 100 = normal).",     "!pitch [25-255|reset]",     "!pitch 150",              "sm_pitch" },
	{ "regular", "!model / !models",     "Swap to robot, giant, boss, or alternate class models.",        "!models",                   "!models",                 "sm_models" },
	{ "regular", "!loadout / !lo",       "Unified Loadout Hub: equip ANY TF2 weapon or hat + Unusuals/Spells.", "!loadout",          "!loadout",                "sm_loadout" },
	{ "regular", "!hats / !givehat",     "Equip/search any TF2 hat & customize Unusuals/Paints/Spells.",  "!givehat [name] or !hats",  "!givehat backwards",      "sm_hats" },
	{ "regular", "!weapons / !givewep",  "Equip any TF2 weapon & customize Unusuals/Killstreaks/Spells.", "!weapons / !givewep",       "!weapons",                "sm_weapons" },
	{ "regular", "!ks <amount>",         "Set your current killstreak count directly (e.g. !ks 10).",     "!ks <amount>",              "!ks 10",                  "sm_ks" },
	{ "regular", "!ragdoll",             "Choose Yeet, Space Program, or Moon Gravity ragdoll physics.",  "!ragdoll",                  "!ragdoll",                "sm_ragdoll" },
	{ "regular", "!pet / !pets",         "Equip a knee-high animal companion that follows you around.",   "!pet",                      "!pet",                    "sm_pet" },
	{ "regular", "!afk [reason]",        "Toggle a floating 3D AFK sign above your head.",                "!afk [reason]",             "!afk getting snacks",     "sm_afk" },
	{ "regular", "!taunt / !taunts",     "Play any TF2 taunt from the taunt menu.",                       "!taunt",                    "!taunt",                  "sm_taunt" },
	{ "regular", "!utaunt / !utaunts",   "Add an Unusual effect to your taunts (open to all players).",   "!utaunt",                   "!utaunt",                 "sm_utaunt" },
	{ "regular", "!stuck",               "Safely nudge/teleport yourself free if you get stuck.",         "!stuck",                    "!stuck",                  "sm_stuck" },
	{ "regular", "!visor / !overlay",    "Equip a cosmetic screen visor or overlay (!visor off to clear).", "!visor",                 "!visor",                  "sm_visor" },
	{ "regular", "!weather / !fog",      "Change your personal weather/fog atmosphere (!flashlight too).", "!weather",              "!weather",                "sm_weather" },
	{ "regular", "!keys / !showkeys",    "Toggle live WASD & mouse-strafe keypress HUD (auto on Surf).",  "!keys",                     "!keys",                   "sm_keys" },
	{ "regular", "!tp",                  "Switch camera to Thirdperson view.",                            "!tp",                       "!tp",                     "sm_tp" },
	{ "regular", "!fp",                  "Switch camera back to Firstperson view.",                       "!fp",                       "!fp",                     "sm_fp" },
	{ "regular", "!rtd / !perks",        "Roll The Dice for a random perk/curse (!perks lists all).",     "!rtd / !perks",             "!rtd",                    "sm_rtd" },
	{ "regular", "!friendly",            "Toggle Friendly Mode (cannot deal or take damage).",            "!friendly",                 "!friendly",               "sm_friendly" },
	{ "regular", "!robot / !robotize",   "Toggle MvM Robot model and robot voice lines.",                 "!robot",                    "!robot",                  "sm_robot" },
	{ "regular", "!ghost / !spooky",     "Toggle Halloween Ghost mode.",                                  "!ghost",                    "!ghost",                  "sm_ghost" },
	{ "regular", "!rainbow / !disco",    "Toggle cycling rainbow player color/glow.",                     "!rainbow",                  "!rainbow",                "sm_rainbow" },
	{ "regular", "!color / !colour",     "Tint your character a custom color hue (or reset).",            "!color [green|r g b|reset]","!color green",            "sm_color" },
	{ "regular", "!regen",               "Toggle passive health regeneration.",                           "!regen",                    "!regen",                  "sm_regen" },
	{ "regular", "!civilian / !apose",   "Enter Civilian A-pose by stripping weapons (!tpose).",          "!civilian",                 "!apose",                  "sm_civilian" },
	{ "regular", "!stripme",             "Strip all of your currently equipped weapons.",                 "!stripme",                  "!stripme",                "sm_stripme" },
	{ "regular", "!fireme",              "Ignite yourself briefly for fun.",                              "!fireme",                   "!fireme",                 "sm_fireme" },
	{ "regular", "!stunme",              "Bonk-stun yourself briefly.",                                   "!stunme",                   "!stunme",                 "sm_stunme" },
	{ "regular", "!scareme",             "Ghost-scare yourself briefly.",                                 "!scareme",                  "!scareme",                "sm_scareme" },
	{ "admin",   "!yeet [target]",       "Launch yourself or target(s) flying across the map.",          "!yeet @all",                "!yeet",                   "sm_yeet" },
	{ "regular", "!respawn / !respawnme","Respawn back at spawn immediately (works on Surf too).",         "!respawn",                  "!respawn",                "sm_respawn" },
	{ "regular", "!class",               "Switch TF2 class in-place without respawning (or random).",     "!class <class|random>",     "!class pyro",             "" },
	{ "regular", "!rtv",                 "Rock The Vote to trigger a Gamemode -> Map vote.",              "!rtv",                      "!rtv",                    "sm_rtv" },
	{ "regular", "!nominate / !nom",     "Nominate a gamemode or map for the next vote.",                 "!nominate [search|clear]",  "!nominate hightower",     "sm_nominate" },
	{ "regular", "!mode / !modes",       "View all server gamemodes and the currently active mode.",      "!modes",                    "!modes",                  "sm_modes" },
	{ "regular", "!nextmode",            "Check what gamemode/map is coming up next.",                    "!nextmode",                 "!nextmode",               "sm_nextmode" },
	{ "regular", "!votegrapple",         "Start a vote to toggle grappling hooks on or off.",             "!votegrapple",              "!votegrapple",            "sm_votegrapple" },
	{ "regular", "!votex10",             "Start a vote to toggle TF2x10 on or off.",                      "!votex10",                  "!votex10",                "sm_votex10" },
	{ "regular", "!voterandomizer",      "Start a vote to toggle Randomizer on or off.",                  "!voterandomizer",           "!voterandomizer",         "sm_voterandomizer" },
	{ "regular", "!votelowgrav",         "Start a vote to toggle Low Gravity (250 vs 800).",              "!votelowgrav",              "!votelowgrav",            "sm_votelowgrav" },
	{ "regular", "!voteextend",          "Start a vote to extend the current map time.",                  "!voteextend",               "!voteextend",             "sm_voteextend" },
	{ "regular", "!whisper / !w / !re",  "Privately message a player (!re replies, !pmtoggle toggles).",  "!w <player> <msg>",         "!w Bob hey!",             "" },
	{ "regular", "!bhop",                "Toggle auto-bunnyhop (when allowed in the current mode).",      "!bhop",                     "!bhop",                   "sm_bhop" },
	{ "admin",   "!homing",              "Toggle homing projectiles (Admin only; can target players).",   "!homing [target]",          "!homing",                 "sm_homing" },
	{ "regular", "!multijump / !mj",     "Configure extra mid-air jumps (when fun toys are enabled).",    "!multijump",                "!multijump",              "sm_multijump" },
	{ "regular", "!jumppad / !pad",      "Spawn movable booster jump pads (!clearpads to remove).",       "!jumppad",                  "!pad",                    "sm_jumppad" },
	{ "regular", "!build / !sandbox",    "Open the TF2Sandbox Spawnlist (Sandbox / Trade).",              "!build",                    "!build",                  "sm_build" },
	{ "regular", "!physgun / !toolgun",  "Equip the Sandbox Physics Gun (!pg) or Tool Gun (!tg).",        "!physgun / !toolgun",       "!physgun",                "sm_physgun" },
	{ "regular", "!del / !delall",       "Delete the prop you are aiming at, or all your props (!rotate).","!del / !delall",           "!del",                    "" },
	{ "regular", "!ss / !ssname",        "Save/load your Sandbox builds (!ssname <slot> <name>).",        "!ss",                       "!ss",                     "sm_ss" },
	{ "regular", "!bp / !blueprints",    "Browse, load, and rate Community Sandbox Blueprints.",          "!bp",                       "!bp",                     "sm_bp" },
	{ "regular", "!publish",             "Publish a saved Sandbox slot to Community Blueprints.",         "!publish <slot> [title]",   "!publish 1 Castle Fort",  "" },
	{ "regular", "!teleporter",          "Teleport to or delete your Sandbox Teleporters.",               "!teleporter",               "!teleporter",             "sm_teleporter" },
	{ "regular", "!dim / !dimensions",   "Parallel Sandbox dimensions & private build rooms.",            "!dim [1-4|private|invite]", "!dim private",            "sm_dim" },
	{ "regular", "!cam / !cams",         "Place working CCTV Security Cameras & shared Monitors.",        "!cam / !camexit",           "!cam",                    "sm_cam" },
	{ "regular", "!contraption",         "Thrusters, Balloons, Hoverballs, Rocket Turrets, Welds & Ropes.", "!contraption / !hoverball / !turret", "!contraption", "sm_contraption" },
	{ "regular", "!chaos",               "Vote or trigger Chaos Mod Roulette (15 wild 30s mutators!).",   "!chaos",                    "!chaos",                  "sm_chaos" },
	{ "regular", "!portal / !portalgun", "Fire Blue & Orange momentum-preserving portals on surfaces.",   "!portal [clear]",           "!portal",                 "sm_portal" },
	{ "regular", "!gravgun / !gg",       "Equip the Gravity Gun to grab & launch physics props.",         "!gravgun",                  "!gg",                     "sm_gravgun" },
	{ "regular", "!propcannon / !pc",    "Equip the Black Box Prop Cannon (Barrels, Pipes, TVs, Bombs!).","!propcannon [ammo]",        "!pc",                     "sm_propcannon" },
	{ "regular", "!forge / !forgereset", "Customize weapon projectiles/stats/homing & community recipes.","!forge / !forgepublish <name>","!forge",                "sm_forge" },
	{ "admin",   "!nuke / !armnuke",     "Spawn a physical atomic bomb (Admin only; E to arm, shoot to detonate!).", "!nuke / !armnuke", "!nuke", "sm_nuke" },
	{ "admin",   "!flyban / !flyunban",  "Blacklist or unblacklist a player from using !fly (persists).", "!flyban <target> [mins]", "!flyban Bob 60", "sm_flyban" },
	{ "admin",   "!vanish / !invis",     "Toggle total stealth invisibility (hidden from players & HUD).", "!vanish [target]",         "!vanish",                 "sm_vanish" },
	{ "admin",   "!team / !swap",        "Switch target(s) to RED, BLU, Spec, or swap teams.",            "!team <target> <red|blu|spec|swap>", "!team Bob blu", "" },
	{ "admin",   "!forcerespawn",        "Instantly respawn target player(s).",                           "!forcerespawn <target>",    "!forcerespawn @all",      "" },
	{ "admin",   "!forceclass",          "Force target player(s) onto a TF2 class (or random).",          "!forceclass <target> <class|random>", "!forceclass @all heavy", "" },
	{ "admin",   "!forcecolor",          "Tint target player(s) a solid color hue (or reset).",           "!forcecolor <target> <color|reset>", "!forcecolor Bob cyan", "" },
	{ "admin",   "!forcemodel",          "Force a TF2 boss/robot/class model on target(s) (or reset).",   "!forcemodel <target> <name|reset>", "!forcemodel @all skeleton", "" },
	{ "admin",   "!resetplayer",         "Reset all active fun/admin effects on target(s) to stock.",     "!resetplayer <target>",     "!resetplayer @all",       "" },
	{ "admin",   "!spec",                "Jump to Spectator (optionally lock onto a target player).",     "!spec [target]",            "!spec Bob",               "sm_spec" },
	{ "admin",   "!announce",            "Broadcast a server-wide colored chat & center-screen banner.",  "!announce <message>",       "!announce Event starting!", "" },
	{ "admin",   "!blackhole / !bh",     "Launch a gravitational singularity (Admin only).",                "!blackhole",                "!blackhole",              "sm_blackhole" },
	{ "regular", "!tabmenu / !tabbuild", "Toggle whether pressing TAB opens the /build menu.",            "!tabmenu",                  "!tabmenu",                "sm_tabmenu" },
	{ "regular", "!tips",                "Toggle server chat tip messages on or off.",                    "!tips",                     "!tips",                   "sm_tips" },
	{ "regular", "!fly",                 "Toggle flight/noclip (Sandbox / Trade).",                       "!fly",                      "!fly",                    "sm_fly" },
	{ "regular", "!resupply",            "Refill health and ammo instantly (Sandbox / Trade).",           "!resupply",                 "!resupply",               "sm_resupply" },
	{ "regular", "!car / !vehicle",      "Spawn a driveable buggy (Low-Pop Sandbox/Trade).",              "!car",                      "!car",                    "sm_car" },
	{ "regular", "!kart / !bumpercar",   "Toggle a Halloween Bumper Car (Sandbox / Trade / Admin).",      "!kart",                     "!kart",                   "sm_kart" },
	{ "regular", "!speed / !speedo",     "Toggle the on-screen speedometer HUD (u/s).",                   "!speed",                    "!speed",                  "sm_speed" },
	{ "regular", "!tpa",                 "Request to teleport to another player (Sandbox / Trade).",      "!tpa <player>",             "!tpa PlayerName",         "" },
	{ "regular", "!tpaccept / !tpdeny",  "Accept or deny a teleport request (!tpyes / !tpno).",           "!tpyes / !tpno",            "!tpyes",                  "sm_tpaccept" },
	{ "regular", "!size / !resizeme",    "Resize your body or reset size back to 1.0x (!resizeresetme).", "!resizeme [scale]",         "!resizeme",               "sm_resizeme" },
	{ "regular", "!resizemyhead",        "Resize your head (menu or custom scale).",                      "!resizemyhead [scale]",     "!resizemyhead",           "sm_resizemyhead" },
	{ "regular", "!resizemytorso",       "Resize your torso (menu or custom scale).",                     "!resizemytorso [scale]",    "!resizemytorso",          "sm_resizemytorso" },
	{ "regular", "!resizemyhands",       "Resize your hands (menu or custom scale).",                     "!resizemyhands [scale]",    "!resizemyhands",          "sm_resizemyhands" },
	{ "regular", "!aiame / !ammo",       "Toggle Infinite Ammo on yourself (Low-Pop Sandbox / Admin).",   "!aiame",                    "!aiame",                  "sm_aiame" },
	{ "regular", "!killeffect",          "Choose a Sci-Fi dissolve, Gold, or Ice ragdoll kill effect.",   "!killeffect",               "!killeffect",             "sm_killeffect" },
	{ "regular", "!discord",             "Open our community Discord invite directly in-game.",           "!discord",                  "!discord",                "sm_discord" },
	{ "regular", "!steam / !group",      "Open our community Steam Group page directly in-game.",         "!steam",                    "!steam",                  "sm_steam" },
	{ "regular", "!calladmin / !report", "Send an urgent alert to server admins on Discord.",             "!calladmin <reason>",       "!calladmin mic spammer",  "" },

	// VIP Commands (100% Cosmetic)
	{ "vip",     "!tag",                 "Set or clear your personal chat tag.",                          "!tag <text|clear>",         "!tag [Builder]",          "" },
	{ "vip",     "!tagcolor / !tagmenu", "Customize your personal chat tag color and style.",             "!tagmenu",                  "!tagmenu",                "sm_tagmenu" },

	// Admin Commands
	{ "admin",   "!airstrike",           "Call in a Tactical Airstrike (Admin / Low-Pop Sandbox).",       "!airstrike",                "!airstrike",              "sm_airstrike" },
	{ "admin",   "!projspeed",           "Scale projectile speed (Admin only).",                          "!projspeed [target] <val|reset>", "!projspeed 2.0",   "" },
	{ "admin",   "!projsize",            "Scale projectile size (Admin only).",                           "!projsize [target] <val|reset>",  "!projsize 3.0",    "" },
	{ "admin",   "!firespeed",           "Scale fire rate (Admin only).",                                 "!firespeed [target] <val|reset>", "!firespeed 3.0",   "" },
	{ "admin",   "!admin",               "Open the Admin Menu.",                                          "!admin",                    "!admin",                  "sm_admin" },
	{ "admin",   "!permhp / !hp",        "Set permanent Max+Current HP (persists across death/class).",   "!permhp <target> <amt|+amt|reset>", "!permhp @me 5000", "" },
	{ "admin",   "!temphp / !givehp",    "Set temporary overheal HP (decays, resets on death/class).",    "!temphp <target> <amt|+amt> [sec]", "!temphp @me 500",  "" },
	{ "admin",   "!strip / !stun / !scare", "Admin targetable fun commands (also !fire, !yeetplayer, !forcerobot).", "!stun <target> [sec]", "!stun @all 5",     "" },
	{ "admin",   "!grapple",             "Directly toggle or set grappling hooks.",                       "!grapple [0|1|toggle]",     "!grapple 1",              "sm_grapple" },
	{ "admin",   "!x10",                 "Directly toggle or set TF2x10 mode.",                           "!x10 [0|1|toggle]",         "!x10 1",                  "sm_x10" },
	{ "admin",   "!randomizer",          "Directly toggle or set Randomizer.",                            "!randomizer [0|1|toggle]",  "!randomizer 1",           "sm_randomizer" },
	{ "admin",   "!bpdelete",            "Delete a Community Blueprint by ID.",                           "!bpdelete <id>",            "!bpdelete 3",             "" },
	{ "admin",   "!forgedelete",         "Delete a Community Weapon Forge recipe by ID.",                 "!forgedelete <id>",         "!forgedelete 2",          "" },
	{ "admin",   "!vehicle_remove",      "Remove a player's vehicles (or !vehicle_removeall).",            "!vehicle_remove <target>",  "!vehicle_remove @all",    "" },
	{ "admin",   "!bots / !kickbots",    "Spawn or kick test bots/puppets (!puppets).",                   "!bots <count> / !kickbots", "!bots 4",                 "" },
	{ "admin",   "!resize / !resizereset","Resize any target player or reset their scale.",               "!resize <target> <scale>",  "!resize @me 2.0",         "" },
	{ "admin",   "!mstest / !msreload",  "Map event controls, live reload, & !mspos coordinates.",        "!mstest / !msreload",       "!mstest",                 "sm_mstest" },
	{ "admin",   "!corestatus",          "Print active mode, map, grapple, and x10 status.",              "!corestatus",               "!corestatus",             "sm_corestatus" },
	{ "admin",   "!customvote / !cvote", "Start a custom vote (pipe-separated options or Yes/No).",       "!cvote <q> | <opt1> | <opt2>", "!cvote Boss? | Yes | No", "" },
	{ "admin",   "!votemapmode",         "Start a MultiMode map vote for current or chosen gamemode.",    "!votemapmode [mode_id]",    "!votemapmode surf",       "" },
	{ "admin",   "!givew / !giveweapon", "Give any TF2 weapon to target(s) regardless of class.",         "!givew <target> <name|id>", "!givew @me minigun",      "" },
	{ "admin",   "!kick",                "Kick a player from the server.",                                "!kick <target> [reason]",   "!kick Player griefing",   "" },
	{ "admin",   "!ban",                 "Ban a player from the server.",                                 "!ban <target> <mins> [rsn]","!ban Player 60 cheating",  "" },
	{ "admin",   "!slay",                "Slay a player immediately.",                                    "!slay <target>",            "!slay Player",            "" },
	{ "admin",   "!mute / !gag",         "Mute voice or gag text chat for a player.",                     "!mute <target>",            "!mute Player",            "" },

	// Root Commands
	{ "root",    "!setmode",             "Force switch to any gamemode (optional map).",                  "!setmode <mode> [map]",     "!setmode sandbox",        "" },
	{ "root",    "!votemode",            "Force start a gamemode vote immediately.",                      "!votemode",                 "!votemode",               "sm_votemode" },
	{ "root",    "!sboxtoggle",          "Force toggle Sandbox building on any map.",                     "!sboxtoggle",               "!sboxtoggle",             "sm_sboxtoggle" },
	{ "root",    "!bossspawn",           "Summon a TF2 boss at your crosshair.",                          "!bossspawn <hhh|monoculus|merasmus|skeleton>", "!bossspawn hhh", "" },
	{ "root",    "!bosskill",            "Remove all spawned TF2 bosses.",                                "!bosskill",                 "!bosskill",               "sm_bosskill" },
	{ "root",    "!bossmutant",          "Mutate active TF2 bosses with special powers.",                 "!bossmutant <type|random|none>", "!bossmutant gravity", "" },
	{ "root",    "!forcetaunt",          "Force a taunt on any target player by taunt ID.",               "!forcetaunt <target> <id>", "!forcetaunt @me 1157",    "" },
	{ "root",    "!god",                 "Toggle god mode on self or target.",                            "!god [target] [0|1]",       "!god @me",                "sm_god" },
	{ "root",    "!buddha",              "Toggle buddha mode on self or target.",                         "!buddha [target] [0|1]",    "!buddha @me",             "sm_buddha" },
	{ "root",    "!aia",                 "Toggle Advanced Infinite Ammo on a target.",                    "!aia <target> <0|1>",       "!aia @me 1",              "" },
	{ "root",    "!noclip",              "Toggle noclip on self or target.",                              "!noclip [target]",          "!noclip",                 "sm_noclip" },
	{ "root",    "!bring / !goto",       "Teleport a player to you or teleport to them.",                 "!bring <target>",           "!bring Player",           "" },
	{ "root",    "!syncfastdl",          "Trigger FastDL sync and monitor upload progress.",              "!syncfastdl",               "!syncfastdl",             "sm_syncfastdl" },
	{ "root",    "!discord_test",        "Send test embeds to all 3 Discord webhooks.",                   "!discord_test",             "!discord_test",           "sm_discord_test" },
	{ "root",    "!discord_status_refresh", "Force refresh the live Discord Server Status embed.",        "!discord_status_refresh",   "!discord_status_refresh", "sm_discord_status_refresh" }
};

int g_iHelpSelectedIdx[MAXPLAYERS + 1];
char g_sHelpLastCat[MAXPLAYERS + 1][16];

void DisplayHelpMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_HelpMain);
	menu.SetTitle("Server Help & Commands (/help)");
	menu.AddItem("rules", "Server Rules");
	menu.AddItem("regular", "Regular Player Commands");

	if (IsHelpVIP(client))
		menu.AddItem("vip", "VIP Commands");
	if (IsHelpAdmin(client))
		menu.AddItem("admin", "Admin Commands");
	if (IsHelpRoot(client))
		menu.AddItem("root", "Root Commands");

	menu.Display(client, 30);
}

public int MenuHandler_HelpMain(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		if (StrEqual(info, "rules"))
			DisplayServerRulesMenu(param1);
		else
			DisplayHelpCategoryMenu(param1, info);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayServerRulesMenu(int client)
{
	Menu menu = new Menu(MenuHandler_HelpRules);
	menu.ExitBackButton = true;
	menu.SetTitle("Server Rules — The Forge | Sandbox & Party");
	menu.AddItem("", "1. Be respectful — no hate speech, harassment, or slurs.", ITEMDRAW_DISABLED);
	menu.AddItem("", "2. No cheating, hacking, or exploiting server bugs.", ITEMDRAW_DISABLED);
	menu.AddItem("", "3. No prop-spamming, spawn-blocking, or crashing Sandbox.", ITEMDRAW_DISABLED);
	menu.AddItem("", "4. Do not abuse !friendly, !fly, or vehicles to grief others.", ITEMDRAW_DISABLED);
	menu.AddItem("", "5. No mic spam or chat spam (keep it fun for everyone).", ITEMDRAW_DISABLED);
	menu.AddItem("", "6. Respect gamemode rules (Deathrun, Jailbreak, Prop Hunt, VSH).", ITEMDRAW_DISABLED);
	menu.AddItem("", "7. Use !calladmin <reason> or Discord to report issues/bugs.", ITEMDRAW_DISABLED);
	menu.Display(client, 45);
}

public int MenuHandler_HelpRules(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
		DisplayHelpMainMenu(param1);
	else if (action == MenuAction_End)
		delete menu;
	return 0;
}

void DisplayHelpCategoryMenu(int client, const char[] category)
{
	if (StrEqual(category, "vip") && !IsHelpVIP(client)) return;
	if (StrEqual(category, "admin") && !IsHelpAdmin(client)) return;
	if (StrEqual(category, "root") && !IsHelpRoot(client)) return;

	strcopy(g_sHelpLastCat[client], sizeof(g_sHelpLastCat[]), category);

	Menu menu = new Menu(MenuHandler_HelpCategory);
	menu.ExitBackButton = true;

	if (StrEqual(category, "regular"))      menu.SetTitle("Regular Player Commands (Select for details)");
	else if (StrEqual(category, "vip"))     menu.SetTitle("VIP Commands (Select for details)");
	else if (StrEqual(category, "admin"))   menu.SetTitle("Admin Commands (Select for details)");
	else                                    menu.SetTitle("Root Commands (Select for details)");

	for (int i = 0; i < sizeof(g_HelpCommands); i++)
	{
		if (!StrEqual(g_HelpCommands[i].cat, category))
			continue;

		char idxStr[8];
		IntToString(i, idxStr, sizeof(idxStr));
		menu.AddItem(idxStr, g_HelpCommands[i].label);
	}

	menu.Display(client, 45);
}

public int MenuHandler_HelpCategory(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		int idx = StringToInt(info);
		if (idx >= 0 && idx < sizeof(g_HelpCommands))
			DisplayHelpCommandDetail(param1, idx);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayHelpMainMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void DisplayHelpCommandDetail(int client, int idx)
{
	g_iHelpSelectedIdx[client] = idx;

	Menu menu = new Menu(MenuHandler_HelpDetail);
	menu.ExitBackButton = true;

	char title[256];
	FormatEx(title, sizeof(title), "%s\n%s\n \nUsage: %s\nExample: %s",
		g_HelpCommands[idx].label,
		g_HelpCommands[idx].desc,
		g_HelpCommands[idx].usage,
		g_HelpCommands[idx].example);
	menu.SetTitle("%s", title);

	if (g_HelpCommands[idx].execCmd[0] != '\0')
	{
		menu.AddItem("exec", "Use Command");
	}
	else
	{
		menu.AddItem("", "(Type this command in chat with its arguments)", ITEMDRAW_DISABLED);
	}

	menu.Display(client, 30);
}

public int MenuHandler_HelpDetail(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		if (StrEqual(info, "exec"))
		{
			int idx = g_iHelpSelectedIdx[param1];
			if (idx >= 0 && idx < sizeof(g_HelpCommands) && g_HelpCommands[idx].execCmd[0] != '\0')
			{
				FakeClientCommand(param1, "%s", g_HelpCommands[idx].execCmd);
			}
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		DisplayHelpCategoryMenu(param1, g_sHelpLastCat[param1]);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_OpenDiscord(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	ShowMOTDPanel(client, "The Forge Community Discord", "https://discord.gg/tT9f7BgNyv", MOTDPANEL_TYPE_URL);
	PrintToChat(client, "\x075865F2[Discord]\x01 Opening Discord... (Link also printed to console: \x0700D4FFhttps://discord.gg/tT9f7BgNyv\x01)");
	PrintToConsole(client, "[Discord] https://discord.gg/tT9f7BgNyv");
	return Plugin_Handled;
}

public Action Command_OpenSteamGroup(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	ShowMOTDPanel(client, "The Forge Steam Group", "https://steamcommunity.com/groups/MonkedasMultiMode", MOTDPANEL_TYPE_URL);
	PrintToChat(client, "\x0766C0F4[Steam Group]\x01 Opening Steam Group... (Link also printed to console: \x07A4D007https://steamcommunity.com/groups/MonkedasMultiMode\x01)");
	PrintToConsole(client, "[Steam Group] https://steamcommunity.com/groups/MonkedasMultiMode");
	return Plugin_Handled;
}

bool HasTipsDisabled(int client)
{
	if (g_hCookieDisableTips == null || !IsClientInGame(client) || IsFakeClient(client) || !AreClientCookiesCached(client))
		return false;

	char val[8];
	g_hCookieDisableTips.Get(client, val, sizeof(val));
	return StrEqual(val, "1");
}

void PrintTipToChatAll(const char[] msg)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i) || HasTipsDisabled(i))
			continue;
		PrintToChat(i, "%s", msg);
	}
}

void PrintGamemodeTip()
{
	int pick = g_iModeTipIndex % 2;
	g_iModeTipIndex = (g_iModeTipIndex + 1) % 2;

	if (IsSandboxOrTradeMode())
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FFAA00[Blueprints]\x01 Browse and spawn community Sandbox builds with \x03!bp\x01, or share your own creations with \x03!publish\x01!");
		else
			PrintTipToChatAll("\x07FFAA00[Sandbox]\x01 Try \x03!cam\x01 for working CCTV cameras, \x03!dim\x01 for private build rooms, or \x03!forge\x01 to craft custom weapons!");
		return;
	}

	if (StrEqual(g_sActiveMode, "surf", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x0700D4FF[Surf]\x01 Track your speed with \x03!speed\x01, or type \x03!respawn\x01 anytime to jump back to spawn!");
		else
			PrintTipToChatAll("\x0700D4FF[Surf]\x01 Strafe into ramps (hold A on right-sloping ramps, D on left-sloping ramps) and avoid holding W in mid-air.");
	}
	else if (StrEqual(g_sActiveMode, "x10", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FF5555[x10]\x01 Weapon stats are multiplied by 10x! Want even more chaos? Start a vote with \x03!voterandomizer\x01.");
		else
			PrintTipToChatAll("\x07FF5555[x10]\x01 Customize your loadout anytime with \x03/hats\x01 (cosmetics & unusuals) and \x03/weapons\x01 (war paints & killstreaks)!");
	}
	else if (StrEqual(g_sActiveMode, "boss", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FF8800[Boss]\x01 Watch the top HUD for the Boss HP bar and work with your team to survive multi-phase bosses!");
		else
			PrintTipToChatAll("\x07FF8800[Boss]\x01 Check \x03!help\x01 for available movement & fun commands to help you stay alive!");
	}
	else if (StrEqual(g_sActiveMode, "deathrun", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FF5555[Deathrun]\x01 Runners: dodge traps and reach the end to face Death! Death: time your triggers carefully.");
		else
			PrintTipToChatAll("\x07FF5555[Deathrun]\x01 Want to switch maps or gamemodes? Type \x03!rtv\x01 anytime to start a vote!");
	}
	else if (StrEqual(g_sActiveMode, "prophunt", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x0755FF55[PropHunt]\x01 Props: press \x03Right-Click\x01 to lock your rotation and blend in with the map!");
		else
			PrintTipToChatAll("\x0755FF55[PropHunt]\x01 Hunters: listen for prop taunts and check suspiciously placed objects — missing shots costs HP!");
	}
	else if (StrEqual(g_sActiveMode, "vsh", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FFAA00[VSH]\x01 Stick together against Saxton Hale — Medics build Uber fast and backstabs deal huge burst damage!");
		else
			PrintTipToChatAll("\x07FFAA00[VSH]\x01 Customize your cosmetics and weapons between rounds with \x03/hats\x01 and \x03/weapons\x01!");
	}
	else if (StrEqual(g_sActiveMode, "dodgeball", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x0733CCFF[Dodgeball]\x01 Airblast (\x03Right-Click\x01) to deflect homing rockets — flick your aim as you reflect to curve them!");
		else
			PrintTipToChatAll("\x0733CCFF[Dodgeball]\x01 Watch the speed HUD — rockets accelerate with every single reflect!");
	}
	else if (StrEqual(g_sActiveMode, "jailbreak", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FFAA00[Jailbreak]\x01 Prisoners: follow the Warden's orders carefully — or coordinate a sneaky rebellion!");
		else
			PrintTipToChatAll("\x07FFAA00[Jailbreak]\x01 Guards: follow the Warden's lead and avoid freekilling prisoners.");
	}
	else if (StrEqual(g_sActiveMode, "microtf2", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FF55FF[WarioWare]\x01 Read the center prompt fast — microgames speed up as the round goes on!");
		else
			PrintTipToChatAll("\x07FF55FF[WarioWare]\x01 Rack up microgame wins before the Boss Stage to take the crown!");
	}
	else if (StrEqual(g_sActiveMode, "zi", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x0755FF55[Zombie Infection]\x01 Survivors: hold high ground and stick together — every fallen teammate joins the horde!");
		else
			PrintTipToChatAll("\x0755FF55[Zombie Infection]\x01 Zombies: use your class's special ability to break through survivor defenses!");
	}
	else if (StrEqual(g_sActiveMode, "smashbros", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x07FFAA00[Smash Bros]\x01 Higher Damage %% means bigger knockback — send enemies flying off the stage to take their stocks!");
		else
			PrintTipToChatAll("\x07FFAA00[Smash Bros]\x01 Save your double-jump for recovery — taking hits briefly locks you in hitstun!");
	}
	else if (StrEqual(g_sActiveMode, "bowling", false))
	{
		if (pick == 0)
			PrintTipToChatAll("\x0733CCFF[Bowling]\x01 Line up your shot down the lane and knock down all the pins for a Strike!");
		else
			PrintTipToChatAll("\x0733CCFF[Bowling]\x01 Ready for another gamemode after your game? Type \x03!rtv\x01 anytime!");
	}
	else
	{
		PrintTipToChatAll("\x07FFAA00[Tip]\x01 Want to try another gamemode or map? Type \x03!rtv\x01 anytime to start a vote!");
	}
}

public Action Timer_ServerAdverts(Handle timer)
{
	if (g_cvAdvertInterval == null || g_cvAdvertInterval.FloatValue <= 0.0)
		return Plugin_Continue;

	if (CountHumanPlayers() <= 0)
		return Plugin_Continue;

	switch (g_iAdvertIndex % 7)
	{
		case 0:
			PrintTipToChatAll("\x07FFAA00[The Forge]\x01 Type \x03!hub\x01 or \x03!menu\x01 anytime to access Building, Weapon Forge, Cosmetics, Toys, and Votes in one place!");
		case 1:
			PrintTipToChatAll("\x07FFD700[Forge Shop]\x01 Earn Credits & XP by playing, building, and publishing! Spend Credits in \x03!shop\x01 on Pets, Trails, Footprints, Kill Effects & Titles.");
		case 2:
			PrintToChatAll("\x075865F2[Discord]\x01 Join The Forge Discord! Type \x03!discord\x01 to open it (\x0700D4FFhttps://discord.gg/tT9f7BgNyv\x01)");
		case 3:
			PrintToChatAll("\x0766C0F4[Steam Group]\x01 Join our Steam Group (\x03!steam\x01) to unlock the optional \x07FFAA00[FORGE]\x01 chat tag (\x03!grouptag\x01)!");
		case 4:
			PrintTipToChatAll("\x0733CCFF[Profiles]\x01 Check your Level & Rank with \x03!profile\x01, equip free Level Titles with \x03!titles\x01, and unlock custom hover quotes (\x03!quote\x01) at Level 20!");
		case 5:
			PrintGamemodeTip();
		case 6:
			PrintTipToChatAll("\x0755FF55[Tips]\x01 Want a quieter chat? Type \x03/tips\x01 anytime to toggle chat tips on or off.");
	}
	g_iAdvertIndex = (g_iAdvertIndex + 1) % 7;
	return Plugin_Continue;
}

public Action Hook_NormalSound(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (entity > 0 && entity <= MaxClients && IsClientInGame(entity))
	{
		if (g_bVanished[entity] && StrContains(sample, "footsteps", false) != -1)
			return Plugin_Stop;

		if (g_iVoicePitch[entity] != 100 && (channel == SNDCHAN_VOICE || StrContains(sample, "vo/", false) == 0))
		{
			pitch = g_iVoicePitch[entity];
			flags |= SND_CHANGEPITCH;
			return Plugin_Changed;
		}
	}
	return Plugin_Continue;
}

public Action Command_VoicePitch(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	if (args == 0)
	{
		DisplayVoicePitchMenu(client);
		return Plugin_Handled;
	}

	int targets[MAXPLAYERS];
	int targetCount = 0;
	char targetName[MAX_TARGET_LENGTH], arg[32];
	if (!ResolveModifierTargets(client, args, isAdmin, targets, targetCount, targetName, sizeof(targetName), arg, sizeof(arg)))
		return Plugin_Handled;

	if (StrEqual(arg, "reset", false) || StrEqual(arg, "off", false) || StrEqual(arg, "default", false))
	{
		for (int i = 0; i < targetCount; i++)
			g_iVoicePitch[targets[i]] = 100;
		PrintToChat(client, "%s Voice pitch for \x03%s\x01 reset to \x03100\x01 (normal).", CORE_TAG, targetName);
		return Plugin_Handled;
	}

	int val = StringToInt(arg);
	if (val < 25) val = 25;
	if (val > 255) val = 255;

	for (int i = 0; i < targetCount; i++)
		g_iVoicePitch[targets[i]] = val;
	PrintToChat(client, "%s Voice pitch for \x03%s\x01 set to \x03%d\x01 (25-255, 100 = normal).", CORE_TAG, targetName, val);
	return Plugin_Handled;
}

void DisplayVoicePitchMenu(int client)
{
	Menu menu = new Menu(MenuHandler_VoicePitch);
	menu.SetTitle("Voice Pitch (Current: %d)\nTip: !pitch <25-255>", g_iVoicePitch[client]);
	menu.AddItem("25",  "25 - Ultra Deep");
	menu.AddItem("50",  "50 - Deep");
	menu.AddItem("75",  "75 - Low");
	menu.AddItem("100", "100 - Normal (Reset)");
	menu.AddItem("135", "135 - High");
	menu.AddItem("180", "180 - Chipmunk");
	menu.AddItem("255", "255 - Max Squeak");
	menu.Display(client, 30);
}

public int MenuHandler_VoicePitch(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[16];
		menu.GetItem(param2, info, sizeof(info));
		int val = StringToInt(info);
		g_iVoicePitch[param1] = val;
		PrintToChat(param1, "%s Voice pitch set to \x03%d\x01.", CORE_TAG, val);
		DisplayVoicePitchMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_CoreStatus(int client, int args)
{
	int grappleCvar = (g_cvGrappleHookEnable != null) ? g_cvGrappleHookEnable.IntValue : -1;
	int x10Cvar = (g_cvX10Enable != null) ? g_cvX10Enable.IntValue : -1;
	ReplyToCommand(client, "[The Forge] Mode: %s | Map: %s | Grapple: %s (cvar %d) | X10: %s (cvar %d)",
		g_sActiveMode,
		g_sCurrentMap,
		g_bGrappleEnabled ? "on" : "off",
		grappleCvar,
		g_bX10Enabled ? "on" : "off",
		x10Cvar);
	return Plugin_Handled;
}

int CountHumanPlayers()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
			count++;
	}
	return count;
}

bool IsValidHumanOrBot(int client)
{
	return (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsClientSourceTV(client) && !IsClientReplay(client));
}

void SyncClientTakeDamage(int client)
{
	if (!IsValidHumanOrBot(client) || !IsPlayerAlive(client))
		return;
	SetEntProp(client, Prop_Data, "m_takedamage", (g_bGodMode[client] || g_bFriendlyMode[client]) ? 0 : 2);
}

void ResetClientFunStates(int client, bool preservePersistent = false)
{
	if (!preservePersistent)
	{
		g_bGodMode[client] = false;
		g_bBuddhaMode[client] = false;
		g_bCustomColor[client] = false;
		if (g_bVanished[client])
			SetClientVanish(client, false);
	}
	g_bRegenMode[client] = false;
	g_iRainbowStep[client] = 0;

	if (IsClientInGame(client))
	{
		if (g_bRobotMode[client])
		{
			SetVariantString("");
			AcceptEntityInput(client, "SetCustomModel");
		}
		if (g_bGhostMode[client])
		{
			TF2_RemoveCondition(client, TFCond_HalloweenGhostMode);
		}
		if (TF2_IsPlayerInCondition(client, TFCond_HalloweenKart))
		{
			TF2_RemoveCondition(client, TFCond_HalloweenKart);
		}
		if (g_bRainbowMode[client] || (!preservePersistent && (g_bFriendlyMode[client] || g_bCustomColor[client])))
		{
			SetEntityRenderMode(client, RENDER_NORMAL);
			SetEntityRenderColor(client, 255, 255, 255, 255);
		}
	}

	if (!preservePersistent)
	{
		g_bFriendlyMode[client] = false;
	}
	SyncClientTakeDamage(client);
	g_bRobotMode[client] = false;
	g_bGhostMode[client] = false;
	g_bRainbowMode[client] = false;
}

public int Native_IsGodMode(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return false;
	return g_bGodMode[client];
}

public int Native_IsFriendlyMode(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return false;
	return g_bFriendlyMode[client];
}

public int Native_IsClientVanished(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients)
		return false;
	return g_bVanished[client];
}

// =========================================================================
// Persistent !fly Blacklist (!flyban / !flyunban)
// =========================================================================

void InitFlyBanDB()
{
	Database.Connect(SQL_OnFlyBanDBConnect, "storage-local");
}

public void SQL_OnFlyBanDBConnect(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("[The Forge] Failed to connect to storage-local for flybans: %s", error);
		return;
	}

	g_hFlyBanDB = db;
	g_hFlyBanDB.Query(SQL_OnFlyBanGeneric,
		"CREATE TABLE IF NOT EXISTS server_core_flybans ("
		... "steamid TEXT PRIMARY KEY, "
		... "expires_at INTEGER DEFAULT 0, "
		... "name TEXT DEFAULT ''"
		... ");");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i) && !IsFakeClient(i))
			LoadClientFlyBan(i);
	}
}

public void SQL_OnFlyBanGeneric(Database db, DBResultSet results, const char[] error, any data)
{
	if (error[0] != '\0')
		LogError("[The Forge] FlyBan SQL error: %s", error);
}

public void OnClientPostAdminCheck(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	LoadClientFlyBan(client);
}

void LoadClientFlyBan(int client)
{
	if (g_hFlyBanDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hFlyBanDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[192];
	Format(query, sizeof(query), "SELECT expires_at FROM server_core_flybans WHERE steamid = '%s';", escSteam);
	g_hFlyBanDB.Query(SQL_OnLoadFlyBan, query, GetClientUserId(client));
}

public void SQL_OnLoadFlyBan(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	if (!results.FetchRow())
	{
		g_iFlyBanExpires[client] = 0;
		return;
	}

	int exp = results.FetchInt(0);
	if (exp == 0)
	{
		g_iFlyBanExpires[client] = -1; // Permanent
	}
	else if (exp > GetTime())
	{
		g_iFlyBanExpires[client] = exp;
	}
	else
	{
		g_iFlyBanExpires[client] = 0;
		RemoveClientFlyBanDB(client);
	}
}

void RemoveClientFlyBanDB(int client)
{
	if (g_hFlyBanDB == null || !IsClientAuthorized(client))
		return;
	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hFlyBanDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[160];
	Format(query, sizeof(query), "DELETE FROM server_core_flybans WHERE steamid = '%s';", escSteam);
	g_hFlyBanDB.Query(SQL_OnFlyBanGeneric, query);
}

bool IsClientFlyBanned(int client)
{
	if (client <= 0 || client > MaxClients)
		return false;
	if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		return false;

	int exp = g_iFlyBanExpires[client];
	if (exp == 0)
		return false;
	if (exp == -1)
		return true;
	if (GetTime() < exp)
		return true;

	// Expired naturally
	g_iFlyBanExpires[client] = 0;
	RemoveClientFlyBanDB(client);
	return false;
}

public Action Listener_FlyCommand(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	if (IsClientFlyBanned(client))
	{
		if (g_iFlyBanExpires[client] == -1)
		{
			PrintToChat(client, "%s Your access to \x03!fly\x01 has been revoked by an admin.", CORE_TAG);
		}
		else
		{
			int mins = (g_iFlyBanExpires[client] - GetTime() + 59) / 60;
			PrintToChat(client, "%s Your access to \x03!fly\x01 is restricted for \x03%d more minute(s)\x01.", CORE_TAG, mins);
		}
		if (IsPlayerAlive(client) && GetEntityMoveType(client) == MOVETYPE_NOCLIP)
			SetEntityMoveType(client, MOVETYPE_WALK);
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

public Action Command_FlyBan(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !flyban <target> [minutes | 0 = permanent]");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	int minutes = 0; // 0 = permanent
	if (args >= 2)
	{
		char minArg[16];
		GetCmdArg(2, minArg, sizeof(minArg));
		minutes = StringToInt(minArg);
		if (minutes < 0) minutes = 0;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;
	int count = ProcessTargetString(targetArg, client, targetList, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	int dbExp = (minutes > 0) ? (GetTime() + minutes * 60) : 0;
	int memExp = (minutes > 0) ? dbExp : -1;

	for (int i = 0; i < count; i++)
	{
		int t = targetList[i];
		if (!IsClientInGame(t) || IsFakeClient(t))
			continue;

		g_iFlyBanExpires[t] = memExp;
		if (IsPlayerAlive(t) && GetEntityMoveType(t) == MOVETYPE_NOCLIP)
			SetEntityMoveType(t, MOVETYPE_WALK);

		if (g_hFlyBanDB != null && IsClientAuthorized(t))
		{
			char steamId[32], escSteam[64], pName[64], escName[128], query[320];
			if (GetClientAuthId(t, AuthId_Steam2, steamId, sizeof(steamId)))
			{
				GetClientName(t, pName, sizeof(pName));
				g_hFlyBanDB.Escape(steamId, escSteam, sizeof(escSteam));
				g_hFlyBanDB.Escape(pName, escName, sizeof(escName));
				Format(query, sizeof(query),
					"INSERT OR REPLACE INTO server_core_flybans (steamid, expires_at, name) VALUES ('%s', %d, '%s');",
					escSteam, dbExp, escName);
				g_hFlyBanDB.Query(SQL_OnFlyBanGeneric, query);
			}
		}

		if (minutes > 0)
			PrintToChat(t, "%s An admin restricted your \x03!fly\x01 access for \x03%d minute(s)\x01.", CORE_TAG, minutes);
		else
			PrintToChat(t, "%s An admin permanently revoked your \x03!fly\x01 access.", CORE_TAG);
	}

	if (minutes > 0)
		ReplyToCommand(client, "[The Forge] Restricted !fly for %s (%d minute(s)).", targetName, minutes);
	else
		ReplyToCommand(client, "[The Forge] Permanently restricted !fly for %s.", targetName);
	return Plugin_Handled;
}

public Action Command_FlyUnban(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !flyunban <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targetList[MAXPLAYERS];
	bool tnIsMl;
	int count = ProcessTargetString(targetArg, client, targetList, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targetList[i];
		if (!IsClientInGame(t) || IsFakeClient(t))
			continue;

		g_iFlyBanExpires[t] = 0;
		RemoveClientFlyBanDB(t);
		PrintToChat(t, "%s An admin restored your \x03!fly\x01 access.", CORE_TAG);
	}

	ReplyToCommand(client, "[The Forge] Restored !fly access for %s.", targetName);
	return Plugin_Handled;
}

void ResetClientWeaponModifiers(int client)
{
	g_fProjSize[client] = 1.0;
	bool hadWeaponMods = (g_fFireSpeed[client] != 1.0 || g_fProjSpeed[client] != 1.0);
	g_fProjSpeed[client] = 1.0;
	g_fFireSpeed[client] = 1.0;
	if (hadWeaponMods && IsClientInGame(client))
	{
		ApplyClientWeaponModifiers(client);
	}
}

bool CanUseFunModifier(int client)
{
	if (IsRestrictedFunMode())
	{
		PrintToChat(client, "%s Fun modifiers are disabled in this gamemode.", CORE_TAG);
		return false;
	}
	if (IsHelpAdmin(client))
		return true;

	PrintToChat(client, "%s This command is restricted to Admins.", CORE_TAG);
	return false;
}

bool ResolveModifierTargets(int client, int args, bool isAdmin, int targets[MAXPLAYERS], int &targetCount, char[] targetName, int nameMaxLen, char[] valArg, int valMaxLen)
{
	targetCount = 0;
	valArg[0] = '\0';

	if (args >= 2 && isAdmin)
	{
		char targetStr[64];
		GetCmdArg(1, targetStr, sizeof(targetStr));
		GetCmdArg(2, valArg, valMaxLen);

		bool tnIsMl;
		int count = ProcessTargetString(targetStr, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, nameMaxLen, tnIsMl);
		if (count <= 0)
		{
			ReplyToTargetError(client, count);
			return false;
		}
		targetCount = count;
	}
	else
	{
		GetCmdArg(1, valArg, valMaxLen);
		targets[0] = client;
		targetCount = 1;
		GetClientName(client, targetName, nameMaxLen);
	}

	TrimString(valArg);
	int len = strlen(valArg);
	if (len > 1 && (valArg[len - 1] == 'x' || valArg[len - 1] == 'X'))
	{
		valArg[len - 1] = '\0';
	}
	return true;
}

public Action Command_ProjSpeed(int client, int args)
{
	if (!IsValidHumanOrBot(client) || !CanUseFunModifier(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	if (args < 1)
	{
		PrintToChat(client, "%s Current projectile speed: \x03%.2fx\x01. Usage: \x03!projspeed [target] <%s|reset>\x01", CORE_TAG, g_fProjSpeed[client], isAdmin ? "value" : "0.1-10.0");
		return Plugin_Handled;
	}

	int targets[MAXPLAYERS];
	int targetCount = 0;
	char targetName[MAX_TARGET_LENGTH], arg[32];
	if (!ResolveModifierTargets(client, args, isAdmin, targets, targetCount, targetName, sizeof(targetName), arg, sizeof(arg)))
		return Plugin_Handled;

	if (StrEqual(arg, "reset", false) || StrEqual(arg, "off", false))
	{
		for (int i = 0; i < targetCount; i++)
		{
			g_fProjSpeed[targets[i]] = 1.0;
			ApplyClientWeaponModifiers(targets[i]);
		}
		PrintToChat(client, "%s Projectile speed for \x03%s\x01 reset to \x031.00x\x01.", CORE_TAG, targetName);
		return Plugin_Handled;
	}

	float val = StringToFloat(arg);
	if (val <= 0.0)
	{
		PrintToChat(client, "%s Invalid value '\x03%s\x01'. Usage: \x03!projspeed [target] <%s|reset>\x01", CORE_TAG, arg, isAdmin ? "value" : "0.1-10.0");
		return Plugin_Handled;
	}
	if (!isAdmin)
	{
		if (val < 0.1) val = 0.1;
		if (val > 10.0) val = 10.0;
	}
	for (int i = 0; i < targetCount; i++)
	{
		g_fProjSpeed[targets[i]] = val;
		ApplyClientWeaponModifiers(targets[i]);
	}
	PrintToChat(client, "%s Projectile speed for \x03%s\x01 set to \x03%.2fx\x01.", CORE_TAG, targetName, val);
	return Plugin_Handled;
}

public Action Command_ProjSize(int client, int args)
{
	if (!IsValidHumanOrBot(client) || !CanUseFunModifier(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	if (args < 1)
	{
		PrintToChat(client, "%s Current projectile size: \x03%.2fx\x01. Usage: \x03!projsize [target] <%s|reset>\x01", CORE_TAG, g_fProjSize[client], isAdmin ? "value" : "0.25-10.0");
		return Plugin_Handled;
	}

	int targets[MAXPLAYERS];
	int targetCount = 0;
	char targetName[MAX_TARGET_LENGTH], arg[32];
	if (!ResolveModifierTargets(client, args, isAdmin, targets, targetCount, targetName, sizeof(targetName), arg, sizeof(arg)))
		return Plugin_Handled;

	if (StrEqual(arg, "reset", false) || StrEqual(arg, "off", false))
	{
		for (int i = 0; i < targetCount; i++)
			g_fProjSize[targets[i]] = 1.0;
		PrintToChat(client, "%s Projectile size for \x03%s\x01 reset to \x031.00x\x01.", CORE_TAG, targetName);
		return Plugin_Handled;
	}

	float val = StringToFloat(arg);
	if (val <= 0.0)
	{
		PrintToChat(client, "%s Invalid value '\x03%s\x01'. Usage: \x03!projsize [target] <%s|reset>\x01", CORE_TAG, arg, isAdmin ? "value" : "0.25-10.0");
		return Plugin_Handled;
	}
	if (!isAdmin)
	{
		if (val < 0.25) val = 0.25;
		if (val > 10.0) val = 10.0;
	}
	for (int i = 0; i < targetCount; i++)
		g_fProjSize[targets[i]] = val;
	PrintToChat(client, "%s Projectile size for \x03%s\x01 set to \x03%.2fx\x01.", CORE_TAG, targetName, val);
	return Plugin_Handled;
}

public Action Command_FireSpeed(int client, int args)
{
	if (!IsValidHumanOrBot(client) || !CanUseFunModifier(client))
		return Plugin_Handled;

	bool isAdmin = CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC);
	if (args < 1)
	{
		PrintToChat(client, "%s Current fire speed: \x03%.2fx\x01. Usage: \x03!firespeed [target] <%s|reset>\x01", CORE_TAG, g_fFireSpeed[client], isAdmin ? "value" : "0.1-10.0");
		return Plugin_Handled;
	}

	int targets[MAXPLAYERS];
	int targetCount = 0;
	char targetName[MAX_TARGET_LENGTH], arg[32];
	if (!ResolveModifierTargets(client, args, isAdmin, targets, targetCount, targetName, sizeof(targetName), arg, sizeof(arg)))
		return Plugin_Handled;

	if (StrEqual(arg, "reset", false) || StrEqual(arg, "off", false))
	{
		for (int i = 0; i < targetCount; i++)
		{
			g_fFireSpeed[targets[i]] = 1.0;
			ApplyClientWeaponModifiers(targets[i]);
		}
		PrintToChat(client, "%s Fire speed for \x03%s\x01 reset to \x031.00x\x01.", CORE_TAG, targetName);
		return Plugin_Handled;
	}

	float val = StringToFloat(arg);
	if (val <= 0.0)
	{
		PrintToChat(client, "%s Invalid value '\x03%s\x01'. Usage: \x03!firespeed [target] <%s|reset>\x01", CORE_TAG, arg, isAdmin ? "value" : "0.1-10.0");
		return Plugin_Handled;
	}
	if (!isAdmin)
	{
		if (val < 0.1) val = 0.1;
		if (val > 10.0) val = 10.0;
	}
	for (int i = 0; i < targetCount; i++)
	{
		g_fFireSpeed[targets[i]] = val;
		ApplyClientWeaponModifiers(targets[i]);
	}
	PrintToChat(client, "%s Fire speed for \x03%s\x01 set to \x03%.2fx\x01.", CORE_TAG, targetName, val);
	return Plugin_Handled;
}

public void Frame_ApplyWeaponModifiers(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
		ApplyClientWeaponModifiers(client);
}

void ApplyClientWeaponModifiers(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	#if defined _tf2attributes_included
	bool hasAttrib = (LibraryExists("tf2attributes") && GetFeatureStatus(FeatureType_Native, "TF2Attrib_SetByName") == FeatureStatus_Available);
	if (!hasAttrib)
		return;

	for (int slot = 0; slot <= 2; slot++)
	{
		int wep = GetPlayerWeaponSlot(client, slot);
		if (wep <= MaxClients || !IsValidEntity(wep))
			continue;

		// Fire speed via native "fire rate bonus" (melee capped at 2.0x to preserve hit-reg)
		if (g_fFireSpeed[client] == 1.0 || g_fFireSpeed[client] <= 0.0)
		{
			TF2Attrib_RemoveByName(wep, "fire rate bonus");
		}
		else
		{
			float effectiveMult = (slot == 2 && g_fFireSpeed[client] > 2.0) ? 2.0 : g_fFireSpeed[client];
			TF2Attrib_SetByName(wep, "fire rate bonus", 1.0 / effectiveMult);
		}

		// Projectile speed via native "Projectile speed increased" on primary/secondary
		// Capped at 2.6x so velocity stays under TF2's 3000 HU/s SendProp axis clamp (prevents sideways shots & DataTable spam)
		if (slot <= 1)
		{
			if (g_fProjSpeed[client] == 1.0 || g_fProjSpeed[client] <= 0.0)
			{
				TF2Attrib_RemoveByName(wep, "Projectile speed increased");
			}
			else
			{
				float safeProjMult = (g_fProjSpeed[client] > 2.6) ? 2.6 : g_fProjSpeed[client];
				TF2Attrib_SetByName(wep, "Projectile speed increased", safeProjMult);
			}
		}
	}
	#endif
}

void ClampProjectileInitialVelocity(int ent)
{
	if (!HasEntProp(ent, Prop_Send, "m_vInitialVelocity"))
		return;

	float vel[3];
	GetEntPropVector(ent, Prop_Send, "m_vInitialVelocity", vel);
	float maxAxis = FloatAbs(vel[0]);
	if (FloatAbs(vel[1]) > maxAxis) maxAxis = FloatAbs(vel[1]);
	if (FloatAbs(vel[2]) > maxAxis) maxAxis = FloatAbs(vel[2]);
	if (maxAxis > 2900.0)
	{
		ScaleVector(vel, 2900.0 / maxAxis);
		SetEntPropVector(ent, Prop_Send, "m_vInitialVelocity", vel);
		TeleportEntity(ent, NULL_VECTOR, NULL_VECTOR, vel);
	}
}

public void Hook_ProjectileSpawnPost(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
		return;

	// Proportionally clamp m_vInitialVelocity so no axis exceeds 2900 HU/s (preserves exact aim angle, prevents DataTable clamping)
	ClampProjectileInitialVelocity(entity);
	RequestFrame(Frame_ApplyProjectileMods, EntIndexToEntRef(entity));
}

public void Frame_ApplyProjectileMods(int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent <= MaxClients || !IsValidEntity(ent))
		return;

	// Flares & some projectiles set m_vInitialVelocity AFTER SpawnPost returns — clamp again on next frame!
	ClampProjectileInitialVelocity(ent);

	int owner = -1;
	if (HasEntProp(ent, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity");
	if ((owner <= 0 || owner > MaxClients) && HasEntProp(ent, Prop_Send, "m_hThrower"))
		owner = GetEntPropEnt(ent, Prop_Send, "m_hThrower");

	if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner))
		return;

	// Apply crash-safe projectile size scaling
	if (g_fProjSize[owner] > 0.0 && g_fProjSize[owner] != 1.0 && HasEntProp(ent, Prop_Send, "m_flModelScale"))
	{
		SetEntPropFloat(ent, Prop_Send, "m_flModelScale", g_fProjSize[owner]);
	}
}

bool IsRestrictedFunMode()
{
	return (IsBossContext(g_sActiveMode, g_sCurrentMap)
		|| StrEqual(g_sActiveMode, "deathrun", false)
		|| StrEqual(g_sActiveMode, "prophunt", false)
		|| StrEqual(g_sActiveMode, "dodgeball", false)
		|| StrEqual(g_sActiveMode, "vsh", false)
		|| StrEqual(g_sActiveMode, "zi", false)
		|| StrEqual(g_sActiveMode, "microtf2", false)
		|| StrEqual(g_sActiveMode, "smashbros", false)
		|| StrEqual(g_sActiveMode, "bowling", false)
		|| StrEqual(g_sActiveMode, "arena", false)
		|| StrEqual(g_sActiveMode, "surf", false));
}

public void OnMapEnd()
{
	StopMiniEvent(false);
}

public void OnPluginEnd()
{
	StopMiniEvent(false);
}

public void OnClientCookiesCached(int client)
{
	if (IsFakeClient(client))
		return;

	char val[8];
	if (g_hCookieSpeedo != null)
	{
		g_hCookieSpeedo.Get(client, val, sizeof(val));
		g_bSpeedoEnabled[client] = StrEqual(val, "1");
	}
	if (g_hCookieWelcomed != null)
	{
		g_hCookieWelcomed.Get(client, val, sizeof(val));
		g_bWelcomed[client] = StrEqual(val, "1");
	}
}

public Action Command_Welcome(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	DisplayWelcomeMenu(client);
	return Plugin_Handled;
}

public Action Timer_ShowFirstTimeWelcome(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Stop;

	if (g_bWelcomed[client])
		return Plugin_Stop;

	// Don't hijack an open vote or menu; retry once in 10s
	if (GetClientMenu(client) != MenuSource_None)
	{
		CreateTimer(10.0, Timer_ShowFirstTimeWelcome, userid, TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Stop;
	}

	MarkClientWelcomed(client);
	DisplayWelcomeMenu(client);
	return Plugin_Stop;
}

void MarkClientWelcomed(int client)
{
	g_bWelcomed[client] = true;
	g_bWelcomeScheduled[client] = true;
	if (g_hCookieWelcomed != null && AreClientCookiesCached(client))
	{
		g_hCookieWelcomed.Set(client, "1");
	}
}

void DisplayWelcomeMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Welcome);
	menu.SetTitle("Welcome to [AU] The Forge | Sandbox & Party!\nCurrent Mode: %s | Type !hub or !menu anytime:\n ", g_sActiveMode);

	menu.AddItem("hub",      "Open The Forge Hub (!hub / !menu)");
	menu.AddItem("hats",     "Equip Any Hat & Unusuals (!hats)");
	menu.AddItem("weapons",  "War Paints, Unusuals & Killstreaks (!weapons)");
	if (IsSandboxOrTradeMode())
	{
		menu.AddItem("build", "Sandbox Builder & Props (!build / TAB)");
		menu.AddItem("forge", "Custom Weapon Forge (!forge)");
	}
	else
	{
		menu.AddItem("nominate", "Nominate a Gamemode or Map (!nominate)");
	}
	menu.AddItem("rtv",      "Vote Next Gamemode / Map (!rtv)");
	menu.AddItem("discord",  "Join Community Discord (!discord)");
	menu.AddItem("close",    "Got it — Close (won't show again)");

	menu.ExitButton = true;
	menu.Display(client, 45);
}

public int MenuHandler_Welcome(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	MarkClientWelcomed(client);

	char info[16];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "hub"))
		DisplayHubMainMenu(client);
	else if (StrEqual(info, "hats"))
		FakeClientCommand(client, "sm_hats");
	else if (StrEqual(info, "weapons"))
		FakeClientCommand(client, "sm_weapons");
	else if (StrEqual(info, "build"))
		FakeClientCommand(client, "sm_build");
	else if (StrEqual(info, "forge"))
		FakeClientCommand(client, "sm_forge");
	else if (StrEqual(info, "nominate"))
		FakeClientCommand(client, "sm_nominate");
	else if (StrEqual(info, "rtv"))
		FakeClientCommand(client, "sm_rtv");
	else if (StrEqual(info, "discord"))
		FakeClientCommand(client, "sm_discord");

	PrintToChat(client, "%s Type \x03!hub\x01 or \x03!menu\x01 anytime to access everything on The Forge!", CORE_TAG);
	return 0;
}

// =========================================================================
// Unified Front-Door Hub Menu (!hub / !menu)
// =========================================================================

public Action Command_HubMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	DisplayHubMainMenu(client);
	return Plugin_Handled;
}

void DisplayHubMainMenu(int client)
{
	Menu menu = new Menu(MenuHandler_HubMain);
	menu.SetTitle("The Forge | Sandbox & Party (!hub)\nCurrent Mode: %s\n ", g_sActiveMode);

	menu.AddItem("sandbox",   "Build & Sandbox Tools");
	menu.AddItem("forge",     "Weapon Forge & Loadout");
	menu.AddItem("cosmetics", "Style, Pets & Cosmetics");
	menu.AddItem("toys",      "Fun Toys, Gadgets & Chaos");
	menu.AddItem("votes",     "Votes, Modes & Utility");
	menu.AddItem("community", "Community, Rules & Full Help");

	menu.ExitButton = true;
	menu.Display(client, 45);
}

public int MenuHandler_HubMain(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char cat[24];
	menu.GetItem(item, cat, sizeof(cat));
	DisplayHubCategoryMenu(client, cat);
	return 0;
}

void DisplayHubCategoryMenu(int client, const char[] cat)
{
	Menu menu = new Menu(MenuHandler_HubAction);
	menu.ExitBackButton = true;
	menu.ExitButton = true;

	if (StrEqual(cat, "sandbox"))
	{
		menu.SetTitle("The Forge — Build & Sandbox\n ");
		menu.AddItem("sm_build",       "Spawnlist / Prop Builder (!build)");
		menu.AddItem("sm_physgun",     "Equip Physics Gun (!pg)");
		menu.AddItem("sm_toolgun",     "Equip Tool Gun (!tg)");
		menu.AddItem("sm_dim",         "Dimensions & Private Rooms (!dim)");
		menu.AddItem("sm_contraption", "Contraptions: Thrusters/Welds/Turrets (!contraption)");
		menu.AddItem("sm_cam",         "CCTV Cameras & Monitors (!cam)");
		menu.AddItem("sm_bp",          "Community Blueprints (!bp)");
		menu.AddItem("sm_ss",          "Save / Load Your Builds (!ss)");
		menu.AddItem("sm_teleporter",  "Sandbox Teleporters (!teleporter)");
		menu.AddItem("sm_fly",         "Toggle Flight / Noclip (!fly)");
		menu.AddItem("sm_resupply",    "Instant Resupply (!resupply)");
	}
	else if (StrEqual(cat, "forge"))
	{
		menu.SetTitle("The Forge — Weapon Forge & Loadout\n ");
		menu.AddItem("sm_forge",       "Live Weapon Forge (!forge)");
		menu.AddItem("sm_loadout",     "Unified Loadout Hub (!loadout)");
		menu.AddItem("sm_hats",        "Hats, Unusuals & Spells (!hats)");
		menu.AddItem("sm_weapons",     "War Paints & Killstreaks (!weapons)");
		menu.AddItem("sm_forgereset",  "Reset Forged Weapons (!forgereset)");
	}
	else if (StrEqual(cat, "cosmetics"))
	{
		menu.SetTitle("The Forge — Shop, Profile & Cosmetics\n ");
		menu.AddItem("sm_shop",        "The Forge Cosmetic Shop (!shop)");
		menu.AddItem("sm_profile",     "My Profile, Level & Credits (!profile)");
		menu.AddItem("sm_titles",      "Level-Unlocked Titles (!titles)");
		menu.AddItem("sm_top",         "Top 10 Leaderboard (!top)");
		menu.AddItem("sm_grouptag",    "Toggle [FORGE] Steam Group Tag (!grouptag)");
		menu.AddItem("sm_pet",         "Pet Companions (!pet)");
		menu.AddItem("sm_style",       "Name, Chat & Tag Style (!style)");
		menu.AddItem("sm_trail",       "Player Trails (!trail)");
		menu.AddItem("sm_footprints",  "Halloween Footprints (!footprints)");
		menu.AddItem("sm_killeffect",  "Kill Effects: Dissolve/Gold/Ice (!killeffect)");
		menu.AddItem("sm_ragdoll",     "Ragdoll Physics (!ragdoll)");
		menu.AddItem("sm_models",      "Player & Boss Models (!models)");
		menu.AddItem("sm_color",       "Player Color Tint (!color)");
		menu.AddItem("sm_taunt",       "Any TF2 Taunt (!taunt)");
		menu.AddItem("sm_utaunt",      "Unusual Taunt Effects (!utaunt)");
		menu.AddItem("sm_visor",       "Screen Overlays / Visors (!visor)");
		menu.AddItem("sm_weather",     "Personal Weather & Flashlight (!weather)");
	}
	else if (StrEqual(cat, "toys"))
	{
		menu.SetTitle("The Forge — Fun Toys & Chaos\n ");
		menu.AddItem("sm_portal",      "Portal Gun (!portal)");
		menu.AddItem("sm_gravgun",     "Gravity Gun (!gravgun)");
		menu.AddItem("sm_propcannon",  "Black Box Prop Cannon (!propcannon)");
		menu.AddItem("sm_rtd",         "Roll The Dice (!rtd)");
		menu.AddItem("sm_chaos",       "Chaos Mod Roulette (!chaos)");
		menu.AddItem("sm_multijump",   "Multi-Jump Config (!multijump)");
		menu.AddItem("sm_jumppad",     "Spawn Jump Pads (!jumppad)");
		menu.AddItem("sm_car",         "Driveable Vehicle (!car — Low-Pop)");
		menu.AddItem("sm_kart",        "Halloween Bumper Car (!kart)");
		menu.AddItem("sm_friendly",    "Toggle Friendly Mode (!friendly)");
		menu.AddItem("sm_aiame",       "Infinite Ammo (!aiame — Low-Pop)");
		menu.AddItem("sm_resizeme",    "Resize Yourself (!size — Low-Pop)");
	}
	else if (StrEqual(cat, "votes"))
	{
		menu.SetTitle("The Forge — Votes, Modes & Utility\n ");
		menu.AddItem("sm_rtv",            "Rock The Vote (!rtv)");
		menu.AddItem("sm_nominate",       "Nominate Mode / Map (!nominate)");
		menu.AddItem("sm_modes",          "View Gamemodes (!modes)");
		menu.AddItem("sm_votegrapple",    "Vote Grappling Hooks (!votegrapple)");
		menu.AddItem("sm_votex10",        "Vote TF2x10 (!votex10)");
		menu.AddItem("sm_voterandomizer", "Vote Randomizer (!voterandomizer)");
		menu.AddItem("sm_votelowgrav",    "Vote Low Gravity (!votelowgrav)");
		menu.AddItem("sm_voteextend",     "Vote Extend Map (!voteextend)");
		menu.AddItem("sm_tp",             "Thirdperson View (!tp)");
		menu.AddItem("sm_fp",             "Firstperson View (!fp)");
		menu.AddItem("sm_speed",          "Toggle Speedometer (!speed)");
		menu.AddItem("sm_keys",           "Toggle ShowKeys HUD (!keys)");
		menu.AddItem("sm_stuck",          "Unstuck Yourself (!stuck)");
	}
	else
	{
		menu.SetTitle("The Forge — Community & Help\n ");
		menu.AddItem("sm_discord",     "Join Community Discord (!discord)");
		menu.AddItem("sm_steam",       "Join Steam Group (!steam)");
		menu.AddItem("__rules__",      "Read Server Rules");
		menu.AddItem("__help__",       "Full Command Reference (!help)");
		menu.AddItem("sm_tips",        "Toggle Chat Tips (!tips)");
		menu.AddItem("sm_pmtoggle",    "Toggle Private Whispers (!pmtoggle)");
	}

	menu.Display(client, 45);
}

public int MenuHandler_HubAction(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			DisplayHubMainMenu(client);
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char cmd[48];
	menu.GetItem(item, cmd, sizeof(cmd));

	if (StrEqual(cmd, "__rules__"))
		DisplayServerRulesMenu(client);
	else if (StrEqual(cmd, "__help__"))
		DisplayHelpMainMenu(client);
	else
		FakeClientCommand(client, "%s", cmd);

	return 0;
}

// =========================================================================
// Speedometer HUD (!speed / !speedo)
// =========================================================================

public Action Command_Speedo(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	g_bSpeedoEnabled[client] = !g_bSpeedoEnabled[client];
	if (g_hCookieSpeedo != null && AreClientCookiesCached(client))
		g_hCookieSpeedo.Set(client, g_bSpeedoEnabled[client] ? "1" : "0");

	if (!g_bSpeedoEnabled[client] && g_hSpeedoHud != null)
		ClearSyncHud(client, g_hSpeedoHud);

	PrintToChat(client, "%s Speedometer HUD is now \x03%s\x01.", CORE_TAG, g_bSpeedoEnabled[client] ? "ON" : "OFF");
	return Plugin_Handled;
}

public Action Timer_SpeedoTick(Handle timer)
{
	if (g_hSpeedoHud == null)
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_bSpeedoEnabled[i] || !IsClientInGame(i) || IsFakeClient(i))
			continue;

		int target = i;
		if (!IsPlayerAlive(i))
		{
			int obs = GetEntPropEnt(i, Prop_Send, "m_hObserverTarget");
			if (obs > 0 && obs <= MaxClients && IsClientInGame(obs) && IsPlayerAlive(obs))
				target = obs;
			else
				continue;
		}

		float vel[3];
		GetEntPropVector(target, Prop_Data, "m_vecVelocity", vel);
		float horiz = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
		float total = GetVectorLength(vel);

		float speedoY = (StrEqual(g_sActiveMode, "smashbros", false) || StrEqual(g_sActiveMode, "dodgeball", false)) ? 0.78 : 0.88;
		SetHudTextParams(-1.0, speedoY, 0.25, 100, 235, 255, 255, 0, 0.0, 0.0, 0.0);
		ShowSyncHudText(i, g_hSpeedoHud, "Speed: %d u/s (3D: %d)", RoundToNearest(horiz), RoundToNearest(total));
	}
	return Plugin_Continue;
}

// =========================================================================
// Teleport Request (!tpa / !tpaccept / !tpdeny)
// =========================================================================

public Action Command_TPA(int client, int args)
{
	if (!CanRunSelfFunCommand(client))
		return Plugin_Handled;

	bool allowedMode = (StrEqual(g_sActiveMode, "sandbox", false) || StrContains(g_sCurrentMap, "trade_", false) == 0 || g_bLowPopFreedomActive);
	if (!allowedMode)
	{
		PrintToChat(client, "%s !tpa is only available in Sandbox and Trade maps.", CORE_TAG);
		return Plugin_Handled;
	}

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!tpa <player>\x01", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now - g_fLastTpaRequest[client] < 15.0)
	{
		PrintToChat(client, "%s Please wait %.0fs before sending another teleport request.", CORE_TAG, 15.0 - (now - g_fLastTpaRequest[client]));
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArgString(targetArg, sizeof(targetArg));
	TrimString(targetArg);

	int target = FindTarget(client, targetArg, true, false);
	if (target <= 0 || target == client || !IsClientInGame(target) || IsFakeClient(target))
	{
		PrintToChat(client, "%s Could not find a valid player matching '%s'.", CORE_TAG, targetArg);
		return Plugin_Handled;
	}

	g_iTpaRequesterUserId[target] = GetClientUserId(client);
	g_fTpaExpiresAt[target] = now + 30.0;
	g_fLastTpaRequest[client] = now;

	PrintToChat(client, "%s Teleport request sent to \x03%N\x01 (expires in 30s).", CORE_TAG, target);
	PrintToChat(target, "%s \x03%N\x01 wants to teleport to you! Type \x03!tpaccept\x01 or \x03!tpdeny\x01 (30s).", CORE_TAG, client);
	return Plugin_Handled;
}

bool IsPosInOrNearTeamSpawn(const float pos[3], int team)
{
	int room = -1;
	float origin[3], mins[3], maxs[3];
	while ((room = FindEntityByClassname(room, "func_respawnroom")) != -1)
	{
		if (!IsValidEntity(room))
			continue;
		int roomTeam = GetEntProp(room, Prop_Data, "m_iTeamNum");
		if (team > 1 && roomTeam > 1 && roomTeam != team)
			continue;

		GetEntPropVector(room, Prop_Data, "m_vecAbsOrigin", origin);
		GetEntPropVector(room, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(room, Prop_Send, "m_vecMaxs", maxs);

		if (pos[0] >= origin[0] + mins[0] - 180.0 && pos[0] <= origin[0] + maxs[0] + 180.0 &&
			pos[1] >= origin[1] + mins[1] - 180.0 && pos[1] <= origin[1] + maxs[1] + 180.0 &&
			pos[2] >= origin[2] + mins[2] - 96.0  && pos[2] <= origin[2] + maxs[2] + 96.0)
		{
			return true;
		}
	}

	int sp = -1;
	float spPos[3];
	while ((sp = FindEntityByClassname(sp, "info_player_teamspawn")) != -1)
	{
		if (!IsValidEntity(sp))
			continue;
		int spTeam = GetEntProp(sp, Prop_Data, "m_iTeamNum");
		if (team > 1 && spTeam > 1 && spTeam != team)
			continue;

		GetEntPropVector(sp, Prop_Data, "m_vecAbsOrigin", spPos);
		if (GetVectorDistance(pos, spPos) <= 320.0)
			return true;
	}

	return false;
}

public Action Timer_RestoreTPACollision(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client))
	{
		if (GetEntProp(client, Prop_Data, "m_CollisionGroup") == 2)
			SetEntProp(client, Prop_Data, "m_CollisionGroup", 5); // COLLISION_GROUP_PLAYER
	}
	return Plugin_Stop;
}

public Action Command_TPAccept(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int requester = GetClientOfUserId(g_iTpaRequesterUserId[client]);
	if (requester <= 0 || !IsClientInGame(requester) || GetGameTime() > g_fTpaExpiresAt[client])
	{
		g_iTpaRequesterUserId[client] = 0;
		PrintToChat(client, "%s You have no pending teleport requests.", CORE_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client) || !IsPlayerAlive(requester))
	{
		g_iTpaRequesterUserId[client] = 0;
		PrintToChat(client, "%s Both players must be alive to complete the teleport.", CORE_TAG);
		return Plugin_Handled;
	}

	float pos[3], ang[3];
	GetClientAbsOrigin(client, pos);
	GetClientAbsAngles(client, ang);

	// Disallow teleporting an opposing-team player into/near your spawn room (keep request pending so they can step outside!)
	if (GetClientTeam(client) != GetClientTeam(requester))
	{
		if (GetGameTime() <= g_fInOwnSpawnUntil[client] || IsPosInOrNearTeamSpawn(pos, GetClientTeam(client)))
		{
			PrintToChat(client, "%s You are too close to your spawn to accept a teleport from the opposing team! Head outside into an open area first, then type \x03!tpaccept\x01 again.", CORE_TAG);
			return Plugin_Handled;
		}
	}

	g_iTpaRequesterUserId[client] = 0;
	pos[2] += 10.0;

	// Sync requester into target's dimension if they are in different dimensions
	if (LibraryExists("dimensions"))
	{
		int targetDim = Dim_GetClientDimension(client);
		if (Dim_GetClientDimension(requester) != targetDim)
		{
			Dim_SetClientDimension(requester, targetDim, false);
		}
	}

	// Brief no-player-collision window (1.5s) so players on opposing teams don't get stuck inside each other
	if (GetEntProp(requester, Prop_Data, "m_CollisionGroup") == 5)
	{
		SetEntProp(requester, Prop_Data, "m_CollisionGroup", 2); // COLLISION_GROUP_DEBRIS_TRIGGER (collides with world, not players)
		CreateTimer(1.5, Timer_RestoreTPACollision, GetClientUserId(requester), TIMER_FLAG_NO_MAPCHANGE);
	}
	if (GetEntProp(client, Prop_Data, "m_CollisionGroup") == 5)
	{
		SetEntProp(client, Prop_Data, "m_CollisionGroup", 2);
		CreateTimer(1.5, Timer_RestoreTPACollision, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	}

	TeleportEntity(requester, pos, ang, view_as<float>({0.0, 0.0, 0.0}));
	PrintToChat(client, "%s Accepted teleport request from \x03%N\x01.", CORE_TAG, requester);
	PrintToChat(requester, "%s Teleported to \x03%N\x01!", CORE_TAG, client);
	return Plugin_Handled;
}

public Action Command_TPDeny(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int requester = GetClientOfUserId(g_iTpaRequesterUserId[client]);
	g_iTpaRequesterUserId[client] = 0;

	if (requester > 0 && IsClientInGame(requester))
	{
		PrintToChat(requester, "%s \x03%N\x01 denied your teleport request.", CORE_TAG, client);
	}
	PrintToChat(client, "%s Teleport request denied.", CORE_TAG);
	return Plugin_Handled;
}

// =========================================================================
// Bumper Cars (!kart / !bumpercar)
// =========================================================================

public Action Command_Kart(int client, int args)
{
	if (!CanRunSelfFunCommand(client))
		return Plugin_Handled;

	bool allowed = (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC) || g_bLowPopFreedomActive || StrEqual(g_sActiveMode, "sandbox", false));
	if (!allowed)
	{
		PrintToChat(client, "%s Bumper Cars are public in Sandbox & Trade, or for Admins.", CORE_TAG);
		return Plugin_Handled;
	}

	if (TF2_IsPlayerInCondition(client, TFCond_HalloweenKart))
	{
		TF2_RemoveCondition(client, TFCond_HalloweenKart);
		PrintToChat(client, "%s Exited Bumper Car.", CORE_TAG);
	}
	else
	{
		TF2_AddCondition(client, TFCond_HalloweenKart, TFCondDuration_Infinite);
		PrintToChat(client, "%s Entered Bumper Car! Type \x03!kart\x01 again to exit.", CORE_TAG);
	}
	return Plugin_Handled;
}

// =========================================================================
// Quick Mini-Events (!event <lowgrav|hotpotato|classswap|stop>)
// =========================================================================

public Action Command_MiniEvent(int client, int args)
{
	// Merged into Chaos Mod (!chaos) which now includes Moon Gravity, Class Roulette, Hot Potato, and 12+ other mutators!
	if (client > 0 && IsClientInGame(client))
	{
		if (args >= 1)
		{
			char arg[32];
			GetCmdArg(1, arg, sizeof(arg));
			FakeClientCommand(client, "sm_chaos %s", arg);
		}
		else
		{
			FakeClientCommand(client, "sm_chaos");
		}
		return Plugin_Handled;
	}

	ReplyToCommand(client, "[The Forge] !event has been merged into !chaos (use !chaos in-game).");
	return Plugin_Handled;
}

stock void StartMiniEvent(MiniEventType ev)
{
	StopMiniEvent(false);

	g_eActiveEvent = ev;
	g_fEventEndsAt = GetGameTime() + 60.0;

	if (ev == MiniEvent_LowGrav)
	{
		if (g_cvGravity != null)
			g_cvGravity.IntValue = 300;
		PrintToChatAll("%s \x0700D4FF[MINI-EVENT]\x01 \x03Moon Gravity\x01 active for 60 seconds!", CORE_TAG);
	}
	else if (ev == MiniEvent_HotPotato)
	{
		PrintToChatAll("%s \x07FF5555[MINI-EVENT]\x01 \x03Hot Potato\x01 active for 60s! Hit another player to pass the bomb!", CORE_TAG);
		PickRandomHotPotatoHolder();
	}
	else if (ev == MiniEvent_ClassSwap)
	{
		g_fNextClassSwapAt = GetGameTime() + 12.0;
		PrintToChatAll("%s \x07AA44FF[MINI-EVENT]\x01 \x03Class-Swap Roulette\x01 active for 60s! Classes shuffle every 12s!", CORE_TAG);
		ShuffleAllPlayerClasses();
	}

	delete g_hEventTimer;
	g_hEventTimer = CreateTimer(1.0, Timer_MiniEventTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void StopMiniEvent(bool announce)
{
	delete g_hEventTimer;

	if (g_eActiveEvent == MiniEvent_LowGrav && g_cvGravity != null)
	{
		g_cvGravity.IntValue = 800;
	}

	if (g_iHotPotatoUserId != 0)
	{
		int holder = GetClientOfUserId(g_iHotPotatoUserId);
		if (holder > 0 && IsClientInGame(holder))
			SetEntProp(holder, Prop_Send, "m_bGlowEnabled", 0);
		g_iHotPotatoUserId = 0;
	}

	bool wasActive = (g_eActiveEvent != MiniEvent_None);
	g_eActiveEvent = MiniEvent_None;
	g_fEventEndsAt = 0.0;

	if (announce && wasActive)
		PrintToChatAll("%s Mini-event ended! Everything is back to normal.", CORE_TAG);
}

public Action Timer_MiniEventTick(Handle timer)
{
	if (g_eActiveEvent == MiniEvent_None)
	{
		g_hEventTimer = null;
		return Plugin_Stop;
	}

	float now = GetGameTime();
	if (now >= g_fEventEndsAt)
	{
		StopMiniEvent(true);
		return Plugin_Stop;
	}

	if (g_eActiveEvent == MiniEvent_HotPotato)
	{
		int holder = GetClientOfUserId(g_iHotPotatoUserId);
		if (holder <= 0 || !IsClientInGame(holder) || !IsPlayerAlive(holder))
		{
			PickRandomHotPotatoHolder();
		}
		else
		{
			float rem = g_fHotPotatoExplodeAt - now;
			if (rem <= 0.0)
			{
				PrintToChatAll("%s \x07FF3333BOOM!\x01 \x03%N\x01 exploded with the Hot Potato!", CORE_TAG, holder);
				SetEntProp(holder, Prop_Send, "m_bGlowEnabled", 0);
				ForcePlayerSuicide(holder);
				g_iHotPotatoUserId = 0;
				PickRandomHotPotatoHolder();
			}
			else
			{
				PrintCenterText(holder, "HOT POTATO! Hit someone in %.0fs or EXPLODE!", rem);
			}
		}
	}
	else if (g_eActiveEvent == MiniEvent_ClassSwap && now >= g_fNextClassSwapAt)
	{
		g_fNextClassSwapAt = now + 12.0;
		ShuffleAllPlayerClasses();
	}

	return Plugin_Continue;
}

void PickRandomHotPotatoHolder()
{
	int pool[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && !IsFakeClient(i))
			pool[count++] = i;
	}
	if (count == 0)
		return;

	SetHotPotatoHolder(pool[GetRandomInt(0, count - 1)], 0);
}

void SetHotPotatoHolder(int newHolder, int oldHolder)
{
	if (oldHolder > 0 && IsClientInGame(oldHolder))
		SetEntProp(oldHolder, Prop_Send, "m_bGlowEnabled", 0);

	g_iHotPotatoUserId = GetClientUserId(newHolder);
	g_fHotPotatoExplodeAt = GetGameTime() + 10.0;
	SetEntProp(newHolder, Prop_Send, "m_bGlowEnabled", 1);

	if (oldHolder > 0 && IsClientInGame(oldHolder))
		PrintToChatAll("%s \x03%N\x01 passed the Hot Potato to \x03%N\x01!", CORE_TAG, oldHolder, newHolder);
	else
		PrintToChatAll("%s \x03%N\x01 now has the \x07FF5555Hot Potato\x01 (10s fuse)!", CORE_TAG, newHolder);
}

void ShuffleAllPlayerClasses()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
			continue;

		int team = GetClientTeam(i);
		if (team != 2 && team != 3)
			continue;

		TFClassType rnd = view_as<TFClassType>(GetRandomInt(1, 9));
		TF2_SetPlayerClass(i, rnd, false, true);
		if (IsPlayerAlive(i))
			TF2_RegeneratePlayer(i);
	}
	PrintToChatAll("%s \x07AA44FFClass-Swap!\x01 Everyone's class has been shuffled!", CORE_TAG);
}

bool CanRunSelfFunCommand(int client, bool allowCosmeticInRestricted = false, bool requireAlive = true)
{
	if (!IsValidHumanOrBot(client))
		return false;

	if (requireAlive && !IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use that command.", CORE_TAG);
		return false;
	}

	if (!allowCosmeticInRestricted && IsRestrictedFunMode())
	{
		PrintToChat(client, "%s That command is disabled during \x03%s\x01.", CORE_TAG, g_sActiveMode);
		return false;
	}

	return true;
}

public Action Timer_FunEffectsTick(Handle timer)
{
	static int s_tick = 0;
	s_tick++;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsValidHumanOrBot(i) || !IsPlayerAlive(i))
			continue;

		if (g_bRainbowMode[i])
		{
			static const int colors[][3] =
			{
				{255, 60, 60},
				{255, 165, 0},
				{255, 255, 60},
				{60, 255, 60},
				{60, 255, 255},
				{80, 120, 255},
				{220, 80, 255}
			};
			int idx = g_iRainbowStep[i] % sizeof(colors);
			SetEntityRenderMode(i, RENDER_TRANSCOLOR);
			SetEntityRenderColor(i, colors[idx][0], colors[idx][1], colors[idx][2], 255);
			g_iRainbowStep[i]++;
		}

		if (g_bRegenMode[i] && (s_tick % 2 == 0))
		{
			int maxHp = GetEntProp(i, Prop_Data, "m_iMaxHealth");
			int hp = GetClientHealth(i);
			if (hp < maxHp)
			{
				int nextHp = hp + 5;
				if (nextHp > maxHp)
					nextHp = maxHp;
				SetEntityHealth(i, nextHp);
			}
		}
	}

	return Plugin_Continue;
}

public Action Command_Friendly(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float now = GetGameTime();
	if (now - g_fLastFriendlyToggle[client] < 5.0)
	{
		PrintToChat(client, "%s Please wait %.1fs before toggling Friendly Mode again.", CORE_TAG, 5.0 - (now - g_fLastFriendlyToggle[client]));
		return Plugin_Handled;
	}

	g_fLastFriendlyToggle[client] = now;
	g_bFriendlyMode[client] = !g_bFriendlyMode[client];

	if (g_bFriendlyMode[client])
	{
		SetEntityRenderMode(client, RENDER_TRANSCOLOR);
		SetEntityRenderColor(client, 150, 255, 150, 255);
	}
	else if (!g_bRainbowMode[client])
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}
	SyncClientTakeDamage(client);

	PrintToChat(client, "%s Friendly Mode \x03%s\x01 (you cannot deal or take damage).", CORE_TAG, g_bFriendlyMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Robot(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRobotMode[client] = !g_bRobotMode[client];
	if (g_bRobotMode[client])
	{
		char model[PLATFORM_MAX_PATH];
		switch (TF2_GetPlayerClass(client))
		{
			case TFClass_Scout:    strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
			case TFClass_Soldier:  strcopy(model, sizeof(model), "models/bots/soldier/bot_soldier.mdl");
			case TFClass_Pyro:     strcopy(model, sizeof(model), "models/bots/pyro/bot_pyro.mdl");
			case TFClass_DemoMan:  strcopy(model, sizeof(model), "models/bots/demo/bot_demo.mdl");
			case TFClass_Heavy:    strcopy(model, sizeof(model), "models/bots/heavy/bot_heavy.mdl");
			case TFClass_Engineer: strcopy(model, sizeof(model), "models/bots/engineer/bot_engineer.mdl");
			case TFClass_Medic:    strcopy(model, sizeof(model), "models/bots/medic/bot_medic.mdl");
			case TFClass_Sniper:   strcopy(model, sizeof(model), "models/bots/sniper/bot_sniper.mdl");
			case TFClass_Spy:      strcopy(model, sizeof(model), "models/bots/spy/bot_spy.mdl");
			default:               strcopy(model, sizeof(model), "models/bots/scout/bot_scout.mdl");
		}
		PrecacheModel(model, true);
		SetVariantString(model);
		AcceptEntityInput(client, "SetCustomModel");
		SetEntProp(client, Prop_Send, "m_bUseClassAnimations", 1);
	}
	else
	{
		SetVariantString("");
		AcceptEntityInput(client, "SetCustomModel");
	}

	PrintToChat(client, "%s Robot mode \x03%s\x01.", CORE_TAG, g_bRobotMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Ghost(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bGhostMode[client] = !g_bGhostMode[client];
	if (g_bGhostMode[client])
		TF2_AddCondition(client, TFCond_HalloweenGhostMode, TFCondDuration_Infinite);
	else
		TF2_RemoveCondition(client, TFCond_HalloweenGhostMode);

	PrintToChat(client, "%s Spooky Ghost mode \x03%s\x01.", CORE_TAG, g_bGhostMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Rainbow(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	g_bRainbowMode[client] = !g_bRainbowMode[client];
	if (g_bRainbowMode[client])
	{
		g_bCustomColor[client] = false;
	}
	else
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}

	PrintToChat(client, "%s Rainbow glow \x03%s\x01.", CORE_TAG, g_bRainbowMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Regen(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	g_bRegenMode[client] = !g_bRegenMode[client];
	PrintToChat(client, "%s Passive HP regen \x03%s\x01.", CORE_TAG, g_bRegenMode[client] ? "ENABLED" : "DISABLED");
	return Plugin_Handled;
}

public Action Command_Civilian(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s You are now a \x03Civilian\x01 (A-pose).", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StripMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_RemoveAllWeapons(client);
	PrintToChat(client, "%s Stripped all weapons.", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_FireMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	TF2_IgnitePlayer(client, client, 5.0);
	PrintToChat(client, "%s You set yourself on fire!", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_StunMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_SMALLBONK, 0);
	PrintToChat(client, "%s Stunned yourself for \x03%.1fs\x01.", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_ScareMe(int client, int args)
{
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	float dur = 3.0;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		dur = StringToFloat(arg);
		if (dur < 1.0) dur = 1.0;
		if (dur > 8.0) dur = 8.0;
	}

	TF2_StunPlayer(client, dur, 0.0, TF_STUNFLAGS_GHOSTSCARE, 0);
	PrintToChat(client, "%s Spooked yourself for \x03%.1fs\x01!", CORE_TAG, dur);
	return Plugin_Handled;
}

public Action Command_Yeet(int client, int args)
{
	if (args >= 1)
	{
		char t[MAX_TARGET_LENGTH];
		GetCmdArg(1, t, sizeof(t));
		ApplyAdminFunToPattern(client, t, "yeet");
		return Plugin_Handled;
	}

	if (!IsValidHumanOrBot(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	float ang[3], fwd[3], vel[3];
	GetClientEyeAngles(client, ang);
	GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
	fwd[2] = 0.0;
	if (GetVectorLength(fwd) < 0.01) { fwd[0] = 1.0; fwd[1] = 0.0; }
	NormalizeVector(fwd, fwd);
	vel[0] = fwd[0] * 2400.0;
	vel[1] = fwd[1] * 2400.0;
	vel[2] = 1150.0;
	TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, vel);
	PrintToChat(client, "%s \x07FFAA00MEGA YEET!\x01", CORE_TAG);
	return Plugin_Handled;
}

public Action Command_RespawnMe(int client, int args)
{
	bool isSurf = (StrEqual(g_sActiveMode, "surf", false) || StrContains(g_sCurrentMap, "surf_", false) == 0);
	if (!CanRunSelfFunCommand(client, isSurf, false))
		return Plugin_Handled;

	if (GetClientTeam(client) < 2)
	{
		PrintToChat(client, "%s Join RED or BLU first to respawn.", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now - g_fLastRespawnMe[client] < 2.0)
	{
		PrintToChat(client, "%s Respawn cooldown: %.1fs.", CORE_TAG, 2.0 - (now - g_fLastRespawnMe[client]));
		return Plugin_Handled;
	}

	g_fLastRespawnMe[client] = now;
	TF2_RespawnPlayer(client);
	return Plugin_Handled;
}

TFClassType ParseTFClassArg(const char[] arg, char[] prettyName, int maxlen, bool &isRandom)
{
	isRandom = false;
	if (StrContains(arg, "rand", false) == 0)
	{
		isRandom = true;
		strcopy(prettyName, maxlen, "Random");
		return TFClass_Unknown;
	}
	if (StrContains(arg, "scout", false) == 0) { strcopy(prettyName, maxlen, "Scout"); return TFClass_Scout; }
	if (StrContains(arg, "sol", false) == 0)   { strcopy(prettyName, maxlen, "Soldier"); return TFClass_Soldier; }
	if (StrContains(arg, "pyro", false) == 0)  { strcopy(prettyName, maxlen, "Pyro"); return TFClass_Pyro; }
	if (StrContains(arg, "demo", false) == 0)  { strcopy(prettyName, maxlen, "Demoman"); return TFClass_DemoMan; }
	if (StrContains(arg, "heav", false) == 0)  { strcopy(prettyName, maxlen, "Heavy"); return TFClass_Heavy; }
	if (StrContains(arg, "eng", false) == 0)   { strcopy(prettyName, maxlen, "Engineer"); return TFClass_Engineer; }
	if (StrContains(arg, "med", false) == 0)   { strcopy(prettyName, maxlen, "Medic"); return TFClass_Medic; }
	if (StrContains(arg, "snip", false) == 0)  { strcopy(prettyName, maxlen, "Sniper"); return TFClass_Sniper; }
	if (StrContains(arg, "spy", false) == 0)   { strcopy(prettyName, maxlen, "Spy"); return TFClass_Spy; }
	return TFClass_Unknown;
}

public Action Command_Class(int client, int args)
{
	if (args < 1)
	{
		if (client == 0 || CheckCommandAccess(client, "sm_class_target", ADMFLAG_GENERIC))
			ReplyToCommand(client, "%s Usage: !class [target] <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>", CORE_TAG);
		else
			PrintToChat(client, "%s Usage: \x03!class <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>\x01", CORE_TAG);
		return Plugin_Handled;
	}

	// Targeted mode: !class <target> <class> (Admins / Console)
	if (args >= 2)
	{
		if (client > 0 && !CheckCommandAccess(client, "sm_class_target", ADMFLAG_GENERIC))
		{
			PrintToChat(client, "%s Only admins can change other players' classes.", CORE_TAG);
			return Plugin_Handled;
		}

		char targetArg[64], classArg[32], prettyName[16];
		GetCmdArg(1, targetArg, sizeof(targetArg));
		GetCmdArg(2, classArg, sizeof(classArg));

		bool isRandom = false;
		TFClassType cls = ParseTFClassArg(classArg, prettyName, sizeof(prettyName), isRandom);
		if (cls == TFClass_Unknown && !isRandom)
		{
			ReplyToCommand(client, "%s Unknown class '%s'.", CORE_TAG, classArg);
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

		int changed = 0;
		for (int i = 0; i < targetCount; i++)
		{
			int target = targetList[i];
			if (!IsValidHumanOrBot(target) || GetClientTeam(target) < 2)
				continue;

			TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
			TF2_SetPlayerClass(target, applyCls, false, true);
			if (IsPlayerAlive(target))
				TF2_RegeneratePlayer(target);
			changed++;
		}

		if (changed == 0)
		{
			ReplyToCommand(client, "%s No eligible players on RED/BLU matched '%s'.", CORE_TAG, targetArg);
			return Plugin_Handled;
		}

		if (tnIsMl)
			ReplyToCommand(client, "%s Switched %t (%d) to %s.", CORE_TAG, targetName, changed, prettyName);
		else
			ReplyToCommand(client, "%s Switched %s (%d) to %s.", CORE_TAG, targetName, changed, prettyName);
		return Plugin_Handled;
	}

	// Self mode: !class <class>
	if (!CanRunSelfFunCommand(client, false, true))
		return Plugin_Handled;

	char arg[32], prettyName[16];
	GetCmdArg(1, arg, sizeof(arg));
	bool isRandom = false;
	TFClassType cls = ParseTFClassArg(arg, prettyName, sizeof(prettyName), isRandom);

	if (cls == TFClass_Unknown && !isRandom)
	{
		PrintToChat(client, "%s Unknown class '%s'.", CORE_TAG, arg);
		return Plugin_Handled;
	}

	TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
	TF2_SetPlayerClass(client, applyCls, false, true);
	TF2_RegeneratePlayer(client);
	PrintToChat(client, "%s Switched class to \x03%s\x01.", CORE_TAG, prettyName);
	return Plugin_Handled;
}

public int Native_GetActiveMode(Handle plugin, int numParams)
{
	int maxlen = GetNativeCell(2);
	SetNativeString(1, g_sActiveMode, maxlen);
	return 1;
}

public int Native_IsGrappleAllowed(Handle plugin, int numParams)
{
	return (!g_bGrappleHardBlocked && g_bGrappleAllowedByRule) ? 1 : 0;
}

public int Native_IsGrappleEnabled(Handle plugin, int numParams)
{
	return g_bGrappleEnabled ? 1 : 0;
}

public int Native_IsLowPopActive(Handle plugin, int numParams)
{
	return g_bLowPopFreedomActive ? 1 : 0;
}

// =========================================================================
// Player Private Whispers (!whisper / !w / !pm / !re / !pmtoggle)
// =========================================================================

#define WHISPER_TAG "\x07CC88FF[Whisper]\x01"
int g_iLastWhisperFrom[MAXPLAYERS + 1];
bool g_bWhispersBlocked[MAXPLAYERS + 1];
float g_fLastWhisperTime[MAXPLAYERS + 1];

void SendPrivateWhisper(int sender, int target, const char[] msg)
{
	if (sender <= 0 || sender > MaxClients || !IsClientInGame(sender))
		return;

	#if defined _basecomm_included
	if (LibraryExists("basecomm") && BaseComm_IsClientGagged(sender))
	{
		PrintToChat(sender, "%s You are gagged and cannot send whispers.", WHISPER_TAG);
		return;
	}
	#endif

	if (target <= 0 || target > MaxClients || !IsClientInGame(target) || IsFakeClient(target))
	{
		PrintToChat(sender, "%s Target player is no longer online.", WHISPER_TAG);
		return;
	}

	if (target == sender)
	{
		PrintToChat(sender, "%s You can't whisper to yourself!", WHISPER_TAG);
		return;
	}

	bool senderIsAdmin = CheckCommandAccess(sender, "sm_admin", ADMFLAG_GENERIC, true);
	if (g_bWhispersBlocked[target] && !senderIsAdmin)
	{
		PrintToChat(sender, "%s \x03%N\x01 has private whispers disabled.", WHISPER_TAG, target);
		return;
	}

	float now = GetGameTime();
	if (!senderIsAdmin && now < g_fLastWhisperTime[sender] + 1.0)
	{
		PrintToChat(sender, "%s Please wait a moment before sending another whisper.", WHISPER_TAG);
		return;
	}
	g_fLastWhisperTime[sender] = now;

	g_iLastWhisperFrom[target] = GetClientUserId(sender);
	g_iLastWhisperFrom[sender] = GetClientUserId(target);

	PrintToChat(sender, "\x07CC88FF[Whisper -> %N]\x01 %s", target, msg);
	PrintToChat(target, "\x07CC88FF[Whisper from %N]\x01 %s \x07AAAAAA(!re to reply)\x01", sender, msg);
	EmitSoundToClient(target, "buttons/blip1.wav", SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NONE, SND_NOFLAGS, 0.45, 115);
}

public Action Command_Whisper(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 2)
	{
		PrintToChat(client, "%s Usage: \x03!whisper <player> <message>\x01 (or \x03!w\x01, \x03!re\x01 to reply)", WHISPER_TAG);
		return Plugin_Handled;
	}

	char targetArg[64], fullArgs[256];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArgString(fullArgs, sizeof(fullArgs));

	// Strip first argument (target) from fullArgs to preserve spaces cleanly
	int pos = 0;
	while (fullArgs[pos] == ' ') pos++;
	if (fullArgs[pos] == '"')
	{
		pos++;
		while (fullArgs[pos] != '\0' && fullArgs[pos] != '"') pos++;
		if (fullArgs[pos] == '"') pos++;
	}
	else
	{
		while (fullArgs[pos] != '\0' && fullArgs[pos] != ' ') pos++;
	}
	while (fullArgs[pos] == ' ') pos++;

	if (fullArgs[pos] == '\0')
	{
		PrintToChat(client, "%s Usage: \x03!whisper <player> <message>\x01", WHISPER_TAG);
		return Plugin_Handled;
	}

	int target = FindTarget(client, targetArg, true, false);
	if (target == -1)
		return Plugin_Handled;

	SendPrivateWhisper(client, target, fullArgs[pos]);
	return Plugin_Handled;
}

public Action Command_WhisperReply(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (args < 1)
	{
		PrintToChat(client, "%s Usage: \x03!re <message>\x01 (or \x03!reply <message>\x01)", WHISPER_TAG);
		return Plugin_Handled;
	}

	int target = GetClientOfUserId(g_iLastWhisperFrom[client]);
	if (target <= 0 || !IsClientInGame(target))
	{
		PrintToChat(client, "%s You have no recent whisper to reply to.", WHISPER_TAG);
		return Plugin_Handled;
	}

	char msg[256];
	GetCmdArgString(msg, sizeof(msg));
	TrimString(msg);
	if (msg[0] == '\0')
		return Plugin_Handled;

	SendPrivateWhisper(client, target, msg);
	return Plugin_Handled;
}

public Action Command_WhisperToggle(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bWhispersBlocked[client] = !g_bWhispersBlocked[client];
	PrintToChat(client, "%s Incoming private whispers are now \x03%s\x01.", WHISPER_TAG, g_bWhispersBlocked[client] ? "DISABLED" : "ENABLED");
	return Plugin_Handled;
}

// =========================================================================
// Custom Vote (!customvote / !cvote) & Low Gravity Vote (!votelowgrav)
// =========================================================================

char g_sCustomVoteQuestion[128];
char g_sCustomVoteOptions[5][64];
int g_iCustomVoteOptionCount = 0;

float g_fNextLowGravVoteTime = 0.0;
bool g_bLowGravVoteTargetLow = true;

public Action Command_CustomVote(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !customvote <question> [| Option 1 | Option 2 ... | Option 5]");
		return Plugin_Handled;
	}

	if (IsVoteInProgress())
	{
		ReplyToCommand(client, "[The Forge] A vote is already in progress.");
		return Plugin_Handled;
	}

	char raw[384];
	GetCmdArgString(raw, sizeof(raw));
	TrimString(raw);

	char parts[6][128];
	int count = ExplodeString(raw, "|", parts, sizeof(parts), sizeof(parts[]));
	for (int i = 0; i < count; i++)
		TrimString(parts[i]);

	if (parts[0][0] == '\0')
	{
		ReplyToCommand(client, "[The Forge] Please provide a vote question.");
		return Plugin_Handled;
	}

	strcopy(g_sCustomVoteQuestion, sizeof(g_sCustomVoteQuestion), parts[0]);
	g_iCustomVoteOptionCount = 0;

	if (count >= 3)
	{
		for (int i = 1; i < count && g_iCustomVoteOptionCount < 5; i++)
		{
			if (parts[i][0] != '\0')
			{
				strcopy(g_sCustomVoteOptions[g_iCustomVoteOptionCount], sizeof(g_sCustomVoteOptions[]), parts[i]);
				g_iCustomVoteOptionCount++;
			}
		}
	}

	if (g_iCustomVoteOptionCount < 2)
	{
		strcopy(g_sCustomVoteOptions[0], sizeof(g_sCustomVoteOptions[]), "Yes");
		strcopy(g_sCustomVoteOptions[1], sizeof(g_sCustomVoteOptions[]), "No");
		g_iCustomVoteOptionCount = 2;
	}

	Menu vote = new Menu(MenuHandler_CustomVote);
	vote.SetTitle("%s", g_sCustomVoteQuestion);
	char idxStr[4];
	for (int i = 0; i < g_iCustomVoteOptionCount; i++)
	{
		IntToString(i, idxStr, sizeof(idxStr));
		vote.AddItem(idxStr, g_sCustomVoteOptions[i]);
	}
	vote.ExitButton = false;
	vote.DisplayVoteToAll(20);

	ShowActivity2(client, "[The Forge] ", "started a custom vote: \"%s\"", g_sCustomVoteQuestion);
	return Plugin_Handled;
}

public int MenuHandler_CustomVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_VoteCancel)
	{
		PrintToChatAll("%s Custom vote cancelled (no votes received).", CORE_TAG);
	}
	else if (action == MenuAction_VoteEnd)
	{
		char info[8];
		int votes = 0, total = 0;
		menu.GetItem(param1, info, sizeof(info));
		GetMenuVoteInfo(param2, votes, total);
		int winIdx = StringToInt(info);
		if (winIdx >= 0 && winIdx < g_iCustomVoteOptionCount)
		{
			int pct = (total > 0) ? RoundToNearest((float(votes) / float(total)) * 100.0) : 0;
			PrintToChatAll("%s Vote \"\x03%s\x01\" finished! Winner: \x07FFD700%s\x01 (%d%%, %d/%d votes).",
				CORE_TAG, g_sCustomVoteQuestion, g_sCustomVoteOptions[winIdx], pct, votes, total);
		}
	}
	return 0;
}

public Action Command_VoteLowGrav(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (IsRestrictedFunMode())
	{
		PrintToChat(client, "%s Gravity votes are disabled in this gamemode.", CORE_TAG);
		return Plugin_Handled;
	}

	if (IsVoteInProgress())
	{
		PrintToChat(client, "%s A vote is already in progress.", CORE_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextLowGravVoteTime && !CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
	{
		PrintToChat(client, "%s Gravity vote cooldown: %.0fs remaining.", CORE_TAG, g_fNextLowGravVoteTime - now);
		return Plugin_Handled;
	}

	if (g_cvGravity == null)
		g_cvGravity = FindConVar("sv_gravity");
	if (g_cvGravity == null)
		return Plugin_Handled;

	g_bLowGravVoteTargetLow = (g_cvGravity.IntValue > 400);
	g_fNextLowGravVoteTime = now + 60.0;

	Menu vote = new Menu(MenuHandler_LowGravVote);
	vote.SetTitle("%s Low Gravity (%s)?", g_bLowGravVoteTargetLow ? "Enable" : "Disable", g_bLowGravVoteTargetLow ? "250" : "800");
	vote.AddItem("yes", "Yes");
	vote.AddItem("no", "No");
	vote.ExitButton = false;
	vote.DisplayVoteToAll(15);

	PrintToChatAll("%s \x03%N\x01 started a vote to %s Low Gravity!", CORE_TAG, client, g_bLowGravVoteTargetLow ? "enable" : "disable");
	return Plugin_Handled;
}

public int MenuHandler_LowGravVote(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	else if (action == MenuAction_VoteEnd)
	{
		char info[8];
		int votes = 0, total = 0;
		menu.GetItem(param1, info, sizeof(info));
		GetMenuVoteInfo(param2, votes, total);

		float ratio = (total > 0) ? (float(votes) / float(total)) : 0.0;
		if (StrEqual(info, "yes") && ratio >= 0.60 && g_cvGravity != null)
		{
			int newGrav = g_bLowGravVoteTargetLow ? 250 : 800;
			g_cvGravity.SetInt(newGrav);
			PrintToChatAll("%s Gravity vote passed! Gravity set to \x03%d\x01.", CORE_TAG, newGrav);
		}
		else
		{
			PrintToChatAll("%s Gravity vote failed (need 60%% Yes).", CORE_TAG);
		}
	}
	return 0;
}

// =========================================================================
// Admin Vanish / Stealth Invisibility (!vanish / !invis)
// Hidden from all players, weapons, wearables, footsteps, Sandbox & Hover HUD
// =========================================================================

public Action Hook_VanishSetTransmit(int entity, int client)
{
	if (entity > 0 && entity <= MaxClients && g_bVanished[entity] && client != entity)
		return Plugin_Handled;
	return Plugin_Continue;
}

public Action Hook_VanishChildSetTransmit(int entity, int client)
{
	if (!IsValidEntity(entity))
		return Plugin_Continue;

	int owner = -1;
	if (HasEntProp(entity, Prop_Send, "m_hOwnerEntity"))
		owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");

	if (owner > 0 && owner <= MaxClients && g_bVanished[owner] && client != owner)
		return Plugin_Handled;

	return Plugin_Continue;
}

void ApplyVanishChildHooks(int client)
{
	if (!IsClientInGame(client))
		return;

	for (int s = 0; s <= 5; s++)
	{
		int wep = GetPlayerWeaponSlot(client, s);
		if (wep > MaxClients && IsValidEntity(wep))
		{
			SDKUnhook(wep, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
			if (g_bVanished[client])
				SDKHook(wep, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
		}
	}

	int maxEnts = GetMaxEntities();
	char cls[32];
	for (int ent = MaxClients + 1; ent < maxEnts; ent++)
	{
		if (!IsValidEntity(ent))
			continue;
		GetEntityClassname(ent, cls, sizeof(cls));
		if (strncmp(cls, "tf_wearable", 11, false) != 0 && !StrEqual(cls, "tf_powerup_bottle", false))
			continue;
		if (HasEntProp(ent, Prop_Send, "m_hOwnerEntity") && GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity") == client)
		{
			SDKUnhook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
			if (g_bVanished[client])
				SDKHook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
		}
	}
}

void RecalcAnyVanished()
{
	g_bAnyVanished = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bVanished[i] && IsClientInGame(i))
		{
			g_bAnyVanished = true;
			return;
		}
	}
}

public void Frame_CheckVanishChild(int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent == INVALID_ENT_REFERENCE || ent <= MaxClients || !IsValidEntity(ent))
		return;
	if (!HasEntProp(ent, Prop_Send, "m_hOwnerEntity"))
		return;
	int owner = GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity");
	if (owner > 0 && owner <= MaxClients && g_bVanished[owner])
	{
		SDKUnhook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
		SDKHook(ent, SDKHook_SetTransmit, Hook_VanishChildSetTransmit);
	}
}

void SetClientVanish(int client, bool enable)
{
	bool changed = (g_bVanished[client] != enable);
	g_bVanished[client] = enable;
	RecalcAnyVanished();

	if (IsClientInGame(client))
	{
		SDKUnhook(client, SDKHook_SetTransmit, Hook_VanishSetTransmit);
		if (enable)
			SDKHook(client, SDKHook_SetTransmit, Hook_VanishSetTransmit);

		ApplyVanishChildHooks(client);
	}

	if (changed && g_fwdOnClientVanishChanged != null)
	{
		Call_StartForward(g_fwdOnClientVanishChanged);
		Call_PushCell(client);
		Call_PushCell(enable);
		Call_Finish();
	}
}

public void Frame_ReapplyVanish(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && g_bVanished[client])
		SetClientVanish(client, true);
}

public Action Command_AdminVanish(int client, int args)
{
	if (args < 1)
	{
		if (!IsValidHumanOrBot(client))
			return Plugin_Handled;
		bool next = !g_bVanished[client];
		SetClientVanish(client, next);
		PrintToChat(client, "%s Stealth Vanish \x03%s\x01%s", CORE_TAG,
			next ? "ENABLED" : "DISABLED",
			next ? " (completely hidden from players, footsteps, Sandbox & sightline HUD)." : ".");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		bool next = !g_bVanished[t];
		SetClientVanish(t, next);
		PrintToChat(t, "%s Stealth Vanish \x03%s\x01.", CORE_TAG, next ? "ENABLED" : "DISABLED");
	}

	if (tnIsMl)
		ReplyToCommand(client, "[The Forge] Toggled Stealth Vanish on %t.", targetName);
	else
		ReplyToCommand(client, "[The Forge] Toggled Stealth Vanish on %s.", targetName);
	return Plugin_Handled;
}

// =========================================================================
// Player Color Hue (!color / !colour & Admin !forcecolor)
// =========================================================================

bool ParseColorPreset(const char[] name, int rgb[3], char[] prettyName, int maxlen)
{
	if (StrEqual(name, "red", false))         { rgb[0] = 255; rgb[1] = 65;  rgb[2] = 65;  strcopy(prettyName, maxlen, "Red"); return true; }
	if (StrEqual(name, "blue", false) || StrEqual(name, "blu", false)) { rgb[0] = 70; rgb[1] = 135; rgb[2] = 255; strcopy(prettyName, maxlen, "Blue"); return true; }
	if (StrEqual(name, "green", false))       { rgb[0] = 65;  rgb[1] = 235; rgb[2] = 85;  strcopy(prettyName, maxlen, "Green"); return true; }
	if (StrEqual(name, "lime", false))        { rgb[0] = 165; rgb[1] = 255; rgb[2] = 60;  strcopy(prettyName, maxlen, "Lime"); return true; }
	if (StrEqual(name, "cyan", false) || StrEqual(name, "aqua", false)) { rgb[0] = 55; rgb[1] = 240; rgb[2] = 255; strcopy(prettyName, maxlen, "Cyan"); return true; }
	if (StrEqual(name, "teal", false))        { rgb[0] = 40;  rgb[1] = 190; rgb[2] = 175; strcopy(prettyName, maxlen, "Teal"); return true; }
	if (StrEqual(name, "purple", false) || StrEqual(name, "violet", false)) { rgb[0] = 185; rgb[1] = 80; rgb[2] = 255; strcopy(prettyName, maxlen, "Purple"); return true; }
	if (StrEqual(name, "pink", false) || StrEqual(name, "magenta", false)) { rgb[0] = 255; rgb[1] = 105; rgb[2] = 210; strcopy(prettyName, maxlen, "Pink"); return true; }
	if (StrEqual(name, "gold", false) || StrEqual(name, "yellow", false)) { rgb[0] = 255; rgb[1] = 220; rgb[2] = 55; strcopy(prettyName, maxlen, "Gold"); return true; }
	if (StrEqual(name, "orange", false))      { rgb[0] = 255; rgb[1] = 140; rgb[2] = 40;  strcopy(prettyName, maxlen, "Orange"); return true; }
	if (StrEqual(name, "black", false) || StrEqual(name, "dark", false)) { rgb[0] = 45; rgb[1] = 45; rgb[2] = 50; strcopy(prettyName, maxlen, "Dark"); return true; }
	if (StrEqual(name, "white", false))       { rgb[0] = 255; rgb[1] = 255; rgb[2] = 255; strcopy(prettyName, maxlen, "Normal"); return true; }
	return false;
}

void ApplyPlayerColorTint(int client, bool enable, int r = 255, int g = 255, int b = 255)
{
	if (enable)
	{
		g_bRainbowMode[client] = false;
		g_bCustomColor[client] = true;
		g_iCustomColor[client][0] = r;
		g_iCustomColor[client][1] = g;
		g_iCustomColor[client][2] = b;
		if (IsClientInGame(client))
		{
			SetEntityRenderMode(client, RENDER_TRANSCOLOR);
			SetEntityRenderColor(client, r, g, b, 255);
		}
	}
	else
	{
		g_bCustomColor[client] = false;
		if (IsClientInGame(client) && !g_bRainbowMode[client])
		{
			if (g_bFriendlyMode[client])
			{
				SetEntityRenderMode(client, RENDER_TRANSCOLOR);
				SetEntityRenderColor(client, 150, 255, 150, 255);
			}
			else
			{
				SetEntityRenderMode(client, RENDER_NORMAL);
				SetEntityRenderColor(client, 255, 255, 255, 255);
			}
		}
	}
}

void DisplayColorMenu(int client)
{
	Menu menu = new Menu(MenuHandler_Color);
	menu.SetTitle("Player Color Tint (!color)\n ");
	menu.AddItem("reset",  "Reset to Normal");
	menu.AddItem("red",    "Red");
	menu.AddItem("blue",   "Blue");
	menu.AddItem("green",  "Green");
	menu.AddItem("lime",   "Lime");
	menu.AddItem("cyan",   "Cyan");
	menu.AddItem("teal",   "Teal");
	menu.AddItem("purple", "Purple");
	menu.AddItem("pink",   "Pink");
	menu.AddItem("gold",   "Gold / Yellow");
	menu.AddItem("orange", "Orange");
	menu.AddItem("black",  "Dark / Black");
	menu.Display(client, 30);
}

public int MenuHandler_Color(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		if (!IsClientInGame(param1))
			return 0;

		char info[24];
		menu.GetItem(param2, info, sizeof(info));
		if (StrEqual(info, "reset"))
		{
			ApplyPlayerColorTint(param1, false);
			PrintToChat(param1, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		}
		else
		{
			int rgb[3];
			char pretty[24];
			if (ParseColorPreset(info, rgb, pretty, sizeof(pretty)))
			{
				ApplyPlayerColorTint(param1, true, rgb[0], rgb[1], rgb[2]);
				PrintToChat(param1, "%s Player color set to \x03%s\x01.", CORE_TAG, pretty);
			}
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Command_Color(int client, int args)
{
	if (!CanRunSelfFunCommand(client, true, true))
		return Plugin_Handled;

	if (args < 1)
	{
		DisplayColorMenu(client);
		return Plugin_Handled;
	}

	char arg1[32];
	GetCmdArg(1, arg1, sizeof(arg1));

	if (StrEqual(arg1, "reset", false) || StrEqual(arg1, "off", false) || StrEqual(arg1, "none", false) || StrEqual(arg1, "normal", false))
	{
		ApplyPlayerColorTint(client, false);
		PrintToChat(client, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		return Plugin_Handled;
	}

	if (args >= 3)
	{
		char arg2[16], arg3[16];
		GetCmdArg(2, arg2, sizeof(arg2));
		GetCmdArg(3, arg3, sizeof(arg3));
		int r = ClampInt(StringToInt(arg1), 0, 255);
		int g = ClampInt(StringToInt(arg2), 0, 255);
		int b = ClampInt(StringToInt(arg3), 0, 255);
		ApplyPlayerColorTint(client, true, r, g, b);
		PrintToChat(client, "%s Player color set to RGB \x03(%d, %d, %d)\x01.", CORE_TAG, r, g, b);
		return Plugin_Handled;
	}

	int rgb[3];
	char pretty[24];
	if (ParseColorPreset(arg1, rgb, pretty, sizeof(pretty)))
	{
		if (StrEqual(arg1, "white", false))
		{
			ApplyPlayerColorTint(client, false);
			PrintToChat(client, "%s Player color reset to \x03Normal\x01.", CORE_TAG);
		}
		else
		{
			ApplyPlayerColorTint(client, true, rgb[0], rgb[1], rgb[2]);
			PrintToChat(client, "%s Player color set to \x03%s\x01.", CORE_TAG, pretty);
		}
		return Plugin_Handled;
	}

	PrintToChat(client, "%s Unknown color '\x03%s\x01'. Type \x03!color\x01 for the menu or use \x03!color <red|blue|green|cyan|purple|pink|gold|orange|lime|teal|dark|reset>\x01 or \x03!color <R> <G> <B>\x01.", CORE_TAG, arg1);
	return Plugin_Handled;
}

public Action Command_AdminForceColor(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forcecolor <target> <color|reset>");
		return Plugin_Handled;
	}

	char targetArg[64], colorArg[32];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, colorArg, sizeof(colorArg));

	bool isReset = (StrEqual(colorArg, "reset", false) || StrEqual(colorArg, "off", false) || StrEqual(colorArg, "normal", false));
	int rgb[3];
	char pretty[24];
	if (!isReset && !ParseColorPreset(colorArg, rgb, pretty, sizeof(pretty)))
	{
		ReplyToCommand(client, "[The Forge] Unknown color '%s'. Use red, blue, green, lime, cyan, teal, purple, pink, gold, orange, dark, or reset.", colorArg);
		return Plugin_Handled;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		if (isReset)
			ApplyPlayerColorTint(t, false);
		else
			ApplyPlayerColorTint(t, true, rgb[0], rgb[1], rgb[2]);
	}

	if (tnIsMl)
		ReplyToCommand(client, "[The Forge] Set color to %s on %t.", isReset ? "Normal" : pretty, targetName);
	else
		ReplyToCommand(client, "[The Forge] Set color to %s on %s.", isReset ? "Normal" : pretty, targetName);
	return Plugin_Handled;
}

int ClampInt(int val, int minVal, int maxVal)
{
	if (val < minVal) return minVal;
	if (val > maxVal) return maxVal;
	return val;
}

// =========================================================================
// Admin Team Switch, Swap, Force Respawn, Force Class, Reset, Spec, Announce
// =========================================================================

public Action Command_AdminTeam(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !team <target> <red|blu|spec|swap>");
		return Plugin_Handled;
	}

	char targetArg[64], teamArg[16];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, teamArg, sizeof(teamArg));

	int desiredTeam = -1; // -2 = swap
	char teamLabel[16];
	if (StrEqual(teamArg, "red", false) || StrEqual(teamArg, "2"))
	{
		desiredTeam = 2;
		strcopy(teamLabel, sizeof(teamLabel), "RED");
	}
	else if (StrEqual(teamArg, "blu", false) || StrEqual(teamArg, "blue", false) || StrEqual(teamArg, "3"))
	{
		desiredTeam = 3;
		strcopy(teamLabel, sizeof(teamLabel), "BLU");
	}
	else if (StrEqual(teamArg, "spec", false) || StrEqual(teamArg, "spectator", false) || StrEqual(teamArg, "1"))
	{
		desiredTeam = 1;
		strcopy(teamLabel, sizeof(teamLabel), "Spectator");
	}
	else if (StrEqual(teamArg, "swap", false))
	{
		desiredTeam = -2;
		strcopy(teamLabel, sizeof(teamLabel), "opposite team");
	}
	else
	{
		ReplyToCommand(client, "[The Forge] Invalid team '%s'. Use red, blu, spec, or swap.", teamArg);
		return Plugin_Handled;
	}

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;

		int curTeam = GetClientTeam(t);
		int newTeam = desiredTeam;
		if (desiredTeam == -2)
		{
			if (curTeam == 2) newTeam = 3;
			else if (curTeam == 3) newTeam = 2;
			else continue;
		}

		if (curTeam == newTeam)
			continue;

		ChangeClientTeam(t, newTeam);
		if (newTeam == 2 || newTeam == 3)
		{
			if (TF2_GetPlayerClass(t) == TFClass_Unknown)
				TF2_SetPlayerClass(t, TFClass_Scout, false, true);
			TF2_RespawnPlayer(t);
		}
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "moved %t to %s.", targetName, teamLabel);
	else
		ShowActivity2(client, "[The Forge] ", "moved %s to %s.", targetName, teamLabel);
	return Plugin_Handled;
}

public Action Command_AdminSwap(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !swap <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		int curTeam = GetClientTeam(t);
		int newTeam = (curTeam == 2) ? 3 : ((curTeam == 3) ? 2 : 0);
		if (newTeam == 0)
			continue;
		ChangeClientTeam(t, newTeam);
		TF2_RespawnPlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "swapped %t's team.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "swapped %s's team.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminForceRespawn(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forcerespawn <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;
		int team = GetClientTeam(t);
		if (team == 2 || team == 3)
			TF2_RespawnPlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "respawned %t.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "respawned %s.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminForceClass(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[The Forge] Usage: !forceclass <target> <scout|soldier|pyro|demo|heavy|engie|medic|sniper|spy|random>");
		return Plugin_Handled;
	}

	char targetArg[64], classArg[32], prettyName[24];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, classArg, sizeof(classArg));

	bool isRandom = false;
	TFClassType cls = ParseTFClassArg(classArg, prettyName, sizeof(prettyName), isRandom);
	if (cls == TFClass_Unknown && !isRandom)
	{
		ReplyToCommand(client, "[The Forge] Unknown class '%s'.", classArg);
		return Plugin_Handled;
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
		TFClassType applyCls = isRandom ? view_as<TFClassType>(GetRandomInt(1, 9)) : cls;
		TF2_SetPlayerClass(t, applyCls, false, true);
		TF2_RegeneratePlayer(t);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "forced %t to %s.", targetName, isRandom ? "a random class" : prettyName);
	else
		ShowActivity2(client, "[The Forge] ", "forced %s to %s.", targetName, isRandom ? "a random class" : prettyName);
	return Plugin_Handled;
}

public Action Command_AdminResetPlayer(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !resetplayer <target>");
		return Plugin_Handled;
	}

	char targetArg[64];
	GetCmdArg(1, targetArg, sizeof(targetArg));

	char targetName[MAX_TARGET_LENGTH];
	int targets[MAXPLAYERS];
	bool tnIsMl = false;
	int count = ProcessTargetString(targetArg, client, targets, MAXPLAYERS, COMMAND_FILTER_CONNECTED, targetName, sizeof(targetName), tnIsMl);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return Plugin_Handled;
	}

	for (int i = 0; i < count; i++)
	{
		int t = targets[i];
		if (!IsClientInGame(t))
			continue;

		ResetClientFunStates(t, false);
		if (GetFeatureStatus(FeatureType_Native, "TF2Attrib_RemoveByName") == FeatureStatus_Available)
		{
			TF2Attrib_RemoveByName(t, "max health additive bonus");
			TF2Attrib_ClearCache(t);
		}
		g_fProjSpeed[t] = 1.0;
		g_fProjSize[t] = 1.0;
		g_fFireSpeed[t] = 1.0;
		g_iVoicePitch[t] = 100;

		if (IsPlayerAlive(t))
		{
			SetEntityGravity(t, 1.0);
			SetEntityMoveType(t, MOVETYPE_WALK);
			SetEntityRenderMode(t, RENDER_NORMAL);
			SetEntityRenderColor(t, 255, 255, 255, 255);
			TF2_RegeneratePlayer(t);
		}
		PrintToChat(t, "%s An admin reset your active effects back to normal.", CORE_TAG);
	}

	if (tnIsMl)
		ShowActivity2(client, "[The Forge] ", "reset all effects on %t.", targetName);
	else
		ShowActivity2(client, "[The Forge] ", "reset all effects on %s.", targetName);
	return Plugin_Handled;
}

public Action Command_AdminSpec(int client, int args)
{
	if (!IsValidHumanOrBot(client))
		return Plugin_Handled;

	int target = -1;
	if (args >= 1)
	{
		char targetArg[64];
		GetCmdArg(1, targetArg, sizeof(targetArg));
		target = FindTarget(client, targetArg, false, false);
		if (target == -1)
			return Plugin_Handled;
	}

	if (GetClientTeam(client) != 1)
		ChangeClientTeam(client, 1);

	if (target > 0 && target != client && IsClientInGame(target) && IsPlayerAlive(target))
	{
		SetEntProp(client, Prop_Send, "m_iObserverMode", 4); // OBS_MODE_IN_EYE
		SetEntPropEnt(client, Prop_Send, "m_hObserverTarget", target);
		PrintToChat(client, "%s Now spectating \x03%N\x01.", CORE_TAG, target);
	}
	else
	{
		PrintToChat(client, "%s Moved to \x03Spectator\x01.", CORE_TAG);
	}
	return Plugin_Handled;
}

public Action Command_AdminAnnounce(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[The Forge] Usage: !announce <message>");
		return Plugin_Handled;
	}

	char msg[220];
	GetCmdArgString(msg, sizeof(msg));
	StripQuotes(msg);
	TrimString(msg);
	if (msg[0] == '\0')
		return Plugin_Handled;

	PrintToChatAll("\x07FFAA00[Announcement]\x01 \x07FFFFFF%s\x01", msg);
	PrintCenterTextAll("[Announcement] %s", msg);
	EmitSoundToAll("buttons/blip1.wav");
	return Plugin_Handled;
}
