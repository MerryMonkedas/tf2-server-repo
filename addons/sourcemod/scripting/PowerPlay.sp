#include <sourcemod>
#include <tf2>
#include <tf2_stocks>
#include <sdktools>

public Plugin myinfo = 
{
    name = "Power Play",
    author = "Meet The Troldier(ImComingForYou)",
    description = "Just PowerPlay lolololo",
    version = "2.3",
    url = "https://forums.alliedmods.net/member.php?u=496316"
};

bool bPowerPlayActive[MAXPLAYERS + 1];
bool bHasScreamedFire[MAXPLAYERS + 1];

public void OnPluginStart()
{
    RegAdminCmd("sm_pw", Command_PowerPlay, ADMFLAG_ROOT, "Toggle Ultimate PowerPlay");
    RegAdminCmd("sm_condump", Command_PowerPlay, ADMFLAG_ROOT, "Toggle Ultimate PowerPlay via condump");
    
    CreateTimer(1.0, Timer_MaintainFire, _, TIMER_REPEAT);
    
    AddNormalSoundHook(SoundHook);

    HookEvent("player_death", Event_PlayerReset);
    HookEvent("player_team", Event_PlayerReset);
    HookEvent("player_changeclass", Event_PlayerReset);
    HookEvent("teamplay_round_start", Event_RoundStart);
    HookEvent("post_inventory_application", Event_Inventory);
}

public void OnPluginEnd()
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && bPowerPlayActive[i])
        {
            bPowerPlayActive[i] = false;
            bHasScreamedFire[i] = false;
            
            if (IsPlayerAlive(i))
            {
                TF2_SetPlayerPowerPlay(i, false);
                RemoveUltimateEffects(i);
            }
        }
    }
}

public void OnMapStart()
{
    PrecacheSound("vo/taunt_laugh.wav", true);
}

public void OnClientDisconnect(int client)
{
    bPowerPlayActive[client] = false;
    bHasScreamedFire[client] = false;
}

public Action Event_Inventory(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    if (client > 0 && client <= MaxClients && IsClientInGame(client) && IsPlayerAlive(client))
    {
        if (bPowerPlayActive[client])
        {
            CreateTimer(0.1, Timer_InstantFire, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
        }
    }
    return Plugin_Continue;
}

public Action Timer_InstantFire(Handle timer, int userid)
{
    int client = GetClientOfUserId(userid);
    if (client > 0 && IsClientInGame(client) && IsPlayerAlive(client) && bPowerPlayActive[client])
    {
        if (!TF2_IsPlayerInCondition(client, TFCond_OnFire))
        {
            TF2_IgnitePlayer(client, client);
            TF2_AddCondition(client, TFCond_OnFire, -1.0);
        }
    }
    return Plugin_Continue;
}

public Action Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && bPowerPlayActive[i])
        {
            bPowerPlayActive[i] = false;
            bHasScreamedFire[i] = false;
            
            if (IsPlayerAlive(i))
            {
                TF2_SetPlayerPowerPlay(i, false);
                RemoveUltimateEffects(i);
            }
        }
    }
    return Plugin_Continue;
}

public Action Event_PlayerReset(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    
    if (client > 0 && client <= MaxClients && IsClientInGame(client))
    {
        if (bPowerPlayActive[client])
        {
            bPowerPlayActive[client] = false;
            bHasScreamedFire[client] = false;

            TF2_SetPlayerPowerPlay(client, false);
            RemoveUltimateEffects(client);
        }
    }
    return Plugin_Continue;
}

public Action Command_PowerPlay(int client, int args)
{
    if (client == 0 || !IsClientInGame(client) || !IsPlayerAlive(client)) 
        return Plugin_Handled;

    if (args == 0)
    {
        SetPowerPlay(client, !bPowerPlayActive[client]);
        return Plugin_Handled;
    }

    char arg1[32], arg2[32];
    GetCmdArg(1, arg1, sizeof(arg1));
    if (args >= 2)
    {
        GetCmdArg(2, arg2, sizeof(arg2));
    }

    if (StrEqual(arg1, "on", false))
    {
        if (StrEqual(arg2, "1", false))
        {
            SetTeamPowerPlay(client, true);
        }
        else
        {
            SetPowerPlay(client, true);
        }
    }
    else if (StrEqual(arg1, "off", false))
    {
        if (StrEqual(arg2, "1", false))
        {
            SetTeamPowerPlay(client, false);
        }
        else
        {
            SetPowerPlay(client, false);
        }
    }
    else if (StrEqual(arg1, "1", false))
    {
        SetTeamPowerPlay(client, !bPowerPlayActive[client]);
    }

    return Plugin_Handled;
}

void SetTeamPowerPlay(int client, bool enable)
{
    int team = GetClientTeam(client);
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == team)
        {
            SetPowerPlay(i, enable);
        }
    }
}

void SetPowerPlay(int target, bool bEnable)
{
    if (bEnable)
    {
        if (!bPowerPlayActive[target])
        {
            bPowerPlayActive[target] = true;
            bHasScreamedFire[target] = false;
            
            TF2_SetPlayerPowerPlay(target, true);
            ApplyUltimateEffects(target);
            
            if (!TF2_IsPlayerInCondition(target, TFCond_OnFire))
            {
                TF2_IgnitePlayer(target, target);
            }
            
            EmitSoundToAll("vo/taunt_laugh.wav", target);
        }
    }
    else
    {
        if (bPowerPlayActive[target])
        {
            bPowerPlayActive[target] = false;
            bHasScreamedFire[target] = false;
            
            TF2_SetPlayerPowerPlay(target, false);
            RemoveUltimateEffects(target);
        }
    }
}

public Action Timer_MaintainFire(Handle timer)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && IsPlayerAlive(i) && bPowerPlayActive[i])
        {
            if (!TF2_IsPlayerInCondition(i, TFCond_OnFire))
            {
                TF2_IgnitePlayer(i, i);
                TF2_AddCondition(i, TFCond_OnFire, -1.0);
            }
        }
    }
    return Plugin_Continue;
}

void ApplyUltimateEffects(int client)
{
    TF2_AddCondition(client, TFCond_OnFire, -1.0);
    TF2_AddCondition(client, TFCond_Ubercharged, -1.0);
    TF2_AddCondition(client, TFCond_MegaHeal, -1.0);
    TF2_AddCondition(client, TFCond_UberBulletResist, -1.0);
    TF2_AddCondition(client, TFCond_UberBlastResist, -1.0);
    TF2_AddCondition(client, TFCond_UberFireResist, -1.0);
    TF2_AddCondition(client, TFCond_CritOnFirstBlood, -1.0);
}

void RemoveUltimateEffects(int client)
{
    TF2_RemoveCondition(client, TFCond_OnFire);
    TF2_RemoveCondition(client, TFCond_Ubercharged);
    TF2_RemoveCondition(client, TFCond_MegaHeal);
    TF2_RemoveCondition(client, TFCond_UberBulletResist);
    TF2_RemoveCondition(client, TFCond_UberBlastResist);
    TF2_RemoveCondition(client, TFCond_UberFireResist);
    TF2_RemoveCondition(client, TFCond_CritOnFirstBlood);
    
    ExtinguishEntity(client);
}

public Action SoundHook(int clients[64], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags)
{
    if (entity > 0 && entity <= MaxClients && bPowerPlayActive[entity])
    {
        if (StrContains(sample, "invulnerable", false) != -1 || 
            StrContains(sample, "uber", false) != -1 ||
            StrContains(sample, "charge", false) != -1)
        {
            return Plugin_Handled;
        }

        if (StrContains(sample, "burning", false) != -1)
        {
            if (!bHasScreamedFire[entity])
            {
                bHasScreamedFire[entity] = true;
                return Plugin_Continue; 
            }
            return Plugin_Handled; 
        }

        if (StrContains(sample, "pain", false) != -1 || 
            StrContains(sample, "crit_death", false) != -1)
        {
            return Plugin_Handled;
        }
    }
    return Plugin_Continue;
}