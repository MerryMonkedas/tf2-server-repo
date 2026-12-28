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
#include <dimensions>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "2.1.0"
#define BOSS_TAG "\x07AA44FF[Bosses]\x01"

#define MAX_MUTANT_BOSSES    8

enum BossMutation
{
	Mutant_Auto = -1,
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
	bool isGroundBoss;
	float lastPos[3];
	float stuckTime;
	float nextHopAt;
}

ConVar g_cvMutantsEnabled;
ConVar g_cvNavlessAI;

Handle g_hMutantTimer = null;
Handle g_hNavlessTimer = null;
Handle g_hBossHpHud = null;

MutantBossEntry g_Mutants[MAX_MUTANT_BOSSES];
int g_iBeamSprite = -1;
int g_iHaloSprite = -1;
bool g_bMapHasNav = false;

BossMutation g_PendingSpawnMutation = Mutant_Auto;
int g_iPendingSpawnOwner = 0;

public Plugin myinfo =
{
	name        = "Boss Spawner & Mutant Bosses",
	author      = "TF2 Server Stack",
	description = "On-demand TF2 boss spawner (!bossspawn, !bosskill), Mutant Boss traits (!bossmutant), and Navless Chase AI",
	version     = PLUGIN_VERSION,
	url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_IsFriendlyMode");
	MarkNativeAsOptional("Core_IsGodMode");
	MarkNativeAsOptional("Dim_TagEntityToClient");
	MarkNativeAsOptional("Dim_IsSameDimension");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvMutantsEnabled = CreateConVar("sm_boss_mutants_enable", "1", "Enable Mutant Bosses (random special abilities on TF2 bosses)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvNavlessAI = CreateConVar("sm_boss_navless_ai", "1", "Enable fallback chase AI for ground bosses on maps without a .nav mesh", FCVAR_NOTIFY, true, 0.0, true, 1.0);

	g_hBossHpHud = CreateHudSynchronizer();

	RegAdminCmd("sm_bossspawn", Command_BossSpawn, ADMFLAG_ROOT, "Spawn a TF2 boss: sm_bossspawn <hhh|monoculus|merasmus|skeleton> [gravity|inferno|vampire|shockwave|juggernaut|none]");
	RegAdminCmd("sm_bosskill", Command_BossKill, ADMFLAG_ROOT, "Remove all spawned TF2 bosses and skeleton minions");
	RegAdminCmd("sm_bossmutant", Command_BossMutant, ADMFLAG_ROOT, "Apply a mutation to active bosses: sm_bossmutant <gravity|inferno|vampire|shockwave|juggernaut|random|none>");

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

	char mapName[128], navPath[PLATFORM_MAX_PATH];
	GetCurrentMap(mapName, sizeof(mapName));
	GetMapDisplayName(mapName, mapName, sizeof(mapName));
	FormatEx(navPath, sizeof(navPath), "maps/%s.nav", mapName);
	g_bMapHasNav = FileExists(navPath, true);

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

	g_PendingSpawnMutation = Mutant_Auto;
	g_iPendingSpawnOwner = GetClientUserId(client);
	if (args >= 2)
	{
		char mutArg[32];
		GetCmdArg(2, mutArg, sizeof(mutArg));
		if (StrEqual(mutArg, "none", false) || StrEqual(mutArg, "normal", false) || StrEqual(mutArg, "off", false))
		{
			g_PendingSpawnMutation = Mutant_None;
		}
		else
		{
			BossMutation parsed = ParseMutationArg(mutArg);
			if (parsed != Mutant_None)
				g_PendingSpawnMutation = parsed;
		}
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
		g_PendingSpawnMutation = Mutant_Auto;
		g_iPendingSpawnOwner = 0;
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

public bool TraceFilter_WorldOnly(int entity, int contentsMask, any data)
{
	return (entity == 0);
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

	ClearMutantBosses();
	ReplyToCommand(client, "[Bosses] Removed %d boss/minion entit(y/ies).", removed);
	return Plugin_Handled;
}

// =========================================================================
// Safety & Dimension Helpers
// =========================================================================

bool IsPlayerProtectedFromBoss(int client)
{
	if (GetEntProp(client, Prop_Data, "m_takedamage") == 0)
		return true;

	if (LibraryExists("server_core"))
	{
		if (GetFeatureStatus(FeatureType_Native, "Core_IsFriendlyMode") == FeatureStatus_Available && Core_IsFriendlyMode(client))
			return true;
		if (GetFeatureStatus(FeatureType_Native, "Core_IsGodMode") == FeatureStatus_Available && Core_IsGodMode(client))
			return true;
	}

	return false;
}

bool IsSameDimensionAsBoss(int client, int bossEnt)
{
	if (LibraryExists("dimensions") && GetFeatureStatus(FeatureType_Native, "Dim_IsSameDimension") == FeatureStatus_Available)
	{
		return Dim_IsSameDimension(client, bossEnt);
	}
	return true;
}

int GetSameDimensionClients(int bossEnt, int clients[MAXPLAYERS])
{
	int count = 0;
	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || IsFakeClient(c))
			continue;
		if (!IsSameDimensionAsBoss(c, bossEnt))
			continue;
		clients[count++] = c;
	}
	return count;
}

// =========================================================================
// Mutant Bosses & Navless Chase AI System
// =========================================================================

void ClearMutantBosses()
{
	delete g_hMutantTimer;
	delete g_hNavlessTimer;
	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
		g_Mutants[i].mutation = Mutant_None;
		g_Mutants[i].nextAbilityAt = 0.0;
		g_Mutants[i].maxHp = 0;
		g_Mutants[i].bossName[0] = '\0';
		g_Mutants[i].isGroundBoss = false;
		g_Mutants[i].stuckTime = 0.0;
		g_Mutants[i].nextHopAt = 0.0;
	}
	g_PendingSpawnMutation = Mutant_Auto;
	g_iPendingSpawnOwner = 0;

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

bool IsGroundBossClass(const char[] classname)
{
	return (StrEqual(classname, "headless_hatman", false)
		|| StrEqual(classname, "merasmus", false)
		|| StrEqual(classname, "tf_zombie", false));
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
	if (!IsMutatableBossClass(classname) && !StrEqual(classname, "tf_zombie", false))
		return;

	DataPack pack = new DataPack();
	pack.WriteCell(EntIndexToEntRef(entity));
	pack.WriteCell(view_as<int>(g_PendingSpawnMutation));
	pack.WriteCell(g_iPendingSpawnOwner);
	if (IsMutatableBossClass(classname))
	{
		g_PendingSpawnMutation = Mutant_Auto;
		g_iPendingSpawnOwner = 0;
	}
	RequestFrame(Frame_InitMutantBoss, pack);
}

public void Frame_InitMutantBoss(DataPack pack)
{
	pack.Reset();
	int entRef = pack.ReadCell();
	BossMutation forced = view_as<BossMutation>(pack.ReadCell());
	int ownerUserId = pack.ReadCell();
	delete pack;

	int ent = EntRefToEntIndex(entRef);
	if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		return;

	char cls[32];
	GetEntityClassname(ent, cls, sizeof(cls));
	if (StrEqual(cls, "tf_zombie", false))
	{
		// Only treat real Skeleton Kings (high HP) as Bosses, ignore tiny minions
		int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
		if (hp < 400)
			return;
		g_PendingSpawnMutation = Mutant_Auto;
		g_iPendingSpawnOwner = 0;
	}

	// Tag boss to the summoning admin's dimension if applicable
	int owner = GetClientOfUserId(ownerUserId);
	if (owner > 0 && IsClientInGame(owner) && LibraryExists("dimensions")
		&& GetFeatureStatus(FeatureType_Native, "Dim_TagEntityToClient") == FeatureStatus_Available)
	{
		Dim_TagEntityToClient(ent, owner);
	}

	BossMutation mut = Mutant_None;
	if (g_cvMutantsEnabled.BoolValue)
	{
		if (forced == Mutant_Auto)
			mut = view_as<BossMutation>(GetRandomInt(view_as<int>(Mutant_Gravity), view_as<int>(Mutant_Juggernaut)));
		else
			mut = forced;
	}

	RegisterMutantBoss(ent, mut, (mut != Mutant_None));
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
	g_Mutants[slot].stuckTime = 0.0;
	g_Mutants[slot].nextHopAt = 0.0;

	float pos[3];
	GetEntPropVector(ent, Prop_Send, "m_vecOrigin", pos);
	g_Mutants[slot].lastPos = pos;

	char cls[32];
	GetEntityClassname(ent, cls, sizeof(cls));
	g_Mutants[slot].isGroundBoss = IsGroundBossClass(cls);

	if (StrEqual(cls, "headless_hatman", false))      strcopy(g_Mutants[slot].bossName, sizeof(g_Mutants[].bossName), "HORSEMANN");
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

	if (!g_bMapHasNav && g_cvNavlessAI.BoolValue && g_Mutants[slot].isGroundBoss && g_hNavlessTimer == null)
	{
		g_hNavlessTimer = CreateTimer(0.1, Timer_NavlessBossAI, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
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

void EmitMutantRing(int bossEnt, const float origin[3], float endRadius, int r, int g, int b)
{
	if (g_iBeamSprite == -1 || g_iHaloSprite == -1)
		return;

	int clients[MAXPLAYERS];
	int count = GetSameDimensionClients(bossEnt, clients);
	if (count <= 0)
		return;

	float pos[3];
	pos[0] = origin[0];
	pos[1] = origin[1];
	pos[2] = origin[2] + 24.0;

	int color[4];
	color[0] = r; color[1] = g; color[2] = b; color[3] = 220;
	TE_SetupBeamRingPoint(pos, 20.0, endRadius, g_iBeamSprite, g_iHaloSprite, 0, 15, 0.7, 10.0, 0.0, color, 10, 0);
	TE_Send(clients, count);
}

void EmitBossSound(int bossEnt, const char[] sound)
{
	int clients[MAXPLAYERS];
	int count = GetSameDimensionClients(bossEnt, clients);
	if (count > 0)
	{
		EmitSound(clients, count, sound, bossEnt, SNDCHAN_AUTO, SNDLEVEL_GUNFIRE);
	}
}

public Action Timer_NavlessBossAI(Handle timer)
{
	if (g_bMapHasNav || !g_cvNavlessAI.BoolValue)
	{
		g_hNavlessTimer = null;
		return Plugin_Stop;
	}

	int groundBossCount = 0;
	float now = GetGameTime();

	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		if (g_Mutants[i].entRef == INVALID_ENT_REFERENCE || !g_Mutants[i].isGroundBoss)
			continue;

		int ent = EntRefToEntIndex(g_Mutants[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
			continue;

		int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
		if (hp <= 0)
			continue;

		groundBossCount++;

		float bossPos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", bossPos);

		// Find nearest eligible combat player in the same dimension
		int bestTarget = -1;
		float bestDist = 2600.0;
		float targetPos[3];

		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || !IsPlayerAlive(c))
				continue;
			if (!IsSameDimensionAsBoss(c, ent))
				continue;
			if (IsPlayerProtectedFromBoss(c))
				continue;

			float pPos[3];
			GetClientAbsOrigin(c, pPos);
			float dist = GetVectorDistance(bossPos, pPos);
			if (dist < bestDist)
			{
				bestDist = dist;
				bestTarget = c;
				targetPos = pPos;
			}
		}

		if (bestTarget == -1)
			continue;

		// Track if boss is stuck against a wall/ledge
		float moved = GetVectorDistance(bossPos, g_Mutants[i].lastPos);
		g_Mutants[i].lastPos = bossPos;
		if (bestDist > 130.0 && moved < 6.0)
			g_Mutants[i].stuckTime += 0.1;
		else
			g_Mutants[i].stuckTime = 0.0;

		// Compute horizontal direction & yaw toward target
		float dir[3], ang[3];
		SubtractVectors(targetPos, bossPos, dir);
		dir[2] = 0.0;
		float horizDist = GetVectorLength(dir);
		if (horizDist > 1.0)
		{
			NormalizeVector(dir, dir);
			GetVectorAngles(dir, ang);
			ang[0] = 0.0;
			ang[2] = 0.0;
		}
		else
		{
			GetEntPropVector(ent, Prop_Send, "m_angRotation", ang);
		}

		// If stuck for > 5 seconds behind geometry, warp boss near the target with a short offset
		if (g_Mutants[i].stuckTime >= 5.0)
		{
			g_Mutants[i].stuckTime = 0.0;
			float warpPos[3];
			warpPos[0] = targetPos[0] - dir[0] * 140.0;
			warpPos[1] = targetPos[1] - dir[1] * 140.0;
			warpPos[2] = targetPos[2] + 24.0;

			TR_TraceHullFilter(targetPos, warpPos, view_as<float>({-24.0, -24.0, 0.0}), view_as<float>({24.0, 24.0, 82.0}), MASK_SOLID, TraceFilter_WorldOnly);
			if (!TR_DidHit())
			{
				TeleportEntity(ent, warpPos, ang, view_as<float>({0.0, 0.0, 0.0}));
				EmitBossSound(ent, "misc/halloween/merasmus_appear.wav");
				EmitMutantRing(ent, warpPos, 180.0, 180, 60, 255);
				g_Mutants[i].lastPos = warpPos;
				continue;
			}
		}

		// Steer boss toward target (slow down inside melee swing distance so attacks connect cleanly)
		float curVel[3];
		GetEntPropVector(ent, Prop_Data, "m_vecAbsVelocity", curVel);

		float chaseSpeed = StrEqual(g_Mutants[i].bossName, "MERASMUS", false) ? 230.0 : 300.0;
		if (horizDist > 115.0)
		{
			curVel[0] = dir[0] * chaseSpeed;
			curVel[1] = dir[1] * chaseSpeed;

			// Hop over small steps/props if stuck briefly or target is higher
			if ((g_Mutants[i].stuckTime >= 0.4 || (targetPos[2] - bossPos[2] > 48.0 && horizDist < 260.0))
				&& now >= g_Mutants[i].nextHopAt && (GetEntityFlags(ent) & FL_ONGROUND) != 0)
			{
				curVel[2] = 320.0;
				g_Mutants[i].nextHopAt = now + 1.2;
			}
		}
		else
		{
			curVel[0] *= 0.35;
			curVel[1] *= 0.35;
		}

		TeleportEntity(ent, NULL_VECTOR, ang, curVel);
	}

	if (groundBossCount == 0)
	{
		g_hNavlessTimer = null;
		return Plugin_Stop;
	}

	return Plugin_Continue;
}

public Action Timer_MutantBossTick(Handle timer)
{
	int activeCount = 0;
	float now = GetGameTime();

	for (int i = 0; i < MAX_MUTANT_BOSSES; i++)
	{
		if (g_Mutants[i].entRef == INVALID_ENT_REFERENCE)
			continue;

		int ent = EntRefToEntIndex(g_Mutants[i].entRef);
		if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
		{
			g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
			g_Mutants[i].mutation = Mutant_None;
			g_Mutants[i].maxHp = 0;
			g_Mutants[i].isGroundBoss = false;
			continue;
		}

		int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
		if (hp <= 0)
		{
			g_Mutants[i].entRef = INVALID_ENT_REFERENCE;
			g_Mutants[i].mutation = Mutant_None;
			g_Mutants[i].isGroundBoss = false;
			continue;
		}
		if (hp > g_Mutants[i].maxHp)
			g_Mutants[i].maxHp = hp;

		activeCount++;

		if (g_Mutants[i].mutation == Mutant_None || now < g_Mutants[i].nextAbilityAt)
			continue;

		float bossPos[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", bossPos);

		switch (g_Mutants[i].mutation)
		{
			case Mutant_Gravity:
			{
				g_Mutants[i].nextAbilityAt = now + 5.0;
				EmitMutantRing(ent, bossPos, 650.0, 180, 60, 255);
				EmitBossSound(ent, "weapons/physcannon/energy_sing_flyby1.wav");

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					if (!IsSameDimensionAsBoss(c, ent) || IsPlayerProtectedFromBoss(c))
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
				EmitMutantRing(ent, bossPos, 380.0, 255, 110, 20);
				EmitBossSound(ent, "ambient/fire/ignite.wav");

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					if (!IsSameDimensionAsBoss(c, ent) || IsPlayerProtectedFromBoss(c))
						continue;

					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(bossPos, pPos) <= 380.0)
					{
						TF2_IgnitePlayer(c, c);
					}
				}
			}
			case Mutant_Vampire:
			{
				g_Mutants[i].nextAbilityAt = now + 5.0;
				EmitMutantRing(ent, bossPos, 380.0, 220, 20, 40);

				int drainedTotal = 0;
				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					if (!IsSameDimensionAsBoss(c, ent) || IsPlayerProtectedFromBoss(c))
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
					EmitBossSound(ent, "items/medshot4.wav");
				}
			}
			case Mutant_Shockwave:
			{
				g_Mutants[i].nextAbilityAt = now + 5.5;
				EmitMutantRing(ent, bossPos, 520.0, 40, 220, 255);
				EmitBossSound(ent, "ambient/explosions/explode_4.wav");

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					if (!IsSameDimensionAsBoss(c, ent) || IsPlayerProtectedFromBoss(c))
						continue;

					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					float dist = GetVectorDistance(bossPos, pPos);
					if (dist <= 520.0)
					{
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
				EmitMutantRing(ent, bossPos, 380.0, 255, 215, 40);
				EmitBossSound(ent, "ambient/explosions/explode_3.wav");
				EmitBossSound(ent, "vo/halloween_boss/knight_laugh01.mp3");

				for (int c = 1; c <= MaxClients; c++)
				{
					if (!IsClientInGame(c) || !IsPlayerAlive(c))
						continue;
					if (!IsSameDimensionAsBoss(c, ent) || IsPlayerProtectedFromBoss(c))
						continue;

					float pPos[3];
					GetClientAbsOrigin(c, pPos);
					if (GetVectorDistance(bossPos, pPos) <= 380.0)
					{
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

	// Render dimension-isolated Boss HP HUD per player
	if (g_hBossHpHud != null)
	{
		SetHudTextParams(-1.0, 0.12, 0.7, 255, 190, 60, 255, 0, 0.0, 0.0, 0.0);
		for (int c = 1; c <= MaxClients; c++)
		{
			if (!IsClientInGame(c) || IsFakeClient(c))
				continue;

			char hudText[256];
			hudText[0] = '\0';
			int shown = 0;

			for (int i = 0; i < MAX_MUTANT_BOSSES && shown < 3; i++)
			{
				if (g_Mutants[i].entRef == INVALID_ENT_REFERENCE)
					continue;
				int ent = EntRefToEntIndex(g_Mutants[i].entRef);
				if (ent == INVALID_ENT_REFERENCE || !IsValidEntity(ent))
					continue;
				if (StrEqual(g_Mutants[i].bossName, "MERASMUS", false))
					continue;
				if (!IsSameDimensionAsBoss(c, ent))
					continue;

				int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
				if (hp <= 0)
					continue;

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
				shown++;
			}

			if (hudText[0] != '\0')
				ShowSyncHudText(c, g_hBossHpHud, "%s", hudText);
			else
				ClearSyncHud(c, g_hBossHpHud);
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

	static const char sBossClasses[][] = { "headless_hatman", "eyeball_boss", "merasmus", "tf_zombie" };
	int updated = 0;

	for (int c = 0; c < sizeof(sBossClasses); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, sBossClasses[c])) != -1)
		{
			if (StrEqual(sBossClasses[c], "tf_zombie", false))
			{
				int hp = HasEntProp(ent, Prop_Data, "m_iHealth") ? GetEntProp(ent, Prop_Data, "m_iHealth") : 0;
				if (hp < 400)
					continue;
			}

			BossMutation chosen = isRandom ? view_as<BossMutation>(GetRandomInt(view_as<int>(Mutant_Gravity), view_as<int>(Mutant_Juggernaut))) : mut;
			RegisterMutantBoss(ent, chosen, false);
			updated++;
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
