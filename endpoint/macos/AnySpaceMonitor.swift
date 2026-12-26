import Foundation
import AppKit
import Security
import Darwin

let api = "https://one.nhgspace.com/api/anyspace"
let service = "com.nhg.anyspace.endpoint.v3"
let account = "enrollment"
struct Enrollment: Codable { var device_id: String; var property_name: String; var token: String; var enabled: Bool }
enum Failure: Error { case unknown, keychain, network }
let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account]
func load() throws -> Enrollment? {
    var q=query
    q[kSecReturnData as String]=true
    q[kSecMatchLimit as String]=kSecMatchLimitOne
    q[kSecUseAuthenticationUI as String]=kSecUseAuthenticationUIFail
    var result: CFTypeRef?
    let status=SecItemCopyMatching(q as CFDictionary,&result)
    if status==errSecItemNotFound { return nil }
    guard status==errSecSuccess,let data=result as? Data else {throw Failure.keychain}
    let cfg=try JSONDecoder().decode(Enrollment.self,from:data)
    guard UUID(uuidString:cfg.device_id) != nil,!cfg.property_name.isEmpty,!cfg.token.isEmpty else {throw Failure.keychain}
    return cfg
}
func save(_ cfg: Enrollment) throws {
    let data=try JSONEncoder().encode(cfg)
    var add=query
    add[kSecValueData as String]=data
    let status=SecItemAdd(add as CFDictionary,nil)
    if status==errSecDuplicateItem {
        guard SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)==errSecSuccess else {throw Failure.keychain}
    } else if status != errSecSuccess {throw Failure.keychain}
}
final class NoRedirect: NSObject,URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
func post(_ path:String,_ token:String,_ body:[String:Any]?=nil) throws -> [String:Any] {
    guard ["/enrollment-options","/enroll","/report"].contains(path), !token.isEmpty else {throw Failure.network}
    let config=URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest=30; config.timeoutIntervalForResource=35
    let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    defer {session.finishTasksAndInvalidate()}
    var request=URLRequest(url:URL(string:api+path)!)
    request.httpMethod="POST";request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
    if let body=body {request.httpBody=try JSONSerialization.data(withJSONObject:body); request.setValue("application/json",forHTTPHeaderField:"Content-Type")}
    let sem=DispatchSemaphore(value:0)
    var response:[String:Any]?=nil
    let task=session.dataTask(with:request) {data,res,error in
        defer {sem.signal()}
        guard error==nil,let http=res as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {return}
        if path=="/report" {response=[:];return}
        guard let data=data,data.count<=65536 else {return}
        response=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
    }
    task.resume()
    if sem.wait(timeout:.now()+36) == .timedOut {task.cancel();throw Failure.network}
    guard let result=response else {throw Failure.network}
    return result
}
func read(_ executable:String,_ arguments:[String],timeout:Double=12) -> String? {
    let p=Process();p.executableURL=URL(fileURLWithPath:executable);p.arguments=arguments
    var env=ProcessInfo.processInfo.environment;env["LC_ALL"]="C";env["LANG"]="C";p.environment=env
    let pipe=Pipe();p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
    let sem=DispatchSemaphore(value:0)
    p.terminationHandler={_ in sem.signal()}
    do {try p.run()} catch {return nil}
    let readDone=DispatchSemaphore(value:0)
    var buffer=Data()
    DispatchQueue.global().async {buffer=pipe.fileHandleForReading.readDataToEndOfFile();readDone.signal()}
    if sem.wait(timeout:.now()+timeout) == .timedOut {p.terminate();return nil}
    if readDone.wait(timeout:.now()+2) == .timedOut || p.terminationStatus != 0 || buffer.count>2_000_000{return nil}
    return String(data:buffer,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)
}
let null=NSNull()
func tri(_ text:String?,_ yes:String,_ no:String)->Any{
    guard let t=text?.lowercased() else{return null}
    if t.contains(no.lowercased()){return false}
    if t.contains(yes.lowercased()){return true}
    return null
}
func versionAt(_ path:String)->String? {
    guard let dict=NSDictionary(contentsOfFile:path) else{return nil}
    return dict["CFBundleShortVersionString"] as? String ?? dict["CFBundleVersion"] as? String
}
func inventory(_ id:String,scanUpdates:Bool)->[String:Any] {
    var errors=[String]()
    let version=read("/usr/bin/sw_vers",["-productVersion"])
    let build=read("/usr/bin/sw_vers",["-buildVersion"])
    let arch=read("/usr/bin/uname",["-m"])
    let memory=read("/usr/sbin/sysctl",["-n","hw.memsize"]).flatMap{UInt64($0)}
    let cpus=read("/usr/sbin/sysctl",["-n","hw.logicalcpu"]).flatMap{Int($0)}
    let model=read("/usr/sbin/sysctl",["-n","hw.model"])
    var os:Any=null,hardware:Any=null,disks:Any=null,ips:Any=null,software:Any=null,firewall:Any=null,patches:Any=null
    if let v=version,let b=build,let a=arch {os=["Caption":"macOS "+v,"Version":v,"BuildNumber":b,"OSArchitecture":a]} else{errors.append("os")}
    if let m=model,let n=memory,let c=cpus {hardware=["Manufacturer":"Apple","Model":m,"TotalPhysicalMemory":n,"NumberOfLogicalProcessors":c] as [String:Any]} else{errors.append("hardware")}
    if let values=try? URL(fileURLWithPath:"/").resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityKey]),let total=values.volumeTotalCapacity,let free=values.volumeAvailableCapacity {
        disks=[["drive":"/","size_bytes":total,"free_bytes":free]]
    }else{errors.append("disks")}
    var ifaddr:UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&ifaddr)==0 {
        defer{freeifaddrs(ifaddr)}
        var addresses=Set<String>();var current=ifaddr
        while let ptr=current {
            let item=ptr.pointee
            if let addr=item.ifa_addr,addr.pointee.sa_family==UInt8(AF_INET),(item.ifa_flags & UInt32(IFF_UP)) != 0,(item.ifa_flags & UInt32(IFF_LOOPBACK))==0 {
                var host=[CChar](repeating:0,count:Int(NI_MAXHOST))
                if getnameinfo(addr,socklen_t(addr.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST)==0 {
                    let value=String(cString:host)
                    if !value.hasPrefix("169.254."){addresses.insert(value)}
                }
            }
            current=item.ifa_next
        }
        ips=Array(addresses.sorted().prefix(32))
    }else{errors.append("network")}
    var apps=[[String:Any]]()
    for folder in ["/Applications","/System/Applications"] {
        if let items=try? FileManager.default.contentsOfDirectory(atPath:folder) {
            for item in items where item.hasSuffix(".app") {
                let path=folder+"/"+item+"/Contents/Info.plist"
                if let info=NSDictionary(contentsOfFile:path) {
                    let name=info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? item
                    apps.append(["name":name,"version":versionAt(path) ?? "","publisher":""])
                }
            }
        }else{errors.append("software")}
    }
    if !apps.isEmpty{software=Array(apps.prefix(1500))}else{errors.append("software")}
    let fw=read("/usr/libexec/ApplicationFirewall/socketfilterfw",["--getglobalstate"])
    if let state=tri(fw,"enabled","disabled") as? Bool {
        firewall=[["name":"Application Firewall","enabled":state ? "True":"False"]]
    }else{errors.append("firewall")}
    if scanUpdates,let updates=read("/usr/sbin/softwareupdate",["--list"],timeout:90) {
        let labels=updates.components(separatedBy:"\n").compactMap {line -> String? in
            let t=line.trimmingCharacters(in:.whitespaces)
            return t.hasPrefix("* Label: ") ? String(t.dropFirst(9)):nil
        }
        if !labels.isEmpty || updates.contains("No new software available") {
            patches=["missing_count":labels.count,"missing":labels.prefix(500).map{["title":$0,"kb":[],"severity":null] as [String:Any]}] as [String:Any]
        }else{errors.append("patches")}
    }else{errors.append("patches")}
    let security:[String:Any]=[
        "gatekeeper_enabled":tri(read("/usr/sbin/spctl",["--status"]),"assessments enabled","assessments disabled"),
        "filevault_enabled":tri(read("/usr/bin/fdesetup",["status"]),"FileVault is On","FileVault is Off"),
        "sip_enabled":tri(read("/usr/bin/csrutil",["status"]),"status: enabled","status: disabled"),
        "xprotect_version":(versionAt("/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist") ?? versionAt("/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist")).map { $0 as Any } ?? null
    ]
    return ["schema_version":1,"platform":"macos","device_id":id,"collected_at":ISO8601DateFormatter().string(from:Date()),"hostname":ProcessInfo.processInfo.hostName,"ip_addresses":ips,"os":os,"hardware":hardware,"disks":disks,"software":software,"defender":null,"firewall":firewall,"antivirus":null,"local_users":null,"patches":patches,"mac_security":security,"errors":Array(Set(errors))] as [String:Any]
}
func notify(_ message:String){let a=NSAlert();a.messageText="AnySpace V.3";a.informativeText=message;a.addButton(withTitle:"OK");a.runModal()}
func enroll() throws -> Int32 {
    if let c=try load(){notify("Already enrolled to "+c.property_name+". Use the existing enrollment; no new device created.");return 0}
    NSApplication.shared.setActivationPolicy(.accessory);NSApplication.shared.activate(ignoringOtherApps:true)
    let alert=NSAlert();alert.messageText="Enroll Mac for AnySpace monitoring"
    alert.informativeText="IT-authorized property enrollment. Reports device, software, storage, IP, update and observable security status while AnySpace is open. No remote commands or policy changes."
    let code=NSSecureTextField(frame:NSRect(x:0,y:0,width:300,height:24));alert.accessoryView=code
    alert.addButton(withTitle:"Load properties");alert.addButton(withTitle:"Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else{return 2}
    let token=code.stringValue.trimmingCharacters(in:.whitespacesAndNewlines);code.stringValue=""
    guard !token.isEmpty,token.count<=512 else{return 4}
    let response=try post("/enrollment-options",token)
    guard let properties=response["properties"] as? [String],!properties.isEmpty,properties.count<=500 else{throw Failure.network}
    let picker=NSPopUpButton(frame:NSRect(x:0,y:0,width:300,height:26));picker.addItems(withTitles:properties)
    let choose=NSAlert();choose.messageText="Choose property";choose.informativeText="Select the property authorized for this Mac.";choose.accessoryView=picker
    choose.addButton(withTitle:"Enroll");choose.addButton(withTitle:"Cancel")
    guard choose.runModal() == .alertFirstButtonReturn,let property=picker.titleOfSelectedItem else{return 2}
    let enrolled=try post("/enroll",token,["property_name":property])
    guard let id=enrolled["device_id"] as? String,UUID(uuidString:id) != nil,let returned=enrolled["property_name"] as? String,returned==property,let credential=enrolled["token"] as? String,!credential.isEmpty else{throw Failure.network}
    try save(Enrollment(device_id:id,property_name:returned,token:credential,enabled:true))
    notify("Enrolled. Verify the first report in OneSpace before expanding deployment.")
    return 0
}
do {
    guard CommandLine.arguments.count==2 else{exit(4)}
    switch CommandLine.arguments[1] {
    case "--status":
        guard let cfg=try load() else{exit(3)}
        exit(cfg.enabled ? 0:2)
    case "--enroll": exit(try enroll())
    case "--pause","--resume":
        guard var cfg=try load() else{exit(3)}
        cfg.enabled=CommandLine.arguments[1]=="--resume";try save(cfg);exit(0)
    case "--report":
        guard let cfg=try load(),cfg.enabled else{exit(2)}
        _=try post("/report",cfg.token,inventory(cfg.device_id,scanUpdates:true));exit(0)
    case "--test-inventory":
        let report=inventory(UUID().uuidString,scanUpdates:false)
        guard JSONSerialization.isValidJSONObject(report),report["platform"] as? String=="macos",report["os"] is [String:Any], report["hardware"] is [String:Any] else{exit(5)}
        exit(0)
    default:exit(4)
    }
}catch {if CommandLine.arguments.last=="--enroll"{notify("Enrollment could not complete. Check code, network or Keychain access with IT. No credentials are logged.")};exit(6)}
