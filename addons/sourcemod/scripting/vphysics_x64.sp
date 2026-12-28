#include <sourcemod>
#include <sdktools>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo =
{
	name = "VPhysics x64 Shim",
	author = "Antigravity",
	description = "Pure SourcePawn 64-bit replacement for VPhysics IPhysicsObject natives (SM 1.13+)",
	version = "1.0.0"
};

int g_iPhysicsObjOffset = -1;

Handle g_hIsStatic;
Handle g_hIsAsleep;
Handle g_hIsHinged;
Handle g_hIsCollisionEnabled;
Handle g_hIsGravityEnabled;
Handle g_hIsDragEnabled;
Handle g_hIsMotionEnabled;

Handle g_hEnableCollisions;
Handle g_hEnableGravity;
Handle g_hEnableDrag;
Handle g_hEnableMotion;
Handle g_hWake;
Handle g_hSleep;

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	RegPluginLibrary("vphysics");

	CreateNative("Phys_IsPhysicsObject", Native_IsPhysicsObject);
	CreateNative("Phys_IsStatic", Native_IsStatic);
	CreateNative("Phys_IsAsleep", Native_IsAsleep);
	CreateNative("Phys_IsHinged", Native_IsHinged);
	CreateNative("Phys_IsCollisionEnabled", Native_IsCollisionEnabled);
	CreateNative("Phys_IsGravityEnabled", Native_IsGravityEnabled);
	CreateNative("Phys_IsDragEnabled", Native_IsDragEnabled);
	CreateNative("Phys_IsMotionEnabled", Native_IsMotionEnabled);

	CreateNative("Phys_EnableCollisions", Native_EnableCollisions);
	CreateNative("Phys_EnableGravity", Native_EnableGravity);
	CreateNative("Phys_EnableDrag", Native_EnableDrag);
	CreateNative("Phys_EnableMotion", Native_EnableMotion);
	CreateNative("Phys_Wake", Native_Wake);
	CreateNative("Phys_Sleep", Native_Sleep);

	return APLRes_Success;
}

public void OnPluginStart()
{
	GameData gd = new GameData("vphysics_x64");
	if (gd == null)
	{
		SetFailState("Could not load gamedata/vphysics_x64.txt");
	}

	g_iPhysicsObjOffset = gd.GetOffset("CBaseEntity::m_pPhysicsObject");

	g_hIsStatic = PrepBoolGetter(gd, "IPhysicsObject::IsStatic");
	g_hIsAsleep = PrepBoolGetter(gd, "IPhysicsObject::IsAsleep");
	g_hIsHinged = PrepBoolGetter(gd, "IPhysicsObject::IsHinged");
	g_hIsCollisionEnabled = PrepBoolGetter(gd, "IPhysicsObject::IsCollisionEnabled");
	g_hIsGravityEnabled = PrepBoolGetter(gd, "IPhysicsObject::IsGravityEnabled");
	g_hIsDragEnabled = PrepBoolGetter(gd, "IPhysicsObject::IsDragEnabled");
	g_hIsMotionEnabled = PrepBoolGetter(gd, "IPhysicsObject::IsMotionEnabled");

	g_hEnableCollisions = PrepBoolSetter(gd, "IPhysicsObject::EnableCollisions");
	g_hEnableGravity = PrepBoolSetter(gd, "IPhysicsObject::EnableGravity");
	g_hEnableDrag = PrepBoolSetter(gd, "IPhysicsObject::EnableDrag");
	g_hEnableMotion = PrepBoolSetter(gd, "IPhysicsObject::EnableMotion");

	g_hWake = PrepVoidCall(gd, "IPhysicsObject::Wake");
	g_hSleep = PrepVoidCall(gd, "IPhysicsObject::Sleep");

	delete gd;
}

Handle PrepBoolGetter(GameData gd, const char[] name)
{
	StartPrepSDKCall(SDKCall_Raw);
	if (!PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, name))
	{
		LogError("Missing offset '%s'", name);
		return null;
	}
	PrepSDKCall_SetReturnInfo(SDKType_Bool, SDKPass_ByValue);
	return EndPrepSDKCall();
}

Handle PrepBoolSetter(GameData gd, const char[] name)
{
	StartPrepSDKCall(SDKCall_Raw);
	if (!PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, name))
	{
		LogError("Missing offset '%s'", name);
		return null;
	}
	PrepSDKCall_AddParameter(SDKType_Bool, SDKPass_Plain);
	return EndPrepSDKCall();
}

Handle PrepVoidCall(GameData gd, const char[] name)
{
	StartPrepSDKCall(SDKCall_Raw);
	if (!PrepSDKCall_SetFromConf(gd, SDKConf_Virtual, name))
	{
		LogError("Missing offset '%s'", name);
		return null;
	}
	return EndPrepSDKCall();
}

Address GetPhysicsObject(int entity)
{
	if (entity <= 0 || !IsValidEntity(entity))
	{
		return Address_Null;
	}

	if (g_iPhysicsObjOffset <= 0)
	{
		g_iPhysicsObjOffset = FindDataMapInfo(entity, "m_pPhysicsObject");
		if (g_iPhysicsObjOffset <= 0)
		{
			return Address_Null;
		}
	}

	Address entAddr = GetEntityAddress(entity);
	if (entAddr == Address_Null)
	{
		return Address_Null;
	}

	return LoadAddressFromAddress(entAddr + view_as<Address>(g_iPhysicsObjOffset));
}

bool CallBoolGetter(Handle call, int entity)
{
	if (call == null)
		return false;

	Address phys = GetPhysicsObject(entity);
	if (phys == Address_Null)
		return false;

	return view_as<bool>(SDKCall(call, phys));
}

void CallBoolSetter(Handle call, int entity, bool enable)
{
	if (call == null)
		return;

	Address phys = GetPhysicsObject(entity);
	if (phys == Address_Null)
		return;

	SDKCall(call, phys, enable);
}

void CallVoid(Handle call, int entity)
{
	if (call == null)
		return;

	Address phys = GetPhysicsObject(entity);
	if (phys == Address_Null)
		return;

	SDKCall(call, phys);
}

public int Native_IsPhysicsObject(Handle plugin, int numParams)
{
	return GetPhysicsObject(GetNativeCell(1)) != Address_Null;
}

public int Native_IsStatic(Handle plugin, int numParams) { return CallBoolGetter(g_hIsStatic, GetNativeCell(1)); }
public int Native_IsAsleep(Handle plugin, int numParams) { return CallBoolGetter(g_hIsAsleep, GetNativeCell(1)); }
public int Native_IsHinged(Handle plugin, int numParams) { return CallBoolGetter(g_hIsHinged, GetNativeCell(1)); }
public int Native_IsCollisionEnabled(Handle plugin, int numParams) { return CallBoolGetter(g_hIsCollisionEnabled, GetNativeCell(1)); }
public int Native_IsGravityEnabled(Handle plugin, int numParams) { return CallBoolGetter(g_hIsGravityEnabled, GetNativeCell(1)); }
public int Native_IsDragEnabled(Handle plugin, int numParams) { return CallBoolGetter(g_hIsDragEnabled, GetNativeCell(1)); }
public int Native_IsMotionEnabled(Handle plugin, int numParams) { return CallBoolGetter(g_hIsMotionEnabled, GetNativeCell(1)); }

public int Native_EnableCollisions(Handle plugin, int numParams)
{
	CallBoolSetter(g_hEnableCollisions, GetNativeCell(1), view_as<bool>(GetNativeCell(2)));
	return 0;
}

public int Native_EnableGravity(Handle plugin, int numParams)
{
	CallBoolSetter(g_hEnableGravity, GetNativeCell(1), view_as<bool>(GetNativeCell(2)));
	return 0;
}

public int Native_EnableDrag(Handle plugin, int numParams)
{
	CallBoolSetter(g_hEnableDrag, GetNativeCell(1), view_as<bool>(GetNativeCell(2)));
	return 0;
}

public int Native_EnableMotion(Handle plugin, int numParams)
{
	CallBoolSetter(g_hEnableMotion, GetNativeCell(1), view_as<bool>(GetNativeCell(2)));
	return 0;
}

public int Native_Wake(Handle plugin, int numParams)
{
	CallVoid(g_hWake, GetNativeCell(1));
	return 0;
}

public int Native_Sleep(Handle plugin, int numParams)
{
	CallVoid(g_hSleep, GetNativeCell(1));
	return 0;
}
