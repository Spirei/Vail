import AppKit
import Combine
import UniformTypeIdentifiers

enum Scope: String, CaseIterable, Identifiable {
    case all = "全部", running = "运行中", blocked = "已限制", starred = "收藏"
    var id: Self { self }
}

struct Restart: Identifiable {
    let id = UUID()
    let app: TargetApp
    let identity: ProcessIdentity?
    let restoring: Bool
    let switchPlan: InputSwitch?
    var action: String { restoring ? "允许联网" : "禁止联网" }
    var title: String { restoring ? "允许「\(app.name)」联网？" : "禁止「\(app.name)」联网？" }
    var message: String {
        var text = ""
        if let switchPlan {
            text = "将先临时切换到「\(switchPlan.alternate.name)」，完成后切回。\n\n"
        }
        if identity != nil {
            text += restoring ? "将正常重启「\(app.name)」，解除本次联网限制。" : "将正常重启「\(app.name)」，禁止本次运行的主进程直接联网。"
        } else {
            text += "将打开「\(app.name)」，禁止本次运行的主进程直接联网。"
        }
        if app.isInputMethod {
            text += "独立插件不受此操作影响。"
        } else if identity != nil {
            text += "请先保存工作，Vail 不会强制退出应用。"
        }
        return text
    }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var query = "" { didSet { filtered = nil } }
    @Published var scope = Scope.all { didSet { filtered = nil } }
    @Published var error: String?
    @Published var confirmation: Restart?
    @Published var showInfo = false
    @Published var focusSearch = false
    @Published private(set) var loading = true
    @Published private(set) var working: String?
    @Published private(set) var stage = "正在准备…"
    @Published private(set) var applications = [TargetApp]() { didSet { invalidateOrder() } }
    @Published private(set) var running = Set<String>() { didSet { invalidateOrder() } }
    @Published private(set) var partial = Set<String>()
    @Published private(set) var favorites: Set<String> { didSet { invalidateOrder() } }
    @Published private(set) var sessions = [Session]() { didSet { invalidateOrder() } }
    #if SYSTEM_FILTER
    let firewall = Firewall()
    #endif

    private let defaults: UserDefaults
    private var extras: Set<String>
    private var catalog = [String: TargetApp]()
    private var runningCatalog = [String: TargetApp]()
    private var ordered: [TargetApp]?
    private var filtered: [TargetApp]?
    private var observers = Set<AnyCancellable>()
    private var scan: Task<Void, Never>?
    private var pendingID: UUID?
    #if !SYSTEM_FILTER
    private var watches = [ProcessIdentity: DispatchSourceProcess]()
    #endif

    #if VAIL_DOCS
    // Documentation previews are never built into either shipping application.
    init(preview: [TargetApp], limitedApp: TargetApp, preferences: UserDefaults) {
        defaults = preferences
        extras = []
        favorites = [preview[1].id, limitedApp.id]
        applications = preview
        running = Set(preview.prefix(3).map(\.id))
        sessions = [Session(appPath: limitedApp.id, executable: limitedApp.executable.path,
                            process: ProcessIdentity(getpid())!)]
        loading = false
    }
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        extras = Set(defaults.stringArray(forKey: "extras") ?? [])
        #if !SYSTEM_FILTER
        if let data = defaults.data(forKey: "sessions"), let saved = try? JSONDecoder().decode([Session].self, from: data) {
            sessions = saved.filter(\.isActive)
            if saved != sessions { defaults.set(try? JSONEncoder().encode(sessions), forKey: "sessions") }
        }
        syncWatches()
        #endif
        let hub = NSWorkspace.shared.notificationCenter
        Publishers.Merge(hub.publisher(for: NSWorkspace.didLaunchApplicationNotification),
                         hub.publisher(for: NSWorkspace.didTerminateApplicationNotification))
        .filter { _ in NSApp?.occlusionState.contains(.visible) == true }
        .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
        .sink { [weak self] _ in self?.updateRunning() }.store(in: &observers)
        // Skip unrelated launches while covered. Catch up once when shown.
        // Session exit and exec events are always monitored independently.
        let center = NotificationCenter.default
        Publishers.Merge(center.publisher(for: NSApplication.didBecomeActiveNotification),
                         center.publisher(for: NSApplication.didChangeOcclusionStateNotification))
            .filter { _ in NSApp?.occlusionState.contains(.visible) == true }
            .debounce(for: .milliseconds(60), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, !self.loading else { return }
                self.updateRunning()
            }.store(in: &observers)
        #if SYSTEM_FILTER
        firewall.objectWillChange.sink { [weak self] _ in
            self?.invalidateOrder()
            self?.objectWillChange.send()
        }.store(in: &observers)
        // Preference loading is asynchronous and can finish after the initial
        // scan. Read the committed value after @Published's willSet notification.
        firewall.$paths.dropFirst().removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.firewall.paths.contains(where: { self.catalog[$0] == nil }) else { return }
                self.refresh()
            }.store(in: &observers)
        firewall.refresh()
        #endif
        refresh()
    }

    func refresh() {
        scan?.cancel()
        var paths = extras.union(favorites)
        #if SYSTEM_FILTER
        paths.formUnion(firewall.paths)
        #else
        paths.formUnion(sessions.map(\.appPath))
        #endif
        scan = Task.detached(priority: .userInitiated) { [weak self, paths] in
            let result = TargetApp.discover(extras: paths)
            await self?.applyCatalog(result)
        }
    }

    private func applyCatalog(_ result: [String: TargetApp]) {
        guard !Task.isCancelled else { return }
        scan = nil
        catalog = result
        runningCatalog.removeAll()
        if loading { loading = false }
        updateRunning(catalogChanged: true)
    }

    #if !SYSTEM_FILTER
    private func saveSessions() {
        defaults.set(try? JSONEncoder().encode(sessions), forKey: "sessions")
        syncWatches()
    }

    // Some background apps exit without sending an NSWorkspace notification.
    // Observe only our own sessions and consume no idle polling time.
    private func syncWatches() {
        let active = Set(sessions.map(\.process))
        for key in Set(watches.keys).subtracting(active) {
            watches.removeValue(forKey: key)?.cancel()
        }
        for key in active where watches[key] == nil {
            let source = DispatchSource.makeProcessSource(identifier: key.pid, eventMask: [.exit, .exec], queue: .main)
            source.setEventHandler { [weak self] in self?.updateRunning() }
            source.setRegistrationHandler { [weak self] in
                if let session = self?.sessions.first(where: { $0.process == key }), !session.isActive {
                    self?.updateRunning()
                }
            }
            watches[key] = source
            source.resume()
        }
    }
    #endif

    func updateRunning(catalogChanged: Bool = false) {
        #if SYSTEM_FILTER
        let active = [Session]()
        #else
        let active = sessions.filter(\.isActive)
        if sessions != active { sessions = active; saveSessions() }
        #endif
        var paths = Set(active.map(\.appPath))
        var mixed = Set<String>()
        var next = [String: TargetApp]()
        // An app discovered only through its running instance can restart
        // without registering with Launch Services. Keep its session visible.
        for path in paths where catalog[path] == nil {
            next[path] = runningCatalog[path] ?? TargetApp(URL(fileURLWithPath: path))
        }
        for instance in NSWorkspace.shared.runningApplications where !instance.isTerminated {
            guard let url = instance.bundleURL, url.pathExtension.lowercased() == "app" else { continue }
            let path = url.path
            let id: String
            if let installed = catalog[path] {
                id = installed.id
            } else {
                guard instance.activationPolicy != .prohibited,
                      !path.hasPrefix("/System/Library/"), !path.contains(".app/Contents/"),
                      let extra = runningCatalog[path] ?? TargetApp(url) else { continue }
                next[path] = extra
                id = extra.id
            }
            paths.insert(id)
            if active.contains(where: { $0.appPath == id && $0.process.pid != instance.processIdentifier }) {
                mixed.insert(id)
            }
        }
        if mixed != partial { partial = mixed }
        if paths != running { running = paths }
        guard catalogChanged || runningCatalog != next else { return }
        runningCatalog = next
        var current = catalog
        for app in next.values { current[app.id] = app }
        let sorted = current.values.sorted { lhs, rhs in
            let comparison = lhs.name.localizedStandardCompare(rhs.name)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
        if applications != sorted { applications = sorted }
    }

    var limited: Set<String> {
        #if SYSTEM_FILTER
        return firewall.isEnabled ? firewall.paths : []
        #else
        return Set(sessions.map(\.appPath))
        #endif
    }

    private func invalidateOrder() {
        ordered = nil
        filtered = nil
    }

    // Preserve the catalog's alphabetical order within each group. A query
    // or a UI redraw never changes the relative order of the applications.
    private func grouped(blocked: Set<String>) -> [TargetApp] {
        if let ordered { return ordered }
        var groups = [[TargetApp]](repeating: [], count: 4)
        for app in applications {
            let rank = blocked.contains(app.id) ? 0 : favorites.contains(app.id) ? 1 : running.contains(app.id) ? 2 : 3
            groups[rank].append(app)
        }
        let result = groups.flatMap { $0 }
        ordered = result
        return result
    }

    var visible: [TargetApp] {
        if let filtered { return filtered }
        let blocked = limited
        let apps = grouped(blocked: blocked)
        let term = TargetApp.normalized(query)
        if term.isEmpty && scope == .all {
            filtered = apps
            return apps
        }
        let result = apps.filter { app in
            switch scope {
            case .running where !running.contains(app.id): return false
            case .blocked where !blocked.contains(app.id): return false
            case .starred where !favorites.contains(app.id): return false
            default: return app.matches(normalized: term)
            }
        }
        filtered = result
        return result
    }

    func toggleFavorite(_ app: TargetApp) {
        if favorites.insert(app.id).inserted {
            // A running app outside the standard directories must remain
            // selectable after it exits and when Vail is reopened.
            catalog[app.id] = app
            if scan != nil { refresh() }
        } else {
            favorites.remove(app.id)
        }
        defaults.set(favorites.sorted(), forKey: "favorites")
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "添加"
        panel.message = "添加到收藏，之后可从列表单独控制网络。"
        panel.begin { [weak self] response in
            if response == .OK { self?.add(panel.urls) }
        }
    }

    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        let apps = urls.compactMap(TargetApp.init)
        guard !apps.isEmpty else {
            error = "请选择本机可运行的 .app 应用。不能把 Vail 自身作为目标。"
            return false
        }
        for app in apps {
            extras.insert(app.id)
            favorites.insert(app.id)
            catalog[app.id] = app
        }
        defaults.set(extras.sorted(), forKey: "extras")
        defaults.set(favorites.sorted(), forKey: "favorites")
        query = ""
        scope = .starred
        updateRunning(catalogChanged: true)
        if scan != nil { refresh() }
        return true
    }

    func act(on app: TargetApp, restoring: Bool) {
        guard working == nil else { return }
        #if SYSTEM_FILTER
        firewall.change(app, blocked: !restoring)
        #else
        cancelConfirmation()
        guard restoring == sessions.contains(where: { $0.appPath == app.id && $0.isActive }) else {
            updateRunning()
            error = "运行状态已改变，请检查当前状态后再操作。"
            return
        }
        let plan: InputSwitch?
        do { plan = app.isInputMethod ? try InputSwitch.plan(for: app.bundleID) : nil }
        catch { self.error = error.localizedDescription; return }
        let instances = app.instances()
        guard instances.count <= 1 else {
            error = "检测到多个同一应用的实例，请先手动退出它们，再从 Vail 启动。"
            return
        }
        if let instance = instances.first {
            guard app.matches(instance),
                  let identity = ProcessIdentity(instance.processIdentifier),
                  !restoring || sessions.contains(where: { $0.appPath == app.id && $0.process == identity })
            else {
                error = "实际运行的副本与所选应用不一致，请先手动退出该应用。"
                return
            }
            confirmation = Restart(app: app, identity: identity, restoring: restoring, switchPlan: plan)
        } else if restoring {
            error = "系统未提供此进程的退出控制。请在目标应用中正常退出，再从访达打开以恢复联网。"
        } else {
            confirmation = Restart(app: app, identity: nil, restoring: false, switchPlan: plan)
        }
        pendingID = confirmation?.id
        #endif
    }

    func cancelConfirmation() {
        pendingID = nil
        confirmation = nil
    }

    func perform(_ request: Restart) {
        #if !SYSTEM_FILTER
        // SwiftUI may dismiss the alert (clearing confirmation) before it
        // invokes the action. Consume the matching approval exactly once.
        guard working == nil, request.id == pendingID else { return }
        cancelConfirmation()
        let app = request.app
        stage = "正在准备…"
        working = app.id
        Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.suddenTerminationDisabled, .automaticTerminationDisabled],
                                                                reason: "切换应用的联网权限")
            defer {
                updateRunning()
                ProcessInfo.processInfo.endActivity(activity)
                working = nil
            }
            var switched = false
            do {
                guard app == TargetApp(app.url) else { throw VailError("应用已更新或移动，请刷新后再试。") }
                // Launch itself preflights a stopped app. If an existing process
                // or keyboard is involved, also check before changing either.
                if request.identity != nil || request.switchPlan != nil {
                    try await Task.detached(priority: .userInitiated) {
                        if !request.restoring { try OfflineLauncher.check(app) }
                        try ProcessIdentity.checkForOtherInstances(of: app.executable.path, excluding: request.identity)
                    }.value
                }
                guard app == TargetApp(app.url),
                      request.restoring == sessions.contains(where: { $0.appPath == app.id && $0.isActive }),
                      request.identity.map({ ProcessIdentity($0.pid) == $0 }) ?? app.instances().isEmpty else {
                    throw VailError("应用运行状态已改变，请重新确认。")
                }
                if let plan = request.switchPlan {
                    stage = "正在切换键盘…"
                    try await plan.begin()
                    switched = true
                }
                if let identity = request.identity {
                    if app.isInputMethod { try InputSwitch.verifyInactive(app.bundleID) }
                    let current = app.instances()
                    guard current.count == 1, let instance = current.first,
                          app.matches(instance), app == TargetApp(app.url) else {
                        throw VailError("应用运行状态已改变，请重新选择。")
                    }
                    stage = "等待应用退出…"
                    try await OfflineLauncher.requestQuit(instance, expected: identity)
                }
                if request.restoring {
                    stage = "正在正常启动…"
                    try await OfflineLauncher.restore(app)
                } else {
                    stage = "正在离线启动…"
                    let session = try await OfflineLauncher.launch(app)
                    sessions.removeAll { $0.appPath == app.id }
                    sessions.append(session)
                    saveSessions()
                    if app.isInputMethod { try await session.waitForInputMethod(app) }
                }
                if let plan = request.switchPlan {
                    stage = "正在切回输入法…"
                    let returned = await plan.restore()
                    switched = false
                    if !returned {
                        throw VailError("已执行联网设置，但未能自动切回「\(app.name)」。请从输入法菜单手动选择。")
                    }
                    if !request.restoring && !sessions.contains(where: { $0.appPath == app.id && $0.isOnlyReadyInstance(of: app) }) {
                        throw VailError("切回后输入法的运行实例已变化，无法确认当前输入法受到限制。")
                    }
                }
            } catch {
                var message = error.localizedDescription
                if switched, let plan = request.switchPlan {
                    let instances = app.instances()
                    let canReturn = instances.count == 1 && app.matches(instances[0]) &&
                        ((request.identity != nil && ProcessIdentity(instances[0].processIdentifier) == request.identity) ||
                         (request.restoring && instances[0].isFinishedLaunching))
                    if !canReturn {
                        if plan.backend.current()?.id == plan.alternate.id {
                            message += " 未能确认原输入法状态，已保留「\(plan.alternate.name)」。"
                        }
                    } else if !(await plan.restore()) {
                        message += " 请手动选择输入法。"
                    }
                }
                self.error = message
            }
        }
        #endif
    }
}
