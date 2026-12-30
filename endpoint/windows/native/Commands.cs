using System.Diagnostics;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;

namespace AnySpaceEndpoint;

/// <summary>
/// What IT may order from NHG OneSpace: update Windows, update Google Chrome, restart, shut down.
/// The server answers with the NAME of one of the four and nothing else. No script, file, address or
/// argument ever comes from outside: what a name does is all in this file, and any other name is refused.
/// </summary>
internal static class Commands
{
    internal const string Version="3.1.0";
    private const string Chrome="{8A69D345-D564-463C-AFF1-A69D9E530F96}";      // Google's own id for Chrome
    private const string NewWindows="3689bdc8-b205-4af4-8d4a-a63924c5e9d5";   // Microsoft's category "Upgrades"

    private const int SwitchedOff=unchecked((int)0x80070422);                  // the service is disabled

    private sealed record Order(string Id,string Action,int Minutes);
    private static string token="", id="";

    [DllImport("ole32.dll")]
    private static extern int CoInitializeSecurity(IntPtr descriptor,int services,IntPtr list,IntPtr reserved,
        uint authentication,uint impersonation,IntPtr identities,uint capabilities,IntPtr reserved3);

    private static dynamic Com(string name)=>Activator.CreateInstance(Type.GetTypeFromProgID(name,true)!)!;

    internal static int Run(string deviceToken)
    {
        // Google's updater only listens to a caller it may identify: private, impersonate, dynamic cloaking.
        _=CoInitializeSecurity(IntPtr.Zero,-1,IntPtr.Zero,IntPtr.Zero,6,3,IntPtr.Zero,0x40,IntPtr.Zero);
        token=deviceToken;
        Order? order;
        using(var answer=Agent.Post("/agent/next",token,new {agent_version=Version}).GetAwaiter().GetResult())
            order=Read(answer.RootElement);
        if(order is null) return 0;
        id=order.Id;
        try
        {
            switch(order.Action)
            {
                case "update_windows": UpdateWindows(); break;
                case "update_chrome": UpdateChrome(); break;
                case "restart": PowerOff(true,order.Minutes); break;
                case "shutdown": PowerOff(false,order.Minutes); break;
                default: Finish(false,"This version of AnySpace does not know that command."); break;
            }
            return 0;
        }
        catch(Exception e)
        {
            Finish(false,$"Windows answered with an error ({Code(e.HResult)}).");
            return 33;
        }
    }

    private static Order? Read(JsonElement answer)
    {
        if(!answer.TryGetProperty("command",out var command) || command.ValueKind!=JsonValueKind.Object) return null;
        int minutes=command.TryGetProperty("warn_minutes",out var m) && m.ValueKind==JsonValueKind.Number?m.GetInt32():5;
        return new(Guid.Parse(command.GetProperty("id").GetString()!).ToString(),
            command.GetProperty("action").GetString()??"",Math.Clamp(minutes,1,60));
    }

    private static string Code(int hresult)=>"0x"+unchecked((uint)hresult).ToString("X8");

    private static void Send(string status,string message,bool? restart)
    {
        using var _=Agent.Post("/agent/progress",token,new
            {id,status,message=message.Length>480?message[..480]:message,restart_needed=restart}).GetAwaiter().GetResult();
    }

    private static void Tell(string message)
    {
        try { Send("running",message,null); } catch { } // the next one, or the end, says more
    }

    private static void Finish(bool done,string message,bool? restart=null)
    {
        foreach(int wait in new[]{0,5,20,60,180}) // the network may be down for a moment after an update
        {
            Thread.Sleep(wait*1000);
            try { Send(done?"done":"failed",message,restart); return; }
            catch(HttpRequestException e) when((int?)e.StatusCode is >=400 and <500) { return; } // it will not listen
            catch { }
        }
    }

    private static bool? RestartNeeded()
    {
        try { return (bool)Com("Microsoft.Update.SystemInfo").RebootRequired; } catch { return null; }
    }

    // --- Windows: Microsoft's own update service, wherever this computer is set to get its updates ---

    private static bool IsNewWindows(dynamic update)
    {
        for(int i=0;i<(int)update.Categories.Count;i++)
            if(NewWindows.Equals((string)update.Categories.Item(i).CategoryID,StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    private static string Name(dynamic update)
    {
        if((int)update.KBArticleIDs.Count>0) return "KB"+(string)update.KBArticleIDs.Item(0);
        string title=(string)update.Title;
        return title.Length>60?title[..60]:title;
    }

    private static void UpdateWindows()
    {
        Tell("Looking for updates.");
        dynamic session=Com("Microsoft.Update.Session");
        session.ClientApplicationID="AnySpace Endpoint";
        dynamic found;
        try { found=session.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and Type='Software'"); }
        catch(Exception e)
        {
            Finish(false,(e.HResult==SwitchedOff?"Windows Update is switched off on this computer":"Windows could not look for updates")+$" ({Code(e.HResult)}).");
            return;
        }
        if((int)found.ResultCode is not (2 or 3)) { Finish(false,"Windows could not look for updates."); return; }

        var wanted=new List<dynamic>();
        int left=0;
        for(int i=0;i<(int)found.Updates.Count;i++)
        {
            dynamic update=found.Updates.Item(i);
            if(IsNewWindows(update) || (bool)update.InstallationBehavior.CanRequestUserInput) { left++; continue; }
            wanted.Add(update);
        }
#if TESTAPI
        // The test machine has an hour: only the smallest one there.
        wanted=wanted.OrderBy(u=>Convert.ToDecimal(u.MaxDownloadSize)).Take(1).ToList();
#endif
        string rest=left==0?"":$" {left} left out: a new version of Windows, or one that needs somebody at the computer.";
        if(wanted.Count==0) { Finish(true,"Nothing to install."+rest,RestartNeeded()); return; }

        dynamic installer=session.CreateUpdateInstaller();
        if((bool)installer.IsBusy) { Finish(false,"Windows is already installing something. Try again later."); return; }
        if((bool)installer.RebootRequiredBeforeInstallation) { Finish(false,"Windows must be restarted before it can install updates.",true); return; }

        int installed=0;
        var failed=new List<string>();
        for(int i=0;i<wanted.Count;i++)
        {
            dynamic update=wanted[i];
            string which=$"{i+1} of {wanted.Count} ({Name(update)})";
            try
            {
                if(!(bool)update.EulaAccepted) update.AcceptEula();
                dynamic one=Com("Microsoft.Update.UpdateColl");
                one.Add(update);
                if(!(bool)update.IsDownloaded)
                {
                    Tell($"Downloading {which}.");
                    dynamic loader=session.CreateUpdateDownloader();
                    loader.Updates=one;
                    loader.Download();
                }
                Tell($"Installing {which}.");
                installer=session.CreateUpdateInstaller();
                installer.ForceQuiet=true;
                installer.Updates=one;
                dynamic result=installer.Install().GetUpdateResult(0);
                if((int)result.ResultCode is 2 or 3) installed++;
                else failed.Add($"{Name(update)} ({Code((int)result.HResult)})");
            }
            catch(Exception e) { failed.Add($"{Name(update)} ({Code(e.HResult)})"); }
        }
        Tell("Checking what is still missing.");
        Agent.Report();
        string message=installed==0?"No update could be installed.":$"Installed {installed} update{(installed==1?"":"s")}.";
        if(failed.Count>0) message+=" Not installed: "+string.Join(", ",failed)+".";
        Finish(installed>0,message+rest,RestartNeeded());
    }

    // --- Chrome: Google's own updater, by the door Chrome's About page uses. It looks, downloads, checks the signature and installs. ---

    private static string? ChromeVersion()
    {
        using var machine=RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,RegistryView.Registry32);
        using var key=machine.OpenSubKey(@"SOFTWARE\Google\Update\Clients\"+Chrome);
        return key?.GetValue("pv") as string;
    }

    private static void UpdateChrome()
    {
        string? before=ChromeVersion();
        if(string.IsNullOrEmpty(before)) { Finish(false,"Google Chrome is not installed for everybody on this computer."); return; }
        Tell("Asking Google for the newest version.");
        dynamic bundle;
        try { bundle=Com("GoogleUpdate.Update3WebMachine").createAppBundleWeb(); }
        catch(Exception e) { Finish(false,$"Google's updater is missing or switched off on this computer ({Code(e.HResult)})."); return; }
        bundle.initialize();
        bundle.createInstalledApp(Chrome);
        bundle.checkForUpdate();
        dynamic app=bundle.appWeb[0];
        bool asked=false;
        DateTime? nothing=null;
        for(var end=DateTime.UtcNow.AddMinutes(30);DateTime.UtcNow<end;Thread.Sleep(1000))
        {
            dynamic now=app.currentState;
            int state=(int)now.stateValue;
            if(state==4 && !asked) // there is a newer one
            {
                asked=true;
                Tell($"Installing Chrome {(string)now.availableVersion}.");
                bundle.install();
            }
            else if(state is 14 or 16 or 17) // installed, nothing newer, or an error
            {
                // Once it has installed, the updater may already be answering that there is nothing newer.
                // What counts is the version that is there now.
                string? after=ChromeVersion();
                if(after!=before)
                {
                    string open=Process.GetProcessesByName("chrome").Length>0?" Whoever has it open gets it the next time Chrome is opened.":"";
                    Agent.Report();
                    Finish(true,$"Chrome {after} installed, it was {before}.{open}");
                    return;
                }
                if(state==17) { Finish(false,$"Google's updater answered with an error ({Code((int)now.errorCode)}). {(string)now.completionMessage}".Trim()); return; }
                if(!asked) { Finish(true,$"Chrome {before} is the newest version."); return; }
                nothing??=DateTime.UtcNow;
                if(DateTime.UtcNow-nothing>TimeSpan.FromMinutes(1)) { Finish(false,"Google's updater ended without installing the new version."); return; }
            }
        }
        Finish(false,"Google's updater did not finish within half an hour.");
    }

    // --- Restart and shut down: Windows' own command, with its own notice to whoever is using the computer ---

    private static void PowerOff(bool restart,int minutes)
    {
        string time=minutes==1?"1 minute":$"{minutes} minutes";
        var start=new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"shutdown.exe")) {UseShellExecute=false,CreateNoWindow=true};
        foreach(string part in new[]{restart?"/r":"/s","/t",(minutes*60).ToString(),"/d","p:0:0","/c",
            $"NHG IT: this computer will {(restart?"restart":"shut down")} in {time}. Please save your work now."}) start.ArgumentList.Add(part);
        using var process=Process.Start(start)!;
        process.WaitForExit(30000);
        int code=process.HasExited?process.ExitCode:-1;
        if(code==0) Finish(true,$"Windows {(restart?"restarts":"shuts down")} in {time}.");
        else if(code==1190) Finish(false,"A restart or shutdown was already under way.");
        else Finish(false,$"Windows refused (code {code}).");
    }
}
