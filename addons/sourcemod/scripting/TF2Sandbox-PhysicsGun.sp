#pragma semicolon 1

#define DEBUG

#define PLUGIN_AUTHOR "BattlefieldDuck, Maintained by Yuuki795"
#define PLUGIN_VERSION "7"

#include <sourcemod>
#include <clientprefs>
#include <sdkhooks>
#include <sdktools>
#include <build>
#include <tf2_stocks>
#include <vphysics>
#undef REQUIRE_PLUGIN
#include <dimensions>
#include <server_core>
#define REQUIRE_PLUGIN

#pragma newdecls required

public Plugin myinfo =
{
	name = "[TF2] Sandbox - Physics Gun",
	author = PLUGIN_AUTHOR,
	description = "Brings physics gun feature to tf2! (Sandbox version)",
	version = PLUGIN_VERSION,
	url = "https://github.com/TF2-Sandbox-Studio/Module-PhysicsGun"
};

public const float ZERO_VECTOR[3] = {0.0, 0.0, 0.0};

//Hide ammo count & weapon selection
#define HIDEHUD_WEAPONSELECTION	( 1<<0 )

#define EF_NODRAW (1 << 5)

//Impluse
#define IN_SPRAY 201

//Physics Gun Settings
#define WEAPON_SLOT 1
#define MAX_TRACE_DISTANCE 999999.9

#define SOUND_MODE "buttons/button15.wav"
#define SOUND_COPY "weapons/physcannon/physcannon_pickup.wav"

#define MODEL_PHYSICSLASER "materials/sprites/physbeam.vmt"
#define MODEL_CADLASER     "materials/sprites/laserbeam.vmt"
#define MODEL_GLOWSPRITE   "materials/sprites/glow01.vmt"
#define MODEL_HALOINDEX	"materials/sprites/halo01.vmt"
char g_strPhysGunVM[2][] =
{
	"models/weapons/v_physcannon.mdl",
	"models/weapons/v_superphyscannon.mdl"
};
#define MODEL_PHYSICSGUNWM "models/tf2sandbox/w_physicsgun.mdl" //"models/weapons/w_superphyscannon.mdl" <- broken world model

static const int g_iPhysicsGunWeaponIndex = 423;//Choose Saxxy(423) because the player movement won't become a villager
static const int g_iPhysicsGunQuality = 1;
static const int g_iPhysicsGunLevel = 99-128;	//Level displays as 99 but negative level ensures this is unique
int g_iPhysicsGunColor[2][4] = { {255, 50, 0, 255}, {0, 191, 255, 255} };

enum PhysicsGunSequence
{
	IDLE = 0,
	HOLD_IDLE,
	DRAW,
	HOLSTER,
	FIRE,
	ALTFIRE,
	CHARGEUP
}

#define BEAM_SPLINE_NODES 2

Handle g_hSyncHints;
Handle g_hCookieOutline = INVALID_HANDLE;

ConVar g_cvbCanGrabBuild;
ConVar g_cvbFullDuplicate;
ConVar g_cvbOutlineDefault;
ConVar g_cvbCurvedBeam;
ConVar g_cvbGrabLight;

Handle g_hCvarClPropLimit;
#pragma unused g_hCvarClPropLimit
Handle g_hCvarClPhysLimit;
#pragma unused g_hCvarClPhysLimit

int g_iModelIndex;
int g_iLaserSprite;
int g_iGlowSprite;
int g_iHaloIndex;
int g_iPhysicsGunVM[2];
int g_iPhysicsGunWM;
int g_iCvarClPropLimit;
int g_iCvarClPhysLimit;



bool g_bPhysGunMode[MAXPLAYERS + 1];
bool g_bShowHints[MAXPLAYERS + 1];
bool g_bPropOutline[MAXPLAYERS + 1];
bool g_bIN_ATTACK[MAXPLAYERS + 1];
bool g_bIN_ATTACK2[MAXPLAYERS + 1];
bool g_bIN_ATTACK3[MAXPLAYERS + 1];

int g_iAimingEntityRef[MAXPLAYERS + 1]; //Aimming entity ref
int g_iGrabEntityRef[MAXPLAYERS + 1]; //Grabbing entity ref
int g_iGrabGlowRef[MAXPLAYERS + 1]; //Grabbing entity glow ref
int g_iGrabOutlineRef[MAXPLAYERS + 1]; //Grabbing entity outline ref
int g_iGrabPointRef[MAXPLAYERS + 1]; //Entity grabbing point
int g_iClientVMRef[MAXPLAYERS + 1]; //Client physics gun viewmodel ref
float g_fGrabDistance[MAXPLAYERS + 1]; //Distance between the client eye and entity grabbing point

float g_oldfEntityPos[MAXPLAYERS + 1][3];
float g_fEntityPos[MAXPLAYERS + 1][3];
float g_fSmoothedGrabPos[MAXPLAYERS + 1][3];
float g_fLastPhysTick[MAXPLAYERS + 1];
float g_fNextGizmoTime[MAXPLAYERS + 1];
float g_fLastGizmoAng[MAXPLAYERS + 1][3];
float g_fLastGizmoPos[MAXPLAYERS + 1][3];

int g_iBeamFPRef[MAXPLAYERS + 1];
int g_iBeamTPRef[MAXPLAYERS + 1];
int g_iBeamNodeRef[MAXPLAYERS + 1][BEAM_SPLINE_NODES];
int g_iBeamOwner[2049];
bool g_bBeamModeCurved[MAXPLAYERS + 1];
bool g_bBeamActive[MAXPLAYERS + 1];
bool g_bHookedWeaponSwitch[MAXPLAYERS + 1];
bool g_bPhysGunFrozeClient[MAXPLAYERS + 1];
bool g_bWasHoldingPhysGun[MAXPLAYERS + 1];
bool g_bRestorePhysMotion[MAXPLAYERS + 1];
float g_fClientVMFov[MAXPLAYERS + 1];
bool g_bClientFlipVM[MAXPLAYERS + 1];

MoveType g_mtOriginal[MAXPLAYERS + 1];

float g_fRotateCD[MAXPLAYERS + 1];
float g_fCopyCD[MAXPLAYERS + 1];

public void OnPluginStart()
{
	CreateConVar("sm_tf2sb_physgun_version", PLUGIN_VERSION, "", FCVAR_SPONLY|FCVAR_NOTIFY);
	
	RegAdminCmd("sm_physgun", Command_EquipPhysicsGun, 0, "Equip a Physics Gun");
	RegAdminCmd("sm_physicsgun", Command_EquipPhysicsGun, 0, "Equip a Physics Gun");
	RegAdminCmd("sm_pg", Command_EquipPhysicsGun, 0, "Equip a Physics Gun");
	RegAdminCmd("sm_pgoutline", Command_ToggleOutline, 0, "Toggle Physics Gun prop see-through outline");
	RegAdminCmd("sm_physgunoutline", Command_ToggleOutline, 0, "Toggle Physics Gun prop see-through outline");
	
	RegAdminCmd("sm_physguncredits", Command_PhysicsGunCredits, 0, "Open physgun credits menu");
	
	g_cvbCanGrabBuild = CreateConVar("sm_tf2sb_physgun_cangrabbuild", "0", "Enable/disable grabbing buildings", 0, true, 0.0, true, 1.0);
	g_cvbFullDuplicate = CreateConVar("sm_tf2sb_physgun_fullduplicate", "0", "Enable/disable full duplicate feature - Disable = Only prop_dynamic", 0, true, 0.0, true, 1.0);
	g_cvbOutlineDefault = CreateConVar("sm_tf2sb_physgun_outline", "1", "Default state for Physics Gun prop highlight outline (0 = off, 1 = on)", 0, true, 0.0, true, 1.0);
	g_cvbCurvedBeam = CreateConVar("sm_tf2sb_physgun_curvedbeam", "0", "Enable/disable single-edict GPU spline curved Physics Gun beam (0 = straight, 1 = spline curve)", 0, true, 0.0, true, 1.0);
	g_cvbGrabLight = CreateConVar("sm_tf2sb_physgun_light", "0", "Enable/disable dynamic light around player while grabbing a prop", 0, true, 0.0, true, 1.0);
	
	g_hCookieOutline = RegClientCookie("tf2sb_physgun_outline", "Physics Gun prop see-through outline", CookieAccess_Protected);
	
	HookEvent("player_spawn", Event_PlayerSpawn);
	
	AddNormalSoundHook(SoundHook);
	
	g_hSyncHints = CreateHudSynchronizer();

	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client))
		{
			g_bPropOutline[client] = g_cvbOutlineDefault.BoolValue;
			g_fClientVMFov[client] = 90.0;
			g_bClientFlipVM[client] = false;
			RefreshClientViewmodelCvars(client);
			if (AreClientCookiesCached(client))
			{
				OnClientCookiesCached(client);
			}
		}
	}
}

void CleanupClientPhysGun(int client)
{
	KillClientPhysBeams(client);

	if (g_bHookedWeaponSwitch[client])
	{
		if (IsClientInGame(client))
		{
			SDKUnhook(client, SDKHook_WeaponCanSwitchTo, BlockWeaponSwitch);
			SetEntProp(client, Prop_Send, "m_iHideHUD", GetEntProp(client, Prop_Send, "m_iHideHUD") & ~HIDEHUD_WEAPONSELECTION);
		}
		g_bHookedWeaponSwitch[client] = false;
	}
	g_bWasHoldingPhysGun[client] = false;

	int iGrabbed = EntRefToEntIndex(g_iGrabEntityRef[client]);
	if (iGrabbed != INVALID_ENT_REFERENCE && iGrabbed > 0 && IsValidEntity(iGrabbed))
	{
		AcceptEntityInput(iGrabbed, "ClearParent");
		if (g_bRestorePhysMotion[client] && Phys_IsPhysicsObject(iGrabbed))
		{
			AcceptEntityInput(iGrabbed, "EnableMotion");
			Phys_EnableMotion(iGrabbed, true);
			Phys_Wake(iGrabbed);
		}
		if (iGrabbed >= 1 && iGrabbed <= MaxClients && IsClientInGame(iGrabbed))
		{
			SetEntityMoveType(iGrabbed, g_mtOriginal[iGrabbed] != MOVETYPE_NONE ? g_mtOriginal[iGrabbed] : MOVETYPE_WALK);
		}
	}
	g_bRestorePhysMotion[client] = false;
	g_iGrabEntityRef[client] = INVALID_ENT_REFERENCE;

	int iVM = EntRefToEntIndex(g_iClientVMRef[client]);
	if (iVM != INVALID_ENT_REFERENCE && iVM > MaxClients && IsValidEntity(iVM))
	{
		SafeRemoveVMWearable(client, iVM);
	}
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;

	if (IsClientInGame(client))
	{
		int iViewModel = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
		if (IsValidEntity(iViewModel))
		{
			SetEntProp(iViewModel, Prop_Send, "m_fEffects", GetEntProp(iViewModel, Prop_Send, "m_fEffects") & ~EF_NODRAW);
		}
	}

	int iGrabPoint = EntRefToEntIndex(g_iGrabPointRef[client]);
	if (iGrabPoint != INVALID_ENT_REFERENCE && iGrabPoint != 0 && IsValidEntity(iGrabPoint))
	{
		AcceptEntityInput(iGrabPoint, "Kill");
	}
	g_iGrabPointRef[client] = INVALID_ENT_REFERENCE;
	
	int iGrabOutline = EntRefToEntIndex(g_iGrabOutlineRef[client]);
	if (iGrabOutline != INVALID_ENT_REFERENCE && iGrabOutline != 0 && IsValidEntity(iGrabOutline))
	{
		AcceptEntityInput(iGrabOutline, "Kill");
	}
	g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
	
	int iGrabGlow = EntRefToEntIndex(g_iGrabGlowRef[client]);
	if (iGrabGlow != INVALID_ENT_REFERENCE && iGrabGlow != 0 && IsValidEntity(iGrabGlow))
	{
		AcceptEntityInput(iGrabGlow, "Kill");
	}
	g_iGrabGlowRef[client] = INVALID_ENT_REFERENCE;
}

public void OnPluginEnd()
{
	for (int client = 1; client <= MaxClients; client++)
	{
		CleanupClientPhysGun(client);
	}
}

public void OnAllPluginsLoaded()
{
	ConVar cvPropLimit = FindConVar("sbox_maxpropsperplayer");
	ConVar cvPhysLimit = FindConVar("sbox_maxphyspropsperplayer");
	g_iCvarClPropLimit = (cvPropLimit != null) ? cvPropLimit.IntValue : 120;
	g_iCvarClPhysLimit = (cvPhysLimit != null) ? cvPhysLimit.IntValue : 50;
}

public void OnMapStart()
{
	g_iModelIndex = PrecacheModel(MODEL_PHYSICSLASER);
	if (g_iModelIndex <= 0)
    {
        LogError("[PhysicsGun] Failed to precache %s", MODEL_PHYSICSLASER);
    }
	g_iLaserSprite = PrecacheModel(MODEL_CADLASER);
	g_iGlowSprite = PrecacheModel(MODEL_GLOWSPRITE);
	g_iHaloIndex = PrecacheModel(MODEL_HALOINDEX);
	g_iPhysicsGunVM[0] = PrecacheModel(g_strPhysGunVM[0]);
	g_iPhysicsGunVM[1] = PrecacheModel(g_strPhysGunVM[1]);
	g_iPhysicsGunWM = PrecacheModel(MODEL_PHYSICSGUNWM);

	
	AddFileToDownloadsTable("models/tf2sandbox/w_physicsgun.dx80.vtx");
	AddFileToDownloadsTable("models/tf2sandbox/w_physicsgun.dx90.vtx");
	AddFileToDownloadsTable("models/tf2sandbox/w_physicsgun.sw.vtx");
	AddFileToDownloadsTable("models/tf2sandbox/w_physicsgun.vvd");
	AddFileToDownloadsTable("models/tf2sandbox/w_physicsgun.mdl");

	PrecacheSound(SOUND_MODE);
	PrecacheSound(SOUND_COPY);

	for (int client = 1; client <= MaxClients; client++)
	{
		g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
		g_iGrabEntityRef[client] = INVALID_ENT_REFERENCE;
		g_iGrabGlowRef[client] = INVALID_ENT_REFERENCE;
		g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
		g_iGrabPointRef[client] = INVALID_ENT_REFERENCE;
		g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
		g_iBeamFPRef[client] = INVALID_ENT_REFERENCE;
		g_iBeamTPRef[client] = INVALID_ENT_REFERENCE;
		for (int n = 0; n < BEAM_SPLINE_NODES; n++) g_iBeamNodeRef[client][n] = INVALID_ENT_REFERENCE;

		if (IsClientInGame(client))
		{
			OnClientPutInServer(client);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_bPhysGunMode[client] = false;
	g_bShowHints[client] = true;
	g_bPropOutline[client] = g_cvbOutlineDefault.BoolValue;
	if (AreClientCookiesCached(client))
	{
		OnClientCookiesCached(client);
	}
	
	g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
	g_iGrabEntityRef[client] = INVALID_ENT_REFERENCE;
	g_iGrabGlowRef[client] = INVALID_ENT_REFERENCE;
	g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
	g_iGrabPointRef[client] = INVALID_ENT_REFERENCE;
	g_iGrabPointRef[client] = EntIndexToEntRef(CreateGrabPoint());
	g_fGrabDistance[client] = MAX_TRACE_DISTANCE;
	
	g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
	
	g_fRotateCD[client] = 0.0;
	g_fCopyCD[client] = 0.0;
	g_fLastPhysTick[client] = 0.0;
	g_iBeamFPRef[client] = INVALID_ENT_REFERENCE;
	g_iBeamTPRef[client] = INVALID_ENT_REFERENCE;
	for (int n = 0; n < BEAM_SPLINE_NODES; n++)
	{
		g_iBeamNodeRef[client][n] = INVALID_ENT_REFERENCE;
	}
	g_bBeamModeCurved[client] = false;
	g_bBeamActive[client] = false;
	g_bHookedWeaponSwitch[client] = false;
	g_bWasHoldingPhysGun[client] = false;
	g_fClientVMFov[client] = 70.0;
	g_bClientFlipVM[client] = false;
	RefreshClientViewmodelCvars(client);
}

public void OnClientSettingsChanged(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientConnected(client) || IsFakeClient(client))
		return;

	char szFlip[8];
	if (GetClientInfo(client, "cl_flipviewmodels", szFlip, sizeof(szFlip)))
	{
		g_bClientFlipVM[client] = (StringToInt(szFlip) != 0);
	}
	if (IsClientInGame(client))
	{
		QueryClientConVar(client, "viewmodel_fov", ConVarQuery_VMFov);
	}
}

void RefreshClientViewmodelCvars(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	char szFlip[8];
	if (GetClientInfo(client, "cl_flipviewmodels", szFlip, sizeof(szFlip)))
	{
		g_bClientFlipVM[client] = (StringToInt(szFlip) != 0);
	}
	QueryClientConVar(client, "viewmodel_fov", ConVarQuery_VMFov);
}

public void ConVarQuery_VMFov(QueryCookie cookie, int client, ConVarQueryResult result, const char[] cvarName, const char[] cvarValue, any value)
{
	if (result != ConVarQuery_Okay || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	float fov = StringToFloat(cvarValue);
	if (fov >= 40.0 && fov <= 110.0)
	{
		g_fClientVMFov[client] = fov;
	}
}

public void OnClientCookiesCached(int client)
{
	if (g_hCookieOutline == INVALID_HANDLE || IsFakeClient(client))
		return;

	char szVal[8];
	GetClientCookie(client, g_hCookieOutline, szVal, sizeof(szVal));
	if (StrEqual(szVal, "1"))
	{
		g_bPropOutline[client] = true;
	}
	else if (StrEqual(szVal, "0"))
	{
		g_bPropOutline[client] = false;
	}
	else
	{
		g_bPropOutline[client] = g_cvbOutlineDefault.BoolValue;
	}
}

public Action Command_ToggleOutline(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	g_bPropOutline[client] = !g_bPropOutline[client];
	if (g_hCookieOutline != INVALID_HANDLE && AreClientCookiesCached(client))
	{
		SetClientCookie(client, g_hCookieOutline, g_bPropOutline[client] ? "1" : "0");
	}

	int iGrabOutline = EntRefToEntIndex(g_iGrabOutlineRef[client]);
	if (!g_bPropOutline[client])
	{
		if (iGrabOutline != INVALID_ENT_REFERENCE && iGrabOutline > 0)
		{
			AcceptEntityInput(iGrabOutline, "Kill");
		}
		g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
	}
	else
	{
		int iGrabEnt = EntRefToEntIndex(g_iGrabEntityRef[client]);
		if (iGrabEnt != INVALID_ENT_REFERENCE && IsValidEntity(iGrabEnt) && iGrabOutline == INVALID_ENT_REFERENCE)
		{
			int iNewOutline = CreateOutline(client, iGrabEnt);
			if (IsValidEntity(iNewOutline))
			{
				g_iGrabOutlineRef[client] = EntIndexToEntRef(iNewOutline);
			}
		}
	}

	Build_PrintToChat(client, "Physics Gun prop see-through outline %s", g_bPropOutline[client] ? "ON" : "OFF");
	return Plugin_Handled;
}

public void OnClientDisconnect(int client)
{
	CleanupClientPhysGun(client);
}

//Block sound when client IN_ATTACK
#define SOUND_BLOCK "common/wpn_denyselect.wav"
public Action SoundHook(int clients[64], int& numClients, char sample[PLATFORM_MAX_PATH], int& entity, int& channel, float& volume, int& level, int& pitch, int& flags, char soundEntry[PLATFORM_MAX_PATH], int& seed)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && IsHoldingPhysicsGun(i))
		{
			if (StrEqual(sample, SOUND_BLOCK))
			{
				return Plugin_Stop;
			}
		}
	}
	
	return Plugin_Continue;
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (StrEqual(classname, "tf_dropped_weapon"))
	{
		SDKHook(entity, SDKHook_SpawnPost, BlockPhysicsGunDrop);
	}
}

public void BlockPhysicsGunDrop(int entity)
{
	if(IsValidEntity(entity) && IsPhysicsGun(entity))
	{
		AcceptEntityInput(entity, "Kill");
	}
}

public Action Command_EquipPhysicsGun(int client, int args)
{
	if(client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
	{
		return Plugin_Continue;
	}

	if (!Build_AllowToUse(client) || Build_IsBlacklisted(client))
	{
		return Plugin_Handled;
	}

	if (IsClientInVehicle(client))
	{
		Build_PrintToChat(client, "You cannot equip the Physics Gun while inside a vehicle!");
		return Plugin_Handled;
	}
	
	//Credits: FlaminSarge
	int weapon = CreateEntityByName("tf_weapon_builder");
	if (IsValidEntity(weapon))
	{
		int iTFViewModel = EntRefToEntIndex(g_iClientVMRef[client]);
		if (iTFViewModel != INVALID_ENT_REFERENCE && iTFViewModel > MaxClients && IsValidEntity(iTFViewModel))
		{
			SafeRemoveVMWearable(client, iTFViewModel);
		}
		g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
		
		SetEntityModel(weapon, MODEL_PHYSICSGUNWM);
		SetEntProp(weapon, Prop_Send, "m_iItemDefinitionIndex", g_iPhysicsGunWeaponIndex);
		SetEntProp(weapon, Prop_Send, "m_bInitialized", 1);
		//Player crashes if quality and level aren't set with both methods, for some reason
		SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityQuality", true), g_iPhysicsGunQuality);
		SetEntData(weapon, GetEntSendPropOffs(weapon, "m_iEntityLevel", true), g_iPhysicsGunLevel);
		SetEntProp(weapon, Prop_Send, "m_iEntityQuality", g_iPhysicsGunQuality);
		SetEntProp(weapon, Prop_Send, "m_iEntityLevel", g_iPhysicsGunLevel);
		SetEntProp(weapon, Prop_Send, "m_iObjectType", 3);
		SetEntProp(weapon, Prop_Data, "m_iSubType", 3);
		SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 0);
		SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 1);
		SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 0, _, 2);
		SetEntProp(weapon, Prop_Send, "m_aBuildableObjectTypes", 1, _, 3);
		SetEntProp(weapon, Prop_Send, "m_nSkin", 1);
		SetEntProp(weapon, Prop_Send, "m_iWorldModelIndex", g_iPhysicsGunWM);
		SetEntProp(weapon, Prop_Send, "m_nModelIndexOverrides", g_iPhysicsGunWM, _, 0);
		SetEntProp(weapon, Prop_Send, "m_nSequence", 0);
		
		TF2_RemoveWeaponSlot(client, WEAPON_SLOT);
		DispatchSpawn(weapon);
		
		EquipPlayerWeapon(client, weapon);
		
		//Set physics gun as Active Weapon
		SetEntPropEnt(client, Prop_Send, "m_hActiveWeapon", weapon);
		RefreshClientViewmodelCvars(client);
		
		Build_PrintToChat(client, "You have equipped a Physics Gun (Sandbox version)!");
	}

	return Plugin_Continue;
}

public Action Command_PhysicsGunCredits(int client, int args)
{
	if (!Build_IsClientValid(client, client, true) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	char menuinfo[1024];
	Menu menu = new Menu(Handler_PhysicsGunCredits);
	
	Format(menuinfo, sizeof(menuinfo), "TF2 Physics Gun - Credits\n \nDeveloper: BattlefieldDuck, LeadKiller\n \nEaster EGG:");
	menu.SetTitle(menuinfo);
	
	Format(menuinfo, sizeof(menuinfo), "Orange Physgun");
	menu.AddItem("ORANGE", menuinfo);
	
	menu.ExitBackButton = false;
	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
	return Plugin_Handled;
}

public int Handler_PhysicsGunCredits(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_Select)
	{
		if (!Build_IsClientValid(client, client, true) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
			return 0;

		char info[32];
		menu.GetItem(selection, info, sizeof(info));
		
		if (StrEqual(info, "ORANGE"))
		{
			Command_EquipPhysicsGun(client, -1);
			
			int weapon = GetPlayerWeaponSlot(client, WEAPON_SLOT);
			if (IsValidEntity(weapon) && IsPhysicsGun(weapon))
			{
				SetEntProp(weapon, Prop_Send, "m_nSkin", 0);
			}
		}
		
		Command_PhysicsGunCredits(client, -1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if(client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		g_bPhysGunFrozeClient[client] = false;
		g_mtOriginal[client] = GetEntityMoveType(client);
	}
}

public Action BlockWeaponSwitch(int client, int entity)
{
	return Plugin_Handled;
}

public void TF2_OnConditionRemoved(int client, TFCond condition)
{
	if (condition == TFCond_Taunting && client > 0 && client <= MaxClients && IsClientInGame(client))
	{
		if (IsHoldingPhysicsGun(client))
		{
			int iViewModel = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
			
			//Hide Original viewmodel
			if (IsValidEntity(iViewModel))
			{
				SetEntProp(iViewModel, Prop_Send, "m_fEffects", GetEntProp(iViewModel, Prop_Send, "m_fEffects") | EF_NODRAW);
			}
		}
	}
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	ClientSettings(client, buttons, impulse, vel, angles, weapon, subtype, cmdnum, tickcount, seed, mouse);
	PhysGunSettings(client, buttons, impulse, vel, angles, weapon, subtype, cmdnum, tickcount, seed, mouse);
	
	return Plugin_Continue;
}

/********************
		Stock
*********************/
bool IsClientInVehicle(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
	{
		return false;
	}
	return HasEntProp(client, Prop_Data, "m_hVehicle") && GetEntPropEnt(client, Prop_Data, "m_hVehicle") != -1;
}

bool IsEntityVehicle(int entity)
{
	if (entity <= MaxClients || !IsValidEntity(entity))
	{
		return false;
	}
	char classname[32];
	return GetEntityClassname(entity, classname, sizeof(classname)) && StrEqual(classname, "prop_vehicle_driveable");
}

bool IsHoldingPhysicsGun(int client)
{
	if (IsClientInVehicle(client))
	{
		return false;
	}

	int iWeapon = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	int iActiveWeapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");

	return (IsValidEntity(iWeapon) && iWeapon == iActiveWeapon && IsPhysicsGun(iActiveWeapon));
}

//Credits: FlaminSarge
bool IsPhysicsGun(int entity) 
{
	if (GetEntSendPropOffs(entity, "m_iItemDefinitionIndex", true) <= 0) 
	{
		return false;
	}
	return GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex") == g_iPhysicsGunWeaponIndex
		&& GetEntProp(entity, Prop_Send, "m_iEntityQuality") == g_iPhysicsGunQuality
		&& GetEntProp(entity, Prop_Send, "m_iEntityLevel") == g_iPhysicsGunLevel;
}

bool IsEntityBuild(int entity)
{
	char classname[64];
	GetEntityClassname(entity, classname, sizeof(classname));
	
	return (StrContains(classname, "obj_") != -1);
}

/* Physics gun function */
float[] GetClientEyePositionEx(int client)
{
	float pos[3]; 
	GetClientEyePosition(client, pos);
	
	return pos;
}

float[] GetClientEyeAnglesEx(int client)
{
	float angles[3]; 
	GetClientEyeAngles(client, angles);
	
	return angles;
}

float[] GetPointAimPosition(float pos[3], float angles[3], float maxtracedistance, int client)
{
	Handle trace = TR_TraceRayFilterEx(pos, angles, MASK_SOLID, RayType_Infinite, TraceEntityFilter, client);

	if(TR_DidHit(trace))
	{
		int entity = TR_GetEntityIndex(trace);
		if (entity > 0 && (Build_ReturnEntityOwner(entity) == client || CheckCommandAccess(client, "sm_sbox_admin", ADMFLAG_ROOT, true)))
		{
			g_iAimingEntityRef[client] = EntIndexToEntRef(entity);
			
			if (IsEntityBuild(entity) && !g_cvbCanGrabBuild.BoolValue)
			{
				g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
			}
			else if (IsEntityVehicle(entity) && GetEntPropEnt(entity, Prop_Data, "m_hPlayer") != -1)
			{
				// Never grab an occupied vehicle (causes physics desync/lag)
				g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
			}
			else
			{
				char aiName[32];
				GetEntPropString(entity, Prop_Data, "m_iName", aiName, sizeof(aiName));
				if (StrEqual(aiName, "forge_livingcity_ai"))
					g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
			}
		}
		else
		{
			g_iAimingEntityRef[client] = INVALID_ENT_REFERENCE;
		}
		
		float endpos[3];
		TR_GetEndPosition(endpos, trace);
		
		if(!((GetVectorDistance(pos, endpos) <= maxtracedistance) || maxtracedistance <= 0))
		{
			float eyeanglevector[3];
			GetAngleVectors(angles, eyeanglevector, NULL_VECTOR, NULL_VECTOR);
			NormalizeVector(eyeanglevector, eyeanglevector);
			ScaleVector(eyeanglevector, maxtracedistance);
			AddVectors(pos, eyeanglevector, endpos);
		}
		
		CloseHandle(trace);
		return endpos;
	}
	
	CloseHandle(trace);
	return pos;
}

public bool TraceEntityFilter(int entity, int mask, int client)
{
	if (entity > 0 && entity <= MaxClients && GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available && Core_IsClientVanished(entity))
		return false;

	return (IsValidEntity(entity)
			&& entity != client
			&& entity != EntRefToEntIndex(g_iGrabEntityRef[client])
			&& entity != EntRefToEntIndex(g_iGrabPointRef[client])
			&& Dim_IsSameDimension(client, entity));
}

float[] GetAngleYOnly(const float angles[3])
{
	float fAngles[3];
	fAngles[1] = angles[1];

	return fAngles;
}

int CreateGrabPoint()
{
	int iGrabPoint = CreateEntityByName("prop_dynamic_override");
	DispatchKeyValue(iGrabPoint, "model", MODEL_PHYSICSGUNWM);
	SetEntPropFloat(iGrabPoint, Prop_Send, "m_flModelScale", 0.0);
	DispatchSpawn(iGrabPoint);
	
	AcceptEntityInput(iGrabPoint, "DisableShadow");
	
	return iGrabPoint;
}

//Credits: Alienmario
stock void TE_SetupBeamEnts(int ent1, int ent2, int ModelIndex, int HaloIndex, int StartFrame, int FrameRate, float Life, float Width, float EndWidth, int FadeLength, float Amplitude, const int Color[4], int Speed, int flags)
{
	TE_Start("BeamEnts");
	TE_WriteEncodedEnt("m_nStartEntity", ent1);
	TE_WriteEncodedEnt("m_nEndEntity", ent2);
	TE_WriteNum("m_nModelIndex", ModelIndex);
	TE_WriteNum("m_nHaloIndex", HaloIndex);
	TE_WriteNum("m_nStartFrame", StartFrame);
	TE_WriteNum("m_nFrameRate", FrameRate);
	TE_WriteFloat("m_fLife", Life);
	TE_WriteFloat("m_fWidth", Width);
	TE_WriteFloat("m_fEndWidth", EndWidth);
	TE_WriteFloat("m_fAmplitude", Amplitude);
	TE_WriteNum("r", Color[0]);
	TE_WriteNum("g", Color[1]);
	TE_WriteNum("b", Color[2]);
	TE_WriteNum("a", Color[3]);
	TE_WriteNum("m_nSpeed", Speed);
	TE_WriteNum("m_nFadeLength", FadeLength);
	TE_WriteNum("m_nFlags", flags);
}

int CreateBeamNode()
{
	int node = CreateEntityByName("prop_dynamic_override");
	if (!IsValidEntity(node))
		return -1;
	DispatchKeyValue(node, "model", MODEL_PHYSICSGUNWM);
	SetEntPropFloat(node, Prop_Send, "m_flModelScale", 0.0);
	SetEntProp(node, Prop_Send, "m_nSolidType", 0);
	SetEntProp(node, Prop_Data, "m_nSolidType", 0);
	SetEntProp(node, Prop_Send, "m_CollisionGroup", 2);
	DispatchSpawn(node);
	AcceptEntityInput(node, "DisableShadow");
	return node;
}

public Action Hook_BeamTransmitFP(int entity, int client)
{
	if (entity > 0 && entity < sizeof(g_iBeamOwner) && client == g_iBeamOwner[entity])
		return Plugin_Continue;
	return Plugin_Handled;
}

public Action Hook_BeamTransmitTP(int entity, int client)
{
	if (entity > 0 && entity < sizeof(g_iBeamOwner))
	{
		int owner = g_iBeamOwner[entity];
		if (client != owner && owner > 0 && owner <= MaxClients && IsClientInGame(owner))
		{
			if (!LibraryExists("dimensions") || Dim_IsSameDimension(owner, client))
				return Plugin_Continue;
		}
	}
	return Plugin_Handled;
}

public Action Hook_OutlineTransmit(int entity, int client)
{
	if (entity > 0 && entity < sizeof(g_iBeamOwner))
	{
		int owner = g_iBeamOwner[entity];
		if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
		{
			if (LibraryExists("dimensions") && !Dim_IsSameDimension(owner, client))
				return Plugin_Handled;
		}
	}
	return Plugin_Continue;
}

int CreatePhysBeamSegment(int owner, int entStart, int entEnd, float widthStart, float widthEnd, float speed, const int color[4], int transmitMode)
{
	int beam = CreateEntityByName("beam");
	if (!IsValidEntity(beam))
		return -1;

	SetEntityModel(beam, MODEL_PHYSICSLASER);
	DispatchSpawn(beam);

	SetEntProp(beam, Prop_Send, "m_nBeamType", 2); // BEAM_ENTS
	SetEntProp(beam, Prop_Send, "m_nNumBeamEnts", 2);
	SetEntPropEnt(beam, Prop_Send, "m_hAttachEntity", entStart, 0);
	SetEntPropEnt(beam, Prop_Send, "m_hAttachEntity", entEnd, 1);
	SetEntProp(beam, Prop_Send, "m_nAttachIndex", (transmitMode == 1) ? 1 : 0, _, 0);
	SetEntProp(beam, Prop_Send, "m_nAttachIndex", 0, _, 1);
	SetEntProp(beam, Prop_Send, "m_nHaloIndex", g_iHaloIndex);
	SetEntPropFloat(beam, Prop_Send, "m_fHaloScale", 2.0);
	SetEntPropFloat(beam, Prop_Send, "m_fWidth", widthStart);
	SetEntPropFloat(beam, Prop_Send, "m_fEndWidth", widthEnd);
	SetEntPropFloat(beam, Prop_Send, "m_fFadeLength", 0.0);
	SetEntPropFloat(beam, Prop_Send, "m_fAmplitude", 0.0);
	SetEntPropFloat(beam, Prop_Send, "m_flFrameRate", 24.0);
	SetEntPropFloat(beam, Prop_Send, "m_fStartFrame", 0.0);
	SetEntPropFloat(beam, Prop_Send, "m_fSpeed", speed);
	SetEntProp(beam, Prop_Send, "m_nBeamFlags", 0);
	SetEntityRenderMode(beam, RENDER_TRANSADD);
	SetEntityRenderColor(beam, color[0], color[1], color[2], color[3]);

	if (beam > 0 && beam < sizeof(g_iBeamOwner))
	{
		g_iBeamOwner[beam] = owner;
	}

	if (transmitMode == 1)
	{
		SDKHook(beam, SDKHook_SetTransmit, Hook_BeamTransmitFP);
	}
	else if (transmitMode == 2)
	{
		SDKHook(beam, SDKHook_SetTransmit, Hook_BeamTransmitTP);
	}

	return beam;
}

void KillClientPhysBeams(int client)
{
	int ent = EntRefToEntIndex(g_iBeamFPRef[client]);
	if (ent != INVALID_ENT_REFERENCE && ent > 0)
	{
		AcceptEntityInput(ent, "Kill");
	}
	g_iBeamFPRef[client] = INVALID_ENT_REFERENCE;

	ent = EntRefToEntIndex(g_iBeamTPRef[client]);
	if (ent != INVALID_ENT_REFERENCE && ent > 0)
	{
		AcceptEntityInput(ent, "Kill");
	}
	g_iBeamTPRef[client] = INVALID_ENT_REFERENCE;

	for (int n = 0; n < BEAM_SPLINE_NODES; n++)
	{
		ent = EntRefToEntIndex(g_iBeamNodeRef[client][n]);
		if (ent != INVALID_ENT_REFERENCE && ent > 0)
		{
			AcceptEntityInput(ent, "Kill");
		}
		g_iBeamNodeRef[client][n] = INVALID_ENT_REFERENCE;
	}

	g_bBeamModeCurved[client] = false;
	g_bBeamActive[client] = false;
}

void UpdatePhysBeam(int client, int clientvm, int iGrabPoint, bool bGrabbing, const float fEnd[3])
{
	bool bWantCurved = (bGrabbing && g_cvbCurvedBeam.BoolValue);
	if (g_bBeamActive[client] && g_bBeamModeCurved[client] != bWantCurved)
	{
		KillClientPhysBeams(client);
	}

	float vEyePos[3], vEyeAng[3], vFwd[3], vRight[3], vUp[3];
	GetClientEyePosition(client, vEyePos);
	GetClientEyeAngles(client, vEyeAng);
	GetAngleVectors(vEyeAng, vFwd, vRight, vUp);

	int iWeaponWM = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	int iTPStart = IsValidEntity(iWeaponWM) ? iWeaponWM : client;

	int color[4];
	color = GetPhysGunColor(client);
	float speed = bGrabbing ? 36.0 : 16.0;
	float wStart = bGrabbing ? 2.6 : 0.7;
	float wEnd   = bGrabbing ? 1.3 : 0.5;

	// Third-person onlookers always see a clean, single straight beam (zero curve clutter)
	int beamTP = EntRefToEntIndex(g_iBeamTPRef[client]);
	if (beamTP == INVALID_ENT_REFERENCE)
	{
		beamTP = CreatePhysBeamSegment(client, iTPStart, iGrabPoint, wStart, wEnd, speed, color, 2);
		if (beamTP != -1)
			g_iBeamTPRef[client] = EntIndexToEntRef(beamTP);
	}
	if (beamTP != INVALID_ENT_REFERENCE && beamTP != -1)
	{
		SetEntPropEnt(beamTP, Prop_Send, "m_hAttachEntity", iTPStart, 0);
		SetEntPropEnt(beamTP, Prop_Send, "m_hAttachEntity", iGrabPoint, 1);
		SetEntPropFloat(beamTP, Prop_Send, "m_fWidth", wStart);
		SetEntPropFloat(beamTP, Prop_Send, "m_fEndWidth", wEnd);
		SetEntPropFloat(beamTP, Prop_Send, "m_fSpeed", speed);
		TeleportEntity(beamTP, vEyePos, NULL_VECTOR, NULL_VECTOR);
		SetEntPropVector(beamTP, Prop_Send, "m_vecEndPos", fEnd);
	}

	if (!bWantCurved)
	{
		int beamFP = EntRefToEntIndex(g_iBeamFPRef[client]);
		if (beamFP == INVALID_ENT_REFERENCE)
		{
			beamFP = CreatePhysBeamSegment(client, clientvm, iGrabPoint, wStart, wEnd, speed, color, 1);
			if (beamFP != -1)
				g_iBeamFPRef[client] = EntIndexToEntRef(beamFP);
		}
		if (beamFP != INVALID_ENT_REFERENCE && beamFP != -1)
		{
			SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", clientvm, 0);
			SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", iGrabPoint, 1);
			SetEntProp(beamFP, Prop_Send, "m_nAttachIndex", 1, _, 0);
			SetEntPropFloat(beamFP, Prop_Send, "m_fWidth", wStart);
			SetEntPropFloat(beamFP, Prop_Send, "m_fEndWidth", wEnd);
			SetEntPropFloat(beamFP, Prop_Send, "m_fSpeed", speed);
			TeleportEntity(beamFP, vEyePos, NULL_VECTOR, NULL_VECTOR);
			SetEntPropVector(beamFP, Prop_Send, "m_vecEndPos", fEnd);
		}

		g_bBeamModeCurved[client] = false;
		g_bBeamActive[client] = true;
		return;
	}

	// Single-edict GPU Catmull-Rom spline (BEAM_SPLINEONLY = 4) for first-person view:
	// Control points: [0] clientvm muzzle (attach 1) -> [1] node0 -> [2] node1 -> [3] iGrabPoint
	float dist = GetVectorDistance(vEyePos, fEnd);
	float rightSign = g_bClientFlipVM[client] ? -1.0 : 1.0;

	float vStart[3];
	for (int k = 0; k < 3; k++)
	{
		vStart[k] = vEyePos[k] + vFwd[k] * 18.0 + vRight[k] * (rightSign * 4.5) - vUp[k] * 4.5;
	}

	float maxFlex = dist * 0.16;
	if (maxFlex > 48.0) maxFlex = 48.0;

	float pts[BEAM_SPLINE_NODES][3];
	int nodes[BEAM_SPLINE_NODES];
	static const float frac[BEAM_SPLINE_NODES]   = { 0.35, 0.68 };
	static const float weight[BEAM_SPLINE_NODES] = { 0.75, 0.45 };

	for (int n = 0; n < BEAM_SPLINE_NODES; n++)
	{
		float t = frac[n];
		float aimPt[3], chordPt[3], delta[3];
		for (int k = 0; k < 3; k++)
		{
			aimPt[k]   = vEyePos[k] + vFwd[k] * (dist * t);
			chordPt[k] = vStart[k] + (fEnd[k] - vStart[k]) * t;
			delta[k]   = aimPt[k] - chordPt[k];
		}

		float dLen = GetVectorLength(delta);
		if (dLen > maxFlex && dLen > 0.001)
		{
			ScaleVector(delta, maxFlex / dLen);
		}

		for (int k = 0; k < 3; k++)
		{
			pts[n][k] = chordPt[k] + delta[k] * weight[n];
		}

		int node = EntRefToEntIndex(g_iBeamNodeRef[client][n]);
		if (node == INVALID_ENT_REFERENCE)
		{
			node = CreateBeamNode();
			if (node != -1)
				g_iBeamNodeRef[client][n] = EntIndexToEntRef(node);
		}
		if (node != INVALID_ENT_REFERENCE && node != -1)
		{
			TeleportEntity(node, pts[n], NULL_VECTOR, NULL_VECTOR);
		}
		nodes[n] = node;
	}

	if (nodes[0] == INVALID_ENT_REFERENCE || nodes[0] == -1 || nodes[1] == INVALID_ENT_REFERENCE || nodes[1] == -1)
		return;

	int beamFP = EntRefToEntIndex(g_iBeamFPRef[client]);
	if (beamFP == INVALID_ENT_REFERENCE)
	{
		beamFP = CreatePhysBeamSegment(client, clientvm, iGrabPoint, wStart, wEnd, speed, color, 1);
		if (beamFP != -1)
		{
			SetEntProp(beamFP, Prop_Send, "m_nBeamType", 4); // BEAM_SPLINEONLY
			SetEntProp(beamFP, Prop_Send, "m_nNumBeamEnts", 4);
			g_iBeamFPRef[client] = EntIndexToEntRef(beamFP);
		}
	}
	if (beamFP != INVALID_ENT_REFERENCE && beamFP != -1)
	{
		SetEntProp(beamFP, Prop_Send, "m_nBeamType", 4);
		SetEntProp(beamFP, Prop_Send, "m_nNumBeamEnts", 4);
		SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", clientvm, 0);
		SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", nodes[0], 1);
		SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", nodes[1], 2);
		SetEntPropEnt(beamFP, Prop_Send, "m_hAttachEntity", iGrabPoint, 3);
		SetEntProp(beamFP, Prop_Send, "m_nAttachIndex", 1, _, 0);
		SetEntProp(beamFP, Prop_Send, "m_nAttachIndex", 0, _, 1);
		SetEntProp(beamFP, Prop_Send, "m_nAttachIndex", 0, _, 2);
		SetEntProp(beamFP, Prop_Send, "m_nAttachIndex", 0, _, 3);
		SetEntPropFloat(beamFP, Prop_Send, "m_fWidth", wStart);
		SetEntPropFloat(beamFP, Prop_Send, "m_fEndWidth", wEnd);
		SetEntPropFloat(beamFP, Prop_Send, "m_fSpeed", speed);
		TeleportEntity(beamFP, vEyePos, NULL_VECTOR, NULL_VECTOR);
		SetEntPropVector(beamFP, Prop_Send, "m_vecEndPos", fEnd);
	}

	g_bBeamModeCurved[client] = true;
	g_bBeamActive[client] = true;
}

void SafeRemoveVMWearable(int client, int vmEnt)
{
	if (vmEnt <= MaxClients || !IsValidEntity(vmEnt))
		return;
	if (client > 0 && client <= MaxClients && IsClientInGame(client))
		TF2_RemoveWearable(client, vmEnt);
	if (IsValidEntity(vmEnt))
		AcceptEntityInput(vmEnt, "Kill");
}

//Credits: FlaminSarge
#define EF_BONEMERGE			(1 << 0)
#define EF_BONEMERGE_FASTCULL	(1 << 7)
int CreateVM(int client, int modelindex)
{
	int ent = CreateEntityByName("tf_wearable_vm");
	if (!IsValidEntity(ent)) return -1;
	SetEntProp(ent, Prop_Send, "m_nModelIndex", modelindex);
	SetEntProp(ent, Prop_Send, "m_fEffects", EF_BONEMERGE|EF_BONEMERGE_FASTCULL);
	SetEntProp(ent, Prop_Send, "m_iTeamNum", GetClientTeam(client));
	SetEntProp(ent, Prop_Send, "m_usSolidFlags", 4);
	SetEntProp(ent, Prop_Send, "m_CollisionGroup", 11);
	DispatchSpawn(ent);
	SetVariantString("!activator");
	ActivateEntity(ent);
	TF2_EquipWearable(client, ent);
	
	return ent;
}

//Credits: FlaminSarge
Handle g_hSdkEquipWearable;
int TF2_EquipWearable(int client, int entity)
{
	if (g_hSdkEquipWearable == INVALID_HANDLE)
	{
		Handle hGameConf = LoadGameConfigFile("tf2items.randomizer");
		if (hGameConf == INVALID_HANDLE)
		{
			SetFailState("Couldn't load SDK functions. Could not locate tf2items.randomizer.txt in the gamedata folder.");
			return 0;
		}
		
		StartPrepSDKCall(SDKCall_Player);
		PrepSDKCall_SetFromConf(hGameConf, SDKConf_Virtual, "CTFPlayer::EquipWearable");
		PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
		g_hSdkEquipWearable = EndPrepSDKCall();
		CloseHandle(hGameConf);
		if (g_hSdkEquipWearable == INVALID_HANDLE)
		{
			SetFailState("Could not initialize call for CTFPlayer::EquipWearable");
			return 0;
		}
	}
	
	if (g_hSdkEquipWearable != INVALID_HANDLE) SDKCall(g_hSdkEquipWearable, client, entity);
	return 0;
}

int CreateOutline(int client, int entity)
{
	int ent = CreateEntityByName("tf_glow");
	if(IsValidEntity(ent))
	{
		char oldEntName[256];
		GetEntPropString(entity, Prop_Data, "m_iName", oldEntName, sizeof(oldEntName));
		
		char strName[128], strClass[64];
		GetEntityClassname(entity, strClass, sizeof(strClass));
		Format(strName, sizeof(strName), "%s%i", strClass, EntIndexToEntRef(entity));
		DispatchKeyValue(entity, "targetname", strName);
		DispatchKeyValue(ent, "target", strName);
		
		DispatchKeyValue(ent, "Mode", "0");
		
		if (GetPhysGunWorldModelSkin(client))
		{
			DispatchKeyValue(ent, "GlowColor", "0 210 255 255"); 
		}
		else
		{
			DispatchKeyValue(ent, "GlowColor", "255 135 20 255"); 
		}
		
		DispatchSpawn(ent);

		AcceptEntityInput(ent, "Enable");
		
		SetEntPropString(entity, Prop_Data, "m_iName", oldEntName);

		if (ent > 0 && ent < sizeof(g_iBeamOwner))
		{
			g_iBeamOwner[ent] = client;
			SDKHook(ent, SDKHook_SetTransmit, Hook_OutlineTransmit);
		}
		
		return ent;
	}
	
	return -1;
}

int CreateGlow(int client)
{
	int ent = CreateEntityByName("light_dynamic");
	if(IsValidEntity(ent))
	{
		SetVariantString("300");
		AcceptEntityInput(ent, "distance");
		
		SetVariantString("4");
		AcceptEntityInput(ent, "brightness");
		
		int color = GetPhysGunWorldModelSkin(client);
		char strColor[32];
		Format(strColor, sizeof(strColor), "%i %i %i %i", g_iPhysicsGunColor[color][0], g_iPhysicsGunColor[color][1], g_iPhysicsGunColor[color][2], g_iPhysicsGunColor[color][3]);
		SetVariantString(strColor);
		AcceptEntityInput(ent, "color");

		DispatchSpawn(ent);
		
		float fpos[3];
		GetClientEyePosition(client, fpos);
		fpos[2] -= 30.0;
		TeleportEntity(ent, fpos, NULL_VECTOR, NULL_VECTOR);
		
		SetVariantString("!activator");
		AcceptEntityInput(ent, "SetParent", client);
		
		AcceptEntityInput(ent, "turnon", client, client);

		return ent;
	}
	
	return -1;
}

stock int Duplicator(int iEntity)
{
	//Get Value
	float fOrigin[3], fAngles[3];
	char szModel[128], szName[128], szClass[32];
	int iRed, iGreen, iBlue, iAlpha;
	
	GetEntityClassname(iEntity, szClass, sizeof(szClass));
	
	if (StrEqual(szClass, "prop_dynamic"))
	{
		szClass = "prop_dynamic_override";
	}
	else if (StrEqual(szClass, "prop_physics"))
	{
		szClass = "prop_physics_override";
	}
	
	if (!g_cvbFullDuplicate.BoolValue)
	{
		szClass = "prop_dynamic_override";
	}
	
	GetEntPropString(iEntity, Prop_Data, "m_ModelName", szModel, sizeof(szModel));
	GetEntPropVector(iEntity, Prop_Send, "m_vecOrigin", fOrigin);
	GetEntPropVector(iEntity, Prop_Data, "m_angRotation", fAngles);
	GetEntityRenderColor(iEntity, iRed, iGreen, iBlue, iAlpha);
	GetEntPropString(iEntity, Prop_Data, "m_iName", szName, sizeof(szName));
	
	int iNewEntity = CreateEntityByName(szClass);
	if (iNewEntity > MaxClients && IsValidEntity(iNewEntity))
	{
		SetEntProp(iNewEntity, Prop_Send, "m_nSolidType", 6);
		SetEntProp(iNewEntity, Prop_Data, "m_nSolidType", 6);

		if (!IsModelPrecached(szModel))
		{
			PrecacheModel(szModel);
		}

		SetEntityModel(iNewEntity, szModel);
		TeleportEntity(iNewEntity, fOrigin, fAngles, NULL_VECTOR);
		DispatchSpawn(iNewEntity);
		SetEntData(iNewEntity, FindSendPropInfo("CBaseEntity", "m_CollisionGroup"), GetEntProp(iEntity, Prop_Data, "m_CollisionGroup", 4), 4, true);
		SetEntPropFloat(iNewEntity, Prop_Send, "m_flModelScale", GetEntPropFloat(iEntity, Prop_Send, "m_flModelScale"));
		(iAlpha < 255) ? SetEntityRenderMode(iNewEntity, RENDER_TRANSCOLOR) : SetEntityRenderMode(iNewEntity, RENDER_NORMAL);
		SetEntityRenderColor(iNewEntity, iRed, iGreen, iBlue, iAlpha);
		SetEntityRenderFx(iNewEntity, GetEntityRenderFx(iEntity));
		SetEntProp(iNewEntity, Prop_Send, "m_nSkin", GetEntProp(iEntity, Prop_Send, "m_nSkin"));
		SetEntPropString(iNewEntity, Prop_Data, "m_iName", szName);
		SetEntProp(iNewEntity, Prop_Send, "m_nSequence", GetEntProp(iEntity, Prop_Send, "m_nSequence"));
		SetEntPropFloat(iNewEntity, Prop_Send, "m_flPlaybackRate", GetEntPropFloat(iEntity, Prop_Send, "m_flPlaybackRate"));
		
		return iNewEntity;
	}
	
	return -1;
}

stock void ClientSettings(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	#pragma unused vel, angles, mouse
	int iViewModel = GetEntPropEnt(client, Prop_Send, "m_hViewModel");
	bool bHolding = IsHoldingPhysicsGun(client) && Build_AllowToUse(client) && !Build_IsBlacklisted(client);
	if (bHolding && EntRefToEntIndex(g_iClientVMRef[client]) == INVALID_ENT_REFERENCE)
	{
		//Hide Original viewmodel
		if (IsValidEntity(iViewModel))
		{
			SetEntProp(iViewModel, Prop_Send, "m_fEffects", GetEntProp(iViewModel, Prop_Send, "m_fEffects") | EF_NODRAW);
		}
		 
		//Create client physics gun viewmodel
		g_iClientVMRef[client] = EntIndexToEntRef(CreateVM(client, g_iPhysicsGunVM[GetPhysGunWorldModelSkin(client)]));
		
		int iTFViewModel = EntRefToEntIndex(g_iClientVMRef[client]);
		if (IsValidEntity(iTFViewModel))
		{
			SetEntProp(iTFViewModel, Prop_Send, "m_nSequence", view_as<PhysicsGunSequence>(DRAW));
			SetEntPropFloat(iTFViewModel, Prop_Send, "m_flPlaybackRate", 2.0);
			
			CreateTimer(1.0, ResetPhysGunPlaybackRate, client, TIMER_FLAG_NO_MAPCHANGE);
		}
	}
	//Remove client physics gun viewmodel
	else if (!bHolding && EntRefToEntIndex(g_iClientVMRef[client]) != INVALID_ENT_REFERENCE)
	{
		SafeRemoveVMWearable(client, EntRefToEntIndex(g_iClientVMRef[client]));
		g_iClientVMRef[client] = INVALID_ENT_REFERENCE;
		if (IsValidEntity(iViewModel) && !IsClientInVehicle(client))
		{
			SetEntProp(iViewModel, Prop_Send, "m_fEffects", GetEntProp(iViewModel, Prop_Send, "m_fEffects") & ~EF_NODRAW);
		}
	}

	if (!bHolding && g_bWasHoldingPhysGun[client])
	{
		ClearSyncHud(client, g_hSyncHints);
		g_bIN_ATTACK[client] = false;
		g_bIN_ATTACK2[client] = false;
		g_bIN_ATTACK3[client] = false;
	}
	g_bWasHoldingPhysGun[client] = bHolding;
	
	if (bHolding)
	{
		int iTFViewModel = EntRefToEntIndex(g_iClientVMRef[client]);
		
		if (buttons & IN_ATTACK)
		{
			if (IsValidEntity(iTFViewModel))
			{
				if (!g_bIN_ATTACK[client])
				{
					g_bIN_ATTACK[client] = true;
					
					SetEntProp(iTFViewModel, Prop_Send, "m_nSequence", view_as<PhysicsGunSequence>(FIRE));
					SetEntPropFloat(iTFViewModel, Prop_Send, "m_flPlaybackRate", 1.5);
				}
			}
		}
		else
		{
			if (IsValidEntity(iTFViewModel))
			{
				if (g_bIN_ATTACK[client])
				{
					SetEntProp(iTFViewModel, Prop_Send, "m_nSequence", view_as<PhysicsGunSequence>(IDLE));
					SetEntPropFloat(iTFViewModel, Prop_Send, "m_flPlaybackRate", 0.0);
				}
			}
			
			g_bIN_ATTACK[client] = false;
		}
	}
	
	if (bHolding && (buttons & IN_ATTACK))
	{
		//Block weapon switch (hook once instead of stacking every tick)
		if (!g_bHookedWeaponSwitch[client])
		{
			SDKHook(client, SDKHook_WeaponCanSwitchTo, BlockWeaponSwitch);
			g_bHookedWeaponSwitch[client] = true;
		}
		SetEntProp(client, Prop_Send, "m_iHideHUD", GetEntProp(client, Prop_Send, "m_iHideHUD") | HIDEHUD_WEAPONSELECTION);	
		
		//Fix client eyes angles
		int EntityFlags = GetEntityFlags(client);
		
		if (buttons & IN_RELOAD || buttons & IN_ATTACK2 || buttons & IN_ATTACK3)
		{
			if(!(EntityFlags & FL_FROZEN))
			{
				SetEntityFlags(client, EntityFlags | FL_FROZEN);
				g_bPhysGunFrozeClient[client] = true;
			}
		}
		else if (g_bPhysGunFrozeClient[client])
		{
			if(EntityFlags & FL_FROZEN)
			{
				SetEntityFlags(client, EntityFlags & ~FL_FROZEN);
			}
			g_bPhysGunFrozeClient[client] = false;
		}
	}
	//Reset all
	else
	{
		if (g_bHookedWeaponSwitch[client])
		{
			SDKUnhook(client, SDKHook_WeaponCanSwitchTo, BlockWeaponSwitch);
			g_bHookedWeaponSwitch[client] = false;
		}
		
		int iHideHUD = GetEntProp(client, Prop_Send, "m_iHideHUD");
		if(iHideHUD & HIDEHUD_WEAPONSELECTION)
		{
			SetEntProp(client, Prop_Send, "m_iHideHUD", iHideHUD & ~HIDEHUD_WEAPONSELECTION);
		}
		
		if (g_bPhysGunFrozeClient[client])
		{
			int EntityFlags = GetEntityFlags(client);
			if(EntityFlags & FL_FROZEN)
			{
				SetEntityFlags(client, EntityFlags & ~FL_FROZEN);
			}
			g_bPhysGunFrozeClient[client] = false;
		}
	}
}

public Action ResetPhysGunPlaybackRate(Handle timer, int client)
{
	int iTFViewModel = EntRefToEntIndex(g_iClientVMRef[client]);
	if (IsValidEntity(iTFViewModel))
	{
		SetEntProp(iTFViewModel, Prop_Send, "m_nSequence", view_as<PhysicsGunSequence>(IDLE));
		SetEntPropFloat(iTFViewModel, Prop_Send, "m_flPlaybackRate", 0.0);
	}
	return Plugin_Continue;
}

stock void PhysGunSettings(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	#pragma unused vel, angles, mouse
	float fPrintAngle[3];
	
	//Enter when client is holding physics gun and mouse1
	if (IsHoldingPhysicsGun(client) && (buttons & IN_ATTACK))
	{
		ConVar cvSboxEnable = FindConVar("sbox_enable");
		if (cvSboxEnable != null && cvSboxEnable.IntValue < 2 && (cvSboxEnable.IntValue == 0 || !CheckCommandAccess(client, "sm_sbox_admin", ADMFLAG_ROOT, true)))
		{
			return;
		}
		int iEntity = EntRefToEntIndex(g_iGrabEntityRef[client]);
		if (iEntity != INVALID_ENT_REFERENCE && IsEntityVehicle(iEntity) && GetEntPropEnt(iEntity, Prop_Data, "m_hPlayer") != -1)
		{
			// Someone entered the vehicle we were holding — release immediately
			AcceptEntityInput(iEntity, "ClearParent");
			g_iGrabEntityRef[client] = INVALID_ENT_REFERENCE;
			iEntity = INVALID_ENT_REFERENCE;
		}
		if (iEntity == INVALID_ENT_REFERENCE)
		{
			//Set Grab Distance to MAX if not grabbing prop
			g_fGrabDistance[client] = MAX_TRACE_DISTANCE;
		}
		
		float fAimpos[3];
		fAimpos = GetPointAimPosition(GetClientEyePositionEx(client), GetClientEyeAnglesEx(client), g_fGrabDistance[client], client);
		
		//Get datas after GetPointAimPosition
		int iGrabPoint = EntRefToEntIndex(g_iGrabPointRef[client]);
		int iAimEntity = EntRefToEntIndex(g_iAimingEntityRef[client]);
		
		//Enter once when client grab a prop
		if (iAimEntity != INVALID_ENT_REFERENCE && iEntity == INVALID_ENT_REFERENCE && iGrabPoint != INVALID_ENT_REFERENCE)
		{
			//Save the aimming entity to grabbing entity
			g_iGrabEntityRef[client] = g_iAimingEntityRef[client];
			
			//Set the aimming entity to grabbing entity
			iEntity = iAimEntity;
			
			//Set Grab Point position and angle
			if (g_bPhysGunMode[client])
			{
				TeleportEntity(iGrabPoint, fAimpos, GetAngleYOnly(angles), NULL_VECTOR);
			}
			else
			{
				float fAngles[3];
				GetEntPropVector(iEntity, Prop_Data, "m_angRotation", fAngles);
				
				TeleportEntity(iGrabPoint, fAimpos, fAngles, NULL_VECTOR);
			}
			
			//Set entity velocity to 0
			char szClass[32];
			GetEdictClassname(iEntity, szClass, sizeof(szClass));
			g_bRestorePhysMotion[client] = false;
			if(StrEqual(szClass, "prop_physics") || StrEqual(szClass, "prop_physics_override") || StrEqual(szClass, "tf_dropped_weapon") || (iEntity > 0 && iEntity <= MaxClients))
			{
				TeleportEntity(iEntity, NULL_VECTOR, NULL_VECTOR, ZERO_VECTOR);

				if (StrContains(szClass, "prop_physics", false) == 0 && Phys_IsPhysicsObject(iEntity))
				{
					g_bRestorePhysMotion[client] = Phys_IsGravityEnabled(iEntity);
					AcceptEntityInput(iEntity, "DisableMotion");
					Phys_EnableMotion(iEntity, false);
				}

				if(iEntity > 0 && iEntity <= MaxClients && IsClientInGame(iEntity) && IsPlayerAlive(iEntity))
				{
					g_mtOriginal[iEntity] = GetEntityMoveType(iEntity);
					SetEntityMoveType(iEntity, MOVETYPE_NONE);
				}
			}
			
			//Set entity Outline (only when toggled on by player)
			int iGrabOutline = EntRefToEntIndex(g_iGrabOutlineRef[client]);
			if (IsValidEntity(iGrabOutline))
			{
				AcceptEntityInput(iGrabOutline, "Kill");
			}
			g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
			
			if (g_bPropOutline[client])
			{
				iGrabOutline = CreateOutline(client, iEntity);
				if (IsValidEntity(iGrabOutline))
				{
					g_iGrabOutlineRef[client] = EntIndexToEntRef(iGrabOutline);
				}
			}
			
			//Set physgun dynamic light (disabled by default so it doesn't light up nearby map geometry)
			int iGrabGlow = EntRefToEntIndex(g_iGrabGlowRef[client]); 
			if (g_cvbGrabLight.BoolValue && iGrabGlow == INVALID_ENT_REFERENCE)
			{
				g_iGrabGlowRef[client] = EntIndexToEntRef(CreateGlow(client));
			}
			
			//Set Grab Distance
			g_fGrabDistance[client] = GetVectorDistance(GetClientEyePositionEx(client), fAimpos);
			
			//Initialize smoothed grab position (for GMod/HL2 curved beam & smooth movement)
			g_fSmoothedGrabPos[client] = fAimpos;
			g_fLastPhysTick[client] = GetGameTime();
			g_fNextGizmoTime[client] = 0.0;
			
			//Set Entity Position (For throwing prop physics)
			g_fEntityPos[client] = fAimpos;
			
			//Set grabbing entity parent to grabbing point
			SetVariantString("!activator");
			AcceptEntityInput(iEntity, "SetParent", iGrabPoint);

			// 0-edict TempEnt grab impact burst (energy splash + team ring + brief local dlight)
			TE_PhysGrabBurst(client, fAimpos);
		}

		//When the player grabbing prop
		else if (iEntity != INVALID_ENT_REFERENCE && iGrabPoint != INVALID_ENT_REFERENCE)
		{
			float now = GetGameTime();
			float dt = now - g_fLastPhysTick[client];
			g_fLastPhysTick[client] = now;
			if (dt < 0.001) dt = 0.001;
			if (dt > 0.1) dt = 0.1;
			float lerp = 1.0 - Pow(2.7182818, -15.0 * dt);
			g_fSmoothedGrabPos[client][0] += (fAimpos[0] - g_fSmoothedGrabPos[client][0]) * lerp;
			g_fSmoothedGrabPos[client][1] += (fAimpos[1] - g_fSmoothedGrabPos[client][1]) * lerp;
			g_fSmoothedGrabPos[client][2] += (fAimpos[2] - g_fSmoothedGrabPos[client][2]) * lerp;
			TeleportEntity(iGrabPoint, g_fSmoothedGrabPos[client], NULL_VECTOR, NULL_VECTOR);
			
			if (buttons & IN_RELOAD || buttons & IN_ATTACK2 || buttons & IN_ATTACK3)
			{
				//Rotate + Push and pull
				if (buttons & IN_RELOAD)
				{
					float fAngle[3];
					GetEntPropVector(iGrabPoint, Prop_Send, "m_angRotation", fAngle);
					
					//Rotate in 45'
					if (buttons & IN_DUCK) 
					{
						if (g_fRotateCD[client] <= GetGameTime())
						{
							if (g_bPhysGunMode[client])
							{
								//Get the magnitude
								int mousex = (mouse[0] < 0) ? mouse[0] * -1 : mouse[0];
								int mousey = (mouse[1] < 0) ? mouse[1] * -1 : mouse[1];
								
								//Rotate in GMOD mode
								if (mousex > mousey && mousex > 5)
								{
									(mouse[0] > 0) ? (fAngle[1] += 45.0) : (fAngle[1] -= 45.0);
									
									g_fRotateCD[client] = GetGameTime() + 0.5;
								}
								else if (mousey > mousex && mousey > 5)
								{
									(mouse[1] > 0) ? (fAngle[0] -= 45.0) : (fAngle[0] += 45.0);
									
									g_fRotateCD[client] = GetGameTime() + 0.5;
								}
							}
							else
							{
								//Get the magnitude
								int mousex = (mouse[0] < 0) ? mouse[0] * -1 : mouse[0];
								int mousey = (mouse[1] < 0) ? mouse[1] * -1 : mouse[1];
								
								//Rotate Z
								if (buttons & IN_ATTACK3)
								{
									if(mouse[1] < 0)		fAngle[2] -= 45.0; //left
									else if(mouse[1] > 0)	fAngle[2] += 45.0; //right
									
									SetAdjustedAngleZ(fAngle);

									g_fRotateCD[client] = GetGameTime() + 0.25;
								}
								//Rotate XY
								else
								{
									if (mousex > mousey && mousex > 5)
									{
										if(mouse[0] < 0)		fAngle[1] -= 45.0; //left
										else if(mouse[0] > 0)	fAngle[1] += 45.0; //right
										
										SetAdjustedAngleY(fAngle);
	
										g_fRotateCD[client] = GetGameTime() + 0.5;
									}
									else if (mousey > mousex && mousey > 5)
									{
										if(mouse[1] < 0) fAngle[0] -= 45.0; //Up
										else if(mouse[1] > 0) fAngle[0] += 45.0; //Down
										
										SetAdjustedAngleX(fAngle);
										
										g_fRotateCD[client] = GetGameTime() + 0.5;
									}
								}
								
								//Rotate left
								if (buttons & IN_MOVELEFT && !(buttons & IN_MOVERIGHT))
								{
									fAngle[1] -= 45.0;
									
									SetAdjustedAngleY(fAngle);
									
									g_fRotateCD[client] = GetGameTime() + 0.5;
								}
								//Rotate right
								else if (buttons & IN_MOVERIGHT && !(buttons & IN_MOVELEFT))
								{
									fAngle[1] += 45.0;
									
									SetAdjustedAngleY(fAngle);

									g_fRotateCD[client] = GetGameTime() + 0.5;
								}
							}							
						}
					}
					//Normal rotation
					else
					{
						//Rotate Left
						if (buttons & IN_MOVELEFT && !(buttons & IN_MOVERIGHT))
						{
							fAngle[1] -= 1.0;
						}
						//Rotate Right
						else if (buttons & IN_MOVERIGHT && !(buttons & IN_MOVELEFT))
						{
							fAngle[1] += 1.0;
						}
						
						//Rotate Z
						if (!g_bPhysGunMode[client] && buttons & IN_ATTACK3)
						{
							fAngle[2] -= float(mouse[1]) / 6.0;
						}
						//Rotate XY
						else
						{
							fAngle[0] -= float(mouse[1]) / 6.0;
							fAngle[1] += float(mouse[0]) / 6.0;
						}
					}
					
					AnglesNormalize(fAngle);
					
					if (g_bPhysGunMode[client])
					{
						//Set Grab point angles
						DispatchKeyValueVector(iGrabPoint, "angles", fAngle);
						
						//Unstick
						AcceptEntityInput(iEntity, "ClearParent");
						
						//Get angles after ClearParent
						GetEntPropVector(iEntity, Prop_Send, "m_angRotation", fPrintAngle);
						
						//Reset angles
						DispatchKeyValueVector(iGrabPoint, "angles", GetAngleYOnly(angles));
						
						//Stick
						SetVariantString("!activator");
						AcceptEntityInput(iEntity, "SetParent", iGrabPoint);
					}
					else
					{
						//Set Grab point angles
						DispatchKeyValueVector(iGrabPoint, "angles", fAngle);
						
						//Get Grab point angles
						GetEntPropVector(iGrabPoint, Prop_Send, "m_angRotation", fPrintAngle);
					}
					
					//Push and pull
					if(buttons & IN_FORWARD)
					{
						g_fGrabDistance[client] += 1.0;
					}				
					if(buttons & IN_BACK)
					{
						g_fGrabDistance[client] -= 1.0;
						
						if (g_fGrabDistance[client] < 50.0)
						{
							g_fGrabDistance[client] = 50.0;
						}
					}
				}
				//Freeze unfreeze
				else if (buttons & IN_ATTACK2)
				{

				if (!g_bIN_ATTACK2[client])
					{
						g_bIN_ATTACK2[client] = true;

						char strClassnameFreezeUnfreeze[64];
						GetEntityClassname(iEntity, strClassnameFreezeUnfreeze, sizeof(strClassnameFreezeUnfreeze));
						if(StrEqual(strClassnameFreezeUnfreeze, "player"))
						{
							//freeze players
							if (GetEntProp(iEntity, Prop_Send, "m_fFlags") & FL_FROZEN)
							{
								SetEntProp(iEntity, Prop_Send, "m_fFlags", GetEntProp(iEntity, Prop_Send, "m_fFlags") & ~FL_FROZEN);
							}
							else
							{
								SetEntProp(iEntity, Prop_Send, "m_fFlags", GetEntProp(iEntity, Prop_Send, "m_fFlags") | FL_FROZEN);
							}
						}
						else if (Phys_IsPhysicsObject(iEntity))
						{
							if (Phys_IsGravityEnabled(iEntity))
							{
								if (Build_GetCurrentProps(client) < g_iCvarClPropLimit)
								{
									Build_RemoveFromPropCount(client, true);
									Build_AddToPropCount(client, false);
									Phys_EnableCollisions(iEntity, false);
									Phys_EnableGravity(iEntity, false);
									Phys_EnableDrag(iEntity, false);
									Phys_EnableMotion(iEntity, false);
									AcceptEntityInput(iEntity, "DisableMotion");
									g_bRestorePhysMotion[client] = false;
									TE_PhysFreezeBurst(client, g_fSmoothedGrabPos[client], true);
								}
							}
							else
							{
								ConVar cvPhys = FindConVar("sbox_enablephysprops");
								bool bCanUnfreeze = Build_IsAdmin(client) || (cvPhys != null && cvPhys.BoolValue && Build_GetCurrentPhysProps(client) < g_iCvarClPhysLimit);
								if (bCanUnfreeze)
								{
									Build_RemoveFromPropCount(client, false);
									Build_AddToPropCount(client, true);
									SetEntityMoveType(iEntity, MOVETYPE_VPHYSICS);
									Phys_EnableCollisions(iEntity, true);
									Phys_EnableGravity(iEntity, true);
									Phys_EnableDrag(iEntity, true);
									// Keep motion disabled while still parented to the physgun; re-enable smoothly on release
									g_bRestorePhysMotion[client] = true;
									TE_PhysFreezeBurst(client, g_fSmoothedGrabPos[client], false);
								}
							}
						}
					
						EmitSoundToClient(client, SOUND_MODE);
					}

				}
				//Push and pull
				else if (buttons & IN_ATTACK3)
				{
					g_fGrabDistance[client] -= mouse[1] / 2.0;
					
					if (g_fGrabDistance[client] < 50.0)
					{
						g_fGrabDistance[client] = 50.0;
					}
				}
			}
			else
			{
				//Set GrabPoint face the same direction to client
				if (g_bPhysGunMode[client])
				{
					DispatchKeyValueVector(iGrabPoint, "angles", GetAngleYOnly(angles));
				}
			}
		}
		
		//Set beam
		if (iGrabPoint == INVALID_ENT_REFERENCE)
		{
			//Create Grab Point
			g_iGrabPointRef[client] = EntIndexToEntRef(CreateGrabPoint());
		}
		else
		{
			bool bGrabbing = (iEntity != INVALID_ENT_REFERENCE);
			float fBeamEnd[3];
			if (bGrabbing)
			{
				fBeamEnd = g_fSmoothedGrabPos[client];
			}
			else
			{
				fBeamEnd = fAimpos;
				g_fSmoothedGrabPos[client] = fAimpos;
				//Teleport Grab Point to current beam tip when not holding a prop
				TeleportEntity(iGrabPoint, fBeamEnd, NULL_VECTOR, NULL_VECTOR);
			}
			
			//Set beam (persistent client-interpolated CBeam entities — zero lag/jitter)
			int clientvm = EntRefToEntIndex(g_iClientVMRef[client]);	
			if (clientvm != INVALID_ENT_REFERENCE)
			{
				UpdatePhysBeam(client, clientvm, iGrabPoint, bGrabbing, fBeamEnd);
			}

			// Client-only CAD wireframe + RGB orientation axes while rotating (holding R)
			if (bGrabbing && (buttons & IN_RELOAD) && iEntity > MaxClients && IsValidEntity(iEntity))
			{
				float curOrigin[3], curAng[3];
				GetEntPropVector(iEntity, Prop_Data, "m_vecAbsOrigin", curOrigin);
				GetEntPropVector(iEntity, Prop_Data, "m_angAbsRotation", curAng);

				bool bMoving = (GetVectorDistance(curOrigin, g_fLastGizmoPos[client], true) > 0.25)
					|| (FloatAbs(curAng[0] - g_fLastGizmoAng[client][0]) > 0.15)
					|| (FloatAbs(curAng[1] - g_fLastGizmoAng[client][1]) > 0.15)
					|| (FloatAbs(curAng[2] - g_fLastGizmoAng[client][2]) > 0.15);

				float nowG = GetGameTime();
				if (nowG >= g_fNextGizmoTime[client] || (bMoving && nowG >= g_fNextGizmoTime[client] - 0.055))
				{
					g_fNextGizmoTime[client] = nowG + (bMoving ? 0.03 : 0.085);
					g_fLastGizmoPos[client] = curOrigin;
					g_fLastGizmoAng[client] = curAng;
					TE_DrawPropCADGizmo(client, iEntity, true, bMoving);
				}
			}
			else
			{
				g_fNextGizmoTime[client] = 0.0;
			}
			
			//Set Entity Position (For throwing prop physics)
			g_oldfEntityPos[client] = g_fEntityPos[client];
			g_fEntityPos[client] = fBeamEnd;
		}
	}
	//Enter when client is not holding physics gun or release prop
	else
	{
		if (g_bBeamActive[client])
		{
			KillClientPhysBeams(client);
		}

		int entity = EntRefToEntIndex(g_iGrabEntityRef[client]);
		if(entity != INVALID_ENT_REFERENCE)
		{
			//Unstick
			AcceptEntityInput(entity, "ClearParent");

			// Re-enable physics motion if this prop was unfrozen before/during grab
			if (g_bRestorePhysMotion[client] && Phys_IsPhysicsObject(entity))
			{
				AcceptEntityInput(entity, "EnableMotion");
				Phys_EnableMotion(entity, true);
				Phys_Wake(entity);
			}
			g_bRestorePhysMotion[client] = false;
			
			//Apply velocity
			char szClass[32];
			GetEdictClassname(entity, szClass, sizeof(szClass));
			if(StrEqual(szClass, "prop_physics") || StrEqual(szClass, "prop_physics_override") || StrEqual(szClass, "tf_dropped_weapon") || (entity > 0 && entity <= MaxClients))
			{
				if(entity > 0 && entity <= MaxClients && IsClientInGame(entity) && IsPlayerAlive(entity))
				{
					SetEntityMoveType(entity, g_mtOriginal[entity]);
				}

				float vector[3];
				MakeVectorFromPoints(g_oldfEntityPos[client], g_fEntityPos[client], vector);
				ScaleVector(vector, 30.0);

				// Clamp throw speed so fast mouse flicks never clip props through walls or out of the map
				float throwSpd = GetVectorLength(vector);
				if (throwSpd > 1350.0)
				{
					ScaleVector(vector, 1350.0 / throwSpd);
					throwSpd = 1350.0;
				}
				
				TeleportEntity(entity, NULL_VECTOR, NULL_VECTOR, vector);

				// Impart natural speed-scaled Havok tumble when throwing unfrozen physics props
				if (throwSpd > 180.0 && StrContains(szClass, "prop_physics", false) == 0 && Phys_IsPhysicsObject(entity) && Phys_IsMotionEnabled(entity))
				{
					float spinScale = throwSpd * 0.18;
					if (spinScale > 260.0) spinScale = 260.0;
					char spinCode[128];
					FormatEx(spinCode, sizeof(spinCode), "self.ApplyLocalAngularVelocityImpulse(Vector(%.1f, %.1f, %.1f))",
						GetRandomFloat(-spinScale, spinScale), GetRandomFloat(-spinScale, spinScale), GetRandomFloat(-spinScale * 0.6, spinScale * 0.6));
					SetVariantString(spinCode);
					AcceptEntityInput(entity, "RunScriptCode");
				}
			}

			if (Phys_IsPhysicsObject(entity) && Phys_IsMotionEnabled(entity))
			{
				Phys_Wake(entity);
			}
			
			//Set client grabbing null
			g_iGrabEntityRef[client] = INVALID_ENT_REFERENCE;
		}
		
		//Kill Grab Outline
		int iGrabOutline = EntRefToEntIndex(g_iGrabOutlineRef[client]);
		if (iGrabOutline != INVALID_ENT_REFERENCE)
		{
			AcceptEntityInput(iGrabOutline, "Kill");
			g_iGrabOutlineRef[client] = INVALID_ENT_REFERENCE;
		}
		
		//Kill Grab Glow
		int iGrabGlow = EntRefToEntIndex(g_iGrabGlowRef[client]);
		if (iGrabGlow != INVALID_ENT_REFERENCE)
		{
			AcceptEntityInput(iGrabGlow, "Kill");
			g_iGrabGlowRef[client] = INVALID_ENT_REFERENCE;
		}
	}
	 
	if (IsHoldingPhysicsGun(client))
	{
		//Toggle PhysGun Mode (false: tf2, true: gmod)
		if (!(buttons & IN_ATTACK))
		{
			if (buttons & IN_ATTACK2)
			{
				if (!g_bIN_ATTACK2[client])
				{
					g_bIN_ATTACK2[client] = true;
					
					g_bPhysGunMode[client] = !g_bPhysGunMode[client];
					
					EmitSoundToClient(client, SOUND_MODE);
				}
			}
			else
			{
				g_bIN_ATTACK2[client] = false;
			}
		}
		
		//Physgun Hints
		if (!(buttons & IN_SCORE))
		{
			char strMode[50], strHints[256];
			strMode = (g_bPhysGunMode[client]) ? "Garry's Mod" : "TF2Sandbox";
			
			int color = GetPhysGunWorldModelSkin(client);
			SetHudTextParams(0.73, 0.43, 0.1, g_iPhysicsGunColor[color][0], g_iPhysicsGunColor[color][1], g_iPhysicsGunColor[color][2], g_iPhysicsGunColor[color][3], 0, 0.0, 0.0, 0.0);
			
			int iEntity = EntRefToEntIndex(g_iGrabEntityRef[client]);
			if (iEntity != INVALID_ENT_REFERENCE)
			{
				if (buttons & IN_RELOAD)
				{
					if (g_bShowHints[client])
					{
						Format(strHints, sizeof(strHints), "\n\n[W] Push\n[S] Pull\n[A] Rotate\n[D] Rotate%s", (g_bPhysGunMode[client]) ? "" : "\n[MOUSE3] Rotate Z-axis");
					}
					
					ShowSyncHudText(client, g_hSyncHints, "MODE: %s\n\nAngles: %i %i %i%s", strMode, RoundFloat(fPrintAngle[0]), RoundFloat(fPrintAngle[1]), RoundFloat(fPrintAngle[2]), strHints);
				}
				else
				{
					char strClassname[64];
					GetEntityClassname(iEntity, strClassname, sizeof(strClassname));
					if(StrEqual(strClassname, "player"))
					{
						char strUserNamePhys[128];
						strUserNamePhys = "Unknown";
						if (iEntity > 0 && iEntity <= MaxClients && IsClientInGame(iEntity))
						{
							GetClientName(iEntity, strUserNamePhys, sizeof(strUserNamePhys));
						}

						int r, g, b, a;
						GetEntityRenderColor(iEntity, r, g, b, a);
						
						char strUserName[64];
						strUserName = "Unknown";
						
						int owner = Build_ReturnEntityOwner(iEntity);
						if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
						{
							GetClientName(owner, strUserName, sizeof(strUserName));
						}
						
						if (g_bShowHints[client])
						{
							Format(strHints, sizeof(strHints), "\n\n[MOUSE2] Freeze/Unfreeze\n[MOUSE3] Pull/Push\n[R] Rotate");
						}
						
						ShowSyncHudText(client, g_hSyncHints, "MODE: %s\n\nPlayer: %s%s", strMode, strUserNamePhys, strHints);
					}
					else
					{
						int r, g, b, a;
						GetEntityRenderColor(iEntity, r, g, b, a);
						
						char strUserName[64];
						strUserName = "Unknown";
						
						int owner = Build_ReturnEntityOwner(iEntity);
						if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
						{
							GetClientName(owner, strUserName, sizeof(strUserName));
						}
						
						if (g_bShowHints[client])
						{
							Format(strHints, sizeof(strHints), "\n\n[MOUSE2] Freeze/Unfreeze\n[MOUSE3] Pull/Push\n[R] Rotate");
						}
						
						ShowSyncHudText(client, g_hSyncHints, "MODE: %s\n\nObject: %s\nColor: %i %i %i %i\nName: %s\nOwner: %s%s", strMode, strClassname, r, g, b, a, GetEntityName(iEntity), strUserName, strHints);
					}
				}
			}
			else
			{
				//Toggle Show Hints
				if (buttons & IN_ATTACK3)
				{
					if (!g_bIN_ATTACK3[client])
					{
						g_bShowHints[client] = !g_bShowHints[client];
					}
					
					g_bIN_ATTACK3[client] = true;
				}
				else
				{
					g_bIN_ATTACK3[client] = false;
				}
				
				strHints = (g_bShowHints[client]) ? "[MOUSE1] Grab\n[MOUSE2] Change Mode\n[MOUSE3] Hide Hints" : "[MOUSE3] Show Hints";
				
				ShowSyncHudText(client, g_hSyncHints, "MODE: %s\n\n%s", strMode, strHints);
			}
		}
	}
}

char[] GetEntityName(int entity)
{
	char strName[128];
	GetEntPropString(entity, Prop_Data, "m_iName", strName, sizeof(strName));
	ReplaceString(strName, sizeof(strName), "\n", "");

	return strName;
}

int GetPhysGunWorldModelSkin(int client)
{
	int weapon = GetPlayerWeaponSlot(client, WEAPON_SLOT);
	if (weapon <= MaxClients || !IsValidEntity(weapon))
		return 1;
	return (GetEntProp(weapon, Prop_Send, "m_nSkin") == 0) ? 0 : 1;
}

int[] GetPhysGunColor(int client)
{
	int color = GetPhysGunWorldModelSkin(client);
	int acolor[4];
	acolor[0] = g_iPhysicsGunColor[color][0];
	acolor[1] = g_iPhysicsGunColor[color][1];
	acolor[2] = g_iPhysicsGunColor[color][2];
	acolor[3] = g_iPhysicsGunColor[color][3];
	
	return acolor;
}

void SetAdjustedAngleX(float fAngle[3])
{
	AnglesNormalize(fAngle);
	
	if(0.0 < fAngle[0] && fAngle[0] < 45.0)				fAngle[0] = 0.0;
	else if(45.0 < fAngle[0] && fAngle[0] < 90.0)		fAngle[0] = 45.0;
	else if(90.0 < fAngle[0] && fAngle[0] < 135.0)		fAngle[0] = 90.0;
	else if(135.0 < fAngle[0] && fAngle[0] < 180.0)		fAngle[0] = 135.0;
	else if(180.0 < fAngle[0] && fAngle[0] < 225.0)		fAngle[0] = 180.0;
	else if(225.0 < fAngle[0] && fAngle[0] < 270.0)		fAngle[0] = 225.0;
	else if(0.0 > fAngle[0] && fAngle[0] > -45.0)		fAngle[0] = -45.0;
	else if(-45.0 > fAngle[0] && fAngle[0] > -90.0)		fAngle[0] = -90.0;
}

void SetAdjustedAngleY(float fAngle[3])
{
	AnglesNormalize(fAngle);
	
	if(0.0 < fAngle[1] && fAngle[1] < 45.0)				fAngle[1] = 0.0;
	else if(45.0 < fAngle[1] && fAngle[1] < 90.0)		fAngle[1] = 45.0;
	else if(90.0 < fAngle[1] && fAngle[1] < 135.0)		fAngle[1] = 90.0;
	else if(135.0 < fAngle[1] && fAngle[1] < 180.0)		fAngle[1] = 135.0;
	else if(0.0 > fAngle[1] && fAngle[1] > -45.0)		fAngle[1] = -45.0;
	else if(-45.0 > fAngle[1] && fAngle[1] > -90.0)		fAngle[1] = -90.0;
	else if(-90.0 > fAngle[1] && fAngle[1] > -135.0)	fAngle[1] = -135.0;
	else if(-135.0 > fAngle[1] && fAngle[1] > -180.0)	fAngle[1] = -180.0;
}

void SetAdjustedAngleZ(float fAngle[3])
{
	AnglesNormalize(fAngle);
	
	if(0.0 < fAngle[2] && fAngle[2] < 45.0)				fAngle[2] = 0.0;
	else if(45.0 < fAngle[2] && fAngle[2] < 90.0)		fAngle[2] = 45.0;
	else if(90.0 < fAngle[2] && fAngle[2] < 135.0)		fAngle[2] = 90.0;
	else if(135.0 < fAngle[2] && fAngle[2] < 180.0)		fAngle[2] = 135.0;
	else if(0.0 > fAngle[2] && fAngle[2] > -45.0)		fAngle[2] = -45.0;
	else if(-45.0 > fAngle[2] && fAngle[2] > -90.0)		fAngle[2] = -90.0;
	else if(-90.0 > fAngle[2] && fAngle[2] > -135.0)	fAngle[2] = -135.0;
	else if(-135.0 > fAngle[2] && fAngle[2] > -180.0)	fAngle[2] = -180.0;
}

void AnglesNormalize(float vAngles[3])
{
	while (vAngles[0] > 89.0) vAngles[0] -= 360.0;
	while (vAngles[0] < -89.0) vAngles[0] += 360.0;
	while (vAngles[1] > 180.0) vAngles[1] -= 360.0;
	while (vAngles[1] < -180.0) vAngles[1] += 360.0;
	while (vAngles[2] > 180.0) vAngles[2] -= 360.0;
	while (vAngles[2] < -180.0) vAngles[2] += 360.0;
}

// =========================================================================
// 0-Edict TempEnt Visual FX & Client-Only CAD Wireframe / Rotation Gizmo
// =========================================================================

void TE_SendToSameDim(int sourceClient)
{
	int clients[MAXPLAYERS];
	int count = 0;
	bool hasDim = LibraryExists("dimensions");
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (hasDim && !Dim_IsSameDimension(sourceClient, i))
			continue;
		clients[count++] = i;
	}
	if (count > 0)
		TE_Send(clients, count);
}

void TE_SendCADLineToClient(int client, const float pA[3], const float pB[3], float width, const int color[4], bool fadeOut = false)
{
	if (g_iLaserSprite <= 0)
		return;

	TE_Start("BeamPoints");
	TE_WriteVector("m_vecStartPoint", pA);
	TE_WriteVector("m_vecEndPoint", pB);
	TE_WriteNum("m_nModelIndex", g_iLaserSprite);
	TE_WriteNum("m_nHaloIndex", 0);
	TE_WriteNum("m_nStartFrame", 0);
	TE_WriteNum("m_nFrameRate", 0);
	TE_WriteFloat("m_fLife", 0.10);
	TE_WriteFloat("m_fWidth", width);
	TE_WriteFloat("m_fEndWidth", width);
	TE_WriteFloat("m_fAmplitude", 0.0);
	TE_WriteNum("r", color[0]);
	TE_WriteNum("g", color[1]);
	TE_WriteNum("b", color[2]);
	TE_WriteNum("a", color[3]);
	TE_WriteNum("m_nSpeed", 0);
	TE_WriteNum("m_nFadeLength", 0);
	TE_WriteNum("m_nFlags", fadeOut ? (FBEAM_SOLID | FBEAM_FADEOUT) : FBEAM_SOLID);
	TE_SendToClient(client);
}

void TE_PhysGrabBurst(int client, const float pos[3])
{
	int color[4];
	color = GetPhysGunColor(client);
	float upDir[3] = { 0.0, 0.0, 1.0 };

	TE_SetupEnergySplash(pos, upDir, false);
	TE_SendToSameDim(client);

	if (g_iModelIndex > 0)
	{
		TE_SetupBeamRingPoint(pos, 4.0, 28.0, g_iModelIndex, g_iHaloIndex, 0, 15, 0.22, 2.5, 0.0, color, 10, FBEAM_FADEOUT);
		TE_SendToSameDim(client);
	}

	// Brief client-only dynamic light pulse at grab point (0 edicts, auto-decays in 0.15s)
	TE_Start("Dynamic Light");
	TE_WriteVector("m_vecOrigin", pos);
	TE_WriteNum("r", color[0]);
	TE_WriteNum("g", color[1]);
	TE_WriteNum("b", color[2]);
	TE_WriteNum("exponent", 4);
	TE_WriteFloat("m_fRadius", 95.0);
	TE_WriteFloat("m_fTime", 0.18);
	TE_WriteFloat("m_fDecay", 450.0);
	TE_SendToClient(client);
}

void TE_PhysFreezeBurst(int client, const float pos[3], bool frozen)
{
	float upDir[3] = { 0.0, 0.0, 1.0 };
	if (frozen)
	{
		int cyan[4] = { 60, 235, 255, 255 };
		if (g_iModelIndex > 0)
		{
			TE_SetupBeamRingPoint(pos, 8.0, 48.0, g_iModelIndex, g_iHaloIndex, 0, 15, 0.30, 3.5, 0.0, cyan, 12, FBEAM_FADEOUT);
			TE_SendToSameDim(client);
		}
		TE_SetupMetalSparks(pos, upDir);
		TE_SendToSameDim(client);
		if (g_iGlowSprite > 0)
		{
			TE_SetupGlowSprite(pos, g_iGlowSprite, 0.25, 0.65, 220);
			TE_SendToSameDim(client);
		}
	}
	else
	{
		int amber[4] = { 255, 180, 40, 255 };
		if (g_iModelIndex > 0)
		{
			TE_SetupBeamRingPoint(pos, 40.0, 6.0, g_iModelIndex, g_iHaloIndex, 0, 15, 0.25, 3.0, 0.0, amber, 12, FBEAM_FADEOUT);
			TE_SendToSameDim(client);
		}
		TE_SetupEnergySplash(pos, upDir, false);
		TE_SendToSameDim(client);
	}
}

void TE_DrawPropCADGizmo(int client, int entity, bool rotating, bool moving = false)
{
	if (g_iLaserSprite <= 0 || !IsValidEntity(entity))
		return;

	float origin[3], ang[3], mins[3], maxs[3];
	GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
	GetEntPropVector(entity, Prop_Data, "m_angAbsRotation", ang);

	if (HasEntProp(entity, Prop_Send, "m_vecMins") && HasEntProp(entity, Prop_Send, "m_vecMaxs"))
	{
		GetEntPropVector(entity, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(entity, Prop_Send, "m_vecMaxs", maxs);
	}
	else
	{
		mins = view_as<float>({ -16.0, -16.0, -16.0 });
		maxs = view_as<float>({  16.0,  16.0,  16.0 });
	}

	float scale = 1.0;
	if (HasEntProp(entity, Prop_Send, "m_flModelScale"))
	{
		scale = GetEntPropFloat(entity, Prop_Send, "m_flModelScale");
		if (scale <= 0.05 || scale > 10.0)
			scale = 1.0;
	}
	ScaleVector(mins, scale);
	ScaleVector(maxs, scale);

	float fwd[3], right[3], up[3];
	GetAngleVectors(ang, fwd, right, up);

	// Compute the 8 world-space corners of the oriented bounding box (local +Y = -right in Source)
	float c[8][3];
	float xs[2], ys[2], zs[2];
	xs[0] = mins[0]; xs[1] = maxs[0];
	ys[0] = mins[1]; ys[1] = maxs[1];
	zs[0] = mins[2]; zs[1] = maxs[2];

	int idx = 0;
	for (int iz = 0; iz < 2; iz++)
	{
		for (int iy = 0; iy < 2; iy++)
		{
			for (int ix = 0; ix < 2; ix++)
			{
				c[idx][0] = origin[0] + xs[ix] * fwd[0] - ys[iy] * right[0] + zs[iz] * up[0];
				c[idx][1] = origin[1] + xs[ix] * fwd[1] - ys[iy] * right[1] + zs[iz] * up[1];
				c[idx][2] = origin[2] + xs[ix] * fwd[2] - ys[iy] * right[2] + zs[iz] * up[2];
				idx++;
			}
		}
	}

	// Wireframe color: bright cyan/gold tint depending on PhysGun color & rotation mode
	int boxCol[4];
	if (rotating)
	{
		boxCol = { 255, 230, 80, 185 };
		if (moving)
			boxCol[3] = 140;
	}
	else
	{
		boxCol = GetPhysGunColor(client);
		boxCol[3] = 155;
	}

	// 12 edges of the oriented 3D bounding box (client-only = 0 edicts, 12 TEs)
	static const int edges[12][2] =
	{
		{0, 1}, {1, 3}, {3, 2}, {2, 0}, // bottom face
		{4, 5}, {5, 7}, {7, 6}, {6, 4}, // top face
		{0, 4}, {1, 5}, {2, 6}, {3, 7}  // vertical pillars
	};
	for (int e = 0; e < 12; e++)
	{
		TE_SendCADLineToClient(client, c[edges[e][0]], c[edges[e][1]], 0.75, boxCol, moving);
	}

	// When rotating (holding R), draw crisp RGB X/Y/Z orientation axes through the prop center (+3 TEs = 15 total)
	if (rotating)
	{
		float center[3];
		center[0] = (c[0][0] + c[7][0]) * 0.5;
		center[1] = (c[0][1] + c[7][1]) * 0.5;
		center[2] = (c[0][2] + c[7][2]) * 0.5;

		float extX = maxs[0] - mins[0];
		float extY = maxs[1] - mins[1];
		float extZ = maxs[2] - mins[2];
		float axisLen = extX;
		if (extY > axisLen) axisLen = extY;
		if (extZ > axisLen) axisLen = extZ;
		axisLen *= 0.70;
		if (axisLen < 24.0) axisLen = 24.0;
		if (axisLen > 96.0) axisLen = 96.0;

		float endX[3], endY[3], endZ[3];
		for (int k = 0; k < 3; k++)
		{
			endX[k] = center[k] + fwd[k]   * axisLen;
			endY[k] = center[k] - right[k] * axisLen;
			endZ[k] = center[k] + up[k]    * axisLen;
		}

		int colX[4] = { 255, 55,  55,  255 }; // X = Red
		int colY[4] = { 55,  255, 85,  255 }; // Y = Green
		int colZ[4] = { 65,  155, 255, 255 }; // Z = Blue

		TE_SendCADLineToClient(client, center, endX, 1.8, colX, moving);
		TE_SendCADLineToClient(client, center, endY, 1.8, colY, moving);
		TE_SendCADLineToClient(client, center, endZ, 1.8, colZ, moving);
	}
}