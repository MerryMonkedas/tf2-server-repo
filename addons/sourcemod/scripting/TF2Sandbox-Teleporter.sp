#pragma semicolon 1

#define DEBUG

#define PLUGIN_VERSION "1.1"

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <build>

#pragma newdecls required

public Plugin myinfo =
{
	name = "[TF2] Sandbox - Teleporter",
	author = "LeadKiller, BattlefieldDuck",
	description = "MSTR Teleporter",
	version = PLUGIN_VERSION,
	url = "https://sandbox.moddage.site/"
};

float g_fCoolDown[MAXPLAYERS + 1];

#define SOUND_TELE "weapons/teleporter_send.wav"

public void OnPluginStart()
{
	CreateConVar("sm_tf2sb_teleporter_version", PLUGIN_VERSION, "", FCVAR_SPONLY | FCVAR_NOTIFY);
	RegAdminCmd("sm_teleporter", Command_Teleporter, 0, "TF2SB Portable Teleporter");
	RegAdminCmd("sm_delteleporter", Command_DeleteTeleporter, 0, "Delete your Sandbox Teleporters");
	RegAdminCmd("sm_deleteteleporter", Command_DeleteTeleporter, 0, "Delete your Sandbox Teleporters");
}

public void OnMapStart()
{
	PrecacheSound(SOUND_TELE);
}

public void OnClientPutInServer(int client)
{
    g_fCoolDown[client] = 0.0;
}

public Action Command_Teleporter(int client, int args)
{
	if (!Build_IsClientValid(client, client, true) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	if (g_fCoolDown[client] >= GetGameTime())
	{
		return Plugin_Handled;
	}

	g_fCoolDown[client] = GetGameTime() + 3.0;

	Menu menu = new Menu(Handler_TeleportMenu);
	menu.SetTitle("TF2SB - Teleporters");
	menu.AddItem("delete_menu", "[Delete My Teleporters]");
	int index = -1, builderIndex;
	char szModel[128], szIndex[1024], szPropName[256], buffer[512];
	while ((index = FindEntityByClassname(index, "prop_dynamic")) != -1)
	{
		GetEntPropString(index, Prop_Data, "m_ModelName", szModel, sizeof(szModel));

		if (StrEqual(szModel, "models/props_lab/teleplatform.mdl"))
		{
			builderIndex = Build_ReturnEntityOwner(index);

			if (builderIndex > 0 && builderIndex <= MaxClients && IsClientInGame(builderIndex))
			{
				IntToString(EntIndexToEntRef(index), szIndex, sizeof(szIndex));
				GetEntPropString(index, Prop_Data, "m_iName", szPropName, sizeof(szPropName));
				Format(buffer, sizeof(buffer), "%N's %s", builderIndex, szPropName);

				menu.AddItem(szIndex, buffer);
			}
		}
	}

	menu.ExitButton = true;

	menu.Display(client, MENU_TIME_FOREVER);

	return Plugin_Handled;
}

public int Handler_TeleportMenu(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_Select)
	{
		if (!Build_IsClientValid(client, client, true) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
			return 0;

		char item[2064];
		menu.GetItem(selection, item, sizeof(item));

		if (StrEqual(item, "delete_menu"))
		{
			ShowDeleteTeleporterMenu(client);
			return 0;
		}

		int entity = EntRefToEntIndex(StringToInt(item));
		if (entity != INVALID_ENT_REFERENCE && IsValidEntity(entity))
		{
			int builderIndex = Build_ReturnEntityOwner(entity);

			float TeleporterPos[3];
			GetEntPropVector(entity, Prop_Send, "m_vecOrigin", TeleporterPos);

			char PropName[256];
			GetEntPropString(entity, Prop_Data, "m_iName", PropName, sizeof(PropName));

			if (builderIndex > 0 && builderIndex <= MaxClients && IsClientInGame(builderIndex))
			{
				Build_PrintToChat(client, "Teleported to %N's %s!", builderIndex, PropName);
			}
			else
			{
				Build_PrintToChat(client, "Teleported to %s!", PropName);
			}

			TeleportEntity(client, TeleporterPos, NULL_VECTOR, NULL_VECTOR);

			EmitSoundToClient(client, SOUND_TELE);
		}
	}
	else if (action == MenuAction_Cancel)
	{
		if (selection == MenuCancel_ExitBack)
		{
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}

public Action Command_DeleteTeleporter(int client, int args)
{
	if (!Build_IsClientValid(client, client, false) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
		return Plugin_Handled;

	ShowDeleteTeleporterMenu(client);
	return Plugin_Handled;
}

void ShowDeleteTeleporterMenu(int client)
{
	bool isAdmin = Build_IsAdmin(client);
	Menu menu = new Menu(Handler_DeleteTeleporterMenu);
	menu.SetTitle(isAdmin ? "Delete Teleporters (Admin: All Visible)" : "Delete My Teleporters");

	menu.AddItem("delete_all_mine", "Delete ALL My Teleporters");

	int index = -1;
	int count = 0;
	char szModel[128], szRef[32], szPropName[256], buffer[320];

	while ((index = FindEntityByClassname(index, "prop_dynamic")) != -1)
	{
		GetEntPropString(index, Prop_Data, "m_ModelName", szModel, sizeof(szModel));
		if (!StrEqual(szModel, "models/props_lab/teleplatform.mdl"))
			continue;

		int builderIndex = Build_ReturnEntityOwner(index);
		if (builderIndex != client && !isAdmin)
			continue;

		IntToString(EntIndexToEntRef(index), szRef, sizeof(szRef));
		GetEntPropString(index, Prop_Data, "m_iName", szPropName, sizeof(szPropName));
		if (szPropName[0] == '\0')
			strcopy(szPropName, sizeof(szPropName), "Teleporter");

		if (builderIndex > 0 && builderIndex <= MaxClients && IsClientInGame(builderIndex))
			Format(buffer, sizeof(buffer), "Delete: %N's %s", builderIndex, szPropName);
		else
			Format(buffer, sizeof(buffer), "Delete: %s", szPropName);

		menu.AddItem(szRef, buffer);
		count++;
	}

	if (count == 0)
	{
		delete menu;
		Build_PrintToChat(client, "You have no active teleporters to delete.");
		return;
	}

	menu.ExitBackButton = true;
	menu.ExitButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int Handler_DeleteTeleporterMenu(Menu menu, MenuAction action, int client, int selection)
{
	if (action == MenuAction_Cancel && selection == MenuCancel_ExitBack)
	{
		if (IsClientInGame(client))
			Command_Teleporter(client, 0);
		return 0;
	}
	if (action == MenuAction_Select)
	{
		if (!Build_IsClientValid(client, client, false) || !Build_AllowToUse(client) || Build_IsBlacklisted(client))
			return 0;

		char item[64];
		menu.GetItem(selection, item, sizeof(item));

		if (StrEqual(item, "delete_all_mine"))
		{
			int removed = 0;
			int index = -1;
			char szModel[128];
			while ((index = FindEntityByClassname(index, "prop_dynamic")) != -1)
			{
				GetEntPropString(index, Prop_Data, "m_ModelName", szModel, sizeof(szModel));
				if (!StrEqual(szModel, "models/props_lab/teleplatform.mdl"))
					continue;

				if (Build_ReturnEntityOwner(index) == client)
				{
					AcceptEntityInput(index, "Kill");
					Build_RemoveFromPropCount(client, 0);
					removed++;
				}
			}

			Build_PrintToChat(client, "Deleted %d of your teleporter(s).", removed);
			return 0;
		}

		int entity = EntRefToEntIndex(StringToInt(item));
		if (entity != INVALID_ENT_REFERENCE && IsValidEntity(entity))
		{
			int owner = Build_ReturnEntityOwner(entity);
			if (owner != client && !Build_IsAdmin(client))
			{
				Build_PrintToChat(client, "You do not own this teleporter.");
				return 0;
			}

			AcceptEntityInput(entity, "Kill");
			if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
			{
				Build_RemoveFromPropCount(owner, 0);
			}

			Build_PrintToChat(client, "Teleporter deleted.");
			ShowDeleteTeleporterMenu(client);
		}
		else
		{
			Build_PrintToChat(client, "That teleporter no longer exists.");
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}