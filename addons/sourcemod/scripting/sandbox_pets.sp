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
#tryinclude <forge_economy>
#define REQUIRE_PLUGIN

#define PLUGIN_VERSION "1.0.0"
#define PET_TAG "\x07FFAA33[Pets]\x01"

enum PetMoveStyle
{
	PetMove_Ground = 0, // Walks/hops along the ground below knee height
	PetMove_Hover  = 1  // Flutters/floats smoothly beside the player
}

enum struct PetDef
{
	char id[24];
	char name[48];
	char model[128];
	float scale;
	float zOffset;
	float yawOffset;
	PetMoveStyle style;
	int price;
}

#define PET_COUNT 12
PetDef g_Pets[PET_COUNT];

// ConVars
ConVar g_cvEnabled = null;
ConVar g_cvFreeMode = null;

// SQLite
Database g_hDB = null;

// Per-client state
int g_iPetEntRef[MAXPLAYERS + 1];
int g_iEquippedIdx[MAXPLAYERS + 1];     // -1 = none
int g_iPetDim[MAXPLAYERS + 1];
float g_fPetPos[MAXPLAYERS + 1][3];
float g_fPetFloorZ[MAXPLAYERS + 1];
float g_fPetNextTrace[MAXPLAYERS + 1];
float g_fPetYaw[MAXPLAYERS + 1];
float g_fPetPhase[MAXPLAYERS + 1];
float g_fLastPetFrame = 0.0;
char g_sUnlocked[MAXPLAYERS + 1][256];  // comma-separated pet IDs (for future shop mode)
bool g_bLoadedDB[MAXPLAYERS + 1];
int g_iActivePetOwners = 0;
bool g_bPetsAllowedCached = true;

// =========================================================================
// Plugin Info & Natives (Shop-Ready)
// =========================================================================

public Plugin myinfo =
{
	name = "TF2 Sandbox Knee-High Pets",
	author = "Monkedas Server",
	description = "Cosmetic knee-high animal companions that follow you around (!pet / !pets)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Core_GetActiveMode");
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");

	CreateNative("Pets_HasPet", Native_HasPet);
	CreateNative("Pets_UnlockPet", Native_UnlockPet);
	RegPluginLibrary("sandbox_pets");
	return APLRes_Success;
}

void RegisterPet(int idx, const char[] id, const char[] name, const char[] model, float scale, float zOffset, float yawOffset, PetMoveStyle style, int price)
{
	strcopy(g_Pets[idx].id, sizeof(g_Pets[].id), id);
	strcopy(g_Pets[idx].name, sizeof(g_Pets[].name), name);
	strcopy(g_Pets[idx].model, sizeof(g_Pets[].model), model);
	g_Pets[idx].scale = scale;
	g_Pets[idx].zOffset = zOffset;
	g_Pets[idx].yawOffset = yawOffset;
	g_Pets[idx].style = style;
	g_Pets[idx].price = price;
}

void InitPetCatalog()
{
	// 100% verified stock TF2 models (Zero-FastDL), scaled to shin-high (~10-14 HU tall, halfway between knee and ankle)
	RegisterPet(0,  "frog",      "2Fort Frog",         "models/props_2fort/frog.mdl",                             0.90,  0.0,   0.0, PetMove_Ground, 250);
	RegisterPet(1,  "duck",      "Rubber Duck",        "models/items/target_duck.mdl",                            0.55,  1.0,   0.0, PetMove_Ground, 300);
	RegisterPet(2,  "dove",      "Archimedes Dove",    "models/props_forest/dove.mdl",                            0.80, 15.0,   0.0, PetMove_Hover,  400);
	RegisterPet(3,  "bird",      "Forest Bird",        "models/props_forest/bird.mdl",                            0.85, 14.0,   0.0, PetMove_Hover,  350);
	RegisterPet(4,  "parrot",    "Jungle Macaw",       "models/props_island/macaw_parrot.mdl",                    0.60, 15.0,   0.0, PetMove_Hover,  500);
	RegisterPet(5,  "cow",       "Mini 2Fort Cow",     "models/props_2fort/cow001_reference.mdl",                 0.13,  0.0,  90.0, PetMove_Ground, 600);
	RegisterPet(6,  "croc",      "Mini Crocodile",     "models/props_island/crocodile/crocodile.mdl",             0.14,  1.0,   0.0, PetMove_Ground, 650);
	RegisterPet(7,  "gator",     "Swamp Gator",        "models/props_swamp/gator_ref.mdl",                        0.15,  1.0,   0.0, PetMove_Ground, 650);
	RegisterPet(8,  "bread",     "Bread Monster",      "models/buildables/breadmonster_sapper_placed.mdl",        0.70,  2.0,   0.0, PetMove_Ground, 750);
	RegisterPet(9,  "spider",    "Tiny Spider",        "models/props_halloween/smlprop_spider.mdl",               0.65,  1.0,   0.0, PetMove_Ground, 500);
	RegisterPet(10, "ghost",     "Spooky Mini Ghost",  "models/props_halloween/smlprop_ghost.mdl",                0.40, 14.0,   0.0, PetMove_Hover,  800);
	RegisterPet(11, "yeti",      "Baby Yeti",          "models/props_island/island_atrium_posed_yeti.mdl",        0.13,  0.0,   0.0, PetMove_Ground, 1000);
}

public void OnPluginStart()
{
	InitPetCatalog();

	g_cvEnabled  = CreateConVar("sm_pets_enabled",   "1", "Enable knee-high cosmetic pets (1=on, 0=off)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvFreeMode = CreateConVar("sm_pets_free_mode", "0", "Allow all players to use all pets for free (1=free preview, 0=purchase with Forge Credits)", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvEnabled.AddChangeHook(OnPetsEnabledChanged);

	RegConsoleCmd("sm_pet",  Command_PetMenu, "Open the Pet Companion menu");
	RegConsoleCmd("sm_pets", Command_PetMenu, "Open the Pet Companion menu");
	RegAdminCmd("sm_givepet", Command_GivePet, ADMFLAG_GENERIC, "Unlock a pet for a player: sm_givepet <target> <pet_id|all>");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
	HookEvent("player_team",  Event_PlayerDeath, EventHookMode_Post);

	for (int i = 0; i <= MaxClients; i++)
	{
		g_iPetEntRef[i] = INVALID_ENT_REFERENCE;
		g_iEquippedIdx[i] = -1;
		g_iPetDim[i] = 1;
		g_sUnlocked[i][0] = '\0';
		g_bLoadedDB[i] = false;
	}

	InitDatabase();
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
		DestroyClientPet(i);
}

public void OnMapStart()
{
	for (int i = 0; i < PET_COUNT; i++)
		PrecacheModel(g_Pets[i].model, true);

	for (int i = 1; i <= MaxClients; i++)
	{
		g_iPetEntRef[i] = INVALID_ENT_REFERENCE;
		g_iPetDim[i] = 1;
		g_fPetNextTrace[i] = 0.0;
	}
	g_fLastPetFrame = GetGameTime();
	RefreshPetsAllowed();
}

void RefreshPetsAllowed()
{
	g_bPetsAllowedCached = ArePetsAllowedNow();
	if (!g_bPetsAllowedCached)
	{
		for (int i = 1; i <= MaxClients; i++)
			DestroyClientPet(i);
	}
}

void RecountActivePetOwners()
{
	int count = 0;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_iEquippedIdx[i] >= 0)
			count++;
	}
	g_iActivePetOwners = count;
}

public void OnPetsEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	RefreshPetsAllowed();
}

public void Core_OnModeChanged(const char[] oldMode, const char[] newMode, const char[] mapName)
{
	RefreshPetsAllowed();
}

public void OnClientPutInServer(int client)
{
	g_iPetEntRef[client] = INVALID_ENT_REFERENCE;
	g_iEquippedIdx[client] = -1;
	g_iPetDim[client] = 1;
	g_sUnlocked[client][0] = '\0';
	g_bLoadedDB[client] = false;
	g_fPetPhase[client] = GetRandomFloat(0.0, 6.28);
}

public void OnClientPostAdminCheck(int client)
{
	if (client <= 0 || client > MaxClients || IsFakeClient(client))
		return;

	LoadClientPetData(client);
}

public void OnClientDisconnect(int client)
{
	DestroyClientPet(client);
	g_iEquippedIdx[client] = -1;
	g_sUnlocked[client][0] = '\0';
	g_bLoadedDB[client] = false;
	RecountActivePetOwners();
}

// =========================================================================
// Helpers & Mode/Unlock Checks
// =========================================================================

bool ArePetsAllowedNow()
{
	if (g_cvEnabled == null || !g_cvEnabled.BoolValue)
		return false;

	if (GetFeatureStatus(FeatureType_Native, "Core_GetActiveMode") == FeatureStatus_Available)
	{
		char mode[32];
		Core_GetActiveMode(mode, sizeof(mode));
		// Never reveal hidden players in PropHunt
		if (StrEqual(mode, "prophunt", false))
			return false;
	}
	return true;
}

int FindPetIndexById(const char[] id)
{
	for (int i = 0; i < PET_COUNT; i++)
	{
		if (StrEqual(g_Pets[i].id, id, false))
			return i;
	}
	return -1;
}

bool ClientOwnsPet(int client, int petIdx)
{
	if (petIdx < 0 || petIdx >= PET_COUNT)
		return false;

	if (g_cvFreeMode != null && g_cvFreeMode.BoolValue)
		return true;

	if (CheckCommandAccess(client, "sm_admin", ADMFLAG_GENERIC, true))
		return true;

	char needle[32];
	FormatEx(needle, sizeof(needle), ",%s,", g_Pets[petIdx].id);
	return (StrContains(g_sUnlocked[client], needle, false) != -1);
}

void GrantPetUnlock(int client, const char[] petId)
{
	char needle[32];
	FormatEx(needle, sizeof(needle), ",%s,", petId);
	if (StrContains(g_sUnlocked[client], needle, false) != -1)
		return;

	if (g_sUnlocked[client][0] == '\0')
		Format(g_sUnlocked[client], sizeof(g_sUnlocked[]), ",%s,", petId);
	else
		Format(g_sUnlocked[client], sizeof(g_sUnlocked[]), "%s%s,", g_sUnlocked[client], petId);

	SaveClientPetData(client);
}

public int Native_HasPet(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;
	char petId[24];
	GetNativeString(2, petId, sizeof(petId));
	int idx = FindPetIndexById(petId);
	return ClientOwnsPet(client, idx);
}

public int Native_UnlockPet(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return false;
	char petId[24];
	GetNativeString(2, petId, sizeof(petId));
	if (FindPetIndexById(petId) == -1)
		return false;
	GrantPetUnlock(client, petId);
	return true;
}

// =========================================================================
// Entity Lifecycle & Smooth Follow AI
// =========================================================================

void DestroyClientPet(int client)
{
	if (client <= 0 || client > MaxClients)
		return;

	int ent = EntRefToEntIndex(g_iPetEntRef[client]);
	g_iPetEntRef[client] = INVALID_ENT_REFERENCE;
	if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
	{
		AcceptEntityInput(ent, "Kill");
	}
}

public bool TraceFilter_WorldOnly(int entity, int contentsMask)
{
	return (entity == 0);
}

void SnapPosToFloor(const float inPos[3], float outPos[3])
{
	float start[3], end[3];
	start[0] = inPos[0];
	start[1] = inPos[1];
	start[2] = inPos[2] + 36.0;
	end[0] = inPos[0];
	end[1] = inPos[1];
	end[2] = inPos[2] - 160.0;

	Handle tr = TR_TraceRayFilterEx(start, end, MASK_SOLID_BRUSHONLY, RayType_EndPoint, TraceFilter_WorldOnly);
	if (TR_DidHit(tr))
	{
		TR_GetEndPosition(outPos, tr);
	}
	else
	{
		outPos = inPos;
	}
	delete tr;
}

void SpawnClientPet(int client)
{
	DestroyClientPet(client);

	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
		return;
	if (!ArePetsAllowedNow())
		return;

	int idx = g_iEquippedIdx[client];
	if (idx < 0 || idx >= PET_COUNT || !ClientOwnsPet(client, idx))
		return;

	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent == -1)
		return;

	DispatchKeyValue(ent, "model", g_Pets[idx].model);
	DispatchKeyValue(ent, "solid", "0");
	DispatchKeyValue(ent, "disableshadows", "0");
	DispatchSpawn(ent);

	SetEntPropFloat(ent, Prop_Send, "m_flModelScale", g_Pets[idx].scale);
	SetEntProp(ent, Prop_Send, "m_nSolidType", 0);
	SetEntProp(ent, Prop_Send, "m_usSolidFlags", 4); // FSOLID_NOT_SOLID
	SetEntProp(ent, Prop_Send, "m_CollisionGroup", 2); // COLLISION_GROUP_DEBRIS

	float pPos[3], pAng[3], right[3], spawnPos[3];
	GetClientAbsOrigin(client, pPos);
	GetClientEyeAngles(client, pAng);
	pAng[0] = 0.0;
	pAng[2] = 0.0;
	GetAngleVectors(pAng, NULL_VECTOR, right, NULL_VECTOR);

	spawnPos[0] = pPos[0] + right[0] * 42.0;
	spawnPos[1] = pPos[1] + right[1] * 42.0;
	spawnPos[2] = pPos[2];
	if (g_Pets[idx].style == PetMove_Ground)
		SnapPosToFloor(spawnPos, spawnPos);

	g_fPetPos[client] = spawnPos;
	g_fPetFloorZ[client] = spawnPos[2];
	g_fPetNextTrace[client] = 0.0;
	g_fPetYaw[client] = pAng[1];

	float finalPos[3], finalAng[3];
	finalPos = spawnPos;
	finalPos[2] += g_Pets[idx].zOffset;
	finalAng[0] = 0.0;
	finalAng[1] = pAng[1] + g_Pets[idx].yawOffset;
	finalAng[2] = 0.0;

	TeleportEntity(ent, finalPos, finalAng, NULL_VECTOR);
	g_iPetEntRef[client] = EntIndexToEntRef(ent);

	// Isolate to owner's current dimension
	if (GetFeatureStatus(FeatureType_Native, "Dim_GetClientDimension") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "Dim_SetEntityDimension") == FeatureStatus_Available)
	{
		int dim = Dim_GetClientDimension(client);
		g_iPetDim[client] = dim;
		Dim_SetEntityDimension(ent, dim);
	}
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_iEquippedIdx[client] >= 0)
		RequestFrame(Frame_RespawnPet, GetClientUserId(client));
}

public void Frame_RespawnPet(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client) && g_iEquippedIdx[client] >= 0)
		SpawnClientPet(client);
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && client <= MaxClients)
		DestroyClientPet(client);
}

float NormalizeAngleDelta(float delta)
{
	while (delta > 180.0)  delta -= 360.0;
	while (delta < -180.0) delta += 360.0;
	return delta;
}

public void OnGameFrame()
{
	if (g_iActivePetOwners <= 0 || !g_bPetsAllowedCached)
		return;

	float now = GetGameTime();
	float dt = now - g_fLastPetFrame;
	g_fLastPetFrame = now;
	if (dt < 0.001) dt = 0.015;
	if (dt > 0.05)  dt = 0.05;

	bool hasDim = (GetFeatureStatus(FeatureType_Native, "Dim_GetClientDimension") == FeatureStatus_Available
		&& GetFeatureStatus(FeatureType_Native, "Dim_SetEntityDimension") == FeatureStatus_Available);

	for (int i = 1; i <= MaxClients; i++)
	{
		int idx = g_iEquippedIdx[i];
		if (idx < 0 || idx >= PET_COUNT)
			continue;

		if (!IsClientInGame(i) || !IsPlayerAlive(i))
		{
			DestroyClientPet(i);
			continue;
		}

		// Hide pet while Spy is cloaked/disguised or admin is in !vanish stealth
		bool vanished = (LibraryExists("server_core")
			&& GetFeatureStatus(FeatureType_Native, "Core_IsClientVanished") == FeatureStatus_Available
			&& Core_IsClientVanished(i));
		bool hidden = (TF2_IsPlayerInCondition(i, TFCond_Cloaked) || TF2_IsPlayerInCondition(i, TFCond_Disguised) || vanished);
		int ent = EntRefToEntIndex(g_iPetEntRef[i]);

		if (hidden)
		{
			if (ent != INVALID_ENT_REFERENCE && ent > MaxClients && IsValidEntity(ent))
				DestroyClientPet(i);
			continue;
		}

		if (ent == INVALID_ENT_REFERENCE || ent <= MaxClients || !IsValidEntity(ent))
		{
			SpawnClientPet(i);
			continue;
		}

		// Keep pet synced with owner's dimension
		if (hasDim)
		{
			int dim = Dim_GetClientDimension(i);
			if (dim != g_iPetDim[i])
			{
				g_iPetDim[i] = dim;
				Dim_SetEntityDimension(ent, dim);
			}
		}

		float pPos[3], pAng[3], fwd[3], right[3], goalPos[3];
		GetClientAbsOrigin(i, pPos);
		GetClientEyeAngles(i, pAng);
		pAng[0] = 0.0;
		pAng[2] = 0.0;
		GetAngleVectors(pAng, fwd, right, NULL_VECTOR);

		// Target spot: slightly behind and to the right of the player
		goalPos[0] = pPos[0] - fwd[0] * 32.0 + right[0] * 34.0;
		goalPos[1] = pPos[1] - fwd[1] * 32.0 + right[1] * 34.0;
		goalPos[2] = pPos[2];

		float curPos[3];
		curPos = g_fPetPos[i];

		float dx = goalPos[0] - curPos[0];
		float dy = goalPos[1] - curPos[1];
		float dz = goalPos[2] - curPos[2];
		float dist3D = SquareRoot(dx * dx + dy * dy + dz * dz);
		float dist2D = SquareRoot(dx * dx + dy * dy);

		bool moving = false;
		if (dist3D > 450.0)
		{
			// Teleport catchup (respawn, !tpa, portal gun, zipline)
			curPos = goalPos;
			if (g_Pets[idx].style == PetMove_Ground)
			{
				SnapPosToFloor(curPos, curPos);
				g_fPetFloorZ[i] = curPos[2];
			}
			g_fPetYaw[i] = pAng[1];
		}
		else if (dist2D > 20.0 || FloatAbs(dz) > 28.0)
		{
			moving = (dist2D > 20.0);
			float speed = (dist2D > 140.0) ? 460.0 : 310.0;
			float step = speed * dt;
			float ratio = (dist2D > 0.1) ? (step / dist2D) : 1.0;
			if (ratio > 1.0)
				ratio = 1.0;

			curPos[0] += dx * ratio;
			curPos[1] += dy * ratio;

			if (g_Pets[idx].style == PetMove_Ground)
			{
				// Throttle floor traces to ~16 Hz and smoothly blend Z every tick at 66.7 Hz
				if (now >= g_fPetNextTrace[i])
				{
					g_fPetNextTrace[i] = now + 0.06;
					float snapped[3];
					SnapPosToFloor(curPos, snapped);
					g_fPetFloorZ[i] = snapped[2];
				}
				curPos[2] += (g_fPetFloorZ[i] - curPos[2]) * 0.35;
			}
			else
			{
				curPos[2] += dz * (dt * 6.5);
			}

			if (dist2D > 6.0)
			{
				float targetYaw = RadToDeg(ArcTangent2(dy, dx));
				float diff = NormalizeAngleDelta(targetYaw - g_fPetYaw[i]);
				g_fPetYaw[i] += diff * (dt * 10.0);
			}
		}
		else
		{
			// Idle: gently turn to face same general direction as owner
			float diff = NormalizeAngleDelta(pAng[1] - g_fPetYaw[i]);
			g_fPetYaw[i] += diff * (dt * 4.0);
		}

		g_fPetPos[i] = curPos;

		// Add lively hop/waddle for ground pets, or smooth bobbing for hovering pets
		float drawPos[3], drawAng[3];
		drawPos = curPos;
		drawPos[2] += g_Pets[idx].zOffset;

		float phase = now * 11.0 + g_fPetPhase[i];
		if (g_Pets[idx].style == PetMove_Ground)
		{
			if (moving)
			{
				float hop = FloatAbs(Sine(phase)) * 4.5;
				drawPos[2] += hop;
				drawAng[0] = 0.0;
				drawAng[1] = g_fPetYaw[i] + g_Pets[idx].yawOffset;
				drawAng[2] = Sine(phase) * 8.0; // Cute waddle tilt
			}
			else
			{
				drawPos[2] += Sine(now * 3.0 + g_fPetPhase[i]) * 0.5;
				drawAng[0] = 0.0;
				drawAng[1] = g_fPetYaw[i] + g_Pets[idx].yawOffset;
				drawAng[2] = 0.0;
			}
		}
		else
		{
			drawPos[2] += Sine(now * 4.2 + g_fPetPhase[i]) * 3.5;
			drawAng[0] = moving ? 7.0 : 0.0;
			drawAng[1] = g_fPetYaw[i] + g_Pets[idx].yawOffset;
			drawAng[2] = Sine(now * 3.5 + g_fPetPhase[i]) * 5.0;
		}

		TeleportEntity(ent, drawPos, drawAng, NULL_VECTOR);
	}
}

// =========================================================================
// Commands & Menus
// =========================================================================

bool g_bPetReturnToShop[MAXPLAYERS + 1];

public Action Command_PetMenu(int client, int args)
{
	if (client <= 0 || !IsClientInGame(client))
		return Plugin_Handled;

	if (!ArePetsAllowedNow())
	{
		PrintToChat(client, "%s Pets are disabled in this gamemode.", PET_TAG);
		return Plugin_Handled;
	}

	g_bPetReturnToShop[client] = false;
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "shop", false))
			g_bPetReturnToShop[client] = true;
	}

	ShowPetMenu(client);
	return Plugin_Handled;
}

void ShowPetMenu(int client, int firstItem = 0)
{
	Menu menu = new Menu(Handler_PetMenu);

	int eq = g_iEquippedIdx[client];
	#if defined _forge_economy_included
	bool hasEcon = LibraryExists("forge_economy");
	int credits = hasEcon ? Forge_GetCredits(client) : 0;
	if (eq >= 0 && eq < PET_COUNT)
		menu.SetTitle("Pet Companions (Credits: %d)\nActive Pet: %s", credits, g_Pets[eq].name);
	else
		menu.SetTitle("Pet Companions (Credits: %d)\nActive Pet: None", credits);
	#else
	if (eq >= 0 && eq < PET_COUNT)
		menu.SetTitle("Pet Companions\nActive Pet: %s", g_Pets[eq].name);
	else
		menu.SetTitle("Pet Companions\nActive Pet: None");
	#endif

	menu.AddItem("none", (eq == -1) ? "[X] None (Dismiss Pet)" : "Dismiss Current Pet");

	bool freeMode = (g_cvFreeMode != null && g_cvFreeMode.BoolValue);
	char line[96];
	for (int i = 0; i < PET_COUNT; i++)
	{
		bool owned = ClientOwnsPet(client, i);
		if (eq == i)
			Format(line, sizeof(line), "[X] %s", g_Pets[i].name);
		else if (owned || freeMode)
			Format(line, sizeof(line), "%s", g_Pets[i].name);
		else
			Format(line, sizeof(line), "[Buy - %d cr] %s", g_Pets[i].price, g_Pets[i].name);

		menu.AddItem(g_Pets[i].id, line);
	}

	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.DisplayAt(client, firstItem, MENU_TIME_FOREVER);
}

public int Handler_PetMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}
	if (action == MenuAction_Cancel && item == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
		{
			bool backToShop = g_bPetReturnToShop[client];
			g_bPetReturnToShop[client] = false;
			FakeClientCommand(client, backToShop ? "sm_shop" : "sm_hub");
		}
		return 0;
	}
	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[24];
	menu.GetItem(item, info, sizeof(info));

	if (StrEqual(info, "none"))
	{
		g_iEquippedIdx[client] = -1;
		RecountActivePetOwners();
		DestroyClientPet(client);
		SaveClientPetData(client);
		PrintToChat(client, "%s Dismissed your pet companion.", PET_TAG);
		ShowPetMenu(client, menu.Selection);
		return 0;
	}

	int idx = FindPetIndexById(info);
	if (idx == -1)
		return 0;

	if (!ClientOwnsPet(client, idx))
	{
		#if defined _forge_economy_included
		if (LibraryExists("forge_economy"))
		{
			char uKey[32];
			FormatEx(uKey, sizeof(uKey), "pet_%s", g_Pets[idx].id);
			if (!Forge_BuyUnlock(client, uKey, g_Pets[idx].price, g_Pets[idx].name))
			{
				ShowPetMenu(client, menu.Selection);
				return 0;
			}
			GrantPetUnlock(client, g_Pets[idx].id);
		}
		else
		{
			PrintToChat(client, "%s You haven't unlocked \x03%s\x01 yet!", PET_TAG, g_Pets[idx].name);
			ShowPetMenu(client, menu.Selection);
			return 0;
		}
		#else
		PrintToChat(client, "%s You haven't unlocked \x03%s\x01 yet!", PET_TAG, g_Pets[idx].name);
		ShowPetMenu(client, menu.Selection);
		return 0;
		#endif
	}

	g_iEquippedIdx[client] = idx;
	RecountActivePetOwners();
	SaveClientPetData(client);
	if (IsPlayerAlive(client))
		SpawnClientPet(client);

	PrintToChat(client, "%s Equipped \x03%s\x01! It will now follow you around.", PET_TAG, g_Pets[idx].name);
	ShowPetMenu(client, menu.Selection);
	return 0;
}

public Action Command_GivePet(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "[Pets] Usage: sm_givepet <target> <pet_id|all>");
		return Plugin_Handled;
	}

	char targetArg[64], petArg[24];
	GetCmdArg(1, targetArg, sizeof(targetArg));
	GetCmdArg(2, petArg, sizeof(petArg));

	bool grantAll = StrEqual(petArg, "all", false);
	int petIdx = grantAll ? 0 : FindPetIndexById(petArg);
	if (!grantAll && petIdx == -1)
	{
		ReplyToCommand(client, "[Pets] Unknown pet ID '%s'.", petArg);
		return Plugin_Handled;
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

	for (int i = 0; i < count; i++)
	{
		int t = targetList[i];
		if (!IsClientInGame(t) || IsFakeClient(t))
			continue;

		if (grantAll)
		{
			for (int p = 0; p < PET_COUNT; p++)
				GrantPetUnlock(t, g_Pets[p].id);
			PrintToChat(t, "%s You unlocked \x03ALL Pet Companions\x01! Type \x03!pet\x01 to equip one.", PET_TAG);
		}
		else
		{
			GrantPetUnlock(t, g_Pets[petIdx].id);
			PrintToChat(t, "%s You unlocked the \x03%s\x01 pet! Type \x03!pet\x01 to equip it.", PET_TAG, g_Pets[petIdx].name);
		}
	}

	ReplyToCommand(client, "[Pets] Granted %s to %s.", grantAll ? "all pets" : g_Pets[petIdx].name, targetName);
	return Plugin_Handled;
}

// =========================================================================
// SQLite Persistence (Equipped Pet + Unlocked Pets for Future Shop)
// =========================================================================

void InitDatabase()
{
	Database.Connect(SQL_OnDatabaseConnect, "storage-local");
}

public void SQL_OnDatabaseConnect(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("[Pets] Failed to connect to storage-local SQLite DB: %s", error);
		return;
	}

	g_hDB = db;

	char query[384];
	Format(query, sizeof(query),
		"CREATE TABLE IF NOT EXISTS sandbox_pets_users ("
		... "steamid TEXT PRIMARY KEY, "
		... "equipped_pet TEXT DEFAULT '', "
		... "unlocked_pets TEXT DEFAULT ''"
		... ");");
	g_hDB.Query(SQL_OnGenericResult, query);

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && IsClientAuthorized(i) && !IsFakeClient(i))
			LoadClientPetData(i);
	}
}

public void SQL_OnGenericResult(Database db, DBResultSet results, const char[] error, any data)
{
	if (error[0] != '\0')
		LogError("[Pets] SQL error: %s", error);
}

void SaveClientPetData(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64], escEq[48], escUnlocked[512];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;

	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));
	if (g_iEquippedIdx[client] >= 0 && g_iEquippedIdx[client] < PET_COUNT)
		g_hDB.Escape(g_Pets[g_iEquippedIdx[client]].id, escEq, sizeof(escEq));
	else
		escEq[0] = '\0';
	g_hDB.Escape(g_sUnlocked[client], escUnlocked, sizeof(escUnlocked));

	char query[768];
	Format(query, sizeof(query),
		"INSERT OR REPLACE INTO sandbox_pets_users (steamid, equipped_pet, unlocked_pets) VALUES ('%s', '%s', '%s');",
		escSteam, escEq, escUnlocked);
	g_hDB.Query(SQL_OnGenericResult, query);
}

void LoadClientPetData(int client)
{
	if (g_hDB == null || client <= 0 || client > MaxClients || IsFakeClient(client) || !IsClientAuthorized(client))
		return;

	char steamId[32], escSteam[64];
	if (!GetClientAuthId(client, AuthId_Steam2, steamId, sizeof(steamId)))
		return;
	g_hDB.Escape(steamId, escSteam, sizeof(escSteam));

	char query[256];
	Format(query, sizeof(query),
		"SELECT equipped_pet, unlocked_pets FROM sandbox_pets_users WHERE steamid = '%s';", escSteam);
	g_hDB.Query(SQL_OnLoadPetData, query, GetClientUserId(client));
}

public void SQL_OnLoadPetData(Database db, DBResultSet results, const char[] error, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || !IsClientInGame(client) || error[0] != '\0' || results == null)
		return;

	g_bLoadedDB[client] = true;
	if (!results.FetchRow())
		return;

	char eqId[24];
	results.FetchString(0, eqId, sizeof(eqId));
	results.FetchString(1, g_sUnlocked[client], sizeof(g_sUnlocked[]));

	int idx = FindPetIndexById(eqId);
	if (idx != -1 && ClientOwnsPet(client, idx))
	{
		g_iEquippedIdx[client] = idx;
		RecountActivePetOwners();
		if (IsPlayerAlive(client))
			SpawnClientPet(client);
	}
}
