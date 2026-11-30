import AppKit
import ApplicationServices
import Carbon
import Foundation

// Prepared only. Execution requires the user's explicit authorization to use
// native physical-key events. It never requests or changes OS permissions.
struct Step:Decodable {
    let action:String
    let text:String?
    let option:Bool?
    let shift:Bool?
}
struct Fixture:Decodable {let id:Int;let expected:String;let corePass:Bool;let steps:[Step]}
struct Plan:Decodable {let fixtures:[Fixture]}
let args=CommandLine.arguments
let preflight:[String:Any] = ["postingGranted":CGPreflightPostEventAccess(),"accessibilityGranted":AXIsProcessTrusted(),"requestsPermissions":false]
func emit(_ value:[String:Any]) {
    let data=try! JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys])
    print(String(decoding:data,as:UTF8.self))
    let report=URL(fileURLWithPath:"/private/tmp/eggime-key-replay-report.json")
    try? data.write(to:report,options:.atomic)
    try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:report.path)
}
if args.contains("--preflight") {emit(preflight);exit(0)}
guard args.count==6 else {emit(["error":"Usage: replay plan.json document.txt source-id first-id last-id; or --preflight"]);exit(64)}
guard CGPreflightPostEventAccess(),AXIsProcessTrusted() else {emit(preflight);exit(2)}
let document=URL(fileURLWithPath:args[2]).standardizedFileURL
let project=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let permittedDocument=project.appendingPathComponent("Verification/EggIME-50-native.txt").resolvingSymlinksInPath()
guard Bundle.main.bundleURL.pathExtension=="app",document.resolvingSymlinksInPath()==permittedDocument,
      FileManager.default.fileExists(atPath:document.path),
      let first=Int(args[4]),let last=Int(args[5]),first>0,last>=first,last-first<5 else {exit(64)}
let plan=try JSONDecoder().decode(Plan.self,from:Data(contentsOf:URL(fileURLWithPath:args[1])))
let chosen=plan.fixtures.filter{(first...last).contains($0.id)}
guard chosen.count==last-first+1,chosen.allSatisfy(\.corePass) else {exit(65)}
let codes:[String:CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,"]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"l":37,"j":38,"'":39,"k":40,";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47," ":49]
let actions:[String:CGKeyCode] = ["enter":36,"tab":48,"escape":53,"left":123,"right":124,"down":125,"up":126,"home":115,"end":119,"pageUp":116,"pageDown":121]
guard let textEditURL=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.TextEdit") else {exit(66)}
let configuration=NSWorkspace.OpenConfiguration();configuration.activates=true
var openFinished=false
var application:NSRunningApplication?
NSWorkspace.shared.open([document],withApplicationAt:textEditURL,configuration:configuration) {app,_ in
    application=app;openFinished=true
}
let deadline=Date().addingTimeInterval(5)
while !openFinished && Date()<deadline {_=RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.05))}
guard let application else {exit(66)}
let ax=AXUIElementCreateApplication(application.processIdentifier)
func targetIsFocused()->Bool {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier==application.processIdentifier else {return false}
    var window:CFTypeRef?
    guard AXUIElementCopyAttributeValue(ax,kAXFocusedWindowAttribute as CFString,&window) == .success,
          let window,CFGetTypeID(window)==AXUIElementGetTypeID() else {return false}
    var value:CFTypeRef?
    let element=unsafeBitCast(window,to:AXUIElement.self)
    guard AXUIElementCopyAttributeValue(element,kAXDocumentAttribute as CFString,&value) == .success,
          let name=value as? String,let url=URL(string:name),
          url.standardizedFileURL==document else {return false}
    // A matching document window can still have its Find/search field focused.
    // Require the document body's text area and its owning verified window.
    var focused:CFTypeRef?
    guard AXUIElementCopyAttributeValue(ax,kAXFocusedUIElementAttribute as CFString,&focused) == .success,
          let focused,CFGetTypeID(focused)==AXUIElementGetTypeID() else {return false}
    let body=unsafeBitCast(focused,to:AXUIElement.self)
    var role:CFTypeRef?
    guard AXUIElementCopyAttributeValue(body,kAXRoleAttribute as CFString,&role) == .success,
          role as? String == kAXTextAreaRole as String else {return false}
    var owningWindow:CFTypeRef?
    guard AXUIElementCopyAttributeValue(body,kAXWindowAttribute as CFString,&owningWindow) == .success,
          let owningWindow,CFGetTypeID(owningWindow)==AXUIElementGetTypeID(),
          CFEqual(owningWindow,window) else {return false}
    return true
}
guard targetIsFocused() else {emit(["error":"Independent test document body is not the focused text area in the verified native window; no events posted."]);exit(67)}
let filter=[kTISPropertyInputSourceID as String:args[3]] as CFDictionary
guard let input=(TISCreateInputSourceList(filter,false)?.takeRetainedValue() as? [TISInputSource])?.first,
      TISSelectInputSource(input)==noErr else {emit(["error":"Source is not already enabled; no enable or permission request was attempted."]);exit(68)}
let eventSource=CGEventSource(stateID:.hidSystemState)
func send(_ code:CGKeyCode,flags:CGEventFlags=[]) throws {
    guard targetIsFocused() else {throw NSError(domain:"EggIMETestFocus",code:1)}
    guard let down=CGEvent(keyboardEventSource:eventSource,virtualKey:code,keyDown:true),
          let up=CGEvent(keyboardEventSource:eventSource,virtualKey:code,keyDown:false) else {throw NSError(domain:"EggIMETestEvents",code:1)}
    down.flags=flags;up.flags=[]
    down.post(tap:.cghidEventTap);Thread.sleep(forTimeInterval:0.025)
    up.post(tap:.cghidEventTap);Thread.sleep(forTimeInterval:0.025)
}
var sent=0
for fixture in chosen {
    for step in fixture.steps {
        guard step.action != "backspace",step.action != "deleteForward" else {exit(69)}
        if step.action=="text" {
            guard let text=step.text,text.count==1,let code=codes[text.lowercased()] else {exit(70)}
            var flags:CGEventFlags=[]
            if step.option==true {flags.insert(.maskAlternate)}
            if step.shift==true || text.first?.isUppercase==true {flags.insert(.maskShift)}
            try send(code,flags:flags)
        } else {
            guard let code=actions[step.action] else {exit(70)}
            try send(code)
        }
        sent += 1
    }
    // The replay already ends with composition Enter. This second Enter must
    // reach the host as a newline, rather than silently completing old input.
    try send(36)
    sent += 1
}
emit(["firstID":first,"lastID":last,"eventsSent":sent,"backspaces":0,"deletes":0,"document":document.path,"nativeOutputStillRequiresReadback":true])
