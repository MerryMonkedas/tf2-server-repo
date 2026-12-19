#if defined _server_styles_included
 #endinput
#endif
#define _server_styles_included

#include <sourcemod>
#include <tf2_stocks>

// TF2 SayText2 hard buffer is ~254 bytes total; keep formatted segments safely under it
#define STYLES_MAX_CHAT_BYTES 240
#define STYLES_HEX_LEN        7   // "RRGGBB\0"

enum StyleMode
{
	StyleMode_Default = 0,
	StyleMode_SolidHex,
	StyleMode_AlternatingChar,
	StyleMode_AlternatingWord,
	StyleMode_Rainbow,
	StyleMode_Gradient
};

enum struct StylePreset
{
	char name[32];
	StyleMode mode;
	char hexA[STYLES_HEX_LEN];
	char hexB[STYLES_HEX_LEN];
}

// Built-in named color palette (no leading '#')
static const char g_sStyleColorNames[][] =
{
	"Forest Green",
	"Crimson",
	"Ocean Blue",
	"Gold",
	"Violet",
	"Cyan",
	"Coral",
	"Mint",
	"Hot Pink",
	"Silver"
};

static const char g_sStyleColorHex[][] =
{
	"228B22",
	"DC143C",
	"1E90FF",
	"FFD700",
	"9B30FF",
	"00FFFF",
	"FF7F50",
	"98FF98",
	"FF69B4",
	"C0C0C0"
};

// Classic 6-step rainbow loop
static const char g_sStyleRainbowHex[][] =
{
	"FF4D4D", // Red
	"FFA64D", // Orange
	"FFFF4D", // Yellow
	"4DFF4D", // Green
	"4DA6FF", // Blue
	"B84DFF"  // Violet
};

// -----------------------------------------------------------------------------
// Validation & Hex/RGB Helpers
// -----------------------------------------------------------------------------

stock int Style_GetPaletteCount()
{
	return sizeof(g_sStyleColorNames);
}

stock bool Style_GetPaletteEntry(int index, char[] nameOut, int nameLen, char[] hexOut, int hexLen)
{
	if (index < 0 || index >= sizeof(g_sStyleColorNames))
	{
		return false;
	}
	strcopy(nameOut, nameLen, g_sStyleColorNames[index]);
	strcopy(hexOut, hexLen, g_sStyleColorHex[index]);
	return true;
}

stock bool Style_IsValidHex(const char[] hex)
{
	if (strlen(hex) != 6)
	{
		return false;
	}
	for (int i = 0; i < 6; i++)
	{
		char c = hex[i];
		bool isDigit = (c >= '0' && c <= '9');
		bool isUpper = (c >= 'A' && c <= 'F');
		bool isLower = (c >= 'a' && c <= 'f');
		if (!isDigit && !isUpper && !isLower)
		{
			return false;
		}
	}
	return true;
}

stock void Style_SanitizeHex(const char[] input, char[] out, int maxlen, const char[] fallback = "FFFFFF")
{
	char clean[16];
	int pos = (input[0] == '#') ? 1 : 0;
	strcopy(clean, sizeof(clean), input[pos]);
	TrimString(clean);

	if (Style_IsValidHex(clean))
	{
		strcopy(out, maxlen, clean);
	}
	else
	{
		strcopy(out, maxlen, fallback);
	}
}

stock int Style_HexNibble(char c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	return 0;
}

stock void Style_HexToRGB(const char[] hex, int rgb[3])
{
	char safe[STYLES_HEX_LEN];
	Style_SanitizeHex(hex, safe, sizeof(safe));
	rgb[0] = (Style_HexNibble(safe[0]) << 4) | Style_HexNibble(safe[1]);
	rgb[1] = (Style_HexNibble(safe[2]) << 4) | Style_HexNibble(safe[3]);
	rgb[2] = (Style_HexNibble(safe[4]) << 4) | Style_HexNibble(safe[5]);
}

stock void Style_RGBToHex(const int rgb[3], char[] out, int maxlen)
{
	int r = (rgb[0] < 0) ? 0 : (rgb[0] > 255 ? 255 : rgb[0]);
	int g = (rgb[1] < 0) ? 0 : (rgb[1] > 255 ? 255 : rgb[1]);
	int b = (rgb[2] < 0) ? 0 : (rgb[2] > 255 ? 255 : rgb[2]);
	FormatEx(out, maxlen, "%02X%02X%02X", r, g, b);
}

// -----------------------------------------------------------------------------
// UTF-8 Safe Character Stepping
// -----------------------------------------------------------------------------

stock int Style_UTF8CharLen(const char[] str, int index)
{
	int c = str[index] & 0xFF;
	if (c == 0) return 0;
	if (c < 0x80) return 1;
	if ((c & 0xE0) == 0xC0) return 2;
	if ((c & 0xF0) == 0xE0) return 3;
	if ((c & 0xF8) == 0xF0) return 4;
	return 1;
}

stock int Style_CountVisibleChars(const char[] text)
{
	int count = 0;
	int len = strlen(text);
	int i = 0;
	while (i < len)
	{
		int clen = Style_UTF8CharLen(text, i);
		if (clen <= 0) break;
		if (text[i] != ' ' && text[i] != '\t')
		{
			count++;
		}
		i += clen;
	}
	return count;
}

// -----------------------------------------------------------------------------
// Text Formatters
// -----------------------------------------------------------------------------

stock void Style_ApplyHex(const char[] hex, const char[] text, char[] out, int maxlen)
{
	char safeHex[STYLES_HEX_LEN];
	Style_SanitizeHex(hex, safeHex, sizeof(safeHex));
	FormatEx(out, maxlen, "\x07%s%s\x01", safeHex, text);
}

stock void Style_ApplyAlternating(const char[] hexA, const char[] hexB, const char[] text, char[] out, int maxlen, bool perWord = false)
{
	char safeA[STYLES_HEX_LEN], safeB[STYLES_HEX_LEN];
	Style_SanitizeHex(hexA, safeA, sizeof(safeA), "FFFFFF");
	Style_SanitizeHex(hexB, safeB, sizeof(safeB), "CCCCCC");

	out[0] = '\0';
	int outPos = 0;
	int len = strlen(text);
	int i = 0;
	int toggle = 0;
	bool inWord = false;

	while (i < len && outPos < maxlen - 10)
	{
		int clen = Style_UTF8CharLen(text, i);
		if (clen <= 0 || i + clen > len) break;

		bool isSpace = (text[i] == ' ' || text[i] == '\t');
		if (isSpace)
		{
			if (outPos + clen >= maxlen - 2) break;
			for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
			inWord = false;
			i += clen;
			continue;
		}

		bool emitColor = perWord ? (!inWord) : true;
		if (emitColor)
		{
			if (outPos + 7 + clen + 2 >= maxlen) break;
			out[outPos++] = '\x07';
			if ((toggle & 1) == 0)
			{
				for (int h = 0; h < 6; h++) out[outPos++] = safeA[h];
			}
			else
			{
				for (int h = 0; h < 6; h++) out[outPos++] = safeB[h];
			}
			toggle++;
			inWord = true;
		}
		else if (outPos + clen + 2 >= maxlen)
		{
			break;
		}

		for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
		i += clen;
	}

	if (outPos < maxlen - 1)
	{
		out[outPos++] = '\x01';
	}
	out[outPos] = '\0';
}

stock void Style_ApplyRainbow(const char[] text, char[] out, int maxlen)
{
	out[0] = '\0';
	int outPos = 0;
	int len = strlen(text);
	int i = 0;
	int step = 0;
	int numColors = sizeof(g_sStyleRainbowHex);

	while (i < len && outPos < maxlen - 10)
	{
		int clen = Style_UTF8CharLen(text, i);
		if (clen <= 0 || i + clen > len) break;

		if (text[i] == ' ' || text[i] == '\t')
		{
			if (outPos + clen >= maxlen - 2) break;
			for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
			i += clen;
			continue;
		}

		if (outPos + 7 + clen + 2 >= maxlen) break;
		out[outPos++] = '\x07';
		int cIdx = step % numColors;
		for (int h = 0; h < 6; h++) out[outPos++] = g_sStyleRainbowHex[cIdx][h];
		step++;

		for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
		i += clen;
	}

	if (outPos < maxlen - 1)
	{
		out[outPos++] = '\x01';
	}
	out[outPos] = '\0';
}

stock void Style_ApplyGradient(const char[] startHex, const char[] endHex, const char[] text, char[] out, int maxlen)
{
	int rgbA[3], rgbB[3], cur[3];
	Style_HexToRGB(startHex, rgbA);
	Style_HexToRGB(endHex, rgbB);

	int visible = Style_CountVisibleChars(text);
	if (visible <= 1)
	{
		Style_ApplyHex(startHex, text, out, maxlen);
		return;
	}

	out[0] = '\0';
	int outPos = 0;
	int len = strlen(text);
	int i = 0;
	int step = 0;
	char stepHex[STYLES_HEX_LEN];

	while (i < len && outPos < maxlen - 10)
	{
		int clen = Style_UTF8CharLen(text, i);
		if (clen <= 0 || i + clen > len) break;

		if (text[i] == ' ' || text[i] == '\t')
		{
			if (outPos + clen >= maxlen - 2) break;
			for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
			i += clen;
			continue;
		}

		float t = float(step) / float(visible - 1);
		cur[0] = RoundToNearest(float(rgbA[0]) + (float(rgbB[0] - rgbA[0]) * t));
		cur[1] = RoundToNearest(float(rgbA[1]) + (float(rgbB[1] - rgbA[1]) * t));
		cur[2] = RoundToNearest(float(rgbA[2]) + (float(rgbB[2] - rgbA[2]) * t));
		Style_RGBToHex(cur, stepHex, sizeof(stepHex));

		if (outPos + 7 + clen + 2 >= maxlen) break;
		out[outPos++] = '\x07';
		for (int h = 0; h < 6; h++) out[outPos++] = stepHex[h];
		step++;

		for (int k = 0; k < clen; k++) out[outPos++] = text[i + k];
		i += clen;
	}

	if (outPos < maxlen - 1)
	{
		out[outPos++] = '\x01';
	}
	out[outPos] = '\0';
}

stock void Style_ApplyPreset(const StylePreset preset, const char[] text, char[] out, int maxlen)
{
	switch (preset.mode)
	{
		case StyleMode_SolidHex:
			Style_ApplyHex(preset.hexA, text, out, maxlen);
		case StyleMode_AlternatingChar:
			Style_ApplyAlternating(preset.hexA, preset.hexB, text, out, maxlen, false);
		case StyleMode_AlternatingWord:
			Style_ApplyAlternating(preset.hexA, preset.hexB, text, out, maxlen, true);
		case StyleMode_Rainbow:
			Style_ApplyRainbow(text, out, maxlen);
		case StyleMode_Gradient:
			Style_ApplyGradient(preset.hexA, preset.hexB, text, out, maxlen);
		default:
			strcopy(out, maxlen, text);
	}
}

// -----------------------------------------------------------------------------
// Dynamic Mode / Team / Role Tag Builder
// Allowed modes ONLY: Prop Hunt, Deathrun, VSH, Jailbreak
// -----------------------------------------------------------------------------

stock void Style_GetModeRoleTag(int client, const char[] activeMode, char[] out, int maxlen, bool isWarden = false, bool isRebel = false)
{
	out[0] = '\0';
	if (client <= 0 || client > MaxClients || !IsClientInGame(client))
	{
		return;
	}

	TFTeam team = TF2_GetClientTeam(client);

	if (StrEqual(activeMode, "prophunt", false) || StrEqual(activeMode, "ph", false))
	{
		if (team == TFTeam_Red)       strcopy(out, maxlen, "\x07FFA500[PROP]\x01");
		else if (team == TFTeam_Blue) strcopy(out, maxlen, "\x073399FF[HUNTER]\x01");
	}
	else if (StrEqual(activeMode, "deathrun", false) || StrEqual(activeMode, "dr", false))
	{
		if (team == TFTeam_Red)       strcopy(out, maxlen, "\x07FF4D4D[RUNNER]\x01");
		else if (team == TFTeam_Blue) strcopy(out, maxlen, "\x079B30FF[ACTIVATOR]\x01");
	}
	else if (StrEqual(activeMode, "vsh", false) || StrEqual(activeMode, "ff2", false))
	{
		if (team == TFTeam_Blue)      strcopy(out, maxlen, "\x073399FF[HALE]\x01");
		else if (team == TFTeam_Red)  strcopy(out, maxlen, "\x07FF4D4D[MERC]\x01");
	}
	else if (StrEqual(activeMode, "jailbreak", false) || StrEqual(activeMode, "jb", false))
	{
		if (isWarden)                 strcopy(out, maxlen, "\x0700FFFF[WARDEN]\x01");
		else if (isRebel)             strcopy(out, maxlen, "\x07FF2222[REBEL]\x01");
		else if (team == TFTeam_Red)  strcopy(out, maxlen, "\x07FF6666[PRISONER]\x01");
		else if (team == TFTeam_Blue) strcopy(out, maxlen, "\x073399FF[GUARD]\x01");
	}
}

stock void Style_FormatChatLine(const char[] vipTag, const char[] roleTag, const char[] styledName, const char[] styledMsg, char[] out, int maxlen)
{
	int cap = (maxlen > STYLES_MAX_CHAT_BYTES) ? STYLES_MAX_CHAT_BYTES : maxlen;
	out[0] = '\0';

	if (vipTag[0] != '\0')
	{
		StrCat(out, cap, vipTag);
		StrCat(out, cap, " ");
	}
	if (roleTag[0] != '\0')
	{
		StrCat(out, cap, roleTag);
		StrCat(out, cap, " ");
	}

	StrCat(out, cap, styledName);
	StrCat(out, cap, "\x01: ");
	StrCat(out, cap, styledMsg);
}
