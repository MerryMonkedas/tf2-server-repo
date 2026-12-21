/**
 * Sends an HTTP request to the ConVar set URL to obtain the latest paint kit information.
 *
 * This function is called on map start.
 *
 * @param url The URL to send the request to.
 *
 * @noreturn
 */
void TF2ItemPlugin_RequestPaintKitData(const char[] url)
{
	// Create a new request handle.
	Handle req = SteamWorks_CreateHTTPRequest(k_EHTTPMethodGET, url);
	if (req == null)
		return;

	// Configure the request.
	SteamWorks_SetHTTPRequestNetworkActivityTimeout(req, 15);
	SteamWorks_SetHTTPCallbacks(req, TF2ItemPlugin_RequestPaintKitData_Callback);

	// Send the request.
	bool sent = SteamWorks_SendHTTPRequest(req);
	if (!sent)
	{
		delete req;
		LogMessage("Paint kit data request failed.");
		return;
	}
	SteamWorks_PrioritizeHTTPRequest(req);

	// Print the request status.
	LogMessage("Paint kit data request sent.");
}

public void TF2ItemPlugin_RequestPaintKitData_Callback(Handle hRequest, bool bFailure, bool bRequestSuccessful, EHTTPStatusCode eStatusCode, any data)
{
	if (bFailure || !bRequestSuccessful)
	{
		LogMessage("Paint kit data request failed with status code %d", eStatusCode);
		delete hRequest;
		return;
	}

	// Obtain the response body size.
	int bodySize = 0;
	SteamWorks_GetHTTPResponseBodySize(hRequest, bodySize);

	if (bodySize <= 0)
	{
		LogMessage("Paint kit data request returned an empty response body.");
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
		LogError("Failed to parse paint kit JSON data.");
		return;
	}

	// Free any previously loaded entries to prevent handle leaks across map changes.
	for (int i = 0; i < MAX_PAINTS; i++)
	{
		delete g_paintKits[i];
	}

	// Must be a valid JSON array, where each object has `id` and `name` keys, or else this will fail.
	int	   size = json_array_size(json);
	if (size > MAX_PAINTS)
		size = MAX_PAINTS;

	LogMessage("Received paint kit data with %d entries.", size);

	// Iterate over each paint kit entry.
	for (int i = 0; i < size; i++)
	{
		Handle entry = json_array_get(json, i);
		if (entry == null)
			continue;

		// Obtain the paint kit ID and name.
		int	   id	 = json_object_get_int(entry, "id");

		char   name[128];
		json_object_get_string(entry, "name", name, sizeof(name));

		// Store the paint kit information on the global variable.
		g_paintKits[i] = new StringMap();

		g_paintKits[i].SetValue("id", id);
		g_paintKits[i].SetString("name", name);

		// Free the entry from memory.
		delete entry;
	}

	// Free the JSON object from memory.
	delete json;

	LogMessage("Paint kit data has been successfully loaded.");
}