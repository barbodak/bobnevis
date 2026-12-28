import AppKit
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
// AppKit keeps menu targets weak. Keep this one for the life of the app.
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
private var statusTarget: ChoiceTarget?
private var statusItem: NSStatusItem?
@_cdecl("bn_status") public func installStatus(_ choice:@escaping MenuChoice) -> Bool {
    let target = ChoiceTarget(choice)
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    guard let button = item.button else {return false}
    statusTarget = target
    statusItem = item
    button.image = NSImage(systemSymbolName:"waveform",accessibilityDescription:"باب‌نویس")
    if button.image == nil {button.title = "باب‌نویس"}
    button.toolTip = "باب‌نویس"
    let menu = NSMenu()
    menu.userInterfaceLayoutDirection = .rightToLeft
    menu.addItem(target.item("نمایش باب‌نویس","macwindow",10))
    menu.addItem(target.item("شروع دیکته","mic",11))
    menu.addItem(target.item("تنظیمات…","gearshape",12))
    menu.addItem(.separator())
    menu.addItem(target.item("خروج کامل","power",13))
    item.menu = menu
    return true
}
@_cdecl("bn_status_state") public func statusState(_ recording:Bool, _ speaking:Bool, _ busy:Bool) {
    guard let item = statusItem else {return}
    item.button?.title = recording || speaking ? " ●" : (busy ? " …" : "")
    item.menu?.item(withTag:11)?.title = speaking ? "پایان دیکته" : "شروع دیکته"
}
@_cdecl("bn_source_running") public func sourceRunning(_ id:UnsafePointer<CChar>) -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier:String(cString:id)).contains { !$0.isTerminated }
}
@_cdecl("bn_popup") public func popup(_ mode:Int32,_ app:UnsafePointer<CChar>,_ choice:@escaping MenuChoice) {
    let current=String(cString:app)
    // Let GPUI finish dispatching the click before AppKit enters menu tracking.
    DispatchQueue.main.async {
        guard let window=NSApp.keyWindow ?? NSApp.mainWindow, let view=window.contentView else {return}
        let target=ChoiceTarget(choice)
        let menu=NSMenu()
        menu.userInterfaceLayoutDirection = .rightToLeft
        menu.minimumWidth=220
        if mode == -2 {
            menu.addItem(.sectionHeader(title:"زبان گفتار"))
            for (key,title) in [("auto","خودکار"),("fa","فارسی"),("en","انگلیسی")] {
                menu.addItem(target.item(title,nil,7,checked:current==key,app:key))
            }
        } else if mode == -1 {
            menu.addItem(target.item("ذخیرهٔ مارک‌داون…","square.and.arrow.down",4))
            menu.addItem(target.item("زیرنویس برگه (SRT)…","captions.bubble",6))
            menu.addItem(target.item("کپی متن","doc.on.doc",5))
        } else {
            menu.addItem(.sectionHeader(title:"ضبط از"))
            menu.addItem(target.item("میکروفون","mic",1,checked:mode==1))
            var seen=Set<String>()
            let apps=NSWorkspace.shared.runningApplications.compactMap { app -> (String,String)? in
                guard app.activationPolicy == .regular, !app.isTerminated,
                      let id=app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                      let name=app.localizedName, seen.insert(id).inserted else {return nil}
                return (id,name.replacingOccurrences(of:"\t",with:" "))
            }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            for (tag,title,symbol) in [(2,"صدای سیستم","speaker.wave.2"),(3,"میکروفون و صدای سیستم","waveform.and.mic")] {
                let item=target.item(title,symbol,tag,checked:Int(mode)==tag)
                let sources=NSMenu(title:title)
                sources.userInterfaceLayoutDirection = .rightToLeft
                sources.addItem(.sectionHeader(title:"صدا از برنامه"))
                sources.addItem(target.item("همهٔ برنامه‌ها","macwindow",tag,checked:Int(mode)==tag && current.isEmpty,app:""))
                sources.addItem(.separator())
                for (id,name) in apps {
                    sources.addItem(target.item(name,nil,tag,checked:Int(mode)==tag && current==id,app:id))
                }
                item.submenu=sources
                menu.addItem(item)
            }
        }
        // Leave room for the RTL app list on the leading menu's left.
        let submenuWidth = menu.items.compactMap { $0.submenu?.size.width }.max() ?? 0
        let available = view.bounds.width - 254 - menu.size.width
        let x:CGFloat = mode == -1 ? max(12,available) : max(12,min(available,submenuWidth+16))
        let baseline:CGFloat = 73
        let top=min(view.bounds.height-10, baseline+menu.size.height)
        let point=NSPoint(x:x,y:view.isFlipped ? view.bounds.height-top : top)
        withExtendedLifetime(target) { _ = menu.popUp(positioning:nil,at:point,in:view) }
    }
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
private func focused(_ pid:Int32) -> AXUIElement? {
    guard pid>0,AXIsProcessTrusted(),focus()==pid else{return nil}
    let app=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app,0.12)
    guard let value=attribute(app,kAXFocusedUIElementAttribute),CFGetTypeID(value)==AXUIElementGetTypeID() else{return nil}
    let element=value as! AXUIElement
    AXUIElementSetMessagingTimeout(element,0.12)
    let role=attribute(element,kAXRoleAttribute) as? String ?? ""
    let subrole=attribute(element,kAXSubroleAttribute) as? String ?? ""
    guard !subrole.lowercased().contains("secure"), !role.lowercased().contains("secure"),
          (attribute(element,"AXProtectedContent") as? Bool) != true,
          (attribute(element,kAXEnabledAttribute) as? Bool) != false else{return nil}
    guard [kAXTextFieldRole,kAXTextAreaRole,kAXComboBoxRole].contains(role)
        || (attribute(element,"AXEditable") as? Bool)==true
        || attribute(element,kAXSelectedTextRangeAttribute) != nil else{return nil}
    return element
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
@_cdecl("bn_insert") public func insert(_ pid:Int32,_ raw:UnsafePointer<CChar>) -> Bool {
    defer { original=nil; localField=nil }
    guard pid>0,focus()==pid else{return false}
    let text=String(cString:raw)
    if pid==getpid(){
        return insertLocal(text,NSApp.keyWindow?.firstResponder)
    }
    guard let original,let current=focused(pid),CFEqual(original,current),unchangedSelection(current),focus()==pid else{return false}
    // An editable control can support keyboard input but reject AXSelectedText.
    var writable: DarwinBoolean=false
    if AXUIElementIsAttributeSettable(current,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue {
        let result=AXUIElementSetAttributeValue(current,kAXSelectedTextAttribute as CFString,text as CFString)
        if result == .success{return true}
        // A timeout may already have applied the write. Never replay it.
        if result == .cannotComplete{return false}
    }
    guard let fresh=focused(pid),CFEqual(original,fresh),unchangedSelection(fresh) else{return false}
    let units=Array(text.utf16)
    var start=0
    while start<units.count {
        var end=min(start+20,units.count)
        if end<units.count && UTF16.isLeadSurrogate(units[end-1]) {end -= 1}
        var piece=Array(units[start..<end])
        guard focus()==pid,
            let down=CGEvent(keyboardEventSource:nil,virtualKey:0x31,keyDown:true),
            let up=CGEvent(keyboardEventSource:nil,virtualKey:0x31,keyDown:false) else{return false}
        for event in [down,up] {
            event.flags=[]
            event.keyboardSetUnicodeString(stringLength:piece.count,unicodeString:&piece)
            event.postToPid(pid)
        }
        start=end
    }
    return true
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
            throw NSError(domain:"Capture",code:3,userInfo:[NSLocalizedDescriptionKey:"اجازهٔ دسترسی به میکروفون را بررسی کنید."])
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
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw NSError(domain:"Capture",code:1,userInfo:[NSLocalizedDescriptionKey:"در تنظیمات سیستم به باب‌نویس راست اجازهٔ ضبط صدا بدهید و سپس برنامه را دوباره باز کنید."])
        }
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
                throw NSError(domain:"Capture",code:2,userInfo:[NSLocalizedDescriptionKey:"برنامهٔ انتخابی را باز کنید یا منبع دیگری را برگزینید."])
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
        queue.async { self.failure = error.localizedDescription }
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
            failure = "خواندن صدای سیستم ممکن نشد."
            return
        }
        var converter=mic ? micConverter : self.converter
        if converter?.inputFormat != format {
            converter=AVAudioConverter(from:format,to:mono)
            if mic {micConverter=converter} else {self.converter=converter}
        }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat:mono,frameCapacity:AVAudioFrameCount(Double(sample.numSamples)*16000/format.sampleRate)+32) else {
            failure = "قالب صدای سیستم پشتیبانی نمی‌شود."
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
            if combined && !began.allSatisfy({$0}) && failure == nil {failure="یکی از دو منبع صدا نداشت. صدای موجود در بخش بازیابی است."}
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
                    throw NSError(domain:"Capture",code:3,userInfo:[NSLocalizedDescriptionKey:"اجازهٔ دسترسی به میکروفون را بررسی کنید."])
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
            recorder.queue.sync { recorder.failure=error.localizedDescription }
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
    var dateHint: String?
    var hintColor = NSColor.placeholderTextColor
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let font else { return }
        let hint = dateHint ?? "اینجا بنویسید، فایل صوتی را رها کنید یا ضبط را شروع کنید."
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.baseWritingDirection = .rightToLeft
        let box = bounds.insetBy(dx: textContainerInset.width + 7, dy: textContainerInset.height)
        (hint as NSString).draw(in:box, withAttributes:[.font:font, .foregroundColor:hintColor, .paragraphStyle:paragraph])
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        if let dateHint {
            let value = string.trimmingCharacters(in:.whitespacesAndNewlines)
            let committed = value.isEmpty ? dateHint : value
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
    override func didChangeText() {
        super.didChangeText()
        mark(nil,follow:false)
        if hasMarkedText() { return }
        needsDisplay = true
        if let dateHint {
            let value = string.trimmingCharacters(in:.whitespacesAndNewlines)
            (value.isEmpty ? dateHint : value).withCString { callback?(generation, $0, -2) }
        } else {
            string.withCString { callback?(generation, $0, -1) }
        }
    }
    override func mouseDown(with event:NSEvent) {
        guard dateHint==nil,event.clickCount==1,
              !event.modifierFlags.contains(.shift),playing || event.modifierFlags.contains(.command)
        else {super.mouseDown(with:event);return}
        let at=characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
        // AppKit runs its native selection tracking loop here. A drag must never seek.
        super.mouseDown(with:event)
        if selectedRange().length==0 {callback?(generation,nil,at)}
    }
    private let marker=CALayer()
    private var lastWidth:CGFloat=0
    func mark(_ range:NSRange?,follow:Bool) {
        if highlighted==range && lastWidth==bounds.width {return}
        let old=highlighted
        highlighted=range
        lastWidth=bounds.width
        guard let range,let layout=layoutManager,let container=textContainer else{
            marker.removeAllAnimations()
            marker.removeFromSuperlayer()
            return
        }
        if follow {scrollRangeToVisible(range)}
        let glyphs=layout.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
        let origin=textContainerOrigin
        let box=layout.boundingRect(forGlyphRange:glyphs,in:container)
            .offsetBy(dx:origin.x,dy:origin.y).insetBy(dx:-2,dy:0).integral
        guard box.width>0,box.height>0 else{return}
        if layer==nil{wantsLayer=true}
        let prior=marker.presentation()?.frame ?? marker.frame
        let slide=old != nil && marker.superlayer != nil && abs(box.midY-prior.midY)<8 &&
                  abs(box.midX-prior.midX)<max(115,box.width+prior.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if marker.superlayer==nil {layer?.addSublayer(marker)}
        marker.frame=box
        marker.cornerRadius=min(6,box.height/4)
        marker.backgroundColor=playbackColor.withAlphaComponent(0.26).cgColor
        marker.removeAllAnimations()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for key in slide ? ["position","bounds"] : ["opacity"] {
                let anim=CABasicAnimation(keyPath:key)
                if key=="position" {anim.fromValue=NSValue(point:CGPoint(x:prior.midX,y:prior.midY))}
                else if key=="bounds" {anim.fromValue=NSValue(rect:CGRect(origin:.zero,size:prior.size))}
                else {anim.fromValue=0.1}
                anim.duration=0.115
                anim.timingFunction=CAMediaTimingFunction(name:.easeOut)
                marker.add(anim,forKey:key)
            }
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
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { window?.makeFirstResponder(editor) ?? false }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        editor.performKeyEquivalent(with:event)
    }
}
@_cdecl("bn_today") public func today() -> UnsafeMutablePointer<CChar>? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier:"fa_IR")
    formatter.calendar = Calendar(identifier:.persian)
    formatter.dateFormat = "d MMMM yyyy"
    return strdup(formatter.string(from:Date()))
}
@_cdecl("bn_sheet_name") public func sheetName(_ pointer:UnsafeMutableRawPointer, _ text:UnsafePointer<CChar>) {
    let field = Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue().editor
    field.string = String(cString:text)
    field.needsDisplay = true
}
@_cdecl("bn_editor") public func editor(_ generation:Int64, _ text:UnsafePointer<CChar>, _ rtl:Bool, _ date:UnsafePointer<CChar>?, _ change:TextChange) -> UnsafeMutableRawPointer {
    let scroll = DocumentScroll(frame:NSRect(x:0,y:0,width:400,height:120))
    scroll.hasVerticalScroller = date == nil
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.backgroundColor = .white
    let field = scroll.editor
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
    field.setAccessibilityLabel(date == nil ? "متن برگه" : "عنوان برگه")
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
        .font: date == nil ? (NSFont(name:"Vazirmatn-Regular",size:18) ?? .systemFont(ofSize:18)) : (NSFont(name:"Vazirmatn-Bold",size:24) ?? .boldSystemFont(ofSize:24)),
        .foregroundColor:NSColor(srgbRed:0.11,green:0.14,blue:0.21,alpha:1),
        .paragraphStyle:para
    ]
    field.defaultParagraphStyle = para
    field.textStorage?.setAttributedString(NSAttributedString(string:String(cString:text),attributes:attrs))
    field.typingAttributes = attrs
    scroll.documentView = field
    field.registerForDraggedTypes(field.registeredDraggedTypes + [.fileURL])
    field.generation = generation
    field.callback = change
    return Unmanaged.passRetained(scroll).toOpaque()
}
@_cdecl("bn_editor_release") public func editorRelease(_ pointer:UnsafeMutableRawPointer) {
    Unmanaged<DocumentScroll>.fromOpaque(pointer).release()
}
@_cdecl("bn_highlight") public func highlight(_ pointer:UnsafeMutableRawPointer, _ start:Int, _ end:Int, _ playing:Bool) {
    let field=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue().editor
    field.playing = playing
    let count=field.textStorage?.length ?? 0
    let range = end>start && end<=count ? NSRange(location:start,length:end-start) : nil
    field.mark(range,follow:playing)
}

private func inkColor(_ rgb:UInt32) -> NSColor {
    NSColor(srgbRed:CGFloat(rgb>>16)/255, green:CGFloat(rgb>>8 & 255)/255, blue:CGFloat(rgb & 255)/255, alpha:1)
}
@_cdecl("bn_editor_palette") public func editorPalette(_ pointer:UnsafeMutableRawPointer,_ paper:UInt32,_ ink:UInt32,_ accent:UInt32,_ muted:UInt32) {
    let scroll=Unmanaged<DocumentScroll>.fromOpaque(pointer).takeUnretainedValue()
    let field=scroll.editor
    let dark=paper != 0xffffff
    scroll.appearance=NSAppearance(named:dark ? .darkAqua : .aqua)
    field.appearance=scroll.appearance
    scroll.backgroundColor=inkColor(paper)
    field.backgroundColor=inkColor(paper)
    field.textColor=inkColor(ink)
    field.hintColor=inkColor(muted)
    field.insertionPointColor=inkColor(accent)
    field.typingAttributes[.foregroundColor]=inkColor(ink)
    field.selectedTextAttributes=[.backgroundColor:inkColor(dark ? 0x384975 : 0xdfe7ff),.foregroundColor:inkColor(ink)]
    field.playbackColor=inkColor(accent)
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

private final class SheetSearch: NSSearchField {
    var changed: TextChange?
    @objc func updateQuery(_ sender: Any?) {
        stringValue.withCString {changed?(0,$0,-5)}
    }
}
@_cdecl("bn_search") public func search(_ change:TextChange)->UnsafeMutableRawPointer {
    let field=SheetSearch(frame:NSRect(x:0,y:0,width:190,height:28))
    field.placeholderString="جست‌وجو در برگه‌ها"
    field.alignment = .right
    field.sendsSearchStringImmediately=true
    field.sendsWholeSearchString=false
    field.target=field
    field.changed=change
    field.action = #selector(SheetSearch.updateQuery(_:))
    return Unmanaged.passRetained(field).toOpaque()
}
@_cdecl("bn_search_release") public func releaseSearch(_ p:UnsafeMutableRawPointer){
    Unmanaged<SheetSearch>.fromOpaque(p).release()
}

#if TEST_DESTINATION
// In-memory AppKit controls only. Never read or modify another application's focus.
func testDestination() {
    _ = NSApplication.shared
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
    print("Local destination checks passed")
}
#endif
