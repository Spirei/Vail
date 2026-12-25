import Foundation

/// Bundle roots instead of process names: the same executable name in a
/// different installation must not inherit a block.
struct FilterRules: Equatable {
    static let key = "blockedApplicationPaths"
    let paths: Set<String>

    init(_ candidates: [String]) {
        paths = Set(candidates.filter {
            $0.hasPrefix("/") && $0.lowercased().hasSuffix(".app")
            && !$0.contains("/../") && !$0.contains("/./") && !$0.contains("//") && !$0.contains("\0")
        })
    }

    init(configuration: [String: Any]?) {
        self.init(configuration?[Self.key] as? [String] ?? [])
    }

    var configuration: [String: Any] { [Self.key: paths.sorted()] }

    /// Apply the requested state to the latest preferences, even if another
    /// window changed the same rule after the button was drawn.
    func setting(_ path: String, blocked: Bool) -> Set<String> {
        var result = paths
        if blocked { result.insert(path) } else { result.remove(path) }
        return result
    }

    func matches(_ executable: String) -> Bool {
        guard !paths.isEmpty else { return false }
        // Include nested PlugIns, XPCServices, LoginItems and helper .app bundles.
        return paths.contains { executable.hasPrefix($0 + "/") }
    }

    func shouldBlock(source: Data?, process: Data?) -> Bool {
        guard !paths.isEmpty else { return false }
        if let source, let path = Self.path(source), matches(path) { return true }
        if let process, process != source, let path = Self.path(process), matches(path) { return true }
        return false
    }

    static func path(_ data: Data) -> String? {
        guard data.count == MemoryLayout<audit_token_t>.size else { return nil }
        var token = data.withUnsafeBytes { $0.loadUnaligned(as: audit_token_t.self) }
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath_audittoken(&token, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(cString: bytes)
    }
}
