#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#tryinclude <vscript>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <server_discord>
#define REQUIRE_PLUGIN

native bool BeholdMerasmus_IsBoss(int client);

#define PLUGIN_VERSION "2.0.0"
#define BOSS_TAG "\x07AA44FF[Bosses]\x01"

#define MAX_MUTANT_BOSSES    8

enum BossMutation
{
	Mutant_None = 0,
	Mutant_Gravity,
	Mutant_Inferno,
	Mutant_Vampire,
	Mutant_Shockwave,
	Mutant_Juggernaut
}

enum struct MutantBossEntry
{
	int entRef;
	BossMutation mutation;
	float nextAbilityAt;
	int maxHp;
	char bossName[32];
}

ConVar g_cvMutantsEnabled;

Handle g_hMutantTimer = null;
Handle g_hBossHpHud = null;

MutantBossEntry g_Mutants[MAX_MUTANT_BOSSES];
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
BossMutation g_PendingSpawnMutation = Mutant_None;

public Plugin myinfo =
{
	name        = "Boss Spawner & Mutant Bosses",
	author      = "TF2 Server Stack",
	description = "On-demand TF2 boss spawner (!bossspawn, !bosskill) and Mutant Boss traits (!bossmutant, supports Player-Merasmus)",
	version     = PLUGIN_VERSION,
	url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("BeholdMerasmus_IsBoss");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvMutantsEnabled = CreateConVar("sm_boss_mutants_enable", "1", "Enable Mutant Bosses (random special abilities on TF2 bosses)", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	g_hBossHpHud = CreateHudSynchronizer();

	RegAdminCmd("sm_bossspawn", Command_BossSpawn, ADMFLAG_ROOT, "Spawn a TF2 boss: sm_bossspawn <hhh|monoculus|merasmus|skeleton> [gravity|inferno|vampire|shockwave|juggernaut|none]");
	RegAdminCmd("sm_bosskill", Command_BossKill, ADMFLAG_ROOT, "Remove all spawned TF2 bosses and skeleton minions");
	RegAdminCmd("sm_bossmutant", Command_BossMutant, ADMFLAG_ROOT, "Apply a mutation to active bosses (including Player-Merasmus): sm_bossmutant <gravity|inferno|vampire|shockwave|juggernaut|random|none>");

	HookEvent("teamplay_round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_death", Event_PlayerDeath_Pre, EventHookMode_Pre);
	ClearMutantBosses();
}

public Action Event_PlayerDeath_Pre(Event event, const char[] name, bool dontBroadcast)
{
	if (event.GetInt("attacker") != 0)
		return Plugin_Continue;

	int inflictor = event.GetInt("inflictor_entindex");
	if (inflictor <= MaxClients || !IsValidEntity(inflictor))
		return Plugin_Continue;

	char cls[64];
	GetEntityClassname(inflictor, cls, sizeof(cls));

	// Check projectile owner if killed by a boss rocket/spell
	if (!IsMutatableBossClass(cls) && !StrEqual(cls, "tf_zombie", false))
	{
		if (HasEntProp(inflictor, Prop_Send, "m_hOwnerEntity"))
		{
			int owner = GetEntPropEnt(inflictor, Prop_Send, "m_hOwnerEntity");
			if (owner > MaxClients && IsValidEntity(owner))
				GetEntityClassname(owner, cls, sizeof(cls));
		}
	}

	if (StrEqual(cls, "headless_hatman", false))
	{
		event.SetString("weapon", "headless_hatman");
		event.SetString("weapon_logclassname", "headless_hatman");
		return Plugin_Changed;
	}
	if (StrEqual(cls, "eyeball_boss", false))
	{
		event.SetString("weapon", "eyeball_boss");
		event.SetString("weapon_logclassname", "eyeball_boss");
		return Plugin_Changed;
	}
	if (StrEqual(cls, "merasmus", false))
	{
		event.SetString("weapon", "merasmus_zap");
		event.SetString("weapon_logclassname", "merasmus_zap");
		return Plugin_Changed;
	}
	if (StrEqual(cls, "tf_zombie", false))
	{
		event.SetString("weapon", "spellbook_skeleton");
		event.SetString("weapon_logclassname", "spellbook_skeleton");
		return Plugin_Changed;
	}

	return Plugin_Continue;
}

public void OnMapStart()
{
	PrecacheSound("vo/halloween_boss/knight_alert.mp3", true);
	PrecacheSound("vo/halloween_boss/knight_laugh01.mp3", true);
	PrecacheSound("misc/halloween/merasmus_appear.wav", true);
	PrecacheSound("ambient/fire/ignite.wav", true);
	PrecacheSound("ambient/explosions/explode_3.wav", true);
	PrecacheSound("ambient/explosions/explode_4.wav", true);
	PrecacheSound("items/medshot4.wav", true);
	PrecacheSound("weapons/physcannon/energy_sing_flyby1.wav", true);
	g_iBeamSprite = PrecacheModel("materials/sprites/laserbeam.vmt", true);
	g_iHaloSprite = PrecacheModel("materials/sprites/halo01.vmt", true);
	ClearMutantBosses();
}

public void OnMapEnd()
{
	ClearMutantBosses();
}

public void OnPluginEnd()
{
	ClearMutantBosses();
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ClearMutantBosses();
}

// =========================================================================
// VScript Entity Spawner (Mikusch/vscript-ext with native fallback)
// =========================================================================

void SpawnViaVScriptOrNative(const char[] classname, const float pos[3])
{
	#if defined _vscript_included
	if (GetFeatureStatus(FeatureType_Native, "VScript_IsVMInitialized") == FeatureStatus_Available && VScript_IsVMInitialized())
	{
		char code[256];
		FormatEx(code, sizeof(code), "SpawnEntityFromTable(\"%s\", { origin = Vector(%.1f, %.1f, %.1f) })",
			classname, pos[0], pos[1], pos[2]);
		if (VScript_Run(code) == ScriptStatus_Done)
			return;
	}
	#endif

	int ent = CreateEntityByName(classname);
	if (ent != -1)
	{
		DispatchKeyValueVector(ent, "origin", pos);
		DispatchSpawn(ent);
	}
}

// =========================================================================
// Admin Commands
// =========================================================================

public Action Command_BossSpawn(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
	{
		ReplyToCommand(client, "[Boss Director] Must be used in-game.");
		return Plugin_Handled;
	}

	if (args < 1)
	{
		ReplyToCommand(client, "[Boss Director] Usage: !bossspawn <hhh|monoculus|merasmus|skeleton> [gravity|inferno|vampire|shockwave|juggernaut|none]");
		return Plugin_Handled;
	}

	char kind[32], classname[32];
	GetCmdArg(1, kind, sizeof(kind));

	g_PendingSpawnMutation = Mutant_None;
	if (args >= 2)
	{
		char mutArg[32];
		GetCmdArg(2, mutArg, sizeof(mutArg));
		g_PendingSpawnMutation = ParseMutationArg(mutArg);
	}

	if (StrEqual(kind, "hhh", false) || StrEqual(kind, "horsemann", false))
		strcopy(classname, sizeof(classname), "headless_hatman");
	else if (StrEqual(kind, "monoculus", false) || StrEqual(kind, "eye", false))
		strcopy(classname, sizeof(classname), "eyeball_boss");
	else if (StrEqual(kind, "merasmus", false))
		strcopy(classname, sizeof(classname), "merasmus");
	else if (StrEqual(kind, "skeleton", false) || StrEqual(kind, "king", false) || StrEqual(kind, "skeletonking", false))
	{
		float eyePos[3], eyeAng[3], endPos[3];
		GetClientEyePosition(client, eyePos);
		GetClientEyeAngles(client, eyeAng);
		TR_TraceRayFilter(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
		if (TR_DidHit())
			TR_GetEndPosition(endPos);
		else
			GetClientAbsOrigin(client, endPos);
		endPos[2] += 16.0;

		SpawnSkeletonKing(endPos);
		PrintToChatAll("%s \x03%N\x01 summoned the \x07FFCC00Skeleton King\x01!", BOSS_TAG, client);
		return Plugin_Handled;
	}
	else if (StrEqual(kind, "minion", false) || StrEqual(kind, "zombie", false))
		strcopy(classname, sizeof(classname), "tf_zombie");
	else
	{
		ReplyToCommand(client, "[Boss Director] Unknown boss '%s'. Use: hhh, monoculus, merasmus, skeleton, minion", kind);
		return Plugin_Handled;
	}

	float eyePos[3], eyeAng[3], endPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);
	TR_TraceRayFilter(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (TR_DidHit())
		TR_GetEndPosition(endPos);
	else
		GetClientAbsOrigin(client, endPos);

	endPos[2] += 16.0;
	SpawnViaVScriptOrNative(classname, endPos);

	PrintToChatAll("%s \x03%N\x01 summoned \x03%s\x01!", BOSS_TAG, client, classname);
	return Plugin_Handled;
}

void SpawnSkeletonKing(const float pos[3])
{
	int spawner = CreateEntityByName("tf_zombie_spawner");
	if (spawner == -1)
		return;

	DispatchKeyValueVector(spawner, "origin", pos);
	DispatchKeyValue(spawner, "zombie_type", "1");       // 1 = Skeleton King
	DispatchKeyValue(spawner, "max_zombies", "1");
	DispatchKeyValue(spawner, "infinite_zombies", "0");
	DispatchKeyValue(spawner, "zombie_lifetime", "0");
	DispatchSpawn(spawner);
	AcceptEntityInput(spawner, "Enable");

	// Remove the temporary spawner shortly after it spawns the King
	CreateTimer(1.0, Timer_KillTempSpawner, EntIndexToEntRef(spawner), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_KillTempSpawner(Handle timer, int entRef)
{
	int ent = EntRefToEntIndex(entRef);
	if (ent != INVALID_ENT_REFERENCE && IsValidEntity(ent))
		AcceptEntityInput(ent, "Kill");
	return Plugin_Stop;
}

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, any client)
{
	return (entity == 0 || entity > MaxClients);
}

public Action Command_BossKill(int client, int args)
{
	static const char sBossClasses[][] = { "headless_hatman", "eyeball_boss", "merasmus", "tf_zombie" };
	int removed = 0;

	for (int c = 0; c < sizeof(sBossClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, sBossClasses[c])) != -1)
		{
			AcceptEntityInput(ent, "Kill");
			removed++;
		}
	}

	ReplyToCommand(client, "[Bosses] Removed %d boss/minion entit(y/ies).", removed);
	return Plugin_Handled;
}

// =========================================================================
// L4D2-Inspired Mutant Bosses System
// =========================================================================

void ClearMutantBosses()
{
	delete g_hMutantTimer;
	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
		g_Mutants[i].mutation = Mutant_None;
		g_Mutants[i].nextAbilityAt = 0.0;
		g_Mutants[i].maxHp = 0;
		g_Mutants[i].bossName[0] = '\0';
	}
	g_PendingSpawnMutation = Mutant_None;

	if (g_hBossHpHud != null)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i))
				ClearSyncHud(i, g_hBossHpHud);
		}
	}
}

bool IsMutatableBossClass(const char[] classname)
{
	return (StrEqual(classname, "headless_hatman", false)
		|| StrEqual(classname, "eyeball_boss", false)
		|| StrEqual(classname, "merasmus", false));
}

BossMutation ParseMutationArg(const char[] arg)
{
	if (StrEqual(arg, "gravity", false))    return Mutant_Gravity;
	if (StrEqual(arg, "inferno", false) || StrEqual(arg, "fire", false) || StrEqual(arg, "meteor", false))
		return Mutant_Inferno;
	if (StrEqual(arg, "vampire", false) || StrEqual(arg, "leech", false))
		return Mutant_Vampire;
	if (StrEqual(arg, "shockwave", false) || StrEqual(arg, "blast", false))
		return Mutant_Shockwave;
	if (StrEqual(arg, "juggernaut", false) || StrEqual(arg, "tank", false))
		return Mutant_Juggernaut;
	return Mutant_None;
}

void GetMutationDisplayName(BossMutation mut, char[] buf, int maxlen)
{
	switch (mut)
	{
		case Mutant_Gravity:    strcopy(buf, maxlen, "GRAVITY (Vortex Pull)");
		case Mutant_Inferno:    strcopy(buf, maxlen, "INFERNO (Fire Nova)");
		case Mutant_Vampire:    strcopy(buf, maxlen, "VAMPIRE (Life Drain)");
		case Mutant_Shockwave:  strcopy(buf, maxlen, "SHOCKWAVE (Radial Blast)");
		case Mutant_Juggernaut: strcopy(buf, maxlen, "JUGGERNAUT (+35% HP & Stomp)");
		default:                strcopy(buf, maxlen, "Normal");
	}
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!g_cvMutantsEnabled.BoolValue)
		return;

	if (!IsMutatableBossClass(classname) && !StrEqual(classname, "tf_zombie", false))
		return;

	DataPack pack = new DataPack();
	pack.WriteCell(EntIndexToEntRef(entity));
	pack.WriteCell(view_as<int>(g_PendingSpawnMutation));
	if (IsMutatableBossClass(classname))
		g_PendingSpawnMutation = Mutant_None;
	RequestFrame(Frame_InitMutantBoss, pack);
}

public void Frame_InitMutantBoss(DataPack pack)
{
	pack.Reset();
	int entRef = pack.ReadCell();
	BossMutation forced = view_as<BossMutation>(pack.ReadCell());
	delete pack;

	int ent = EntRefToEntIndex(entRef);
	if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		return;

	char cls[32];
	GetEntityClassname(ent, cls, sizeof(cls));
	if (StrEqual(cls, "tf_zombie", false))
	{
		// Only treat real Skeleton Kings (high HP / scaled up) as Mutant Bosses, ignore tiny minions
		int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
		if (hp < 400)
			return;
		g_PendingSpawnMutation = Mutant_None;
	}

	BossMutation mut = (forced != Mutant_None) ? forced : view_as<BossMutation>(GetRandomInt(view_as<int>(Mutant_Gravity), view_as<int>(Mutant_Juggernaut)));
	RegisterMutantBoss(ent, mut, true);
}

void RegisterMutantBoss(int ent, BossMutation mut, bool announce)
{
	int entRef = EntIndexToEntRef(ent);
	int slot = -1;
	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		if (g_Mutants[i].entRef == entRef)
		{
			slot = i;
			break;
		}
		if (slot == -1 && (g_Mutants[i].entRef == INVALID_ENT_REFERENCE || EntRefToEntIndex(g_Mutants[i].entRef) == INVALID_ENT_REFERENCE))
		{
			slot = i;
		}
	}

	if (slot == -1)
		return;

	g_Mutants[slot].entRef = entRef;
	g_Mutants[slot].mutation = mut;
	g_Mutants[slot].nextAbilityAt = GetGameTime() + 4.0;

	char cls[32];
	GetEntityClassname(ent, cls, sizeof(cls));
	if (ent >= 1 && ent <= MaxClients && IsClientInGame(ent))
		FormatEx(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "MERASMUS (%N)", ent);
	else if (StrEqual(cls, "headless_hatman", false)) strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "HORSEMANN");
	else if (StrEqual(cls, "eyeball_boss", false))    strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "MONOCULUS");
	else if (StrEqual(cls, "merasmus", false))        strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "MERASMUS");
	else if (StrEqual(cls, "tf_zombie", false))       strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "SKELETON KING");
	else                                              strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "BOSS");

	ApplyMutantVisuals(ent, mut);

	int curHp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
	if (mut == Mutant_Juggernaut && curHp > 0)
	{
		curHp = RoundToNearest(float(curHp) * 1.35);
		SetEntProp(ent, Prop_Data, "m_iHealth", curHp);
		if (HasEntProp(ent, Prop_Data, "m_iMaxHealth"))
			SetEntProp(ent, Prop_Data, "m_iMaxHealth", curHp);
	}
	g_Mutants[slot].maxHp = curHp;

	if (announce && mut != Mutant_None)
	{
		char mutName[64];
		GetMutationDisplayName(mut, mutName, sizeof(mutName));
		PrintToChatAll("%s \x07FF5555MUTANT BOSS SPAWNED!\x01 Trait: \x07FFCC00%s\x01 (%d HP)", BOSS_TAG, mutName, curHp);
	}

	if (g_hMutantTimer == null)
	{
		g_hMutantTimer = CreateTimer(0.5, Timer_MutantBossTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	}
}

void ApplyMutantVisuals(int ent, BossMutation mut)
{
	int r = 255, g = 255, b = 255;
	switch (mut)
	{
		case Mutant_Gravity:    { r = 180; g = 60;  b = 255; }
		case Mutant_Inferno:    { r = 255; g = 110; b = 20;  }
		case Mutant_Vampire:    { r = 220; g = 20;  b = 40;  }
		case Mutant_Shockwave:  { r = 40;  g = 220; b = 255; }
		case Mutant_Juggernaut: { r = 255; g = 215; b = 40;  }
	}
	SetEntityRenderMode(ent, RENDER_NORMAL);
	SetEntityRenderColor(ent, r, g, b, 255);
}

void EmitMutantRing(const float origin[3], float endRadius, int r, int g, int b)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	float pos[3];
	pos[0] = origin[0];
	pos[1] = origin[1];
	pos[2] = origin[2] + 24.0;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 220;
	TE_SetupBeamRingPoint(pos, 20.0, endRadius, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.7, 10.0, 0.0, color, 10, 0);
	TE_SendToAll();
}

public Action Timer_MutantBossTick(Handle timer)
{
	int activeCount = 0;
	float now = GetGameTime();
	char hudText[256];
	hudText[0] = '\0';

	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		if (g_Mutants[i].entRef == INVALID_ENT_REFERENCE)
			continue;

		int ent = EntRefToEntIndex(g_Mutants[i].entRef);
		bool isPlayerBoss = (ent >= 1 && ent <= MaxClients);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent)
			|| (isPlayerBoss && (!IsClientInGame(ent) || !IsPlayerAlive(ent)
				|| (GetFeatureStatus(FeatureType_Native, "BeholdMerasmus_IsBoss") == FeatureStatus_Available && !BeholdMerasmus_IsBoss(ent)))))
		{
			if (isPlayerBoss && IsClientInGame(ent))
			{
				SetEntityRenderMode(ent, RENDER_NORMAL);
				SetEntityRenderColor(ent, 255, 255, 255, 255);
			}
			g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
			g_Mutants[i].mutation = Mutant_None;
			g_Mutants[i].maxHp = 0;
			continue;
		}

		int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
		if (hp <= 0)
		{
			g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
			g_Mutants[i].mutation = Mutant_None;
			continue;
		}
		if (hp > g_Mutants[i].maxHp)
			g_Mutants[i].maxHp = hp;

		activeCount++;

		// Build Boss Health Bar HUD line (skip Merasmus since TF2 already draws his native boss bar)
		if (activeCount <= 3 && !StrEqual(g_Mutants[i].bossName, "MERASMUS", false))
		{
			float pct = (g_Mutants[i].maxHp > 0) ? (float(hp) / float(g_Mutants[i].maxHp)) : 1.0;
			int bars = RoundToNearest(pct * 12.0);
			if (bars < 0) bars = 0;
			if (bars > 12) bars = 12;

			char barStr[16];
			for (int b = 0; b < 12; b++)
				barStr[b] = (b < bars) ? '|' : '-';
			barStr[12] = '\0';

			char traitShort[16];
			switch (g_Mutants[i].mutation)
			{
				case Mutant_Gravity:    strcopy(traitShort, sizeof(traitShort), "GRAVITY");
				case Mutant_Inferno:    strcopy(traitShort, sizeof(traitShort), "INFERNO");
				case Mutant_Vampire:    strcopy(traitShort, sizeof(traitShort), "VAMPIRE");
				case Mutant_Shockwave:  strcopy(traitShort, sizeof(traitShort), "SHOCKWAVE");
				case Mutant_Juggernaut: strcopy(traitShort, sizeof(traitShort), "JUGGERNAUT");
				default:                strcopy(traitShort, sizeof(traitShort), "NORMAL");
			}

			char line[96];
			FormatEx(line, sizeof(line), "%s [%s]  [%s]  %d / %d HP", g_Mutants[i].bossName, traitShort, barStr, hp, g_Mutants[i].maxHp);
			if (hudText[0] != '\0')
				StrCat(hudText, sizeof(hudText), "\n");
			StrCat(hudText, sizeof(hudText), line);
		}

		if (g_Mutants[i].mutation == Mutant_None || now < g_Mutants[i].nextAbilityAt)
			continue;

		float bossPos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", bossPos);

		switch (g_Mutants[i].mutation)
		{
			case Mutant_Gravity:
			{
				g_Mutants[i].nextAbilityAt = now + 5.0;
				EmitMutantRing(bossPos, 650.0, 180, 60, 255);
				EmitAmbientSound("weapons/physcannon/energy_sing_flyby1.wav", bossPos, ent);

				for (int c = 1; c <= MaxClients; c++)
				{
					if (c == ent || !IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					float dist = GetVectorDistance(bossPos, pPos);
					if (dist > 60.0 && dist <= 650.0)
					{
						float pull[3];
						MakeVectorFromPoints(pPos, bossPos, pull);
						NormalizeVector(pull, pull);
						ScaleVector(pull, 780.0);
						pull[2] = 260.0;
						TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, pull);
					}
				}
			}
			case Mutant_Inferno:
			{
				g_Mutants[i].nextAbilityAt = now + 6.0;
				EmitMutantRing(bossPos, 380.0, 255, 110, 20);
				EmitAmbientSound("ambient/fire/ignite.wav", bossPos, ent);

				for (int c = 1; c <= MaxClients; c++)
				{
					if (c == ent || !IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(bossPos, pPos) <= 380.0)
					{
						TF2_IgnitePlayer(c, isPlayerBoss ? ent : c);
					}
				}
			}
			case Mutant_Vampire:
			{
				g_Mutants[i].nextAbilityAt = now + 5.0;
				EmitMutantRing(bossPos, 380.0, 220, 20, 40);

				int drainedTotal = 0;
				for (int c = 1; c <= MaxClients; c++)
				{
					if (c == ent || !IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(bossPos, pPos) <= 380.0)
					{
						SDKHooks_TakeDamage(c, ent, ent, 15.0, DMG_ENERGYBEAM);
						drainedTotal += 15;
					}
				}

				if (drainedTotal > 0 && HasEntProp(ent, Prop_Data, "m_iHealth"))
				{
					int newHp = hp + (drainedTotal * 8);
					if (g_Mutants[i].maxHp > 0 && newHp > g_Mutants[i].maxHp)
						newHp = g_Mutants[i].maxHp;
					SetEntProp(ent, Prop_Data, "m_iHealth", newHp);
					EmitAmbientSound("items/medshot4.wav", bossPos, ent);
				}
			}
			case Mutant_Shockwave:
			{
				g_Mutants[i].nextAbilityAt = now + 5.5;
				EmitMutantRing(bossPos, 520.0, 40, 220, 255);
				EmitAmbientSound("ambient/explosions/explode_4.wav", bossPos, ent);

				for (int c = 1; c <= MaxClients; c++)
				{
					if (c == ent || !IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					float dist = GetVectorDistance(bossPos, pPos);
					if (dist <= 520.0)
					{
						if (GetEntProp(c, Prop_Data, "m_takedamage") != 0)
							SDKHooks_TakeDamage(c, ent, ent, 20.0, DMG_BLAST);

						float push[3];
						MakeVectorFromPoints(bossPos, pPos, push);
						NormalizeVector(push, push);
						ScaleVector(push, 1150.0);
						push[2] = 480.0;
						TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, push);
					}
				}
			}
			case Mutant_Juggernaut:
			{
				g_Mutants[i].nextAbilityAt = now + 6.5;
				EmitMutantRing(bossPos, 380.0, 255, 215, 40);
				EmitAmbientSound("ambient/explosions/explode_3.wav", bossPos, ent);
				EmitAmbientSound("vo/halloween_boss/knight_laugh01.mp3", bossPos, ent);

				for (int c = 1; c <= MaxClients; c++)
				{
					if (c == ent || !IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(bossPos, pPos) <= 380.0)
					{
						if (GetEntProp(c, Prop_Data, "m_takedamage") != 0)
							SDKHooks_TakeDamage(c, ent, ent, 35.0, DMG_CLUB);

						TF2_StunPlayer(c, 2.5, 0.5, TF_STUNFLAGS_SMALLBONK, 0);

						float slam[3];
						MakeVectorFromPoints(bossPos, pPos, slam);
						NormalizeVector(slam, slam);
						ScaleVector(slam, 480.0);
						slam[2] = 460.0;
						TeleportEntity(c, NULL_VECTOR, NULL_VECTOR, slam);
					}
				}
			}
		}
	}

	if (g_hBossHpHud != null)
	{
		if (activeCount > 0 && hudText[0] != '\0')
		{
			SetHudTextParams(-1.0, 0.12, 0.7, 255, 190, 60, 255, 0, 0.0, 0.0, 0.0);
			for (int c = 1; c <= MaxClients; c++)
			{
				if (IsClientInGame(c) && !IsFakeClient(c))
					ShowSyncHudText(c, g_hBossHpHud, "%s", hudText);
			}
		}
		else
		{
			for (int c = 1; c <= MaxClients; c++)
			{
				if (IsClientInGame(c) && !IsFakeClient(c))
					ClearSyncHud(c, g_hBossHpHud);
			}
		}
	}

	if (activeCount == 0)
	{
		g_hMutantTimer = null;
		return Plugin_Stop;
	}

	return Plugin_Continue;
}

public Action Command_BossMutant(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "[Boss Director] Usage: !bossmutant <gravity|inferno|vampire|shockwave|juggernaut|random|none>");
		return Plugin_Handled;
	}

	char arg[32];
	GetCmdArg(1, arg, sizeof(arg));

	bool isRandom = StrEqual(arg, "random", false);
	BossMutation mut = ParseMutationArg(arg);
	if (!isRandom && mut == Mutant_None && !StrEqual(arg, "none", false) && !StrEqual(arg, "off", false))
	{
		ReplyToCommand(client, "[Boss Director] Unknown mutation '%s'. Use: gravity, inferno, vampire, shockwave, juggernaut, random, none", arg);
		return Plugin_Handled;
	}

	static const char sBossClasses[][] = { "headless_hatman", "eyeball_boss", "merasmus" };
	int updated = 0;

	for (int c = 0; c < sizeof(sBossClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, sBossClasses[c])) != -1)
		{
			BossMutation chosen = isRandom ? view_as<BossMutation>(GetRandomInt(view_as<int>(Mutant_Gravity), view_as<int>(Mutant_Juggernaut))) : mut;
			RegisterMutantBoss(ent, chosen, false);
			updated++;
		}
	}

	// Also apply mutations to any alive Player-Merasmus transformed via /bemerasmus!
	if (GetFeatureStatus(FeatureType_Native, "BeholdMerasmus_IsBoss") == FeatureStatus_Available)
	{
		for (int p = 1; p <= MaxClients; p++)
		{
			if (IsClientInGame(p) && IsPlayerAlive(p) && BeholdMerasmus_IsBoss(p))
			{
				BossMutation chosen = isRandom ? view_as<BossMutation>(GetRandomInt(view_as<int>(Mutant_Gravity), view_as<int>(Mutant_Juggernaut))) : mut;
				RegisterMutantBoss(p, chosen, false);
				updated++;
			}
		}
	}

	if (updated == 0)
	{
		ReplyToCommand(client, "[Boss Director] No active bosses found on the map.");
	}
	else
	{
		char mutName[64];
		if (isRandom)
			strcopy(mutName, sizeof(mutName), "Random");
		else
			GetMutationDisplayName(mut, mutName, sizeof(mutName));
		PrintToChatAll("%s \x03%N\x01 mutated %d active boss(es) -> \x07FFCC00%s\x01!", BOSS_TAG, client, updated, mutName);
	}
	return Plugin_Handled;
}
