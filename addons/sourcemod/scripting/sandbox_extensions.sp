#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <StaticProps>
#include <safeproxy>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#define REQUIRE_PLUGIN

// Optional TF2Sandbox natives (declared directly for clean newdecls)
native bool Build_RegisterEntityOwner(int entity, int client, bool doll = false, bool phys = false);
native int Build_ReturnEntityOwner(int entity);
native bool Build_AllowToUse(int client);
native bool Build_IsAdmin(int client, bool level2 = false);

#define PLUGIN_VERSION "1.0.0"
#define EXT_TAG "\x0733EEFF[Sandbox]\x01"
#define SOUND_EYEDROP "buttons/button9.wav"
#define SOUND_XRAY    "buttons/button14.wav"

bool g_bHasStaticProps = false;
bool g_bHasSafeProxy = false;
bool g_bHasBuild = false;

bool g_bXrayEnabled[MAXPLAYERS + 1];
float g_fNextEyedrop[MAXPLAYERS + 1];
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
Handle g_hXrayTimer = null;
Handle g_hSpawnGuardTimer = null;

// Cached map spawn-protection AABBs (func_respawnroom, visualizers, spawn doors, teamspawns)
#define MAX_NO_BUILD_ZONES 128
float g_fZoneMin[MAX_NO_BUILD_ZONES][3];
float g_fZoneMax[MAX_NO_BUILD_ZONES][3];
int g_iZoneCount = 0;
float g_fNextSpawnWarn[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "Sandbox Extension Power-Ups (StaticProps Eyedropper & SafeProxy X-Ray)",
	author = "The Forge",
	description = "World Eyedropper (!eyedrop / ToolGun #18) using StaticProps + Builder-Only X-Ray (!xray) using SafeProxy",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_RegisterEntityOwner");
	MarkNativeAsOptional("Build_ReturnEntityOwner");
	MarkNativeAsOptional("Build_AllowToUse");
	MarkNativeAsOptional("Build_IsAdmin");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_sandbox_extensions_version", PLUGIN_VERSION, "Sandbox Extension Power-Ups version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_eyedrop", Command_Eyedrop, "Clone any baked map prop you aim at: !eyedrop [phys]");
	RegConsoleCmd("sm_eyedropper", Command_Eyedrop, "Clone any baked map prop you aim at: !eyedrop [phys]");
	RegConsoleCmd("sm_xray", Command_Xray, "Toggle builder-only translucent X-Ray highlight on your own props");

	g_bHasStaticProps = (GetFeatureStatus(FeatureType_Native, "StaticProp_FindInBox") == FeatureStatus_Available);
	g_bHasSafeProxy   = (GetFeatureStatus(FeatureType_Native, "SafeProxy_SetPropColor") == FeatureStatus_Available);
	g_bHasBuild       = (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available);

	PrecacheAssets();

	for (int i = 1; i <= MaxClients; i++)
	{
		g_bXrayEnabled[i] = false;
		g_fNextEyedrop[i] = 0.0;
		g_fNextSpawnWarn[i] = 0.0;
	}

	CacheMapSpawnNoBuildZones();
	g_hXrayTimer = CreateTimer(0.60, Timer_RefreshXray, _, TIMER_REPEAT);
	g_hSpawnGuardTimer = CreateTimer(0.75, Timer_SpawnZoneGuard, _, TIMER_REPEAT);
}

public void OnAllPluginsLoaded()
{
	g_bHasStaticProps = (GetFeatureStatus(FeatureType_Native, "StaticProp_FindInBox") == FeatureStatus_Available);
	g_bHasSafeProxy   = (GetFeatureStatus(FeatureType_Native, "SafeProxy_SetPropColor") == FeatureStatus_Available);
	g_bHasBuild       = (GetFeatureStatus(FeatureType_Native, "Build_RegisterEntityOwner") == FeatureStatus_Available);
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bXrayEnabled[i] && IsClientInGame(i))
			ClearClientXray(i);
		g_bXrayEnabled[i] = false;
	}
	delete g_hXrayTimer;
	delete g_hSpawnGuardTimer;
}

void PrecacheAssets()
{
	PrecacheSound(SOUND_EYEDROP, true);
	PrecacheSound(SOUND_XRAY, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
}

public void OnMapStart()
{
	PrecacheAssets();
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bXrayEnabled[i] = false;
		g_fNextEyedrop[i] = 0.0;
		g_fNextSpawnWarn[i] = 0.0;
	}
	CreateTimer(1.0, Timer_DelayedCacheSpawnZones, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_DelayedCacheSpawnZones(Handle timer)
{
	CacheMapSpawnNoBuildZones();
	return Plugin_Stop;
}

public void OnClientPutInServer(int client)
{
	g_bXrayEnabled[client] = false;
	g_fNextEyedrop[client] = 0.0;
}

public void OnClientDisconnect(int client)
{
	if (g_bXrayEnabled[client])
	{
		ClearClientXray(client);
		g_bXrayEnabled[client] = false;
	}
}

bool IsSandboxAllowed()
{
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

// =========================================================================
// 1. StaticProps World Eyedropper (!eyedrop [phys] / ToolGun Tool #18)
// =========================================================================

public bool TraceFilter_IgnoreClient(int entity, int contentsMask, int client)
{
	return (entity != client);
}

public Action Command_Eyedrop(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Handled;

	if (!IsSandboxAllowed())
	{
		PrintToChat(client, "%s World Eyedropper is only available in Sandbox and Trade.", EXT_TAG);
		return Plugin_Handled;
	}

	if (!g_bHasStaticProps)
	{
		PrintToChat(client, "%s StaticProps extension is not loaded.", EXT_TAG);
		return Plugin_Handled;
	}

	if (g_bHasBuild && !Build_AllowToUse(client))
	{
		PrintToChat(client, "%s You do not have permission to spawn Sandbox props right now.", EXT_TAG);
		return Plugin_Handled;
	}

	float now = GetGameTime();
	if (now < g_fNextEyedrop[client])
		return Plugin_Handled;
	g_fNextEyedrop[client] = now + 0.45;

	if (GetEntityCount() >= 1850)
	{
		PrintToChat(client, "%s Map entity limit is nearly full — delete some props first!", EXT_TAG);
		return Plugin_Handled;
	}

	bool wantPhys = false;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "phys", false) || StrEqual(arg, "physics", false))
			wantPhys = true;
	}

	float eyePos[3], eyeAng[3], hitPos[3], hitNormal[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnoreClient, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		PrintToChat(client, "%s Aim at a baked map prop (crate, crane, truck, tree, bench, etc.)!", EXT_TAG);
		return Plugin_Handled;
	}

	int hitEnt = TR_GetEntityIndex(tr);
	TR_GetEndPosition(hitPos, tr);
	TR_GetPlaneNormal(tr, hitNormal);
	delete tr;

	if (GetVectorDistance(eyePos, hitPos) > 1200.0)
	{
		PrintToChat(client, "%s Move closer to the map prop to clone it!", EXT_TAG);
		return Plugin_Handled;
	}

	char modelPath[PLATFORM_MAX_PATH];
	modelPath[0] = '\0';
	float srcAngles[3];

	// If aiming at a world/static prop (hitEnt == 0), query StaticProps AABB around hitPos
	if (hitEnt == 0)
	{
		float boxMin[3], boxMax[3];
		boxMin[0] = hitPos[0] - 28.0; boxMin[1] = hitPos[1] - 28.0; boxMin[2] = hitPos[2] - 28.0;
		boxMax[0] = hitPos[0] + 28.0; boxMax[1] = hitPos[1] + 28.0; boxMax[2] = hitPos[2] + 28.0;

		int props[32];
		int found = StaticProp_FindInBox(props, sizeof(props), boxMin, boxMax);
		if (found <= 0)
		{
			PrintToChat(client, "%s No baked map prop found there — aim directly at a map prop (not a brush wall).", EXT_TAG);
			return Plugin_Handled;
		}

		// Pick the closest static prop whose world-space bounds contain or lie nearest to hitPos
		int bestIdx = -1;
		float bestDistSq = 999999999.0;
		for (int i = 0; i < found; i++)
		{
			int idx = props[i];
			float pOrigin[3], pMin[3], pMax[3];
			if (!StaticProp_GetOrigin(idx, pOrigin))
				continue;

			float dSq = GetVectorDistance(hitPos, pOrigin, true);
			if (StaticProp_GetWorldSpaceBounds(idx, pMin, pMax))
			{
				// Prefer props whose bounding box directly contains the exact crosshair hit point
				if (hitPos[0] >= pMin[0] - 8.0 && hitPos[0] <= pMax[0] + 8.0
					&& hitPos[1] >= pMin[1] - 8.0 && hitPos[1] <= pMax[1] + 8.0
					&& hitPos[2] >= pMin[2] - 8.0 && hitPos[2] <= pMax[2] + 8.0)
				{
					dSq *= 0.25;
				}
			}
			if (dSq < bestDistSq)
			{
				bestDistSq = dSq;
				bestIdx = idx;
			}
		}

		if (bestIdx == -1 || !StaticProp_GetModelName(bestIdx, modelPath, sizeof(modelPath)) || modelPath[0] == '\0')
		{
			PrintToChat(client, "%s Could not read model path for that map prop.", EXT_TAG);
			return Plugin_Handled;
		}

		StaticProp_GetAngles(bestIdx, srcAngles);
	}
	else if (hitEnt > MaxClients && IsValidEntity(hitEnt))
	{
		// Bonus: also works on existing prop_dynamic / prop_physics entities!
		char cls[32];
		GetEntityClassname(hitEnt, cls, sizeof(cls));
		if (StrContains(cls, "prop_", false) != 0)
		{
			PrintToChat(client, "%s Aim at a baked map prop or Sandbox prop!", EXT_TAG);
			return Plugin_Handled;
		}
		GetEntPropString(hitEnt, Prop_Data, "m_ModelName", modelPath, sizeof(modelPath));
		GetEntPropVector(hitEnt, Prop_Data, "m_angAbsRotation", srcAngles);
	}

	if (modelPath[0] == '\0' || !FileExists(modelPath, true))
	{
		PrintToChat(client, "%s That prop's model cannot be cloned.", EXT_TAG);
		return Plugin_Handled;
	}

	PrecacheModel(modelPath, true);

	// Spawn cleanly in front of the player (or nudged out along hit normal if nearby)
	float spawnPos[3];
	spawnPos[0] = hitPos[0] + hitNormal[0] * 32.0;
	spawnPos[1] = hitPos[1] + hitNormal[1] * 32.0;
	spawnPos[2] = hitPos[2] + hitNormal[2] * 32.0 + 12.0;

	int ent = CreateEntityByName(wantPhys ? "prop_physics_override" : "prop_dynamic_override");
	if (ent == -1)
	{
		PrintToChat(client, "%s Failed to create cloned prop.", EXT_TAG);
		return Plugin_Handled;
	}

	// Build a clean human-readable display name from the model filename
	char niceName[64];
	int lastSlash = FindCharInString(modelPath, '/', true);
	if (lastSlash != -1)
		strcopy(niceName, sizeof(niceName), modelPath[lastSlash + 1]);
	else
		strcopy(niceName, sizeof(niceName), modelPath);
	ReplaceString(niceName, sizeof(niceName), ".mdl", "", false);
	ReplaceString(niceName, sizeof(niceName), "_", " ");

	DispatchKeyValue(ent, "targetname", niceName);
	DispatchKeyValue(ent, "model", modelPath);
	DispatchKeyValue(ent, "solid", "6");
	if (wantPhys)
		DispatchKeyValue(ent, "spawnflags", "256"); // Start motion enabled
	DispatchKeyValueVector(ent, "origin", spawnPos);
	DispatchKeyValueVector(ent, "angles", srcAngles);

	if (!DispatchSpawn(ent))
	{
		AcceptEntityInput(ent, "Kill");
		PrintToChat(client, "%s Failed to spawn cloned prop.", EXT_TAG);
		return Plugin_Handled;
	}
	ActivateEntity(ent);

	if (g_bHasBuild)
	{
		if (!Build_RegisterEntityOwner(ent, client, false, wantPhys))
		{
			AcceptEntityInput(ent, "Kill");
			PrintToChat(client, "%s You've reached your Sandbox prop limit!", EXT_TAG);
			return Plugin_Handled;
		}
	}
	else if (LibraryExists("dimensions"))
	{
		Dim_TagEntityToClient(ent, client);
	}

	// Crisp 0-edict cyan scan confirmation ring + chime
	EmitSoundToClient(client, SOUND_EYEDROP, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.85, 115);
	if (g_iBeamSprite > 0)
	{
		int col[4] = { 65, 235, 255, 235 };
		TE_SetupBeamRingPoint(spawnPos, 10.0, 56.0, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.35, 2.5, 0.0, col, 12, FBEAM_FADEOUT);
		TE_SendToClient(client);
	}

	PrintToChat(client, "%s Cloned map prop \x03%s\x01 (%s)!", EXT_TAG, niceName, wantPhys ? "Physics" : "Static");
	return Plugin_Handled;
}

// =========================================================================
// 2. SafeProxy Personal Builder X-Ray (!xray — Client-Only Prop Highlight)
// =========================================================================

public Action Command_Xray(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsSandboxAllowed())
	{
		PrintToChat(client, "%s Builder X-Ray is only available in Sandbox and Trade.", EXT_TAG);
		return Plugin_Handled;
	}

	if (!g_bHasSafeProxy || !g_bHasBuild)
	{
		PrintToChat(client, "%s Builder X-Ray requires SafeProxy and TF2Sandbox.", EXT_TAG);
		return Plugin_Handled;
	}

	g_bXrayEnabled[client] = !g_bXrayEnabled[client];
	EmitSoundToClient(client, SOUND_XRAY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, g_bXrayEnabled[client] ? 120 : 85);

	if (g_bXrayEnabled[client])
	{
		int count = ApplyClientXray(client);
		PrintToChat(client, "%s Builder X-Ray \x0755FF55ON\x01 — highlighting \x03%d\x01 of your props in translucent cyan (visible ONLY to you!).", EXT_TAG, count);
	}
	else
	{
		ClearClientXray(client);
		PrintToChat(client, "%s Builder X-Ray \x07FFAA33OFF\x01.", EXT_TAG);
	}

	return Plugin_Handled;
}

int ApplyClientXray(int client)
{
	if (!g_bHasSafeProxy || !g_bHasBuild || !IsClientInGame(client))
		return 0;

	int col[4] = { 70, 235, 255, 135 };
	int count = 0;

	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (!IsValidEntity(e) || !IsValidEdict(e))
			continue;
		if (Build_ReturnEntityOwner(e) != client)
			continue;

		SafeProxy_SetProp(e, "m_nRenderMode", view_as<int>(RENDER_TRANSCOLOR), client);
		SafeProxy_SetPropColor(e, "m_clrRender", col, client);
		count++;
	}
	return count;
}

void ClearClientXray(int client)
{
	if (!g_bHasSafeProxy || !g_bHasBuild || !IsClientInGame(client))
		return;

	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (!IsValidEntity(e) || !IsValidEdict(e))
			continue;
		if (Build_ReturnEntityOwner(e) != client)
			continue;

		SafeProxy_UnsetProp(e, "m_nRenderMode", client);
		SafeProxy_UnsetProp(e, "m_clrRender", client);
	}
}

public Action Timer_RefreshXray(Handle timer)
{
	if (!g_bHasSafeProxy || !g_bHasBuild || !IsSandboxAllowed())
		return Plugin_Continue;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bXrayEnabled[i] && IsClientInGame(i))
			ApplyClientXray(i);
	}
	return Plugin_Continue;
}

// =========================================================================
// 3. Anti-Spawn-Block Guard (removes non-admin props dragged into spawn / doors)
// =========================================================================

void AddNoBuildBox(const float bMin[3], const float bMax[3])
{
	if (g_iZoneCount >= MAX_NO_BUILD_ZONES)
		return;
	g_fZoneMin[g_iZoneCount] = bMin;
	g_fZoneMax[g_iZoneCount] = bMax;
	g_iZoneCount++;
}

void CacheMapSpawnNoBuildZones()
{
	g_iZoneCount = 0;

	int ent = -1;
	float orig[3], mins[3], maxs[3], bMin[3], bMax[3];

	// 1. func_respawnroom (+48 HU doorway margin)
	while ((ent = FindEntityByClassname(ent, "func_respawnroom")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
		bMin[0] = orig[0] + mins[0] - 48.0; bMin[1] = orig[1] + mins[1] - 48.0; bMin[2] = orig[2] + mins[2] - 32.0;
		bMax[0] = orig[0] + maxs[0] + 48.0; bMax[1] = orig[1] + maxs[1] + 48.0; bMax[2] = orig[2] + maxs[2] + 48.0;
		AddNoBuildBox(bMin, bMax);
	}

	// 2. func_respawnroomvisualizer (spawn door barriers, +135 HU clearance!)
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_respawnroomvisualizer")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
		bMin[0] = orig[0] + mins[0] - 135.0; bMin[1] = orig[1] + mins[1] - 135.0; bMin[2] = orig[2] + mins[2] - 48.0;
		bMax[0] = orig[0] + maxs[0] + 135.0; bMax[1] = orig[1] + maxs[1] + 135.0; bMax[2] = orig[2] + maxs[2] + 96.0;
		AddNoBuildBox(bMin, bMax);
	}

	// 3. info_player_teamspawn (+135 HU box around spawn points)
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "info_player_teamspawn")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		bMin[0] = orig[0] - 135.0; bMin[1] = orig[1] - 135.0; bMin[2] = orig[2] - 48.0;
		bMax[0] = orig[0] + 135.0; bMax[1] = orig[1] + 135.0; bMax[2] = orig[2] + 128.0;
		AddNoBuildBox(bMin, bMax);
	}

	// 4. Spawn func_door entities (any func_door within 360 HU of an existing spawn zone gets +135 HU door clearance!)
	int baseZones = g_iZoneCount;
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_door")) != -1)
	{
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", orig);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
		float center[3];
		center[0] = orig[0] + (mins[0] + maxs[0]) * 0.5;
		center[1] = orig[1] + (mins[1] + maxs[1]) * 0.5;
		center[2] = orig[2] + (mins[2] + maxs[2]) * 0.5;

		bool nearSpawn = false;
		for (int z = 0; z < baseZones; z++)
		{
			if (center[0] >= g_fZoneMin[z][0] - 360.0 && center[0] <= g_fZoneMax[z][0] + 360.0
				&& center[1] >= g_fZoneMin[z][1] - 360.0 && center[1] <= g_fZoneMax[z][1] + 360.0
				&& center[2] >= g_fZoneMin[z][2] - 200.0 && center[2] <= g_fZoneMax[z][2] + 200.0)
			{
				nearSpawn = true;
				break;
			}
		}

		if (nearSpawn)
		{
			bMin[0] = orig[0] + mins[0] - 135.0; bMin[1] = orig[1] + mins[1] - 135.0; bMin[2] = orig[2] + mins[2] - 48.0;
			bMax[0] = orig[0] + maxs[0] + 135.0; bMax[1] = orig[1] + maxs[1] + 135.0; bMax[2] = orig[2] + maxs[2] + 96.0;
			AddNoBuildBox(bMin, bMax);
		}
	}
}

bool IsPosInNoBuildZone(const float pos[3])
{
	for (int z = 0; z < g_iZoneCount; z++)
	{
		if (pos[0] >= g_fZoneMin[z][0] && pos[0] <= g_fZoneMax[z][0]
			&& pos[1] >= g_fZoneMin[z][1] && pos[1] <= g_fZoneMax[z][1]
			&& pos[2] >= g_fZoneMin[z][2] && pos[2] <= g_fZoneMax[z][2])
		{
			return true;
		}
	}
	return false;
}

public Action Timer_SpawnZoneGuard(Handle timer)
{
	if (!g_bHasBuild || g_iZoneCount <= 0 || !IsSandboxAllowed())
		return Plugin_Continue;

	float now = GetGameTime();
	float pos[3];

	for (int e = MaxClients + 1; e < 2048; e++)
	{
		if (!IsValidEntity(e) || !IsValidEdict(e))
			continue;

		int owner = Build_ReturnEntityOwner(e);
		if (owner <= 0 || owner > MaxClients || !IsClientInGame(owner))
			continue;

		if (Build_IsAdmin(owner))
			continue;

		GetEntPropVector(e, Prop_Data, "m_vecAbsOrigin", pos);
		if (IsPosInNoBuildZone(pos))
		{
			AcceptEntityInput(e, "Kill");
			if (now >= g_fNextSpawnWarn[owner])
			{
				g_fNextSpawnWarn[owner] = now + 2.5;
				PrintToChat(owner, "%s Removed your prop — you cannot place or drag props inside spawn rooms or blocking spawn doors!", EXT_TAG);
			}
		}
	}
	return Plugin_Continue;
}
