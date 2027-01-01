import AppKit
import CoreImage
import Carbon.HIToolbox
import ServiceManagement
import AVFoundation
import ScreenCaptureKit

// Only these thin adapters know about AppKit, TCC and ScreenCaptureKit.
// String results are owned by Rust and returned to bn_free.
@_cdecl("bn_free") public func releaseString(_ s: UnsafeMutablePointer<CChar>?) { free(s) }
public typealias MenuChoice = @convention(c) (Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
private final class ChoiceTarget: NSObject {
    let choice: MenuChoice
    init(_ choice: @escaping MenuChoice) { self.choice = choice }
    @objc func select(_ sender: NSMenuItem) {
        if sender.menu?.autoenablesItems == false {sender.state = .on;return}
        if [10,12,13].contains(sender.tag) {restoreWorkspace()}
        let id = (sender.representedObject as? String) ?? ""
        id.withCString { key in sender.title.withCString { choice(Int32(sender.tag),key,$0) } }
    }
    func item(_ title: String, _ symbol: String?, _ tag: Int, checked: Bool=false, app: String?=nil) -> NSMenuItem {
        let item=NSMenuItem(title:title,action:#selector(select(_:)),keyEquivalent:"")
        item.target=self
        item.tag=tag
        item.representedObject=app
        item.state=checked ? .on : .off
        if let symbol {item.image=NSImage(systemSymbolName:symbol,accessibilityDescription:title)}
        return item
    }
}
// GPUI creates a titled NSPanel even when the title bar is hidden. Remove
// that frame only on the dictation popup, keeping the insertion target active.
@_cdecl("bn_borderless_panel") public func borderlessPanel(_ pointer:UnsafeMutableRawPointer) {
    let view=Unmanaged<NSView>.fromOpaque(pointer).takeUnretainedValue()
    guard let panel=view.window as? NSPanel, panel.styleMask.contains(.nonactivatingPanel) else{return}
    panel.styleMask = [.borderless, .nonactivatingPanel]
    panel.isOpaque=false
    panel.backgroundColor = .clear
    panel.hasShadow=false
}

private weak var workspaceWindow:NSWindow?
private func restoreWorkspace(){
    NSApp.setActivationPolicy(.regular)
    workspaceWindow?.makeKeyAndOrderFront(nil)
}
@_cdecl("bn_hide_workspace") public func hideWorkspace(){
    guard statusItem != nil else {return}
    for window in NSApp.windows where window.styleMask.contains(.titled) && window.isVisible {
        if window.title == "باب‌نویس" { workspaceWindow = window }
        window.orderOut(nil)
    }
    NSApp.setActivationPolicy(.accessory)
}
// A clipped, non-interactive backdrop above the editor and under the
// window controls. Fade out the blur near the transparent window edges.
private final class PaperFrost: NSView {
    private var style: (Bool,Bool)?
    private let edge=CAGradientLayer()
    private let divider=CALayer()
    func hide() {
        guard !isHidden else{return}
        isHidden=true
        backgroundFilters=[]
        style=nil
    }
    override func layout() {
        super.layout()
        edge.frame=bounds
        let hairline=1/(window?.backingScaleFactor ?? 1)
        divider.frame=CGRect(x:0,y:0,width:bounds.width,height:hairline)
    }
    func tint(_ dark:Bool) {
        let opaque=NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if let style, style==(dark,opaque) {return}
        style=(dark,opaque)
        wantsLayer=true
        clipsToBounds=true
        layer?.masksToBounds=true
        // A tinted scroll edge keeps white text from bleeding through the
        // toolbar. Keep the lower edge slightly more legible than the top.
        let color=inkColor(dark ? 0x1d2542 : 0xfffdf9)
        edge.colors=[CGFloat(0.86),0.79,0.87,1].map {
            color.withAlphaComponent(opaque ? 1 : $0).cgColor
        }
        edge.locations=[0,0.28,0.86,1]
        edge.startPoint=CGPoint(x:0.5,y:0)
        edge.endPoint=CGPoint(x:0.5,y:1)
        divider.backgroundColor=NSColor(white:dark ? 1 : 0,alpha:0.09).cgColor
        if edge.superlayer == nil {
            layer?.addSublayer(edge)
            layer?.addSublayer(divider)
        }
        needsLayout=true
        if !opaque, let filter=CIFilter(name:"CIGaussianBlur") {
            filter.setValue(3.2,forKey:kCIInputRadiusKey)
            backgroundFilters=[filter]
        } else {backgroundFilters=[]}
    }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}
// AppKit owns hit testing for the controls in the title-bar drag region.
private final class SidebarControls: NSView {
    private let frost=PaperFrost()
    private var leading:NSLayoutConstraint?
    private var frostLeft:NSLayoutConstraint!
    private var frostRight:NSLayoutConstraint!
    func place(_ width:CGFloat, _ hidden:Bool, _ amount:CGFloat, _ dark:Bool) {
        if let leading, let frame=superview, let window {
            let end = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
                .map { frame.convert($0.bounds, from:$0).maxX }.max() ?? 80
            let inset = max(92, end + 12)
            if leading.constant != inset { leading.constant=inset }
        }
        let sidebarWidth=hidden ? 0 : width
        guard amount > 0 else {frost.hide();return}
        frostLeft.constant=english ? sidebarWidth : 0
        frostRight.constant=english ? 0 : -sidebarWidth
        frost.tint(dark)
        frost.alphaValue=amount
        frost.isHidden=false
    }
    func detach() { frost.removeFromSuperview(); removeFromSuperview() }
    var callback: MenuChoice?
    let toggle = NSButton()
    let search = NSButton()
    var english = false
    func attach(to frameView:NSView) {
        translatesAutoresizingMaskIntoConstraints=false
        frameView.addSubview(self,positioned:.above,relativeTo:nil)
        let edge=english ? leftAnchor.constraint(equalTo:frameView.leftAnchor,constant:92)
                         : rightAnchor.constraint(equalTo:frameView.rightAnchor,constant:-10)
        if english { leading=edge }
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo:frameView.topAnchor,constant:10),
            edge,
            widthAnchor.constraint(equalToConstant:62),
            heightAnchor.constraint(equalToConstant:32)
        ])
        // Above the document, below the native traffic lights and draggable title bar.
        frost.translatesAutoresizingMaskIntoConstraints=false
        frost.isHidden=true
        frameView.addSubview(frost,positioned:.above,relativeTo:frameView.window?.contentView)
        frostLeft=frost.leftAnchor.constraint(equalTo:frameView.leftAnchor)
        frostRight=frost.rightAnchor.constraint(equalTo:frameView.rightAnchor)
        NSLayoutConstraint.activate([
            frostLeft,frostRight,frost.topAnchor.constraint(equalTo:frameView.topAnchor),
            frost.heightAnchor.constraint(equalToConstant:50)
        ])
        for (index,button) in [toggle,search].enumerated() {
            button.frame=NSRect(x:CGFloat(index*31),y:1,width:30,height:30)
            button.bezelStyle = .regularSquare
            button.isBordered=false
            button.imagePosition = .imageOnly
            button.tag=15+index
            button.target=self
            button.action = #selector(press(_:))
            addSubview(button)
        }
    }
    @objc func press(_ sender:NSButton) {
        "".withCString {callback?(Int32(sender.tag),$0,$0)}
    }
    struct Style: Equatable {
        let hidden:Bool, searching:Bool, muted:UInt32, accent:UInt32
    }
    var lastState:Style?
    func update(_ hidden:Bool, _ searching:Bool, _ muted:UInt32, _ accent:UInt32) {
        let state=Style(hidden:hidden,searching:searching,muted:muted,accent:accent)
        guard state != lastState else{return}
        lastState=state
        func configure(_ b:NSButton,_ symbol:String,_ label:String,_ color:UInt32) {
            b.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)
            b.symbolConfiguration = .init(pointSize:13,weight:.regular)
            b.contentTintColor=inkColor(color)
            b.toolTip=label
            b.setAccessibilityLabel(label)
        }
        let show=english ? "Show sidebar":"نمایش نوار کناری"
        let hide=english ? "Hide sidebar":"پنهان کردن نوار کناری"
        configure(toggle,english ? "sidebar.left":"sidebar.right",hidden ? show:hide,muted)
        configure(search,"magnifyingglass",english ? "Search sheets (⌘F)":"جست‌وجو در برگه‌ها (⌘F)",searching ? accent:muted)
    }
}
private weak var sidebarControls: SidebarControls?
@_cdecl("bn_sidebar") public func sidebar(_ callback:@escaping MenuChoice,_ english:Bool,_ hidden:Bool,_ searching:Bool,_ muted:UInt32,_ accent:UInt32,_ width:Double,_ frost:Double,_ dark:Bool)->Bool{
    if let controls=sidebarControls, controls.english == english {
        controls.place(width,hidden,frost,dark)
        controls.update(hidden,searching,muted,accent)
        return true
    }
    guard let window=NSApp.windows.first(where:{$0.title=="باب‌نویس" && $0.styleMask.contains(.titled)}) else{return false}
    guard let frameView=window.contentView?.superview else{return false}
    sidebarControls?.detach()
    let controls=SidebarControls()
    controls.english=english
    controls.callback=callback
    controls.attach(to:frameView)
    controls.place(width,hidden,frost,dark)
    controls.update(hidden,searching,muted,accent)
    sidebarControls=controls
    return true
}
private var statusTarget: ChoiceTarget?
private var statusItem: NSStatusItem?
@_cdecl("bn_status") public func installStatus(_ choice:@escaping MenuChoice) -> Bool {
    NSLog("Bobnevis dictation accessibility at startup: %@", AXIsProcessTrusted() ? "allowed" : "not allowed")
    let target = ChoiceTarget(choice)
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    guard let button = item.button else {return false}
    statusTarget = target
    statusItem = item
    if let url = Bundle.main.url(forResource: "Pip", withExtension: "png"),
       let pip = NSImage(contentsOf: url) {
        pip.size = NSSize(width: 20, height: 20)
        pip.accessibilityDescription = "باب‌نویس"
        button.image = pip
    } else {
        button.image = NSImage(systemSymbolName:"waveform",accessibilityDescription:"باب‌نویس")
    }
    if button.image == nil {button.title = "باب‌نویس"}
    button.toolTip = "باب‌نویس"
    let menu = NSMenu()
    menu.userInterfaceLayoutDirection = englishUI ? .leftToRight : .rightToLeft
    menu.addItem(target.item((englishUI ? "Show Bobnevis" : "نمایش باب‌نویس"),"macwindow",10))
    menu.addItem(target.item((englishUI ? "Start dictation" : "شروع دیکته"),"mic",11))
    menu.addItem(target.item((englishUI ? "Insert last dictation" : "درج آخرین دیکته"),"doc.on.clipboard",14))
    menu.addItem(target.item((englishUI ? "Settings…" : "تنظیمات…"),"gearshape",12))
    menu.addItem(.separator())
    menu.addItem(target.item((englishUI ? "Quit Bobnevis" : "خروج کامل"),"power",13))
    item.menu = menu
    return true
}
@_cdecl("bn_status_state") public func statusState(_ recording:Bool, _ speaking:Bool, _ busy:Bool) {
    guard let item = statusItem else {return}
    item.button?.title = recording || speaking ? " ●" : (busy ? " …" : "")
    item.menu?.item(withTag:11)?.title = speaking ? (englishUI ? "Finish dictation" : "پایان دیکته") : (englishUI ? "Start dictation" : "شروع دیکته")
}
@_cdecl("bn_source_running") public func sourceRunning(_ id:UnsafePointer<CChar>) -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier:String(cString:id)).contains { !$0.isTerminated }
}
@_cdecl("bn_audio_apps") public func audioApps()->UnsafeMutablePointer<CChar>? {
    var seen=Set<String>()
    let apps=NSWorkspace.shared.runningApplications.compactMap { app -> (String,String)? in
        guard app.activationPolicy == .regular, !app.isTerminated,
              let id=app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              let name=app.localizedName, seen.insert(id).inserted else {return nil}
        return (id,name.components(separatedBy:.controlCharacters).joined(separator:" "))
    }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    return strdup(apps.map{"\($0.0)\t\($0.1)"}.joined(separator:"\n"))
}
@_cdecl("bn_focus") public func focus() -> Int32 {
    NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
}
// Take the destination snapshot at Finish. Recheck it after the decoder drains.
// No keystrokes or clipboard changes take place during the live preview.
private var original: AXUIElement?
private var originalSelection: CFRange?
private func selection(_ element: AXUIElement) -> CFRange? {
    guard let value = attribute(element, kAXSelectedTextRangeAttribute),
          CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var range = CFRange()
    guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
    return range
}
private func unchangedSelection(_ field: AXUIElement) -> Bool {
    let now = selection(field)
    return (now?.length ?? 0) == 0 && originalSelection?.location == now?.location
        && originalSelection?.length == now?.length
}
private weak var localField: SheetText?
private var localRange = NSRange(location:0,length:0)
private func attribute(_ field:AXUIElement,_ key:String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(field,key as CFString,&value) == .success else {return nil}
    return value
}
// Herdr's GPUI editor exposes the window as the focused element and provides
// Edit > Paste. Only accept that opaque target in the app we know supports it.
private func herdrWindow(_ bundle:String?, _ role:String) -> Bool {
    bundle == "dev.herdr.app" && role == kAXWindowRole
}
private func isHerdrWindow(_ pid:Int32,_ element:AXUIElement) -> Bool {
    herdrWindow(NSRunningApplication(processIdentifier:pid)?.bundleIdentifier,
                attribute(element,kAXRoleAttribute) as? String ?? "")
}
private enum Browser: String {
    case zen = "app.zen-browser.zen"
    case helium = "net.imput.helium"
    init?(_ pid:Int32) {
        guard let id=NSRunningApplication(processIdentifier:pid)?.bundleIdentifier else{return nil}
        self.init(rawValue:id)
    }
}
// Gecko starts exposing the page's accessible controls when a client
// requests the application role. Give it the duration of the dictation
// to populate the tree. The actual field is still chosen at Finish.
@_cdecl("bn_prepare_destination") public func prepareDestination() {
    let pid=focus()
    guard pid>0, Browser(pid) == .zen, AXIsProcessTrusted() else{return}
    let app=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.12)
    _ = attribute(app,kAXRoleAttribute)
}
private func safeControl(_ role:String,_ subrole:String,_ protected:Bool,_ enabled:Bool) -> Bool {
    !role.isEmpty && !subrole.lowercased().contains("secure") &&
        !role.lowercased().contains("secure") && !protected && enabled
}
private func controlRole(_ element:AXUIElement) -> String? {
    let role=attribute(element,kAXRoleAttribute) as? String ?? ""
    let subrole=attribute(element,kAXSubroleAttribute) as? String ?? ""
    guard safeControl(role,subrole,attribute(element,"AXProtectedContent") as? Bool == true,
                      attribute(element,kAXEnabledAttribute) as? Bool != false) else{return nil}
    return role
}
private func elementAttribute(_ element:AXUIElement,_ key:String) -> AXUIElement? {
    guard let value=attribute(element,key), CFGetTypeID(value)==AXUIElementGetTypeID() else{return nil}
    return (value as! AXUIElement)
}

// Look up ordinary Paste by its shortcut, independent of the browser's UI
// language. AX uses zero for Command alone (Shift-Command-V is a different action).
private func isPasteShortcut(_ key:String?,_ modifiers:Int?) -> Bool {
    key?.lowercased() == "v" && modifiers == 0
}
private func pasteMenuAction(_ pid:Int32) -> (() -> AXError)? {
    let app=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.12)
    guard let bar=attribute(app,kAXMenuBarAttribute),CFGetTypeID(bar)==AXUIElementGetTypeID(),
          let menus=attribute(bar as! AXUIElement,kAXChildrenAttribute) as? [AXUIElement] else{return nil}
    // Edit follows File. Stay out of the history and bookmarks menus.
    for entry in menus.prefix(4).reversed() {
        guard let menu=(attribute(entry,kAXChildrenAttribute) as? [AXUIElement])?.first,
              let items=attribute(menu,kAXChildrenAttribute) as? [AXUIElement] else{continue}
        for item in items {
            guard let key=attribute(item,kAXMenuItemCmdCharAttribute) as? String,
                  isPasteShortcut(key,attribute(item,kAXMenuItemCmdModifiersAttribute) as? Int)
                  else{continue}
            guard (attribute(item,kAXEnabledAttribute) as? Bool) == true else{return nil}
            return { AXUIElementPerformAction(item,kAXPressAction as CFString) }
        }
    }
    return nil
}
private func focused(_ pid:Int32) -> AXUIElement? {
    guard pid>0,AXIsProcessTrusted(),focus()==pid else{return nil}
    let app=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.12)
    let browser=Browser(pid)
    if browser == .zen { _ = attribute(app,kAXRoleAttribute) }
    var candidate=elementAttribute(app,kAXFocusedUIElementAttribute)
    if candidate == nil,NSRunningApplication(processIdentifier:pid)?.bundleIdentifier=="dev.herdr.app" {
        candidate=elementAttribute(app,kAXFocusedWindowAttribute)
    }
    guard let element=candidate else{return nil}
    AXUIElementSetMessagingTimeout(element,0.12)
    guard let role=controlRole(element) else{return nil}
    if role==kAXWindowRole {
        return isHerdrWindow(pid,element) && !IsSecureEventInputEnabled() ? element : nil
    }
    if [kAXTextFieldRole,kAXTextAreaRole,kAXComboBoxRole].contains(role) {return element}
    // A rich editor can expose the focused paragraph or a text leaf.
    // Bind to its actual editable container, never the entire web page.
    if browser != nil, let editor=elementAttribute(element,"AXEditableAncestor") {
        var owner:pid_t=0
        guard AXUIElementGetPid(editor,&owner) == .success, owner==pid,
              let parentRole=controlRole(editor), parentRole != kAXWindowRole, parentRole != "AXWebArea"
              else{return nil}
        return editor
    }
    if attribute(element,"AXEditable") as? Bool == true {return element}
    return browser == nil && selection(element) != nil ? element : nil
}
@_cdecl("bn_tone") public func tone(_ start:Bool){
    NSSound(named:NSSound.Name(start ? "Tink" : "Pop"))?.play()
}
@_cdecl("bn_app_name") public func destinationName()->UnsafeMutablePointer<CChar>? {
    guard let name=NSWorkspace.shared.frontmostApplication?.localizedName else{return nil}
    return strdup(name)
}
private func snapshotLocal(_ responder:NSResponder?) -> Bool {
    localField=nil
    guard let field=responder as? SheetText,field.isEditable else{return false}
    localField=field
    localRange=field.selectedRange()
    return true
}
private func insertLocal(_ text:String, _ responder:NSResponder?) -> Bool {
    defer { localField=nil }
    guard let field=localField,responder === field,field.isEditable,
          !field.isHiddenOrHasHiddenAncestor,!field.hasMarkedText(),
          localRange==field.selectedRange(),localRange.length==0 else{return false}
    field.insertText(text,replacementRange:localRange)
    return true
}
@_cdecl("bn_target") public func target() -> Int32 {
    original=nil
    localField=nil
    let pid=focus()
    if pid==getpid(){
        return snapshotLocal(NSApp.keyWindow?.firstResponder) ? pid : 0
    }
    original=focused(pid)
    originalSelection=original.flatMap(selection)
    return original==nil ? 0 : pid
}
// Prefer Paste in a custom editor. A simulated series of space key events
// carrying Unicode can be interpreted as physical keys by a GPU text view.
// Leave a copy available for Cmd-V because opaque controls cannot confirm edits.
private func pastePayload(_ text:String, into board:NSPasteboard,
                          menuAction:()->(() -> AXError)? = {nil},
                          validate:()->Bool, send:()->Bool) -> Bool {
    guard !text.isEmpty,validate() else{return false}
    board.clearContents()
    guard board.setString(text,forType:.string) else{return false}
    let change=board.changeCount
    // Paste may be disabled until text is on the clipboard. Recheck focus and
    // clipboard ownership after querying the browser's menu.
    let press=menuAction()
    guard validate(),board.changeCount==change else{return false}
    guard let press else{return send()}
    // An AX timeout can mean the action ran. Never replay it as a keystroke.
    let result=press()
    return result == .success || result == .cannotComplete
}
private func postPaste(_ pid:Int32,keyboard:Bool=false) -> Bool {
    guard CGPreflightPostEventAccess(),
          let source=CGEventSource(stateID:.privateState),
          let down=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
          let up=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false)
          else{return false}
    guard focus()==pid,!IsSecureEventInputEnabled() else{return false}
    for event in [down,up] {
        event.flags = .maskCommand
        if keyboard {event.post(tap:.cghidEventTap)}
        else {event.postToPid(pid)}
    }
    return true
}
private func paste(_ text:String,_ pid:Int32,_ field:AXUIElement,browser:Browser?=nil) -> Bool {
    // Never submit a line to Herdr's terminal as a side effect of dictation.
    let payload=isHerdrWindow(pid,field)
        ? text.components(separatedBy:.controlCharacters.union(.newlines)).joined(separator:" ")
        : text
    // Use the ordinary Cmd-V path in Zen. Never send both a menu command
    // and a shortcut, since the browser can consume the first asynchronously.
    let keyboard=browser == .zen && CGPreflightPostEventAccess()
    return pastePayload(payload,into:.general,menuAction:{
        browser != nil && !keyboard ? pasteMenuAction(pid) : nil
    },validate:{
        guard let current=focused(pid),CFEqual(current,field),unchangedSelection(current),
              !IsSecureEventInputEnabled(),focus()==pid else{return false}
        return true
    },send:{postPaste(pid,keyboard:keyboard)})
}
// Keep in sync with platform::Insertion. Dispatching Paste does not prove
// that the destination accepted the clipboard contents.
private enum Insertion:Int32 { case failed=0, inserted=1, pasteRequested=2 }
@_cdecl("bn_insert") public func insert(_ pid:Int32,_ raw:UnsafePointer<CChar>) -> Int32 {
    insertText(pid,String(cString:raw)).rawValue
}
private func insertText(_ pid:Int32,_ text:String) -> Insertion {
    defer { original=nil; localField=nil }
    guard pid>0,focus()==pid else{return .failed}
    if pid==getpid(){
        return insertLocal(text,NSApp.keyWindow?.firstResponder) ? .inserted : .failed
    }
    guard let original,let current=focused(pid),CFEqual(original,current),unchangedSelection(current),focus()==pid else{return .failed}
    let browser=Browser(pid)
    if browser != nil || isHerdrWindow(pid,current) {
        return paste(text,pid,current,browser:browser) ? .pasteRequested : .failed
    }
    // An editable control can support keyboard input but reject AXSelectedText.
    var writable: DarwinBoolean=false
    if AXUIElementIsAttributeSettable(current,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue {
        let result=AXUIElementSetAttributeValue(current,kAXSelectedTextAttribute as CFString,text as CFString)
        if result == .success{return .inserted}
        // A timeout may already have applied the write. Never replay it.
        if result == .cannotComplete{return .failed}
    }
    return paste(text,pid,current) ? .pasteRequested : .failed
}

// A stream can also be denied after preflight. Use the same recovery guidance
// in both cases so the user can distinguish copies with the same display name.
private func captureErrorMessage(_ error:Error) -> String {
    let nsError=error as NSError
    guard nsError.domain == SCStreamError.errorDomain,
          nsError.code == SCStreamError.userDeclined.rawValue else{return error.localizedDescription}
    return englishUI
        ? "Allow Screen & System Audio Recording for Bobnevis, then reopen the app."
        : "به باب‌نویس اجازهٔ ضبط صفحه و صدای سیستم بدهید و برنامه را دوباره باز کنید."
}

private final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label:"local.bobnevis.system")
    var stream: SCStream?
    var writer: FileHandle?
    var microphone:AVCaptureSession?
    var micWriter:FileHandle?
    var micConverter:AVAudioConverter?
    var combined=false
    var firstTime:Double?
    var began=[false,false]
    var count=[0,0]
    func startMic(_ path:String) async throws {
        guard await AVCaptureDevice.requestAccess(for:.audio),
              let device=AVCaptureDevice.default(for:.audio) else {
            throw NSError(domain:"Capture",code:3,userInfo:[NSLocalizedDescriptionKey:(englishUI ? "Allow microphone access in System Settings." : "اجازهٔ دسترسی به میکروفون را بررسی کنید.")])
        }
        let session=AVCaptureSession()
        let input=try AVCaptureDeviceInput(device:device)
        let output=AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else {throw CocoaError(.featureUnsupported)}
        session.addInput(input)
        guard session.canAddOutput(output) else {throw CocoaError(.featureUnsupported)}
        session.addOutput(output)
        output.setSampleBufferDelegate(self,queue:queue)
        micWriter=try FileHandle(forWritingTo:URL(fileURLWithPath:path))
        microphone=session
        session.startRunning()
        guard session.isRunning else {throw CocoaError(.featureUnsupported)}
    }
    func captureOutput(_ output:AVCaptureOutput,didOutput sample:CMSampleBuffer,from connection:AVCaptureConnection) {
        append(sample,mic:true)
    }
    var failure: String?
    var converter: AVAudioConverter?
    let mono = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
    func start(_ id: String, _ path: String) async throws {
        // Let ScreenCaptureKit authorize the actual operation. A false
        // preflight alone is not a reason to block a user's recording.
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
        guard let display = content.displays.first else { throw CocoaError(.featureUnsupported) }
        let filter: SCContentFilter
        if id.isEmpty {
            filter = SCContentFilter(display:display,excludingWindows:[])
        } else {
            let selected = content.applications.filter {
                $0.bundleIdentifier == id || $0.bundleIdentifier.hasPrefix(id+".") ||
                 (id == "com.apple.Safari" && $0.bundleIdentifier.hasPrefix("com.apple.WebKit"))
            }
            guard selected.contains(where: { $0.bundleIdentifier == id }) else {
                throw NSError(domain:"Capture",code:2,userInfo:[NSLocalizedDescriptionKey:(englishUI ? "Open the selected app or choose another audio source." : "برنامهٔ انتخابی را باز کنید یا منبع دیگری را برگزینید.")])
            }
            filter = SCContentFilter(display:display,including:selected,exceptingWindows:[])
        }
        writer = try FileHandle(forWritingTo: URL(fileURLWithPath:path))
        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48000
        cfg.channelCount = 2
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value:1,timescale:1)
        let stream = SCStream(filter:filter,configuration:cfg,delegate:self)
        try stream.addStreamOutput(self,type:.audio,sampleHandlerQueue:queue)
        try await stream.startCapture()
        self.stream = stream
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.failure = captureErrorMessage(error) }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { append(sample,mic:false) }
    }
    // Both routes deliver on the same serial queue. Preserve separate samples
    // until the final streaming mix, including on an interrupted recording.
    private func append(_ sample:CMSampleBuffer,mic:Bool) {
        guard failure == nil, let writer = mic ? micWriter : self.writer, sample.isValid, sample.numSamples > 0,
              let description = sample.formatDescription, let format = AVAudioFormat(cmAudioFormatDescription:description) as AVAudioFormat?,
              let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(sample.numSamples)) else { return }
        input.frameLength = input.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(sample.numSamples),into:input.mutableAudioBufferList) == noErr else {
            failure = (englishUI ? "Cannot read system audio." : "خواندن صدای سیستم ممکن نشد.")
            return
        }
        var converter=mic ? micConverter : self.converter
        if converter?.inputFormat != format {
            converter=AVAudioConverter(from:format,to:mono)
            if mic {micConverter=converter} else {self.converter=converter}
        }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:AVAudioFrameCount(Double(sample.numSamples)*16000/format.sampleRate)+32) else {
            failure = (englishUI ? "Unsupported audio format." : "قالب صدای سیستم پشتیبانی نمی‌شود.")
            return
        }
        var sent = false
        var error: NSError?
        converter.convert(to:out,error:&error) { _,state in
            if sent { state.pointee = .noDataNow; return nil }
            sent = true
            state.pointee = .haveData
            return input
        }
        if let error { failure = error.localizedDescription; return }
        if let data = out.floatChannelData?[0], out.frameLength > 0 {
            do {
                let route = mic ? 1 : 0
                let time=ProcessInfo.processInfo.systemUptime-Double(out.frameLength)/16000
                if firstTime==nil {firstTime=time}
                let expected=max(0,Int((time-(firstTime ?? time))*16000))
                let gap=expected-count[route]
                if combined && gap>0 && (!began[route] || gap>4000) {
                    try writer.seek(toOffset:UInt64(expected)*4)
                    count[route]=expected
                }
                began[route]=true
                try writer.write(contentsOf:Data(bytes:data,count:Int(out.frameLength)*4))
                count[route]+=Int(out.frameLength)
            }
            catch { failure = error.localizedDescription }
        }
    }
    func stop() async {
        microphone?.stopRunning()
        microphone=nil
        if let stream { try? await stream.stopCapture() }
        self.stream = nil
        queue.sync {
            do { try writer?.close() } catch { failure = error.localizedDescription }
            do {try micWriter?.close()} catch {failure=error.localizedDescription}
            if combined && !began.allSatisfy({$0}) && failure == nil {failure=(englishUI ? "One source was silent. Available audio is in Recovery." : "یکی از دو منبع صدا نداشت. صدای موجود در بخش بازیابی است.")}
            micWriter=nil
            writer = nil
        }
    }
}

// Both blocking calls below are made on background threads only.
@_cdecl("bn_start") public func start(_ mode:Int32,_ source:UnsafePointer<CChar>, _ output:UnsafePointer<CChar>, _ err:UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> UnsafeMutableRawPointer? {
    let recorder = Recorder(), id = String(cString:source), path = String(cString:output)
    let done = DispatchSemaphore(value:0)
    Task.detached {
        do {
            recorder.combined = mode == 3
            if mode == 3 {
                guard await AVCaptureDevice.requestAccess(for:.audio) else {
                    throw NSError(domain:"Capture",code:3,userInfo:[NSLocalizedDescriptionKey:(englishUI ? "Allow microphone access in System Settings." : "اجازهٔ دسترسی به میکروفون را بررسی کنید.")])
                }
            }
            if mode != 1 {try await recorder.start(id,path)}
            if mode != 2 {
                let dest = mode == 3 ? URL(fileURLWithPath:path).deletingPathExtension().appendingPathExtension("mic").path : path
                try await recorder.startMic(dest)
            }
            if let message=recorder.queue.sync(execute:{recorder.failure}) {
                throw NSError(domain:"Capture",code:4,userInfo:[NSLocalizedDescriptionKey:message])
            }
        } catch {
            await recorder.stop()
            recorder.queue.sync { recorder.failure=captureErrorMessage(error) }
        }
        done.signal()
    }
    done.wait()
    if let reason = recorder.queue.sync(execute: { recorder.failure }) { err.pointee = strdup(reason); return nil }
    return Unmanaged.passRetained(recorder).toOpaque()
}
@_cdecl("bn_stop") public func stop(_ handle:UnsafeMutableRawPointer) -> UnsafeMutablePointer<CChar>? {
    let recorder = Unmanaged<Recorder>.fromOpaque(handle).takeRetainedValue()
    let done = DispatchSemaphore(value:0)
    Task.detached { await recorder.stop(); done.signal() }
    done.wait()
    if let error = recorder.queue.sync(execute: { recorder.failure }) { return strdup(error) }
    return nil
}

@_cdecl("bn_trash") public func trashRecording(_ path: UnsafePointer<CChar>) -> Bool {
    do {
        try FileManager.default.trashItem(at: URL(fileURLWithPath:String(cString:path)), resultingItemURL:nil)
        return true
    } catch { return false }
}

// A document is a native text surface inside the GPUI window. AppKit handles
// bidirectional layout, selection, input methods, undo and the insertion point.
public typealias TextChange = @convention(c) (Int64, UnsafePointer<CChar>?, Int) -> Void
private final class SheetText: NSTextView {
    var headingInset:CGFloat=0
    var bottomInset:CGFloat=0
    override var textContainerOrigin:NSPoint {
        var origin=super.textContainerOrigin
        origin.y+=(headingInset-bottomInset)/2
        return origin
    }
    // The title lives in its own text storage, outside timed transcript offsets.
    // A Finder drag can land directly on an AppKit subview instead of GPUI.
    // Keep ordinary text drags native, but never paste a file URL into the sheet.
    private func files(_ sender: NSDraggingInfo) -> [URL]? {
        let board = sender.draggingPasteboard
        guard board.availableType(from:[.fileURL]) != nil else { return nil }
        return board.readObjects(forClasses:[NSURL.self], options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if files(sender) != nil { return .copy }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from:[.fileURL]) != nil { return .copy }
        return super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        files(sender) != nil || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = files(sender) else {return super.performDragOperation(sender)}
        for url in urls { url.path.withCString {callback?(generation, $0, -4)} }
        return true
    }
    weak var row:SectionRow?
    var badges:[(NSRange,Int64)]=[]
    var renderedLabels=""
    func invalidateMarker(){lastWidth = -1}
    var pendingText:(Int,Int)?
    override func shouldChangeText(in affectedCharRange:NSRange,replacementString:String?)->Bool{
        if !badges.isEmpty {
            for (r,_) in badges {
                if NSIntersectionRange(r,affectedCharRange).length>0 || (affectedCharRange.location>r.location && affectedCharRange.location<NSMaxRange(r)){return false}
            }
            pendingText=(affectedCharRange.location,(string as NSString).length-affectedCharRange.length)
            var normal=typingAttributes
            normal.removeValue(forKey:speakerKey)
            normal.removeValue(forKey:badgeKey)
            normal.removeValue(forKey:.attachment)
            normal[.font]=bodyFont
            normal[.foregroundColor]=bodyInk
            typingAttributes=normal
        }
        return super.shouldChangeText(in:affectedCharRange,replacementString:replacementString)
    }
    var bodyInk=NSColor.textColor
    override func copy(_ sender: Any?){
        guard !badges.isEmpty else{return super.copy(sender)}
        let r=selectedRange()
        let a=originalIndex(r.location), b=originalIndex(NSMaxRange(r))
        guard b>a else{return}
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((plainText as NSString).substring(with:NSRange(location:a,length:b-a)),forType:.string)
    }
    var dateHint: String?
    var hintColor = NSColor.placeholderTextColor
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let font else { return }
        let noSpeech = row?.unvoiced == true
        let hint = noSpeech ? (englishUI ? "No speech was detected in this recording." : "در این ضبط صحبتی پیدا نشد.") : dateHint ?? (englishUI ? "Write here, drop a file or start recording." : "اینجا بنویسید، فایل صوتی را رها کنید یا ضبط را شروع کنید.")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = dateHint == nil && row == nil && headingInset == 0 ? .center : (englishUI ? .left:.right)
        paragraph.baseWritingDirection = englishUI ? .leftToRight:.rightToLeft
        let box = bounds.insetBy(dx: textContainerInset.width + 7, dy: textContainerInset.height)
        let face = noSpeech ? bundledFont("Vazirmatn-Medium",13) ?? .systemFont(ofSize:13) : font
        (hint as NSString).draw(in:box, withAttributes:[.font:face, .foregroundColor:hintColor, .paragraphStyle:paragraph])
    }
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else{return false}
        row?.editing=true
        row?.selectionChanged()
        return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        row?.editing=false
        row?.selectionChanged()
        if dateHint != nil {
            // The date is only a placeholder. An untouched draft can be named
            // from its first recording when transcription completes.
            let committed = string.trimmingCharacters(in:.whitespacesAndNewlines)
            if string != committed {
                string = committed
                undoManager?.removeAllActions(withTarget:self)
                needsDisplay = true
            }
            committed.withCString { callback?(generation, $0, -2) }
        }
        return true
    }
    override func insertNewline(_ sender: Any?) {
        guard dateHint != nil else { return super.insertNewline(sender) }
        callback?(generation, nil, -3)
    }
    override func insertTab(_ sender: Any?) {
        guard dateHint != nil else { return super.insertTab(sender) }
        callback?(generation, nil, -3)
    }
    override func insertText(_ value: Any, replacementRange range: NSRange) {
        guard dateHint != nil else { return super.insertText(value, replacementRange:range) }
        let text = (value as? NSAttributedString)?.string ?? (value as? String ?? "")
        super.insertText(text.components(separatedBy:.newlines).joined(separator:" "), replacementRange:range)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var generation: Int64 = 0
    var callback: TextChange?
    var highlighted: NSRange?

    var playbackColor=NSColor.selectedTextBackgroundColor
    var playing = false
    var changedByUser = false
    override func didChangeText() {
        changedByUser = true
        super.didChangeText()
        if let (at,oldLength)=pendingText,let storage=textStorage{
            pendingText=nil
            let length=storage.length-oldLength
            if length>0 && at+length<=storage.length {
                let range=NSRange(location:at,length:length)
                storage.beginEditing()
                storage.removeAttribute(speakerKey,range:range)
                storage.removeAttribute(badgeKey,range:range)
                storage.removeAttribute(.attachment,range:range)
                storage.addAttributes([.font:bodyFont,.foregroundColor:bodyInk],range:range)
                storage.endEditing()
            }
        }
        if !badges.isEmpty {refreshBadges()}
        if playing && (textStorage?.length ?? 0)>0 {lastWidth = -1}
        else {mark(nil,follow:false)}
        if hasMarkedText() { return }
        needsDisplay = true
        if dateHint != nil {
            let value = string.trimmingCharacters(in:.whitespacesAndNewlines)
            value.withCString { callback?(generation, $0, -2) }
        } else {
            if let row {
                row.edited=true
                row.updateLabel()
                row.dirty=true
                (superview as? SectionPage)?.arrange()
                row.send(-6,plainText)
            } else {
                (enclosingScrollView as? DocumentScroll)?.measureNote()
                string.withCString { callback?(generation, $0, -1) }
            }
        }
    }
    override func rightMouseDown(with event:NSEvent) {
        // Leave the native editing menu intact for selections.
        if let row, selectedRange().length==0 {row.options(event.locationInWindow)}
        else {super.rightMouseDown(with:event)}
    }
    override func mouseDown(with event:NSEvent) {
        if !badges.isEmpty,let manager=layoutManager,let box=textContainer,let storage=textStorage {
            let point=convert(event.locationInWindow,from:nil)
            let location=NSPoint(x:point.x-textContainerOrigin.x,y:point.y-textContainerOrigin.y)
            let glyph=manager.glyphIndex(for:location,in:box)
            if glyph<manager.numberOfGlyphs {
                let at=manager.characterIndexForGlyph(at:glyph)
                if let badge=storage.attribute(badgeKey,at:at,effectiveRange:nil) as? SpeakerBadge,
                   let slot=storage.attribute(speakerKey,at:at,effectiveRange:nil) as? Int64,
                   storage.attribute(.attachment,at:at,effectiveRange:nil) != nil {
                    let rect=manager.boundingRect(forGlyphRange:NSRange(location:glyph,length:1),in:box)
                    let x=location.x-rect.minX
                    if let id=badge.candidate,abs(x-badge.yes.midX)<=10 || abs(x-badge.no.midX)<=10 {
                        row?.send(-13,"\(slot)|\(id)|\(abs(x-badge.yes.midX)<=10 ? 1:0)")
                    } else if x>=badge.pill.minX && x<=badge.pill.maxX {
                        row?.send(-9,String(slot))
                    }
                    return
                }
            }
        }
        guard dateHint==nil,event.clickCount==1,
              !event.modifierFlags.contains(.shift),playing || event.modifierFlags.contains(.command)
        else {super.mouseDown(with:event);return}
        let at=characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
        // AppKit runs its native selection tracking loop here. A drag must never seek.
        super.mouseDown(with:event)
        if selectedRange().length==0 {
            (enclosingScrollView as? DocumentScroll)?.suspended=false
            if let row {row.send(-10,String(originalIndex(at)))}else{callback?(generation,nil,at)}
        }
    }
    // Edited spans can include the separators on either side. Keep the
    // stored timing and selection coordinates intact and trim only for paint.
    private func markerRange(_ range:NSRange) -> NSRange? {
        let text=string as NSString
        let content=CharacterSet.whitespacesAndNewlines.inverted
        let first=text.rangeOfCharacter(from:content,options:[],range:range)
        guard first.location != NSNotFound else{return nil}
        let last=text.rangeOfCharacter(from:content,options:.backwards,range:range)
        return NSRange(location:first.location,length:NSMaxRange(last)-first.location)
    }
    // Glyph ink can extend well outside a Persian word. Measure at the
    // UTF-16 caret stops instead. At a change of writing direction, choose
    // the tightest pair of stops enclosing the rest of the word.
    private func markerSpan(_ range:NSRange,_ layout:NSLayoutManager) -> ClosedRange<CGFloat>? {
        let start=range.location, end=NSMaxRange(range)
        var starts=[CGFloat](), ends=[CGFloat]()
        var innerMin=CGFloat.infinity, innerMax = -CGFloat.infinity
        for alternate in [false,true] {
            let count=layout.getLineFragmentInsertionPoints(forCharacterAt:start,
                alternatePositions:alternate,inDisplayOrder:false,positions:nil,characterIndexes:nil)
            guard count>0 else{continue}
            var xs=[CGFloat](repeating:0,count:count), chars=[Int](repeating:0,count:count)
            layout.getLineFragmentInsertionPoints(forCharacterAt:start,
                alternatePositions:alternate,inDisplayOrder:false,positions:&xs,characterIndexes:&chars)
            for (index,x) in zip(chars,xs) {
                if index==start {starts.append(x)}
                else if index==end {ends.append(x)}
                else if !alternate && index>start && index<end {
                    innerMin=min(innerMin,x)
                    innerMax=max(innerMax,x)
                }
            }
        }
        var span:ClosedRange<CGFloat>?
        for a in starts {
            for b in ends where a != b {
                let left=min(a,b), right=max(a,b)
                guard left<=innerMin, right>=innerMax else{continue}
                if let span, span.upperBound-span.lowerBound<=right-left {continue}
                span=left...right
            }
        }
        return span
    }
    private let marker=CALayer()
    private var lastWidth:CGFloat=0
    func mark(_ range:NSRange?,follow:Bool) {
        if highlighted==range && lastWidth==bounds.width {return}
        let old=highlighted
        highlighted=range
        lastWidth=bounds.width
        guard let range,let range=markerRange(range),let layout=layoutManager,let container=textContainer else{
            marker.removeAllAnimations()
            marker.removeFromSuperlayer()
            return
        }
        if follow && (enclosingScrollView as? DocumentScroll)?.suspended != true {scrollRangeToVisible(range)}
        let glyphs=layout.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
        let origin=textContainerOrigin
        let textBox=layout.boundingRect(forGlyphRange:glyphs,in:container)
            .offsetBy(dx:origin.x,dy:origin.y)
        // Keep the previous frame until TextKit finishes laying out the next word.
        guard glyphs.length>0,textBox.width>0,textBox.height>0 else{lastWidth = -1;return}
        if follow,let scroll=enclosingScrollView as? DocumentScroll,!scroll.suspended,
           let page=scroll.documentView as? SectionPage {
            let y=convert(textBox,to:page).minY
            if y < scroll.documentVisibleRect.minY+54 {
                scroll.contentView.scroll(to:NSPoint(x:0,y:max(0,y-68)))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        var box=textBox
        if let span=markerSpan(range,layout) {
            box.origin.x=origin.x+span.lowerBound
            box.size.width=span.upperBound-span.lowerBound
        }
        // Keep the curved ends off the first and last Latin letters. Bound
        // each inset by the space advance so neighboring words stay separate.
        let latin=(string as NSString).substring(with:range).contains(where: { $0.isASCII && $0.isLetter })
        if latin {
            let text=string as NSString
            var left:CGFloat=range.location==0 ? 2:0
            var right:CGFloat=NSMaxRange(range)==text.length ? 2:0
            for index in [range.location-1,NSMaxRange(range)] where index>=0 && index<text.length {
                guard text.character(at:index)==32 else {continue}
                let glyph=layout.glyphRange(forCharacterRange:NSRange(location:index,length:1),actualCharacterRange:nil)
                layout.enumerateEnclosingRects(forGlyphRange:glyph,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),in:container){ space,_ in
                    let gap=space.offsetBy(dx:origin.x,dy:origin.y)
                    guard abs(gap.midY-box.midY)<box.height/2 else {return}
                    let pad=min(2.5,gap.width*0.39)
                    if abs(gap.maxX-box.minX)<0.5 {left=pad}
                    if abs(gap.minX-box.maxX)<0.5 {right=pad}
                }
            }
            box.origin.x-=left
            box.size.width+=left+right
        }
        if layer==nil{wantsLayer=true}
        let animate=old != nil && old != highlighted && marker.superlayer != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if marker.superlayer==nil {layer?.addSublayer(marker)}
        marker.removeAllAnimations()
        marker.frame=box
        marker.cornerRadius=min(box.width,box.height)*(latin ? 0.33:0.48)
        marker.cornerCurve = .continuous
        marker.backgroundColor=playbackColor.withAlphaComponent(0.28).cgColor
        if animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Settle inside the new word. Sliding a single layer between words
            // would paint the intervening space even with exact endpoint bounds.
            let settle=CAKeyframeAnimation(keyPath:"bounds")
            settle.values=[0.86,1.0,0.98,1.0].map {scale in
                NSValue(rect:CGRect(x:0,y:0,width:box.width,height:box.height*scale))
            }
            settle.calculationMode = .linear
            settle.duration=0.135
            marker.add(settle,forKey:"bounds")
        }
        CATransaction.commit()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command,.option,.control]) == .command else {
            return super.performKeyEquivalent(with:event)
        }
        switch event.keyCode {
        case 0: selectAll(nil)
        case 8: copy(nil)
        case 9: pasteAsPlainText(nil)
        case 7: cut(nil)
        case 6: if event.modifierFlags.contains(.shift) { undoManager?.redo() } else { undoManager?.undo() }
        default: return super.performKeyEquivalent(with:event)
        }
        return true
    }
}
private final class DocumentScroll: NSScrollView {
    let editor = SheetText(frame: NSRect(x:0,y:0,width:400,height:120))
    weak var liveField:SheetText?
    var active:Int64=0
    var running:Bool?
    var searchDimmed=false
    var suspended=false
    weak var scrollTarget:DocumentScroll?
    var paperInset:CGFloat=0
    var toolbarInset:CGFloat=0
    var previewHeight:CGFloat=0
    // Only the last viewport needs GPUI updates as the preview scrolls in.
    var previewBottom:CGFloat {
        guard previewHeight>0 else{return -.infinity}
        let remaining=max(0,maxScrollY-contentView.bounds.minY)
        return max(-previewHeight,toolbarInset-remaining)
    }
    var gutter:CGFloat=0
    var workspaceColor=NSColor.windowBackgroundColor
    override func tile() {
        super.tile()
        guard gutter>0 else{return}
        // Keep AppKit's own scroller at the window edge, even with the
        // system preference for always-visible scrollbars.
        let width=max(1,bounds.width-gutter)
        if contentView.frame.width != width {contentView.setFrameSize(NSSize(width:width,height:contentView.frame.height))}
    }
    var maxScrollY:CGFloat {max(0,(documentView?.frame.height ?? 0)-contentView.bounds.height)}
    var travel:CGFloat {min(paperInset,maxScrollY,max(0,contentView.bounds.minY))}
    var atBottom:Bool {maxScrollY-max(0,contentView.bounds.minY) <= 0.5}
    private var lastHeader:CGFloat = -1
    private var lastBottom=false
    private var lastPreviewBottom:CGFloat = -1
    override func reflectScrolledClipView(_ clip:NSClipView) {
        super.reflectScrolledClipView(clip)
        guard paperInset>0 else{return}
        // No GPUI updates in the middle of long documents. AppKit scrolls the
        // text by itself once the heading is out of sight.
        let header=travel, bottom=atBottom, preview=previewBottom
        if lastHeader != header || lastBottom != bottom || lastPreviewBottom != preview {
            lastHeader=header;lastBottom=bottom;lastPreviewBottom=preview
            editor.callback?(editor.generation,nil,-25)
        }
    }
    override func scrollWheel(with event:NSEvent) {
        if let scrollTarget {scrollTarget.scrollWheel(with:event);return}
        // A fitting sheet has no scroll range. A trackpad bounce must not
        // move the text independently of its heading or suspend playback follow.
        if paperInset>0 && maxScrollY==0 {return}
        if event.scrollingDeltaY != 0 && liveField?.playing==true {suspended=true}
        super.scrollWheel(with:event)
    }
    // Measure the content before padding it out to the viewport. Using the
    // scroll view's frame as its own target would prevent a paper shrinking.
    var naturalHeight:CGFloat=0 {
        didSet {
            if oldValue != naturalHeight && paperInset>0 {
                editor.callback?(editor.generation,nil,-25)
            }
        }
    }
    func measureNote() {
        guard paperInset>0, documentView === editor,
              let container=editor.textContainer, let layout=editor.layoutManager else{return}
        naturalHeight=ceil(layout.usedRect(for:container).height)+paperInset+12+toolbarInset+previewHeight
    }
    override func layout(){
        super.layout()
        if let page=documentView as? SectionPage {page.arrange()}
        else {measureNote()}
    }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { window?.makeFirstResponder(liveField ?? editor) ?? false }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        (window?.firstResponder as? SheetText ?? liveField ?? editor).performKeyEquivalent(with:event)
    }
}
private enum SheetDates {
    static func make(_ english:Bool, time:Bool)->DateFormatter {
        let f=DateFormatter()
        f.locale=Locale(identifier:english ? "en_US":"fa_IR")
        f.calendar=Calendar(identifier:english ? .gregorian:.persian)
        f.dateFormat=english ? (time ? "MMM d, yyyy, HH:mm":"MMM d, yyyy") : (time ? "d MMMM yyyy، HH:mm":"d MMMM yyyy")
        return f
    }
    static let dayEN=make(true,time:false), dayFA=make(false,time:false)
    static let stampEN=make(true,time:true), stampFA=make(false,time:true)
}
@_cdecl("bn_today") public func today() -> UnsafeMutablePointer<CChar>? {
    strdup((englishUI ? SheetDates.dayEN : SheetDates.dayFA).string(from:Date()))
}
@_cdecl("bn_sheet_name") public func sheetName(_ pointer:UnsafeMutableRawPointer, _ text:UnsafePointer<CChar>, _ animate:Bool) {
    let field = Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue().editor
    field.string = String(cString:text)
    field.needsDisplay = true
    guard animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {return}
    field.wantsLayer=true
    let reveal=CABasicAnimation(keyPath:"opacity")
    reveal.fromValue=0.15
    reveal.toValue=1
    reveal.duration=0.35
    reveal.timingFunction=CAMediaTimingFunction(name:.easeOut)
    field.layer?.add(reveal,forKey:"titleReveal")
}
@_cdecl("bn_editor") public func editor(_ generation:Int64, _ text:UnsafePointer<CChar>, _ rtl:Bool, _ date:UnsafePointer<CChar>?, _ change:TextChange) -> UnsafeMutableRawPointer {
    let scroll = DocumentScroll(frame:NSRect(x:0,y:0,width:400,height:120))
    scroll.hasVerticalScroller = date == nil
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.backgroundColor = .white
    configureField(scroll.editor,generation,text,rtl,date,change)
    scroll.documentView = scroll.editor
    return Unmanaged.passRetained(scroll).toOpaque()
}
private func configureField(_ field:SheetText, _ generation:Int64, _ text:UnsafePointer<CChar>, _ rtl:Bool, _ date:UnsafePointer<CChar>?, _ change:TextChange) {
    field.appearance = NSAppearance(named:.aqua)
    field.layoutManager?.allowsNonContiguousLayout = true
    field.isRichText = false
    field.isEditable = true
    field.isSelectable = true
    field.allowsUndo = true
    field.isAutomaticQuoteSubstitutionEnabled = false
    field.isAutomaticDashSubstitutionEnabled = false
    field.isAutomaticSpellingCorrectionEnabled = false
    field.isAutomaticTextReplacementEnabled = false
    field.dateHint = date.map { String(cString:$0) }
    field.setAccessibilityLabel(date == nil ? (englishUI ? "Sheet text" : "متن برگه") : (englishUI ? "Sheet title" : "عنوان برگه"))
    field.isHorizontallyResizable = false
    field.isVerticallyResizable = true
    field.minSize = NSSize(width:0,height:0)
    field.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
    field.autoresizingMask = [.width]
    field.textContainer?.containerSize = NSSize(width:400,height:CGFloat.greatestFiniteMagnitude)
    field.textContainer?.widthTracksTextView = true
    field.textContainerInset = NSSize(width:1,height:6)
    field.backgroundColor = .white
    field.insertionPointColor = .systemBlue
    let para = NSMutableParagraphStyle()
    para.lineSpacing = date == nil ? 8 : 0
    if date != nil {
        field.textContainer?.maximumNumberOfLines = 1
        field.textContainer?.lineBreakMode = .byTruncatingTail
    }
    para.baseWritingDirection = rtl ? .rightToLeft : .natural
    para.alignment = rtl ? .right : .natural
    let attrs:[NSAttributedString.Key:Any] = [
        .font: date == nil ? bodyFont : (bundledFont("Vazirmatn-Bold",24) ?? .boldSystemFont(ofSize:24)),
        .foregroundColor:NSColor(srgbRed:0.11,green:0.14,blue:0.21,alpha:1),
        .paragraphStyle:para
    ]
    field.defaultParagraphStyle = para
    field.textStorage?.setAttributedString(NSAttributedString(string:String(cString:text),attributes:attrs))
    field.typingAttributes = attrs
    field.registerForDraggedTypes(field.registeredDraggedTypes + [.fileURL])
    field.generation = generation
    field.callback = change
}
@_cdecl("bn_reopen_editor") public func reopenEditor(_ title:UnsafeMutableRawPointer,_ body:UnsafeMutableRawPointer,_ generation:Int64)->Bool {
    let heading=Unmanaged<DocumentScroll>.fromOpaque(title).takeUnretainedValue().editor
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(body).takeUnretainedValue()
    guard let page=scroll.documentView as? SectionPage else{return false}
    let fields=[heading,scroll.editor]+page.rows.map{$0.field}
    guard !fields.contains(where:{$0.changedByUser || $0.hasMarkedText()}) else{return false}
    scroll.naturalHeight=0
    scroll.needsLayout=true
    for field in fields {field.generation=generation}
    return true
}
@_cdecl("bn_editor_release") public func editorRelease(_ pointer:UnsafeMutableRawPointer) {
    Unmanaged<DocumentScroll>.fromOpaque(pointer).release()
}
@_cdecl("bn_highlight") public func highlight(_ pointer:UnsafeMutableRawPointer, _ start:Int, _ end:Int, _ playing:Bool) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    let field=scroll.liveField ?? scroll.editor
    field.playing = playing
    let start=field.screenIndex(start)
    let end=field.screenIndex(end,true)
    let count=field.textStorage?.length ?? 0
    let range = end>start && end<=count ? NSRange(location:start,length:end-start) : nil
    if playing && range == nil && count > 0 && field.highlighted != nil {return}
    field.mark(range,follow:playing)
}

private func inkColor(_ rgb:UInt32) -> NSColor {
    NSColor(srgbRed:CGFloat(rgb>>16)/255, green:CGFloat(rgb>>8 & 255)/255, blue:CGFloat(rgb & 255)/255, alpha:1)
}
@_cdecl("bn_editor_search") public func editorSearch(_ pointer:UnsafeMutableRawPointer,_ active:Bool) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    guard scroll.searchDimmed != active else{return}
    scroll.searchDimmed=active
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, active,
        let blur=CIFilter(name:"CIGaussianBlur") else {
        scroll.contentFilters=[]
        return
    }
    scroll.wantsLayer=true
    blur.setValue(5.0,forKey:kCIInputRadiusKey)
    scroll.contentFilters=[blur]
}
@_cdecl("bn_editor_palette") public func editorPalette(_ pointer:UnsafeMutableRawPointer,_ paper:UInt32,_ ink:UInt32,_ accent:UInt32,_ muted:UInt32,_ workspace:UInt32,_ dark:Bool) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    let rows=(scroll.documentView as? SectionPage)?.rows ?? []
    for row in rows {
        row.header.tint=inkColor(accent)
        row.header.ink=inkColor(muted)
        row.header.needsDisplay=true
        for button in row.header.subviews.compactMap({$0 as? NSButton}){button.contentTintColor=inkColor(accent)}
    }
    scroll.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
    scroll.workspaceColor=inkColor(workspace)
    scroll.backgroundColor=scroll.gutter>0 ? scroll.workspaceColor : inkColor(paper)
    (scroll.documentView as? SectionPage)?.paperColor=inkColor(paper)
    for field in [scroll.editor]+rows.map({$0.field}) {
    field.appearance=scroll.appearance
    field.backgroundColor=inkColor(paper)
    field.textColor=inkColor(ink)
    field.hintColor=inkColor(muted)
    field.insertionPointColor=inkColor(accent)
    field.typingAttributes[.foregroundColor]=inkColor(ink)
    field.selectedTextAttributes=[.backgroundColor:inkColor(dark ? 0x384975 : 0xf4dcd4),.foregroundColor:inkColor(ink)]
    field.playbackColor=inkColor(accent)
    field.bodyInk=inkColor(ink)
    for (r,_) in field.badges {field.textStorage?.addAttribute(.foregroundColor,value:inkColor(accent),range:r)}
    }
}

@_cdecl("bn_type_in_sheet") public func typeInSheet(_ pointer:UnsafeMutableRawPointer, _ text:UnsafePointer<CChar>) -> Bool {
    let field = Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue().editor
    guard !field.isHiddenOrHasHiddenAncestor, !field.hasMarkedText() else { return false }
    let selection = field.selectedRange()
    guard selection.length == 0 else { return false }
    field.insertText(String(cString:text),replacementRange:selection)
    return true
}
@_cdecl("bn_accessible") public func accessible() -> Bool { AXIsProcessTrusted() }

// No shared field editor. GPUI can detach a native view during an edit.
private final class QueryText:NSTextView {
    var generation:Int64=0
    var callback:TextChange?
    var hintColor=NSColor.secondaryLabelColor
    var hint=""
    var didFocus=false
    override func draw(_ dirtyRect:NSRect){
        super.draw(dirtyRect)
        if string.isEmpty{
            let attrs:[NSAttributedString.Key:Any]=[.font:font ?? NSFont.systemFont(ofSize:14),.foregroundColor:hintColor]
            let size=hint.size(withAttributes:attrs)
            hint.draw(at:NSPoint(x:englishUI ? 9:max(9,bounds.width-size.width-9),y:4),withAttributes:attrs)
        }
    }
    func send(_ code:Int){string.withCString{callback?(generation,$0,code)}}
    override func didChangeText(){super.didChangeText();needsDisplay=true;send(generation==0 ? -5:-14)}
    override func insertNewline(_ sender:Any?){send(-15)}
    override func cancelOperation(_ sender:Any?){send(-16)}
    override func moveUp(_ sender:Any?){if generation==0{send(-17)}else{super.moveUp(sender)}}
    override func moveDown(_ sender:Any?){if generation==0{send(-18)}else{super.moveDown(sender)}}
    override func performKeyEquivalent(with event:NSEvent)->Bool{
        if event.modifierFlags.contains(.command), let key=event.charactersIgnoringModifiers{
            switch key.lowercased(){case "a":selectAll(nil);case "v":pasteAsPlainText(nil);case "c":copy(nil);case "x":cut(nil);case "z":if event.modifierFlags.contains(.shift){undoManager?.redo()}else{undoManager?.undo()};default:return super.performKeyEquivalent(with:event)}
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
}
private final class QueryBox:NSScrollView{
    let field=QueryText(frame:NSRect(x:0,y:0,width:220,height:30))
    override var acceptsFirstResponder:Bool{true}
    override func becomeFirstResponder()->Bool{
        guard window?.makeFirstResponder(field)==true else{return false}
        if field.generation>0 && !field.didFocus{field.didFocus=true;field.selectAll(nil)}
        return true
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool{field.performKeyEquivalent(with:event)}
}
private func queryBox(_ generation:Int64,_ value:String,_ hint:String,_ change:TextChange,_ paper:UInt32,_ ink:UInt32,_ muted:UInt32)->UnsafeMutableRawPointer{
    let box=QueryBox(frame:NSRect(x:0,y:0,width:220,height:30))
    box.drawsBackground=true
    box.backgroundColor=inkColor(paper)
    box.wantsLayer=true
    box.layer?.cornerRadius=7
    box.layer?.masksToBounds=true
    let field=box.field
    field.isRichText=false
    field.isEditable=true
    field.allowsUndo=true
    field.font=bundledFont("Vazirmatn-Regular",13) ?? NSFont.systemFont(ofSize:13)
    field.textColor=inkColor(ink)
    field.insertionPointColor=inkColor(ink)
    field.hintColor=inkColor(muted)
    field.drawsBackground=true
    field.backgroundColor=inkColor(paper)
    field.textContainerInset=NSSize(width:4,height:4)
    field.autoresizingMask=[.width]
    field.textContainer?.widthTracksTextView=true
    field.textContainer?.maximumNumberOfLines=1
    field.isAutomaticSpellingCorrectionEnabled=false
    field.alignment=englishUI ? .left:.right
    field.generation=generation
    field.string=value
    field.hint=hint
    field.setAccessibilityLabel(hint)
    field.callback=change
    box.documentView=field
    return Unmanaged.passRetained(box).toOpaque()
}
@_cdecl("bn_search") public func search(_ change:TextChange,_ paper:UInt32,_ ink:UInt32,_ muted:UInt32)->UnsafeMutableRawPointer {
    queryBox(0,"",englishUI ? "Search sheets":"جست‌وجو در برگه‌ها",change,paper,ink,muted)
}
@_cdecl("bn_search_release") public func releaseSearch(_ p:UnsafeMutableRawPointer){
    Unmanaged<QueryBox>.fromOpaque(p).release()
}

#if TEST_DESTINATION
// In-memory AppKit controls only. Never read or modify another application's focus.
func testDestination() {
    _ = NSApplication.shared
    // Check both title-bar directions without showing a window.
    let workspace=NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:460),
                           styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],
                           backing:.buffered,defer:false)
    let frame=workspace.contentView!.superview!
    let zoom=workspace.standardWindowButton(.zoomButton)!
    for english in [true,false] {
        let controls=SidebarControls()
        controls.english=english
        controls.attach(to:frame)
        for hidden in [false,true] {
            controls.place(244,hidden,0,true)
            frame.layoutSubtreeIfNeeded()
            if english {
                precondition(controls.frame.minX >= frame.convert(zoom.bounds, from:zoom).maxX+12)
                precondition(controls.frame.maxX < 244)
            } else {
                precondition(controls.frame.maxX == frame.bounds.width-10)
            }
        }
        controls.detach()
    }
    // Both locales currently use these words to offer the permission button.
    let previousLanguage=englishUI
    englishUI=true
    precondition(captureErrorMessage(SCStreamError(.userDeclined)).contains("Allow Screen & System Audio Recording"))
    englishUI=false
    precondition(captureErrorMessage(SCStreamError(.userDeclined)).contains("اجازهٔ"))
    englishUI=previousLanguage
    let audioFailure=SCStreamError(.failedToStartAudioCapture)
    precondition(captureErrorMessage(audioFailure)==audioFailure.localizedDescription)
    let a = SheetText(frame:NSRect(x:0,y:0,width:400,height:100))
    let b = SheetText(frame:a.frame)
    a.string="A"
    b.string="B"
    b.setSelectedRange(NSRange(location:1,length:0))
    precondition(snapshotLocal(b))
    precondition(insertLocal(" سلام 🌍",b))
    precondition(a.string=="A" && b.string=="B سلام 🌍")
    precondition(!insertLocal("duplicate",b))
    precondition(snapshotLocal(a) && !insertLocal("wrong field",b))
    a.setSelectedRange(NSRange(location:0,length:0))
    precondition(snapshotLocal(a))
    a.setSelectedRange(NSRange(location:1,length:0))
    precondition(!insertLocal("moved",a))
    a.setSelectedRange(NSRange(location:0,length:1))
    precondition(snapshotLocal(a) && !insertLocal("overwrite",a))
    precondition(a.string=="A")
    precondition(!snapshotLocal(NSSecureTextField()))
    let speech=SheetText(frame:NSRect(x:0,y:0,width:400,height:120))
    speech.string="hello world"
    speech.installSpeakers("0|1|One\n6|2|Two")
    precondition(speech.plainText=="hello world")
    precondition(speech.originalIndex(speech.screenIndex(6))==6)
    precondition(!speech.shouldChangeText(in:speech.badges[1].0,replacementString:"oops"))
    let at=speech.screenIndex(6)
    speech.insertText("new ",replacementRange:NSRange(location:at,length:0))
    speech.refreshBadges()
    precondition(speech.plainText=="hello new world","\(speech.string) / \(speech.plainText) / \(speech.badges)")
    speech.setSelectedRange(NSRange(location:speech.screenIndex(10),length:5))
    let originalStorage=speech.textStorage
    for _ in 0..<4 {
        speech.installSpeakers("")
        precondition(speech.string=="hello new world" && speech.selectedRange()==NSRange(location:10,length:5))
        speech.installSpeakers("0|1|One\n10|2|Two")
        precondition(speech.textStorage === originalStorage && speech.plainText=="hello new world")
        precondition(speech.originalIndex(speech.selectedRange().location)==10)
    }
    for weight in ["Thin","ExtraLight","Regular","Light"] {
        let name="IBMPlexSansArabic-"+weight
        let url=URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../App/Resources/Fonts/\(name).ttf")
        let bytes=try! Data(contentsOf:url)
        bytes.withUnsafeBytes { loadFont($0.baseAddress!.assumingMemoryBound(to:UInt8.self),$0.count) }
        fontPreference(name,17,false)
        precondition(bodyFont.fontName==name && bodyFont.pointSize==17)
    }
    let root=editor(1,"",false,nil,{_,_,_ in})
    defer {editorRelease(root)}
    let sample=String(repeating:"نمونهٔ متن برای آزمایش پایداری جای خواندن در یک گفتگوی بلند. ",count:500)
    let step=(sample as NSString).length/500
    let turns=(0..<100).map{"\($0*5*step)|\($0%2)|نمونه"}.joined(separator:"\n")
    addSection(root,1,"Sample",sample,true,true,false,"",true)
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(root).takeUnretainedValue()
    scroll.setFrameSize(NSSize(width:650,height:410))
    scroll.layoutSubtreeIfNeeded()
    let page=scroll.documentView as! SectionPage
    page.arrange()
    let field=page.rows[0].field
    let draft=editor(1,"Start typing",false,nil,{_,_,_ in})
    defer {editorRelease(draft)}
    let note=Unmanaged<DocumentScroll>.fromOpaque(draft).takeUnretainedValue()
    let original=note.editor.textContainerOrigin.y
    pageInset(draft,nil,154,76,41,50)
    note.layoutSubtreeIfNeeded()
    precondition(note.editor.textContainerOrigin.y==original+154 && note.editor.string=="Start typing")
    pageInset(root,nil,154,76,41,50)
    page.arrange()
    precondition(field.frame.minX==20 && abs(scroll.bounds.width-field.frame.maxX-41-20)<1)
    precondition(page.frame.height-field.frame.maxY>=76)
    var bottom=true
    precondition(pageOffset(root,&bottom)==0 && !bottom && page.rows[0].header.frame.minY==154)
    pageWheel(root,-75)
    precondition(pageOffset(root,&bottom)==75 && !bottom)
    pageWheel(root,-100)
    precondition(pageOffset(root,&bottom)==154 && !bottom)
    pageWheel(root,-page.frame.height)
    precondition(pageOffset(root,&bottom)==154 && bottom)
    pageWheel(root,page.frame.height)
    precondition(pageOffset(root,&bottom)==0 && !bottom)
    // The scroller remains in the workspace gutter as the sheet resizes.
    for margin:CGFloat in [29,41] {
        pageInset(root,nil,154,76,margin,50)
        scroll.layoutSubtreeIfNeeded()
        page.arrange()
        precondition(scroll.scrollerInsets.top==50)
        precondition(abs(scroll.contentView.frame.maxX+margin-scroll.bounds.width)<1)
        precondition(scroll.verticalScroller!.frame.minX>=scroll.contentView.frame.maxX)
        precondition(abs(scroll.contentView.bounds.width-field.frame.maxX-field.frame.minX)<1)
    }
    let edited=editor(1,"",false,nil,{_,_,_ in})
    defer{editorRelease(edited)}
    let body="First line\n\nLast line"
    let extra=body+"\n\n\n\n"
    addSection(edited,1,"First",extra,false,true,true,"",true)
    addSection(edited,2,"Second",body,false,true,true,"",false)
    let short=Unmanaged<DocumentScroll>.fromOpaque(edited).takeUnretainedValue()
    pageInset(edited,nil,154,76,41,50)
    firstLayout(edited,short.frame.width,short.frame.height)
    let initialHeight=paperHeight(edited)
    precondition(initialHeight>0)
    short.layoutSubtreeIfNeeded()
    let parts=short.documentView as! SectionPage
    parts.arrange()
    precondition(paperHeight(edited)==initialHeight)
    let title=editor(1,"Title",false,"Today",{_,_,_ in})
    defer{editorRelease(title)}
    precondition(reopenEditor(title,edited,2))
    precondition(short.editor.generation==2 && parts.rows.allSatisfy{$0.field.generation==2})
    firstLayout(edited,short.frame.width,short.frame.height)
    precondition(paperHeight(edited)==initialHeight)
    let heading=Unmanaged<DocumentScroll>.fromOpaque(title).takeUnretainedValue().editor
    precondition(heading.generation==2)
    heading.didChangeText()
    precondition(!reopenEditor(title,edited,3))
    let first=parts.rows[0]
    precondition(first.height==parts.rows[1].height,"\(first.height) vs \(parts.rows[1].height)")
    let next=parts.rows[1].header.frame.minY
    // Give the sheet just enough clearance to fit, like a short two-clip sheet.
    let fit=parts.frame.height+10
    short.setFrameSize(NSSize(width:short.frame.width,height:fit))
    short.layoutSubtreeIfNeeded()
    parts.arrange()
    first.field.setSelectedRange(NSRange(location:2,length:0))
    precondition(first.field.becomeFirstResponder())
    pageWheel(edited,-21)
    precondition(short.maxScrollY==0 && short.atBottom && short.travel==0)
    precondition(paperHeight(edited)==fit-10)
    short.setFrameSize(NSSize(width:short.frame.width,height:fit+150))
    short.layoutSubtreeIfNeeded()
    precondition(paperHeight(edited)==fit-10)
    short.setFrameSize(NSSize(width:short.frame.width,height:fit))
    short.layoutSubtreeIfNeeded()
    precondition(parts.rows[1].header.frame.minY==next)
    first.field.setSelectedRange(NSRange(location:(extra as NSString).length,length:0))
    precondition(parts.rows[1].header.frame.minY>next && short.maxScrollY>0)
    pageWheel(edited,-21)
    precondition(short.travel==21)
    first.field.setSelectedRange(NSRange(location:3,length:0))
    precondition(short.maxScrollY==0 && short.travel==0 && short.contentView.bounds.minY==0)
    precondition(first.field.resignFirstResponder())
    precondition(parts.rows[1].header.frame.minY==next && first.field.plainText==extra)
    addSection(edited,3,"Recording","",false,true,false,"",true)
    pageInset(edited,nil,154,64,41,50)
    short.layoutSubtreeIfNeeded()
    parts.arrange()
    pageEnd(edited)
    let silent=parts.rows.last!
    precondition(silent.unvoiced && silent.field.plainText.isEmpty && silent.copyButton.isHidden)
    precondition(silent.header.frame.height>38 && short.atBottom)
    precondition(abs(short.documentVisibleRect.maxY-silent.field.frame.maxY-64)<1)
    pageInset(edited,nil,190,64,41,50)
    short.layoutSubtreeIfNeeded()
    parts.arrange()
    precondition(short.atBottom)
    let mid=page.frame.height*0.52
    precondition(mid>500)
    scroll.contentView.scroll(to:NSPoint(x:0,y:mid))
    // Appending a recording extends the paper without moving the reader.
    let before=scroll.documentVisibleRect.minY, oldEnd=scroll.maxScrollY
    pageInset(root,nil,154,76,41,50,132)
    scroll.layoutSubtreeIfNeeded()
    page.arrange()
    precondition(scroll.documentVisibleRect.minY==before && scroll.maxScrollY==oldEnd+132)
    precondition(previewBottom(root) == -132 && !scroll.atBottom)
    pageEnd(root)
    precondition(scroll.atBottom && previewBottom(root)==76)
    pageWheel(root,48)
    precondition(!scroll.atBottom && previewBottom(root)==28)
    pageInset(root,nil,154,76,41,50)
    scroll.layoutSubtreeIfNeeded()
    page.arrange()
    precondition(scroll.maxScrollY==oldEnd)
    scroll.contentView.scroll(to:NSPoint(x:0,y:mid))
    let reading=ReadingAnchor(page,scroll.documentVisibleRect.minY)!
    for raw in [turns,"",turns,""] {
        stageBadges(root,1,raw)
        applyBadges(root)
        precondition(page.rows[0].field === field && field.plainText==sample)
        precondition(abs(reading.position()!-scroll.documentVisibleRect.minY)<45)
    }
    let rtl=SheetText(frame:NSRect(x:0,y:0,width:380,height:120))
    rtl.string="سلام به شما\nدوباره"
    rtl.font=NSFont.systemFont(ofSize:17)
    rtl.alignment = .right
    rtl.baseWritingDirection = .rightToLeft
    rtl.wantsLayer=true
    rtl.mark((rtl.string as NSString).range(of:"سلام"),follow:false)
    let bubble=rtl.layer!.sublayers!.last!
    let beginning=bubble.frame
    rtl.mark((rtl.string as NSString).range(of:"به"),follow:false)
    precondition(bubble === rtl.layer?.sublayers?.last)
    precondition(bubble.frame.midX<beginning.midX && bubble.cornerRadius>6)
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        precondition(bubble.animation(forKey:"bounds") is CAKeyframeAnimation)
    }
    for word in ["دوباره","سلام"] {
        rtl.mark((rtl.string as NSString).range(of:word),follow:false)
        precondition(bubble === rtl.layer?.sublayers?.last)
        precondition(bubble.opacity==1 && bubble.animation(forKey:"opacity")==nil)
    }
    rtl.mark(nil,follow:false)
    precondition(bubble.superlayer==nil)
    // The middle of every gap stays clear. Latin gets a small inset on
    // either side, while Persian retains the full space advance.
    for face in [NSFont.systemFont(ofSize:17), bodyFont] {
        rtl.font=face
        for (sample,word,next) in [
            ("قشنگ کار می‌کند","قشنگ","کار"),
            ("تلگرامو اومدم برداشتم","اومدم","برداشتم"),
            ("تلگرامو اومدم برداشتم","تلگرامو","اومدم"),
            ("one two three","two","three"),
            ("it is hilarious. In this","hilarious.","In"),
            ("این test کلمه","test","کلمه"),
            ("این test case کلمه","test","case"),
            ("one قشنگ کار two","قشنگ","کار")
        ] {
            rtl.string=sample
            rtl.baseWritingDirection=sample.hasPrefix("one") ? .leftToRight:.rightToLeft
            let text=sample as NSString
            let a=text.range(of:word), b=text.range(of:next)
            rtl.mark(NSRange(location:a.location,length:a.length+1),follow:false)
            let first=bubble.frame
            rtl.mark(b,follow:false)
            let second=bubble.frame
            let gap=max(first.minX-second.maxX,second.minX-first.maxX)
            let space=rtl.layoutManager!.glyphRange(forCharacterRange:NSRange(location:NSMaxRange(a),length:1),actualCharacterRange:nil)
            var spaceBox=CGRect.zero
            rtl.layoutManager!.enumerateEnclosingRects(forGlyphRange:space,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),in:rtl.textContainer!) { rect,_ in spaceBox=rect }
            let latin=word.first!.isASCII || next.first!.isASCII
            precondition(gap>0 && (latin ? gap<spaceBox.width : abs(gap-spaceBox.width)<0.5),"gap=\(gap) space=\(spaceBox.width)")
            let inside=spaceBox.offsetBy(dx:rtl.textContainerOrigin.x,dy:rtl.textContainerOrigin.y).insetBy(dx:latin ? spaceBox.width*0.46:0.1,dy:0)
            precondition(!first.intersects(inside) && !second.intersects(inside),"\(word) \(first) \(second) \(inside)")
            if let animation=bubble.animation(forKey:"bounds") as? CAKeyframeAnimation {
                precondition((animation.values as! [NSValue]).allSatisfy{$0.rectValue.width<=second.width})
                precondition(bubble.animation(forKey:"position")==nil)
            }
            rtl.mark(nil,follow:false)
        }
    }
    precondition(herdrWindow("dev.herdr.app",kAXWindowRole))
    precondition(!herdrWindow("dev.herdr.app",kAXButtonRole))
    precondition(!herdrWindow("com.apple.finder",kAXWindowRole))
    precondition(Browser(rawValue:"net.imput.helium") == .helium)
    precondition(Browser(rawValue:"app.zen-browser.zen") == .zen)
    precondition(Browser(rawValue:"dev.herdr.app") == nil)
    precondition(safeControl("AXTextField","AXSearchField",false,true))
    precondition(!safeControl("AXTextField","AXSecureTextField",false,true))
    precondition(!safeControl("AXTextArea","",true,true))
    precondition(!safeControl("AXTextArea","",false,false))
    precondition(isPasteShortcut("V",0) && isPasteShortcut("v",0))
    precondition(!isPasteShortcut("v",1) && !isPasteShortcut("v",nil) && !isPasteShortcut("x",0))
    let pasteboard=NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let input=NSTextView(frame:a.frame)
    input.string="before  after"
    input.setSelectedRange(NSRange(location:7,length:0))
    let mixed="سلام 🐧 Bobnevis"
    var count=0
    precondition(pastePayload(mixed,into:pasteboard,validate:{true},send:{
        count += 1
        return input.readSelection(from:pasteboard,type:.string)
    }))
    precondition(count==1 && input.string=="before \(mixed) after")
    input.string="before  after"
    input.setSelectedRange(NSRange(location:7,length:0))
    count=0
    precondition(pastePayload(mixed,into:pasteboard,menuAction:{
        precondition(pasteboard.string(forType:.string)==mixed)
        return {
            count += 1
            return input.readSelection(from:pasteboard,type:.string) ? .success : .failure
        }
    },validate:{true},send:{fatalError("sent keys after menu paste")}))
    precondition(count==1 && input.string=="before \(mixed) after")
    precondition(pastePayload(mixed,into:pasteboard,menuAction:{{.cannotComplete}},
                              validate:{true},send:{fatalError("retried ambiguous paste")}))
    precondition(!pastePayload(mixed,into:pasteboard,menuAction:{
        pasteboard.clearContents()
        return {fatalError("pasted after clipboard changed")}
    },validate:{true},send:{fatalError("sent after clipboard changed")}))
    var checks=0
    precondition(!pastePayload("changed",into:pasteboard,menuAction:{
        {fatalError("pressed menu after focus changed")}
    },validate:{
        checks += 1
        return checks==1
    },send:{fatalError("sent after focus changed")}))
    precondition(checks==2)
    print("Paper layout, word highlights, local destination, paste, focus and protected speaker checks passed")
}
#endif

// The document scrolls as a unit. Each text storage has its own edit and timing
// coordinates. Headings and actions are native siblings, never transcript text.
@_cdecl("bn_page_inset") public func pageInset(_ ptr:UnsafeMutableRawPointer,_ heading:UnsafeMutableRawPointer?,_ height:Double,_ bottom:Double,_ gutter:Double,_ top:Double,_ preview:Double=0) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue()
    if let heading {
        Unmanaged<DocumentScroll>.fromOpaque(heading).takeUnretainedValue().scrollTarget=scroll
    }
    guard scroll.paperInset != height || scroll.toolbarInset != bottom || scroll.gutter != gutter || scroll.scrollerInsets.top != top || scroll.previewHeight != preview else{return}
    // A suggestion can arrive while reading. Only compensate for the
    // change above the reader, never for a new section or a live preview.
    if scroll.paperInset>0, scroll.paperInset != height, scroll.previewHeight==preview,
       scroll.contentView.bounds.minY>0, let page=scroll.documentView as? SectionPage,
       page.anchor==nil, page.savedY==nil {
        page.savedY=max(0,scroll.contentView.bounds.minY+height-scroll.paperInset)
    }
    scroll.gutter=gutter
    scroll.backgroundColor=scroll.workspaceColor
    scroll.automaticallyAdjustsContentInsets=false
    scroll.scrollerInsets=NSEdgeInsets(top:top,left:0,bottom:0,right:0)
    scroll.tile()
    scroll.toolbarInset=bottom
    scroll.previewHeight=preview
    scroll.paperInset=height
    if scroll.documentView === scroll.editor {
        // A newly typed note keeps the original text storage and undo stack.
        scroll.editor.headingInset=height
        scroll.editor.bottomInset=bottom+preview
        scroll.editor.textContainerInset=NSSize(width:21,height:6+(height+bottom+preview)/2)
        scroll.editor.invalidateTextContainerOrigin()
        scroll.editor.sizeToFit()
    }
    scroll.needsLayout=true
}
@_cdecl("bn_page_offset") public func pageOffset(_ ptr:UnsafeMutableRawPointer,_ bottom:UnsafeMutablePointer<Bool>)->Double {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue()
    bottom.pointee=scroll.atBottom
    return scroll.travel
}
// Measure new sections at their actual text width, before the first GPUI frame.
@_cdecl("bn_first_layout") public func firstLayout(_ ptr:UnsafeMutableRawPointer,_ width:Double,_ height:Double) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue()
    guard width>0, height>0, scroll.documentView is SectionPage else{return}
    scroll.setFrameSize(NSSize(width:width,height:height))
    scroll.layoutSubtreeIfNeeded()
}
@_cdecl("bn_paper_height") public func paperHeight(_ ptr:UnsafeMutableRawPointer)->Double {
    Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue().naturalHeight
}
@_cdecl("bn_preview_bottom") public func previewBottom(_ ptr:UnsafeMutableRawPointer)->Double {
    Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue().previewBottom
}
@_cdecl("bn_page_end") public func pageEnd(_ ptr:UnsafeMutableRawPointer) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue()
    scroll.layoutSubtreeIfNeeded()
    if scroll.liveField?.playing==true {scroll.suspended=true}
    let end=NSPoint(x:0,y:scroll.maxScrollY)
    scroll.contentView.scroll(to:end)
    scroll.reflectScrolledClipView(scroll.contentView)
}
@_cdecl("bn_page_wheel") public func pageWheel(_ ptr:UnsafeMutableRawPointer,_ delta:Double) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(ptr).takeUnretainedValue()
    guard scroll.maxScrollY>0, delta != 0 else{return}
    if scroll.liveField?.playing==true {scroll.suspended=true}
    let y=min(max(0,scroll.contentView.bounds.minY-delta),scroll.maxScrollY)
    scroll.contentView.scroll(to:NSPoint(x:0,y:y))
    scroll.reflectScrolledClipView(scroll.contentView)
}
private final class SectionPage: NSView {
    override var isFlipped: Bool {true}
    var paperColor=NSColor.white {didSet{if oldValue != paperColor {needsDisplay=true}}}
    override func draw(_ dirtyRect:NSRect) {
        paperColor.setFill()
        dirtyRect.fill()
    }
    var rows = [SectionRow]()
    var pendingLabels=[Int64:String]()
    var anchor: Int64?
    var savedY:CGFloat?
    var layingOut=false
    var lastWidth:CGFloat=0
    func arrange(){
        guard !layingOut, let scroll=enclosingScrollView, scroll.contentSize.width>10 else{return}
        layingOut=true
        defer{layingOut=false}
        let margin:CGFloat=20
        let width=max(1,scroll.contentView.bounds.width-margin*2)
        let changed=lastWidth != width
        lastWidth=width
        var y=(scroll as? DocumentScroll)?.paperInset ?? 0
        for row in rows {
            // Reserve the divider above a section, never below the final text.
            let divider:CGFloat = row === rows.first ? 0 : 44
            row.header.frame=NSRect(x:margin,y:y,width:width,height:38+divider)
            y+=40+divider
            let field=row.field
            if changed || row.dirty {
                field.setFrameSize(NSSize(width:width,height:max(44,field.frame.height)))
                if let manager=field.layoutManager, let box=field.textContainer {
                    manager.ensureLayout(for:box)
                    row.measure(manager,box)
                }
                row.dirty=false
            }
            field.frame=NSRect(x:margin,y:y,width:width,height:row.height)
            y+=row.height
        }
        let paper=scroll as? DocumentScroll
        y+=max(24,paper?.toolbarInset ?? 0) + (paper?.previewHeight ?? 0)
        paper?.naturalHeight=ceil(y)
        setFrameSize(NSSize(width:scroll.contentSize.width,height:max(scroll.contentSize.height,y)))
        if let savedY, width>200,scroll.contentSize.height>60{
            self.savedY=nil
            anchor=nil
            scroll.contentView.scroll(to:NSPoint(x:0,y:min(savedY,max(0,y-scroll.contentSize.height))))
            scroll.reflectScrolledClipView(scroll.contentView)
        }else if let anchor,let row=rows.first(where:{$0.id==anchor}),width>200,scroll.contentSize.height>60 {
            self.anchor=nil
            scroll.contentView.scroll(to:NSPoint(x:0,y:row === rows.first ? 0 : min(max(0,row.header.frame.minY-50),max(0,y-scroll.contentSize.height))))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}
private func chipText(_ string:String,_ size:CGFloat,_ color:NSColor,bold:Bool=true)->NSAttributedString {
    let font=bundledFont(bold ? "Vazirmatn-Bold":"Vazirmatn-Medium",size) ?? .systemFont(ofSize:size,weight:bold ? .semibold:.medium)
    let paragraph=NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingMiddle
    paragraph.alignment = .center
    return NSAttributedString(string:string,attributes:[.font:font,.foregroundColor:color,.paragraphStyle:paragraph])
}
private func drawSymbol(_ name:String,_ tint:NSColor,_ frame:NSRect) {
    let config=NSImage.SymbolConfiguration(paletteColors:[tint])
    guard let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(config) else{return}
    let scale=min(frame.width/image.size.width,frame.height/image.size.height)
    let w=image.size.width*scale,h=image.size.height*scale
    image.draw(in:NSRect(x:frame.midX-w/2,y:frame.midY-h/2,width:w,height:h))
}

private final class SectionHeader:NSView {
    weak var row:SectionRow?
    var ink=NSColor.secondaryLabelColor
    var tint=NSColor.systemOrange
    var actionWidth:CGFloat=0
    var source=""
    var details=""
    var icon=""
    override func draw(_ dirtyRect:NSRect) {
        let w=bounds.width
        if bounds.height>38 {
            let y:CGFloat=60
            ink.withAlphaComponent(0.18).setFill()
            for origin in [CGFloat(0), w/2+12] {
                NSRect(x:origin,y:y,width:max(0,w/2-12),height:0.5).fill()
            }
            tint.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn:NSRect(x:w/2-2,y:y-2,width:4,height:4)).fill()
        }
        let center:CGFloat=19
        let rtl = !englishUI
        let available=max(0,w-actionWidth-8)
        func frame(_ x:CGFloat,_ width:CGFloat,_ height:CGFloat)->NSRect {
            NSRect(x:rtl ? w-x-width:x,y:center-height/2,width:width,height:height)
        }
        let circle=frame(0,20,20)
        tint.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn:circle).fill()
        drawSymbol(icon,tint,circle.insetBy(dx:4.5,dy:4.5))
        let title=chipText(source,12,ink)
        let meta=chipText(details,11,ink.withAlphaComponent(0.7),bold:false)
        let edited=chipText(englishUI ? "Edited" : "ویرایش‌شده",11,tint)
        let badge=ceil(edited.size().width)+30
        let showBadge=row?.edited==true && available>badge+95
        let rest=available-28-(showBadge ? badge+10:0)
        let metaWidth=min(ceil(meta.size().width),max(0,rest-68))
        let titleWidth=max(0,min(ceil(title.size().width),rest-metaWidth))
        title.draw(in:frame(28,titleWidth,title.size().height))
        if metaWidth>0 {meta.draw(in:frame(28+titleWidth,metaWidth,meta.size().height))}
        if showBadge {
            let x=28+titleWidth+metaWidth+10
            tint.withAlphaComponent(0.17).setFill()
            NSBezierPath(roundedRect:frame(x,badge,23),xRadius:12,yRadius:12).fill()
            drawSymbol("pencil",tint,frame(x+7,11,11))
            edited.draw(in:frame(x+21,badge-26,edited.size().height))
        }
    }
    override func hitTest(_ p:NSPoint)->NSView? {
        guard let hit=super.hitTest(p) else{return nil}
        return NSApp.currentEvent?.type == .rightMouseDown ? self : hit
    }
    override func rightMouseDown(with event:NSEvent) {row?.options(event.locationInWindow)}
}
private final class SectionRow: NSObject {
    let field:SheetText
    let id:Int64
    var dirty=true
    var editing=false
    private var lastTextEnd:Int?
    private var readingHeight:CGFloat=52
    private var editingHeight:CGFloat=52
    private(set) var height:CGFloat=52

    // Focus can change on an app switch or a click anywhere in the sheet.
    // Only reveal trailing empty lines if the caret actually enters them.
    private var requiredHeight:CGFloat {
        guard editing,let lastTextEnd else{return readingHeight}
        let selection=field.selectedRange()
        return selection.length==0 && selection.location>lastTextEnd ? editingHeight : readingHeight
    }
    @objc func selectionChanged(_ notification:Notification? = nil) {
        let next=requiredHeight
        guard height != next else{return}
        height=next
        (field.superview as? SectionPage)?.arrange()
    }
    func measure(_ manager:NSLayoutManager,_ box:NSTextContainer) {
        let end=manager.usedRect(for:box).maxY
        readingHeight=max(52,ceil(end)+20)
        lastTextEnd=nil
        if field.string.last?.isNewline == true {
            editingHeight=max(readingHeight,ceil(manager.extraLineFragmentRect.maxY)+20)
            let last=(field.string as NSString).rangeOfCharacter(from:.whitespacesAndNewlines.inverted,options:.backwards)
            if last.location != NSNotFound {
                lastTextEnd=NSMaxRange(last)
                let glyph=manager.glyphIndexForCharacter(at:last.location)
                let line=manager.lineFragmentUsedRect(forGlyphAt:glyph,effectiveRange:nil)
                // TextKit includes line spacing before a trailing return.
                let style=field.textStorage?.attribute(.paragraphStyle,at:last.location,effectiveRange:nil) as? NSParagraphStyle
                readingHeight=max(52,ceil(line.maxY-(style?.lineSpacing ?? 0))+20)
            } else {
                lastTextEnd=0
                readingHeight=52
            }
        }
        height=requiredHeight
    }
    static let dateIn:DateFormatter = {
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.dateFormat="yyyy/MM/dd  HH:mm"
        return f
    }()
    let header=SectionHeader()
    let play=NSButton()
    let copyButton=NSButton()
    var edited=false
    var unvoiced=false
    func button(_ button:NSButton,_ symbol:String,_ title:String,_ tag:Int,_ x:CGFloat){
        button.isBordered=false
        button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:title)
        button.imagePosition = .imageOnly
        button.toolTip=title
        button.tag=tag
        button.target=self
        button.action=#selector(press(_:))
        button.frame=NSRect(x:x,y:4,width:30,height:30)
        button.alphaValue = (tag == -7 ? 1:0.74)
        header.addSubview(button)
    }
    init(_ field:SheetText,_ id:Int64,_ title:String,_ audio:Bool,_ edited:Bool){
        self.field=field;self.id=id
        super.init()
        field.row=self
        NotificationCenter.default.addObserver(self,selector:#selector(selectionChanged(_:)),name:NSTextView.didChangeSelectionNotification,object:field)
        header.row=self
        header.frame=NSRect(x:0,y:0,width:400,height:38)
        button(NSButton(),"ellipsis",(englishUI ? "Section options" : "گزینه‌های بخش"),-8,0)
        button(copyButton,"doc.on.doc",(englishUI ? "Copy text" : "کپی متن"),-11,34)
        var x:CGFloat=70
        if audio {
            button(play,"play.fill",(englishUI ? "Play or pause" : "پخش یا مکث"),-7,x)
            button(NSButton(),"captions.bubble",(englishUI ? "Save subtitles" : "ذخیرهٔ زیرنویس"),-12,x+34)
            x+=68
        }
        let pieces=title.components(separatedBy:"\t")
        header.source=pieces.first ?? title
        if pieces.count>1 {
            let fields=pieces[1].components(separatedBy:"   ·   ")
            let stamp=Self.dateIn.date(from:fields[0]).map {date in
                (englishUI ? SheetDates.stampEN : SheetDates.stampFA).string(from:date)
            } ?? fields[0]
            header.details="   ·   "+([stamp]+fields.dropFirst()).joined(separator:"   ·   ")
        }
        header.icon=pieces.count>2 ? pieces[2] : (audio ? "mic.fill" : "note.text")
        unvoiced = field.string.isEmpty && !edited && header.icon != "note.text"
        if unvoiced {
            copyButton.isHidden=true
            header.subviews.first(where:{$0.tag == -12})?.isHidden=true
            play.frame.origin.x=34
            x=68
        }
        header.actionWidth=x
        if englishUI {
            for button in header.subviews {
                button.frame.origin.x=400-button.frame.maxX
                button.autoresizingMask=[.minXMargin]
            }
        }
        self.edited=edited
        header.setAccessibilityLabel(header.source+header.details)
    }
    func updateLabel(){header.needsDisplay=true}
    func send(_ code:Int,_ value:String="") {
        "\(id)|\(value)".withCString{field.callback?(field.generation,$0,code)}
    }
    func options(_ point:NSPoint) {
        guard let view=field.window?.contentView else{return}
        let p=view.convert(point,from:nil)
        send(-8,"\(p.x),\(view.isFlipped ? p.y : view.bounds.height-p.y)")
    }
    @objc func press(_ sender:NSButton){
        if sender.tag == -8 {
            let frame=sender.convert(sender.bounds,to:nil)
            options(NSPoint(x:frame.midX,y:frame.minY-2))
        } else if sender===copyButton {
            let text=field.plainText
            guard !text.isEmpty else{return}
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text,forType:.string)
            sender.image=NSImage(systemSymbolName:"checkmark",accessibilityDescription:"Copied")
            DispatchQueue.main.asyncAfter(deadline:.now()+1.4){[weak sender] in
                sender?.image=NSImage(systemSymbolName:"doc.on.doc",accessibilityDescription:"Copy")
            }
        } else {send(sender.tag)}
    }
}
private var englishUI=false
// GPUI loads fonts into a private collection. AppKit needs its own
// descriptors for the same bytes. This does not install any system fonts.
private var bundledFaces=[String:CTFontDescriptor]()
@_cdecl("bn_load_font") public func loadFont(_ bytes:UnsafePointer<UInt8>,_ length:Int) {
    let data=Data(bytes:bytes,count:length)
    guard let faces=CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor] else{return}
    for face in faces {
        let font=CTFontCreateWithFontDescriptor(face,17,nil) as NSFont
        bundledFaces[font.fontName]=face
    }
}
private func bundledFont(_ name:String,_ size:CGFloat)->NSFont? {
    guard let face=bundledFaces[name] else {return NSFont(name:name,size:size)}
    return CTFontCreateWithFontDescriptor(face,size,nil) as NSFont
}
private var bodyFont=NSFont.systemFont(ofSize:17)
@_cdecl("bn_font") public func fontPreference(_ name:UnsafePointer<CChar>,_ size:Double,_ english:Bool){
    englishUI=english
    bodyFont=bundledFont(String(cString:name),size) ?? NSFont.systemFont(ofSize:size,weight:.light)
}
private let badgeKey=NSAttributedString.Key("dev.bobnevis.speakerBadge")

// TextKit lays out a single protected attachment per turn. Its hit targets
// share the same coordinates as the capsule, even in a right-to-left line.
private final class SpeakerBadge: NSObject {
    let image:NSImage
    let candidate:Int64?
    let yes:NSRect
    let no:NSRect
    let pill:NSRect
    init(_ parts:[Substring], slot:Int64, rtl:Bool) {
        let linked=parts.count>3 ? Int64(parts[3]):nil
        let suggestion=parts.count>5 ? Int64(parts[4]):nil
        candidate=suggestion
        let colors:[UInt32]=[0xf07836,0x569ae2,0x38b88a,0xb387ef,0xe96579,0xd9a330]
        let light:[UInt32]=[0xa44314,0x215b9c,0x106948,0x7041a1,0x9f314d,0x875602]
        let index=Int((linked ?? slot).magnitude % UInt64(colors.count))
        let tint=NSColor(name:nil) { appearance in
            inkColor(appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? colors[index]:light[index])
        }
        let name=String(parts[2])
        let text=chipText(name,12,tint)
        let initial=chipText(String(name.prefix(1)).uppercased(),10,.white)
        let prompt=chipText(suggestion == nil ? "" : (englishUI ? "Sounds like \(parts[5])?" : "صدای \(parts[5]) است؟"),11,.secondaryLabelColor,bold:false)
        let avatar:CGFloat=linked == nil ? 8:16
        let main=min(ceil(text.size().width),132)+avatar+42
        let other:CGFloat=suggestion == nil ? 0:min(ceil(prompt.size().width),128)+75
        let width=main+(other==0 ? 0:other+6)
        func frame(_ x:CGFloat,_ w:CGFloat,_ h:CGFloat)->NSRect {
            NSRect(x:rtl ? width-x-w:x,y:(26-h)/2,width:w,height:h)
        }
        let chip=frame(0,main,24)
        let check=frame(width-43,18,18), close=frame(width-21,18,18)
        pill=chip
        yes=check
        no=close
        image=NSImage(size:NSSize(width:width,height:26),flipped:false){_ in
            tint.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect:chip,xRadius:12,yRadius:12).fill()
            tint.setFill()
            NSBezierPath(ovalIn:frame(9,avatar,avatar)).fill()
            if linked != nil {
                initial.draw(in:frame(9,avatar,initial.size().height))
            }
            text.draw(in:frame(15+avatar,main-avatar-40,text.size().height))
            drawSymbol(linked == nil ? "person.crop.circle.badge.plus":"chevron.down",.secondaryLabelColor,frame(main-20,12,12))
            if other>0 {
                let outline=NSBezierPath(roundedRect:frame(main+6,other,22).insetBy(dx:0.5,dy:0.5),xRadius:11,yRadius:11)
                outline.setLineDash([3,3],count:2,phase:0)
                NSColor.secondaryLabelColor.withAlphaComponent(0.5).setStroke()
                outline.stroke()
                drawSymbol("waveform",.secondaryLabelColor,frame(main+14,11,11))
                prompt.draw(in:frame(main+29,other-71,prompt.size().height))
                for (rect,symbol,fill) in [(check,"checkmark",NSColor.systemOrange),(close,"xmark",NSColor.secondaryLabelColor)] {
                    fill.withAlphaComponent(0.18).setFill()
                    NSBezierPath(ovalIn:rect).fill()
                    drawSymbol(symbol,.labelColor,rect.insetBy(dx:4.5,dy:4.5))
                }
            }
            return true
        }
        image.accessibilityDescription=name
    }
}

private let speakerKey=NSAttributedString.Key("dev.bobnevis.speaker")
private extension SheetText {
    var plainText:String {
        guard !badges.isEmpty else{return string}
        let copy=NSMutableString(string:string)
        for badge in badges.reversed(){copy.deleteCharacters(in:badge.0)}
        return copy as String
    }
    func originalIndex(_ at:Int)->Int{
        var index=at
        for (range,_) in badges where range.location<at {index-=min(range.length,at-range.location)}
        return index
    }
    func screenIndex(_ at:Int,_ trailing:Bool=false)->Int {
        var index=at
        for (range,_) in badges where range.location<index || (!trailing && range.location==index) {index+=range.length}
        return index
    }
    func refreshBadges(){
        badges.removeAll(keepingCapacity:true)
        guard let storage=textStorage else{return}
        storage.enumerateAttribute(speakerKey,in:NSRange(location:0,length:storage.length)){v,r,_ in
            if let slot=v as? Int64 {badges.append((r,slot))}
        }
    }
    func installSpeakers(_ raw:String){
        guard let storage=textStorage,raw != renderedLabels else{return}
        let old=selectedRange()
        let start=originalIndex(old.location), end=originalIndex(NSMaxRange(old))
        let normal=typingAttributes
        renderedLabels=raw
        storage.beginEditing()
        for (r,_) in badges.reversed(){storage.deleteCharacters(in:r)}
        let length=storage.length
        let rtl=defaultParagraphStyle?.baseWritingDirection == .rightToLeft
        var cache=[Substring:SpeakerBadge]()
        for line in raw.split(separator:"\n").reversed() {
            let p=line.split(separator:"|",maxSplits:5,omittingEmptySubsequences:false)
            guard p.count>=3,let at=Int(p[0]),let slot=Int64(p[1]),at>=0,at<=length else{continue}
            let key=line[p[1].startIndex...]
            let badge=cache[key] ?? SpeakerBadge(p,slot:slot,rtl:rtl)
            cache[key]=badge
            let attachment=NSTextAttachment()
            attachment.attachmentCell=NSTextAttachmentCell(imageCell:badge.image)
            let label=NSMutableAttributedString(string:at>0 ? "\n":"")
            label.append(NSAttributedString(attachment:attachment))
            label.append(NSAttributedString(string:"\n"))
            var attrs=normal
            attrs.removeValue(forKey:.attachment)
            attrs[speakerKey]=slot
            attrs[badgeKey]=badge
            attrs[.font]=NSFont.systemFont(ofSize:12)
            let style=defaultParagraphStyle?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.lineSpacing=3
            style.alignment=rtl ? .right:.left
            attrs[.paragraphStyle]=style
            label.addAttributes(attrs,range:NSRange(location:0,length:label.length))
            storage.insert(label,at:at)
        }
        storage.endEditing()
        refreshBadges()
        let a=screenIndex(start),b=screenIndex(end,true)
        if a<=storage.length {setSelectedRange(NSRange(location:a,length:max(0,min(storage.length,b)-a)))}
        typingAttributes=normal
        invalidateMarker()
        row?.dirty=true
    }
}
// Anchor on the same visible text through changes to line wrapping above it.
private struct ReadingAnchor {
    let field:SheetText
    let at:Int
    let delta:CGFloat
    init?(_ page:SectionPage,_ y:CGFloat){
        guard y>1, let row=page.rows.first(where:{$0.field.frame.maxY>y}) else{return nil}
        let f=row.field
        guard let lm=f.layoutManager,let box=f.textContainer,lm.numberOfGlyphs>0 else{return nil}
        let origin=f.frame.minY+f.textContainerOrigin.y
        let point=NSPoint(x:box.containerSize.width*0.5,y:max(0,y-origin+8))
        let glyph=min(lm.numberOfGlyphs-1,lm.glyphIndex(for:point,in:box))
        field=f
        at=f.originalIndex(lm.characterIndexForGlyph(at:glyph))
        delta=y-origin-lm.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil).minY
    }
    func position()->CGFloat?{
        guard let lm=field.layoutManager,lm.numberOfGlyphs>0 else{return nil}
        let index=field.screenIndex(at)
        guard index<(field.textStorage?.length ?? 0) else{return nil}
        let glyph=lm.glyphIndexForCharacter(at:index)
        return field.frame.minY+field.textContainerOrigin.y+lm.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil).minY+delta
    }
}
@_cdecl("bn_badges") public func stageBadges(_ pointer:UnsafeMutableRawPointer,_ id:Int64,_ raw:UnsafePointer<CChar>){
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    (scroll.documentView as? SectionPage)?.pendingLabels[id]=String(cString:raw)
}
@_cdecl("bn_apply_badges") public func applyBadges(_ pointer:UnsafeMutableRawPointer){
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    guard let page=scroll.documentView as? SectionPage else{return}
    let updates=page.rows.compactMap{row -> (SheetText,String)? in
        guard let labels=page.pendingLabels[row.id],row.field.renderedLabels != labels else{return nil}
        return (row.field,labels)
    }
    page.pendingLabels.removeAll(keepingCapacity:true)
    guard !updates.isEmpty else{return}
    let y=scroll.documentVisibleRect.minY
    let anchor=ReadingAnchor(page,y)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (field,raw) in updates {field.installSpeakers(raw)}
    page.arrange()
    let target=max(0,min(anchor?.position() ?? y,page.frame.height-scroll.contentSize.height))
    scroll.contentView.scroll(to:NSPoint(x:0,y:target))
    scroll.reflectScrolledClipView(scroll.contentView)
    CATransaction.commit()
}
@_cdecl("bn_section") public func addSection(_ pointer:UnsafeMutableRawPointer,_ id:Int64,_ title:UnsafePointer<CChar>,_ body:UnsafePointer<CChar>,_ rtl:Bool,_ audio:Bool,_ edited:Bool,_ speaker:UnsafePointer<CChar>,_ active:Bool){
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    let page:SectionPage
    if let current=scroll.documentView as? SectionPage {page=current}
    else {
        page=SectionPage(frame:scroll.bounds)
        scroll.documentView=page
    }
    guard let change=scroll.editor.callback else{return}
    let field=SheetText(frame:NSRect(x:0,y:0,width:400,height:120))
    configureField(field,scroll.editor.generation,body,rtl,nil,change)
    field.autoresizingMask=[]
    // Each section is measured in full. Keep a contiguous glyph layout
    // through width changes and speaker label insertions.
    field.layoutManager?.allowsNonContiguousLayout=false
    field.isVerticallyResizable=false
    field.drawsBackground=false
    field.installSpeakers(String(cString:speaker))
    let row=SectionRow(field,id,String(cString:title),audio,edited)
    page.rows.append(row)
    page.addSubview(row.header)
    page.addSubview(field)
    if active {page.anchor=id}
    scroll.needsLayout=true
}
@_cdecl("bn_active_section") public func activeSection(_ pointer:UnsafeMutableRawPointer,_ id:Int64,_ playing:Bool){
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    guard let page=scroll.documentView as? SectionPage else{return}
    if scroll.active != id {
        scroll.liveField?.playing=false
        scroll.liveField?.mark(nil,follow:false)
        scroll.liveField?.row?.play.image=NSImage(systemSymbolName:"play.fill",accessibilityDescription:"Play")
        scroll.liveField=page.rows.first(where:{$0.id==id})?.field
        scroll.active=id
        scroll.running=nil
    }
    if scroll.running != playing {
        scroll.suspended=false
        scroll.running=playing
        scroll.liveField?.row?.play.image=NSImage(systemSymbolName:playing ? "pause.fill":"play.fill",accessibilityDescription:playing ? "Pause":"Play")
    }
}

@_cdecl("bn_restore") public func restore(){restoreWorkspace()}
// Read-only checks for the running binary. Opening Settings must not prompt.
@_cdecl("bn_permission_status") public func permissionStatus(_ kind:Int32)->Int32 {
    switch kind {
    case 1:
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .authorized:return 1
        case .notDetermined:return 2
        case .restricted:return 3
        default:return 0
        }
    case 2:return AXIsProcessTrusted() ? 1:0
    case 3:return CGPreflightScreenCaptureAccess() ? 1:0
    default:return 0
    }
}
@_cdecl("bn_reduce_motion") public func reduceMotion()->Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
}
@_cdecl("bn_permission") public func permission(_ kind:Int32){
    switch kind{
    case 1:
        if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined{AVCaptureDevice.requestAccess(for:.audio){_ in}}
        else{openPrivacy("Microphone")}
    case 2:
        if !AXIsProcessTrusted(){
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
        }
        openPrivacy("Accessibility")
    case 3:
        if CGPreflightScreenCaptureAccess() {
            openPrivacy("ScreenCapture")
            return
        }
        // Querying shareable content triggers the same native permission flow
        // as Record without starting a stream or saving any audio or images.
        Task { @MainActor in
            do {
                _ = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            } catch {
                if !CGPreflightScreenCaptureAccess() {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    openPrivacy("ScreenCapture")
                }
            }
        }
    default:break
    }
}
private func openPrivacy(_ name:String){
    if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_\(name)"){NSWorkspace.shared.open(url)}
}
@_cdecl("bn_login") public func login(_ action:Int32)->Int32{
    let service=SMAppService.mainApp
    do{
        if action==1{try service.register()}
        if action==0{try service.unregister()}
        if service.status == .requiresApproval && action==1{SMAppService.openSystemSettingsLoginItems()}
        return service.status == .enabled ? 1:0
    }catch{return -1}
}
@_cdecl("bn_field") public func field(_ generation:Int64,_ value:UnsafePointer<CChar>,_ hint:UnsafePointer<CChar>,_ change:TextChange,_ paper:UInt32,_ ink:UInt32,_ muted:UInt32)->UnsafeMutableRawPointer{
    queryBox(generation,String(cString:value),String(cString:hint),change,paper,ink,muted)
}
@_cdecl("bn_read_position") public func readPosition(_ p:UnsafeMutableRawPointer)->Double{
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(p).takeUnretainedValue()
    guard let page=scroll.documentView as? SectionPage,scroll.contentSize.height>60 else{return -1}
    let visible=scroll.documentVisibleRect
    return page.frame.height-visible.maxY>80 ? visible.minY : -1
}
@_cdecl("bn_restore_position") public func restorePosition(_ p:UnsafeMutableRawPointer,_ y:Double){
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(p).takeUnretainedValue()
    (scroll.documentView as? SectionPage)?.savedY=y
    scroll.needsLayout=true
}
