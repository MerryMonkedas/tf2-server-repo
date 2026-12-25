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

// Optional TF2Sandbox prop-ownership & screen overlay natives
native bool Build_RegisterEntityOwner(int entity, int client, bool doll = false, bool phys = false);
native int Build_ReturnEntityOwner(int entity);
native void Overlay_RestorePersonal(int client);

#define PLUGIN_VERSION "1.0.0"
#define CAM_TAG "\x0700D4FF[Cameras]\x01"

#define MAX_CAM_SLOTS 6
#define MAX_MON_SLOTS 4

#define MODEL_CAMERA "models/props_spytech/security_camera.mdl"
#define MODEL_MONITOR "models/props_spytech/tv001.mdl"
#define MODEL_LENS_ANCHOR "models/props_spytech/security_camera.mdl"
#define SPRITE_REC_LED "materials/sprites/glow01.vmt"

#define SOUND_CAM_SWITCH "buttons/button14.wav"
#define SOUND_CAM_ZOOM "buttons/blip1.wav"

#define MONITOR_USE_RANGE 145.0
#define MAX_PLACE_RANGE 450.0
#define CAM_PAN_SPEED 85.0
#define CAM_TILT_SPEED 65.0
#define CAM_MAX_YAW_OFFSET 100.0
#define CAM_MIN_PITCH -60.0
#define CAM_MAX_PITCH 70.0
#define CAM_ZOOM_FOV 42

enum struct CameraEntry
{
	bool active;
	int propRef;
	int lensRef;
	int ledRef;
	int dim;
	float baseAngles[3];
	float curAngles[3];
}

enum struct MonitorEntry
{
	bool active;
	int propRef;
	int dim;
}

enum struct ViewerState
{
	bool viewing;
	int targetOwner;
	int targetOwnerUserId;
	int camSlot;
	int viewDim;
	MoveType savedMoveType;
	bool zoomed;
	float enterTime;
	float nextSwitchTime;
	float nextZoomTime;
}

// ConVars
ConVar g_cvEnabled;
ConVar g_cvMaxCams;
ConVar g_cvMaxMonitors;

// State
CameraEntry g_Cams[MAXPLAYERS + 1][MAX_CAM_SLOTS];
MonitorEntry g_Monitors[MAXPLAYERS + 1][MAX_MON_SLOTS];
ViewerState g_Viewer[MAXPLAYERS + 1];
int g_iPrevButtons[MAXPLAYERS + 1];

Handle g_hCamHud = null;
Handle g_hUpdateTimer = null;

// =========================================================================
// Plugin Info & Lifecycle
// =========================================================================

public Plugin myinfo =
{
	name = "[TF2] Sandbox - Security Cameras",
	author = "Monkedas Server",
	description = "Working CCTV security cameras & interactive monitors with live pan/tilt, zoom, and full dimension isolation",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_RegisterEntityOwner");
	MarkNativeAsOptional("Build_ReturnEntityOwner");
	MarkNativeAsOptional("Overlay_RestorePersonal");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvEnabled     = CreateConVar("sm_sbcam_enabled", "1", "Enable Sandbox Security Cameras (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvMaxCams     = CreateConVar("sm_sbcam_max_cameras", "4", "Maximum security cameras per player", FCVAR_NONE, true, 1.0, true, float(MAX_CAM_SLOTS));
	g_cvMaxMonitors = CreateConVar("sm_sbcam_max_monitors", "2", "Maximum security monitors per player", FCVAR_NONE, true, 1.0, true, float(MAX_MON_SLOTS));

	RegConsoleCmd("sm_cam", Command_CameraMenu, "Open Sandbox Security Cameras menu (or exit active camera)");
	RegConsoleCmd("sm_cams", Command_CameraMenu, "Open Sandbox Security Cameras menu (or exit active camera)");
	RegConsoleCmd("sm_camera", Command_CameraMenu, "Open Sandbox Security Cameras menu (or exit active camera)");
	RegConsoleCmd("sm_cameras", Command_CameraMenu, "Open Sandbox Security Cameras menu (or exit active camera)");
	RegConsoleCmd("sm_camexit", Command_ExitCamera, "Exit active security camera view");

	AddCommandListener(Listener_VoiceMenu, "voicemenu");

	HookEvent("player_death", Event_ExitViewer, EventHookMode_Post);
	HookEvent("player_spawn", Event_ExitViewer, EventHookMode_Post);
	HookEvent("player_team", Event_ExitViewer, EventHookMode_Post);
	HookEvent("player_hurt", Event_PlayerHurt, EventHookMode_Post);
	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);

	g_hCamHud = CreateHudSynchronizer();
	ResetAllState();
	g_hUpdateTimer = CreateTimer(0.15, Timer_CameraUpdate, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnPluginEnd()
{
	ExitAllViewers();
	ClearAllEntities();
	delete g_hUpdateTimer;
	delete g_hCamHud;
}

public void OnMapStart()
{
	PrecacheModel(MODEL_CAMERA, true);
	PrecacheModel(MODEL_MONITOR, true);
	PrecacheModel(SPRITE_REC_LED, true);

	PrecacheSound(SOUND_CAM_SWITCH, true);
	PrecacheSound(SOUND_CAM_ZOOM, true);

	ResetAllState();
	delete g_hUpdateTimer;
	g_hUpdateTimer = CreateTimer(0.15, Timer_CameraUpdate, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	ExitAllViewers();
	ResetAllState();
	g_hUpdateTimer = null;
}

public void OnClientDisconnect(int client)
{
	if (g_Viewer[client].viewing)
		ExitCameraView(client, false);

	// Kick out any viewers currently watching this player's cameras
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_Viewer[i].viewing && g_Viewer[i].targetOwner == client)
		{
			ExitCameraView(i, true);
			if (IsClientInGame(i) && !IsFakeClient(i))
				PrintToChat(i, "%s Camera feed lost (owner disconnected).", CAM_TAG);
		}
	}

	ClearClientCameras(client);
	ClearClientMonitors(client);
	g_iPrevButtons[client] = 0;
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	if (!AreCamerasAllowed())
	{
		ExitAllViewers();
		ClearAllEntities();
	}
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ExitAllViewers();
	ClearAllEntities();
}

public void Event_ExitViewer(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients && g_Viewer[client].viewing)
	{
		ExitCameraView(client, false);
	}
}

public void Event_PlayerHurt(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients && g_Viewer[client].viewing)
	{
		ExitCameraView(client, true);
		if (IsClientInGame(client) && !IsFakeClient(client))
			PrintToChat(client, "%s Exited camera view (you took damage!).", CAM_TAG);
	}
}

// =========================================================================
// Helpers: Mode Gating, Dimensions, Math
// =========================================================================

bool AreCamerasAllowed()
{
	if (!g_cvEnabled.BoolValue)
		return false;

	if (!LibraryExists("server_core"))
		return true;

	if (Core_IsLowPopActive())
		return true;

	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));

	return (StrEqual(mode, "sandbox", false)
		|| StrEqual(mode, "trade", false)
		|| StrEqual(mode, "idle", false));
}

int GetClientDimSafe(int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return 1;
	return Dim_GetClientDimension(client);
}

int GetEntityDimSafe(int entity, int fallbackDim)
{
	if (!LibraryExists("dimensions") || !IsValidEntity(entity))
		return fallbackDim;
	int dim = Dim_GetEntityDimension(entity);
	return (dim > 0) ? dim : fallbackDim;
}

float ClampFloat(float val, float minVal, float maxVal)
{
	if (val < minVal) return minVal;
	if (val > maxVal) return maxVal;
	return val;
}

float NormalizeAngleDelta(float angle)
{
	while (angle > 180.0) angle -= 360.0;
	while (angle < -180.0) angle += 360.0;
	return angle;
}

void ResetAllState()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		g_Viewer[i].viewing = false;
		g_Viewer[i].targetOwner = 0;
		g_Viewer[i].targetOwnerUserId = 0;
		g_Viewer[i].camSlot = -1;
		g_Viewer[i].viewDim = 1;
		g_Viewer[i].savedMoveType = MOVETYPE_WALK;
		g_Viewer[i].zoomed = false;
		g_Viewer[i].enterTime = 0.0;
		g_Viewer[i].nextSwitchTime = 0.0;
		g_Viewer[i].nextZoomTime = 0.0;
		g_iPrevButtons[i] = 0;

		for (int c = 0; c < MAX_CAM_SLOTS; c++)
		{
			g_Cams[i][c].active = false;
			g_Cams[i][c].propRef = INVALID_ENT_REFERENCE;
			g_Cams[i][c].lensRef = INVALID_ENT_REFERENCE;
			g_Cams[i][c].ledRef = INVALID_ENT_REFERENCE;
			g_Cams[i][c].dim = 1;
		}

		for (int m = 0; m < MAX_MON_SLOTS; m++)
		{
			g_Monitors[i][m].active = false;
			g_Monitors[i][m].propRef = INVALID_ENT_REFERENCE;
			g_Monitors[i][m].dim = 1;
		}
	}
}

void ClearAllEntities()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		ClearClientCameras(i);
		ClearClientMonitors(i);
	}
}

void ExitAllViewers()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_Viewer[i].viewing)
			ExitCameraView(i, false);
	}
}

void SafeKillEntRef(int entRef)
{
	if (entRef == INVALID_ENT_REFERENCE)
		return;
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
}

void ClearCameraSlot(int owner, int slot)
{
	if (owner <= 0 || owner > MaxClients || slot < 0 || slot >= MAX_CAM_SLOTS)
		return;

	SafeKillEntRef(g_Cams[owner][slot].ledRef);
	SafeKillEntRef(g_Cams[owner][slot].lensRef);
	SafeKillEntRef(g_Cams[owner][slot].propRef);

	g_Cams[owner][slot].active = false;
	g_Cams[owner][slot].propRef = INVALID_ENT_REFERENCE;
	g_Cams[owner][slot].lensRef = INVALID_ENT_REFERENCE;
	g_Cams[owner][slot].ledRef = INVALID_ENT_REFERENCE;
	g_Cams[owner][slot].dim = 1;
}

void ClearClientCameras(int owner)
{
	for (int c = 0; c < MAX_CAM_SLOTS; c++)
	{
		if (g_Cams[owner][c].active)
			ClearCameraSlot(owner, c);
	}
}

void ClearMonitorSlot(int owner, int slot)
{
	if (owner <= 0 || owner > MaxClients || slot < 0 || slot >= MAX_MON_SLOTS)
		return;

	SafeKillEntRef(g_Monitors[owner][slot].propRef);
	g_Monitors[owner][slot].active = false;
	g_Monitors[owner][slot].propRef = INVALID_ENT_REFERENCE;
	g_Monitors[owner][slot].dim = 1;
}

void ClearClientMonitors(int owner)
{
	for (int m = 0; m < MAX_MON_SLOTS; m++)
	{
		if (g_Monitors[owner][m].active)
			ClearMonitorSlot(owner, m);
	}
}

int CountClientCameras(int owner)
{
	int count = 0;
	for (int c = 0; c < MAX_CAM_SLOTS; c++)
	{
		if (!g_Cams[owner][c].active)
			continue;
		int prop = EntRefToEntIndex(g_Cams[owner][c].propRef);
		int lens = EntRefToEntIndex(g_Cams[owner][c].lensRef);
		if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop) || lens == INVALID_ENT_REFERENCE || !IsValidEntity(lens))
		{
			ClearCameraSlot(owner, c);
			continue;
		}
		count++;
	}
	return count;
}

int CountClientMonitors(int owner)
{
	int count = 0;
	for (int m = 0; m < MAX_MON_SLOTS; m++)
	{
		if (!g_Monitors[owner][m].active)
			continue;
		int prop = EntRefToEntIndex(g_Monitors[owner][m].propRef);
		if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop))
		{
			ClearMonitorSlot(owner, m);
			continue;
		}
		count++;
	}
	return count;
}

int CountActiveCamerasInDim(int owner, int dim)
{
	int count = 0;
	for (int c = 0; c < MAX_CAM_SLOTS; c++)
	{
		if (!IsCameraValidInDim(owner, c, dim))
			continue;
		count++;
	}
	return count;
}

bool IsCameraValidInDim(int owner, int slot, int dim)
{
	if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner))
		return false;
	if (slot < 0 || slot >= MAX_CAM_SLOTS || !g_Cams[owner][slot].active)
		return false;

	int prop = EntRefToEntIndex(g_Cams[owner][slot].propRef);
	int lens = EntRefToEntIndex(g_Cams[owner][slot].lensRef);
	if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop) || lens == INVALID_ENT_REFERENCE || !IsValidEntity(lens))
	{
		ClearCameraSlot(owner, slot);
		return false;
	}

	int curDim = GetEntityDimSafe(prop, g_Cams[owner][slot].dim);
	g_Cams[owner][slot].dim = curDim;
	return (curDim == dim);
}

int FindNextValidCameraSlot(int owner, int dim, int currentSlot, int dir)
{
	int maxSlots = MAX_CAM_SLOTS;
	int start = (currentSlot < 0 || currentSlot >= maxSlots) ? 0 : currentSlot;

	for (int step = 1; step <= maxSlots; step++)
	{
		int idx = (start + dir * step) % maxSlots;
		if (idx < 0)
			idx += maxSlots;

		if (IsCameraValidInDim(owner, idx, dim))
			return idx;
	}
	return -1;
}

// =========================================================================
// Commands & Menu
// =========================================================================

public Action Command_ExitCamera(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_Viewer[client].viewing)
		ExitCameraView(client, true);

	return Plugin_Handled;
}

public Action Command_CameraMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_Viewer[client].viewing)
	{
		ExitCameraView(client, true);
		return Plugin_Handled;
	}

	if (!AreCamerasAllowed())
	{
		PrintToChat(client, "%s Security Cameras are only available in Sandbox / Low-Pop.", CAM_TAG);
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%s You must be alive to use Security Cameras.", CAM_TAG);
		return Plugin_Handled;
	}

	ShowCameraMainMenu(client);
	return Plugin_Handled;
}

void ShowCameraMainMenu(int client)
{
	int camCount = CountClientCameras(client);
	int monCount = CountClientMonitors(client);
	int maxCams = g_cvMaxCams.IntValue;
	int maxMons = g_cvMaxMonitors.IntValue;
	int dim = GetClientDimSafe(client);
	int myDimCams = CountActiveCamerasInDim(client, dim);

	Menu menu = new Menu(Handler_CameraMainMenu);
	menu.SetTitle("Sandbox Security Cameras\n(Aim at a wall/surface to place)\n ");

	char buf[96];
	FormatEx(buf, sizeof(buf), "Place Security Camera (%d/%d)", camCount, maxCams);
	menu.AddItem("place_cam", buf, (camCount < maxCams) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "Place Security Monitor (%d/%d)", monCount, maxMons);
	menu.AddItem("place_mon", buf, (monCount < maxMons) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	FormatEx(buf, sizeof(buf), "View My Cameras (%d in this dim)", myDimCams);
	menu.AddItem("view_mine", buf, (myDimCams > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	menu.AddItem("use_nearby", "Connect to Nearby Monitor (or press E)");
	menu.AddItem("del_last", "Remove Last Placed Camera", (camCount > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	menu.AddItem("del_all", "Remove All My Cameras & Monitors", (camCount > 0 || monCount > 0) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);

	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_CameraMainMenu(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	if (action != MenuAction_Select)
		return 0;

	if (!IsClientInGame(client) || !IsPlayerAlive(client) || !AreCamerasAllowed())
		return 0;

	char info[32];
	menu.GetItem(param2, info, sizeof(info));

	if (StrEqual(info, "place_cam"))
	{
		PlaceCamera(client);
		ShowCameraMainMenu(client);
	}
	else if (StrEqual(info, "place_mon"))
	{
		PlaceMonitor(client);
		ShowCameraMainMenu(client);
	}
	else if (StrEqual(info, "view_mine"))
	{
		int dim = GetClientDimSafe(client);
		int firstSlot = FindNextValidCameraSlot(client, dim, -1, 1);
		if (firstSlot == -1)
		{
			PrintToChat(client, "%s You have no cameras in your current dimension!", CAM_TAG);
			ShowCameraMainMenu(client);
		}
		else
		{
			EnterCameraView(client, client, firstSlot);
		}
	}
	else if (StrEqual(info, "use_nearby"))
	{
		if (!TryUseNearbyMonitor(client))
		{
			PrintToChat(client, "%s No active security monitor found nearby in your dimension.", CAM_TAG);
			ShowCameraMainMenu(client);
		}
	}
	else if (StrEqual(info, "del_last"))
	{
		RemoveLastCamera(client);
		ShowCameraMainMenu(client);
	}
	else if (StrEqual(info, "del_all"))
	{
		KickViewersOfOwner(client, "Camera feed lost (owner removed cameras).");
		ClearClientCameras(client);
		ClearClientMonitors(client);
		PrintToChat(client, "%s Removed all your cameras and monitors.", CAM_TAG);
	}

	return 0;
}

void KickViewersOfOwner(int owner, const char[] reason)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_Viewer[i].viewing && g_Viewer[i].targetOwner == owner)
		{
			ExitCameraView(i, true);
			if (IsClientInGame(i) && !IsFakeClient(i))
				PrintToChat(i, "%s %s", CAM_TAG, reason);
		}
	}
}

// =========================================================================
// Spawning Cameras & Monitors
// =========================================================================

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, any data)
{
	return (entity == 0 || entity > MaxClients);
}

void PlaceCamera(int client)
{
	int maxCams = g_cvMaxCams.IntValue;
	if (CountClientCameras(client) >= maxCams)
	{
		PrintToChat(client, "%s You already have the maximum (%d) cameras placed.", CAM_TAG, maxCams);
		return;
	}

	int slot = -1;
	for (int c = 0; c < maxCams && c < MAX_CAM_SLOTS; c++)
	{
		if (!g_Cams[client][c].active)
		{
			slot = c;
			break;
		}
	}
	if (slot == -1)
		return;

	float eyePos[3], eyeAng[3], endPos[3], normal[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		PrintToChat(client, "%s Aim at a solid surface to place a camera.", CAM_TAG);
		return;
	}

	TR_GetEndPosition(endPos, tr);
	TR_GetPlaneNormal(tr, normal);
	delete tr;

	if (GetVectorDistance(eyePos, endPos) > MAX_PLACE_RANGE)
	{
		PrintToChat(client, "%s Surface is too far away! Move closer.", CAM_TAG);
		return;
	}

	// Offset slightly out from the wall/ceiling so the camera doesn't clip into geometry
	float spawnPos[3];
	spawnPos[0] = endPos[0] + normal[0] * 10.0;
	spawnPos[1] = endPos[1] + normal[1] * 10.0;
	spawnPos[2] = endPos[2] + normal[2] * 10.0;

	// Compute intuitive initial facing angles:
	// - On walls: face outward along the wall normal
	// - On ceilings/floors: face toward the player horizontally, angled slightly into the room
	float baseAng[3];
	if (FloatAbs(normal[2]) < 0.70)
	{
		GetVectorAngles(normal, baseAng);
		baseAng[0] = 12.0; // slight downward surveillance tilt
		baseAng[2] = 0.0;
	}
	else
	{
		float toPlayer[3];
		SubtractVectors(eyePos, spawnPos, toPlayer);
		toPlayer[2] = 0.0;
		if (GetVectorLength(toPlayer) > 1.0)
			GetVectorAngles(toPlayer, baseAng);
		else
		{
			baseAng[1] = eyeAng[1] + 180.0;
		}
		baseAng[0] = (normal[2] < 0.0) ? 25.0 : -10.0; // ceiling looks down, floor looks slightly up
		baseAng[2] = 0.0;
	}

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", MODEL_CAMERA);
	DispatchKeyValue(prop, "solid", "6");
	DispatchKeyValueVector(prop, "origin", spawnPos);
	DispatchKeyValueVector(prop, "angles", baseAng);
	DispatchSpawn(prop);
	ActivateEntity(prop);

	// Invisible transmitted lens anchor positioned 22 HU ahead of the camera housing
	float fwd[3], lensPos[3];
	GetAngleVectors(baseAng, fwd, NULL_VECTOR, NULL_VECTOR);
	lensPos[0] = spawnPos[0] + fwd[0] * 22.0;
	lensPos[1] = spawnPos[1] + fwd[1] * 22.0;
	lensPos[2] = spawnPos[2] + fwd[2] * 22.0;

	int lens = CreateEntityByName("prop_dynamic_override");
	if (lens == -1)
	{
		AcceptEntityInput(prop, "Kill");
		return;
	}

	DispatchKeyValue(lens, "model", MODEL_LENS_ANCHOR);
	DispatchKeyValue(lens, "solid", "0");
	DispatchKeyValue(lens, "disableshadows", "1");
	DispatchKeyValueVector(lens, "origin", lensPos);
	DispatchKeyValueVector(lens, "angles", baseAng);
	DispatchSpawn(lens);
	ActivateEntity(lens);
	SetEntityRenderMode(lens, RENDER_TRANSALPHA);
	SetEntityRenderColor(lens, 255, 255, 255, 0);

	// Dimension & Sandbox ownership tagging
	int dim = GetClientDimSafe(client);
	Dim_TagEntityToClient(prop, client);
	Dim_TagEntityToClient(lens, client);

	if (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available)
		Build_RegisterEntityOwner(prop, client, false, false);

	g_Cams[client][slot].active = true;
	g_Cams[client][slot].propRef = EntIndexToEntRef(prop);
	g_Cams[client][slot].lensRef = EntIndexToEntRef(lens);
	g_Cams[client][slot].ledRef = INVALID_ENT_REFERENCE;
	g_Cams[client][slot].dim = dim;
	g_Cams[client][slot].baseAngles = baseAng;
	g_Cams[client][slot].curAngles = baseAng;

	EmitSoundToClient(client, SOUND_CAM_SWITCH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 110);
	PrintToChat(client, "%s Placed \x07FFCC00CAM %d\x01! Place a Monitor or type \x07FFCC00!cam\x01 to view.", CAM_TAG, slot + 1);
}

void PlaceMonitor(int client)
{
	int maxMons = g_cvMaxMonitors.IntValue;
	if (CountClientMonitors(client) >= maxMons)
	{
		PrintToChat(client, "%s You already have the maximum (%d) monitors placed.", CAM_TAG, maxMons);
		return;
	}

	int slot = -1;
	for (int m = 0; m < maxMons && m < MAX_MON_SLOTS; m++)
	{
		if (!g_Monitors[client][m].active)
		{
			slot = m;
			break;
		}
	}
	if (slot == -1)
		return;

	float eyePos[3], eyeAng[3], endPos[3], normal[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		PrintToChat(client, "%s Aim at a floor, desk, or wall to place a monitor.", CAM_TAG);
		return;
	}

	TR_GetEndPosition(endPos, tr);
	TR_GetPlaneNormal(tr, normal);
	delete tr;

	if (GetVectorDistance(eyePos, endPos) > MAX_PLACE_RANGE)
	{
		PrintToChat(client, "%s Surface is too far away! Move closer.", CAM_TAG);
		return;
	}

	float spawnPos[3];
	spawnPos[0] = endPos[0] + normal[0] * 14.0;
	spawnPos[1] = endPos[1] + normal[1] * 14.0;
	spawnPos[2] = endPos[2] + normal[2] * 14.0;

	// Face the monitor screen toward the player who placed it
	float monAng[3];
	monAng[0] = 0.0;
	monAng[1] = eyeAng[1] + 180.0;
	monAng[2] = 0.0;

	int prop = CreateEntityByName("prop_dynamic_override");
	if (prop == -1)
		return;

	DispatchKeyValue(prop, "model", MODEL_MONITOR);
	DispatchKeyValue(prop, "solid", "6");
	DispatchKeyValueVector(prop, "origin", spawnPos);
	DispatchKeyValueVector(prop, "angles", monAng);
	DispatchSpawn(prop);
	ActivateEntity(prop);

	int dim = GetClientDimSafe(client);
	Dim_TagEntityToClient(prop, client);

	if (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available)
		Build_RegisterEntityOwner(prop, client, false, false);

	g_Monitors[client][slot].active = true;
	g_Monitors[client][slot].propRef = EntIndexToEntRef(prop);
	g_Monitors[client][slot].dim = dim;

	EmitSoundToClient(client, SOUND_CAM_SWITCH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 95);
	PrintToChat(client, "%s Placed a \x07FFCC00Security Monitor\x01! Anyone in this dimension can press \x07FFCC00E\x01 near it to view your cameras.", CAM_TAG);
}

void RemoveLastCamera(int client)
{
	for (int c = MAX_CAM_SLOTS - 1; c >= 0; c--)
	{
		if (g_Cams[client][c].active)
		{
			// Exit anyone watching this specific camera
			for (int i = 1; i <= MaxClients; i++)
			{
				if (g_Viewer[i].viewing && g_Viewer[i].targetOwner == client && g_Viewer[i].camSlot == c)
					ExitCameraView(i, true);
			}
			ClearCameraSlot(client, c);
			PrintToChat(client, "%s Removed \x07FFCC00CAM %d\x01.", CAM_TAG, c + 1);
			return;
		}
	}
}

// =========================================================================
// Monitor Interaction (E / +use / Medic Call)
// =========================================================================

public Action Listener_VoiceMenu(int client, const char[] command, int argc)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client) || argc < 2)
		return Plugin_Continue;

	char arg1[4], arg2[4];
	GetCmdArg(1, arg1, sizeof(arg1));
	GetCmdArg(2, arg2, sizeof(arg2));
	if (arg1[0] == '0' && arg2[0] == '0')
	{
		if (g_Viewer[client].viewing)
		{
			if (GetGameTime() - g_Viewer[client].enterTime >= 0.35)
				ExitCameraView(client, true);
			return Plugin_Handled;
		}

		if (AreCamerasAllowed() && TryUseNearbyMonitor(client))
			return Plugin_Handled;
	}
	return Plugin_Continue;
}

bool TryUseNearbyMonitor(int client)
{
	if (!AreCamerasAllowed() || !IsPlayerAlive(client))
		return false;

	int viewerDim = GetClientDimSafe(client);
	float pPos[3], mPos[3];
	GetClientAbsOrigin(client, pPos);

	int bestOwner = -1;
	float bestDist = MONITOR_USE_RANGE + 1.0;

	for (int owner = 1; owner <= MaxClients; owner++)
	{
		if (!IsClientInGame(owner))
			continue;

		for (int m = 0; m < MAX_MON_SLOTS; m++)
		{
			if (!g_Monitors[owner][m].active)
				continue;

			int prop = EntRefToEntIndex(g_Monitors[owner][m].propRef);
			if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop))
			{
				ClearMonitorSlot(owner, m);
				continue;
			}

			int monDim = GetEntityDimSafe(prop, g_Monitors[owner][m].dim);
			g_Monitors[owner][m].dim = monDim;
			if (monDim != viewerDim)
				continue;

			GetEntPropVector(prop, Prop_Send, "m_vecOrigin", mPos);
			float dist = GetVectorDistance(pPos, mPos);
			if (dist <= MONITOR_USE_RANGE && dist < bestDist)
			{
				bestDist = dist;
				bestOwner = owner;
			}
		}
	}

	if (bestOwner == -1)
		return false;

	int firstSlot = FindNextValidCameraSlot(bestOwner, viewerDim, -1, 1);
	if (firstSlot == -1)
	{
		PrintToChat(client, "%s \x07FFCC00%N\x01's monitor has no active cameras in this dimension.", CAM_TAG, bestOwner);
		return true;
	}

	EnterCameraView(client, bestOwner, firstSlot);
	return true;
}

// =========================================================================
// Entering, Controlling & Exiting Live Camera View
// =========================================================================

void EnterCameraView(int viewer, int owner, int slot)
{
	int viewerDim = GetClientDimSafe(viewer);
	if (!IsCameraValidInDim(owner, slot, viewerDim))
		return;

	int lens = EntRefToEntIndex(g_Cams[owner][slot].lensRef);
	if (lens == INVALID_ENT_REFERENCE || !IsValidEntity(lens))
		return;

	// Save current MoveType only when first entering
	if (!g_Viewer[viewer].viewing)
	{
		MoveType mt = GetEntityMoveType(viewer);
		g_Viewer[viewer].savedMoveType = (mt == MOVETYPE_NOCLIP) ? MOVETYPE_NOCLIP : MOVETYPE_WALK;
		SetEntityMoveType(viewer, MOVETYPE_NONE);
		g_Viewer[viewer].enterTime = GetGameTime();
	}

	g_Viewer[viewer].viewing = true;
	g_Viewer[viewer].targetOwner = owner;
	g_Viewer[viewer].targetOwnerUserId = GetClientUserId(owner);
	g_Viewer[viewer].camSlot = slot;
	g_Viewer[viewer].viewDim = viewerDim;
	g_Viewer[viewer].zoomed = false;
	g_Viewer[viewer].nextSwitchTime = GetGameTime() + 0.25;
	g_Viewer[viewer].nextZoomTime = GetGameTime() + 0.25;

	SyncCameraLensTransform(owner, slot);
	SetClientViewEntity(viewer, lens);
	SetEntProp(viewer, Prop_Send, "m_iFOV", 0);
	SuppressClientWeapons(viewer, GetGameTime() + 1.0);

	// Subtle cool CCTV screen tint + tactical CCTV visor overlay (VScript)
	SendClientFade(viewer, 150, 0, 0x0008, 120, 210, 220, 14);
	SetClientCamOverlay(viewer, "effects/combine_binocoverlay");
	EmitSoundToClient(viewer, SOUND_CAM_SWITCH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75, 100);

	UpdateCameraRecordingLED(owner, slot);
	DrawCameraHud(viewer);
}

void ExitCameraView(int viewer, bool playSound)
{
	if (!g_Viewer[viewer].viewing)
		return;

	int prevOwner = g_Viewer[viewer].targetOwner;
	int prevSlot = g_Viewer[viewer].camSlot;

	g_Viewer[viewer].viewing = false;
	g_Viewer[viewer].targetOwner = 0;
	g_Viewer[viewer].targetOwnerUserId = 0;
	g_Viewer[viewer].camSlot = -1;
	g_Viewer[viewer].zoomed = false;

	if (IsClientInGame(viewer))
	{
		SetClientViewEntity(viewer, viewer);
		SetEntProp(viewer, Prop_Send, "m_iFOV", 0);

		if (IsPlayerAlive(viewer))
		{
			MoveType restore = (g_Viewer[viewer].savedMoveType == MOVETYPE_NOCLIP) ? MOVETYPE_NOCLIP : MOVETYPE_WALK;
			SetEntityMoveType(viewer, restore);
			SuppressClientWeapons(viewer, GetGameTime() + 0.15);
		}

		// Clear CCTV tint (FFADE_IN | FFADE_PURGE = 0x0011 clears FFADE_STAYOUT immediately) & restore visor overlay
		SendClientFade(viewer, 120, 0, 0x0011, 0, 0, 0, 0);
		ClearClientCamOverlay(viewer);
		if (g_hCamHud != null)
			ClearSyncHud(viewer, g_hCamHud);

		if (playSound && !IsFakeClient(viewer))
			EmitSoundToClient(viewer, SOUND_CAM_SWITCH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.7, 85);
	}

	if (prevOwner > 0 && prevOwner <= MaxClients && prevSlot >= 0 && prevSlot < MAX_CAM_SLOTS)
		UpdateCameraRecordingLED(prevOwner, prevSlot);
}

void SyncCameraLensTransform(int owner, int slot)
{
	int prop = EntRefToEntIndex(g_Cams[owner][slot].propRef);
	int lens = EntRefToEntIndex(g_Cams[owner][slot].lensRef);
	if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop) || lens == INVALID_ENT_REFERENCE || !IsValidEntity(lens))
		return;

	float propPos[3], fwd[3], lensPos[3];
	GetEntPropVector(prop, Prop_Send, "m_vecOrigin", propPos);
	GetAngleVectors(g_Cams[owner][slot].curAngles, fwd, NULL_VECTOR, NULL_VECTOR);

	lensPos[0] = propPos[0] + fwd[0] * 22.0;
	lensPos[1] = propPos[1] + fwd[1] * 22.0;
	lensPos[2] = propPos[2] + fwd[2] * 22.0;

	TeleportEntity(prop, NULL_VECTOR, g_Cams[owner][slot].curAngles, NULL_VECTOR);
	TeleportEntity(lens, lensPos, g_Cams[owner][slot].curAngles, NULL_VECTOR);

	int led = EntRefToEntIndex(g_Cams[owner][slot].ledRef);
	if (led != INVALID_ENT_REFERENCE && IsValidEntity(led))
	{
		float ledPos[3];
		ledPos[0] = propPos[0] + fwd[0] * 14.0;
		ledPos[1] = propPos[1] + fwd[1] * 14.0;
		ledPos[2] = propPos[2] + fwd[2] * 14.0 + 4.0;
		TeleportEntity(led, ledPos, NULL_VECTOR, NULL_VECTOR);
	}
}

bool IsAnyoneViewingCamera(int owner, int slot)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_Viewer[i].viewing && g_Viewer[i].targetOwner == owner && g_Viewer[i].camSlot == slot)
			return true;
	}
	return false;
}

void UpdateCameraRecordingLED(int owner, int slot)
{
	if (owner <= 0 || owner > MaxClients || slot < 0 || slot >= MAX_CAM_SLOTS || !g_Cams[owner][slot].active)
		return;

	bool watched = IsAnyoneViewingCamera(owner, slot);
	int led = EntRefToEntIndex(g_Cams[owner][slot].ledRef);

	if (watched)
	{
		if (led != INVALID_ENT_REFERENCE && IsValidEntity(led))
			return;

		int prop = EntRefToEntIndex(g_Cams[owner][slot].propRef);
		if (prop == INVALID_ENT_REFERENCE || !IsValidEntity(prop))
			return;

		float propPos[3], fwd[3], ledPos[3];
		GetEntPropVector(prop, Prop_Send, "m_vecOrigin", propPos);
		GetAngleVectors(g_Cams[owner][slot].curAngles, fwd, NULL_VECTOR, NULL_VECTOR);
		ledPos[0] = propPos[0] + fwd[0] * 14.0;
		ledPos[1] = propPos[1] + fwd[1] * 14.0;
		ledPos[2] = propPos[2] + fwd[2] * 14.0 + 4.0;

		int spr = CreateEntityByName("env_sprite");
		if (spr == -1)
			return;

		DispatchKeyValueVector(spr, "origin", ledPos);
		DispatchKeyValue(spr, "model", SPRITE_REC_LED);
		DispatchKeyValue(spr, "rendermode", "5");
		DispatchKeyValue(spr, "renderamt", "235");
		DispatchKeyValue(spr, "rendercolor", "255 30 30");
		DispatchKeyValue(spr, "scale", "0.22");
		DispatchSpawn(spr);
		AcceptEntityInput(spr, "ShowSprite");

		if (LibraryExists("dimensions"))
			Dim_SetEntityDimension(spr, g_Cams[owner][slot].dim);

		g_Cams[owner][slot].ledRef = EntIndexToEntRef(spr);
	}
	else if (led != INVALID_ENT_REFERENCE)
	{
		SafeKillEntRef(g_Cams[owner][slot].ledRef);
		g_Cams[owner][slot].ledRef = INVALID_ENT_REFERENCE;
	}
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return Plugin_Continue;

	int prev = g_iPrevButtons[client];
	g_iPrevButtons[client] = buttons;

	if (!IsPlayerAlive(client))
	{
		if (g_Viewer[client].viewing)
			ExitCameraView(client, false);
		return Plugin_Continue;
	}

	// Not viewing: check E (+use) to interact with a nearby monitor
	if (!g_Viewer[client].viewing)
	{
		if ((buttons & IN_USE) && !(prev & IN_USE) && AreCamerasAllowed())
		{
			TryUseNearbyMonitor(client);
		}
		return Plugin_Continue;
	}

	// Currently viewing a camera: verify safety & dimension every tick
	int owner = g_Viewer[client].targetOwner;
	int slot = g_Viewer[client].camSlot;
	int curDim = GetClientDimSafe(client);

	if (!AreCamerasAllowed()
		|| curDim != g_Viewer[client].viewDim
		|| owner <= 0 || owner > MaxClients
		|| !IsClientInGame(owner)
		|| GetClientUserId(owner) != g_Viewer[client].targetOwnerUserId
		|| !IsCameraValidInDim(owner, slot, curDim))
	{
		ExitCameraView(client, true);
		return Plugin_Continue;
	}

	float now = GetGameTime();

	// Exit on Space (Jump) or E (+use) after brief grace period
	if (now - g_Viewer[client].enterTime >= 0.35)
	{
		if (((buttons & IN_JUMP) && !(prev & IN_JUMP)) || ((buttons & IN_USE) && !(prev & IN_USE)))
		{
			ExitCameraView(client, true);
			buttons &= ~(IN_JUMP | IN_USE);
			return Plugin_Changed;
		}
	}

	// Cycle cameras with LMB / RMB
	if (now >= g_Viewer[client].nextSwitchTime)
	{
		int dir = 0;
		if ((buttons & IN_ATTACK) && !(prev & IN_ATTACK))
			dir = 1;
		else if ((buttons & IN_ATTACK2) && !(prev & IN_ATTACK2))
			dir = -1;

		if (dir != 0)
		{
			int nextSlot = FindNextValidCameraSlot(owner, curDim, slot, dir);
			if (nextSlot != -1 && nextSlot != slot)
			{
				int oldSlot = slot;
				g_Viewer[client].camSlot = nextSlot;
				g_Viewer[client].zoomed = false;
				g_Viewer[client].nextSwitchTime = now + 0.22;

				SyncCameraLensTransform(owner, nextSlot);
				int nextLens = EntRefToEntIndex(g_Cams[owner][nextSlot].lensRef);
				if (nextLens != INVALID_ENT_REFERENCE && IsValidEntity(nextLens))
				{
					SetClientViewEntity(client, nextLens);
					SetEntProp(client, Prop_Send, "m_iFOV", 0);
				}

				EmitSoundToClient(client, SOUND_CAM_SWITCH, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75, 105);
				UpdateCameraRecordingLED(owner, oldSlot);
				UpdateCameraRecordingLED(owner, nextSlot);
				DrawCameraHud(client);
			}
			else
			{
				g_Viewer[client].nextSwitchTime = now + 0.22;
			}
		}
	}

	// Toggle Zoom with Reload (R)
	if ((buttons & IN_RELOAD) && !(prev & IN_RELOAD) && now >= g_Viewer[client].nextZoomTime)
	{
		g_Viewer[client].zoomed = !g_Viewer[client].zoomed;
		g_Viewer[client].nextZoomTime = now + 0.25;
		SetEntProp(client, Prop_Send, "m_iFOV", g_Viewer[client].zoomed ? CAM_ZOOM_FOV : 0);
		EmitSoundToClient(client, SOUND_CAM_ZOOM, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.65, g_Viewer[client].zoomed ? 125 : 90);
		DrawCameraHud(client);
	}

	// Live Pan & Tilt with WASD
	float dt = GetTickInterval();
	float yawInput = 0.0;
	float pitchInput = 0.0;

	if (buttons & IN_MOVELEFT)  yawInput += 1.0;
	if (buttons & IN_MOVERIGHT) yawInput -= 1.0;
	if (buttons & IN_FORWARD)   pitchInput -= 1.0;
	if (buttons & IN_BACK)      pitchInput += 1.0;

	if (yawInput != 0.0 || pitchInput != 0.0)
	{
		float speedScale = g_Viewer[client].zoomed ? 0.55 : 1.0;
		float newYaw = g_Cams[owner][slot].curAngles[1] + yawInput * CAM_PAN_SPEED * speedScale * dt;
		float yawDelta = NormalizeAngleDelta(newYaw - g_Cams[owner][slot].baseAngles[1]);
		yawDelta = ClampFloat(yawDelta, -CAM_MAX_YAW_OFFSET, CAM_MAX_YAW_OFFSET);
		g_Cams[owner][slot].curAngles[1] = NormalizeAngleDelta(g_Cams[owner][slot].baseAngles[1] + yawDelta);

		float newPitch = g_Cams[owner][slot].curAngles[0] + pitchInput * CAM_TILT_SPEED * speedScale * dt;
		g_Cams[owner][slot].curAngles[0] = ClampFloat(newPitch, CAM_MIN_PITCH, CAM_MAX_PITCH);
		g_Cams[owner][slot].curAngles[2] = 0.0;

		SyncCameraLensTransform(owner, slot);
	}

	// Prevent accidental shooting, Medic Uber pops, or movement while watching CCTV
	SuppressClientWeapons(client, now + 1.0);
	vel[0] = 0.0;
	vel[1] = 0.0;
	vel[2] = 0.0;
	weapon = 0;
	buttons &= ~(IN_ATTACK | IN_ATTACK2 | IN_ATTACK3 | IN_RELOAD | IN_JUMP | IN_DUCK);
	return Plugin_Handled;
}

void SuppressClientWeapons(int client, float untilTime)
{
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
		return;

	SetEntPropFloat(client, Prop_Send, "m_flNextAttack", untilTime);

	int activeWep = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (activeWep > MaxClients && IsValidEntity(activeWep))
	{
		if (HasEntProp(activeWep, Prop_Send, "m_flNextPrimaryAttack"))
			SetEntPropFloat(activeWep, Prop_Send, "m_flNextPrimaryAttack", untilTime);
		if (HasEntProp(activeWep, Prop_Send, "m_flNextSecondaryAttack"))
			SetEntPropFloat(activeWep, Prop_Send, "m_flNextSecondaryAttack", untilTime);
	}
}

// =========================================================================
// Periodic HUD & Safety Sync
// =========================================================================

public Action Timer_CameraUpdate(Handle timer)
{
	if (!AreCamerasAllowed())
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!g_Viewer[i].viewing)
			continue;

		if (!IsClientInGame(i) || !IsPlayerAlive(i))
		{
			ExitCameraView(i, false);
			continue;
		}

		int owner = g_Viewer[i].targetOwner;
		int slot = g_Viewer[i].camSlot;
		int curDim = GetClientDimSafe(i);

		if (curDim != g_Viewer[i].viewDim
			|| owner <= 0 || owner > MaxClients
			|| !IsClientInGame(owner)
			|| GetClientUserId(owner) != g_Viewer[i].targetOwnerUserId
			|| !IsCameraValidInDim(owner, slot, curDim))
		{
			ExitCameraView(i, true);
			continue;
		}

		// Keep lens synced even if the camera prop was moved by a Physics/Tool Gun
		SyncCameraLensTransform(owner, slot);
		DrawCameraHud(i);
	}

	return Plugin_Continue;
}

void DrawCameraHud(int viewer)
{
	if (g_hCamHud == null || !IsClientInGame(viewer) || IsFakeClient(viewer))
		return;

	int owner = g_Viewer[viewer].targetOwner;
	int slot = g_Viewer[viewer].camSlot;
	int total = CountActiveCamerasInDim(owner, g_Viewer[viewer].viewDim);

	SetHudTextParams(-1.0, 0.07, 0.35, 110, 245, 255, 255, 0, 0.0, 0.0, 0.0);
	ShowSyncHudText(viewer, g_hCamHud,
		"[REC] %N's CAM %d (%d online)  |  ZOOM: %s\nWASD: Pan/Tilt  |  LMB/RMB: Switch  |  R: Zoom  |  SPACE: Exit",
		owner, slot + 1, total, g_Viewer[viewer].zoomed ? "2x" : "1x");
}

void SetClientCamOverlay(int client, const char[] material)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	char script[160];
	FormatEx(script, sizeof(script), "self.SetScriptOverlayMaterial(\"%s\")", material);
	SetVariantString(script);
	AcceptEntityInput(client, "RunScriptCode");
}

void ClearClientCamOverlay(int client)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (GetFeatureStatus(FeatureType_Native, "Overlay_RestorePersonal") == FeatureStatus_Available)
		Overlay_RestorePersonal(client);
	else
		SetClientCamOverlay(client, "");
}

void SendClientFade(int client, int duration, int hold, int flags, int r, int g, int b, int a)
{
	if (!IsClientInGame(client) || IsFakeClient(client))
		return;

	Handle msg = StartMessageOne("Fade", client);
	if (msg != null)
	{
		BfWriteShort(msg, duration);
		BfWriteShort(msg, hold);
		BfWriteShort(msg, flags);
		BfWriteByte(msg, r);
		BfWriteByte(msg, g);
		BfWriteByte(msg, b);
		BfWriteByte(msg, a);
		EndMessage();
	}
}
