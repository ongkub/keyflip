import AppKit
import Carbon
import ApplicationServices

final class KeyTap {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let tracker: EngineBridge
    private let store: Store
    private var shiftDown: [Int64: Date] = [:]
    private var lastShift: Date?
    private var expectedSource: String?
    private lazy var selection = Selection(store: store, convert: { [weak self] text in
        DispatchQueue.main.sync { self?.tracker.convertText(text) }
    }, select: { [weak self] lang in self?.select(lang) }, completed: { [weak self] in
        self?.store.increment("selection")
    })
    var enabled = true
    init(tracker: EngineBridge, store: Store) { self.tracker = tracker; self.store = store }
    func install() -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.otherMouseDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(mask), callback: { proxy, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }; let me = Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue(); return me.handle(proxy, type, event)
        }, userInfo: UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())) else { return false }
        tap = t; source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0); CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes); CGEvent.tapEnable(tap: t, enable: true); return true
    }
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == 0x4B46 { return Unmanaged.passUnretained(event) }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown { shiftDown.removeAll(); lastShift = nil; _ = tracker.handle(.reset); return Unmanaged.passUnretained(event) }
        if type == .flagsChanged {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            if kc == 56 || kc == 60 {
                let down = event.flags.contains(.maskShift); if down { shiftDown[kc] = Date() } else if let start = shiftDown.removeValue(forKey: kc), Date().timeIntervalSince(start) <= 0.4 { let now = Date(); let limit = (store.settings["undoShiftTapMs"] as? Double ?? 800) / 1000; if let last = lastShift, now.timeIntervalSince(last) <= limit { let ua = tracker.handle(.undo); dbg("shift-undo -> \(ua == .pass ? "pass" : "revert")"); if case .revert(let n, let text, let lang) = ua { inject(proxy, delete: n, text: text); select(lang) }; lastShift = nil } else { lastShift = now } }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        shiftDown.removeAll(); lastShift = nil
        let flags = event.flags
        let kc = event.getIntegerValueField(.keyboardEventKeycode)
        let selectionHotkey = kc == 49 && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 &&
            flags.contains(.maskControl) && flags.contains(.maskShift) &&
            !flags.contains(.maskCommand) && !flags.contains(.maskAlternate)
        if selectionHotkey,
           store.settings["selectionHotkey"] as? Bool ?? true,
           !IsSecureEventInputEnabled(),
           !store.excluded(NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
           selection.begin() {
            _ = tracker.handle(.reset)
            return nil
        }
        if !enabled || IsSecureEventInputEnabled() || store.excluded(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) || !supportedSource() { _ = tracker.handle(.reset); return Unmanaged.passUnretained(event) }
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) { _ = tracker.handle(.reset); return Unmanaged.passUnretained(event) }
        let key: Key
        switch kc { case 49: key = .space; case 48: key = .tab; case 36,76: key = .returnKey; case 51: key = .backspace; case 53,115,116,117,119,121,123,124,125,126: _ = tracker.handle(.reset); return Unmanaged.passUnretained(event); default:
            var length = 0; var chars = [UniChar](repeating: 0, count: 16); event.keyboardGetUnicodeString(maxStringLength: 16, actualStringLength: &length, unicodeString: &chars); if length == 0 { _ = tracker.handle(.reset); return Unmanaged.passUnretained(event) }; key = .char(onScreen(String(utf16CodeUnits: chars, count: length), kc, flags))
        }
        let action = tracker.handle(key)
        if key == .backspace || key == .space { dbg("key \(key == .space ? "space" : "backspace") -> \(action == .pass ? "pass" : "act")") }
        switch action { case .pass: return Unmanaged.passUnretained(event); case .replace(let n, let text, let lang), .revert(let n, let text, let lang): dbg("\(action == .replace(delete: n, insert: text, switchTo: lang) ? "replace" : "revert") del=\(n) ins=\(text.unicodeScalars.count) to=\(lang)"); inject(proxy, delete: n, text: text); select(lang); return nil }
    }
    /// Right after a layout switch an event can still carry the old layout's character while the app in front
    /// already types with the new one. Correct exactly that case; text that matches neither layout is left alone.
    private func onScreen(_ text: String, _ keyCode: Int64, _ flags: CGEventFlags) -> String {
        let id = currentID(), thai = "com.apple.keylayout.Thai"
        let others = id == thai ? ["com.apple.keylayout.ABC", "com.apple.keylayout.US"] : [thai]
        guard let now = translate(keyCode, flags, id), now != text, others.contains(where: { translate(keyCode, flags, $0) == text }) else { return text }
        return now
    }
    private var layouts: [String: Data] = [:]
    private func translate(_ keyCode: Int64, _ flags: CGEventFlags, _ id: String) -> String? {
        if layouts[id] == nil {
            let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true)?.takeRetainedValue() as NSArray?
            guard let source = list?.firstObject, let ptr = TISGetInputSourceProperty(source as! TISInputSource, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            layouts[id] = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        }
        var modifiers = 0
        if flags.contains(.maskShift) { modifiers |= shiftKey }
        if flags.contains(.maskAlphaShift) { modifiers |= alphaLock }
        var dead: UInt32 = 0, length = 0, chars = [UniChar](repeating: 0, count: 8)
        let status = layouts[id]!.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(keyCode), UInt16(kUCKeyActionDown), UInt32(modifiers >> 8) & 0xFF,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 8, &length, &chars)
        }
        return status == noErr && length > 0 ? String(utf16CodeUnits: chars, count: length) : nil
    }
    private let systemWide = AXUIElementCreateSystemWide()
    private func selectionLength() -> Int {   // selected text in the focused field; 30 ms cap so the tap never stalls
        AXUIElementSetMessagingTimeout(systemWide, 0.03)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return 0 }
        let element = f as! AXUIElement; AXUIElementSetMessagingTimeout(element, 0.03)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let v = value, CFGetTypeID(v) == AXValueGetTypeID() else { return 0 }
        var range = CFRange(); guard AXValueGetValue(v as! AXValue, .cfRange, &range) else { return 0 }
        return range.length
    }
    private func inject(_ proxy: CGEventTapProxy, delete: Int, text: String) {
        func post(_ code: CGKeyCode, _ down: Bool, _ value: String? = nil) { guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }; e.flags = []; e.setIntegerValueField(.eventSourceUserData, value: 0x4B46); if let value { let units = Array(value.utf16); e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }; e.tapPostEvent(proxy) }
        let extra = delete > 0 && selectionLength() > 0 ? 1 : 0   // first Backspace only removes the highlighted suggestion
        if extra > 0 { dbg("selection before delete -> +1 backspace") }
        for _ in 0..<max(0, delete + extra) { post(51,true); post(51,false) }
        var chunk = "", units = 0
        for c in text { if units + c.utf16.count > 16 { post(0,true,chunk); post(0,false); chunk = ""; units = 0 }; chunk += String(c); units += c.utf16.count }
        if !chunk.isEmpty { post(0,true,chunk); post(0,false) }
    }
    private func supportedSource() -> Bool { guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let id = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { return false }; let name = Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String; return name == "com.apple.keylayout.Thai" || name == "com.apple.keylayout.ABC" || name == "com.apple.keylayout.US" }
    func select(_ lang: Lang) {
        let list = TISCreateInputSourceList([kTISPropertyInputSourceIsEnabled as String: true] as CFDictionary, false).takeRetainedValue() as NSArray
        let candidates = lang == .th ? ["com.apple.keylayout.Thai"] : ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]
        for item in list { let src = item as! TISInputSource; guard let ptr = TISGetInputSourceProperty(src,kTISPropertyInputSourceID) else { continue }; let id = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String; if candidates.contains(id) { expectedSource = id; let r = TISSelectInputSource(src); dbg("select \(id) status=\(r) now=\(currentID())"); break } }
    }
    private func dbg(_ line: String) { if store.settings["debug"] as? Bool == true { store.debug(line) } }   // ids/lengths only, never text
    private func currentID() -> String { guard let s = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return "?" }; return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String }
    func sourceChangedByUser() {
        var current: String?
        if let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) {
            current = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
        }
        // macOS may post this notification more than once per switch: every notification that still shows the
        // source we selected is ours; only a different source means the user switched.
        if let expectedSource, current == expectedSource { dbg("srcchange ours \(current ?? "?")"); return }
        dbg("srcchange user \(current ?? "?") expected=\(expectedSource ?? "-")")
        expectedSource = nil; _ = tracker.handle(.reset)
    }
}
