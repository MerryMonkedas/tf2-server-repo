#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <tf2_stocks>

#undef REQUIRE_EXTENSIONS
#include <forge_native>
#define REQUIRE_EXTENSIONS

#undef REQUIRE_PLUGIN
#include <server_core>
#include <dimensions>
#define REQUIRE_PLUGIN

native int Build_ReturnEntityOwner(int entity);

#define PLUGIN_VERSION "1.1.0"
#define FN_TAG "\x0700E5FF[Forge Native]\x01"
#define SOUND_APPLY "buttons/button14.wav"

bool g_bHasBuild = false;
ConVar g_hSvGravity = null;
float g_fClientRenderDist[MAXPLAYERS + 1];
int g_iSelectedMat[MAXPLAYERS + 1];
float g_fSelectedWeight[MAXPLAYERS + 1];
float g_fSelectedBuoyancy[MAXPLAYERS + 1];
float g_fPropBuoyancy[2049];
int g_iBuoyantList[256];
int g_iBuoyantPropCount = 0;

int g_iPropMat[2049];
int g_iCustomMatPropCount = 0;
float g_fPrevVel[MAXPLAYERS + 1][3];
int g_iLastGround[MAXPLAYERS + 1];
float g_fNextStepSound[MAXPLAYERS + 1];
float g_fRubberSafeUntil[MAXPLAYERS + 1];

// 100% verified Source Engine / TF2 surfaceproperties.txt names
static const char g_sPhysMats[][] = {
	"ice",
	"rubber",
	"rubbertire",
	"metal",
	"wood",
	"glass",
	"concrete",
	"plastic",
	"flesh"
};

static const char g_sPhysMatLabels[][] = {
	"Ice (Ultra Slippery)",
	"Rubber (Bouncy Trampoline)",
	"Rubber Tire (Grippy & Bouncy)",
	"Metal",
	"Wood",
	"Glass",
	"Concrete",
	"Plastic",
	"Flesh (Squishy)"
};

// 100% stock TF2/HL2 surface sounds (Zero-FastDL)
static const char g_sPhysMatSounds[][] = {
	"physics/glass/glass_sheet_impact_soft1.wav",
	"physics/rubber/rubber_tire_impact_hard1.wav",
	"physics/rubber/rubber_tire_impact_soft1.wav",
	"physics/metal/metal_solid_impact_soft1.wav",
	"physics/wood/wood_box_impact_soft1.wav",
	"physics/glass/glass_impact_soft1.wav",
	"physics/concrete/concrete_impact_soft1.wav",
	"physics/plastic/plastic_box_impact_soft1.wav",
	"physics/flesh/flesh_squishy_impact_hard1.wav"
};

public Plugin myinfo =
{
	name = "Forge Native Tools (!renderdist, !weight, !physmat, !buoyancy)",
	author = "The Forge",
	description = "Sandbox tools powered by forge_native.ext.2.tf2.so (C++ Render-Distance Culler & VPhysics031 Havok Bridge)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("Build_ReturnEntityOwner");
	return APLRes_Success;
}

bool IsForgeNativeReady()
{
	return (GetFeatureStatus(FeatureType_Native, "ForgePhys_IsValid") == FeatureStatus_Available);
}

public void OnPluginStart()
{
	CreateConVar("sm_forge_native_tools_version", PLUGIN_VERSION, "Forge Native Tools version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_renderdist", Command_RenderDist, "Set your personal prop render distance for higher FPS: !renderdist [distance|off]");
	RegConsoleCmd("sm_weight", Command_Weight, "Set the real Havok mass (kg) of the physics prop you aim at: !weight [1-5000]");
	RegConsoleCmd("sm_physmat", Command_PhysMat, "Set the physical surface material of the prop you aim at: !physmat [ice|rubber|metal|...]");
	RegConsoleCmd("sm_buoyancy", Command_Buoyancy, "Set the water buoyancy ratio of the prop you aim at: !buoyancy [0.0-2.0]");
	RegAdminCmd("sm_perf", Command_ForgePerf, ADMFLAG_GENERIC, "Display live forge_native C++ stability, edict, Havok & async telemetry");
	RegAdminCmd("sm_health", Command_ForgePerf, ADMFLAG_GENERIC, "Display live forge_native C++ stability, edict, Havok & async telemetry");

	g_bHasBuild = (GetFeatureStatus(FeatureType_Native, "Build_ReturnEntityOwner") == FeatureStatus_Available);
	g_hSvGravity = FindConVar("sv_gravity");
	PrecacheAllToolSounds();
	AddNormalSoundHook(Hook_RubberFallSound);

	for (int i = 1; i <= MaxClients; i++)
	{
		g_fClientRenderDist[i] = 0.0;
		g_iSelectedMat[i] = 0;
		g_fSelectedWeight[i] = 500.0;
		g_fSelectedBuoyancy[i] = 1.5;
		g_iLastGround[i] = -1;
		g_fNextStepSound[i] = 0.0;
		g_fRubberSafeUntil[i] = 0.0;
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_OnTakeDamage, OnTakeDamage_RubberSafe);
	}

	for (int e = 0; e <= 2048; e++)
	{
		g_fPropBuoyancy[e] = 0.0;
		g_iPropMat[e] = -1;
	}
	g_iBuoyantPropCount = 0;
	g_iCustomMatPropCount = 0;

	if (IsForgeNativeReady())
		TagAllExistingPropsCullable();
}

public void OnPluginEnd()
{
	g_iBuoyantPropCount = 0;
}

public void OnAllPluginsLoaded()
{
	g_bHasBuild = (GetFeatureStatus(FeatureType_Native, "Build_ReturnEntityOwner") == FeatureStatus_Available);
	if (IsForgeNativeReady())
		TagAllExistingPropsCullable();
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "forge_native", false))
		TagAllExistingPropsCullable();
}

public void OnMapStart()
{
	PrecacheAllToolSounds();
	for (int i = 1; i <= MaxClients; i++)
	{
		g_fClientRenderDist[i] = 0.0;
		g_iSelectedMat[i] = 0;
		g_fSelectedWeight[i] = 500.0;
		g_fSelectedBuoyancy[i] = 1.5;
		g_iLastGround[i] = -1;
		g_fNextStepSound[i] = 0.0;
		g_fRubberSafeUntil[i] = 0.0;
		if (IsClientInGame(i))
			SDKHook(i, SDKHook_OnTakeDamage, OnTakeDamage_RubberSafe);
	}
	for (int e = 0; e <= 2048; e++)
	{
		g_fPropBuoyancy[e] = 0.0;
		g_iPropMat[e] = -1;
	}
	g_iBuoyantPropCount = 0;
	g_iCustomMatPropCount = 0;
	if (IsForgeNativeReady())
	{
		for (int i = 1; i <= MaxClients; i++)
			ForgeNative_SetClientRenderDist(i, 0.0);
	}
}

void PrecacheAllToolSounds()
{
	PrecacheSound(SOUND_APPLY, true);
	for (int i = 0; i < sizeof(g_sPhysMatSounds); i++)
		PrecacheSound(g_sPhysMatSounds[i], true);
}

public void OnClientPutInServer(int client)
{
	g_fClientRenderDist[client] = 0.0;
	g_iSelectedMat[client] = 0;
	g_fSelectedWeight[client] = 500.0;
	g_fSelectedBuoyancy[client] = 1.5;
	g_iLastGround[client] = -1;
	g_fNextStepSound[client] = 0.0;
	g_fRubberSafeUntil[client] = 0.0;
	SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamage_RubberSafe);
	if (IsForgeNativeReady())
		ForgeNative_SetClientRenderDist(client, 0.0);
}

public Action OnTakeDamage_RubberSafe(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (g_iCustomMatPropCount <= 0 || (damagetype & DMG_FALL) == 0)
		return Plugin_Continue;
	if (victim <= 0 || victim > MaxClients || !IsClientInGame(victim))
		return Plugin_Continue;

	if (GetGameTime() < g_fRubberSafeUntil[victim])
	{
		SetEntPropFloat(victim, Prop_Send, "m_flFallVelocity", 0.0);
		return Plugin_Handled;
	}

	int ground = GetEntPropEnt(victim, Prop_Send, "m_hGroundEntity");
	if (ground > MaxClients && ground < 2048 && (g_iPropMat[ground] == 1 || g_iPropMat[ground] == 2))
	{
		g_fRubberSafeUntil[victim] = GetGameTime() + 0.30;
		SetEntPropFloat(victim, Prop_Send, "m_flFallVelocity", 0.0);
		return Plugin_Handled;
	}

	// Fallback check 24 HU below feet in case DMG_FALL fires right before m_hGroundEntity updates
	float pos[3], end[3];
	GetClientAbsOrigin(victim, pos);
	end = pos;
	end[2] -= 24.0;
	Handle tr = TR_TraceRayFilterEx(pos, end, MASK_SOLID, RayType_EndPoint, TraceFilter_IgnorePlayers, victim);
	int hit = TR_DidHit(tr) ? TR_GetEntityIndex(tr) : -1;
	delete tr;
	if (hit > MaxClients && hit < 2048 && (g_iPropMat[hit] == 1 || g_iPropMat[hit] == 2))
	{
		g_fRubberSafeUntil[victim] = GetGameTime() + 0.30;
		SetEntPropFloat(victim, Prop_Send, "m_flFallVelocity", 0.0);
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

public Action Hook_RubberFallSound(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed)
{
	if (g_iCustomMatPropCount <= 0 || entity <= 0 || entity > MaxClients || !IsClientInGame(entity))
		return Plugin_Continue;

	if (StrContains(sample, "fallpain", false) == -1 && StrContains(sample, "fall_damage", false) == -1)
		return Plugin_Continue;

	if (GetGameTime() < g_fRubberSafeUntil[entity])
		return Plugin_Stop;

	int ground = GetEntPropEnt(entity, Prop_Send, "m_hGroundEntity");
	if (ground > MaxClients && ground < 2048 && (g_iPropMat[ground] == 1 || g_iPropMat[ground] == 2))
		return Plugin_Stop;

	return Plugin_Continue;
}

public void OnClientDisconnect(int client)
{
	g_fClientRenderDist[client] = 0.0;
	if (IsForgeNativeReady())
		ForgeNative_SetClientRenderDist(client, 0.0);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (!IsForgeNativeReady() || entity <= MaxClients || entity >= 2048)
		return;

	if (StrContains(classname, "prop_dynamic", false) == 0 || StrContains(classname, "prop_physics", false) == 0)
	{
		RequestFrame(Frame_CheckPropCullable, EntIndexToEntRef(entity));
	}
}

public void Frame_CheckPropCullable(int ref)
{
	if (!IsForgeNativeReady())
		return;
	int ent = EntRefToEntIndex(ref);
	if (ent == INVALID_ENT_REFERENCE || ent <= MaxClients || ent >= 2048 || !IsValidEntity(ent))
		return;

	if (!g_bHasBuild || Build_ReturnEntityOwner(ent) > 0)
		ForgeNative_SetEntityCullable(ent, true);
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < 2048)
	{
		if (g_fPropBuoyancy[entity] > 0.0)
			RegisterPropBuoyancy(entity, 0.0);
		if (g_iPropMat[entity] >= 0)
		{
			g_iPropMat[entity] = -1;
			if (g_iCustomMatPropCount > 0) g_iCustomMatPropCount--;
		}
		if (IsForgeNativeReady())
			ForgeNative_SetEntityCullable(entity, false);
	}
}

void RegisterPropBuoyancy(int ent, float ratio)
{
	if (ent <= MaxClients || ent >= 2048)
		return;

	bool isBuoyant = (ratio > 0.01);
	g_fPropBuoyancy[ent] = isBuoyant ? ratio : 0.0;

	int idx = -1;
	for (int i = 0; i < g_iBuoyantPropCount; i++)
	{
		if (g_iBuoyantList[i] == ent)
		{
			idx = i;
			break;
		}
	}

	if (isBuoyant)
	{
		if (idx == -1 && g_iBuoyantPropCount < sizeof(g_iBuoyantList))
			g_iBuoyantList[g_iBuoyantPropCount++] = ent;
	}
	else if (idx != -1)
	{
		g_iBuoyantList[idx] = g_iBuoyantList[--g_iBuoyantPropCount];
	}
}

public void OnGameFrame()
{
	if (g_iBuoyantPropCount <= 0 || !IsForgeNativeReady())
		return;

	float dt = GetGameFrameTime();
	if (dt <= 0.0 || dt > 0.1)
		dt = 0.015;

	float pos[3], ang[3], fwd[3], right[3], up[3], mins[3], maxs[3], probe[3], vel[3], angVel[3], addVel[3], addAng[3];
	float corners[4][3], cornerSub[4];

	for (int i = g_iBuoyantPropCount - 1; i >= 0; i--)
	{
		int e = g_iBuoyantList[i];
		float ratio = (e > MaxClients && e < 2048) ? g_fPropBuoyancy[e] : 0.0;
		if (ratio <= 0.01 || !IsValidEntity(e) || !ForgePhys_IsValid(e))
		{
			if (e > MaxClients && e < 2048)
				g_fPropBuoyancy[e] = 0.0;
			g_iBuoyantList[i] = g_iBuoyantList[--g_iBuoyantPropCount];
			continue;
		}

		GetEntPropVector(e, Prop_Data, "m_vecAbsOrigin", pos);
		GetEntPropVector(e, Prop_Data, "m_angAbsRotation", ang);
		GetEntPropVector(e, Prop_Data, "m_vecMins", mins);
		GetEntPropVector(e, Prop_Data, "m_vecMaxs", maxs);
		GetAngleVectors(ang, fwd, right, up);

		// Transform local bounding box center & 4 pontoon corners into true world space
		float cx = (mins[0] + maxs[0]) * 0.5;
		float cy = (mins[1] + maxs[1]) * 0.5;
		float cz = (mins[2] + maxs[2]) * 0.5;

		float hx = (maxs[0] - mins[0]) * 0.36;
		float hy = (maxs[1] - mins[1]) * 0.36;
		if (hx < 8.0) hx = 8.0;
		if (hx > 96.0) hx = 96.0;
		if (hy < 8.0) hy = 8.0;
		if (hy > 96.0) hy = 96.0;

		float halfH = (maxs[2] - mins[2]) * 0.5;
		if (halfH < 12.0) halfH = 12.0;
		if (halfH > 48.0) halfH = 48.0;

		static const float sx[4] = { 1.0,  1.0, -1.0, -1.0 };
		static const float sy[4] = { 1.0, -1.0,  1.0, -1.0 };

		float avgSub = 0.0;
		bool anyInWater = false;

		for (int k = 0; k < 4; k++)
		{
			float lx = cx + sx[k] * hx;
			float ly = cy + sy[k] * hy;
			corners[k][0] = pos[0] + fwd[0] * lx + right[0] * ly + up[0] * cz;
			corners[k][1] = pos[1] + fwd[1] * lx + right[1] * ly + up[1] * cz;
			corners[k][2] = pos[2] + fwd[2] * lx + right[2] * ly + up[2] * cz;

			float botZ = corners[k][2] - halfH;
			float topZ = corners[k][2] + halfH;

			probe[0] = corners[k][0];
			probe[1] = corners[k][1];
			probe[2] = botZ;
			if ((TR_GetPointContents(probe) & MASK_WATER) == 0)
			{
				cornerSub[k] = 0.0;
				continue;
			}

			anyInWater = true;
			probe[2] = topZ;
			if ((TR_GetPointContents(probe) & MASK_WATER) != 0)
			{
				cornerSub[k] = 1.0;
			}
			else
			{
				// 4-step bisection locates the exact waterline at this corner
				float lo = botZ;
				float hi = topZ;
				for (int step = 0; step < 4; step++)
				{
					float mid = (lo + hi) * 0.5;
					probe[2] = mid;
					if ((TR_GetPointContents(probe) & MASK_WATER) != 0)
						lo = mid;
					else
						hi = mid;
				}
				float s = (lo - botZ) / (2.0 * halfH);
				if (s < 0.01) s = 0.01;
				if (s > 1.0) s = 1.0;
				cornerSub[k] = s;
			}
			avgSub += cornerSub[k];
		}

		if (!anyInWater)
			continue;

		avgSub *= 0.25;
		ForgePhys_Wake(e);
		ForgePhys_GetVelocity(e, vel, angVel);

		// Critically-damped Archimedes buoyancy across the full prop height:
		//   0.50 -> ~83% submerged (barely peeking out)
		//   1.00 -> ~58% submerged (floating at midline)
		//   1.50 -> ~33% submerged (high-riding boat)
		//   2.00 ->  ~8% submerged (skims right on top like a cork)
		float grav = (g_hSvGravity != null) ? g_hSvGravity.FloatValue : 800.0;
		if (grav < 50.0) grav = 50.0;

		float eqSub = 1.08 - (ratio * 0.50);
		if (eqSub < 0.06) eqSub = 0.06;
		if (eqSub > 0.94) eqSub = 0.94;

		// Smooth proportional restoring force around equilibrium waterline
		float maxAccel = grav * (1.25 + ratio * 0.85);
		float buoyAccel = grav + (avgSub - eqSub) * (grav * 3.2);
		if (buoyAccel < 0.0) buoyAccel = 0.0;
		if (buoyAccel > maxAccel) buoyAccel = maxAccel;

		// Strong vertical damping kills surface bounce so props settle like real boats
		float dampZ = -vel[2] * (4.8 * avgSub + 1.2);
		addVel[0] = -vel[0] * (1.8 * avgSub) * dt;
		addVel[1] = -vel[1] * (1.8 * avgSub) * dt;
		addVel[2] = (buoyAccel + dampZ) * dt;

		addAng[0] = -angVel[0] * (3.6 * avgSub + 0.8) * dt;
		addAng[1] = -angVel[1] * (3.6 * avgSub + 0.8) * dt;
		addAng[2] = -angVel[2] * (3.6 * avgSub + 0.8) * dt;

		ForgePhys_AddVelocity(e, addVel, addAng);

		// 4-corner hydrostatic self-righting torque: deeper corners get extra upward impulse
		// while dry corners pull down slightly, leveling wide platforms/rafts flat on the water
		float mass = ForgePhys_GetMass(e);
		if (mass > 0.5)
		{
			float force[3];
			force[0] = 0.0;
			force[1] = 0.0;
			for (int k = 0; k < 4; k++)
			{
				float diff = cornerSub[k] - avgSub;
				if (FloatAbs(diff) < 0.02)
					continue;
				force[2] = mass * diff * (grav * 0.35) * dt;
				ForgePhys_ApplyForceOffset(e, force, corners[k]);
			}
		}
	}
}

void TagAllExistingPropsCullable()
{
	static const char clsNames[][] = { "prop_dynamic*", "prop_physics*" };
	for (int c = 0; c < sizeof(clsNames); c++)
	{
		int ent = -1;
		while ((ent = FindEntityByClassname(ent, clsNames[c])) != -1)
		{
			if (ent <= MaxClients || ent >= 2048)
				continue;
			if (!g_bHasBuild || Build_ReturnEntityOwner(ent) > 0)
				ForgeNative_SetEntityCullable(ent, true);
		}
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
	return (StrEqual(mode, "sandbox", false) || StrEqual(mode, "trade", false) || StrEqual(mode, "idle", false));
}

public bool TraceFilter_IgnorePlayers(int entity, int contentsMask, any data)
{
	return (entity > MaxClients || entity == 0);
}

int TraceAimPhysicsProp(int client)
{
	float eyePos[3], eyeAng[3], hitPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		PrintToChat(client, "%s Aim directly at a physics prop first!", FN_TAG);
		return -1;
	}

	int ent = TR_GetEntityIndex(tr);
	TR_GetEndPosition(hitPos, tr);
	delete tr;

	if (ent <= MaxClients || !IsValidEntity(ent))
	{
		PrintToChat(client, "%s Aim directly at a physics prop first!", FN_TAG);
		return -1;
	}
	if (GetVectorDistance(eyePos, hitPos) > 650.0)
	{
		PrintToChat(client, "%s Move closer to the physics prop!", FN_TAG);
		return -1;
	}
	if (LibraryExists("dimensions") && !Dim_IsSameDimension(client, ent))
	{
		PrintToChat(client, "%s That prop is in another dimension!", FN_TAG);
		return -1;
	}
	if (!ForgePhys_IsValid(ent))
	{
		PrintToChat(client, "%s That prop has no live physics body (spawn a Physics Prop or unfreeze it first).", FN_TAG);
		return -1;
	}
	return ent;
}

// =========================================================================
// 1. Per-Client Render Distance Prop Culler (!renderdist)
// =========================================================================

public Action Command_RenderDist(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (!IsForgeNativeReady())
	{
		PrintToChat(client, "%s Forge Native extension is not loaded.", FN_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "off", false) || StrEqual(arg, "0", false) || StrEqual(arg, "max", false))
		{
			g_fClientRenderDist[client] = 0.0;
			ForgeNative_SetClientRenderDist(client, 0.0);
			PrintToChat(client, "%s Prop Render Distance set to \x03Unlimited (Default)\x01.", FN_TAG);
			return Plugin_Handled;
		}
		float dist = StringToFloat(arg);
		if (dist < 400.0) dist = 400.0;
		if (dist > 12000.0) dist = 12000.0;
		g_fClientRenderDist[client] = dist;
		ForgeNative_SetClientRenderDist(client, dist);
		PrintToChat(client, "%s Prop Render Distance set to \x03%.0f HU\x01 (distant Sandbox props culled for higher FPS!).", FN_TAG, dist);
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_RenderDist);
	if (g_fClientRenderDist[client] > 0.0)
		menu.SetTitle("Prop Render Distance (FPS Booster)\nCurrent: %.0f HU", g_fClientRenderDist[client]);
	else
		menu.SetTitle("Prop Render Distance (FPS Booster)\nCurrent: Unlimited (Default)");

	menu.AddItem("0",    "Unlimited (Default)");
	menu.AddItem("1200", "1200 HU (Max FPS — Close Builds Only)");
	menu.AddItem("2200", "2200 HU (Balanced)");
	menu.AddItem("3500", "3500 HU (Far)");
	menu.AddItem("5500", "5500 HU (Ultra Far)");
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_RenderDist(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	float dist = StringToFloat(info);
	g_fClientRenderDist[client] = dist;
	ForgeNative_SetClientRenderDist(client, dist);
	if (dist <= 0.0)
		PrintToChat(client, "%s Prop Render Distance set to \x03Unlimited\x01.", FN_TAG);
	else
		PrintToChat(client, "%s Prop Render Distance set to \x03%.0f HU\x01.", FN_TAG, dist);
	return 0;
}

// =========================================================================
// 2. Native Havok Tools (!weight, !physmat, !buoyancy)
// =========================================================================

public Action Command_Weight(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;
	if (!IsSandboxAllowed())
	{
		PrintToChat(client, "%s Weight tool is only available in Sandbox and Trade.", FN_TAG);
		return Plugin_Handled;
	}
	if (!IsForgeNativeReady())
	{
		PrintToChat(client, "%s Forge Native extension is not loaded.", FN_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		int ent = TraceAimPhysicsProp(client);
		if (ent == -1)
			return Plugin_Handled;

		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		float mass = StrEqual(arg, "apply", false) ? g_fSelectedWeight[client] : StringToFloat(arg);
		if (mass < 1.0) mass = 1.0;
		if (mass > 5000.0) mass = 5000.0;
		g_fSelectedWeight[client] = mass;

		ForgePhys_SetMass(ent, mass);
		ForgePhys_Wake(ent);
		EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 110);
		PrintToChat(client, "%s Set prop mass to \x03%.1f kg\x01!", FN_TAG, mass);
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_WeightMenu);
	menu.SetTitle("Prop Weight (Selected: %.0f kg)\nPick a preset (Left-Click ToolGun to stamp):", g_fSelectedWeight[client]);
	menu.AddItem("5",    "5 kg (Featherweight)");
	menu.AddItem("25",   "25 kg (Light)");
	menu.AddItem("100",  "100 kg (Standard)");
	menu.AddItem("500",  "500 kg (Heavy)");
	menu.AddItem("2000", "2000 kg (Wrecking Ball)");
	menu.AddItem("5000", "5000 kg (Juggernaut)");
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_WeightMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	float mass = StringToFloat(info);
	g_fSelectedWeight[client] = mass;

	int ent = TraceAimPhysicsPropSilent(client);
	if (ent != -1)
	{
		ForgePhys_SetMass(ent, mass);
		ForgePhys_Wake(ent);
		EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 110);
		PrintToChat(client, "%s Set prop mass to \x03%.1f kg\x01! (Left-Click to apply to more props.)", FN_TAG, mass);
	}
	else
	{
		PrintToChat(client, "%s Selected weight \x03%.1f kg\x01 — Left-Click any physics prop with ToolGun #19 to apply!", FN_TAG, mass);
	}
	return 0;
}

int TraceAimPhysicsPropSilent(int client)
{
	float eyePos[3], eyeAng[3], hitPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		return -1;
	}
	int ent = TR_GetEntityIndex(tr);
	TR_GetEndPosition(hitPos, tr);
	delete tr;

	if (ent <= MaxClients || !IsValidEntity(ent) || GetVectorDistance(eyePos, hitPos) > 650.0)
		return -1;
	if (LibraryExists("dimensions") && !Dim_IsSameDimension(client, ent))
		return -1;
	if (!ForgePhys_IsValid(ent))
		return -1;
	return ent;
}

int TraceAimMaterialProp(int client, bool silent)
{
	float eyePos[3], eyeAng[3], hitPos[3];
	GetClientEyePosition(client, eyePos);
	GetClientEyeAngles(client, eyeAng);

	Handle tr = TR_TraceRayFilterEx(eyePos, eyeAng, MASK_SOLID, RayType_Infinite, TraceFilter_IgnorePlayers, client);
	if (!TR_DidHit(tr))
	{
		delete tr;
		if (!silent)
			PrintToChat(client, "%s Aim directly at a Sandbox prop (within 650 HU) to set its material.", FN_TAG);
		return -1;
	}
	int ent = TR_GetEntityIndex(tr);
	TR_GetEndPosition(hitPos, tr);
	delete tr;

	if (ent <= MaxClients || ent >= 2048 || !IsValidEntity(ent) || GetVectorDistance(eyePos, hitPos) > 650.0)
	{
		if (!silent)
			PrintToChat(client, "%s Aim directly at a Sandbox prop (within 650 HU) to set its material.", FN_TAG);
		return -1;
	}
	if (LibraryExists("dimensions") && !Dim_IsSameDimension(client, ent))
	{
		if (!silent)
			PrintToChat(client, "%s That prop is in another dimension.", FN_TAG);
		return -1;
	}

	char cls[48];
	GetEntityClassname(ent, cls, sizeof(cls));
	if (StrContains(cls, "prop_physics", false) != 0 && StrContains(cls, "prop_dynamic", false) != 0)
	{
		if (!silent)
			PrintToChat(client, "%s Aim at a Sandbox prop (physics or dynamic) to change its surface material.", FN_TAG);
		return -1;
	}
	return ent;
}

int FindPhysMatIndex(const char[] mat)
{
	for (int i = 0; i < sizeof(g_sPhysMats); i++)
	{
		if (StrEqual(mat, g_sPhysMats[i], false))
			return i;
	}
	return -1;
}

bool ApplyPropMaterial(int ent, const char[] mat)
{
	int matIdx = FindPhysMatIndex(mat);
	bool appliedHavok = false;

	if (IsForgeNativeReady() && ForgePhys_IsValid(ent))
	{
		appliedHavok = ForgePhys_SetMaterialName(ent, mat);
		if (appliedHavok)
		{
			if (matIdx == 0) // ice: near-zero linear damping so pushed props glide across the map
				ForgePhys_SetDamping(ent, 0.0, 0.02);
			else if (matIdx == 8) // flesh: heavy dead-thud damping
				ForgePhys_SetDamping(ent, 0.35, 0.35);
			else
				ForgePhys_SetDamping(ent, 0.05, 0.05);
			ForgePhys_Wake(ent);
		}
	}

	if (matIdx >= 0)
	{
		if (g_iPropMat[ent] < 0)
			g_iCustomMatPropCount++;
		g_iPropMat[ent] = matIdx;
		return true;
	}
	return appliedHavok;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	if (g_iCustomMatPropCount <= 0 || client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Continue;

	if (!IsPlayerAlive(client))
	{
		g_iLastGround[client] = -1;
		return Plugin_Continue;
	}

	float curVel[3];
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
	int ground = GetEntPropEnt(client, Prop_Send, "m_hGroundEntity");

	if (ground > MaxClients && ground < 2048 && g_iPropMat[ground] >= 0)
	{
		int matIdx = g_iPropMat[ground];
		float now = GetGameTime();

		// 1. ICE (0): Genuine low-friction skating & drifting on the prop
		if (matIdx == 0 && g_iLastGround[client] == ground && !(buttons & IN_JUMP))
		{
			float fwd[3], right[3];
			GetAngleVectors(angles, fwd, right, NULL_VECTOR);
			fwd[2] = 0.0;
			right[2] = 0.0;
			NormalizeVector(fwd, fwd);
			NormalizeVector(right, right);

			float wishX = 0.0, wishY = 0.0;
			if (vel[0] > 10.0)       { wishX += fwd[0];   wishY += fwd[1]; }
			else if (vel[0] < -10.0) { wishX -= fwd[0];   wishY -= fwd[1]; }
			if (vel[1] > 10.0)       { wishX += right[0]; wishY += right[1]; }
			else if (vel[1] < -10.0) { wishX -= right[0]; wishY -= right[1]; }

			float wLen = SquareRoot(wishX * wishX + wishY * wishY);
			if (wLen > 0.001)
			{
				wishX /= wLen;
				wishY /= wLen;
			}

			// Preserve 98.6% of prior horizontal velocity + gentle skating thrust
			float newVx = g_fPrevVel[client][0] * 0.986 + wishX * 7.5;
			float newVy = g_fPrevVel[client][1] * 0.986 + wishY * 7.5;
			float spd = SquareRoot(newVx * newVx + newVy * newVy);
			if (spd > 480.0)
			{
				float scale = 480.0 / spd;
				newVx *= scale;
				newVy *= scale;
			}

			curVel[0] = newVx;
			curVel[1] = newVy;
			TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, curVel);
		}
		// 2. RUBBER (1) / RUBBER TIRE (2): Trampoline bounce on landing or jumping
		else if (matIdx == 1 || matIdx == 2)
		{
			bool justLanded = (g_iLastGround[client] != ground && g_fPrevVel[client][2] < -130.0);
			bool jumped = ((buttons & IN_JUMP) != 0);
			if (justLanded || jumped)
			{
				float bounceZ;
				if (justLanded)
					bounceZ = -g_fPrevVel[client][2] * (matIdx == 1 ? 0.92 : 0.65);
				else
					bounceZ = (matIdx == 1) ? 470.0 : 340.0;

				if (bounceZ < 240.0) bounceZ = 240.0;
				if (bounceZ > 780.0) bounceZ = 780.0;

				curVel[2] = bounceZ;
				g_fRubberSafeUntil[client] = now + 0.30;
				TeleportEntity(client, NULL_VECTOR, NULL_VECTOR, curVel);
				EmitSoundToAll(g_sPhysMatSounds[matIdx], client, SNDCHAN_BODY, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.75, (matIdx == 1) ? 115 : 95);
				g_fNextStepSound[client] = now + 0.25;
			}
		}

		// 3. Matching surface footstep sounds while moving on the prop
		float horizSpd = SquareRoot(curVel[0] * curVel[0] + curVel[1] * curVel[1]);
		if (horizSpd > 65.0 && now >= g_fNextStepSound[client])
		{
			float vol = (matIdx == 8) ? 0.85 : 0.60;
			int pitch = GetRandomInt(92, 110);
			EmitSoundToAll(g_sPhysMatSounds[matIdx], client, SNDCHAN_BODY, SNDLEVEL_NORMAL, SND_NOFLAGS, vol, pitch);
			g_fNextStepSound[client] = now + ((matIdx == 0) ? 0.42 : 0.30);
		}
	}

	g_fPrevVel[client][0] = curVel[0];
	g_fPrevVel[client][1] = curVel[1];
	g_fPrevVel[client][2] = curVel[2];
	g_iLastGround[client] = ground;
	return Plugin_Continue;
}

public Action Command_PhysMat(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;
	if (!IsSandboxAllowed())
	{
		PrintToChat(client, "%s Physical Material tool is only available in Sandbox and Trade.", FN_TAG);
		return Plugin_Handled;
	}
	if (!IsForgeNativeReady())
	{
		PrintToChat(client, "%s Forge Native extension is not loaded.", FN_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		int ent = TraceAimMaterialProp(client, false);
		if (ent == -1)
			return Plugin_Handled;
		char mat[32];
		GetCmdArg(1, mat, sizeof(mat));
		if (StrEqual(mat, "apply", false))
			strcopy(mat, sizeof(mat), g_sPhysMats[g_iSelectedMat[client]]);

		if (ApplyPropMaterial(ent, mat))
		{
			EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 120);
			PrintToChat(client, "%s Applied physical surface material \x03%s\x01!", FN_TAG, mat);
		}
		else
		{
			PrintToChat(client, "%s Unknown surface material '%s'. Try: ice, rubber, rubbertire, metal, wood, glass, concrete, plastic, flesh.", FN_TAG, mat);
		}
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_PhysMat);
	menu.SetTitle("Physical Surface Material\nSelected: %s", g_sPhysMatLabels[g_iSelectedMat[client]]);
	for (int i = 0; i < sizeof(g_sPhysMats); i++)
		menu.AddItem(g_sPhysMats[i], g_sPhysMatLabels[i]);
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_PhysMat(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char mat[32], disp[48];
	menu.GetItem(item, mat, sizeof(mat), _, disp, sizeof(disp));
	if (item >= 0 && item < sizeof(g_sPhysMats))
		g_iSelectedMat[client] = item;

	int ent = TraceAimMaterialProp(client, true);
	if (ent != -1)
	{
		if (ApplyPropMaterial(ent, mat))
		{
			EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 120);
			PrintToChat(client, "%s Set prop material to \x03%s\x01! (Left-Click to stamp onto more props.)", FN_TAG, disp);
		}
		else
		{
			PrintToChat(client, "%s Engine rejected surface material '%s' on this map.", FN_TAG, mat);
		}
	}
	else
	{
		PrintToChat(client, "%s Selected material \x03%s\x01 — Left-Click any prop with ToolGun #20 to apply!", FN_TAG, disp);
	}
	return 0;
}

public Action Command_Buoyancy(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;
	if (!IsSandboxAllowed())
	{
		PrintToChat(client, "%s Buoyancy tool is only available in Sandbox and Trade.", FN_TAG);
		return Plugin_Handled;
	}
	if (!IsForgeNativeReady())
	{
		PrintToChat(client, "%s Forge Native extension is not loaded.", FN_TAG);
		return Plugin_Handled;
	}

	if (args >= 1)
	{
		int ent = TraceAimPhysicsProp(client);
		if (ent == -1)
			return Plugin_Handled;

		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		float ratio = StrEqual(arg, "apply", false) ? g_fSelectedBuoyancy[client] : StringToFloat(arg);
		if (ratio < 0.0) ratio = 0.0;
		if (ratio > 2.0) ratio = 2.0;
		g_fSelectedBuoyancy[client] = ratio;

		// Zero out Havok's stock fluid ratio while our Archimedes controller manages the prop
		// so stock surface density cannot fight or flatten the chosen waterline height.
		ForgePhys_SetBuoyancyRatio(ent, 0.0);
		RegisterPropBuoyancy(ent, ratio);
		ForgePhys_Wake(ent);
		EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 105);
		PrintToChat(client, "%s Set prop water buoyancy ratio to \x03%.2f\x01!", FN_TAG, ratio);
		return Plugin_Handled;
	}

	Menu menu = new Menu(Handler_BuoyancyMenu);
	menu.SetTitle("Prop Water Buoyancy (Selected: %.2f)\nPick a preset (Left-Click ToolGun to stamp):", g_fSelectedBuoyancy[client]);
	menu.AddItem("0.0", "0.00 (Sink Like a Rock)");
	menu.AddItem("0.5", "0.50 (Half Submerged)");
	menu.AddItem("1.0", "1.00 (Float on Water)");
	menu.AddItem("1.5", "1.50 (Buoyant Boat)");
	menu.AddItem("2.0", "2.00 (Super Buoyant)");
	menu.Display(client, 30);
	return Plugin_Handled;
}

public int Handler_BuoyancyMenu(Menu menu, MenuAction action, int client, int item)
{
	if (action == MenuAction_End) { delete menu; return 0; }
	if (action != MenuAction_Select || !IsClientInGame(client)) return 0;

	char info[16];
	menu.GetItem(item, info, sizeof(info));
	float ratio = StringToFloat(info);
	g_fSelectedBuoyancy[client] = ratio;

	int ent = TraceAimPhysicsPropSilent(client);
	if (ent != -1)
	{
		// Zero out Havok's stock fluid ratio while our Archimedes controller manages the prop
		// so stock surface density cannot fight or flatten the chosen waterline height.
		ForgePhys_SetBuoyancyRatio(ent, 0.0);
		RegisterPropBuoyancy(ent, ratio);
		ForgePhys_Wake(ent);
		EmitSoundToClient(client, SOUND_APPLY, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_NORMAL, SND_NOFLAGS, 0.8, 105);
		PrintToChat(client, "%s Set prop water buoyancy to \x03%.2f\x01! (Left-Click to apply to more props.)", FN_TAG, ratio);
	}
	else
	{
		PrintToChat(client, "%s Selected buoyancy \x03%.2f\x01 — Left-Click any physics prop with ToolGun #21 to apply!", FN_TAG, ratio);
	}
	return 0;
}

public Action Command_ForgePerf(int client, int args)
{
	if (GetFeatureStatus(FeatureType_Native, "ForgeGuard_GetTickStats") != FeatureStatus_Available)
	{
		ReplyToCommand(client, "[Forge Native] Stability Guard telemetry requires forge_native v1.2+.");
		return Plugin_Handled;
	}

	char ver[32];
	strcopy(ver, sizeof(ver), "1.2+");
	if (GetFeatureStatus(FeatureType_Native, "ForgeNative_GetVersion") == FeatureStatus_Available)
		ForgeNative_GetVersion(ver, sizeof(ver));

	int used = 0, maxEdicts = 2048, headroom = 0;
	ForgeGuard_GetEdictStats(used, maxEdicts, headroom);

	float avgMs = 0.0, maxMs = 0.0;
	int spikes = 0, clamps = 0;
	ForgeGuard_GetTickStats(avgMs, maxMs, spikes, clamps);

	int spatialCnt = (GetFeatureStatus(FeatureType_Native, "ForgeSpatial_GetCachedCount") == FeatureStatus_Available)
		? ForgeSpatial_GetCachedCount() : 0;
	int jointCnt = (GetFeatureStatus(FeatureType_Native, "ForgeJoint_GetActiveCount") == FeatureStatus_Available)
		? ForgeJoint_GetActiveCount() : 0;

	int fWritten = 0, ipcIn = 0, ipcOut = 0, qDepth = 0;
	if (GetFeatureStatus(FeatureType_Native, "ForgeAsync_GetStats") == FeatureStatus_Available)
		ForgeAsync_GetStats(fWritten, ipcIn, ipcOut, qDepth);

	ReplyToCommand(client, "[Forge Native v%s] Tick: %.2fms avg / %.2fms peak (spikes>24ms: %d)", ver, avgMs, maxMs, spikes);
	ReplyToCommand(client, "[Forge Native] Edicts: %d / %d (%d free) | Havok Clamps: %d | Active Joints: %d", used, maxEdicts, headroom, clamps, jointCnt);
	ReplyToCommand(client, "[Forge Native] Spatial Index: %d ents | Async Worker: %d atomic writes, IPC %d in / %d out (q=%d)",
		spatialCnt, fWritten, ipcIn, ipcOut, qDepth);
	return Plugin_Handled;
}
