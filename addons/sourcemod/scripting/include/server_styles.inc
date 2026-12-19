#if defined _server_styles_included
 #endinput
#endif
#define _server_styles_included

#define STYLES_HEX_LEN 8
#define STYLES_MAX_CHAT_BYTES 256
#define STYLES_FAMILY_COUNT 10
#define STYLES_PALETTE_COUNT 100

enum StyleMode
{
	StyleMode_Default = 0,
	StyleMode_SolidHex = 1
};

enum struct StylePreset
{
	char name[32];
	StyleMode mode;
	char hexA[STYLES_HEX_LEN];
	char hexB[STYLES_HEX_LEN];
}

stock const char g_sStyleFamilies[STYLES_FAMILY_COUNT][] =
{
	"Reds & Crimsons",
	"Oranges & Corals",
	"Yellows & Golds",
	"Greens & Limes",
	"Teals & Aquas",
	"Blues & Skies",
	"Indigos & Purples",
	"Pinks & Magentas",
	"Browns & Earth",
	"Monochrome & Metals"
};

stock const char g_sPaletteNames[STYLES_PALETTE_COUNT][] =
{
	// 0: Reds & Crimsons (10)
	"Crimson", "Scarlet", "Ruby", "Cherry", "Blood Red",
	"Brick", "Carmine", "Fire Engine", "Garnet", "Rose Red",
	// 1: Oranges & Corals (10)
	"Coral", "Sunset", "Tangerine", "Amber", "Apricot",
	"Peach", "Terracotta", "Burnt Orange", "Mango", "Salmon",
	// 2: Yellows & Golds (10)
	"Gold", "Honey", "Lemon", "Canary", "Mustard",
	"Sunbeam", "Buttercup", "Saffron", "Cream", "Marigold",
	// 3: Greens & Limes (10)
	"Lime", "Emerald", "Forest", "Mint", "Jade",
	"Sage", "Olive", "Pine", "Spring Green", "Neon Green",
	// 4: Teals & Aquas (10)
	"Teal", "Aqua", "Cyan", "Turquoise", "Seafoam",
	"Lagoon", "Glacier", "Ice", "Lagoon Mist", "Marine",
	// 5: Blues & Skies (10)
	"Sky Blue", "Deep Sky", "Cobalt", "Royal Blue", "Steel Blue",
	"Azure", "Cerulean", "Sapphire", "Ice Blue", "Cornflower",
	// 6: Indigos & Purples (10)
	"Indigo", "Violet", "Lavender", "Amethyst", "Plum",
	"Orchid", "Grape", "Royal Purple", "Lilac", "Periwinkle",
	// 7: Pinks & Magentas (10)
	"Hot Pink", "Magenta", "Fuchsia", "Rose", "Bubblegum",
	"Flamingo", "Blush", "Berry", "Neon Pink", "Cerise",
	// 8: Browns & Earth (10)
	"Copper", "Bronze", "Sienna", "Chocolate", "Chestnut",
	"Sandstone", "Khaki", "Tan", "Espresso", "Caramel",
	// 9: Monochrome & Metals (10)
	"Pure White", "Snow", "Pearl", "Silver", "Ash",
	"Slate", "Charcoal", "Gunmetal", "Platinum", "Obsidian"
};

stock const char g_sPaletteHex[STYLES_PALETTE_COUNT][] =
{
	// 0: Reds & Crimsons (10)
	"DC143C", "FF2400", "E0115F", "DE3163", "8B0000",
	"B22222", "960018", "CE2029", "733635", "FF3B30",
	// 1: Oranges & Corals (10)
	"FF7F50", "FF5E3A", "FF8C00", "FFBF00", "FBCEB1",
	"FFDAB9", "E2725B", "CC5500", "FF8243", "FA8072",
	// 2: Yellows & Golds (10)
	"FFD700", "FFC30B", "FFF44F", "FFEF00", "FFDB58",
	"FDE910", "F3E5AB", "F4C430", "FFFDD0", "EAA221",
	// 3: Greens & Limes (10)
	"32CD32", "50C878", "228B22", "98FF98", "00A86B",
	"9DC183", "808000", "01796F", "00FF7F", "39FF14",
	// 4: Teals & Aquas (10)
	"008080", "00FFFF", "00E5FF", "40E0D0", "71EEB8",
	"009B9E", "78A2CC", "B9F2FF", "66CDAA", "006994",
	// 5: Blues & Skies (10)
	"87CEEB", "00BFFF", "0047AB", "4169E1", "4682B4",
	"007FFF", "007BA7", "0F52BA", "AFEEEE", "6495ED",
	// 6: Indigos & Purples (10)
	"4B0082", "8A2BE2", "B57EDC", "9966CC", "DDA0DD",
	"DA70D6", "6F2DA8", "7851A9", "C8A2C8", "CCCCFF",
	// 7: Pinks & Magentas (10)
	"FF69B4", "FF00FF", "FF0090", "FF007F", "FFC1CC",
	"FC8EAC", "DE5D83", "990F4B", "FF1493", "DE3163",
	// 8: Browns & Earth (10)
	"B87333", "CD7F32", "A0522D", "7B3F00", "954535",
	"C2B280", "C3B091", "D2B48C", "4B3621", "C68E17",
	// 9: Monochrome & Metals (10)
	"FFFFFF", "FFFAFA", "EAE0C8", "C0C0C0", "B2BEB5",
	"708090", "36454F", "2A3439", "E5E4E2", "1C1C1C"
};

stock int Style_GetFamilyCount()
{
	return STYLES_FAMILY_COUNT;
}

stock bool Style_GetFamilyName(int familyIdx, char[] out, int maxlen)
{
	if (familyIdx < 0 || familyIdx >= STYLES_FAMILY_COUNT)
		return false;

	strcopy(out, maxlen, g_sStyleFamilies[familyIdx]);
	return true;
}

stock int Style_GetPaletteCount()
{
	return STYLES_PALETTE_COUNT;
}

stock int Style_GetPaletteFamilyIndex(int index)
{
	if (index < 0 || index >= STYLES_PALETTE_COUNT)
		return -1;

	return index / 10;
}

stock bool Style_SanitizeHex(const char[] input, char[] output, int maxlen, const char[] fallback = "FFFFFF")
{
	char cleaned[STYLES_HEX_LEN];
	int j = 0;

	for (int i = 0; input[i] != '\0' && j < 6; i++)
	{
		char c = input[i];
		if (c == '#')
			continue;

		if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))
		{
			cleaned[j++] = CharToUpper(c);
		}
	}
	cleaned[j] = '\0';

	if (j != 6)
	{
		strcopy(output, maxlen, fallback);
		return false;
	}

	strcopy(output, maxlen, cleaned);
	return true;
}

stock bool Style_GetPaletteEntry(int index, char[] nameOut, int nameLen, char[] hexOut, int hexLen)
{
	if (index < 0 || index >= STYLES_PALETTE_COUNT)
		return false;

	strcopy(nameOut, nameLen, g_sPaletteNames[index]);
	Style_SanitizeHex(g_sPaletteHex[index], hexOut, hexLen, "FFFFFF");
	return true;
}

stock void Style_ApplyHex(const char[] rawHex, const char[] text, char[] out, int maxlen)
{
	char safeHex[STYLES_HEX_LEN];
	Style_SanitizeHex(rawHex, safeHex, sizeof(safeHex), "FFFFFF");
	FormatEx(out, maxlen, "\x07%s%s\x01", safeHex, text);
}

stock void Style_GetModeRoleTag(int client, const char[] activeMode, char[] out, int maxlen, bool includeTeam = false, bool includeMode = false)
{
	out[0] = '\0';
	#pragma unused client, activeMode, maxlen, includeTeam, includeMode
}

stock void Style_FormatChatLine(const char[] vipTag, const char[] roleTag, const char[] styledName, const char[] styledMsg, char[] out, int maxlen)
{
	char prefix[128] = "";
	if (vipTag[0] != '\0' && roleTag[0] != '\0')
	{
		FormatEx(prefix, sizeof(prefix), "%s %s ", vipTag, roleTag);
	}
	else if (vipTag[0] != '\0')
	{
		FormatEx(prefix, sizeof(prefix), "%s ", vipTag);
	}
	else if (roleTag[0] != '\0')
	{
		FormatEx(prefix, sizeof(prefix), "%s ", roleTag);
	}

	FormatEx(out, maxlen, "%s%s\x01: %s", prefix, styledName, styledMsg);
}