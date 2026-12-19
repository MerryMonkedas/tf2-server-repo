#include <sourcemod>

public Plugin myinfo = { name = "FastDL Sync Trigger", author = "Admin", version = "1.0" };

public void OnPluginStart() {
    RegServerCmd("sm_syncfastdl", Cmd_SyncFastDL, "Triggers host FastDL sync");
}

public Action Cmd_SyncFastDL(int args) {
    File f = OpenFile("fastdl-sync.trigger", "w");
    if (f != null) {
        f.WriteLine("sync");
        delete f;
        PrintToServer("[FastDL] Trigger file created.");
    }
    return Plugin_Handled;
}
