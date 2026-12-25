#if SYSTEM_FILTER
import SwiftUI
import NetworkExtension
import SystemExtensions

@MainActor
final class Firewall: NSObject, ObservableObject, @preconcurrency OSSystemExtensionRequestDelegate {
    @Published private(set) var paths = Set<String>()
    @Published private(set) var isEnabled = false
    @Published private(set) var statusKnown = false
    @Published private(set) var configured = false
    @Published private(set) var busy = false
    @Published var notice: String?
    @Published var problem: String?

    private let manager = NEFilterManager.shared()
    private var identifier: String { Bundle.main.bundleIdentifier.map { $0 + ".filter" } ?? "" }
    private enum Operation { case inspect, activate, remove }
    private var pending: (request: OSSystemExtensionRequest, kind: Operation,
                          completion: CheckedContinuation<Bool, Error>)?
    private var refreshPending = false

    // Never adopt, overwrite or uninstall a packet filter or an unfamiliar
    // configuration. The empty state is only valid before the first install.
    private func preferences() async throws -> FilterRules? {
        guard !identifier.isEmpty else { throw VailError("无法确认 Vail 的应用标识。") }
        try await manager.loadFromPreferences()
        guard let provider = manager.providerConfiguration else {
            guard !manager.isEnabled else { throw VailError("过滤配置不完整，未进行更改。") }
            return nil
        }
        guard manager.grade == .firewall,
              provider.username == nil, provider.organization == nil, provider.serverAddress == nil,
              provider.passwordReference == nil, provider.identityReference == nil,
              let rules = FilterRules.ownedConfiguration(provider.vendorConfiguration,
                  expected: identifier, dataProvider: provider.filterDataProviderBundleIdentifier,
                  packetProvider: provider.filterPacketProviderBundleIdentifier,
                  sockets: provider.filterSockets, packets: provider.filterPackets) else {
            throw VailError("无法确认该配置仅属于 Vail，已保留原设置。")
        }
        return rules
    }

    private func load() async throws {
        let rules = try await preferences()
        let enabled = manager.isEnabled
        let ready = enabled ? try await submit(.inspect) : false
        let loaded = rules?.paths ?? []
        if loaded != paths { paths = loaded }
        configured = enabled
        isEnabled = enabled && ready
        statusKnown = true
        notice = enabled && !ready ? "过滤配置已保存，但系统扩展尚未启用。请检查系统设置中的网络扩展。" : nil
    }

    private func run(refreshing: Bool = false, _ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else {
            if refreshing { refreshPending = true }
            return
        }
        busy = true
        Task {
            defer {
                busy = false
                if refreshPending {
                    refreshPending = false
                    refresh()
                }
            }
            do { try await work() }
            catch {
                let message = error.localizedDescription
                // A failed save mutates the manager in memory. Only report the
                // state read back from macOS, never the attempted write.
                let recovered: Bool = refreshing ? false : (try? await load()) != nil
                if !recovered {
                    statusKnown = false
                    isEnabled = false
                    configured = false
                    notice = "当前过滤状态无法确认，请重新载入。"
                }
                problem = message
            }
        }
    }

    func refresh() {
        run(refreshing: true) { try await self.load() }
    }

    private func save(_ rules: Set<String>, enabled: Bool) async throws {
        let validated = FilterRules(Array(rules))
        guard validated.paths == rules else { throw VailError("规则包含无效路径，未覆盖系统配置。") }
        let configuration = NEFilterProviderConfiguration()
        configuration.filterSockets = true
        configuration.filterDataProviderBundleIdentifier = identifier
        configuration.vendorConfiguration = validated.configuration
        manager.localizedDescription = "Vail"
        manager.grade = .firewall
        manager.providerConfiguration = configuration
        manager.isEnabled = enabled
        try await manager.saveToPreferences()
        try await load()
        guard configured == enabled, paths == rules else {
            throw VailError("系统未保存全部更改，请重新检查过滤配置。")
        }
    }

    func change(_ app: TargetApp, blocked: Bool) {
        run {
            try await self.load()
            guard self.isEnabled else { throw VailError("请先启用系统过滤。") }
            let updated = FilterRules(Array(self.paths)).setting(app.id, blocked: blocked)
            guard updated.contains(app.id) == blocked else { throw VailError("应用路径无效，未更改规则。") }
            guard updated != self.paths else { return }
            try await self.save(updated, enabled: true)
        }
    }

    func clear(expected: Set<String>) {
        run {
            guard let current = try await self.preferences() else { try await self.load(); return }
            guard current.paths == expected else { throw VailError("规则已改变，请重新确认后再清空。") }
            try await self.save([], enabled: self.manager.isEnabled)
        }
    }

    func disable() {
        run {
            guard let current = try await self.preferences() else { try await self.load(); return }
            try await self.save(current.paths, enabled: false)
        }
    }

    func activate() {
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") else {
            problem = "请将系统过滤版放在「应用程序」文件夹内，再启用过滤。"
            return
        }
        run {
            let previous = try await self.preferences()
            _ = try await self.submit(.activate)
            let rules = try await self.preferences()
            guard previous == rules else { throw VailError("启用期间规则已改变，请重新确认。") }
            try await self.save(rules?.paths ?? [], enabled: true)
        }
    }

    func uninstall(expected: Set<String>) {
        run {
            let current = try await self.preferences()
            guard (current?.paths ?? []) == expected else { throw VailError("规则已改变，请重新确认卸载。") }
            // Deactivation can be denied or cancelled. Do not erase rules in
            // advance. Re-read after the system dialog to guard concurrent edits.
            _ = try await self.submit(.remove)
            if let latest = try await self.preferences() {
                guard latest == current else { throw VailError("卸载期间配置已改变，已保留新规则。") }
                try await self.manager.removeFromPreferences()
            }
            try await self.load()
            guard !self.configured, self.paths.isEmpty else { throw VailError("系统仍保留 Vail 的过滤配置。") }
        }
    }

    private func submit(_ kind: Operation) async throws -> Bool {
        guard pending == nil else { throw VailError("已有系统扩展操作正在进行。") }
        let request: OSSystemExtensionRequest
        switch kind {
        case .inspect: request = .propertiesRequest(forExtensionWithIdentifier: identifier, queue: .main)
        case .activate: request = .activationRequest(forExtensionWithIdentifier: identifier, queue: .main)
        case .remove: request = .deactivationRequest(forExtensionWithIdentifier: identifier, queue: .main)
        }
        return try await withCheckedThrowingContinuation { completion in
            pending = (request, kind, completion)
            request.delegate = self
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    private func finish(_ request: OSSystemExtensionRequest, _ result: Result<Bool, Error>) {
        guard let operation = pending, operation.request === request else { return }
        pending = nil
        notice = nil
        operation.completion.resume(with: result)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        guard pending?.request === request, pending?.kind == .activate else { return }
        notice = "请在系统设置的「通用」→「登录项与扩展」→「网络扩展」中允许 Vail。"
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension current: OSSystemExtensionProperties,
                 withExtension proposed: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        guard pending?.request === request, pending?.kind == .activate,
              current.bundleIdentifier == identifier, proposed.bundleIdentifier == identifier else { return .cancel }
        return proposed.bundleVersion.compare(current.bundleVersion, options: .numeric) == .orderedAscending ? .cancel : .replace
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        guard pending?.kind == .inspect else { return }
        let active = properties.contains {
            $0.bundleIdentifier == identifier && $0.isEnabled && !$0.isAwaitingUserApproval && !$0.isUninstalling
        }
        finish(request, .success(active))
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        // A previously removed extension can leave a disabled configuration.
        // It is safe to show as inactive, but never infer a successful removal.
        if pending?.kind == .inspect,
           (error as NSError).domain == OSSystemExtensionErrorDomain,
           (error as NSError).code == OSSystemExtensionError.Code.extensionNotFound.rawValue {
            finish(request, .success(false))
            return
        }
        finish(request, .failure(error))
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        guard result == .completed else {
            finish(request, .failure(VailError("此次更改需重启 Mac 才能完成。重启后请重新检查过滤配置。")))
            return
        }
        finish(request, .success(pending?.kind != .inspect))
    }
}

struct FirewallControls: View {
    @ObservedObject var firewall: Firewall
    @State private var confirmRemove = false
    @State private var confirmClear = false
    @State private var confirmedPaths = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(firewall.statusKnown ? (firewall.isEnabled ? "系统过滤已启用" : "系统过滤未启用") : "过滤状态待确认",
                      systemImage: firewall.isEnabled ? "checkmark.shield" : "shield")
                Spacer()
                if firewall.busy { ProgressView().controlSize(.small) }
                Button(firewall.isEnabled ? "停用" : "启用过滤") {
                    if firewall.isEnabled { firewall.disable() } else { firewall.activate() }
                }.disabled(!firewall.statusKnown)
                Menu {
                    Button("重新载入", action: firewall.refresh)
                    if firewall.configured && !firewall.isEnabled { Button("停用过滤配置", action: firewall.disable) }
                    Button("清空规则…") {
                        confirmedPaths = firewall.paths
                        confirmClear = true
                    }.disabled(!firewall.statusKnown || firewall.paths.isEmpty)
                    Button("卸载系统扩展…", role: .destructive) {
                        confirmedPaths = firewall.paths
                        confirmRemove = true
                    }.disabled(!firewall.statusKnown)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let note = firewall.notice { Text(note).font(.callout).foregroundStyle(Color.accentColor) }
        }
        .disabled(firewall.busy)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in firewall.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NEFilterConfigurationDidChange).receive(on: RunLoop.main)) { _ in firewall.refresh() }
        .alert("系统过滤", isPresented: Binding(get: { firewall.problem != nil }, set: { if !$0 { firewall.problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(firewall.problem ?? "") }
        .alert("移除 Vail 过滤规则和系统扩展？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { firewall.uninstall(expected: confirmedPaths) }
        }
        .alert("解除全部应用的联网限制？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { firewall.clear(expected: confirmedPaths) }
        }
    }
}
#endif
