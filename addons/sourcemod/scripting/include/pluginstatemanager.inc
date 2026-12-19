#if defined _psm_included
	#endinput
#endif
#define _psm_included

#pragma semicolon 1
#pragma newdecls required

#include <dhooks>
#include <sdkhooks>
#tryinclude <sourcescramble>

#define PSM_VERSION	1.9.0

#define PSM_ENABLE_CLEANUP

typedef PluginStateChangedCallback = function void(bool enabled);
typedef ShouldEnableCallback = function bool();

enum struct EventData
{
	char name[32];
	EventHook callback;
	EventHookMode mode;
	bool active;

	void Toggle(bool enable)
	{
		if (enable == this.active)
			return;

		if (enable)
		{
			if (!HookEventEx(this.name, this.callback, this.mode))
			{
				LogError("Failed to hook event '%s'", this.name);
				return;
			}
		}
		else
		{
			UnhookEvent(this.name, this.callback, this.mode);
		}

		this.active = enable;
	}
}

enum struct DynamicDetourData
{
	char name[64];
	DynamicDetour detour;
	DHookCallback callbackPre;
	DHookCallback callbackPost;
	ShouldEnableCallback condition;
	ConVar dependency;
	bool active;

	void Toggle(bool enable)
	{
		if (this.callbackPre != INVALID_FUNCTION)
		{
			if (enable)
				this.detour.Enable(Hook_Pre, this.callbackPre);
			else
				this.detour.Disable(Hook_Pre, this.callbackPre);
		}
		
		if (this.callbackPost != INVALID_FUNCTION)
		{
			if (enable)
				this.detour.Enable(Hook_Post, this.callbackPost);
			else
				this.detour.Disable(Hook_Post, this.callbackPost);
		}
	}
}

enum struct DynamicHookData
{
	char name[64];
	DynamicHook hook;
}

enum struct DHookIdData
{
	int hookid;
	DynamicHook hook;
}

enum struct SDKHookData
{
	int ref;
	SDKHookType type;
	SDKHookCB callback;
}

enum struct EnforcedConVarData
{
	char name[64];
	char value[64];
	char initialValue[64];
	ShouldEnableCallback condition;
	ConVar dependency;
	bool active;
}

enum struct SyncedConVarData
{
	char name[64];
	char initialValue[64];
	ConVar sourceConVar;
	ShouldEnableCallback condition;
	ConVar dependency;
	bool active;
}

enum struct ConVarChangeHookData
{
	ConVar convar;
	ConVarChanged callback;
	
	void Toggle(bool enable)
	{
		if (enable)
			this.convar.AddChangeHook(this.callback);
		else
			this.convar.RemoveChangeHook(this.callback);
	}
}

enum struct EntityOutputHookData
{
	char classname[64];
	char output[64];
	EntityOutput callback;
	
	void Toggle(bool enable)
	{
		if (enable)
			HookEntityOutput(this.classname, this.output, this.callback);
		else
			UnhookEntityOutput(this.classname, this.output, this.callback);
	}
}

enum struct SingleEntityOutputHookData
{
	int ref;
	char output[64];
	EntityOutput callback;
}

enum struct TimerData
{
	Handle timer;
	Timer callback;
	bool repeat;
}

enum struct UserMessageHookData
{
	UserMsg msg_id;
	MsgHook hook;
	bool intercept;
	MsgPostHook post;
	
	void Toggle(bool enable)
	{
		if (enable)
			HookUserMessage(this.msg_id, this.hook, this.intercept, this.post);
		else
			UnhookUserMessage(this.msg_id, this.hook, this.intercept);
	}
}

enum struct CommandListenerData
{
	char command[64];
	CommandListener callback;
	
	void Toggle(bool enable)
	{
		if (enable)
			AddCommandListener(this.callback, this.command);
		else
			RemoveCommandListener(this.callback, this.command);
	}
}

enum struct MultiTargetFilterData
{
	char pattern[64];
	MultiTargetFilter filter;
	char phrase[64];
	bool phraseIsML;
	
	void Toggle(bool enable)
	{
		if (enable)
			AddMultiTargetFilter(this.pattern, this.filter, this.phrase, this.phraseIsML);
		else
			RemoveMultiTargetFilter(this.pattern, this.filter);
	}
}

enum struct TempEntHookData
{
	char name[64];
	TEHook hook;
	
	void Toggle(bool enable)
	{
		if (enable)
			AddTempEntHook(this.name, this.hook);
		else
			RemoveTempEntHook(this.name, this.hook);
	}
}

enum struct NormalSHookData
{
	NormalSHook hook;
	
	void Toggle(bool enable)
	{
		if (enable)
			AddNormalSoundHook(this.hook);
		else
			RemoveNormalSoundHook(this.hook);
	}
}

#if defined __sourcescramble_ext_included
enum struct MemoryPatchData
{
	char name[64];
	MemoryPatch patch;
	
	void Toggle(bool enable)
	{
		if (enable)
			this.patch.Enable();
		else
			this.patch.Disable();
	}
}
#endif

static bool s_isInitialized;
static bool s_isEnabled;
static bool s_pendingDetourRefresh;
static bool s_isCallingPreStateHooks;
static ConVar s_applyingConVar;
static char s_conVarName[64];
static ConVar s_stateConVar;
static GameData s_gamedata;
static PrivateForward s_stateChangedFwd;
static PrivateForward s_stateChangedPreFwd;
static ArrayList s_shouldEnableCallbacks; // ArrayList<Function>

static ArrayList s_events; // ArrayList<EventData>
static ArrayList s_dynamicDetours; // ArrayList <DynamicDetourData>
static ArrayList s_dynamicHooks; // ArrayList<DynamicHookData>
static ArrayList s_dynamicHookIds; // ArrayList<DHookIdData>
static ArrayList s_sdkHooks; // ArrayList<SDKHookData>
static ArrayList s_enforcedConVars; // ArrayList<EnforcedConVarData>
static ArrayList s_syncedConVars;   // ArrayList<SyncedConVarData>
static ArrayList s_conVarChangeHooks; // ArrayList<ConVarChangeHookData>
static ArrayList s_entityOutputHooks; // ArrayList<EntityOutputHookData>
static ArrayList s_singleEntityOutputHooks; // ArrayList<SingleEntityOutputHookData>
static ArrayList s_timers; // ArrayList<TimerData>
static ArrayList s_userMessageHooks; // ArrayList<UserMessageHookData>
static ArrayList s_commandListeners; // ArrayList<CommandListenerData>
static ArrayList s_multiTargetFilters; // ArrayList<MultiTargetFilterData>
static ArrayList s_tempEntHooks; // ArrayList<TempEntHookData>
static ArrayList s_normalSHooks; // ArrayList<NormalSHookData>
#if defined __sourcescramble_ext_included
static ArrayList s_memoryPatches; // ArrayList<MemoryPatchData>
#endif

//=============================================================================
// Core Features
//=============================================================================

/**
 * Initializes the plugin state manager.
 *
 * This function should be called in the 'OnPluginStart' forward.
 *
 * @param conVarName		The name of the convar used to determine whether the plugin should be enabled.
 * 							If the calling plugin does not create this convar, one will be automatically created.
 * @param gamedata			Optional gamedata handle.
 * @error					Failed to register the state convar.
 */
stock void PSM_Init(const char[] conVarName, GameData gamedata = null)
{
	if (s_isInitialized)
		return;
	
	strcopy(s_conVarName, sizeof(s_conVarName), conVarName);
	
	if (gamedata)
		s_gamedata = view_as<GameData>(CloneHandle(gamedata));
	
	s_stateChangedFwd = new PrivateForward(ET_Ignore, Param_Cell);
	s_stateChangedPreFwd = new PrivateForward(ET_Ignore, Param_Cell);
	s_shouldEnableCallbacks = new ArrayList();
	
	s_events = new ArrayList(sizeof(EventData));
	s_dynamicDetours = new ArrayList(sizeof(DynamicDetourData));
	s_dynamicHooks = new ArrayList(sizeof(DynamicHookData));
	s_dynamicHookIds = new ArrayList(sizeof(DHookIdData));
	s_sdkHooks = new ArrayList(sizeof(SDKHookData));
	s_enforcedConVars = new ArrayList(sizeof(EnforcedConVarData));
	s_syncedConVars = new ArrayList(sizeof(SyncedConVarData));
	s_conVarChangeHooks = new ArrayList(sizeof(ConVarChangeHookData));
	s_entityOutputHooks = new ArrayList(sizeof(EntityOutputHookData));
	s_singleEntityOutputHooks = new ArrayList(sizeof(SingleEntityOutputHookData));
	s_timers = new ArrayList(sizeof(TimerData));
	s_userMessageHooks = new ArrayList(sizeof(UserMessageHookData));
	s_commandListeners = new ArrayList(sizeof(CommandListenerData));
	s_multiTargetFilters = new ArrayList(sizeof(MultiTargetFilterData));
	s_tempEntHooks = new ArrayList(sizeof(TempEntHookData));
	s_normalSHooks = new ArrayList(sizeof(NormalSHookData));
#if defined __sourcescramble_ext_included
	s_memoryPatches = new ArrayList(sizeof(MemoryPatchData));
#endif

#if defined PSM_ENABLE_CLEANUP
	CreateTimer(30.0, Timer_PSMCleanup, _, TIMER_REPEAT);
#endif

	InitializeStateConVar();
	
	s_isInitialized = true;
}

/**
 * Convenience function that toggles the enabled state of the plugin if it isn't in that state already.
 *
 * This function should be called in the 'OnConfigsExecuted' forward.
 *
 * @error Plugin state manager not initialized.
 */
stock void PSM_TogglePluginState()
{
	ThrowIfNotInitialized();

	bool shouldEnable = s_stateConVar.BoolValue && PSM_ShouldEnable();

	if (PSM_IsEnabled() != shouldEnable)
	{
		PSM_SetPluginState(shouldEnable);
	}
}

/**
 * Sets the enabled state of the plugin.
 *
 * Most plugins want to use 'PSM_TogglePluginState' to respect the convar.
 *
 * @param enable		If true, the plugin will be enabled. If false, the plugin will be disabled.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_SetPluginState(bool enable)
{
	ThrowIfNotInitialized();
	
	// Changing the state from a pre callback would recurse
	if (PSM_IsEnabled() == enable || s_isCallingPreStateHooks)
		return;

	if (s_stateChangedPreFwd.FunctionCount > 0)
	{
		s_isCallingPreStateHooks = true;
		Call_StartForward(s_stateChangedPreFwd);
		Call_PushCell(enable);
		Call_Finish();
		s_isCallingPreStateHooks = false;
	}

	s_isEnabled = enable;
	
	// Events
	for (int i = 0; i < s_events.Length; i++)
	{
		EventData data;
		if (s_events.GetArray(i, data))
		{
			data.Toggle(enable);
			s_events.SetArray(i, data);
		}
	}
	
	// Detours
	for (int i = 0; i < s_dynamicDetours.Length; i++)
	{
		ToggleDynamicDetour(i, enable);
	}
	
	if (!enable)
	{
		// Dynamic hooks
		for (int i = s_dynamicHookIds.Length - 1; i >= 0; i--)
		{
			int hookid = s_dynamicHookIds.Get(i, DHookIdData::hookid);
			DynamicHook.RemoveHook(hookid);
		}
		
		// SDKHooks
		for (int i = s_sdkHooks.Length - 1; i >= 0; i--)
		{
			SDKHookData data;
			if (s_sdkHooks.GetArray(i, data) && EntRefToEntIndex(data.ref) != -1)
				SDKUnhook(data.ref, data.type, data.callback);

			s_sdkHooks.Erase(i);
		}

		// Single entity output hooks
		for (int i = s_singleEntityOutputHooks.Length - 1; i >= 0; i--)
		{
			SingleEntityOutputHookData data;
			if (s_singleEntityOutputHooks.GetArray(i, data))
			{
				int entity = EntRefToEntIndex(data.ref);
				if (entity != -1)
					UnhookSingleEntityOutput(entity, data.output, data.callback);
			}
	
			s_singleEntityOutputHooks.Erase(i);
		}
	
		// Timers
		s_timers.Clear();
	}
	
	// Entity output hooks
	for (int i = 0; i < s_entityOutputHooks.Length; i++)
	{
		EntityOutputHookData data;
		if (s_entityOutputHooks.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// User message hooks
	for (int i = 0; i < s_userMessageHooks.Length; i++)
	{
		UserMessageHookData data;
		if (s_userMessageHooks.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// Command listeners
	for (int i = 0; i < s_commandListeners.Length; i++)
	{
		CommandListenerData data;
		if (s_commandListeners.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// Multi-target filters
	for (int i = 0; i < s_multiTargetFilters.Length; i++)
	{
		MultiTargetFilterData data;
		if (s_multiTargetFilters.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// Enforced ConVars
	for (int i = 0; i < s_enforcedConVars.Length; i++)
	{
		ToggleEnforcedConVar(i, enable);
	}

	// Synced ConVars
	for (int i = 0; i < s_syncedConVars.Length; i++)
	{
		ToggleSyncedConVar(i, enable);
	}
	
	// ConVar change hooks
	for (int i = 0; i < s_conVarChangeHooks.Length; i++)
	{
		ConVarChangeHookData data;
		if (s_conVarChangeHooks.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// TE hooks
	for (int i = 0; i < s_tempEntHooks.Length; i++)
	{
		TempEntHookData data;
		if (s_tempEntHooks.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
	// Normal sound hooks
	for (int i = 0; i < s_normalSHooks.Length; i++)
	{
		NormalSHookData data;
		if (s_normalSHooks.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
	
#if defined __sourcescramble_ext_included
	// Memory patches
	for (int i = 0; i < s_memoryPatches.Length; i++)
	{
		MemoryPatchData data;
		if (s_memoryPatches.GetArray(i, data))
		{
			data.Toggle(enable);
		}
	}
#endif
	
	if (s_stateChangedFwd.FunctionCount > 0)
	{
		Call_StartForward(s_stateChangedFwd);
		Call_PushCell(enable);
		Call_Finish();
	}
}

/**
 * Registers a callback function that is called when the state of the plugin changes.
 *
 * @param callback	A PluginStateChangedCallback function pointer.
 * @param pre		If true, the callback is called before anything is hooked or unhooked, while 'PSM_IsEnabled' still returns the previous state.
 * 					Useful for undoing changes on disable that the plugin's hooks still need to see.
 * 					Changing the plugin state from a pre callback has no effect.
 * @return			True on success, false otherwise.
 * @error			Plugin state manager not initialized.
 */
stock bool PSM_AddPluginStateChangedHook(PluginStateChangedCallback callback, bool pre = false)
{
	ThrowIfNotInitialized();

	return pre ? s_stateChangedPreFwd.AddFunction(null, callback) : s_stateChangedFwd.AddFunction(null, callback);
}

/**
 * Registers a callback function to determine whether 'PSM_TogglePluginState' should enable the plugin.
 *
 * @param callback	A ShouldEnableCallback function pointer.
 * @return			True on success, false otherwise.
 * @error			Plugin state manager not initialized.
 */
stock bool PSM_AddShouldEnableCallback(ShouldEnableCallback callback)
{
	ThrowIfNotInitialized();

	if (s_shouldEnableCallbacks.FindValue(callback) != -1)
		return false;

	s_shouldEnableCallbacks.Push(callback);
	return true;
}

/**
 * Returns whether the Plugin Manager is initialized.
 *
 * @return		True if initialized, false otherwise.
 */
stock bool PSM_IsInitialized()
{
	return s_isInitialized;
}

/**
 * Returns whether the plugin is currently enabled.
 *
 * @return		True if enabled, false otherwise.
 */
stock bool PSM_IsEnabled()
{
	return PSM_IsInitialized() && s_isEnabled;
}

/**
 * Returns the GameData handle set by 'PSM_Init'.
 *
 * @return		GameData handle, or null.
 */
stock GameData PSM_GetGameData()
{
	return s_gamedata;
}

//=============================================================================
// Events
//=============================================================================

/**
 * Registers an event hook.
 *
 * @param name			Name of event.
 * @param callback		An EventHook function pointer.
 * @param mode			Optional EventHookMode determining the type of hook.
 * @error				Invalid event name or plugin state manager not initialized.
 */
stock void PSM_AddEventHook(const char[] name, EventHook callback, EventHookMode mode = EventHookMode_Post)
{
	ThrowIfNotInitialized();
	
	Event event = CreateEvent(name, true);
	if (event)
	{
		event.Cancel();
		
		EventData data;
		strcopy(data.name, sizeof(data.name), name);
		data.callback = callback;
		data.mode = mode;

		if (PSM_IsEnabled())
			data.Toggle(true);

		s_events.PushArray(data);
	}
	else
	{
		ThrowError("Failed to find event '%s'", name);
	}
}

/**
 * Unregisters an event hook.
 *
 * @param name			Name of event.
 * @param callback		An EventHook function pointer.
 * @param mode			Optional EventHookMode determining the type of hook.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_RemoveEventHook(const char[] name, EventHook callback, EventHookMode mode = EventHookMode_Post)
{
	ThrowIfNotInitialized();
	
	for (int i = s_events.Length - 1; i >= 0; i--)
	{
		EventData data;
		if (s_events.GetArray(i, data) && StrEqual(name, data.name) && callback == data.callback && mode == data.mode)
		{
			if (PSM_IsEnabled())
				data.Toggle(false);
			
			s_events.Erase(i);
		}
	}
}

//=============================================================================
// Detours
//=============================================================================

/**
 * Registers a dynamic detour by its name in the "Functions" section of the gamedata file.
 *
 * @param name				Name of the function in a "Functions" section to load.
 * @param callbackPre		Optional pre callback function.
 * @param callbackPost		Optional post callback function.
 * @param condition			Optional callback deciding whether the detour should be enabled at all.
 * 							While it returns false, the detour stays uninstalled and its callbacks never run.
 * @param dependency		Optional convar the condition depends on. Its changes re-evaluate the condition.
 * @param required			If false, invalid gamedata only logs an error instead of throwing one.
 * @return					The registered DynamicDetour, or null if the gamedata is invalid.
 * 							If an identical detour was already registered, the existing one is returned.
 * @error					Invalid gamedata if required, plugin state manager not initialized or GameData handle not initialized.
 */
stock DynamicDetour PSM_AddDynamicDetourFromConf(const char[] name, DHookCallback callbackPre = INVALID_FUNCTION, DHookCallback callbackPost = INVALID_FUNCTION, ShouldEnableCallback condition = INVALID_FUNCTION, ConVar dependency = null, bool required = true)
{
	ThrowIfNotInitialized(true);

	DynamicDetour detour = DynamicDetour.FromConf(s_gamedata, name);
	if (detour)
	{
		DynamicDetour registered = PSM_AddDynamicDetour(name, detour, callbackPre, callbackPost, condition, dependency);
		if (registered != detour)
			delete detour;

		return registered;
	}
	else
	{
		ReportGameDataError(required, "Failed to create detour setup handle '%s'", name);
		return null;
	}
}

/**
 * Registers a dynamic detour.
 *
 * @param name				Name to register the dynamic detour as.
 * @param detour			The DynamicDetour object.
 * @param callbackPre		Optional pre callback function.
 * @param callbackPost		Optional post callback function.
 * @param condition			Optional callback deciding whether the detour should be enabled at all.
 * 							While it returns false, the detour stays uninstalled and its callbacks never run.
 * @param dependency		Optional convar the condition depends on. Its changes re-evaluate the condition.
 * @return					The registered DynamicDetour.
 * 							If an identical detour was already registered, the existing one is returned.
 * @error					Plugin state manager or GameData handle not initialized.
 */
stock DynamicDetour PSM_AddDynamicDetour(const char[] name, DynamicDetour detour, DHookCallback callbackPre = INVALID_FUNCTION, DHookCallback callbackPost = INVALID_FUNCTION, ShouldEnableCallback condition = INVALID_FUNCTION, ConVar dependency = null)
{
	ThrowIfNotInitialized();

	for (int i = 0; i < s_dynamicDetours.Length; i++)
	{
		DynamicDetourData existing;
		if (s_dynamicDetours.GetArray(i, existing) && StrEqual(existing.name, name) && existing.callbackPre == callbackPre && existing.callbackPost == callbackPost)
			return existing.detour;
	}

	// Only hook a dependency once, even if multiple registrations share it
	bool hookDependency = dependency && !IsDependencyConVarInUse(dependency);

	DynamicDetourData data;
	strcopy(data.name, sizeof(data.name), name);
	data.detour = detour;
	data.callbackPre = callbackPre;
	data.callbackPost = callbackPost;
	data.condition = condition;
	data.dependency = dependency;

	int index = s_dynamicDetours.PushArray(data);

	if (hookDependency)
		dependency.AddChangeHook(OnDependencyConVarChanged);

	if (PSM_IsEnabled())
		ToggleDynamicDetour(index, true);

	return detour;
}

/**
 * Unregisters a dynamic detour.
 *
 * @param name				The name of the registered dynamic detour.
 * @param callbackPre		Optional pre callback function.
 * @param callbackPost		Optional post callback function.
 * @error					Plugin state manager not initialized.
 */
stock void PSM_RemoveDynamicDetour(const char[] name, DHookCallback callbackPre = INVALID_FUNCTION, DHookCallback callbackPost = INVALID_FUNCTION)
{
	ThrowIfNotInitialized();
	
	for (int i = s_dynamicDetours.Length - 1; i >= 0; i--)
	{
		DynamicDetourData data;
		if (s_dynamicDetours.GetArray(i, data) && StrEqual(name, data.name) && callbackPre == data.callbackPre && callbackPost == data.callbackPost)
		{
			if (data.active)
				data.Toggle(false);

			s_dynamicDetours.Erase(i);

			if (data.dependency && !IsDependencyConVarInUse(data.dependency))
				data.dependency.RemoveChangeHook(OnDependencyConVarChanged);
		}
	}
}

//=============================================================================
// Dynamic Hooks
//=============================================================================

/**
 * Registers a dynamic hook by its name in the "Functions" section of the gamedata file.
 *
 * @param name		Name of the function in a "Functions" section to load.
 * @param required	If false, invalid gamedata only logs an error instead of throwing one.
 * @return			The DynamicHook on success, null otherwise.
 * @error			Invalid gamedata if required or plugin state manager not initialized.
 */
stock DynamicHook PSM_AddDynamicHookFromConf(const char[] name, bool required = true)
{
	ThrowIfNotInitialized(true);

	DynamicHook hook = DynamicHook.FromConf(s_gamedata, name);
	if (hook)
	{
		PSM_AddDynamicHook(name, hook);
		return hook;
	}
	else
	{
		ReportGameDataError(required, "Failed to create hook setup handle '%s'", name);
		return null;
	}
}

/**
 * Registers a dynamic hook.
 *
 * @param name			Name to register the dynamic hook as.
 * @param hook			The DynamicHook object.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddDynamicHook(const char[] name, DynamicHook hook)
{
	ThrowIfNotInitialized();
	
	DynamicHookData data;
	strcopy(data.name, sizeof(data.name), name);
	data.hook = hook;
	
	s_dynamicHooks.PushArray(data);
}

/**
 * Unregisters a dynamic hook.
 *
 * @param name		The name of the registered dynamic hook.
 * @error			Plugin state manager not initialized.
 */
stock void PSM_RemoveDynamicHook(const char[] name)
{
	ThrowIfNotInitialized();
	
	for (int i = s_dynamicHooks.Length - 1; i >= 0; i--)
	{
		DynamicHookData data;
		if (s_dynamicHooks.GetArray(i, data) && StrEqual(name, data.name))
		{
			// Unhook any entities that belong to this hook
			for (int j = s_dynamicHookIds.Length - 1; j >= 0; j--)
			{
				if (s_dynamicHookIds.Get(j, DHookIdData::hook) == data.hook)
					DynamicHook.RemoveHook(s_dynamicHookIds.Get(j, DHookIdData::hookid));
			}
			
			s_dynamicHooks.Erase(i);
		}
	}
}

/**
 * Finds a dynamic hook by name and hooks an entity.
 *
 * This function does nothing if the plugin is not currently enabled.
 *
 * @param name			The name of the registered dynamic hook.
 * @param mode			The desired hook mode - pre or post. 
 * @param entity		Entity index to hook on.
 * @param callback		Callback function.
 * @return				A hookid on success, INVALID_HOOK_ID otherwise.
 * @error				Plugin state manager not initialized.
 */
stock int PSM_DHookEntityByName(const char[] name, HookMode mode, int entity, DHookCallback callback)
{
	ThrowIfNotInitialized();
	
	if (!PSM_IsEnabled())
		return INVALID_HOOK_ID;
	
	int index = s_dynamicHooks.FindString(name);
	if (index == -1)
		ThrowError("Failed to find dynamic hook '%s'", name);
	
	DynamicHook hook = s_dynamicHooks.Get(index, DynamicHookData::hook);
	return PSM_DHookEntity(hook, mode, entity, callback);
}

/**
 * Hooks an entity.
 *
 * This function does nothing if the plugin is not currently enabled or the hook is null.
 *
 * @param hook			The DynamicHook handle.
 * @param mode			The desired hook mode - pre or post.
 * @param entity		Entity index to hook on.
 * @param callback		Callback function.
 * @return				A hookid on success, INVALID_HOOK_ID otherwise.
 * @error				Plugin state manager not initialized.
 */
stock int PSM_DHookEntity(DynamicHook hook, HookMode mode, int entity, DHookCallback callback)
{
	ThrowIfNotInitialized();

	if (!PSM_IsEnabled() || !hook)
		return INVALID_HOOK_ID;
	
	int hookid = hook.HookEntity(mode, entity, callback, OnDynamicHookRemoved);
	if (hookid != INVALID_HOOK_ID && s_dynamicHookIds.FindValue(hookid, DHookIdData::hookid) == -1)
	{
		DHookIdData data;
		data.hookid = hookid;
		data.hook = hook;

		s_dynamicHookIds.PushArray(data);
	}
	
	return hookid;
}

/**
 * Finds a dynamic hook by name and hooks the gamerules object.
 *
 * This function does nothing if the plugin is not currently enabled.
 *
 * @param name			The name of the registered dynamic hook.
 * @param mode			The desired hook mode - pre or post. 
 * @param callback		Callback function.
 * @return				A hookid on success, INVALID_HOOK_ID otherwise.
 * @error				Plugin state manager not initialized.
 */
stock int PSM_DHookGameRulesByName(const char[] name, HookMode mode, DHookCallback callback)
{
	ThrowIfNotInitialized();
	
	if (!PSM_IsEnabled())
		return INVALID_HOOK_ID;
	
	int index = s_dynamicHooks.FindString(name);
	if (index == -1)
		ThrowError("Failed to find dynamic hook '%s'", name);
	
	DynamicHook hook = s_dynamicHooks.Get(index, DynamicHookData::hook);
	return PSM_DHookGameRules(hook, mode, callback);
}

/**
 * Hooks the gamerules object.
 *
 * This function does nothing if the plugin is not currently enabled or the hook is null.
 *
 * @param hook			The DynamicHook handle.
 * @param mode			The desired hook mode - pre or post.
 * @param callback		Callback function.
 * @return				A hookid on success, INVALID_HOOK_ID otherwise.
 * @error				Plugin state manager not initialized.
 */
stock int PSM_DHookGameRules(DynamicHook hook, HookMode mode, DHookCallback callback)
{
	ThrowIfNotInitialized();

	if (!PSM_IsEnabled() || !hook)
		return INVALID_HOOK_ID;
	
	int hookid = hook.HookGamerules(mode, callback, OnDynamicHookRemoved);
	if (hookid != INVALID_HOOK_ID && s_dynamicHookIds.FindValue(hookid, DHookIdData::hookid) == -1)
	{
		DHookIdData data;
		data.hookid = hookid;
		data.hook = hook;

		s_dynamicHookIds.PushArray(data);
	}
	
	return hookid;
}

//=============================================================================
// SDKHooks
//=============================================================================

/**
 * Hooks an entity.
 *
 * This should always be paired with a 'PSM_SDKUnhook' call in the 'OnEntityDestroyed' forward to avoid leaking resources.
 *
 * This function does nothing if the plugin is not currently enabled.
 *
 * @param entity		Entity index.
 * @param type			Type of function to hook.
 * @param callback		Function to call when hook is called.
 * @return				True on success, false otherwise.
 * @error				Plugin state manager not initialized.
 */
stock bool PSM_SDKHook(int entity, SDKHookType type, SDKHookCB callback)
{
	ThrowIfNotInitialized();
	
	if (!PSM_IsEnabled())
		return false;
	
	SDKHookData data;
	data.ref = EntIndexToEntRefSafe(entity);
	data.type = type;
	data.callback = callback;
	
	s_sdkHooks.PushArray(data);
	
	SDKHook(entity, type, callback);
	return true;
}

/**
 * Unhooks an entity.
 *
 * @param entity		Entity index.
 * @param type			Optional type of function to unhook, every type if not specified.
 * @param callback		Optional function to unhook, every function if not specified.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_SDKUnhook(int entity, SDKHookType type = view_as<SDKHookType>(-1), SDKHookCB callback = INVALID_FUNCTION)
{
	ThrowIfNotInitialized();

	int ref = EntIndexToEntRefSafe(entity);

	// Called for every destroyed entity, most of which were never hooked
	if (s_sdkHooks.FindValue(ref, SDKHookData::ref) == -1)
		return;

	for (int i = s_sdkHooks.Length - 1; i >= 0; i--)
	{
		SDKHookData data;
		if (s_sdkHooks.GetArray(i, data) && ref == data.ref && (type == view_as<SDKHookType>(-1) || type == data.type) && (callback == INVALID_FUNCTION || callback == data.callback))
		{
			SDKUnhook(data.ref, data.type, data.callback);
			s_sdkHooks.Erase(i);
		}
	}
}

//=============================================================================
// ConVars
//=============================================================================

/**
 * Registers an "enforced" convar, meaning that its value will be enforced even if it is changed by configs or other plugins.
 *
 * @param name			The name of the convar.
 * @param value			The value to enforce.
 * @param condition		Optional callback deciding whether the value should be enforced at all.
 * 						While it returns false, the convar keeps whatever value it had.
 * @param dependency	Optional convar the condition depends on. Its changes re-evaluate the condition.
 * @error				Invalid convar name or plugin state manager not initialized.
 */
stock void PSM_AddEnforcedConVar(const char[] name, const char[] value, ShouldEnableCallback condition = INVALID_FUNCTION, ConVar dependency = null)
{
	ThrowIfNotInitialized();

	ConVar convar = FindConVar(name);
	if (!convar)
		ThrowError("Failed to find convar '%s'", name);

	// Only hook a dependency once, even if multiple convars share it
	bool hookDependency = dependency && !IsDependencyConVarInUse(dependency);

	EnforcedConVarData data;
	strcopy(data.name, sizeof(data.name), name);
	strcopy(data.value, sizeof(data.value), value);
	data.condition = condition;
	data.dependency = dependency;

	int index = s_enforcedConVars.PushArray(data);

	if (hookDependency)
		dependency.AddChangeHook(OnDependencyConVarChanged);

	if (PSM_IsEnabled())
		ToggleEnforcedConVar(index, true);
}

/**
 * Registers a "synced" convar, meaning that its value will always be kept in sync with another convar.
 *
 * @param targetName		The name of the convar to keep in sync.
 * @param sourceName		The name of the source convar.
 * @param condition			Optional callback deciding whether the convars should be kept in sync at all.
 * 							While it returns false, the target convar keeps whatever value it had.
 * @param dependency		Optional convar the condition depends on. Its changes re-evaluate the condition.
 * @error					Invalid convar name or plugin state manager not initialized.
 */
stock void PSM_AddSyncedConVar(const char[] targetName, const char[] sourceName, ShouldEnableCallback condition = INVALID_FUNCTION, ConVar dependency = null)
{
	ThrowIfNotInitialized();

	ConVar convar = FindConVar(targetName);
	if (!convar)
		ThrowError("Failed to find convar '%s'", targetName);

	ConVar source = FindConVar(sourceName);
	if (!source)
		ThrowError("Failed to find convar '%s'", sourceName);

	// Only hook a dependency once, even if multiple convars share it
	bool hookDependency = dependency && !IsDependencyConVarInUse(dependency);

	SyncedConVarData data;
	strcopy(data.name, sizeof(data.name), targetName);
	data.sourceConVar = source;
	data.condition = condition;
	data.dependency = dependency;

	int index = s_syncedConVars.PushArray(data);

	if (hookDependency)
		dependency.AddChangeHook(OnDependencyConVarChanged);

	if (PSM_IsEnabled())
		ToggleSyncedConVar(index, true);
}

/**
 * Re-evaluates the condition of every registration that has one.
 *
 * Only needed for conditions depending on something other than a convar,
 * since anything that declared a 'dependency' is already refreshed on its own.
 *
 * Convars are updated immediately, detours on the next frame.
 *
 * @error				Plugin state manager not initialized.
 */
stock void PSM_RefreshConditions()
{
	ThrowIfNotInitialized();

	bool enable = PSM_IsEnabled();

	for (int i = 0; i < s_enforcedConVars.Length; i++)
	{
		ToggleEnforcedConVar(i, enable);
	}

	for (int i = 0; i < s_syncedConVars.Length; i++)
	{
		ToggleSyncedConVar(i, enable);
	}

	if (!s_pendingDetourRefresh)
	{
		s_pendingDetourRefresh = true;
		RequestFrame(Frame_RefreshDetours);
	}
}

/**
 * Registers a hook for when a console variable's value is changed.
 *
 * @param convar	The convar.
 * @param callback	An OnConVarChanged function pointer.
 * @error			Plugin state manager not initialized.
 */
stock void PSM_AddConVarChangeHook(ConVar convar, ConVarChanged callback)
{
	ThrowIfNotInitialized();
	
	ConVarChangeHookData data;
	data.convar = convar;
	data.callback = callback;
	
	s_conVarChangeHooks.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

//=============================================================================
// Miscellaneous
//=============================================================================

/**
 * Registers an entity output hook.
 *
 * @param classname		The classname to hook.
 * @param output		The output name to hook.
 * @param callback		An EntityOutput function pointer.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddEntityOutputHook(const char[] classname, const char[] output, EntityOutput callback)
{
	ThrowIfNotInitialized();
	
	EntityOutputHookData data;
	strcopy(data.classname, sizeof(data.classname), classname);
	strcopy(data.output, sizeof(data.output), output);
	data.callback = callback;
	
	s_entityOutputHooks.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

/**
 * Registers an entity output hook on a single entity.
 *
 * This should always be paired with a 'PSM_UnhookSingleEntityOutput' call in the 'OnEntityDestroyed' forward to avoid leaking resources.
 *
 * This function does nothing if the plugin is not currently enabled.
 *
 * @param entity		Entity index.
 * @param output		The output name to hook.
 * @param callback		An EntityOutput function pointer.
 * @param once			If true, the hook removes itself after being called once.
 * 						Its registration is only dropped once the entity dies or the plugin is disabled.
 * @return				True on success, false otherwise.
 * @error				Invalid entity or plugin state manager not initialized.
 */
stock bool PSM_HookSingleEntityOutput(int entity, const char[] output, EntityOutput callback, bool once = false)
{
	ThrowIfNotInitialized();
	
	if (!PSM_IsEnabled())
		return false;
	
	HookSingleEntityOutput(entity, output, callback, once);
	
	SingleEntityOutputHookData data;
	data.ref = EntIndexToEntRefSafe(entity);
	strcopy(data.output, sizeof(data.output), output);
	data.callback = callback;
	
	s_singleEntityOutputHooks.PushArray(data);
	return true;
}

/**
 * Unregisters an entity output hook on a single entity.
 *
 * @param entity		Entity index.
 * @param output		Optional output name to unhook, every output if not specified.
 * @param callback		Optional EntityOutput function pointer to unhook, every function if not specified.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_UnhookSingleEntityOutput(int entity, const char[] output = "", EntityOutput callback = INVALID_FUNCTION)
{
	ThrowIfNotInitialized();

	int ref = EntIndexToEntRefSafe(entity);

	// Called for every destroyed entity, most of which were never hooked
	if (s_singleEntityOutputHooks.FindValue(ref, SingleEntityOutputHookData::ref) == -1)
		return;

	for (int i = s_singleEntityOutputHooks.Length - 1; i >= 0; i--)
	{
		SingleEntityOutputHookData data;
		if (s_singleEntityOutputHooks.GetArray(i, data) && ref == data.ref && (!output[0] || StrEqual(output, data.output)) && (callback == INVALID_FUNCTION || callback == data.callback))
		{
			int index = EntRefToEntIndex(data.ref);
			if (index != -1)
				UnhookSingleEntityOutput(index, data.output, data.callback);

			s_singleEntityOutputHooks.Erase(i);
		}
	}
}

/**
 * Creates a timer that stops calling back once the plugin is disabled.
 *
 * Use 'PSM_KillTimer' to end it early, or return 'Plugin_Stop' from a repeating callback.
 *
 * This function does nothing if the plugin is not currently enabled.
 *
 * @param interval		Interval from the current game time to execute the given function.
 * @param callback		A Timer function pointer.
 * @param data			Handle or value to pass through to the callback function.
 * @param flags			Timer flags. A 'TIMER_FLAG_NO_MAPCHANGE' timer never calls back if the map changes first.
 * @return				Timer handle, or null if the plugin is not currently enabled.
 * @error				Plugin state manager not initialized.
 */
stock Handle PSM_CreateTimer(float interval, Timer callback, any data = 0, int flags = 0)
{
	ThrowIfNotInitialized();
	
	if (!PSM_IsEnabled())
	{
		// The caller handed us its handle, do not leak it just because we are disabled
		if (flags & TIMER_DATA_HNDL_CLOSE)
		{
			Handle handle = view_as<Handle>(data);
			delete handle;
		}
	
		return null;
	}
	
	// The data is passed straight through, so SourceMod keeps honoring TIMER_DATA_HNDL_CLOSE on its own
	Handle timer = CreateTimer(interval, Timer_PSMDispatch, data, flags);
	if (!timer)
		return null;
	
	// The handle may reuse the value of a timer that ended without calling back
	int stale;
	while ((stale = s_timers.FindValue(timer, TimerData::timer)) != -1)
		s_timers.Erase(stale);
	
	TimerData timerData;
	timerData.timer = timer;
	timerData.callback = callback;
	timerData.repeat = (flags & TIMER_REPEAT) != 0;
	
	s_timers.PushArray(timerData);
	
	return timer;
}

/**
 * Kills a timer created by 'PSM_CreateTimer'.
 *
 * Closing the handle directly also ends the timer, but keeps its registration until the plugin is disabled.
 *
 * @param timer			The timer handle.
 * @error				Invalid timer handle or plugin state manager not initialized.
 */
stock void PSM_KillTimer(Handle timer)
{
	ThrowIfNotInitialized();
	
	int index = s_timers.FindValue(timer, TimerData::timer);
	if (index != -1)
		s_timers.Erase(index);
	
	KillTimer(timer);
}

/**
 * Registers a user message hook.
 *
 * @param msg_id		Message index.
 * @param hook			Function to use as a hook.
 * @param intercept		If intercept is true, message will be fully intercepted,
 * 						allowing the user to block the message.  Otherwise,
 * 						the hook is normal and ignores the return value.
 * @param post			Notification function.
 * @error				Plugin state manager not initialized or invalid message index.
 */
stock void PSM_AddUserMessageHook(UserMsg msg_id, MsgHook hook, bool intercept = false, MsgPostHook post = INVALID_FUNCTION)
{
	ThrowIfNotInitialized();
	
	UserMessageHookData data;
	data.msg_id = msg_id;
	data.hook = hook;
	data.intercept = intercept;
	data.post = post;
	
	s_userMessageHooks.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

/**
 * Registers a command listener.
 *
 * @param callback		A CommandListener function pointer.
 * @param command		Command, or if not specified, a global listener.
 * 						The command is case insensitive.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddCommandListener(CommandListener callback, const char[] command = "")
{
	ThrowIfNotInitialized();
	
	CommandListenerData data;
	strcopy(data.command, sizeof(data.command), command);
	data.callback = callback;
	
	s_commandListeners.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

/**
 * Registers a multi-target filter.
 *
 * @param pattern		Pattern to match (case sensitive).
 * @param filter		Filter function.
 * @param phrase		Descriptive phrase to display on successful match.
 * @param phraseIsML	True if phrase is multi-lingual, false otherwise.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddMultiTargetFilter(const char[] pattern, MultiTargetFilter filter, const char[] phrase, bool phraseIsML)
{
	ThrowIfNotInitialized();
	
	MultiTargetFilterData data;
	strcopy(data.pattern, sizeof(data.pattern), pattern);
	data.filter = filter;
	strcopy(data.phrase, sizeof(data.phrase), phrase);
	data.phraseIsML = phraseIsML;
	
	s_multiTargetFilters.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

/**
 * Registers a temp entity hook.
 *
 * @param te_name		TE name to hook.
 * @param hook			Function to use as a hook.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddTempEntHook(const char[] te_name, TEHook hook)
{
	ThrowIfNotInitialized();
	
	TempEntHookData data;
	strcopy(data.name, sizeof(data.name), te_name);
	data.hook = hook;
	
	s_tempEntHooks.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

/**
 * Registers a normal sound hook.
 *
 * @param hook			Function to use as a hook.
 * @error				Plugin state manager not initialized.
 */
stock void PSM_AddNormalSoundHook(NormalSHook hook)
{
	ThrowIfNotInitialized();
	
	NormalSHookData data;
	data.hook = hook;
	
	s_normalSHooks.PushArray(data);
	
	if (PSM_IsEnabled())
		data.Toggle(true);
}

//=============================================================================
// Source Scramble
//=============================================================================

#if defined __sourcescramble_ext_included
/**
 * Registers a memory patch from game config.
 *
 * @param name			Name of the patch in a "MemPatches" section to load.
 * @param required		If false, invalid gamedata only logs an error instead of throwing one.
 * @return				The MemoryPatch on success, null otherwise.
 * @error				Invalid gamedata if required or plugin state manager not initialized.
 */
stock MemoryPatch PSM_AddMemoryPatchFromConf(const char[] name, bool required = true)
{
	ThrowIfNotInitialized(true);
	
	MemoryPatch patch = MemoryPatch.CreateFromConf(s_gamedata, name);
	if (patch.Validate())
	{
		MemoryPatchData data;
		strcopy(data.name, sizeof(data.name), name);
		data.patch = patch;
		
		s_memoryPatches.PushArray(data);
		
		if (PSM_IsEnabled())
			data.Toggle(true);
		
		return patch;
	}
	else
	{
		delete patch;
		ReportGameDataError(required, "Failed to validate memory patch '%s'", name);
		return null;
	}
}
#endif

//*******************************************************************************************************************************************************

static void ReportGameDataError(bool required, const char[] format, any ...)
{
	char message[256];
	VFormat(message, sizeof(message), format, 3);

	if (required)
		ThrowError("%s", message);
	else
		LogError("%s", message);
}

static void ThrowIfNotInitialized(bool requireGameData = false)
{
	if (!PSM_IsInitialized())
		ThrowError("The plugin state manager has not yet been initialized! You must call 'PSM_Init' to use this functionality.");
	
	if (requireGameData && !s_gamedata)
		ThrowError("GameData handle is not initialized! You must pass a valid handle to 'PSM_Init' to use this functionality.");
}

static void InitializeStateConVar()
{
	if (s_stateConVar)
		return;
	
	s_stateConVar = FindConVar(s_conVarName);
	if (!s_stateConVar)
		s_stateConVar = CreateConVar(s_conVarName, "1", "Enable the plugin?", _, true, 0.0, true, 1.0);
	
	if (!s_stateConVar)
		ThrowError("Failed to register convar '%s'", s_conVarName);
	
	s_stateConVar.AddChangeHook(OnEnableConVarChanged);
}

static void OnEnableConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	PSM_TogglePluginState();
}

static void OnDynamicHookRemoved(int hookid)
{
	int index = s_dynamicHookIds.FindValue(hookid, DHookIdData::hookid);
	if (index != -1)
		s_dynamicHookIds.Erase(index);
}

static Action Timer_PSMDispatch(Handle timer, any data)
{
	int index = s_timers.FindValue(timer, TimerData::timer);
	if (index == -1)
		return Plugin_Stop;
	
	TimerData timerData;
	if (!s_timers.GetArray(index, timerData))
		return Plugin_Stop;
	
	Action action = Plugin_Continue;
	
	Call_StartFunction(null, timerData.callback);
	Call_PushCell(timer);
	Call_PushCell(data);
	
	// A callback that errors out would otherwise keep erroring on every repeat
	if (Call_Finish(action) != SP_ERROR_NONE)
		action = Plugin_Stop;
	
	if (!timerData.repeat || action == Plugin_Stop)
		RemoveTimerData(timer);
	
	return action;
}

static void RemoveTimerData(Handle timer)
{
	int index = s_timers.FindValue(timer, TimerData::timer);
	if (index != -1)
		s_timers.Erase(index);
}

#if defined PSM_ENABLE_CLEANUP
static void Timer_PSMCleanup(Handle timer)
{
	// Periodically erase invalid entries to avoid memory leaks
	for (int i = s_sdkHooks.Length - 1; i >= 0; i--)
	{
		SDKHookData data;
		if (s_sdkHooks.GetArray(i, data))
		{
			if (EntRefToEntIndex(data.ref) == -1)
			{
				s_sdkHooks.Erase(i);
			}
		}
	}
	
	for (int i = s_singleEntityOutputHooks.Length - 1; i >= 0; i--)
	{
		if (EntRefToEntIndex(s_singleEntityOutputHooks.Get(i, SingleEntityOutputHookData::ref)) == -1)
		{
			s_singleEntityOutputHooks.Erase(i);
		}
	}
}
#endif

static bool PSM_ShouldEnable()
{
	for (int i = 0; i < s_shouldEnableCallbacks.Length; i++)
	{
		Function callback = s_shouldEnableCallbacks.Get(i);

		Call_StartFunction(null, callback);

		bool value = true;
		if (Call_Finish(value) != SP_ERROR_NONE || !value)
			return false;
	}

	return true;
}

static bool ShouldApplyCondition(ShouldEnableCallback condition)
{
	if (condition == INVALID_FUNCTION)
		return true;

	Call_StartFunction(null, condition);

	bool value = true;
	if (Call_Finish(value) != SP_ERROR_NONE)
		return false;

	return value;
}

static int EntIndexToEntRefSafe(int entity)
{
	return (entity >= 0 && IsValidEntity(entity)) ? EntIndexToEntRef(entity) : entity;
}

static void ToggleEnforcedConVar(int index, bool enable)
{
	EnforcedConVarData data;
	if (!s_enforcedConVars.GetArray(index, data))
		return;

	ConVar convar = FindConVar(data.name);
	if (!convar)
		return;

	if (enable && !ShouldApplyCondition(data.condition))
		enable = false;

	// The initial value is only captured while we are applying it, so never restore one we do not have
	if (enable == data.active)
		return;

	data.active = enable;

	if (enable)
	{
		convar.GetString(data.initialValue, sizeof(data.initialValue));
		s_enforcedConVars.SetArray(index, data);

		// Hook first, so a toggle nested in the write can unhook
		convar.AddChangeHook(OnEnforcedConVarChanged);
		ApplyConVarValue(convar, data.value);
	}
	else
	{
		s_enforcedConVars.SetArray(index, data);

		convar.RemoveChangeHook(OnEnforcedConVarChanged);
		ApplyConVarValue(convar, data.initialValue);
	}
}

static void ApplyConVarValue(ConVar convar, const char[] value)
{
	ConVar previous = s_applyingConVar;
	s_applyingConVar = convar;
	convar.SetString(value);
	s_applyingConVar = previous;
}

static bool IsDependencyConVarInUse(ConVar dependency)
{
	for (int i = 0; i < s_enforcedConVars.Length; i++)
	{
		if (s_enforcedConVars.Get(i, EnforcedConVarData::dependency) == dependency)
			return true;
	}

	for (int i = 0; i < s_syncedConVars.Length; i++)
	{
		if (s_syncedConVars.Get(i, SyncedConVarData::dependency) == dependency)
			return true;
	}

	for (int i = 0; i < s_dynamicDetours.Length; i++)
	{
		if (s_dynamicDetours.Get(i, DynamicDetourData::dependency) == dependency)
			return true;
	}

	return false;
}

static void ToggleDynamicDetour(int index, bool enable)
{
	DynamicDetourData data;
	if (!s_dynamicDetours.GetArray(index, data))
		return;

	if (enable && !ShouldApplyCondition(data.condition))
		enable = false;

	if (enable == data.active)
		return;

	data.active = enable;
	s_dynamicDetours.SetArray(index, data);

	data.Toggle(enable);
}

static bool IsSourceConVarInUse(ConVar source, int exceptIndex)
{
	for (int i = 0; i < s_syncedConVars.Length; i++)
	{
		if (i == exceptIndex)
			continue;

		SyncedConVarData data;
		if (s_syncedConVars.GetArray(i, data) && data.active && data.sourceConVar == source)
			return true;
	}

	return false;
}

static void ToggleSyncedConVar(int index, bool enable)
{
	SyncedConVarData data;
	if (!s_syncedConVars.GetArray(index, data))
		return;

	if (enable && !ShouldApplyCondition(data.condition))
		enable = false;

	if (enable == data.active)
		return;

	if (enable)
	{
		ConVar target = FindConVar(data.name);
		if (!target)
			return;

		target.GetString(data.initialValue, sizeof(data.initialValue));

		data.active = true;
		s_syncedConVars.SetArray(index, data);

		// Only hook the source convar once, even if multiple synced convars share it
		if (!IsSourceConVarInUse(data.sourceConVar, index))
			data.sourceConVar.AddChangeHook(OnSourceConVarChanged);

		target.AddChangeHook(OnSyncedConVarChanged);

		// Write last, so a toggle nested in the write can unhook
		char value[64];
		data.sourceConVar.GetString(value, sizeof(value));
		ApplyConVarValue(target, value);
	}
	else
	{
		data.active = false;
		s_syncedConVars.SetArray(index, data);

		// Only unhook the source convar once the last synced convar using it is disabled
		if (!IsSourceConVarInUse(data.sourceConVar, index))
			data.sourceConVar.RemoveChangeHook(OnSourceConVarChanged);

		ConVar target = FindConVar(data.name);
		if (target)
		{
			target.RemoveChangeHook(OnSyncedConVarChanged);
			ApplyConVarValue(target, data.initialValue);
		}
	}
}

static void OnDependencyConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	PSM_RefreshConditions();
}

static void Frame_RefreshDetours(any data)
{
	s_pendingDetourRefresh = false;

	bool enable = PSM_IsEnabled();

	// Detours without a condition are already in their target state, so this is a no-op for them
	for (int i = 0; i < s_dynamicDetours.Length; i++)
	{
		ToggleDynamicDetour(i, enable);
	}
}

static void OnEnforcedConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (convar == s_applyingConVar)
		return;

	char name[64];
	convar.GetName(name, sizeof(name));

	int index = s_enforcedConVars.FindString(name);
	if (index == -1)
		return;

	EnforcedConVarData data;
	if (s_enforcedConVars.GetArray(index, data) && data.active)
	{
		if (!StrEqual(newValue, data.value))
		{
			strcopy(data.initialValue, sizeof(data.initialValue), newValue);
			s_enforcedConVars.SetArray(index, data);

			ApplyConVarValue(convar, data.value);
		}
	}
}

static void OnSyncedConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (convar == s_applyingConVar)
		return;

	char name[64];
	convar.GetName(name, sizeof(name));

	int index = s_syncedConVars.FindString(name);
	if (index == -1)
		return;

	SyncedConVarData data;
	if (s_syncedConVars.GetArray(index, data) && data.active)
	{
		char expected[64];
		data.sourceConVar.GetString(expected, sizeof(expected));

		if (!StrEqual(newValue, expected))
		{
			strcopy(data.initialValue, sizeof(data.initialValue), newValue);
			s_syncedConVars.SetArray(index, data);

			ApplyConVarValue(convar, expected);
		}
	}
}

static void OnSourceConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	for (int i = 0; i < s_syncedConVars.Length; i++)
	{
		if (s_syncedConVars.Get(i, SyncedConVarData::sourceConVar) != convar)
			continue;

		SyncedConVarData data;
		if (!s_syncedConVars.GetArray(i, data) || !data.active)
			continue;

		ConVar target = FindConVar(data.name);
		if (!target)
			continue;

		// newValue is stale if the source was changed again in a nested write
		char value[64];
		convar.GetString(value, sizeof(value));
		ApplyConVarValue(target, value);
	}
}
