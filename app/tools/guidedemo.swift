// The permission guide alone, in an app of its own: no key tap, so the KeyFlip in use and its permission are left alone.
//   bash app/tools/guidedemo.sh [allow|again|partial|move] shows the card and waits for the permission of this demo app
//   bash app/tools/guidedemo.sh pictures <folder>         draws every card, light and dark, without showing anything
// Afterwards: tccutil reset Accessibility local.keyflip.guidedemo
import AppKit

@main enum GuideDemo {
    static let guide = PermissionGuide()
    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments.dropFirst()
        if args.first == "pictures", let folder = args.last { return pictures(URL(fileURLWithPath: folder)) }
        DispatchQueue.main.async {
            guide.show(args.first.flatMap(PermissionStep.init) ?? .allow)
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
                if Permission.granted { t.invalidate(); guide.done(); DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.terminate(nil) } }
            }
        }
        app.run()
    }
    static func pictures(_ folder: URL) {
        var cards: [(String, () -> NSView)] = []
        for step in [PermissionStep.allow, .again, .partial] {
            for thai in [false, true] { cards.append(("\(step)-new-\(thai ? "th" : "en")", { PermissionCard(step: step, newPage: true, thai: thai) })) }
        }
        cards += [("allow-old", { PermissionCard(step: .allow, newPage: false) }), ("again-old", { PermissionCard(step: .again, newPage: false) }),
                  ("move", { PermissionCard(step: .move, newPage: true) }), ("done", { PermissionCard(finished: ()) })]
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            for (name, make) in cards {
                let card = make(), window = NSWindow(contentRect: NSRect(origin: .zero, size: card.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: look); window.contentView = card; card.layoutSubtreeIfNeeded()
                guard let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { continue }
                card.cacheDisplay(in: card.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(look == .aqua ? "light" : "dark").png"))
                if look == .aqua { print(name, card.bounds.size) }
            }
        }
    }
}
