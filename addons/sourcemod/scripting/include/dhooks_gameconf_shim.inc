#if defined __dhooks_gameconf_shim_included
	#endinput
#endif
#define __dhooks_gameconf_shim_included

#include <dhooks>

stock bool ReadDHooksDefinitions(const char[] file)
{
	#pragma unused file
	return true;
}

stock Handle GetDHooksDefinition(Handle hGameConf, const char[] name)
{
	return DHookCreateFromConf(hGameConf, name);
}

stock void ClearDHooksDefinitions()
{
}
