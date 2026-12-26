import SwiftUI

@main
struct Documentation {
    @MainActor static func main() throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let domain = "local.spire.vail.documentation." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let apps = ["Music", "Utilities/Terminal", "Automator", "Books", "Maps", "Notes", "Preview"]
            .compactMap { TargetApp(URL(fileURLWithPath: "/System/Applications/" + $0 + ".app")) }
        guard apps.count >= 5 else { throw VailError("Insufficient built-in applications for preview.") }
        let store = AppStore(preview: apps, limitedApp: apps[0], preferences: prefs)
        let accent = "#E33B0A"
        prefs.set(AccentChoice.custom.rawValue, forKey: "accentChoice")
        prefs.set(accent, forKey: "accentHex")
        let home = MainView(store: store, icon: .constant(.offline))
            .defaultAppStorage(prefs).frame(width: 570, height: CGFloat(64 * apps.count + 176))
        try capture(home, scheme: .light, to: output.appendingPathComponent("apps.png"))
        try capture(home, scheme: .dark, to: output.appendingPathComponent("apps-dark.png"))
        let preview = HStack(spacing: 20) {
            forScheme(home, .light)
            forScheme(home, .dark)
        }
        try capture(preview, scheme: .light, to: output.appendingPathComponent("preview.png"), transparent: true)
        let palette = Palette(choice: .custom, hex: accent, scheme: .dark)
        let settings = Preferences(icon: .constant(.offline), choice: .constant(.custom), savedHex: .constant(accent))
            .environment(\.palette, palette).tint(palette.stroke)
        try capture(settings, scheme: .dark, to: output.appendingPathComponent("appearance.png"))
    }

    @MainActor static func forScheme<V: View>(_ view: V, _ scheme: ColorScheme) -> some View {
        view.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @MainActor static func capture<V: View>(_ view: V, scheme: ColorScheme, to url: URL, transparent: Bool = false) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme).background(transparent ? Color.clear : Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 570, height: 640),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = host
        for _ in 0..<3 {
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.16))
        }
        let bounds = host.bounds
        guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else { throw VailError("No image") }
        host.cacheDisplay(in: bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        print("Rendered", url.lastPathComponent, rep.pixelsWide, rep.pixelsHigh)
    }
}
