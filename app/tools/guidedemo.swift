// The permission guide alone, in an app of its own: no key tap, so the KeyFlip in use and its permission are left alone.
//   bash app/tools/guidedemo.sh [allow|again|move]       shows the card and waits for the permission of this demo app
//   bash app/tools/guidedemo.sh pictures <folder>         draws every card, light and dark, without showing anything
// Afterwards: tccutil reset Accessibility local.keyflip.guidedemo
import AppKit
import ApplicationServices

@main enum GuideDemo {
    static let guide = PermissionGuide { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) }
    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments.dropFirst()
        if args.first == "pictures", let folder = args.last { return pictures(URL(fileURLWithPath: folder)) }
        let step = args.first.flatMap(PermissionStep.init) ?? .allow
        DispatchQueue.main.async {
            if step == .allow { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
            guide.show(step)
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
                if AXIsProcessTrusted() { t.invalidate(); print("allowed"); guide.done(); DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.terminate(nil) } }
            }
        }
        app.run()
    }
    static func pictures(_ folder: URL) {
        let cards: [(String, () -> NSView)] = [("allow", { PermissionCard(step: .allow) {} }), ("again", { PermissionCard(step: .again) {} }), ("move", { PermissionCard(step: .move) {} }), ("done", { PermissionCard(finished: ()) })]
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for (name, make) in cards {
                let card = make(), window = NSWindow(contentRect: NSRect(origin: .zero, size: card.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: look); window.contentView = card; card.layoutSubtreeIfNeeded()
                guard let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { continue }
                card.cacheDisplay(in: card.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(look == .aqua ? "light" : "dark").png"))
                print(name, card.bounds.size)
            }
        }
    }
}
