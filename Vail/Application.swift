import AppKit
import Carbon

struct TargetApp: Identifiable, Hashable, Sendable {
    let url: URL
    let executable: URL
    let name: String
    let bundleID: String
    let isInputMethod: Bool
    let id: String
    private let searchIndex: String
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
        self.id = url.path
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
        terms += [name, url.deletingPathExtension().lastPathComponent, bundleID, id]
        searchIndex = Self.normalized(terms.joined(separator: "\u{1f}"))
    }

    static func normalized(_ term: String) -> String {
        term.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .precomposedStringWithCanonicalMapping
    }

    func matches(_ term: String) -> Bool {
        matches(normalized: Self.normalized(term))
    }

    func matches(normalized query: String) -> Bool {
        query.isEmpty || searchIndex.range(of: query, options: .literal) != nil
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
                if Task.isCancelled { return [:] }
                if url.pathExtension.lowercased() == "app" {
                    add(url)
                    walker.skipDescendants()
                } else if walker.level >= 3 {
                    walker.skipDescendants()
                }
            }
        }
        for path in extras where results[path] == nil {
            if Task.isCancelled { return [:] }
            add(URL(fileURLWithPath: path))
        }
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
