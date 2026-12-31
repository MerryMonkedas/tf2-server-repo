// =========================================================================
// [AU] The Forge — Web Cosmetic Studio Bridge (!link / !studio)
// Exports live items_game.txt hat catalog + handles 1-click live equips from docs/studio.html
// =========================================================================

#define STUDIO_TAG "\x0700E5FF[Cosmetic Studio]\x01"
#define STUDIO_URL "https://merrymonkedas.github.io/tf2-server-repo/studio.html"

char g_sStudioCode[MAXPLAYERS + 1][12];
int g_iStudioCodeExpires[MAXPLAYERS + 1];
bool g_bStudioCatalogExported = false;
Handle g_hStudioPollTimer = null;

void WebStudio_OnPluginStart()
{
	RegConsoleCmd("sm_link", Command_WebStudioLink, "Get a 6-digit code to connect the Web Cosmetic Studio to your live TF2 character");
	RegConsoleCmd("sm_studio", Command_WebStudioLink, "Get a 6-digit code for the Web Cosmetic Studio");

	char studioDir[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, studioDir, sizeof(studioDir), "data/forge_studio");
	if (!DirExists(studioDir))
		CreateDirectory(studioDir, 511);

	for (int i = 1; i <= MAXPLAYERS; i++)
	{
		g_sStudioCode[i][0] = '\0';
		g_iStudioCodeExpires[i] = 0;
	}

	g_hStudioPollTimer = CreateTimer(0.50, Timer_WebStudioPoll, _, TIMER_REPEAT);
}

void WebStudio_OnPluginEnd()
{
	delete g_hStudioPollTimer;
}

void WebStudio_OnClientDisconnect(int client)
{
	if (client > 0 && client <= MaxClients && g_sStudioCode[client][0] != '\0')
	{
		g_sStudioCode[client][0] = '\0';
		g_iStudioCodeExpires[client] = 0;
		WebStudio_WriteLinksFile();
	}
}

static void WebStudio_EscapeJson(const char[] src, char[] dst, int maxlen)
{
	int out = 0;
	for (int i = 0; src[i] != '\0' && out < maxlen - 2; i++)
	{
		char c = src[i];
		if (c == '"' || c == '\\')
		{
			if (out + 2 >= maxlen) break;
			dst[out++] = '\\';
			dst[out++] = c;
		}
		else if (c >= 32)
		{
			dst[out++] = c;
		}
	}
	dst[out] = '\0';
}

static void WebStudio_GetItemRegion(int defIndex, char[] outRegion, int maxlen)
{
	char raw[48];
	if (TF2Econ_GetItemDefinitionString(defIndex, "equip_region", raw, sizeof(raw)) && raw[0] != '\0')
	{
		strcopy(outRegion, maxlen, raw);
		return;
	}
	// Check multi-region subkeys for common slots
	static const char checkRegions[][] = {
		"hat", "whole_head", "glasses", "lenses", "face", "beard",
		"shirt", "neck", "necklace", "arms", "sleeves", "back",
		"left_shoulder", "right_shoulder", "pants", "feet", "belt_misc", "grenades"
	};
	char key[64], val[16];
	for (int i = 0; i < sizeof(checkRegions); i++)
	{
		FormatEx(key, sizeof(key), "equip_regions/%s", checkRegions[i]);
		if (TF2Econ_GetItemDefinitionString(defIndex, key, val, sizeof(val)) && val[0] != '\0')
		{
			strcopy(outRegion, maxlen, checkRegions[i]);
			return;
		}
	}
	strcopy(outRegion, maxlen, "hat");
}

void WebStudio_ExportCatalogIfReady()
{
	if (g_bStudioCatalogExported || !g_bCatalogReady || g_aAnyHatCatalog == null)
		return;

	g_bStudioCatalogExported = true;
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/forge_studio/hats_catalog.json");

	File f = OpenFile(path, "w");
	if (f == null)
		return;

	f.WriteString("[", false);
	int count = g_aAnyHatCatalog.Length;
	AnyHatInfo info;
	char safeName[128], region[32];

	for (int i = 0; i < count; i++)
	{
		g_aAnyHatCatalog.GetArray(i, info);
		WebStudio_EscapeJson(info.name, safeName, sizeof(safeName));
		WebStudio_GetItemRegion(info.defIndex, region, sizeof(region));
		f.WriteString(i == 0 ? "" : ",", false);
		char entry[224];
		FormatEx(entry, sizeof(entry), "{\"id\":%d,\"c\":%d,\"r\":\"%s\",\"n\":\"%s\"}", info.defIndex, info.classMask, region, safeName);
		f.WriteString(entry, false);
	}
	f.WriteString("]", false);
	delete f;
}

void WebStudio_WriteLinksFile()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/forge_studio/links.json");

	File f = OpenFile(path, "w");
	if (f == null)
		return;

	int now = GetTime();
	f.WriteString("{", false);
	bool first = true;

	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (g_sStudioCode[i][0] == '\0' || g_iStudioCodeExpires[i] < now)
			continue;

		char steamId[32], name[64], safeName[128];
		if (!GetClientAuthId(i, AuthId_Steam2, steamId, sizeof(steamId)))
			continue;
		GetClientName(i, name, sizeof(name));
		WebStudio_EscapeJson(name, safeName, sizeof(safeName));

		int cls = TF2_GetPlayerClassInt(i);
		if (cls < 1 || cls > MAX_CLASSES) cls = 1;

		char entry[256];
		FormatEx(entry, sizeof(entry), "%s\"%s\":{\"steamid\":\"%s\",\"name\":\"%s\",\"class\":%d}",
			first ? "" : ",", g_sStudioCode[i], steamId, safeName, cls);
		f.WriteString(entry, false);
		first = false;
	}

	f.WriteString("}", false);
	delete f;
}

public Action Command_WebStudioLink(int client, int args)
{
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
		return Plugin_Handled;

	if (g_bCosmeticsModeBlocked)
	{
		PrintToChat(client, "%s Cosmetic customization is disabled in this gamemode.", STUDIO_TAG);
		return Plugin_Handled;
	}

	int codeNum = GetRandomInt(100000, 999999);
	FormatEx(g_sStudioCode[client], sizeof(g_sStudioCode[]), "%d", codeNum);
	g_iStudioCodeExpires[client] = GetTime() + 1800; // 30 minutes
	WebStudio_WriteLinksFile();

	PrintToChat(client, "%s Your 30-min Link Code: \x0755FF55%s\x01", STUDIO_TAG, g_sStudioCode[client]);
	PrintToChat(client, "%s Open \x03%s\x01, enter your code, and click \x07FFD700Equip Live\x01!", STUDIO_TAG, STUDIO_URL);
	PrintToConsole(client, "[Cosmetic Studio] Link Code: %s | URL: %s", g_sStudioCode[client], STUDIO_URL);
	return Plugin_Handled;
}

static int WebStudio_FindClientBySteam2(const char[] steamId)
{
	char cid[32];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
			continue;
		if (GetClientAuthId(i, AuthId_Steam2, cid, sizeof(cid)) && StrEqual(cid, steamId, false))
			return i;
	}
	return -1;
}

public Action Timer_WebStudioPoll(Handle timer)
{
	if (!g_bStudioCatalogExported && g_bCatalogReady)
		WebStudio_ExportCatalogIfReady();

	char qPath[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, qPath, sizeof(qPath), "data/forge_studio/equip.queue");
	if (!FileExists(qPath))
		return Plugin_Continue;

	File f = OpenFile(qPath, "r");
	if (f == null)
		return Plugin_Continue;

	ArrayList lines = new ArrayList(ByteCountToCells(320));
	char line[320];
	while (!f.EndOfFile() && f.ReadLine(line, sizeof(line)))
	{
		TrimString(line);
		if (line[0] != '\0')
			lines.PushString(line);
	}
	delete f;
	DeleteFile(qPath);

	for (int i = 0; i < lines.Length; i++)
	{
		lines.GetString(i, line, sizeof(line));
		WebStudio_ProcessEquipLine(line);
	}
	delete lines;
	return Plugin_Continue;
}

static void WebStudio_ProcessEquipLine(const char[] line)
{
	// Format: <steam2>|<classId>|<def0>,<unusual0>,<p1_0>,<p2_0>|<def1>,<unusual1>,<p1_1>,<p2_1>|<def2>,<unusual2>,<p1_2>,<p2_2>
	char parts[5][64];
	int count = ExplodeString(line, "|", parts, sizeof(parts), sizeof(parts[]));
	if (count < 5)
		return;

	int client = WebStudio_FindClientBySteam2(parts[0]);
	if (client <= 0 || g_bCosmeticsModeBlocked)
		return;

	int cls = StringToInt(parts[1]);
	if (cls < 1 || cls > MAX_CLASSES)
		cls = TF2_GetPlayerClassInt(client);
	if (cls < 1 || cls > MAX_CLASSES)
		return;

	// Collect any currently worn Steam cosmetics on this class so AnyHat cleanly replaces them
	// instead of stacking Web Studio hats on top of existing Steam cosmetics!
	int existingOrig[MAX_ANYHAT_SLOTS];
	for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
		existingOrig[s] = g_iAnyHatOrigDef[client][cls][s];

	if (TF2_GetPlayerClassInt(client) == cls)
	{
		int found = 0;
		int w = -1;
		while ((w = FindEntityByClassname(w, "tf_wearable")) != -1 && found < MAX_ANYHAT_SLOTS)
		{
			if (GetEntPropEnt(w, Prop_Send, "m_hOwnerEntity") != client)
				continue;
			int wDef = GetEntProp(w, Prop_Send, "m_iItemDefinitionIndex");
			if (TF2ItemPlugin_IsCosmeticWearableWeapon(wDef))
				continue;

			// Skip wearables that we spawned ourselves as AnyHats
			bool isSpawned = false;
			for (int k = 0; k < MAX_ANYHAT_SLOTS; k++)
			{
				if (g_iAnyHatEntRef[client][k] != INVALID_ENT_REFERENCE && EntRefToEntIndex(g_iAnyHatEntRef[client][k]) == w)
				{
					isSpawned = true;
					break;
				}
			}
			if (isSpawned)
				continue;

			// Fill the next slot that doesn't already track an original Steam cosmetic
			while (found < MAX_ANYHAT_SLOTS && existingOrig[found] > 0)
				found++;
			if (found < MAX_ANYHAT_SLOTS)
				existingOrig[found++] = wDef;
		}
	}

	for (int s = 0; s < MAX_ANYHAT_SLOTS; s++)
	{
		char vals[4][24];
		int vCount = ExplodeString(parts[2 + s], ",", vals, sizeof(vals), sizeof(vals[]));
		if (vCount < 4)
			continue;

		int defIdx  = StringToInt(vals[0]);
		int unusual = StringToInt(vals[1]);
		int paint1  = StringToInt(vals[2]);
		int paint2  = StringToInt(vals[3]);

		g_inventories[client][cls][s].Reset(true);
		g_iAnyHatDef[client][cls][s] = (defIdx > 0) ? defIdx : -1;
		g_iAnyHatOrigDef[client][cls][s] = (defIdx > 0 && existingOrig[s] > 0) ? existingOrig[s] : -1;

		if (defIdx > 0)
		{
			g_inventories[client][cls][s].client = client;
			g_inventories[client][cls][s].class = cls;
			g_inventories[client][cls][s].slotId = s;
			g_inventories[client][cls][s].isActiveOverride = true;
			g_inventories[client][cls][s].itemDefIndex = defIdx;

			if (unusual > 0)
				g_inventories[client][cls][s].unusualEffect = unusual;

			if (paint1 > 0)
			{
				g_inventories[client][cls][s].paint.isActiveOverride = true;
				g_inventories[client][cls][s].paint.paintIndex = 0;
				g_inventories[client][cls][s].paint.paintColor1 = paint1;
				g_inventories[client][cls][s].paint.paintColor2 = (paint2 > 0) ? paint2 : paint1;
			}
		}
	}

	AnyHat_SaveClassCookie(client, cls);
	g_bCosmeticPrefsLoaded[client] = true;
	TF2ItemPlugin_SQL_SavePlayerPreferences(client, true);

	if (TF2_GetPlayerClassInt(client) == cls)
		TF2ItemPlugin_Cosmetics_RegenerateLoadout(client, false);

	PrintToChat(client, "%s Synced your Web Cosmetic Studio loadout live onto your character!", STUDIO_TAG);
}
