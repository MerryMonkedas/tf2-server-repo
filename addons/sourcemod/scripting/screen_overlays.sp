#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#define PLUGIN_VERSION "1.0.0"
#define OVERLAY_TAG "\x0700D4FF[Visor]\x01"

enum struct OverlayOption
{
	char label[48];
	char material[96];
}

// 100% stock TF2 VMT overlays (Zero FastDL)
static const char g_sOverlayLabels[][] =
{
	"Off (Clear Overlay)",
	"Tactical / CCTV Visor",
	"Stealth Night-Ops",
	"Speed Lines (Great for Surf!)",
	"Underwater Distortion",
	"Trippy Void Warp",
	"Psychedelic Portal",
	"Uber Red Glow",
	"Uber Blue Glow",
	"Fire Rim"
};

static const char g_sOverlayMaterials[][] =
{
	"",
	"effects/combine_binocoverlay",
	"effects/stealth_overlay",
	"effects/dodge_overlay",
	"effects/water_warp01",
	"effects/tp_eyefx/tpeye2",
	"effects/tp_eyefx/tpeye3",
	"effects/invuln_overlay_red",
	"effects/invuln_overlay_blue",
	"effects/fire_overlay"
};

int g_iPlayerOverlay[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "TF2 Per-Player Screen Overlays (VScript)",
	author = "Monkedas Server",
	description = "Cosmetic per-player stock TF2 screen overlays via VScript SetScriptOverlayMaterial (!visor / !overlay)",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNative("Overlay_RestorePersonal", Native_RestorePersonal);
	RegPluginLibrary("screen_overlays");
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("sm_screen_overlays_version", PLUGIN_VERSION, "Screen Overlays version", FCVAR_SPONLY | FCVAR_NOTIFY | FCVAR_DONTRECORD);

	RegConsoleCmd("sm_visor", Command_VisorMenu, "Choose a cosmetic screen overlay (!visor / !overlay)");
	RegConsoleCmd("sm_overlay", Command_VisorMenu, "Choose a cosmetic screen overlay (!visor / !overlay)");
	RegConsoleCmd("sm_overlays", Command_VisorMenu, "Choose a cosmetic screen overlay (!visor / !overlay)");

	HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);

	for (int i = 1; i <= MaxClients; i++)
		g_iPlayerOverlay[i] = 0;
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && g_iPlayerOverlay[i] != 0)
			ApplyVScriptOverlay(i, "");
	}
}

public void OnClientPutInServer(int client)
{
	g_iPlayerOverlay[client] = 0;
}

public void OnClientDisconnect(int client)
{
	g_iPlayerOverlay[client] = 0;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	if (g_iPlayerOverlay[client] > 0 && g_iPlayerOverlay[client] < sizeof(g_sOverlayMaterials))
	{
		// Small 1-frame delay so spawn reset doesn't clear it
		RequestFrame(Frame_ReapplyOverlay, GetClientUserId(client));
	}
}

public void Frame_ReapplyOverlay(int userid)
{
	int client = GetClientOfUserId(userid);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	int idx = g_iPlayerOverlay[client];
	if (idx > 0 && idx < sizeof(g_sOverlayMaterials))
		ApplyVScriptOverlay(client, g_sOverlayMaterials[idx]);
}

public int Native_RestorePersonal(Handle plugin, int numParams)
{
	int client = GetNativeCell(1);
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return 0;

	int idx = g_iPlayerOverlay[client];
	if (idx > 0 && idx < sizeof(g_sOverlayMaterials))
		ApplyVScriptOverlay(client, g_sOverlayMaterials[idx]);
	else
		ApplyVScriptOverlay(client, "");

	return 1;
}

void ApplyVScriptOverlay(int client, const char[] material)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return;

	char script[160];
	FormatEx(script, sizeof(script), "self.SetScriptOverlayMaterial(\"%s\")", material);
	SetVariantString(script);
	AcceptEntityInput(client, "RunScriptCode");
}

public Action Command_VisorMenu(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
		return Plugin_Handled;

	if (args >= 1)
	{
		char arg[32];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrEqual(arg, "off", false) || StrEqual(arg, "clear", false) || StrEqual(arg, "0", false))
		{
			g_iPlayerOverlay[client] = 0;
			ApplyVScriptOverlay(client, "");
			PrintToChat(client, "%s Cleared your screen overlay.", OVERLAY_TAG);
			return Plugin_Handled;
		}
	}

	ShowVisorMenu(client);
	return Plugin_Handled;
}

void ShowVisorMenu(int client)
{
	Menu menu = new Menu(Handler_VisorMenu);
	int current = g_iPlayerOverlay[client];
	menu.SetTitle("Screen Overlays (!visor)\nCurrent: %s\n ", g_sOverlayLabels[current]);

	char idxStr[8], display[64];
	for (int i = 0; i < sizeof(g_sOverlayLabels); i++)
	{
		IntToString(i, idxStr, sizeof(idxStr));
		if (i == current)
			FormatEx(display, sizeof(display), "%s [Active]", g_sOverlayLabels[i]);
		else
			strcopy(display, sizeof(display), g_sOverlayLabels[i]);

		menu.AddItem(idxStr, display);
	}

	menu.ExitButton = true;
	menu.Display(client, 30);
}

public int Handler_VisorMenu(Menu menu, MenuAction action, int client, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
		return 0;
	}

	if (action != MenuAction_Select || !IsClientInGame(client))
		return 0;

	char info[8];
	menu.GetItem(param2, info, sizeof(info));
	int idx = StringToInt(info);
	if (idx < 0 || idx >= sizeof(g_sOverlayMaterials))
		return 0;

	g_iPlayerOverlay[client] = idx;
	ApplyVScriptOverlay(client, g_sOverlayMaterials[idx]);

	if (idx == 0)
		PrintToChat(client, "%s Cleared your screen overlay.", OVERLAY_TAG);
	else
		PrintToChat(client, "%s Equipped \x07FFCC00%s\x01! Type \x07FFCC00!visor off\x01 anytime to clear.", OVERLAY_TAG, g_sOverlayLabels[idx]);

	ShowVisorMenu(client);
	return 0;
}
