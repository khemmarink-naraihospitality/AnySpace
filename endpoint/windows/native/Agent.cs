using System.Net.Http.Headers;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;

namespace AnySpaceEndpoint;

internal sealed record Config(string device_id,string property_name,string report_uri,string token_dpapi);

internal static class Agent
{
#if TESTAPI
    // Only the build that is tried on a test machine against its own stand-in server. Never released.
    internal const string ApiBase="http://127.0.0.1:8099/api/anyspace";
#else
    internal const string ApiBase="https://one.nhgspace.com/api/anyspace";
#endif
    private const string TaskName="AnySpace Endpoint Inventory", CommandsTask="AnySpace Endpoint Commands";
    private static readonly string Root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),"AnySpaceEndpoint");
    private static readonly string Exe=Path.Combine(Root,"AnySpaceEndpoint.exe");
    private static readonly string ConfigPath=Path.Combine(Root,"config.json");
    private static readonly string OldScript=Path.Combine(Root,"Run-EndpointInventory.ps1");
    private static readonly SecurityIdentifier Admin=new("S-1-5-32-544"), SystemAccount=new("S-1-5-18");
    private static readonly byte[] Entropy=Encoding.UTF8.GetBytes("AnySpace Endpoint Token v1");
    private static readonly HttpClient Http=new(new HttpClientHandler { AllowAutoRedirect=false }) { Timeout=TimeSpan.FromSeconds(35) };

    internal static bool IsElevated() =>
        new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator) ||
        WindowsIdentity.GetCurrent().User?.Value==SystemAccount.Value;

    private sealed class StateException(int status):Exception
    {
        internal int Status{get;}=status;
    }
    private enum InstallState { Fresh, Incomplete, Enrolled, RepairTask }
    private static int Diagnostic(int status,Exception error)
    {
        // Numeric status and HRESULT only; no paths, account names, token or API details.
        try { Console.Error.WriteLine($"AnySpace diagnostic {status}: HRESULT 0x{unchecked((uint)error.HResult):X8}"); } catch { }
        return status;
    }
    private static FileAttributes? Attributes(string path)
    {
        try { return File.GetAttributes(path); }
        catch(FileNotFoundException) { return null; }
        catch(DirectoryNotFoundException) { return null; }
    }
    private static bool Trusted(IdentityReference id)=>id.Value==Admin.Value||id.Value==SystemAccount.Value;
    private static void VerifyRoot(string? root=null)
    {
        var info=new DirectoryInfo(root??Root);
        if(!info.Exists || (info.Attributes&FileAttributes.ReparsePoint)!=0) throw new InvalidOperationException();
        var acl=info.GetAccessControl();
        if(!acl.AreAccessRulesProtected || !Trusted(acl.GetOwner(typeof(SecurityIdentifier)))) throw new InvalidOperationException();
        foreach(FileSystemAccessRule rule in acl.GetAccessRules(true,true,typeof(SecurityIdentifier)))
            if(!Trusted(rule.IdentityReference)) throw new InvalidOperationException();
    }

    private static void CheckFile(string path)
    {
        var file=new FileInfo(path);
        if(!file.Exists || (file.Attributes&FileAttributes.ReparsePoint)!=0) throw new InvalidOperationException();
        var acl=file.GetAccessControl();
        foreach(FileSystemAccessRule rule in acl.GetAccessRules(true,true,typeof(SecurityIdentifier)))
            if(!Trusted(rule.IdentityReference)) throw new InvalidOperationException();
    }

    private static void CreateRoot(string? root=null)
    {
        root??=Root;
        if(Attributes(root) is not null) throw new InvalidOperationException();
        var security=new DirectorySecurity();
        security.SetAccessRuleProtection(true,false);
        security.SetOwner(Admin);
        foreach(var sid in new[]{Admin,SystemAccount})
            security.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
        new DirectoryInfo(root).Create(security);
        VerifyRoot(root);
    }

    private static void ProtectFile(string path)
    {
        var file=new FileInfo(path);
        if((file.Attributes&FileAttributes.ReparsePoint)!=0) throw new InvalidOperationException();
        var security=new FileSecurity();
        security.SetAccessRuleProtection(true,false);
        security.SetOwner(Admin);
        foreach(var sid in new[]{Admin,SystemAccount})
            security.AddAccessRule(new FileSystemAccessRule(sid,FileSystemRights.FullControl,AccessControlType.Allow));
        file.SetAccessControl(security);
        CheckFile(path);
    }

    private static Config LoadConfig(string? root=null)
    {
        root??=Root;
        string path=Path.Combine(root,"config.json");
        VerifyRoot(root); CheckFile(path);
        var cfg=JsonSerializer.Deserialize<Config>(File.ReadAllText(path)) ?? throw new InvalidOperationException();
        if(!Guid.TryParse(cfg.device_id,out _) || string.IsNullOrWhiteSpace(cfg.property_name) ||
            cfg.report_uri!=ApiBase+"/report" || string.IsNullOrEmpty(cfg.token_dpapi)) throw new InvalidOperationException();
        return cfg;
    }

    private static byte[] DecodeToken(Config cfg) =>
        ProtectedData.Unprotect(Convert.FromBase64String(cfg.token_dpapi),Entropy,DataProtectionScope.LocalMachine);

    internal static async Task<JsonDocument> Post(string path,string token,object? body=null)
    {
        if(path is not ("/enrollment-options" or "/enroll" or "/report" or "/agent/next" or "/agent/progress") || string.IsNullOrWhiteSpace(token)) throw new InvalidOperationException();
        using var request=new HttpRequestMessage(HttpMethod.Post,ApiBase+path);
        request.Headers.Authorization=new AuthenticationHeaderValue("Bearer",token);
        if(body is not null) request.Content=new StringContent(JsonSerializer.Serialize(body),Encoding.UTF8,"application/json");
        using var response=await Http.SendAsync(request,HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        if(path is "/report" or "/agent/progress") return JsonDocument.Parse("{}");
        // Bound untrusted server response before parsing. Never log response or auth headers.
        await using var stream=await response.Content.ReadAsStreamAsync().ConfigureAwait(false);
        using var buffer=new MemoryStream();
        var bytes=new byte[4096];
        using var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(35));
        int n;
        while((n=await stream.ReadAsync(bytes.AsMemory(),timeout.Token).ConfigureAwait(false))!=0)
        {
            if(buffer.Length+n>65536) throw new InvalidOperationException();
            buffer.Write(bytes,0,n);
        }
        return JsonDocument.Parse(buffer.ToArray());
    }

    internal static async Task<string[]> LoadProperties(string code)
    {
        using var response=await Post("/enrollment-options",code).ConfigureAwait(false);
        return response.RootElement.GetProperty("properties").EnumerateArray()
            .Select(x=>x.GetString()??"").Where(x=>!string.IsNullOrWhiteSpace(x)&&x.Length<=200).Distinct().Take(500).ToArray();
    }

    private static Config Enroll(string code,string property)
    {
        using var response=Post("/enroll",code,new {property_name=property}).GetAwaiter().GetResult();
        var item=response.RootElement;
        var id=Guid.Parse(item.GetProperty("device_id").GetString()!);
        var returnedProperty=item.GetProperty("property_name").GetString();
        if(returnedProperty!=property) throw new InvalidOperationException();
        var token=Encoding.UTF8.GetBytes(item.GetProperty("token").GetString()??"");
        if(token.Length<1||token.Length>4096) throw new InvalidOperationException();
        try
        {
            var secret=ProtectedData.Protect(token,Entropy,DataProtectionScope.LocalMachine);
            return new(id.ToString(),returnedProperty!,ApiBase+"/report",Convert.ToBase64String(secret));
        }
        finally { CryptographicOperations.ZeroMemory(token); }
    }

    private static dynamic Folder()
    {
        dynamic service=Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service",true)!)!;
        service.Connect();
        return service.GetFolder("\\");
    }

    private static dynamic? GetTask(dynamic folder,string name=TaskName)
    {
        try {return folder.GetTask(@"\"+name);}
        // COM interop may map a missing task to FileNotFoundException, not COMException.
        // Treat only the exact Windows file-not-found HRESULT as absent; access denied and all other errors remain failures.
        catch(Exception e) when(e.HResult==unchecked((int)0x80070002))
        {
            try { Console.Error.WriteLine("Task lookup: missing 0x80070002 ("+(e is FileNotFoundException?"FileNotFoundException":"HRESULT")+")"); } catch { }
            return null;
        }
    }

    private static InstallState InspectState(string root,bool taskExists,bool taskExpected,out Config? config)
    {
        config=null;
        FileAttributes? attrs;
        try { attrs=Attributes(root); } catch(Exception e){Diagnostic(42,e);throw new StateException(42);}
        if(attrs is null)
        {
            if(taskExists) throw new StateException(48);
            return InstallState.Fresh;
        }
        if((attrs.Value&FileAttributes.Directory)==0 || (attrs.Value&FileAttributes.ReparsePoint)!=0) throw new StateException(42);
        try { VerifyRoot(root); } catch(Exception e){Diagnostic(43,e);throw new StateException(43);}
        var configPath=Path.Combine(root,"config.json");
        FileAttributes? configAttrs;
        try { configAttrs=Attributes(configPath); } catch(Exception e){Diagnostic(45,e);throw new StateException(45);}
        if(configAttrs is null)
        {
            if(taskExists) throw new StateException(48);
            // Recover only empty directories or known incomplete installer files. Never follow
            // links, inspect file contents, delete artifacts, or quarantine anything unknown.
            var allowed=new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "Collect-EndpointInventory.ps1","Run-EndpointInventory.ps1","Uninstall-EndpointMonitoring.ps1","AnySpaceEndpoint.exe"
            };
            try
            {
                foreach(var path in Directory.EnumerateFileSystemEntries(root))
                {
                    var attributes=File.GetAttributes(path);
                    if(!allowed.Contains(Path.GetFileName(path)) || (attributes&(FileAttributes.Directory|FileAttributes.ReparsePoint))!=0)
                        throw new InvalidOperationException();
                    CheckFile(path);
                    if(!Trusted(new FileInfo(path).GetAccessControl().GetOwner(typeof(SecurityIdentifier))))
                        throw new InvalidOperationException();
                }
            }
            catch(Exception e){Diagnostic(49,e);throw new StateException(49);}
            return InstallState.Incomplete;
        }
        try { config=LoadConfig(root); } catch(Exception e){Diagnostic(45,e);throw new StateException(45);}
        try
        {
            var raw=DecodeToken(config);
            try { if(raw.Length==0) throw new InvalidOperationException(); }
            finally { CryptographicOperations.ZeroMemory(raw); }
        }
        catch(Exception e){Diagnostic(46,e);throw new StateException(46);}
        if(taskExists && !taskExpected) throw new StateException(47);
        return taskExists?InstallState.Enrolled:InstallState.RepairTask;
    }

    private static InstallState InspectCurrent(out dynamic folder,out dynamic? oldTask,out dynamic? oldCommands,out Config? config)
    {
        try { folder=Folder(); } catch(Exception e){Diagnostic(40,e);throw new StateException(40);}
        try { oldTask=GetTask(folder); oldCommands=GetTask(folder,CommandsTask); } catch(Exception e){Diagnostic(41,e);throw new StateException(41);}
        bool expected;
        try
        {
            expected=oldTask is not null && IsExpectedTask(oldTask);
            if(oldCommands is not null && !IsExpectedTask(oldCommands,"--commands")) throw new InvalidOperationException();
        }
        catch(Exception e){Diagnostic(47,e);throw new StateException(47);}
        var state=InspectState(Root,oldTask is not null,expected,out config);
        if(oldCommands is not null && (state==InstallState.Fresh || state==InstallState.Incomplete)) throw new StateException(48);
        return state;
    }

    internal static int Preflight()
    {
        if(!IsElevated()||!Environment.Is64BitProcess) return 21;
        try { _=InspectCurrent(out _,out _,out _,out _);return 0; }
        catch(StateException e){return e.Status;}
        catch(Exception e){return Diagnostic(50,e);}
    }

    internal static int TestPreflight()
    {
        // Clean actual Windows scheduler/production path inspection; no installation.
        int actual=Preflight();
        if(actual!=0) return actual;
        try
        {
            dynamic folder=Folder();
            if(GetTask(folder,"AnySpace-Preflight-Fixture-"+Guid.NewGuid().ToString("N")) is not null) return 51;
        }
        catch(Exception e){return Diagnostic(41,e);}
        var root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),"AnySpacePreflightTest-"+Guid.NewGuid().ToString("N"));
        string backup=root+".incomplete";
        void Expect(InstallState expected,bool task=false,bool taskExpected=false)
        {
            if(InspectState(root,task,taskExpected,out _)!=expected) throw new InvalidOperationException();
        }
        void ExpectFailure(int expected,bool task=false,bool taskExpected=false)
        {
            try { _=InspectState(root,task,taskExpected,out _); }
            catch(StateException e) when(e.Status==expected){return;}
            throw new InvalidOperationException();
        }
        try
        {
            Expect(InstallState.Fresh);
            ExpectFailure(48,true,true);
            Directory.CreateDirectory(root); // deliberately inherited/unprotected
            ExpectFailure(43);
            Directory.Delete(root); // only this newly-created isolated fixture
            CreateRoot(root);
            Expect(InstallState.Incomplete);
            var known=Path.Combine(root,"Collect-EndpointInventory.ps1");
            File.WriteAllText(known,"fixture only");ProtectFile(known);
            Expect(InstallState.Incomplete);
            ExpectFailure(48,true,true);
            var unknown=Path.Combine(root,"unknown.txt");
            File.WriteAllText(unknown,"fixture only");ProtectFile(unknown);
            ExpectFailure(49); File.Delete(unknown);
            Expect(InstallState.Incomplete);
            // Quarantine operation on an intentionally incomplete test fixture: data retained.
            Directory.Move(root,backup);
            if(File.Exists(known) || !File.Exists(Path.Combine(backup,"Collect-EndpointInventory.ps1"))) return 51;
            Expect(InstallState.Fresh);
            CreateRoot(root);
            var cfgPath=Path.Combine(root,"config.json");
            File.WriteAllText(cfgPath,"invalid fixture");ProtectFile(cfgPath);
            ExpectFailure(45);
            File.Delete(cfgPath);
            var bytes=Encoding.UTF8.GetBytes("offline-test-token");
            try
            {
                var cfg=new Config(Guid.NewGuid().ToString(),"CI fixture",ApiBase+"/report",Convert.ToBase64String(ProtectedData.Protect(bytes,Entropy,DataProtectionScope.LocalMachine)));
                File.WriteAllText(cfgPath,JsonSerializer.Serialize(cfg));ProtectFile(cfgPath);
            }
            finally { CryptographicOperations.ZeroMemory(bytes); }
            Expect(InstallState.RepairTask);
            ExpectFailure(47,true,false);
            Expect(InstallState.Enrolled,true,true);
            return 0;
        }
        catch(Exception e){return Diagnostic(51,e);}
        finally
        {
            // Fixtures only; no paths supplied by external callers.
            if(Directory.Exists(root)) Directory.Delete(root,true);
            if(Directory.Exists(backup)) Directory.Delete(backup,true);
        }
    }

    private static bool IsExpectedTask(dynamic task,string arguments="--report")
    {
        if ((int)task.Definition.Actions.Count != 1) return false;
        dynamic action=task.Definition.Actions.Item(1);
        string path=(string)action.Path, args=(string)action.Arguments;
        string systemPowerShell=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"System32","WindowsPowerShell","v1.0","powershell.exe");
        if((int)task.Definition.Principal.LogonType!=5) return false;
        string userId=(string)task.Definition.Principal.UserId;
        if(!userId.Equals("SYSTEM",StringComparison.OrdinalIgnoreCase) && !userId.Equals("NT AUTHORITY\\SYSTEM",StringComparison.OrdinalIgnoreCase) && userId!="S-1-5-18") return false;
        if(path.Equals(Exe,StringComparison.OrdinalIgnoreCase)&&args==arguments) return true;
        return arguments=="--report"&&path.Equals(systemPowerShell,StringComparison.OrdinalIgnoreCase)&&
            args.Equals("-NoProfile -NonInteractive -File \""+OldScript+"\"",StringComparison.OrdinalIgnoreCase);
    }

    private static dynamic Register(dynamic folder,bool create,string name,string arguments,string description,string every,string limit)
    {
        dynamic service=Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service",true)!)!;
        service.Connect();
        dynamic task=service.NewTask(0);
        task.RegistrationInfo.Description=description;
        task.Principal.UserId="SYSTEM"; task.Principal.LogonType=5; task.Principal.RunLevel=1;
        task.Settings.MultipleInstances=2; task.Settings.ExecutionTimeLimit=limit; task.Settings.StartWhenAvailable=true;
        task.Settings.DisallowStartIfOnBatteries=false; task.Settings.StopIfGoingOnBatteries=false;
        dynamic trigger=task.Triggers.Create(1);
        trigger.StartBoundary=DateTime.Now.AddMinutes(1).ToString("yyyy-MM-ddTHH:mm:ss");
        trigger.Repetition.Interval=every; trigger.Enabled=true;
        dynamic action=task.Actions.Create(0); action.Path=Exe; action.Arguments=arguments; action.WorkingDirectory=Root;
        return folder.RegisterTaskDefinition(name,task,create?2:6,"SYSTEM",null,5,null);
    }

    internal static int Setup()
    {
        int stage=24;
        try
        {
            if(!IsElevated()||!Environment.Is64BitProcess) return 21;
            string source=Environment.ProcessPath??throw new InvalidOperationException();
            var state=InspectCurrent(out dynamic folder,out dynamic? oldTask,out dynamic? oldCommands,out Config? existing);
            // An order from IT in progress, such as a Windows update, is not cut short. Asking alone takes a second or two.
            for(int i=0;oldCommands is not null && (int)oldCommands.State==4;i++)
            {
                if(i==15) return 44;
                Thread.Sleep(1000);
            }
            if(state==InstallState.Incomplete)
            {
                if(MessageBox.Show("A previous incomplete monitoring installation was found. It has no enrollment configuration or scheduled task. Move the protected artifacts aside without deleting them and continue?","AnySpace V.4",MessageBoxButtons.YesNo,MessageBoxIcon.Warning)!=DialogResult.Yes) return 2;
                // Re-check state after the user's consent and immediately before the move.
                if(InspectCurrent(out folder,out oldTask,out oldCommands,out _)!=InstallState.Incomplete) return 49;
                stage=49;
                Directory.Move(Root,Root+".incomplete-"+Guid.NewGuid().ToString("N"));
                if(InspectCurrent(out folder,out oldTask,out oldCommands,out _)!=InstallState.Fresh) return 49;
                state=InstallState.Fresh;
            }
            bool upgrade=state is InstallState.Enrolled or InstallState.RepairTask;
            Config cfg;
            if(upgrade)
            {
                cfg=existing??throw new InvalidOperationException();
                string action=state==InstallState.RepairTask?"repair the missing monitoring task":"update monitoring";
                if(MessageBox.Show("Keep existing Property ("+cfg.property_name+") and "+action+"?\n\n"+
                    "This version also lets IT update Windows and Google Chrome, restart or shut down this computer from NHG OneSpace. Nothing else can be run on it.","AnySpace V.4",MessageBoxButtons.YesNo,MessageBoxIcon.Question)!=DialogResult.Yes) return 2;
            }
            else
            {
                stage=23;
                using var form=new EnrollmentForm();
                if(form.ShowDialog()!=DialogResult.OK) return 2;
                string property=form.PropertyName, code=form.TakeCode();
                stage=26;
                cfg=Enroll(code,property);
                code="";
                stage=24; CreateRoot();
                stage=27;
                File.WriteAllText(ConfigPath,JsonSerializer.Serialize(cfg),new UTF8Encoding(false));
                ProtectFile(ConfigPath);
            }
            stage=25;
            string staged=Path.Combine(Root,"new-"+Guid.NewGuid().ToString("N")+".exe");
            File.Copy(source,staged,false); ProtectFile(staged);
            string? oldXml=null, backup=null;
            bool registrationAttempted=false;
            try
            {
                if(upgrade && oldTask is not null)
                {
                    oldXml=(string)oldTask.Xml;
                    oldTask.Stop(0);
                }
                if(File.Exists(Exe))
                {
                    CheckFile(Exe);
                    backup=Path.Combine(Root,"backup-"+Guid.NewGuid().ToString("N")+".exe");
                    File.Move(Exe,backup);
                }
                File.Move(staged,Exe);
                stage=28; registrationAttempted=true;
                dynamic registered=Register(folder,oldTask is null,TaskName,"--report",
                    "AnySpace V.4 inventory and patch compliance reporting (read-only).","PT15M","PT12M");
                dynamic asking=Register(folder,oldCommands is null,CommandsTask,"--commands",
                    "Asks NHG OneSpace every 5 minutes whether IT has ordered a Windows update, a Google Chrome update, a restart or a shutdown of this computer. It can do nothing else.","PT5M","PT4H");
                registered.Run(null);
                asking.Run(null);
                MessageBox.Show("Monitoring installed. Check the first successful report in the console before deploying to another endpoint.","AnySpace");
                return 0;
            }
            catch
            {
                // Restore previous task and binary on upgrade whenever possible. No unrelated tasks or files are removed.
                if(upgrade)
                {
                    try
                    {
                        if(registrationAttempted)
                        {
                            dynamic? active=GetTask(folder);
                            if(active is not null && IsExpectedTask(active)) active.Stop(0);
                        }
                        if(backup is not null && File.Exists(backup))
                        {
                            if(File.Exists(Exe)) File.Delete(Exe);
                            File.Move(backup,Exe);
                        }
                        if(oldXml is not null) folder.RegisterTask(TaskName,oldXml,6,"SYSTEM",null,5,null);
                        // The program put back may be one that takes no commands.
                        if(oldCommands is null && GetTask(folder,CommandsTask) is not null) folder.DeleteTask(CommandsTask,0);
                    }
                    catch { return 29; }
                }
                return upgrade?29:stage;
            }
        }
        catch(StateException e) { return e.Status; }
        catch(Exception e) { return Diagnostic(stage,e); }
    }

    internal static int RunCommands()
    {
        byte[]? raw=null;
        try
        {
            if(!IsElevated()) return 21;
            raw=DecodeToken(LoadConfig());
            return Commands.Run(Encoding.UTF8.GetString(raw));
        }
        catch { return 30; }
        finally { if(raw is not null) CryptographicOperations.ZeroMemory(raw); }
    }

    internal static int Report()
    {
        byte[]? raw=null;
        try
        {
            if(!IsElevated()) return 21;
            var cfg=LoadConfig();
            raw=DecodeToken(cfg);
            var report=Inventory.Collect(Guid.Parse(cfg.device_id));
            using var response=Post("/report",Encoding.UTF8.GetString(raw),report).GetAwaiter().GetResult();
            return 0;
        }
        catch { return 30; }
        finally { if(raw is not null) CryptographicOperations.ZeroMemory(raw); }
    }
}
