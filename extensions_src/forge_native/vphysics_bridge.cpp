#include "extension.h"
#include <datamap.h>
#include <mathlib/vector.h>

static int g_iPhysObjOffset = -1;

void VPhysicsBridge_ResetCache()
{
	g_iPhysObjOffset = -1;
}

IPhysicsObject *VPhysicsBridge_ResolvePhysObject(cell_t entRef)
{
	CBaseEntity *pEntity = gamehelpers->ReferenceToEntity(entRef);
	if (!pEntity)
		return nullptr;

	if (g_iPhysObjOffset < 0)
	{
		datamap_t *pMap = gamehelpers->GetDataMap(pEntity);
		if (!pMap)
			return nullptr;

		sm_datatable_info_t info;
		if (!gamehelpers->FindDataMapInfo(pMap, "m_pPhysicsObject", &info))
			return nullptr;

		g_iPhysObjOffset = info.actual_offset;
	}

	return *reinterpret_cast<IPhysicsObject **>(reinterpret_cast<uint8_t *>(pEntity) + g_iPhysObjOffset);
}

static inline IPhysicsObject *ResolvePhysObject(cell_t entRef)
{
	return VPhysicsBridge_ResolvePhysObject(entRef);
}

static cell_t Native_PhysIsValid(IPluginContext *pContext, const cell_t *params)
{
	return (ResolvePhysObject(params[1]) != nullptr) ? 1 : 0;
}

static cell_t Native_PhysGetMass(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return sp_ftoc(0.0f);
	return sp_ftoc(pObj->GetMass());
}

static cell_t Native_PhysSetMass(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	float mass = sp_ctof(params[2]);
	if (mass < 1.0f) mass = 1.0f;
	if (mass > 50000.0f) mass = 50000.0f;
	pObj->SetMass(mass);
	return 1;
}

static cell_t Native_PhysSetDamping(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	float lin = sp_ctof(params[2]);
	float rot = sp_ctof(params[3]);
	pObj->SetDamping(&lin, &rot);
	return 1;
}

static cell_t Native_PhysSetBuoyancyRatio(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	float ratio = sp_ctof(params[2]);
	if (ratio < 0.0f) ratio = 0.0f;
	if (ratio > 5.0f) ratio = 5.0f;
	pObj->SetBuoyancyRatio(ratio);
	return 1;
}

static cell_t Native_PhysSetMaterialName(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj || !g_pPhysProps)
		return 0;

	char *matName = nullptr;
	pContext->LocalToString(params[2], &matName);
	if (!matName || matName[0] == '\0')
		return 0;

	int matIdx = g_pPhysProps->GetSurfaceIndex(matName);
	if (matIdx < 0)
		return 0;

	pObj->SetMaterialIndex(matIdx);
	pObj->RecheckContactPoints();
	return 1;
}

static cell_t Native_PhysGetVelocity(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	Vector vel(0.0f, 0.0f, 0.0f);
	AngularImpulse angVel(0.0f, 0.0f, 0.0f);
	pObj->GetVelocity(&vel, &angVel);

	cell_t *outVel = nullptr;
	cell_t *outAng = nullptr;
	pContext->LocalToPhysAddr(params[2], &outVel);
	pContext->LocalToPhysAddr(params[3], &outAng);

	if (outVel)
	{
		outVel[0] = sp_ftoc(vel.x);
		outVel[1] = sp_ftoc(vel.y);
		outVel[2] = sp_ftoc(vel.z);
	}
	if (outAng)
	{
		outAng[0] = sp_ftoc(angVel.x);
		outAng[1] = sp_ftoc(angVel.y);
		outAng[2] = sp_ftoc(angVel.z);
	}
	return 1;
}

static cell_t Native_PhysSetVelocityInstantaneous(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	cell_t *inVel = nullptr;
	cell_t *inAng = nullptr;
	pContext->LocalToPhysAddr(params[2], &inVel);
	pContext->LocalToPhysAddr(params[3], &inAng);

	Vector vel(sp_ctof(inVel[0]), sp_ctof(inVel[1]), sp_ctof(inVel[2]));
	AngularImpulse ang(sp_ctof(inAng[0]), sp_ctof(inAng[1]), sp_ctof(inAng[2]));
	pObj->SetVelocityInstantaneous(&vel, &ang);
	return 1;
}

static cell_t Native_PhysAddVelocity(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	cell_t *inVel = nullptr;
	cell_t *inAng = nullptr;
	pContext->LocalToPhysAddr(params[2], &inVel);
	pContext->LocalToPhysAddr(params[3], &inAng);

	Vector vel(sp_ctof(inVel[0]), sp_ctof(inVel[1]), sp_ctof(inVel[2]));
	AngularImpulse ang(sp_ctof(inAng[0]), sp_ctof(inAng[1]), sp_ctof(inAng[2]));
	pObj->AddVelocity(&vel, &ang);
	return 1;
}

static cell_t Native_PhysApplyForceCenter(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	cell_t *inForce = nullptr;
	pContext->LocalToPhysAddr(params[2], &inForce);
	Vector force(sp_ctof(inForce[0]), sp_ctof(inForce[1]), sp_ctof(inForce[2]));
	pObj->ApplyForceCenter(force);
	return 1;
}

static cell_t Native_PhysApplyForceOffset(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	cell_t *inForce = nullptr;
	cell_t *inPos = nullptr;
	pContext->LocalToPhysAddr(params[2], &inForce);
	pContext->LocalToPhysAddr(params[3], &inPos);

	Vector force(sp_ctof(inForce[0]), sp_ctof(inForce[1]), sp_ctof(inForce[2]));
	Vector worldPos(sp_ctof(inPos[0]), sp_ctof(inPos[1]), sp_ctof(inPos[2]));
	pObj->ApplyForceOffset(force, worldPos);
	return 1;
}

static cell_t Native_PhysApplyTorqueCenter(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;

	cell_t *inTorque = nullptr;
	pContext->LocalToPhysAddr(params[2], &inTorque);
	AngularImpulse torque(sp_ctof(inTorque[0]), sp_ctof(inTorque[1]), sp_ctof(inTorque[2]));
	pObj->ApplyTorqueCenter(torque);
	return 1;
}

static cell_t Native_PhysRecheckCollisionFilter(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	pObj->RecheckCollisionFilter();
	return 1;
}

static cell_t Native_PhysRecheckContactPoints(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	pObj->RecheckContactPoints();
	return 1;
}

static cell_t Native_PhysWake(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	pObj->Wake();
	return 1;
}

static cell_t Native_PhysSleep(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsObject *pObj = ResolvePhysObject(params[1]);
	if (!pObj)
		return 0;
	pObj->Sleep();
	return 1;
}

const sp_nativeinfo_t g_VPhysicsNatives[] =
{
	{ "ForgePhys_IsValid",                Native_PhysIsValid },
	{ "ForgePhys_GetMass",                Native_PhysGetMass },
	{ "ForgePhys_SetMass",                Native_PhysSetMass },
	{ "ForgePhys_SetDamping",             Native_PhysSetDamping },
	{ "ForgePhys_SetBuoyancyRatio",       Native_PhysSetBuoyancyRatio },
	{ "ForgePhys_SetMaterialName",        Native_PhysSetMaterialName },
	{ "ForgePhys_GetVelocity",            Native_PhysGetVelocity },
	{ "ForgePhys_SetVelocityInstantaneous", Native_PhysSetVelocityInstantaneous },
	{ "ForgePhys_AddVelocity",            Native_PhysAddVelocity },
	{ "ForgePhys_ApplyForceCenter",       Native_PhysApplyForceCenter },
	{ "ForgePhys_ApplyForceOffset",       Native_PhysApplyForceOffset },
	{ "ForgePhys_ApplyTorqueCenter",      Native_PhysApplyTorqueCenter },
	{ "ForgePhys_RecheckCollisionFilter", Native_PhysRecheckCollisionFilter },
	{ "ForgePhys_RecheckContactPoints",   Native_PhysRecheckContactPoints },
	{ "ForgePhys_Wake",                   Native_PhysWake },
	{ "ForgePhys_Sleep",                  Native_PhysSleep },
	{ nullptr, nullptr }
};
