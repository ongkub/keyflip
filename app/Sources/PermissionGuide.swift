import AppKit
import ApplicationServices
import Security

/// The permission to read and change what is typed in every app. macOS 27.3 renamed its page from Accessibility to "System & App
/// Protection Override", took the switches away and lets people allow single apps only, which is not enough for KeyFlip.
enum Permission {
    /// The page without switches: apps are added with + and nothing can be dropped into the list.
    static var newPage: Bool { if #available(macOS 27.3, *) { return true } else { return false } }
    static var granted: Bool { check(ask: false) }
    /// Allowed for some apps only: the user pressed "Choose Apps".
    static var partial: Bool { newPage && AXIsProcessTrusted() && !granted }
    /// Until 27.2 macOS shows its question and puts KeyFlip in the list. Since 27.3 it shows nothing, but for a short while the
    /// + menu offers KeyFlip under "Recently Requested".
    static func ask() { _ = check(ask: true) }
    private static func check(ask: Bool) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: ask]
        if newPage, let (key, all) = allApps { options[key as String] = all }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    /// kAXTrustedCheckOptionTargetBundleIdentifier and kAXTrustedCheckTargetAllApplications, looked up by name: an older Xcode, such as
    /// the one of GitHub Actions, does not know them and could not build KeyFlip.
    static let allApps: (key: CFString, all: CFString)? = {
        func constant(_ name: String) -> CFString? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?.assumingMemoryBound(to: Unmanaged<CFString>.self).pointee.takeUnretainedValue()       // -2: RTLD_DEFAULT
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let all = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (key, all)
    }()
    static func openSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
}

/// What the user has to do before KeyFlip may read and fix what they type.
enum PermissionStep: String {
    case move     // macOS runs a copy opened from Downloads from a temporary folder: a permission given there is lost
    case allow    // give the permission
    case again    // macOS remembers one exact build. After an update the old entry is still there, looks fine and does nothing
    case partial  // 27.3: allowed for some apps, not for all

    /// trustedBuild: the build that last had the permission. usedBefore: it has worked on this Mac (0.3.2 and older did not note the build).
    static func decide(bundlePath: String, trustedBuild: String?, thisBuild: String?, usedBefore: Bool) -> PermissionStep {
        if bundlePath.contains("/AppTranslocation/") { return .move }
        if let trustedBuild { return trustedBuild == thisBuild ? .allow : .again }
        return usedBefore ? .again : .allow
    }

    /// The hash macOS ties the permission to (kSecCodeInfoUnique, the cdhash).
    static var thisBuild: String? {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

/// A small card that stays next to System Settings and says what to do there. It never takes the keyboard from Settings.
/// (A card beside Settings with the app's icon to drag: idea from cybopal/PauliBot, Apache-2.0. The code is our own.)
final class PermissionGuide {
    static let settingsID = "com.apple.systempreferences"
    private var panel: NSPanel?
    private var timer: Timer?
    private var settings: NSRect?      // where the Settings window was last seen
    private var step = PermissionStep.allow

    func show(_ step: PermissionStep) {
        let place = panel?.frame
        close()
        self.step = step
        if step == .allow || (step != .move && Permission.newPage) { Permission.ask() }
        let card = PermissionCard(step: step, newPage: Permission.newPage)
        let panel = GuidePanel(contentRect: NSRect(origin: .zero, size: card.fittingSize),
                               styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "เปิดสิทธิ์ให้ KeyFlip"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = card
        panel.onClose = { [weak self] in self?.close() }
        self.panel = panel
        if let place { panel.setFrameOrigin(NSPoint(x: place.minX, y: place.maxY - panel.frame.height)) } else if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 24, y: visible.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        guard step != .move else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.follow() }
    }

    /// The permission is there: say so for a moment, unless the user closed the card.
    func done() {
        guard let panel, let old = panel.contentView else { return }
        timer?.invalidate(); timer = nil
        let card = PermissionCard(finished: ())
        let top = panel.frame.maxY, size = NSSize(width: old.frame.width, height: card.fittingSize.height)
        panel.contentView = card
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.close() }
    }

    func close() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        settings = nil
    }

    /// Stay beside Settings. Out of the way while the user does something else, back as soon as Settings is.
    private func follow() {
        guard let panel, let front = NSWorkspace.shared.frontmostApplication else { return }
        if step != .partial, Permission.partial { return show(.partial) }
        if front.bundleIdentifier == Self.settingsID {
            guard let frame = Self.window(of: front.processIdentifier) else { return }
            if Permission.newPage, settings == nil { Permission.ask() }      // so that the + menu offers KeyFlip. Once: the user may be in the middle of adding it
            if frame != settings, let screen = NSScreen.screens.max(by: { Self.area($0.frame, frame) < Self.area($1.frame, frame) }) {
                settings = frame                                        // only when Settings moved: the user may put the card elsewhere
                panel.setFrameOrigin(Self.place(panel.frame.size, beside: frame, in: screen.visibleFrame))
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if settings != nil, front.processIdentifier != ProcessInfo.processInfo.processIdentifier, panel.isVisible {
            panel.orderOut(nil)
        }
    }

    /// Right of Settings, else left of it. Without room on either side it covers the sidebar: the switches are on the right.
    static func place(_ size: NSSize, beside window: NSRect, in visible: NSRect, gap: CGFloat = 12) -> NSPoint {
        let right = window.maxX + gap, left = window.minX - gap - size.width
        let x = right + size.width <= visible.maxX ? right : max(visible.minX, left)
        return NSPoint(x: x, y: max(visible.minY, min(window.maxY - size.height, visible.maxY - size.height)))
    }

    private static func area(_ a: NSRect, _ b: NSRect) -> CGFloat { let c = a.intersection(b); return c.width * c.height }

    /// The largest window of Settings. Where windows are can be read without any permission, what they show cannot.
    private static func window(of pid: pid_t) -> NSRect? {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.compactMap { w -> NSRect? in
            guard w[kCGWindowOwnerPID as String] as? pid_t == pid, w[kCGWindowLayer as String] as? Int == 0,
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return NSRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)       // from the top left to AppKit's bottom left
        }.max { $0.width * $0.height < $1.width * $1.height }
    }
}

private final class GuidePanel: NSPanel {
    var onClose: (() -> Void)?
    override func close() { super.close(); onClose?() }
}

// ---------------------------------------------------------------- what is on the card
final class PermissionCard: NSVisualEffectView {
    private static let width: CGFloat = 320
    static var appName: String { (FileManager.default.displayName(atPath: Bundle.main.bundlePath) as NSString).deletingPathExtension }

    /// thai: System Settings is in Thai. The words in quotes are the ones on its buttons (macOS 27.3).
    convenience init(step: PermissionStep, newPage: Bool, thai: Bool = Locale.preferredLanguages.first?.hasPrefix("th") ?? false) {
        let name = Self.appName, old = "คลิก \(name) ในรายการ แล้วกดปุ่ม − ด้านล่าง"
        var views: [NSView], steps: [String]
        switch step {
        case .move:
            views = [Self.heading("ย้าย KeyFlip ก่อนเปิดสิทธิ์"), Self.text("ตอนนี้ macOS เปิด KeyFlip จากโฟลเดอร์ชั่วคราว ถ้าให้สิทธิ์ตอนนี้ ครั้งหน้าสิทธิ์จะหาย")]
            steps = ["คลิก ก⇄A บนแถบเมนู แล้วเลือก “ออก”", "ลาก \(name) ไปไว้ในโฟลเดอร์ Applications (แอปพลิเคชัน)", "เปิด \(name) จากโฟลเดอร์นั้น"]
        case .allow:
            views = [Self.heading("เปิดสิทธิ์ให้ KeyFlip"), Self.text("KeyFlip ต้องใช้สิทธิ์นี้เพื่ออ่านและแก้คำที่พิมพ์ผิดภาษา ทุกอย่างทำในเครื่องคุณ ไม่ส่งออกไปไหน")]
            steps = []
        case .again:
            views = [Self.heading("เปิดสิทธิ์อีกครั้งหลังอัปเดต"), Self.text("macOS จำสิทธิ์ไว้ให้รุ่นเก่า ในรายการจึงดูเหมือนได้สิทธิ์แล้ว แต่ใช้กับรุ่นนี้ไม่ได้")]
            steps = [old]
        case .partial:
            views = [Self.heading("ได้สิทธิ์แค่บางแอป"), Self.text("KeyFlip ต้องใช้ได้กับทุกแอปที่คุณพิมพ์ ลบออกแล้วเพิ่มใหม่ด้วยปุ่มสีเทา")]
            steps = [old]
        }
        if step != .move, newPage {
            let t = thai ? ("คำขอล่าสุด", "เลือกแอป…", "แทนที่การปกป้องของระบบ", "เลือกแอป", "ตกลง", "อนุญาตการแทนที่การปกป้องของระบบและแอป")
                         : ("Recently Requested", "Choose App…", "Override System Protections", "Choose Apps", "OK", "Allow System & App Protection Override")
            steps += ["กดปุ่ม + ใต้รายการ แล้วเลือก \(name) ใต้ “\(t.0)” ถ้าไม่มี กด “\(t.1)” แล้วหาใน Applications",
                      "กดปุ่มสีเทา “\(t.2)” (ไม่ใช่ปุ่ม “\(t.3)”)",
                      "กด “\(t.4)” ทุกข้อ เลื่อนลงให้ครบ แล้วกด “\(t.5)”",
                      "ใส่รหัสผ่าน Mac"]
        } else if step == .allow {
            steps = ["เปิดการตั้งค่าระบบ", "เปิดสวิตช์ของ \(name)"]
        } else if step != .move {
            steps.append("ลากไอคอนนี้ไปวางในรายการ แล้วเปิดสวิตช์ ถ้ายังไม่เปิด")
        }
        views += steps.enumerated().map { Self.numbered($0.offset + 1, $0.element) }
        if step != .move, newPage {
            views.append(Self.text("macOS เตือนข้อความนี้เหมือนกันกับทุกแอป"))
        } else if step != .move {
            if step == .allow { views.append(Self.text("ไม่เห็นชื่อ? ลากไอคอนนี้ไปวางในรายการ")) }
            views.append(DragTile(name: name))
        }
        self.init(views: views)
        guard step != .move else { return }
        let button = NSButton(title: "เปิดการตั้งค่าระบบ", target: self, action: #selector(open))
        button.bezelStyle = .rounded; button.controlSize = .large
        stack.addArrangedSubview(button)
        button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let spinner = NSProgressIndicator(); spinner.style = .spinning; spinner.controlSize = .small; spinner.startAnimation(nil)
        let waiting = NSStackView(views: [spinner, Self.text("รออยู่ เปิดสิทธิ์แล้ว KeyFlip จะเริ่มทำงานเอง", wide: false)]); waiting.spacing = 6
        stack.addArrangedSubview(waiting)
    }

    convenience init(finished: Void) {
        let tick = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) ?? NSImage())
        tick.symbolConfiguration = .init(pointSize: 22, weight: .semibold); tick.contentTintColor = .systemGreen
        let head = NSStackView(views: [tick, Self.label("พร้อมใช้แล้ว", .systemFont(ofSize: 15, weight: .semibold))]); head.spacing = 8
        self.init(views: [head, Self.text("พิมพ์ได้ตามปกติ ถ้าลืมสลับภาษา KeyFlip จะแก้ให้หลังเว้นวรรค เปิดหรือปิดได้ที่ ก⇄A บนแถบเมนู")])
    }

    private let stack = NSStackView()
    private init(views: [NSView]) {
        super.init(frame: .zero)
        material = .popover; blendingMode = .behindWindow; state = .active
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        views.forEach { stack.addArrangedSubview($0) }
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 32), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])
        for tile in views where tile is DragTile { tile.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    @objc private func open() { Permission.ask(); Permission.openSettings() }

    private static func label(_ s: String, _ font: NSFont, _ color: NSColor = .labelColor, width: CGFloat? = nil) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s); l.font = font; l.textColor = color; l.isSelectable = false
        if let width { l.preferredMaxLayoutWidth = width; l.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true }
        return l
    }
    private static func heading(_ s: String) -> NSView { label(s, .systemFont(ofSize: 15, weight: .semibold), width: width - 36) }
    private static func text(_ s: String, wide: Bool = true) -> NSView { label(s, .systemFont(ofSize: 12), .secondaryLabelColor, width: width - (wide ? 36 : 62)) }
    private static func numbered(_ n: Int, _ s: String) -> NSView {
        let dot = NSImageView(image: NSImage(systemSymbolName: "\(n).circle.fill", accessibilityDescription: "\(n)") ?? NSImage())
        dot.symbolConfiguration = .init(pointSize: 16, weight: .regular); dot.contentTintColor = .controlAccentColor
        dot.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [dot, label(s, .systemFont(ofSize: 13), width: width - 66)]); row.alignment = .top; row.spacing = 8
        return row
    }
}

/// The app itself, ready to be dragged into the list of System Settings (until macOS 27.2). Works with the first click, without coming to the front.
private final class DragTile: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    private let name: String
    private var dragging = false { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }
    init(name: String) {
        self.name = name
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 60).isActive = true
        toolTip = "ลากไปวางในรายการ"
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("ไอคอน \(name) สำหรับลากไปวางในรายการ หรือกดปุ่ม + ในการตั้งค่าระบบแล้วเลือก \(name)")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: dragging ? .closedHand : .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard !dragging else { return }
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL.standardizedFileURL as NSURL)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        dragging = true
        beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { dragging = false }
    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        NSColor.controlBackgroundColor.withAlphaComponent(dragging ? 0.4 : 0.8).setFill(); box.fill()
        box.setLineDash([5, 4], count: 2, phase: 0); box.lineWidth = 1.5
        (dragging ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setStroke(); box.stroke()
        icon.draw(in: NSRect(x: 12, y: bounds.midY - 20, width: 40, height: 40))
        name.draw(at: NSPoint(x: 62, y: bounds.midY - 8), withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        if let hand = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])) {
            hand.draw(in: NSRect(x: bounds.maxX - 36, y: bounds.midY - 11, width: 22, height: 22))
        }
    }
}
