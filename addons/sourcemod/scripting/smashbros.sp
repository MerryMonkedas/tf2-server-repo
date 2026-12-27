#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#define PLUGIN_VERSION "1.1.0"
#define SB_TAG "\x07FFAA00[Smash Bros]\x01"

ConVar g_cvEnabled;
ConVar g_cvStocks;
ConVar g_cvKnockbackScale;
ConVar g_cvDoubleJumps;

int g_iDamagePct[MAXPLAYERS + 1];
int g_iStocks[MAXPLAYERS + 1];
int g_iAirJumpsUsed[MAXPLAYERS + 1];
bool g_bWasJumping[MAXPLAYERS + 1];
bool g_bRoundActive = false;
float g_fGiantUntil[MAXPLAYERS + 1];
float g_fHitstunUntil[MAXPLAYERS + 1];

int g_iSmashOrbRef = INVALID_ENT_REFERENCE;
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
Handle g_hHudSync = null;
Handle g_hHudTimer = null;
Handle g_hOrbTimer = null;
Handle g_hOobTimer = null;
float g_fLowestSpawnZ = -32768.0;
bool g_bHasLowestSpawnZ = false;

public Plugin myinfo =
{
	name        = "TF2 Super Smash Bros",
	author      = "Monkedas",
	description = "Modern SM 1.13 Super Smash Bros gamemode for sb_* maps (Damage %, Knockback scaling, Stocks, Double-Jump, Smash Orbs)",
	version     = PLUGIN_VERSION,
	url         = ""
};

public void OnPluginStart()
{
	g_cvEnabled        = CreateConVar("sm_sb_enabled", "1", "Enable Super Smash Bros mechanics (0 = Off, 1 = On)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvStocks         = CreateConVar("sm_sb_stocks", "3", "Starting stocks (lives) per round", FCVAR_NOTIFY, true, 1.0, true, 10.0);
	g_cvKnockbackScale = CreateConVar("sm_sb_knockback_scale", "1.0", "Global knockback multiplier", FCVAR_NONE, true, 0.25, true, 3.0);
	g_cvDoubleJumps    = CreateConVar("sm_sb_doublejumps", "1", "Extra mid-air jumps for all classes (0-3)", FCVAR_NONE, true, 0.0, true, 3.0);

	g_hHudSync = CreateHudSynchronizer();

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("arena_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("teamplay_round_win", Event_RoundEnd, EventHookMode_PostNoCopy);
	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);

	AddCommandListener(Listener_Suicide, "kill");
	AddCommandListener(Listener_Suicide, "explode");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			SDKHook(i, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
			ResetPlayerState(i, true);
		}
	}
}

public void OnMapStart()
{
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	PrecacheModel("models/props_halloween/halloween_gift.mdl", true);

	PrecacheSound("items/powerup_pickup_crits.wav", true);
	PrecacheSound("weapons/demo_charge_windup1.wav", true);
	PrecacheSound("misc/halloween/spell_athletic.wav", true);
	PrecacheSound("vo/announcer_am_lastmanalive01.mp3", true);

	g_iSmashOrbRef = INVALID_ENT_REFERENCE;
	g_bRoundActive = true;

	// Low airaccelerate so launched players cannot easily airstrafe back to the stage
	ConVar cvAirAccel = FindConVar("sv_airaccelerate");
	if (cvAirAccel != null)
		cvAirAccel.IntValue = 3;

	// Disable TF2 Arena's 1v1 spectator queue so all players can join the round
	ConVar cvArenaQueue = FindConVar("tf_arena_use_queue");
	if (cvArenaQueue != null)
		cvArenaQueue.IntValue = 0;

	CacheLowestSpawnZ();

	delete g_hHudTimer;
	g_hHudTimer = CreateTimer(0.2, Timer_SmashHudTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	delete g_hOrbTimer;
	g_hOrbTimer = CreateTimer(25.0, Timer_SpawnSmashOrb, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	delete g_hOobTimer;
	g_hOobTimer = CreateTimer(0.4, Timer_CheckOutOfBounds, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	delete g_hHudTimer;
	delete g_hOrbTimer;
	delete g_hOobTimer;
	DestroySmashOrb();
	g_bRoundActive = false;
}

public void OnPluginEnd()
{
	delete g_hHudTimer;
	delete g_hOrbTimer;
	delete g_hOobTimer;
	DestroySmashOrb();
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && HasEntProp(i, Prop_Send, "m_flModelScale"))
			SetEntPropFloat(i, Prop_Send, "m_flModelScale", 1.0);
	}
}

public void OnClientPutInServer(int client)
{
	SDKHook(client, SDKHook_OnTakeDamage, Hook_OnTakeDamage);
	ResetPlayerState(client, true);
}

public void OnClientDisconnect(int client)
{
	ResetPlayerState(client, true);
}

void ResetPlayerState(int client, bool resetStocks)
{
	g_iDamagePct[client] = 0;
	g_iAirJumpsUsed[client] = 0;
	g_bWasJumping[client] = false;
	g_fGiantUntil[client] = 0.0;
	g_fHitstunUntil[client] = 0.0;
	if (resetStocks)
		g_iStocks[client] = g_cvStocks.IntValue;
}

void ConsumeStockAndRespawn(int client, const char[] reason)
{
	g_iStocks[client]--;
	g_iDamagePct[client] = 0;
	g_iAirJumpsUsed[client] = 0;
	g_fGiantUntil[client] = 0.0;
	g_fHitstunUntil[client] = 0.0;
	if (HasEntProp(client, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);

	TF2_RemoveCondition(client, TFCond_OnFire);
	TF2_RemoveCondition(client, TFCond_Bleeding);

	int maxHp = GetEntProp(client, Prop_Data, "m_iMaxHealth");
	if (maxHp > 0)
		SetEntityHealth(client, maxHp);

	TeleportToTeamSpawn(client);
	TF2_AddCondition(client, TFCond_Ubercharged, 3.0);

	EmitSoundToAll("vo/announcer_am_lastmanalive01.mp3", client, SNDCHAN_AUTO, 75);
	PrintToChatAll("%s \x03%N\x01 %s (\x07FFCC00%d stock(s)\x01 left)", SB_TAG, client, reason, g_iStocks[client]);
}

public Action Listener_Suicide(int client, const char[] command, int argc)
{
	if (!g_cvEnabled.BoolValue || !g_bRoundActive)
		return Plugin_Continue;
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	if (g_iStocks[client] > 1)
	{
		ConsumeStockAndRespawn(client, "self-destructed!");
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

void CacheLowestSpawnZ()
{
	g_bHasLowestSpawnZ = false;
	g_fLowestSpawnZ = 99999.0;

	int ent = -1;
	float pos[3];
	while ((ent = FindEntityByClassname(ent, "info_player_teamspawn")) != -1)
	{
		if (!IsValidEntity(ent))
			continue;
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
		if (pos[2] < g_fLowestSpawnZ)
		{
			g_fLowestSpawnZ = pos[2];
			g_bHasLowestSpawnZ = true;
		}
	}
}

public Action Timer_CheckOutOfBounds(Handle timer)
{
	if (!g_cvEnabled.BoolValue || !g_bRoundActive)
		return Plugin_Continue;

	float pos[3];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || !IsPlayerAlive(i))
			continue;

		GetClientAbsOrigin(i, pos);
		bool fellOut = (TR_PointOutsideWorld(pos) || (g_bHasLowestSpawnZ && pos[2] < g_fLowestSpawnZ - 1500.0));
		if (fellOut)
		{
			if (g_iStocks[i] > 1)
			{
				ConsumeStockAndRespawn(i, "fell out of bounds!");
			}
			else
			{
				ForcePlayerSuicide(i);
			}
		}
	}
	return Plugin_Continue;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bRoundActive = true;
	CacheLowestSpawnZ();
	DestroySmashOrb();
	for (int i = 1; i <= MaxClients; i++)
	{
		ResetPlayerState(i, true);
	}
	PrintToChatAll("%s \x03FIGHT!\x01 Knock opponents off the stage! Each player has \x07FFCC00%d stocks\x01.", SB_TAG, g_cvStocks.IntValue);
}

public void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	g_bRoundActive = false;
	DestroySmashOrb();
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnabled.BoolValue)
		return;

	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return;

	g_iDamagePct[client] = 0;
	g_iAirJumpsUsed[client] = 0;
	g_fGiantUntil[client] = 0.0;
	if (HasEntProp(client, Prop_Send, "m_flModelScale"))
		SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.0);

	// 3s spawn invulnerability
	TF2_AddCondition(client, TFCond_Ubercharged, 3.0);
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_cvEnabled.BoolValue || !g_bRoundActive)
		return;

	int victim = GetClientOfUserId(event.GetInt("userid"));
	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
		return;

	g_iDamagePct[victim] = 0;
	g_fGiantUntil[victim] = 0.0;

	if (g_iStocks[victim] > 0)
		g_iStocks[victim]--;

	if (g_iStocks[victim] > 0)
	{
		PrintToChat(victim, "%s Ring out! You have \x07FFCC00%d stock(s)\x01 remaining.", SB_TAG, g_iStocks[victim]);
		CreateTimer(2.2, Timer_RespawnStock, GetClientUserId(victim), TIMER_FLAG_NO_MAPCHANGE);
	}
	else
	{
		PrintToChatAll("%s \x03%N\x01 has been \x07FF4444ELIMINATED\x01!", SB_TAG, victim);
		CheckRoundWinByStocks();
	}
}

public Action Timer_RespawnStock(Handle timer, int userId)
{
	if (!g_bRoundActive)
		return Plugin_Stop;

	int client = GetClientOfUserId(userId);
	if (client <= 0 || !IsClientInGame(client) || IsPlayerAlive(client))
		return Plugin_Stop;

	int team = GetClientTeam(client);
	if ((team == 2 || team == 3) && g_iStocks[client] > 0)
	{
		TF2_RespawnPlayer(client);
	}
	return Plugin_Stop;
}

void CheckRoundWinByStocks()
{
	int redAlive = 0, bluAlive = 0;
	int redTotal = 0, bluTotal = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
			continue;
		int team = GetClientTeam(i);
		if (team == 2)
		{
			redTotal++;
			if (g_iStocks[i] > 0) redAlive++;
		}
		else if (team == 3)
		{
			bluTotal++;
			if (g_iStocks[i] > 0) bluAlive++;
		}
	}

	if (redTotal == 0 || bluTotal == 0)
		return;

	if (redAlive == 0 && bluAlive > 0)
		ForceTeamRoundWin(3);
	else if (bluAlive == 0 && redAlive > 0)
		ForceTeamRoundWin(2);
}

void ForceTeamRoundWin(int team)
{
	int ent = FindEntityByClassname(-1, "game_round_win");
	if (ent == -1)
	{
		ent = CreateEntityByName("game_round_win");
		if (ent == -1)
			return;
		DispatchSpawn(ent);
	}
	SetVariantInt(team);
	AcceptEntityInput(ent, "SetTeam");
	AcceptEntityInput(ent, "RoundWin");
}

// =========================================================================
// Core Smash Bros Damage % -> Knockback Conversion
// =========================================================================

bool TeleportToTeamSpawn(int client)
{
	int team = GetClientTeam(client);
	int spawns[64];
	int count = 0;

	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "info_player_teamspawn")) != -1 && count < 64)
	{
		int entTeam = GetEntProp(ent, Prop_Data, "m_iTeamNum");
		if (entTeam == 0 || entTeam == team)
			spawns[count++] = ent;
	}

	if (count == 0)
	{
		ent = -1;
		while ((ent = FindEntityByClassname(ent, "info_player_start")) != -1 && count < 64)
			spawns[count++] = ent;
	}

	if (count == 0)
		return false;

	int chosen = spawns[GetRandomInt(0, count - 1)];
	float pos[3], ang[3], zeroVel[3];
	GetEntPropVector(chosen, Prop_Send, "m_vecOrigin", pos);
	GetEntPropVector(chosen, Prop_Send, "m_angRotation", ang);
	pos[2] += 12.0;
	TeleportEntity(client, pos, ang, zeroVel);
	return true;
}

public Action Hook_OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3])
{
	if (!g_cvEnabled.BoolValue)
		return Plugin_Continue;

	// Check for map blast-zone trigger_hurt FIRST (before DMG_FALL block!)
	// Some sb_* maps use DMG_FALL or non-lethal damage ticks (e.g. 50-100 dmg) on their out-of-bounds trigger_hurt!
	bool isTriggerHurt = false;
	if (inflictor > MaxClients && IsValidEntity(inflictor))
	{
		char infCls[32];
		GetEntityClassname(inflictor, infCls, sizeof(infCls));
		if (StrEqual(infCls, "trigger_hurt", false))
			isTriggerHurt = true;
	}

	if (isTriggerHurt)
	{
		if (g_bRoundActive)
		{
			if (g_iStocks[victim] > 1)
			{
				ConsumeStockAndRespawn(victim, "was knocked out!");
				damage = 0.0;
				return Plugin_Handled;
			}
			// Final stock: force instant elimination so they don't get stuck ticking in a weak trigger_hurt
			damage = 99999.0;
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}

	// Never take normal landing fall damage in Smash Bros
	if (damagetype & DMG_FALL)
	{
		damage = 0.0;
		return Plugin_Handled;
	}

	// Other environmental / world kill-zone ring-out handling!
	if (attacker <= 0 || attacker > MaxClients)
	{
		if (g_bRoundActive && damage >= float(GetClientHealth(victim)))
		{
			if (g_iStocks[victim] > 1)
			{
				ConsumeStockAndRespawn(victim, "was knocked out!");
				damage = 0.0;
				return Plugin_Handled;
			}
		}
		return Plugin_Continue;
	}

	// Allow self-damage rocket/sticky jumping without ever killing yourself
	if (attacker == victim)
	{
		damage *= 0.15;
		if (damage >= float(GetClientHealth(victim)))
		{
			damage = 0.0;
			return Plugin_Handled;
		}
		return Plugin_Changed;
	}

	if (!IsClientInGame(attacker) || !IsClientInGame(victim) || GetClientTeam(attacker) == GetClientTeam(victim))
		return Plugin_Continue;

	if (TF2_IsPlayerInCondition(victim, TFCond_Ubercharged))
		return Plugin_Continue;

	// Detect Damage-over-Time ticks (Afterburn, Bleed, Poison):
	// They build Smash % cleanly, but do NOT launch the victim!
	bool isDotTick = false;
	if ((damagetype & (DMG_BURN | DMG_POISON | DMG_ACID)) && damage <= 12.0)
		isDotTick = true;
	else if ((damagetype & DMG_SLASH) && damage <= 8.0 && (weapon == -1 || TF2_IsPlayerInCondition(victim, TFCond_Bleeding)))
		isDotTick = true;

	// Add damage to victim's Smash %
	int addedPct = RoundToNearest(damage * 0.65);
	if (addedPct < 1)
		addedPct = 1;

	g_iDamagePct[victim] += addedPct;
	if (g_iDamagePct[victim] > 999)
		g_iDamagePct[victim] = 999;

	// Keep victim alive so only ring-outs eliminate them
	int maxHp = GetEntProp(victim, Prop_Data, "m_iMaxHealth");
	if (maxHp > 0 && GetClientHealth(victim) < maxHp)
		SetEntityHealth(victim, maxHp);

	if (isDotTick)
	{
		damage = 0.0;
		return Plugin_Changed;
	}

	// Calculate Smash knockback vector from attacker -> victim
	float aPos[3], vPos[3], launch[3];
	GetClientAbsOrigin(attacker, aPos);
	GetClientAbsOrigin(victim, vPos);

	MakeVectorFromPoints(aPos, vPos, launch);
	launch[2] = 0.0;
	if (GetVectorLength(launch) < 1.0)
	{
		float ang[3];
		GetClientEyeAngles(attacker, ang);
		GetAngleVectors(ang, launch, NULL_VECTOR, NULL_VECTOR);
		launch[2] = 0.0;
	}
	NormalizeVector(launch, launch);

	// True weapon-power scaling: weak chip shots barely nudge, heavy rockets/melee/crits send players flying!
	float powerFactor = Pow(damage / 45.0, 0.85);
	if (powerFactor < 0.14) powerFactor = 0.14;
	if (powerFactor > 2.60) powerFactor = 2.60;

	float pctScale = 1.0 + (float(g_iDamagePct[victim]) / 65.0);

	// Giant attacker deals +40% extra launch
	if (g_fGiantUntil[attacker] > GetGameTime())
		powerFactor *= 1.4;

	float force = 310.0 * powerFactor * pctScale * g_cvKnockbackScale.FloatValue;
	if (force > 2400.0)
		force = 2400.0;

	ScaleVector(launch, force);
	float upLift = (180.0 + (float(g_iDamagePct[victim]) * 2.2)) * (0.45 + 0.55 * powerFactor);
	if (upLift > 950.0)
		upLift = 950.0;
	launch[2] = upLift;

	TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, launch);

	// Apply Smash Bros hitstun scaled by knockback force (0.30s..1.05s) so double jump can't instantly cancel launches!
	float hitstun = 0.30 + (force / 2400.0) * 0.75;
	if (hitstun > 1.05)
		hitstun = 1.05;
	float until = GetGameTime() + hitstun;
	if (until > g_fHitstunUntil[victim])
		g_fHitstunUntil[victim] = until;

	damage = 0.0;
	return Plugin_Changed;
}

// =========================================================================
// Universal Mid-Air Double Jump (Recovery with Hitstun Lockout)
// =========================================================================

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!g_cvEnabled.BoolValue || !IsClientInGame(client) || !IsPlayerAlive(client))
		return Plugin_Continue;

	int flags = GetEntityFlags(client);
	if (flags & FL_ONGROUND)
	{
		g_iAirJumpsUsed[client] = 0;
		g_bWasJumping[client] = ((buttons & IN_JUMP) != 0);
		return Plugin_Continue;
	}

	// Block mid-air jumping (including Scout's native double jump) during Smash hitstun
	if (GetGameTime() < g_fHitstunUntil[client])
	{
		buttons &= ~IN_JUMP;
		g_bWasJumping[client] = true;
		return Plugin_Changed;
	}

	bool pressingJump = ((buttons & IN_JUMP) != 0);
	int maxJumps = g_cvDoubleJumps.IntValue;

	// Scout already has his own native double jump; grant universal recovery jump to all other classes
	if (TF2_GetPlayerClass(client) != TFClass_Scout && pressingJump && !g_bWasJumping[client] && maxJumps > 0 && g_iAirJumpsUsed[client] < maxJumps)
	{
		g_iAirJumpsUsed[client]++;

		float curVel[3];
		GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
		// Preserve horizontal knockback momentum and apply controlled vertical recovery boost
		curVel[2] = (curVel[2] < 0.0) ? 310.0 : (curVel[2] + 180.0);
		if (curVel[2] > 360.0)
			curVel[2] = 360.0;
		TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, curVel);

		float pos[3];
		GetClientAbsOrigin(client, pos);
		EmitRing(pos, 10.0, 75.0, 220, 240, 255, 0.35);
		EmitAmbientSound("weapons/demo_charge_windup1.wav", pos, client, 75, SND_NOFLAGS, 0.5, 140);
	}

	g_bWasJumping[client] = pressingJump;
	return Plugin_Continue;
}

// =========================================================================
// Smash Orb Powerups & HUD Tick
// =========================================================================

void DestroySmashOrb()
{
	if (g_iSmashOrbRef != INVALID_ENT_REFERENCE)
	{
		int ent = EntRefToEntIndex(g_iSmashOrbRef);
		if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
			AcceptEntityInput(ent, "Kill");
	}
	g_iSmashOrbRef = INVALID_ENT_REFERENCE;
}

public Action Timer_SpawnSmashOrb(Handle timer)
{
	if (!g_cvEnabled.BoolValue || !g_bRoundActive)
		return Plugin_Continue;

	if (g_iSmashOrbRef != INVALID_ENT_REFERENCE && EntRefToEntIndex(g_iSmashOrbRef) != INVALID_ENT_REFERENCE)
		return Plugin_Continue;

	int alive[MAXPLAYERS + 1];
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsPlayerAlive(i) && !IsFakeClient(i))
			alive[count++] = i;
	}
	if (count == 0)
		return Plugin_Continue;

	float pos[3];
	GetClientAbsOrigin(alive[GetRandomInt(0, count - 1)], pos);
	pos[0] += GetRandomFloat(-140.0, 140.0);
	pos[1] += GetRandomFloat(-140.0, 140.0);
	pos[2] += 48.0;

	int orb = CreateEntityByName("prop_dynamic_override");
	if (orb == -1)
		return Plugin_Continue;

	DispatchKeyValue(orb, "model", "models/props_halloween/halloween_gift.mdl");
	DispatchKeyValue(orb, "solid", "0");
	DispatchKeyValueVector(orb, "origin", pos);
	DispatchSpawn(orb);
	SetEntityRenderColor(orb, 255, 220, 50, 255);

	g_iSmashOrbRef = EntIndexToEntRef(orb);
	EmitRing(pos, 15.0, 160.0, 255, 215, 40, 0.8);
	PrintToChatAll("%s A glowing \x07FFCC00Smash Orb\x01 appeared! Grab it for a powerup!", SB_TAG);
	return Plugin_Continue;
}

public Action Timer_SmashHudTick(Handle timer)
{
	if (!g_cvEnabled.BoolValue)
		return Plugin_Continue;

	float now = GetGameTime();

	// Check Smash Orb pickup
	if (g_iSmashOrbRef != INVALID_ENT_REFERENCE)
	{
		int orb = EntRefToEntIndex(g_iSmashOrbRef);
		if (orb == INVALID_ENT_REFERENCE || !IsValidEntity(orb))
		{
			g_iSmashOrbRef = INVALID_ENT_REFERENCE;
		}
		else
		{
			float orbPos[3];
			GetEntPropVector(orb, Prop_Send, "m_vecOrigin", orbPos);
			for (int i = 1; i <= MaxClients; i++)
			{
				if (!IsClientInGame(i) || !IsPlayerAlive(i))
					continue;
				float pPos[3];
				GetClientAbsOrigin(i, pPos);
				if (GetVectorDistance(orbPos, pPos) <= 75.0)
				{
					GrantRandomSmashPowerup(i);
					DestroySmashOrb();
					break;
				}
			}
		}
	}

	// Update HUD & giant expiry
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
			continue;

		if (g_fGiantUntil[i] > 0.0 && now >= g_fGiantUntil[i])
		{
			g_fGiantUntil[i] = 0.0;
			if (HasEntProp(i, Prop_Send, "m_flModelScale"))
				SetEntPropFloat(i, Prop_Send, "m_flModelScale", 1.0);
		}

		if (IsFakeClient(i) || g_hHudSync == null)
			continue;

		int pct = g_iDamagePct[i];
		int r = 255, g = 255, b = 255;
		if (pct >= 150)      { r = 255; g = 40;  b = 40;  }
		else if (pct >= 90)  { r = 255; g = 140; b = 30;  }
		else if (pct >= 45)  { r = 255; g = 230; b = 60;  }

		SetHudTextParams(-1.0, 0.84, 0.35, r, g, b, 255, 0, 0.0, 0.0, 0.0);
		if (IsPlayerAlive(i))
			ShowSyncHudText(i, g_hHudSync, "DAMAGE: %d%%   |   STOCKS: %d / %d", pct, g_iStocks[i], g_cvStocks.IntValue);
		else
			ShowSyncHudText(i, g_hHudSync, "STOCKS REMAINING: %d / %d", g_iStocks[i], g_cvStocks.IntValue);
	}

	return Plugin_Continue;
}

void GrantRandomSmashPowerup(int client)
{
	int roll = GetRandomInt(0, 3);
	EmitSoundToClient(client, "items/powerup_pickup_crits.wav");

	switch (roll)
	{
		case 0:
		{
			TF2_AddCondition(client, TFCond_Kritzkrieged, 8.0);
			PrintToChatAll("%s \x03%N\x01 grabbed a Smash Orb: \x07FF4444SUPER CRITS (8s)\x01!", SB_TAG, client);
		}
		case 1:
		{
			TF2_AddCondition(client, TFCond_SpeedBuffAlly, 10.0);
			PrintToChatAll("%s \x03%N\x01 grabbed a Smash Orb: \x0733CCFFTURBO SPEED (10s)\x01!", SB_TAG, client);
		}
		case 2:
		{
			g_fGiantUntil[client] = GetGameTime() + 10.0;
			if (HasEntProp(client, Prop_Send, "m_flModelScale"))
				SetEntPropFloat(client, Prop_Send, "m_flModelScale", 1.6);
			PrintToChatAll("%s \x03%N\x01 grabbed a Smash Orb: \x07FFAA00MEGA MUSHROOM (+40%% Launch, 10s)\x01!", SB_TAG, client);
		}
		default:
		{
			g_iDamagePct[client] -= 50;
			if (g_iDamagePct[client] < 0)
				g_iDamagePct[client] = 0;
			PrintToChatAll("%s \x03%N\x01 grabbed a Smash Orb: \x0755FF55HEALED -50%% DAMAGE\x01!", SB_TAG, client);
		}
	}
}

void EmitRing(const float origin[3], float startR, float endR, int r, int g, int b, float life = 0.5)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	float pos[3];
	pos[0] = origin[0];
	pos[1] = origin[1];
	pos[2] = origin[2] + 10.0;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 220;
	TE_SetupBeamRingPoint(pos, startR, endR, g_iBeamSprite, g_iHaloSprite, 0, 15, life, 6.0, 0.0, color, 8, 0);
	TE_SendToAll();
}
