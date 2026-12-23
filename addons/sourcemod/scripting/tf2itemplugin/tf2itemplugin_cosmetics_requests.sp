/**
 * Sends an HTTP request to the ConVar set URL to obtain the latest unusual effects information.
 *
 * This function is called on map start.
 *
 * @param url The URL to send the request to.
 *
 * @noreturn
 */
void TF2ItemPlugin_RequestUnusualEffectsData(const char[] url)
{
	// Create a new request handle.
	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodGET, url);
	if (req == null)
		return;

	// Configure the request.
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 15);
	SteamWorks_SetHTTPCallbacks(req, TF2ItemPlugin_RequestUnusualEffectsData_Callback);

	// Send the request.
	bool sent = SteamWorks_SendHTTPRequest(req);
	if (!sent)
	{
		delete req;
		LogMessage("Unusual effects data request failed.");
		return;
	}
	SteamWorks_PrioritizeHTTPRequest(req);

	// Print the request status.
	LogMessage("Unusual effects data request sent.");
}

public void TF2ItemPlugin_RequestUnusualEffectsData_Callback(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode, any data)
{
	if (bFailure || !bRequestSuccessful)
	{
		LogMessage("Unusual effects data request failed with status code %d", eStatusCode);
		delete hRequest;
		return;
	}

	// Obtain the response body size.
	int bodySize = 0;
	SteamWorks_GetHTTPResponseBodySize(hRequest, bodySize);

	if (bodySize <= 0)
	{
		LogMessage("Unusual effects data request returned an empty response body.");
		delete hRequest;
		return;
	}

	// Read the response body.
	char[] responseBody = new char[bodySize + 1];
	SteamWorks_GetHTTPResponseBodyData(hRequest, responseBody, bodySize);
	responseBody[bodySize] = '\0';
	delete hRequest;

	// Transform the response body into a JSON object.
	Handle json = json_load(responseBody);
	if (json == null)
	{
		LogError("Failed to parse Unusual effects JSON data.");
		return;
	}

	// Free any previously loaded entries to prevent handle leaks across map changes.
	for (int i = 0; i < MAX_UNUSUAL_EFFECTS; i++)
	{
		delete g_unusualEffects[i];
	}

	// Must be a valid JSON array, where each object has `id` and `name` keys, or else this will fail.
	int	   size = json_array_size(json);
	if (size > MAX_UNUSUAL_EFFECTS)
		size = MAX_UNUSUAL_EFFECTS;

	LogMessage("Received %d Unusual effect entries.", size);

	// Iterate over each Unusual effect entry, keeping ONLY hat/cosmetic effects.
	int outIdx = 0;
	for (int i = 0; i < size && outIdx < MAX_UNUSUAL_EFFECTS; i++)
	{
		Handle entry = json_array_get(json, i);
		if (entry == null)
			continue;

		// Obtain the Unusual ID and name.
		int	   id	 = json_object_get_int(entry, "id");

		// Exclude Weapon Unusuals (700-799), Killstreak eye effects (2000-2999), and Taunt Unusuals (3000+).
		if (id <= 0 || (id >= 700 && id <= 799) || id >= 2000)
		{
			delete entry;
			continue;
		}

		char   name[128];
		json_object_get_string(entry, "name", name, sizeof(name));

		// Store the unusual information contiguously in the global array.
		g_unusualEffects[outIdx] = new StringMap();

		g_unusualEffects[outIdx].SetValue("id", id);
		g_unusualEffects[outIdx].SetString("name", name);
		outIdx++;

		// Free the entry from memory.
		delete entry;
	}

	// Free the JSON object from memory.
	delete json;

	LogMessage("Unusual data loaded: %d cosmetic-only effects (filtered from %d total).", outIdx, size);
}