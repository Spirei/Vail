import Foundation

/// Bundle roots instead of process names: the same executable name in a
/// different installation must not inherit a block.
struct FilterRules: Equatable {
    static let key = "blockedApplicationPaths"
    let paths: Set<String>

    init(_ candidates: [String]) {
        paths = Set(candidates.filter(Self.validBundle))
    }

    private static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && !path.contains("//")
            && !path.contains("/../") && !path.contains("/./")
            && !path.hasSuffix("/..") && !path.hasSuffix("/.") && !path.hasSuffix("/")
    }

    private static func validBundle(_ path: String) -> Bool {
        validPath(path) && path.suffix(4).lowercased() == ".app" && path.dropLast(4).last != "/"
    }

    // A malformed or newer schema must not be silently replaced on the next save.
    init?(stored configuration: [String: Any]?) {
        guard configuration?.count == 1, let candidates = configuration?[Self.key] as? [String],
              candidates.allSatisfy(Self.validBundle) else { return nil }
        paths = Set(candidates)
    }

    static func ownedConfiguration(_ configuration: [String: Any]?, expected: String,
                                   dataProvider: String?, packetProvider: String?,
                                   sockets: Bool, packets: Bool) -> FilterRules? {
        guard !expected.isEmpty, dataProvider == expected, packetProvider == nil,
              sockets, !packets else { return nil }
        return FilterRules(stored: configuration)
    }

    var configuration: [String: Any] { [Self.key: paths.sorted()] }

    /// Apply the requested state to the latest preferences, even if another
    /// window changed the same rule after the button was drawn.
    func setting(_ path: String, blocked: Bool) -> Set<String> {
        var result = paths
        guard Self.validBundle(path) else { return result }
        if blocked { result.insert(path) } else { result.remove(path) }
        return result
    }

    func matches(_ executable: String) -> Bool {
        // Include nested PlugIns, XPCServices, LoginItems and helper .app bundles.
        return paths.contains { executable.hasPrefix($0 + "/") } && Self.validPath(executable)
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
        return String(validatingUTF8: bytes)
    }
}
