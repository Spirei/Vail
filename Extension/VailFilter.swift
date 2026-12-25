import NetworkExtension

final class VailFilter: NEFilterDataProvider {
    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        // Request flow metadata only. Neither packet nor payload inspection is needed.
        apply(NEFilterSettings(rules: [], defaultAction: .filterData), completionHandler: completionHandler)
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let rules = FilterRules(configuration: filterConfiguration.vendorConfiguration)
        return rules.shouldBlock(source: flow.sourceAppAuditToken, process: flow.sourceProcessAuditToken)
            ? .drop() : .allow()
    }
}
