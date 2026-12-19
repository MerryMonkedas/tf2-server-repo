#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#define MAX_GLOW_PROXY_SIZE 64.0

public Plugin myinfo =
{
	name = "Fix env_lightglow Spam",
	author = "Dylan",
	description = "Clamps m_flGlowProxySize to 64.0 to stop DataTable console spam on large maps",
	version = "1.0.0",
	url = ""
};

public void OnMapStart()
{
	ClampAllLightGlows();
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (StrEqual(classname, "env_lightglow"))
	{
		RequestFrame(Frame_ClampLightGlow, EntIndexToEntRef(entity));
	}
}

void Frame_ClampLightGlow(int entRef)
{
	int entity = EntRefToEntIndex(entRef);
	if (entity == INVALID_ENT_REFERENCE || !IsValidEntity(entity))
		return;

	ClampLightGlow(entity);
}

void ClampAllLightGlows()
{
	int entity = -1;
	while ((entity = FindEntityByClassname(entity, "env_lightglow")) != -1)
	{
		ClampLightGlow(entity);
	}
}

void ClampLightGlow(int entity)
{
	if (HasEntProp(entity, Prop_Send, "m_flGlowProxySize"))
	{
		float val = GetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize");
		if (val > MAX_GLOW_PROXY_SIZE)
		{
			SetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize", MAX_GLOW_PROXY_SIZE);
		}
		else if (val < 0.0)
		{
			SetEntPropFloat(entity, Prop_Send, "m_flGlowProxySize", 0.0);
		}
	}
}