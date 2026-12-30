using System.Management;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using Microsoft.Win32;

namespace AnySpaceEndpoint;

internal static class Inventory
{
    private static List<Dictionary<string,object?>> Wmi(string scope, string query)
    {
        using var searcher = new ManagementObjectSearcher(scope, query);
        searcher.Options.Timeout = TimeSpan.FromSeconds(30);
        using var results = searcher.Get();
        var rows = new List<Dictionary<string,object?>>();
        foreach (ManagementObject result in results)
        {
            using (result)
            {
                var row = new Dictionary<string,object?>(StringComparer.OrdinalIgnoreCase);
                foreach (PropertyData p in result.Properties) row[p.Name] = p.Value;
                rows.Add(row);
            }
        }
        return rows;
    }

    private static string Str(object? value) => Convert.ToString(value, System.Globalization.CultureInfo.InvariantCulture) ?? "";
    private static dynamic Com(string name) => Activator.CreateInstance(Type.GetTypeFromProgID(name, true)!)!;

    internal static Dictionary<string,object?> Collect(Guid id, bool includeUpdateSearch = true)
    {
        var errors = new List<string>();
        object? Read(string name, Func<object?> operation)
        {
            try { return operation(); }
            catch { errors.Add(name); return null; }
        }

        var os = Read("os", () => Wmi(@"root\cimv2", "SELECT Caption,Version,BuildNumber,OSArchitecture FROM Win32_OperatingSystem").First());
        var hardware = Read("hardware", () => Wmi(@"root\cimv2", "SELECT Manufacturer,Model,TotalPhysicalMemory,NumberOfLogicalProcessors FROM Win32_ComputerSystem").First());
        var disks = Read("disks", () => Wmi(@"root\cimv2", "SELECT DeviceID,Size,FreeSpace FROM Win32_LogicalDisk WHERE DriveType=3")
            .Select(x => new { drive=Str(x["DeviceID"]), size_bytes=Convert.ToInt64(x["Size"]), free_bytes=Convert.ToInt64(x["FreeSpace"]) }).ToArray());
        var software = Read("software", ReadSoftware);
        var defender = Read("defender", () =>
        {
            var d=Wmi(@"root\Microsoft\Windows\Defender", "SELECT AntivirusEnabled,RealTimeProtectionEnabled,AntivirusSignatureAge FROM MSFT_MpComputerStatus").First();
            if (d.Values.Any(x=>x is null)) throw new InvalidOperationException();
            return new { enabled=Convert.ToBoolean(d["AntivirusEnabled"]), realtime=Convert.ToBoolean(d["RealTimeProtectionEnabled"]), signature_age_days=Convert.ToInt64(d["AntivirusSignatureAge"]) };
        });
        var firewall = Read("firewall", () =>
        {
            dynamic policy=Com("HNetCfg.FwPolicy2");
            return new[] {
                new { name="Domain", enabled=(bool)policy.FirewallEnabled[1] },
                new { name="Private", enabled=(bool)policy.FirewallEnabled[2] },
                new { name="Public", enabled=(bool)policy.FirewallEnabled[4] }
            }.Select(x=>new { x.name, enabled=x.enabled.ToString() }).ToArray();
        });
        var addresses = Read("network", () => NetworkInterface.GetAllNetworkInterfaces()
            .Where(x=>x.OperationalStatus==OperationalStatus.Up)
            .SelectMany(x=>x.GetIPProperties().UnicastAddresses)
            .Where(x=>x.Address.AddressFamily==AddressFamily.InterNetwork &&
                x.DuplicateAddressDetectionState==DuplicateAddressDetectionState.Preferred &&
                !IPAddress.IsLoopback(x.Address) && !x.Address.ToString().StartsWith("169.254."))
            .Select(x=>x.Address.ToString()).Distinct().OrderBy(x=>x).Take(32).ToArray());
        var antivirus = Read("antivirus", () => Wmi(@"root\SecurityCenter2", "SELECT displayName FROM AntiVirusProduct")
            .Select(x=>Str(x["displayName"])).Where(x=>x.Length>0).Distinct().ToArray());
        var users = Read("local_users", ReadLocalUsers);
        var boot = Read("last_boot", () => ManagementDateTimeConverter.ToDateTime(
            Str(Wmi(@"root\cimv2","SELECT LastBootUpTime FROM Win32_OperatingSystem").First()["LastBootUpTime"])).ToUniversalTime().ToString("o"));
        var restart = Read("restart_needed", () => (bool)Com("Microsoft.Update.SystemInfo").RebootRequired);
        var updates = Read("patches", () => includeUpdateSearch ? ReadUpdates() : throw new InvalidOperationException("Skipped in offline CI"));
        return new()
        {
            ["schema_version"]=1,["device_id"]=id.ToString(),["collected_at"]=DateTime.UtcNow.ToString("o"),
            ["hostname"]=Environment.MachineName,["ip_addresses"]=addresses,["os"]=os,["hardware"]=hardware,
            ["disks"]=disks,["software"]=software,["defender"]=defender,["firewall"]=firewall,
            ["antivirus"]=antivirus,["local_users"]=users,["patches"]=updates,["last_boot_at"]=boot,["restart_needed"]=restart,["errors"]=errors
        };
    }

    private static object ReadSoftware()
    {
        var list = new List<(string Name,string Version,string Publisher)>();
        foreach (var view in new[]{RegistryView.Registry64,RegistryView.Registry32})
        {
            using var machine=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,view);
            using var uninstall=machine.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall");
            if(uninstall is null) continue;
            foreach(var key in uninstall.GetSubKeyNames())
            {
                using var app=uninstall.OpenSubKey(key);
                if(app is null) continue;
                var name=Str(app.GetValue("DisplayName"));
                if(!string.IsNullOrWhiteSpace(name))
                    list.Add((name,Str(app.GetValue("DisplayVersion")),Str(app.GetValue("Publisher"))));
            }
        }
        return list.DistinctBy(x=>(x.Name,x.Version)).OrderBy(x=>x.Name).ThenBy(x=>x.Version).Take(1500)
            .Select(x=>new {name=x.Name,version=x.Version,publisher=x.Publisher}).ToArray();
    }

    private static object ReadLocalUsers()
    {
        var adminSids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using var searcher = new ManagementObjectSearcher(@"root\cimv2","SELECT * FROM Win32_Group WHERE SID='S-1-5-32-544' AND LocalAccount=True");
        searcher.Options.Timeout=TimeSpan.FromSeconds(30);
        using var groups=searcher.Get();
        if(groups.Count!=1) throw new InvalidOperationException();
        foreach(ManagementObject group in groups)
        {
            using(group)
            using(var members=group.GetRelated("Win32_UserAccount"))
                foreach(ManagementObject member in members)
                {
                    using(member) adminSids.Add(Str(member["SID"]));
                }
        }
        return Wmi(@"root\cimv2","SELECT Name,Disabled,SID FROM Win32_UserAccount WHERE LocalAccount=True")
            .Take(500).Select(x=>new {name=Str(x["Name"]),enabled=!Convert.ToBoolean(x["Disabled"]),administrator=adminSids.Contains(Str(x["SID"]))}).ToArray();
    }

    private static object ReadUpdates()
    {
        dynamic session=Com("Microsoft.Update.Session");
        dynamic searcher=session.CreateUpdateSearcher();
        // Read-only search. Use the machine-configured update service, never download or install updates.
        dynamic result=searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'");
        if((int)result.ResultCode!=2) throw new InvalidOperationException();
        int count=(int)result.Updates.Count;
        var entries=new List<object>();
        for(int i=0;i<Math.Min(500,count);i++)
        {
            dynamic update=result.Updates.Item(i);
            var kb=new List<string>();
            for(int j=0;j<(int)update.KBArticleIDs.Count;j++) kb.Add((string)update.KBArticleIDs.Item(j));
            entries.Add(new { title=(string)update.Title,kb,severity=(string)update.MsrcSeverity });
        }
        return new { missing_count=count,missing=entries };
    }
}
