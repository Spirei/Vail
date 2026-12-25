import NetworkExtension

final class VailFilter: NEFilterDataProvider {
    private let lock = NSLock()
    private var savedPaths: [String]?
    private var cached = FilterRules([])

    // Keep the parsed set while the manager's configuration is unchanged.
    // The lock only protects the snapshot, never the process lookup.
    private func currentRules() -> FilterRules {
        let configuration = filterConfiguration.vendorConfiguration
        let paths = configuration?.count == 1 ? configuration?[FilterRules.key] as? [String] : nil
        return lock.withLock {
            if savedPaths != paths {
                savedPaths = paths
                cached = FilterRules(stored: configuration) ?? FilterRules([])
            }
            return cached
        }
    }

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        // Request flow metadata only. Neither packet nor payload inspection is needed.
        apply(NEFilterSettings(rules: [], defaultAction: .filterData), completionHandler: completionHandler)
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let rules = currentRules()
        return rules.shouldBlock(source: flow.sourceAppAuditToken, process: flow.sourceProcessAuditToken)
            ? .drop() : .allow()
    }
}
