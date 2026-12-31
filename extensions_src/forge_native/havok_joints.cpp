#include "extension.h"
#include <vphysics/constraints.h>
#include <mathlib/vector.h>
#include <cmath>
#include <cstring>
#include <cstdint>

static constexpr int MAX_HAVOK_JOINTS = 512;

enum HavokJointKind
{
	JOINT_NONE = 0,
	JOINT_WELD,
	JOINT_HINGE,
	JOINT_BALLSOCKET,
	JOINT_SPRING,
	JOINT_ROTOR
};

struct HavokJointSlot
{
	bool active;
	HavokJointKind kind;
	int id;
	cell_t refA;
	cell_t refB;
	IPhysicsObject *pObjA;
	IPhysicsObject *pObjB;
	IPhysicsConstraint *pConstraint;
	IPhysicsSpring *pSpring;

	// Rotor flight dynamics (only used for JOINT_ROTOR)
	float rotorMaxLift;
	float rotorThrottle;
	float rotorPitch;
	float rotorRoll;
	float rotorYaw;
};

static HavokJointSlot g_Joints[MAX_HAVOK_JOINTS];
static int g_iNextJointId = 1;

static inline IPhysicsEnvironment *GetServerPhysEnv()
{
	if (!g_pPhysics)
		return nullptr;
	return g_pPhysics->GetActiveEnvironmentByIndex(0);
}

// Inline orthonormal 3x4 rigid transform invert + multiply (avoids linking libmathlib.a)
static void ComputeRelativeMatrix3x4(IPhysicsObject *pRef, IPhysicsObject *pAttached, matrix3x4_t &out)
{
	matrix3x4_t mRef, mAtt;
	pRef->GetPositionMatrix(&mRef);
	pAttached->GetPositionMatrix(&mAtt);

	// Inverse of orthonormal rigid matrix mRef: R^T and -R^T * t
	float rT[3][3];
	for (int r = 0; r < 3; r++)
		for (int c = 0; c < 3; c++)
			rT[r][c] = mRef[c][r];

	float invT[3];
	for (int r = 0; r < 3; r++)
		invT[r] = -(rT[r][0] * mRef[0][3] + rT[r][1] * mRef[1][3] + rT[r][2] * mRef[2][3]);

	// out = inv(mRef) * mAtt
	for (int r = 0; r < 3; r++)
	{
		for (int c = 0; c < 3; c++)
		{
			out[r][c] = rT[r][0] * mAtt[0][c] + rT[r][1] * mAtt[1][c] + rT[r][2] * mAtt[2][c];
		}
		out[r][3] = rT[r][0] * mAtt[0][3] + rT[r][1] * mAtt[1][3] + rT[r][2] * mAtt[2][3] + invT[r];
	}
}

static void ClearJointSlot(HavokJointSlot &s, bool destroyNative)
{
	if (destroyNative)
	{
		IPhysicsEnvironment *pEnv = GetServerPhysEnv();
		if (pEnv)
		{
			if (s.pConstraint)
				pEnv->DestroyConstraint(s.pConstraint);
			if (s.pSpring)
				pEnv->DestroySpring(s.pSpring);
		}
	}

	s.active = false;
	s.kind = JOINT_NONE;
	s.id = 0;
	s.refA = -1;
	s.refB = -1;
	s.pObjA = nullptr;
	s.pObjB = nullptr;
	s.pConstraint = nullptr;
	s.pSpring = nullptr;
	s.rotorMaxLift = 0.0f;
	s.rotorThrottle = 0.0f;
	s.rotorPitch = 0.0f;
	s.rotorRoll = 0.0f;
	s.rotorYaw = 0.0f;
}

static int AllocJointSlot()
{
	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		if (!g_Joints[i].active)
			return i;
	}
	return -1;
}

static int FindJointById(int id)
{
	if (id <= 0)
		return -1;
	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		if (g_Joints[i].active && g_Joints[i].id == id)
			return i;
	}
	return -1;
}

void HavokJoints_OnLoad()
{
	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
		ClearJointSlot(g_Joints[i], false);
	g_iNextJointId = 1;
}

void HavokJoints_DestroyAll(bool destroyNative)
{
	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		if (g_Joints[i].active)
			ClearJointSlot(g_Joints[i], destroyNative);
	}
}

void HavokJoints_OnUnload()
{
	HavokJoints_DestroyAll(true);
}

static bool IsSlotStillValid(const HavokJointSlot &s)
{
	IPhysicsObject *curA = VPhysicsBridge_ResolvePhysObject(s.refA);
	IPhysicsObject *curB = VPhysicsBridge_ResolvePhysObject(s.refB);
	return (curA != nullptr && curB != nullptr && curA == s.pObjA && curB == s.pObjB);
}

void HavokJoints_OnGameFrame(bool simulating)
{
	if (!simulating)
		return;

	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		HavokJointSlot &s = g_Joints[i];
		if (!s.active)
			continue;

		// If either entity vanished without CleanupEntity firing first, drop our reference safely
		if (!IsSlotStillValid(s))
		{
			ClearJointSlot(s, false);
			continue;
		}

		if (s.kind != JOINT_ROTOR || !s.pConstraint || !s.pObjA || !s.pObjB)
			continue;

		float throttle = s.rotorThrottle;
		if (throttle < 0.0f) throttle = 0.0f;
		if (throttle > 1.0f) throttle = 1.0f;

		// 1. Spin the physical rotor blade prop smoothly via Havok hinge motor
		float targetDegPerSec = (throttle > 0.02f) ? (180.0f + throttle * 820.0f) : 0.0f;
		float motorTorque = (throttle > 0.02f) ? 120000.0f : 1500.0f;
		s.pConstraint->SetAngularMotor(targetDegPerSec, motorTorque);

		if (throttle <= 0.02f)
			continue;

		s.pObjA->Wake();
		s.pObjB->Wake();

		// 2. Read chassis real-time world orientation matrix (Forward=+X, Left=+Y, Up=+Z)
		matrix3x4_t mat;
		s.pObjA->GetPositionMatrix(&mat);
		Vector fwd(mat[0][0], mat[1][0], mat[2][0]);
		Vector left(mat[0][1], mat[1][1], mat[2][1]);
		Vector up(mat[0][2], mat[1][2], mat[2][2]);

		Vector vel(0.0f, 0.0f, 0.0f);
		AngularImpulse angVel(0.0f, 0.0f, 0.0f);
		s.pObjA->GetVelocity(&vel, &angVel);

		// Combined mass of chassis + rotor so lift feels identical regardless of prop weights
		float totalMass = s.pObjA->GetMass() + s.pObjB->GetMass();
		if (totalMass < 10.0f) totalMass = 10.0f;
		if (totalMass > 4000.0f) totalMass = 4000.0f;

		// TF2 default gravity = 800 in/s^2; hover throttle ~0.55 counters gravity + vertical damping
		float hoverScale = (throttle / 0.55f);
		if (hoverScale > s.rotorMaxLift)
			hoverScale = s.rotorMaxLift;

		// Apply aerodynamic lift along chassis Up axis + gentle forward/side thrust from cyclic tilt
		float liftAcc = 800.0f * hoverScale;
		float liftFx = up.x * liftAcc * totalMass + fwd.x * (s.rotorPitch * 520.0f * totalMass) - left.x * (s.rotorRoll * 460.0f * totalMass);
		float liftFy = up.y * liftAcc * totalMass + fwd.y * (s.rotorPitch * 520.0f * totalMass) - left.y * (s.rotorRoll * 460.0f * totalMass);
		float liftFz = up.z * liftAcc * totalMass - vel.z * (1.8f * totalMass);

		// Gentle horizontal air drag so the helicopter doesn't drift infinitely
		liftFx -= vel.x * (0.65f * totalMass);
		liftFy -= vel.y * (0.65f * totalMass);

		// Convert force to per-tick Havok impulse (dt = 0.015s)
		Vector impulse(liftFx * 0.015f, liftFy * 0.015f, liftFz * 0.015f);
		s.pObjA->ApplyForceCenter(impulse);

		// 3. Auto-leveling self-righting torque + responsive pilot yaw/pitch/roll torque
		// Cross(up, worldUp) produces restoring torque back to upright (0,0,1)
		Vector worldUp(0.0f, 0.0f, 1.0f);
		float tiltX = up.y * worldUp.z - up.z * worldUp.y;
		float tiltY = up.z * worldUp.x - up.x * worldUp.z;

		// Desired slight visual lean when pitching/rolling
		float desiredLeanFwd = s.rotorPitch * 0.28f;
		float desiredLeanSide = s.rotorRoll * 0.28f;

		// Transform world angular velocity into local torques / apply yaw directly around world Z
		float torqueScale = totalMass * 14.0f;
		AngularImpulse torque(
			(tiltX * 5.5f - desiredLeanSide * 2.2f - angVel.x * 0.06f) * torqueScale,
			(tiltY * 5.5f + desiredLeanFwd * 2.2f - angVel.y * 0.06f) * torqueScale,
			(s.rotorYaw * 3.8f - angVel.z * 0.08f) * torqueScale
		);
		s.pObjA->ApplyTorqueCenter(torque);
	}
}

static bool ResolveTwoValidObjects(cell_t entA, cell_t entB, cell_t &outRefA, cell_t &outRefB, IPhysicsObject *&outA, IPhysicsObject *&outB)
{
	if (entA == entB)
		return false;

	CBaseEntity *pEntA = gamehelpers->ReferenceToEntity(entA);
	CBaseEntity *pEntB = gamehelpers->ReferenceToEntity(entB);
	if (!pEntA || !pEntB)
		return false;

	outRefA = gamehelpers->EntityToReference(pEntA);
	outRefB = gamehelpers->EntityToReference(pEntB);
	outA = VPhysicsBridge_ResolvePhysObject(outRefA);
	outB = VPhysicsBridge_ResolvePhysObject(outRefB);
	return (outA != nullptr && outB != nullptr && outA != outB);
}

// native int ForgeJoint_CreateWeld(int entA, int entB, float breakForce = 0.0, float breakTorque = 0.0);
static cell_t Native_JointCreateWeld(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsEnvironment *pEnv = GetServerPhysEnv();
	if (!pEnv)
		return 0;

	cell_t refA = 0, refB = 0;
	IPhysicsObject *pA = nullptr, *pB = nullptr;
	if (!ResolveTwoValidObjects(params[1], params[2], refA, refB, pA, pB))
		return 0;

	int slot = AllocJointSlot();
	if (slot < 0)
		return 0;

	constraint_fixedparams_t fixed;
	std::memset(&fixed, 0, sizeof(fixed));
	fixed.constraint.Defaults();
	ComputeRelativeMatrix3x4(pA, pB, fixed.attachedRefXform);

	float breakForce = sp_ctof(params[3]);
	float breakTorque = sp_ctof(params[4]);
	if (breakForce > 0.0f) fixed.constraint.forceLimit = breakForce;
	if (breakTorque > 0.0f) fixed.constraint.torqueLimit = breakTorque;

	IPhysicsConstraint *pCon = pEnv->CreateFixedConstraint(pA, pB, nullptr, fixed);
	if (!pCon)
		return 0;

	HavokJointSlot &s = g_Joints[slot];
	s.active = true;
	s.kind = JOINT_WELD;
	s.id = g_iNextJointId++;
	s.refA = refA;
	s.refB = refB;
	s.pObjA = pA;
	s.pObjB = pB;
	s.pConstraint = pCon;
	return s.id;
}

// native int ForgeJoint_CreateHinge(int entA, int entB, const float worldPos[3], const float worldAxis[3], float breakForce = 0.0);
static cell_t Native_JointCreateHinge(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsEnvironment *pEnv = GetServerPhysEnv();
	if (!pEnv)
		return 0;

	cell_t refA = 0, refB = 0;
	IPhysicsObject *pA = nullptr, *pB = nullptr;
	if (!ResolveTwoValidObjects(params[1], params[2], refA, refB, pA, pB))
		return 0;

	cell_t *inPos = nullptr, *inAxis = nullptr;
	pContext->LocalToPhysAddr(params[3], &inPos);
	pContext->LocalToPhysAddr(params[4], &inAxis);
	if (!inPos || !inAxis)
		return 0;

	int slot = AllocJointSlot();
	if (slot < 0)
		return 0;

	Vector wPos(sp_ctof(inPos[0]), sp_ctof(inPos[1]), sp_ctof(inPos[2]));
	Vector wAxis(sp_ctof(inAxis[0]), sp_ctof(inAxis[1]), sp_ctof(inAxis[2]));
	float len = std::sqrt(wAxis.x * wAxis.x + wAxis.y * wAxis.y + wAxis.z * wAxis.z);
	if (len < 0.0001f)
		wAxis.Init(0.0f, 0.0f, 1.0f);
	else
	{
		wAxis.x /= len;
		wAxis.y /= len;
		wAxis.z /= len;
	}

	constraint_hingeparams_t hinge;
	std::memset(&hinge, 0, sizeof(hinge));
	hinge.Defaults();
	hinge.worldPosition = wPos;
	hinge.worldAxisDirection = wAxis;
	float breakForce = sp_ctof(params[5]);
	if (breakForce > 0.0f)
		hinge.constraint.forceLimit = breakForce;

	IPhysicsConstraint *pCon = pEnv->CreateHingeConstraint(pA, pB, nullptr, hinge);
	if (!pCon)
		return 0;

	HavokJointSlot &s = g_Joints[slot];
	s.active = true;
	s.kind = JOINT_HINGE;
	s.id = g_iNextJointId++;
	s.refA = refA;
	s.refB = refB;
	s.pObjA = pA;
	s.pObjB = pB;
	s.pConstraint = pCon;
	return s.id;
}

// native int ForgeJoint_CreateBallSocket(int entA, int entB, const float worldPos[3], float breakForce = 0.0);
static cell_t Native_JointCreateBallSocket(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsEnvironment *pEnv = GetServerPhysEnv();
	if (!pEnv)
		return 0;

	cell_t refA = 0, refB = 0;
	IPhysicsObject *pA = nullptr, *pB = nullptr;
	if (!ResolveTwoValidObjects(params[1], params[2], refA, refB, pA, pB))
		return 0;

	cell_t *inPos = nullptr;
	pContext->LocalToPhysAddr(params[3], &inPos);
	if (!inPos)
		return 0;

	int slot = AllocJointSlot();
	if (slot < 0)
		return 0;

	Vector wPos(sp_ctof(inPos[0]), sp_ctof(inPos[1]), sp_ctof(inPos[2]));
	constraint_ballsocketparams_t bs;
	std::memset(&bs, 0, sizeof(bs));
	bs.Defaults();
	bs.InitWithCurrentObjectState(pA, pB, wPos);
	float breakForce = sp_ctof(params[4]);
	if (breakForce > 0.0f)
		bs.constraint.forceLimit = breakForce;

	IPhysicsConstraint *pCon = pEnv->CreateBallsocketConstraint(pA, pB, nullptr, bs);
	if (!pCon)
		return 0;

	HavokJointSlot &s = g_Joints[slot];
	s.active = true;
	s.kind = JOINT_BALLSOCKET;
	s.id = g_iNextJointId++;
	s.refA = refA;
	s.refB = refB;
	s.pObjA = pA;
	s.pObjB = pB;
	s.pConstraint = pCon;
	return s.id;
}

// native int ForgeJoint_CreateSpring(int entA, int entB, const float posA[3], const float posB[3], float stiffness, float damping, float restLen = 0.0);
static cell_t Native_JointCreateSpring(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsEnvironment *pEnv = GetServerPhysEnv();
	if (!pEnv)
		return 0;

	cell_t refA = 0, refB = 0;
	IPhysicsObject *pA = nullptr, *pB = nullptr;
	if (!ResolveTwoValidObjects(params[1], params[2], refA, refB, pA, pB))
		return 0;

	cell_t *inPosA = nullptr, *inPosB = nullptr;
	pContext->LocalToPhysAddr(params[3], &inPosA);
	pContext->LocalToPhysAddr(params[4], &inPosB);
	if (!inPosA || !inPosB)
		return 0;

	int slot = AllocJointSlot();
	if (slot < 0)
		return 0;

	Vector wA(sp_ctof(inPosA[0]), sp_ctof(inPosA[1]), sp_ctof(inPosA[2]));
	Vector wB(sp_ctof(inPosB[0]), sp_ctof(inPosB[1]), sp_ctof(inPosB[2]));
	float stiffness = sp_ctof(params[5]);
	float damping = sp_ctof(params[6]);
	float restLen = sp_ctof(params[7]);

	if (restLen <= 0.1f)
	{
		float dx = wB.x - wA.x, dy = wB.y - wA.y, dz = wB.z - wA.z;
		restLen = std::sqrt(dx * dx + dy * dy + dz * dz);
		if (restLen < 2.0f) restLen = 2.0f;
	}
	if (stiffness < 1.0f) stiffness = 1.0f;
	if (stiffness > 5000.0f) stiffness = 5000.0f;
	if (damping < 0.0f) damping = 0.0f;
	if (damping > 200.0f) damping = 200.0f;

	springparams_t sp;
	std::memset(&sp, 0, sizeof(sp));
	sp.constant = stiffness;
	sp.naturalLength = restLen;
	sp.damping = damping;
	sp.relativeDamping = 0.35f;
	sp.startPosition = wA;
	sp.endPosition = wB;
	sp.useLocalPositions = false;
	sp.onlyStretch = false;

	IPhysicsSpring *pSpring = pEnv->CreateSpring(pA, pB, &sp);
	if (!pSpring)
		return 0;

	HavokJointSlot &s = g_Joints[slot];
	s.active = true;
	s.kind = JOINT_SPRING;
	s.id = g_iNextJointId++;
	s.refA = refA;
	s.refB = refB;
	s.pObjA = pA;
	s.pObjB = pB;
	s.pSpring = pSpring;
	return s.id;
}

// native bool ForgeJoint_SetMotor(int jointId, float angularSpeed, float maxTorque);
static cell_t Native_JointSetMotor(IPluginContext *pContext, const cell_t *params)
{
	int idx = FindJointById(params[1]);
	if (idx < 0 || !g_Joints[idx].pConstraint || !IsSlotStillValid(g_Joints[idx]))
		return 0;

	float speed = sp_ctof(params[2]);
	float torque = sp_ctof(params[3]);
	if (speed > 2000.0f) speed = 2000.0f;
	if (speed < -2000.0f) speed = -2000.0f;
	if (torque < 0.0f) torque = 0.0f;
	if (torque > 500000.0f) torque = 500000.0f;

	g_Joints[idx].pObjA->Wake();
	g_Joints[idx].pObjB->Wake();
	g_Joints[idx].pConstraint->SetAngularMotor(speed, torque);
	return 1;
}

// native int ForgeJoint_CreateRotor(int chassisEnt, int rotorEnt, float maxLift = 1.45);
static cell_t Native_JointCreateRotor(IPluginContext *pContext, const cell_t *params)
{
	IPhysicsEnvironment *pEnv = GetServerPhysEnv();
	if (!pEnv)
		return 0;

	cell_t refA = 0, refB = 0;
	IPhysicsObject *pChassis = nullptr, *pRotor = nullptr;
	if (!ResolveTwoValidObjects(params[1], params[2], refA, refB, pChassis, pRotor))
		return 0;

	int slot = AllocJointSlot();
	if (slot < 0)
		return 0;

	// Hinge at rotor's current world origin, spinning around chassis Up axis
	Vector rotorPos(0.0f, 0.0f, 0.0f);
	QAngle rotorAng(0.0f, 0.0f, 0.0f);
	pRotor->GetPosition(&rotorPos, &rotorAng);

	matrix3x4_t chassisMat;
	pChassis->GetPositionMatrix(&chassisMat);
	Vector upAxis(chassisMat[0][2], chassisMat[1][2], chassisMat[2][2]);

	constraint_hingeparams_t hinge;
	std::memset(&hinge, 0, sizeof(hinge));
	hinge.Defaults();
	hinge.worldPosition = rotorPos;
	hinge.worldAxisDirection = upAxis;

	IPhysicsConstraint *pCon = pEnv->CreateHingeConstraint(pChassis, pRotor, nullptr, hinge);
	if (!pCon)
		return 0;

	float maxLift = sp_ctof(params[3]);
	if (maxLift < 0.5f) maxLift = 0.5f;
	if (maxLift > 2.5f) maxLift = 2.5f;

	HavokJointSlot &s = g_Joints[slot];
	s.active = true;
	s.kind = JOINT_ROTOR;
	s.id = g_iNextJointId++;
	s.refA = refA;
	s.refB = refB;
	s.pObjA = pChassis;
	s.pObjB = pRotor;
	s.pConstraint = pCon;
	s.rotorMaxLift = maxLift;
	return s.id;
}

// native bool ForgeJoint_SetRotorControl(int jointId, float throttle, float pitch, float roll, float yaw);
static cell_t Native_JointSetRotorControl(IPluginContext *pContext, const cell_t *params)
{
	int idx = FindJointById(params[1]);
	if (idx < 0 || g_Joints[idx].kind != JOINT_ROTOR)
		return 0;

	HavokJointSlot &s = g_Joints[idx];
	s.rotorThrottle = sp_ctof(params[2]);
	s.rotorPitch    = sp_ctof(params[3]);
	s.rotorRoll     = sp_ctof(params[4]);
	s.rotorYaw      = sp_ctof(params[5]);
	return 1;
}

// native bool ForgeJoint_Destroy(int jointId);
static cell_t Native_JointDestroy(IPluginContext *pContext, const cell_t *params)
{
	int idx = FindJointById(params[1]);
	if (idx < 0)
		return 0;

	bool safeToDestroyNative = IsSlotStillValid(g_Joints[idx]);
	ClearJointSlot(g_Joints[idx], safeToDestroyNative);
	return 1;
}

// native int ForgeJoint_CleanupEntity(int entity);
static cell_t Native_JointCleanupEntity(IPluginContext *pContext, const cell_t *params)
{
	CBaseEntity *pEnt = gamehelpers->ReferenceToEntity(params[1]);
	cell_t targetRef = pEnt ? gamehelpers->EntityToReference(pEnt) : params[1];
	int removed = 0;

	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		if (!g_Joints[i].active)
			continue;
		if (g_Joints[i].refA == targetRef || g_Joints[i].refB == targetRef)
		{
			bool safe = IsSlotStillValid(g_Joints[i]);
			ClearJointSlot(g_Joints[i], safe);
			removed++;
		}
	}
	return removed;
}

// native void ForgeJoint_DestroyAll();
static cell_t Native_JointDestroyAll(IPluginContext *pContext, const cell_t *params)
{
	HavokJoints_DestroyAll(true);
	return 1;
}

// native int ForgeJoint_GetActiveCount();
static cell_t Native_JointGetActiveCount(IPluginContext *pContext, const cell_t *params)
{
	int c = 0;
	for (int i = 0; i < MAX_HAVOK_JOINTS; i++)
	{
		if (g_Joints[i].active)
			c++;
	}
	return c;
}

const sp_nativeinfo_t g_HavokJointsNatives[] =
{
	{ "ForgeJoint_CreateWeld",       Native_JointCreateWeld },
	{ "ForgeJoint_CreateHinge",      Native_JointCreateHinge },
	{ "ForgeJoint_CreateBallSocket", Native_JointCreateBallSocket },
	{ "ForgeJoint_CreateSpring",     Native_JointCreateSpring },
	{ "ForgeJoint_SetMotor",         Native_JointSetMotor },
	{ "ForgeJoint_CreateRotor",      Native_JointCreateRotor },
	{ "ForgeJoint_SetRotorControl",  Native_JointSetRotorControl },
	{ "ForgeJoint_Destroy",          Native_JointDestroy },
	{ "ForgeJoint_CleanupEntity",    Native_JointCleanupEntity },
	{ "ForgeJoint_DestroyAll",       Native_JointDestroyAll },
	{ "ForgeJoint_GetActiveCount",   Native_JointGetActiveCount },
	{ nullptr, nullptr }
};
