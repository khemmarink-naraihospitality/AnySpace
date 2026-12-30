using System.Text.Json;
namespace AnySpaceEndpoint;
internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (!OperatingSystem.IsWindows() || !Environment.Is64BitProcess || args.Length!=1) return 21;
        try
        {
            switch(args[0])
            {
                case "--preflight":
                    return Agent.Preflight();
                case "--test-setup-preflight":
                    return Agent.TestPreflight();
                case "--test-inventory":
                    // Offline CI validates shape, not any live enrollment or report. No local inventory is printed.
                    var id=Guid.NewGuid();
                    using(var json=JsonDocument.Parse(JsonSerializer.Serialize(Inventory.Collect(id,false))))
                    {
                        var root=json.RootElement;
                        if(root.GetProperty("schema_version").GetInt32()!=1 ||
                           root.GetProperty("device_id").GetString()!=id.ToString() ||
                           string.IsNullOrEmpty(root.GetProperty("hostname").GetString())) return 31;
                        foreach(var field in new[]{"os","hardware","disks","ip_addresses","software","defender","firewall","antivirus","patches","local_users","last_boot_at","restart_needed","errors"})
                            if(!root.TryGetProperty(field,out _)) return 31;
                        if(root.GetProperty("os").ValueKind!=JsonValueKind.Object || root.GetProperty("hardware").ValueKind!=JsonValueKind.Object) return 31;
                    }
                    return 0;
                case "--setup":
                    ApplicationConfiguration.Initialize();
                    return Agent.Setup();
                case "--report":
                    return Agent.Report();
                case "--commands":
                    return Agent.RunCommands();
                default:
                    return 21;
            }
        }
        catch { return 32; }
    }
}
