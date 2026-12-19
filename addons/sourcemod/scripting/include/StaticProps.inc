#if defined _StaticProps_included
	#endinput
#endif
#define _StaticProps_included

// ============================================================================
// Enums
// ============================================================================

/**
 * Solid types.
 */
enum SolidType_t
{
	SOLID_NONE = 0,     /**< No collision */
	SOLID_BSP,          /**< A BSP tree */
	SOLID_BBOX,         /**< An axis-aligned box */
	SOLID_OBB,          /**< An oriented box */
	SOLID_OBB_YAW,      /**< An oriented box that can only yaw */
	SOLID_CUSTOM,       /**< Collision is tested by custom code */
	SOLID_VPHYSICS,     /**< The model's physics collision */
	SOLID_LAST,
};

/**
 * Solid flags.
 */
enum SolidFlags_t
{
	FSOLID_CUSTOMRAYTEST        = 0x0001, /**< Ray tests ignore the solid type and use custom code */
	FSOLID_CUSTOMBOXTEST        = 0x0002, /**< Swept box tests ignore the solid type and use custom code */
	FSOLID_NOT_SOLID            = 0x0004, /**< Not solid */
	FSOLID_TRIGGER              = 0x0008, /**< Fires touch functions, even when not solid */
	FSOLID_NOT_STANDABLE        = 0x0010, /**< Can't be stood on */
	FSOLID_VOLUME_CONTENTS      = 0x0020, /**< Has volumetric contents */
	FSOLID_FORCE_WORLD_ALIGNED  = 0x0040, /**< Collision is world-aligned, even for SOLID_BSP or SOLID_VPHYSICS */
	FSOLID_USE_TRIGGER_BOUNDS   = 0x0080, /**< Uses trigger bounds separate from the collision bounds */
	FSOLID_ROOT_PARENT_ALIGNED  = 0x0100, /**< Collision is in the root parent's local space */
	FSOLID_TRIGGER_TOUCH_DEBRIS = 0x0200, /**< Touches debris as a trigger */

	FSOLID_MAX_BITS = 10
};

/**
 * Collision groups.
 * Games can add their own after LAST_SHARED_COLLISION_GROUP.
 */
enum Collision_Group_t
{
	COLLISION_GROUP_NONE = 0,
	COLLISION_GROUP_DEBRIS,             /**< Collides with nothing but the world and static stuff */
	COLLISION_GROUP_DEBRIS_TRIGGER,     /**< As debris, but hits triggers */
	COLLISION_GROUP_INTERACTIVE_DEBRIS, /**< Collides with everything except other interactive debris or debris */
	COLLISION_GROUP_INTERACTIVE,        /**< Collides with everything except interactive debris or debris */
	COLLISION_GROUP_PLAYER,
	COLLISION_GROUP_BREAKABLE_GLASS,
	COLLISION_GROUP_VEHICLE,
	COLLISION_GROUP_PLAYER_MOVEMENT,
	COLLISION_GROUP_NPC,                /**< Generic NPC group */
	COLLISION_GROUP_IN_VEHICLE,         /**< For any entity inside a vehicle */
	COLLISION_GROUP_WEAPON,             /**< For any weapons that need collision detection */
	COLLISION_GROUP_VEHICLE_CLIP,       /**< Vehicle clip brushes that restrict vehicle movement */
	COLLISION_GROUP_PROJECTILE,
	COLLISION_GROUP_DOOR_BLOCKER,       /**< Blocks entities not permitted to get near moving doors */
	COLLISION_GROUP_PASSABLE_DOOR,      /**< Doors that players shouldn't collide with */
	COLLISION_GROUP_DISSOLVING,         /**< Things that are dissolving */
	COLLISION_GROUP_PUSHAWAY,           /**< Non-solid on client and server, pushed away in player code */
	COLLISION_GROUP_NPC_ACTOR,          /**< NPCs in scripts that ignore the player */
	COLLISION_GROUP_NPC_SCRIPTED,       /**< NPCs in scripts that shouldn't collide with each other */

	LAST_SHARED_COLLISION_GROUP
};

// ============================================================================
// Static props
// ============================================================================

/**
 * Returns the number of static props in the current map.
 * Static prop indices go from 0 to StaticProp_GetCount() - 1 and stay the same until the map changes.
 *
 * @return          Number of static props, or 0 if no map is loaded.
 */
native int StaticProp_GetCount();

/**
 * Finds the static props whose collision bounds overlap a box.
 *
 * @param props     Array to store the static prop indices in.
 * @param maxProps  Maximum number of indices to store.
 * @param mins      Minimum corner of the box, in world space.
 * @param maxs      Maximum corner of the box, in world space.
 * @return          Number of indices stored.
 */
native int StaticProp_FindInBox(int[] props, int maxProps, const float mins[3], const float maxs[3]);

/**
 * Gets a static prop's collision bounds, relative to its origin and before its angles are applied.
 *
 * @param index     Static prop index.
 * @param mins      Buffer to store the minimum corner.
 * @param maxs      Buffer to store the maximum corner.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetOBBBounds(int index, float mins[3], float maxs[3]);

/**
 * Gets the world-space box surrounding a static prop.
 *
 * @param index     Static prop index.
 * @param mins      Buffer to store the minimum corner.
 * @param maxs      Buffer to store the maximum corner.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetWorldSpaceBounds(int index, float mins[3], float maxs[3]);

/**
 * Gets a static prop's origin.
 *
 * @param index     Static prop index.
 * @param origin    Buffer to store the origin.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetOrigin(int index, float origin[3]);

/**
 * Gets a static prop's angles.
 *
 * @param index     Static prop index.
 * @param angles    Buffer to store the angles.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetAngles(int index, float angles[3]);

/**
 * Gets a static prop's solid type.
 *
 * @param index     Static prop index.
 * @param type      Variable to store the solid type.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetSolidType(int index, SolidType_t &type);

/**
 * Gets a static prop's solid flags.
 *
 * @param index     Static prop index.
 * @param flags     Variable to store the solid flags.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetSolidFlags(int index, SolidFlags_t &flags);

/**
 * Gets a static prop's collision group.
 *
 * @param index     Static prop index.
 * @param group     Variable to store the collision group.
 * @return          True on success, false for an invalid index.
 */
native bool StaticProp_GetCollisionGroup(int index, Collision_Group_t &group);

/**
 * Gets a static prop's model path.
 *
 * @param index     Static prop index.
 * @param buffer    Buffer to store the model path.
 * @param maxlen    Maximum length of the buffer.
 * @return          True on success, false otherwise.
 */
native bool StaticProp_GetModelName(int index, char[] buffer, int maxlen);

// ============================================================================
// Legacy
// ============================================================================

#pragma deprecated Use StaticProp_GetCount() instead
native int GetTotalNumberOfStaticProps();

#pragma deprecated Use StaticProp_FindInBox() instead
native int GetIndexesOfStaticPropsOverlappingAABB(int[] array, int array_max, const float absmins[3], const float absmaxs[3]);

// ============================================================================
// Extension
// ============================================================================

public Extension __ext_StaticProps =
{
	name = "StaticProps",
	file = "StaticProps.ext",
#if defined AUTOLOAD_EXTENSIONS
	autoload = 1,
#else
	autoload = 0,
#endif
#if defined REQUIRE_EXTENSIONS
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_EXTENSIONS
public void __ext_StaticProps_SetNTVOptional()
{
	MarkNativeAsOptional("StaticProp_GetCount");
	MarkNativeAsOptional("StaticProp_FindInBox");
	MarkNativeAsOptional("StaticProp_GetOBBBounds");
	MarkNativeAsOptional("StaticProp_GetWorldSpaceBounds");
	MarkNativeAsOptional("StaticProp_GetOrigin");
	MarkNativeAsOptional("StaticProp_GetAngles");
	MarkNativeAsOptional("StaticProp_GetSolidType");
	MarkNativeAsOptional("StaticProp_GetSolidFlags");
	MarkNativeAsOptional("StaticProp_GetCollisionGroup");
	MarkNativeAsOptional("StaticProp_GetModelName");

	// Deprecated
	MarkNativeAsOptional("GetTotalNumberOfStaticProps");
	MarkNativeAsOptional("GetIndexesOfStaticPropsOverlappingAABB");
}
#endif
