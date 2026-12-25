#if SYSTEM_FILTER
import SwiftUI
import NetworkExtension
import SystemExtensions

@MainActor
final class Firewall: NSObject, ObservableObject, @preconcurrency OSSystemExtensionRequestDelegate {
    @Published private(set) var paths = Set<String>()
    @Published private(set) var isEnabled = false
    @Published private(set) var busy = false
    @Published var notice: String?
    @Published var problem: String?

    private let manager = NEFilterManager.shared()
    private var identifier: String { Bundle.main.bundleIdentifier! + ".filter" }
    private var request: OSSystemExtensionRequest?
    private var removing = false

    private func load() async throws {
        try await manager.loadFromPreferences()
        if let other = manager.providerConfiguration?.filterDataProviderBundleIdentifier, other != identifier {
            throw VailError("这项配置属于其他过滤器，Vail 不会更改它。")
        }
        paths = FilterRules(configuration: manager.providerConfiguration?.vendorConfiguration).paths
        isEnabled = manager.isEnabled && manager.providerConfiguration?.filterSockets == true
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do { try await work() }
            catch {
                problem = error.localizedDescription
                try? await load()
            }
        }
    }

    func refresh() {
        run { try await self.load() }
    }

    private func save(_ rules: Set<String>, enabled: Bool) async throws {
        let configuration = NEFilterProviderConfiguration()
        configuration.filterSockets = true
        configuration.filterDataProviderBundleIdentifier = identifier
        configuration.vendorConfiguration = FilterRules(Array(rules)).configuration
        manager.localizedDescription = "Vail"
        manager.grade = .firewall
        manager.providerConfiguration = configuration
        manager.isEnabled = enabled
        try await manager.saveToPreferences()
        try await load()
        guard isEnabled == enabled, paths == rules else {
            throw VailError("系统未保存全部更改，请重新检查过滤配置。")
        }
    }

    func change(_ app: TargetApp) {
        let requestedBlock = !paths.contains(app.id)
        run {
            try await self.load()
            guard self.isEnabled else { throw VailError("请先启用系统过滤。") }
            let updated = FilterRules(Array(self.paths)).setting(app.id, blocked: requestedBlock)
            guard updated != self.paths else { return }
            try await self.save(updated, enabled: true)
        }
    }

    func clear() {
        run {
            try await self.load()
            try await self.save([], enabled: self.isEnabled)
        }
    }

    func disable() {
        run {
            try await self.load()
            try await self.save(self.paths, enabled: false)
        }
    }

    func activate() {
        guard !busy else { return }
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") else {
            problem = "请将系统过滤版放在「应用程序」文件夹内，再启用过滤。"
            return
        }
        submit(removal: false)
    }

    func uninstall() {
        guard !busy else { return }
        busy = true
        Task {
            do {
                try await load()
                if manager.providerConfiguration != nil { try await manager.removeFromPreferences() }
                paths = []
                isEnabled = false
                submit(removal: true)
            } catch {
                busy = false
                problem = error.localizedDescription
            }
        }
    }

    private func submit(removal: Bool) {
        busy = true
        notice = nil
        removing = removal
        let operation = removal
            ? OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: identifier, queue: .main)
            : OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: identifier, queue: .main)
        request = operation
        operation.delegate = self
        OSSystemExtensionManager.shared.submitRequest(operation)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        notice = "请在系统设置的「通用」→「登录项与扩展」→「网络扩展」中允许 Vail。"
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension current: OSSystemExtensionProperties,
                 withExtension proposed: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        proposed.bundleVersion.compare(current.bundleVersion, options: .numeric) == .orderedAscending ? .cancel : .replace
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        self.request = nil
        notice = nil
        busy = false
        problem = error.localizedDescription
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        self.request = nil
        busy = false
        notice = nil
        guard result == .completed else { notice = "请重启 Mac 后再检查扩展状态。"; return }
        if !removing {
            run {
                try await self.load()
                try await self.save(self.paths, enabled: true)
            }
        }
    }
}

struct FirewallControls: View {
    @ObservedObject var firewall: Firewall
    @State private var confirmRemove = false
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(firewall.isEnabled ? "系统过滤已启用" : "系统过滤未启用",
                      systemImage: firewall.isEnabled ? "checkmark.shield" : "shield")
                Spacer()
                if firewall.busy { ProgressView().controlSize(.small) }
                Button(firewall.isEnabled ? "停用" : "启用过滤") {
                    if firewall.isEnabled { firewall.disable() } else { firewall.activate() }
                }
                Menu {
                    Button("重新载入", action: firewall.refresh)
                    Button("清空规则…") { confirmClear = true }.disabled(firewall.paths.isEmpty)
                    Button("卸载系统扩展…", role: .destructive) { confirmRemove = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let note = firewall.notice { Text(note).font(.callout).foregroundStyle(Color.accentColor) }
        }
        .disabled(firewall.busy)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in firewall.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NEFilterConfigurationDidChange)) { _ in firewall.refresh() }
        .alert("系统过滤", isPresented: Binding(get: { firewall.problem != nil }, set: { if !$0 { firewall.problem = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(firewall.problem ?? "") }
        .alert("移除 Vail 过滤规则和系统扩展？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive, action: firewall.uninstall)
        }
        .alert("解除全部应用的联网限制？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive, action: firewall.clear)
        }
    }
}
#endif
