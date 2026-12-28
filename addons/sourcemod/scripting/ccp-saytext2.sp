#pragma newdecls required

#include <ccprocessor>

#define MAX_PARAMS 4

#define SZ(%0) %0, sizeof(%0)

public Plugin myinfo = 
{
    name        = "[CCP] SayText2 handler",
    author      = "nyood",
    description = "...",
    version     = "1.0.7",
    url         = "discord.gg/ChTyPUG"
};

UserMessageType umType;

ArrayList g_aThread;

static const char indent_def[][] = {"STP", "STA", "CN"};
static const char templates[][] = {"#Game_Chat_Team", "#Game_Chat_Public", "#Game_Chat_CUsername"};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{    
    umType = GetUserMessageType();
    HookUserMessage(GetUserMessageId("SayText2"), UserMessage_SayText2, true, SayText2_Completed);

    return APLRes_Success;
}

public void OnPluginStart() {
    g_aThread = new ArrayList(64, 0);
}

public Action UserMessage_SayText2(UserMsg msg_id, Handle msg, const int[] players, int playersNum, bool reliable, bool init) {

    if(!msg || playersNum < 1 || (IsClientSourceTV(players[0]) && playersNum == 1))
        return Plugin_Continue;

    StringMap mMap;
    if(!(mMap = ReadUserMessage(msg)))
        return Plugin_Handled;

    int sender;
    mMap.GetValue("ent_idx", sender);
    mMap.SetValue("recipients_size", playersNum);
    mMap.SetArray("recipients", players, playersNum, true);

    int chatType;
    mMap.GetValue("chatType", chatType);

    char szName[NAME_LENGTH];
    mMap.GetString("params[0]", szName, sizeof(szName));

    char szMessage[MESSAGE_LENGTH];
    mMap.GetString("params[1]", szMessage, sizeof(szMessage));
    
    ccp_replaceColors(szName, true);
    mMap.SetString("params[0]", szName, true);

    if(!ccp_SkipColors(indent_def[chatType], sender)) {
        ccp_replaceColors(szMessage, true);
        mMap.SetString("params[1]", szMessage, true);
    }
    
    g_aThread.Push(mMap);
    return Plugin_Handled;
}

public void SayText2_Completed(UserMsg msgid, bool send) {
    if(!send || !g_aThread.Length)
        return;

    StringMap mMessage;
    mMessage = view_as<StringMap>(g_aThread.Get(0));
    g_aThread.Erase(0);

    if(!mMessage)
        return;

    RequestFrame(OnNextFrame, mMessage);
}

public void OnNextFrame(StringMap mMessage) {

    int sender;
    mMessage.GetValue("ent_idx", sender);

    int recipients_size;
    mMessage.GetValue("recipients_size", recipients_size);

    int[] recipients = new int[recipients_size];
    mMessage.GetArray("recipients", recipients, recipients_size);
    
    char 
        params[MAX_PARAMS][MESSAGE_LENGTH], 
        szBuffer[MAX_LENGTH];

    for(int i; i < MAX_PARAMS; i++) {
        FormatEx(szBuffer, sizeof(szBuffer), "params[%i]", i);
        mMessage.GetString(szBuffer, params[i], sizeof(params[]));
    }

    int chatType;
    mMessage.GetValue("chatType", chatType);

    delete mMessage;

    bool senderValid = (sender > 0 && sender <= MaxClients && IsClientInGame(sender));
    int team = senderValid ? GetClientTeam(sender) : 1;
    bool alive = senderValid ? IsPlayerAlive(sender) : false;

    char szIndent[NAME_LENGTH];
    strcopy(SZ(szIndent), indent_def[chatType]);

    ArrayList data = new ArrayList(MAX_LENGTH, 0);
    for(int i = 0, id, j, s = (sender << 3|team << 1|view_as<int>(alive)); i < recipients_size; i++) {

        if(!IsClientInGame(recipients[i]))
            continue;
        
        if(IsFakeClient(recipients[i]) && !IsClientSourceTV(recipients[i]))
            continue;

        if((id = stock_NewMessage(
            data, sender, recipients[i], templates[chatType], params[1], SZ(szIndent))) == -1)
            continue;
        
        if(!szIndent[0]) {
            stock_EndMsg(data, id, sender, indent_def[chatType]);
            continue;
        }

        ccp_ChangeMode(recipients[i], "0");

        szBuffer = NULL_STRING;

        if(stock_RebuildMsg(
            data, id, s, recipients[i], szIndent, templates[chatType], 
            params[0], params[1], szBuffer) <= Proc_Change) {

            // Rendering the final result 
            stock_RenderEngineCtx(data, sender, recipients[i], MAX_PARAMS, SZ(szBuffer));

            ccp_replaceColors(szBuffer, false);

            bool bNeedsParams = (szBuffer[0] == '#' || StrContains(szBuffer, "%s1") != -1);

            // TF2 BitBuffer SayText2 has a hard 255-byte payload cap (2 header bytes + szBuffer + 4 params + null bytes).
            // Avoid duplicating params[] when szBuffer is already rendered, and UTF-8-safely clamp szBuffer so long
            // messages with colored tags are truncated cleanly instead of being silently dropped by the engine.
            if(!umType && !bNeedsParams) {
                TruncateSayText2Buffer(szBuffer, 244);
            }

            Handle uMessage;
            if((uMessage = StartMessageOne("SayText2", recipients[i], USERMSG_RELIABLE|USERMSG_BLOCKHOOKS)) != null) {
                j = 0;
                if(!umType) {
                    BfWriteByte(uMessage, sender);
                    BfWriteByte(uMessage, true);
                    BfWriteString(uMessage, szBuffer);
                    while(j < MAX_PARAMS) {
                        BfWriteString(uMessage, bNeedsParams ? params[j] : "");
                        j++;
                    }
                } else {
                    PbSetInt(uMessage, "ent_idx", sender);
                    PbSetBool(uMessage, "chat", true);
                    PbSetString(uMessage, "msg_name", szBuffer);
                    while(j < MAX_PARAMS) {
                        PbAddString(uMessage, "params", bNeedsParams ? params[j] : "");
                        j++;
                    }
                }
                
                EndMessage();
            }
        }

        ccp_ChangeMode(recipients[i]); 
        stock_EndMsg(data, id, sender, szIndent);
    }

    delete data;
}

StringMap ReadUserMessage(Handle msg) {
    StringMap params = new StringMap();

    int sender = (!umType) 
                    ? BfReadByte(msg) 
                    : PbReadInt(msg, "ent_idx");
    params.SetValue("ent_idx", sender);

    char szMsgName[MESSAGE_LENGTH];
    if(!umType) {
        BfReadString(msg, szMsgName, sizeof(szMsgName));
    } else {
        PbReadString(msg, "msg_name", szMsgName, sizeof(szMsgName));
    }

    if(!umType && !szMsgName[0])
        BfReadString(msg, szMsgName, sizeof(szMsgName));

    params.SetValue("chatType", 
        (StrContains(szMsgName, "_Name_Change", false) != -1) 
            ? 2
            : (StrContains(szMsgName, "_All", false) != -1) 
                ? 1 
                : 0, 
        true
    );

    char szParams[MAX_PARAMS][MESSAGE_LENGTH];
    int i;

    while(((!umType) ? BfGetNumBytesLeft(msg) > 1 : i < PbGetRepeatedFieldCount(msg, "params")) && i < MAX_PARAMS) {
        if(!umType) BfReadString(msg, szParams[i], sizeof(szParams[]));
        else PbReadString(msg, "params", szParams[i], sizeof(szParams[]), i);

        FormatEx(szMsgName, sizeof(szMsgName), "params[%i]", i);
        params.SetString(szMsgName, szParams[i], true);

        i++;
    }

    return params;
}

stock void TruncateSayText2Buffer(char[] buffer, int maxBytes) {
    int len = strlen(buffer);
    if(len <= maxBytes)
        return;

    int cut = maxBytes;

    // Back up past any trailing UTF-8 continuation bytes (10xxxxxx)
    while(cut > 0 && ((buffer[cut] & 0xC0) == 0x80)) {
        cut--;
    }

    // Avoid cutting inside a \x07RRGGBB (7 bytes) or \x08RRGGBBAA (9 bytes) color escape
    int scanStart = (cut > 9) ? (cut - 9) : 0;
    for(int p = scanStart; p < cut; p++) {
        if(buffer[p] == 0x07 && (p + 7) > cut) {
            cut = p;
            break;
        }
        if(buffer[p] == 0x08 && (p + 9) > cut) {
            cut = p;
            break;
        }
    }

    buffer[cut] = '\0';
}