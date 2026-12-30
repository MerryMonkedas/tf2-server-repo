#if defined _dimensions_included
 #endinput
#endif
#define _dimensions_included

native int Dim_GetClientDimension(int client);
native int Dim_GetEntityDimension(int entity);
native void Dim_SetClientDimension(int client, int dim, bool silent = false);
native void Dim_SetEntityDimension(int entity, int dim);

/**
 * Fired whenever a player switches parallel dimensions.
 *
 * @param client    Client index.
 * @param oldDim    Previous dimension ID.
 * @param newDim    New dimension ID.
 */
forward void Dim_OnClientChanged(int client, int oldDim, int newDim);

stock void Dim_TagEntityToClient(int entity, int client)
{
	if (!LibraryExists("dimensions") || client <= 0 || client > MaxClients)
		return;
	Dim_SetEntityDimension(entity, Dim_GetClientDimension(client));
}

stock bool Dim_IsSameDimension(int client, int entity)
{
	if (!LibraryExists("dimensions"))
		return true;

	int eDim = Dim_GetEntityDimension(entity);
	if (eDim <= 0)
		return true; // shared world/map entity

	return (Dim_GetClientDimension(client) == eDim);
}

public SharedPlugin __pl_dimensions =
{
	name = "dimensions",
	file = "dimensions.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_dimensions_SetNTVOptional()
{
	MarkNativeAsOptional("Dim_GetClientDimension");
	MarkNativeAsOptional("Dim_GetEntityDimension");
	MarkNativeAsOptional("Dim_SetClientDimension");
	MarkNativeAsOptional("Dim_SetEntityDimension");
}
#endif
