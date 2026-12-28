#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <multicolors>
#include <clientprefs>
#include <tf2>

bool g_bThirdPerson[MAXPLAYERS + 1];
Handle g_hCookieTP;
ConVar g_cvEnabled;

#define PLUGIN_NAME        "Thirdperson Toggle"
#define PLUGIN_AUTHOR      "Kometa"
#define PLUGIN_VERSION     "1.0.1"
#define PLUGIN_URL         "https://github.com/HimeKometa"

public Plugin myinfo =
{
	name        = PLUGIN_NAME,
	author      = PLUGIN_AUTHOR,
	description = PLUGIN_NAME,
	version     = PLUGIN_VERSION,
	url         = PLUGIN_URL
};

public void OnPluginStart()
{
    g_cvEnabled = CreateConVar("sm_thirdperson_enabled", "1", "Enable or disable thirdperson toggle (0 = disabled, 1 = enabled).", FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvEnabled.AddChangeHook(OnEnabledChanged);

    RegConsoleCmd("sm_tp", Command_TP);
    RegConsoleCmd("sm_thirdperson", Command_TP);
    RegConsoleCmd("sm_fp", Command_FP);
    RegConsoleCmd("sm_firstperson", Command_FP);

    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);

    LoadTranslations("thirdperson.phrases");

    g_hCookieTP = RegClientCookie("tp_toggle", "Thirdperson toggle state", CookieAccess_Protected);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i))
        {
            SDKHook(i, SDKHook_PostThink, OnPostThink);
            if (AreClientCookiesCached(i))
            {
                LoadThirdPersonState(i);
            }
        }
    }
}

public void OnPluginEnd()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && g_bThirdPerson[i])
        {
            g_bThirdPerson[i] = false;
            ApplyView(i);
        }
    }
}

public void OnEnabledChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (!convar.BoolValue)
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && g_bThirdPerson[i])
            {
                ForceFirstPerson(i);
            }
        }
    }
    else
    {
        for (int i = 1; i <= MaxClients; i++)
        {
            if (IsClientInGame(i) && g_bThirdPerson[i])
            {
                ApplyView(i);
            }
        }
    }
}

public void OnClientPutInServer(int client)
{
    g_bThirdPerson[client] = false;
    SDKHook(client, SDKHook_PostThink, OnPostThink);

    if (AreClientCookiesCached(client))
    {
        LoadThirdPersonState(client);
    }
}

public void OnClientCookiesCached(int client)
{
    if (IsClientInGame(client))
    {
        LoadThirdPersonState(client);
    }
}

public void OnClientDisconnect(int client)
{
    g_bThirdPerson[client] = false;
}

public void LoadThirdPersonState(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
        return;

    char sValue[4];
    GetClientCookie(client, g_hCookieTP, sValue, sizeof(sValue));

    g_bThirdPerson[client] = StrEqual(sValue, "1");

    if (g_cvEnabled.BoolValue)
    {
        ApplyView(client);
    }
}

public void OnClientPostAdminCheck(int client)
{
    if (g_cvEnabled.BoolValue && g_bThirdPerson[client])
    {
        ApplyView(client);
    }
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event, "userid"));
    if (client > 0 && IsClientInGame(client) && g_cvEnabled.BoolValue && g_bThirdPerson[client])
    {
        ApplyView(client);
    }
}

public Action Command_TP(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return Plugin_Handled;

    if (!g_cvEnabled.BoolValue)
    {
        CPrintToChat(client, "{default}[SM] Thirdperson is disabled in this gamemode.");
        return Plugin_Handled;
    }

    g_bThirdPerson[client] = true;
    ApplyView(client);

    if (AreClientCookiesCached(client))
    {
        SetClientCookie(client, g_hCookieTP, "1");
    }

    CPrintToChat(client, "%t", "ThirdpersonEnabled");
    return Plugin_Handled;
}

public Action Command_FP(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return Plugin_Handled;

    g_bThirdPerson[client] = false;
    ApplyView(client);

    if (AreClientCookiesCached(client))
    {
        SetClientCookie(client, g_hCookieTP, "0");
    }

    CPrintToChat(client, "%t", "FirstpersonEnabled");
    return Plugin_Handled;
}

void ForceFirstPerson(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    SetVariantInt(0);
    AcceptEntityInput(client, "SetForcedTauntCam");
    SetEntProp(client, Prop_Send, "m_bDrawViewmodel", 1);
}

void ApplyView(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client) || !IsPlayerAlive(client))
        return;

    bool tp = g_cvEnabled.BoolValue && g_bThirdPerson[client];
    int desired = tp ? 1 : 0;
    if (GetEntProp(client, Prop_Send, "m_nForceTauntCam") != desired)
    {
        SetVariantInt(desired);
        AcceptEntityInput(client, "SetForcedTauntCam");
    }
    int drawVm = tp ? 0 : 1;
    if (GetEntProp(client, Prop_Send, "m_bDrawViewmodel") != drawVm)
    {
        SetEntProp(client, Prop_Send, "m_bDrawViewmodel", drawVm);
    }
}

public void OnPostThink(int client)
{
    if (!g_cvEnabled.BoolValue || !g_bThirdPerson[client] || !IsClientInGame(client) || !IsPlayerAlive(client))
        return;

    if (GetEntProp(client, Prop_Send, "m_nForceTauntCam") != 1)
    {
        SetVariantInt(1);
        AcceptEntityInput(client, "SetForcedTauntCam");
    }
    if (GetEntProp(client, Prop_Send, "m_bDrawViewmodel") != 0)
    {
        SetEntProp(client, Prop_Send, "m_bDrawViewmodel", 0);
    }
}
