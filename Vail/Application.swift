import AppKit
import Carbon

struct TargetApp: Identifiable, Hashable, Sendable {
    let url: URL
    let executable: URL
    let name: String
    let bundleID: String
    let isInputMethod: Bool
    let aliases: [String]
    var id: String { url.path }
    var fileName: String { url.deletingPathExtension().lastPathComponent }

    init?(_ input: URL) {
        guard input.isFileURL else { return nil }
        let url = input.standardizedFileURL.resolvingSymlinksInPath()
        guard url.pathExtension.lowercased() == "app", url != Bundle.main.bundleURL,
              let bundle = Bundle(url: url),
              let executable = bundle.executableURL?.resolvingSymlinksInPath(),
              executable.path.hasPrefix(url.path + "/"),
              FileManager.default.isExecutableFile(atPath: executable.path),
              bundle.bundleIdentifier != "local.spire.vail",
              bundle.bundleIdentifier != "local.spire.vail.firewall"
        else { return nil }
        self.url = url
        self.executable = executable
        self.bundleID = bundle.bundleIdentifier ?? ""
        isInputMethod = url.pathComponents.contains("Input Methods") ||
            bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") != nil
        let display = FileManager.default.displayName(atPath: url.path)
        let localized = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        name = localized ?? (display.lowercased().hasSuffix(".app") ? String(display.dropLast(4)) : display)
        var terms = [display, bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""]
        if isInputMethod { terms += ["输入法", "Input Method"] }
        if bundleID == "com.tencent.inputmethod.wetype" {
            terms += ["微信输入法", "微信键盘", "WeType", "weixinshurufa", "wxsrf"]
        }
        aliases = terms
    }

    func matches(_ term: String) -> Bool {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || ([name, fileName, bundleID, id] + aliases).contains { $0.localizedStandardContains(query) }
    }

    @MainActor
    var currentlySelected: Bool {
        guard isInputMethod, !bundleID.isEmpty,
              let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyBundleID) else { return false }
        return (Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String) == bundleID
    }

    static func discover(extras: Set<String>, roots: [URL]? = nil) -> [String: TargetApp] {
        let fm = FileManager.default
        var results = [String: TargetApp]()
        func add(_ url: URL) {
            if let target = TargetApp(url) { results[target.id] = target }
        }
        let locations = roots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/Library/Input Methods", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods", isDirectory: true)
        ]
        for location in locations {
            guard let walker = fm.enumerator(at: location, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                if url.pathExtension.lowercased() == "app" {
                    add(url)
                    walker.skipDescendants()
                } else if walker.level >= 3 {
                    walker.skipDescendants()
                }
            }
        }
        for path in extras { add(URL(fileURLWithPath: path)) }
        return results
    }

    @MainActor
    func instances() -> [NSRunningApplication] {
        if !bundleID.isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { !$0.isTerminated }
        }
        return NSWorkspace.shared.runningApplications.filter { instance in
            !instance.isTerminated && instance.bundleURL?.resolvingSymlinksInPath().path == id
        }
    }
}

struct VailError: LocalizedError {
    let detail: String
    var errorDescription: String? { detail }
    init(_ description: String) { detail = description }
}
