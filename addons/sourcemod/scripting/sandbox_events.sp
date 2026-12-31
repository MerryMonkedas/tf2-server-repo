#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>

#undef REQUIRE_PLUGIN
#include <server_core>
#include <forge_economy>
#include <dimensions>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define EVT_TAG "\x07FFD700[Forge Events]\x01"

#define MDL_CRATE  "models/items/ammopack_large.mdl"
#define MDL_PINATA "models/props_gameplay/ball001.mdl"
#define SND_START  "items/spawn_item.wav"
#define SND_WIN    "misc/achievement_earned.wav"
#define SND_TICK   "ui/scored.wav"
#define SND_POP    "weapons/explode3.wav"

enum ForgeEventType
{
	Event_None = 0,
	Event_SupplyDrop = 1,
	Event_KingBeacon = 2,
	Event_GoldenPinata = 3
};

ConVar g_cvEnabled = null;
ConVar g_cvInterval = null;
ConVar g_cvMinPlayers = null;

ForgeEventType g_eActiveEvent = Event_None;
float g_fEventEndTime = 0.0;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;

// Active event entities (stored as EntRefs for 100% safety)
int g_iEventEntRefs[6];
int g_iEventEntCount = 0;

// King of the Crown state
float g_fKingPos[3];
int g_iKingPoints[MAXPLAYERS + 1];

// Golden Pinata state
int g_iPinataHP = 0;
int g_iPinataMaxHP = 500;
int g_iPinataDamage[MAXPLAYERS + 1];
float g_fPinataAnchor[3];

Handle g_hAutoTimer = null;
Handle g_hTickTimer = null;
Handle g_hHudSync = null;

public Plugin myinfo =
{
	name = "The Forge — Sandbox Micro-Events",
	author = "The Forge",
	description = "Zero-FastDL Sandbox micro-events (Supply Drop Frenzy, King of the Crown, Golden Pinata) awarding Forge XP & Credits",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Forge_AddCredits");
	MarkNativeAsOptional("Forge_AddXP");
	MarkNativeAsOptional("Dim_SetEntityDimension");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_forge_events_version", PLUGIN_VERSION, "Forge Sandbox Events version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvEnabled    = CreateConVar("sm_forge_events_enabled", "1", "Enable periodic Sandbox micro-events (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvInterval   = CreateConVar("sm_forge_events_interval", "480.0", "Seconds between automatic Sandbox micro-events", FCVAR_NONE, true, 120.0, true, 3600.0);
	g_cvMinPlayers = CreateConVar("sm_forge_events_minplayers", "4", "Minimum human players required for automatic events", FCVAR_NONE, true, 1.0, true, 32.0);

	RegConsoleCmd("sm_fevent", Command_Event, "Check active Forge micro-event (Admins: !fevent <supply|king|pinata|stop>)");
	RegConsoleCmd("sm_microevent", Command_Event, "Check active Forge micro-event (Admins: !microevent <supply|king|pinata|stop>)");

	g_hHudSync = CreateHudSynchronizer();
	ClearEventRefs();
}

public void OnMapStart()
{
	PrecacheModel(MDL_CRATE, true);
	PrecacheModel(MDL_PINATA, true);
	PrecacheSound(SND_START, true);
	PrecacheSound(SND_WIN, true);
	PrecacheSound(SND_TICK, true);
	PrecacheSound(SND_POP, true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);

	EndActiveEvent(false);

	delete g_hAutoTimer;
	float iv = (g_cvInterval != null) ? g_cvInterval.FloatValue : 480.0;
	g_hAutoTimer = CreateTimer(iv, Timer_AutoEvent, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	g_hAutoTimer = null;
	g_hTickTimer = null;
	EndActiveEvent(false);
}

public void OnPluginEnd()
{
	delete g_hAutoTimer;
	delete g_hTickTimer;
	EndActiveEvent(false);
	delete g_hHudSync;
}

public void OnClientDisconnect(int client)
{
	if (client > 0 && client <= MaxClients)
	{
		g_iKingPoints[client] = 0;
		g_iPinataDamage[client] = 0;
	}
}

bool IsSandboxModeActive()
{
	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") != FeatureStatus_Available)
		return true;
	char mode[32];
	Core_GetActiveMode(mode, sizeof(mode));
	return StrEqual(mode, "sandbox", false);
}

int CountHumans()
{
	int c = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
			c++;
	}
	return c;
}

void AwardPlayer(int client, int credits, int xp, const char[] reason)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;
	if (credits > 0 && GetFeatureStatus(FeatureType_Native, "Forge_AddCredits") == FeatureStatus_Available)
		Forge_AddCredits(client, credits, reason);
	if (xp > 0 && GetFeatureStatus(FeatureType_Native, "Forge_AddXP") == FeatureStatus_Available)
		Forge_AddXP(client, xp, "");
}

void ClearEventRefs()
{
	for (int i = 0; i < sizeof(g_iEventEntRefs); i++)
		g_iEventEntRefs[i] = INVALID_ENT_REFERENCE;
	g_iEventEntCount = 0;
}

void DestroyEventEntities()
{
	for (int i = 0; i < g_iEventEntCount; i++)
	{
		int ent = EntRefToEntIndex(g_iEventEntRefs[i]);
		if (ent > MaxClients && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}
	ClearEventRefs();
}

void TagDimensionOne(int ent)
{
	if (GetFeatureStatus(FeatureType_Native, "Dim_SetEntityDimension") == FeatureStatus_Available)
		Dim_SetEntityDimension(ent, 1);
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}

bool FindOpenSpawnPointNearPlayers(float outPos[3], float minDist, float maxDist)
{
	int candidates[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsPlayerAlive(i))
			candidates[count++] = i;
	}
	if (count == 0)
		return false;

	float basePos[3];
	for (int attempt = 0; attempt < 24; attempt++)
	{
		int pick = candidates[GetRandomInt(0, count - 1)];
		GetClientAbsOrigin(pick, basePos);

		float ang = GetRandomFloat(0.0, 6.2831853);
		float dist = GetRandomFloat(minDist, maxDist);
		float testStart[3], testEnd[3];
		testStart[0] = basePos[0] + Cosine(ang) * dist;
		testStart[1] = basePos[1] + Sine(ang) * dist;
		testStart[2] = basePos[2] + 320.0;

		testEnd[0] = testStart[0];
		testEnd[1] = testStart[1];
		testEnd[2] = basePos[2] - 512.0;

		Handle tr = TR_TraceRayFilterEx(testStart, testEnd, MASK_SOLID, RayType_EndPoint, TraceFilter_WorldOnly);
		if (TR_DidHit(tr))
		{
			float hitPos[3];
			TR_GetEndPosition(hitPos, tr);
			delete tr;

			// Verify headroom above hit point
			float hullMin[3] = { -24.0, -24.0, 4.0 };
			float hullMax[3] = {  24.0,  24.0, 72.0 };
			Handle htr = TR_TraceHullFilterEx(hitPos, hitPos, hullMin, hullMax, MASK_SOLID, TraceFilter_WorldOnly);
			bool clear = !TR_DidHit(htr);
			delete htr;

			if (clear)
			{
				outPos[0] = hitPos[0];
				outPos[1] = hitPos[1];
				outPos[2] = hitPos[2] + 6.0;
				return true;
			}
		}
		else
		{
			delete tr;
		}
	}

	// Fallback right near a living player
	GetClientAbsOrigin(candidates[0], outPos);
	outPos[2] += 16.0;
	return true;
}

// =========================================================================
// Commands & Auto Scheduler
// =========================================================================

public Action Timer_AutoEvent(Handle timer)
{
	if (g_cvEnabled == null || !g_cvEnabled.BoolValue)
		return Plugin_Continue;
	if (g_eActiveEvent != Event_None || !IsSandboxModeActive())
		return Plugin_Continue;
	int minP = (g_cvMinPlayers != null) ? g_cvMinPlayers.IntValue : 4;
	if (CountHumans() < minP)
		return Plugin_Continue;

	ForgeEventType pick = view_as<ForgeEventType>(GetRandomInt(1, 3));
	StartEvent(pick);
	return Plugin_Continue;
}

public Action Command_Event(int client, int args)
{
	if (client > 0 && !IsClientInGame(client))
		return Plugin_Handled;

	bool isAdmin = (client == 0 || CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true));

	if (args == 0)
	{
		if (g_eActiveEvent == Event_None)
		{
			if (isAdmin)
				ReplyToCommand(client, "[Forge Events] No event active. Start one with: !fevent <supply|king|pinata|stop>");
			else
				ReplyToCommand(client, "[Forge Events] No micro-event is running right now — events trigger automatically in Sandbox!");
		}
		else
		{
			int rem = RoundToCeil(g_fEventEndTime - GetGameTime());
			if (rem < 0) rem = 0;
			ReplyToCommand(client, "[Forge Events] Active event has %ds remaining!", rem);
		}
		return Plugin_Handled;
	}

	if (!isAdmin)
	{
		ReplyToCommand(client, "[Forge Events] Only admins can start or stop events manually.");
		return Plugin_Handled;
	}

	char arg[24];
	GetCmdArg(1, arg, sizeof(arg));

	if (StrEqual(arg, "stop", false) || StrEqual(arg, "cancel", false))
	{
		if (g_eActiveEvent == Event_None)
		{
			ReplyToCommand(client, "[Forge Events] No active event to stop.");
			return Plugin_Handled;
		}
		EndActiveEvent(true);
		PrintToChatAll("%s Current micro-event was stopped by an admin.", EVT_TAG);
		return Plugin_Handled;
	}

	if (!IsSandboxModeActive())
	{
		ReplyToCommand(client, "[Forge Events] Micro-events can only be started in Sandbox mode.");
		return Plugin_Handled;
	}

	if (StrEqual(arg, "supply", false) || StrEqual(arg, "drop", false))
		StartEvent(Event_SupplyDrop);
	else if (StrEqual(arg, "king", false) || StrEqual(arg, "crown", false))
		StartEvent(Event_KingBeacon);
	else if (StrEqual(arg, "pinata", false) || StrEqual(arg, "ball", false))
		StartEvent(Event_GoldenPinata);
	else
		ReplyToCommand(client, "[Forge Events] Usage: !fevent <supply|king|pinata|stop>");

	return Plugin_Handled;
}

// =========================================================================
// Event Lifecycle
// =========================================================================

void StartEvent(ForgeEventType ev)
{
	EndActiveEvent(false);

	g_eActiveEvent = ev;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_iKingPoints[i] = 0;
		g_iPinataDamage[i] = 0;
	}

	if (ev == Event_SupplyDrop)
	{
		g_fEventEndTime = GetGameTime() + 90.0;
		int spawned = 0;
		for (int i = 0; i < 3; i++)
		{
			float pos[3];
			if (!FindOpenSpawnPointNearPlayers(pos, 250.0, 1200.0))
				continue;

			int crate = CreateEntityByName("prop_dynamic_override");
			if (crate <= MaxClients || !IsValidEntity(crate))
				continue;

			SetEntityModel(crate, MDL_CRATE);
			DispatchKeyValue(crate, "solid", "6");
			DispatchKeyValue(crate, "modelscale", "1.8");
			DispatchSpawn(crate);
			TeleportEntity(crate, pos, NULL_VECTOR, NULL_VECTOR);
			SetEntProp(crate, Prop_Data, "m_takedamage", 2);
			SetEntProp(crate, Prop_Data, "m_iHealth", 99999);
			SetEntityRenderColor(crate, 255, 215, 0, 255);
			TagDimensionOne(crate);
			SDKHook(crate, SDKHook_OnTakeDamage, Hook_SupplyCrateDamaged);

			g_iEventEntRefs[g_iEventEntCount++] = EntIndexToEntRef(crate);
			spawned++;
		}

		if (spawned == 0)
		{
			EndActiveEvent(false);
			return;
		}

		EmitSoundToAll(SND_START);
		PrintToChatAll("%s \x07FFD700SUPPLY DROP FRENZY!\x01 %d Golden Supply Crates dropped nearby — touch or shoot one for \x0755FF55+150 Credits & +75 XP\x01!", EVT_TAG, spawned);
	}
	else if (ev == Event_KingBeacon)
	{
		float pos[3];
		if (!FindOpenSpawnPointNearPlayers(pos, 200.0, 900.0))
		{
			EndActiveEvent(false);
			return;
		}
		g_fKingPos = pos;
		g_fEventEndTime = GetGameTime() + 60.0;

		EmitSoundToAll(SND_START);
		PrintToChatAll("%s \x07FFD700KING OF THE CROWN!\x01 Stand inside the golden beacon ring for 60s to earn Credits, XP & the \x0755FF55+250 Credit\x01 crown bonus!", EVT_TAG);
	}
	else if (ev == Event_GoldenPinata)
	{
		float pos[3];
		if (!FindOpenSpawnPointNearPlayers(pos, 200.0, 750.0))
		{
			EndActiveEvent(false);
			return;
		}
		pos[2] += 110.0;
		g_fPinataAnchor = pos;
		g_iPinataMaxHP = 500;
		g_iPinataHP = g_iPinataMaxHP;
		g_fEventEndTime = GetGameTime() + 75.0;

		int ball = CreateEntityByName("prop_dynamic_override");
		if (ball <= MaxClients || !IsValidEntity(ball))
		{
			EndActiveEvent(false);
			return;
		}

		SetEntityModel(ball, MDL_PINATA);
		DispatchKeyValue(ball, "solid", "6");
		DispatchKeyValue(ball, "modelscale", "2.2");
		DispatchSpawn(ball);
		TeleportEntity(ball, pos, NULL_VECTOR, NULL_VECTOR);
		SetEntProp(ball, Prop_Data, "m_takedamage", 2);
		SetEntProp(ball, Prop_Data, "m_iHealth", 99999);
		SetEntityRenderColor(ball, 255, 215, 0, 255);
		TagDimensionOne(ball);
		SDKHook(ball, SDKHook_OnTakeDamage, Hook_PinataDamaged);

		g_iEventEntRefs[g_iEventEntCount++] = EntIndexToEntRef(ball);

		EmitSoundToAll(SND_START);
		PrintToChatAll("%s \x07FFD700GOLDEN PINATA HUNT!\x01 Shoot the giant floating Golden Pinata (500 HP) to pop it for \x0755FF55+250 Credits & +125 XP\x01!", EVT_TAG);
	}

	delete g_hTickTimer;
	g_hTickTimer = CreateTimer(0.5, Timer_EventTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void EndActiveEvent(bool announce)
{
	if (g_eActiveEvent == Event_KingBeacon && announce)
	{
		int bestClient = 0;
		int bestPts = 0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && g_iKingPoints[i] > bestPts)
			{
				bestPts = g_iKingPoints[i];
				bestClient = i;
			}
		}
		if (bestClient > 0)
		{
			AwardPlayer(bestClient, 250, 150, "King of the Crown Winner");
			EmitSoundToAll(SND_WIN);
			PrintToChatAll("%s \x03%N\x01 won \x07FFD700King of the Crown\x01 (+250 Credits & +150 XP)!", EVT_TAG, bestClient);
		}
		else
		{
			PrintToChatAll("%s King of the Crown ended with no winner!", EVT_TAG);
		}
	}
	else if (g_eActiveEvent != Event_None && announce)
	{
		PrintToChatAll("%s Micro-event ended! Watch for the next one soon.", EVT_TAG);
	}

	DestroyEventEntities();
	g_eActiveEvent = Event_None;
	g_fEventEndTime = 0.0;
	delete g_hTickTimer;
}

// =========================================================================
// Event Tick & Interactions
// =========================================================================

public Action Timer_EventTick(Handle timer)
{
	if (g_eActiveEvent == Event_None)
	{
		g_hTickTimer = null;
		return Plugin_Stop;
	}

	float now = GetGameTime();
	if (now >= g_fEventEndTime)
	{
		g_hTickTimer = null; // returning Plugin_Stop closes this handle
		EndActiveEvent(true);
		return Plugin_Stop;
	}

	int rem = RoundToCeil(g_fEventEndTime - now);

	if (g_eActiveEvent == Event_SupplyDrop)
	{
		int aliveCrates = 0;
		float cPos[3], pPos[3];
		for (int i = 0; i < g_iEventEntCount; i++)
		{
			int crate = EntRefToEntIndex(g_iEventEntRefs[i]);
			if (crate <= MaxClients || !IsValidEntity(crate))
				continue;

			aliveCrates++;
			GetEntPropVector(crate, Prop_Send, "m_vecOrigin", cPos);
			DrawGoldenBeacon(cPos, 110.0);

			// Check player touch proximity
			for (int c = 1; c <= MaxClients; c++)
			{
				if (!IsClientInGame(c) || IsFakeClient(c) || !IsPlayerAlive(c))
					continue;
				GetClientAbsOrigin(c, pPos);
				if (GetVectorDistance(cPos, pPos) <= 85.0)
				{
					ClaimSupplyCrate(c, crate, i);
					aliveCrates--;
					break;
				}
			}
		}

		if (aliveCrates <= 0)
		{
			g_hTickTimer = null;
			EndActiveEvent(false);
			PrintToChatAll("%s All Golden Supply Crates have been claimed!", EVT_TAG);
			return Plugin_Stop;
		}

		ShowEventHud("SUPPLY DROP FRENZY | %d crate(s) left | %ds", aliveCrates, rem);
	}
	else if (g_eActiveEvent == Event_KingBeacon)
	{
		DrawGoldenBeacon(g_fKingPos, 190.0);

		int leader = 0, bestPts = 0;
		float pPos[3];
		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || IsFakeClient(c))
				continue;
			if (IsPlayerAlive(c))
			{
				GetClientAbsOrigin(c, pPos);
				if (GetVectorDistance(g_fKingPos, pPos) <= 195.0)
				{
					g_iKingPoints[c]++;
					if (g_iKingPoints[c] % 10 == 0) // every 5 seconds inside ring
					{
						AwardPlayer(c, 15, 10, "King of the Crown Hold");
						EmitSoundToClient(c, SND_TICK);
					}
				}
			}
			if (g_iKingPoints[c] > bestPts)
			{
				bestPts = g_iKingPoints[c];
				leader = c;
			}
		}

		if (leader > 0)
			ShowEventHud("KING OF THE CROWN | Leader: %N (%d pts) | %ds", leader, bestPts, rem);
		else
			ShowEventHud("KING OF THE CROWN | Stand in the Golden Ring! | %ds", rem);
	}
	else if (g_eActiveEvent == Event_GoldenPinata)
	{
		int ball = (g_iEventEntCount > 0) ? EntRefToEntIndex(g_iEventEntRefs[0]) : -1;
		if (ball <= MaxClients || !IsValidEntity(ball))
		{
			g_hTickTimer = null;
			EndActiveEvent(false);
			return Plugin_Stop;
		}

		// Bob gently in a figure-8 orbit around anchor
		float orbitPos[3];
		orbitPos[0] = g_fPinataAnchor[0] + Cosine(now * 1.1) * 140.0;
		orbitPos[1] = g_fPinataAnchor[1] + Sine(now * 1.6) * 140.0;
		orbitPos[2] = g_fPinataAnchor[2] + Sine(now * 2.4) * 32.0;
		float ang[3];
		ang[1] = (now * 95.0) % 360.0;
		TeleportEntity(ball, orbitPos, ang, NULL_VECTOR);
		DrawGoldenBeacon(orbitPos, 85.0);

		ShowEventHud("GOLDEN PINATA | HP: %d / %d | %ds", g_iPinataHP, g_iPinataMaxHP, rem);
	}

	return Plugin_Continue;
}

void DrawGoldenBeacon(const float pos[3], float radius)
{
	if (g_iBeamSprite == -1)
		return;
	int gold[4] = { 255, 215, 0, 220 };
	float ringPos[3];
	ringPos[0] = pos[0];
	ringPos[1] = pos[1];
	ringPos[2] = pos[2] + 10.0;
	TE_SetupBeamRingPoint(ringPos, 16.0, radius, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.55, 4.0, 0.0, gold, 10, 0);
	TE_SendToAll();
}

void ShowEventHud(const char[] fmt, any ...)
{
	if (g_hHudSync == null)
		return;
	char msg[160];
	VFormat(msg, sizeof(msg), fmt, 2);
	SetHudTextParams(-1.0, 0.14, 0.65, 255, 215, 0, 230, 0, 0.0, 0.0, 0.0);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
			ShowSyncHudText(i, g_hHudSync, "%s", msg);
	}
}

void ClaimSupplyCrate(int client, int crate, int refIdx)
{
	g_iEventEntRefs[refIdx] = INVALID_ENT_REFERENCE;
	AcceptEntityInput(crate, "Kill");

	AwardPlayer(client, 150, 75, "Golden Supply Drop");
	EmitSoundToAll(SND_WIN);
	PrintToChatAll("%s \x03%N\x01 claimed a \x07FFD700Golden Supply Crate\x01 (+150 Credits & +75 XP)!", EVT_TAG, client);
}

public Action Hook_SupplyCrateDamaged(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (g_eActiveEvent != Event_SupplyDrop || attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker))
		return Plugin_Handled;

	for (int i = 0; i < g_iEventEntCount; i++)
	{
		if (EntRefToEntIndex(g_iEventEntRefs[i]) == victim)
		{
			ClaimSupplyCrate(attacker, victim, i);
			break;
		}
	}
	return Plugin_Handled;
}

public Action Hook_PinataDamaged(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (g_eActiveEvent != Event_GoldenPinata || attacker <= 0 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker))
		return Plugin_Handled;

	int dmg = RoundToCeil(damage);
	if (dmg < 10) dmg = 10;
	if (dmg > 75) dmg = 75; // Cap per-shot so everyone gets a chance to shoot it

	g_iPinataHP -= dmg;
	g_iPinataDamage[attacker] += dmg;

	if (g_iPinataHP <= 0)
	{
		float pos[3];
		GetEntPropVector(victim, Prop_Send, "m_vecOrigin", pos);
		EmitAmbientSound(SND_POP, pos);
		EmitSoundToAll(SND_WIN);

		AwardPlayer(attacker, 250, 125, "Golden Pinata Pop");
		PrintToChatAll("%s \x03%N\x01 popped the \x07FFD700Golden Pinata\x01 (+250 Credits & +125 XP)!", EVT_TAG, attacker);

		// Participation bonus for everyone else who damaged it
		for (int i = 1; i <= MaxClients; i++)
		{
			if (i != attacker && IsClientInGame(i) && !IsFakeClient(i) && g_iPinataDamage[i] > 0)
				AwardPlayer(i, 50, 25, "Golden Pinata Assist");
		}

		EndActiveEvent(false);
	}
	else
	{
		EmitSoundToClient(attacker, SND_TICK);
	}
	return Plugin_Handled;
}
