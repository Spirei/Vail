import AppKit
import Combine
import UniformTypeIdentifiers

enum Scope: String, CaseIterable, Identifiable {
    case all = "全部", running = "运行中", blocked = "已限制", starred = "收藏"
    var id: Self { self }
}

struct Restart: Identifiable {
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
    var id: String { app.id }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var query = ""
    @Published var scope = Scope.all
    @Published var error: String?
    @Published var confirmation: Restart?
    @Published var showInfo = false
    @Published var focusSearch = false
    @Published private(set) var loading = true
    @Published private(set) var working: String?
    @Published private(set) var stage = "正在准备…"
    @Published private(set) var applications = [TargetApp]()
    @Published private(set) var running = Set<String>()
    @Published private(set) var partial = Set<String>()
    @Published private(set) var favorites: Set<String>
    @Published private(set) var sessions = [Session]()
    #if SYSTEM_FILTER
    let firewall = Firewall()
    #endif

    private let defaults: UserDefaults
    private var extras: Set<String>
    private var catalog = [String: TargetApp]()
    private var runningCatalog = [String: TargetApp]()
    private var observers = Set<AnyCancellable>()
    private var scan: Task<Void, Never>?
    private var watches = [ProcessIdentity: DispatchSourceProcess]()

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
        if let data = defaults.data(forKey: "sessions"), let saved = try? JSONDecoder().decode([Session].self, from: data) {
            sessions = saved.filter(\.isActive)
        }
        syncWatches()
        let hub = NSWorkspace.shared.notificationCenter
        Publishers.Merge(hub.publisher(for: NSWorkspace.didLaunchApplicationNotification),
                         hub.publisher(for: NSWorkspace.didTerminateApplicationNotification))
        .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
        .sink { [weak self] _ in self?.updateRunning() }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.updateRunning() }.store(in: &observers)
        #if SYSTEM_FILTER
        firewall.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observers)
        firewall.refresh()
        #endif
        refresh()
    }

    func refresh() {
        scan?.cancel()
        var paths = extras.union(sessions.map(\.appPath))
        #if SYSTEM_FILTER
        paths.formUnion(firewall.paths)
        #endif
        scan = Task {
            let result = await Task.detached(priority: .userInitiated) { [paths] in
                TargetApp.discover(extras: paths)
            }.value
            guard !Task.isCancelled else { return }
            catalog = result
            runningCatalog.removeAll()
            loading = false
            updateRunning()
        }
    }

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

    func updateRunning() {
        let active = sessions.filter(\.isActive)
        if sessions != active { sessions = active; saveSessions() }
        var paths = Set(active.map(\.appPath))
        var mixed = Set<String>()
        var current = catalog
        var next = [String: TargetApp]()
        for instance in NSWorkspace.shared.runningApplications where !instance.isTerminated {
            guard let url = instance.bundleURL, url.pathExtension.lowercased() == "app" else { continue }
            let path = url.path
            if !active.isEmpty {
                let id = catalog[path]?.id ?? runningCatalog[path]?.id ?? path
                if active.contains(where: { $0.appPath == id && $0.process.pid != instance.processIdentifier }) {
                    mixed.insert(id)
                }
            }
            if let known = catalog[path] ?? runningCatalog[path] {
                next[path] = known
                current[known.id] = known
                paths.insert(known.id)
            } else if instance.activationPolicy != .prohibited,
                      !path.hasPrefix("/System/Library/"), !path.contains(".app/Contents/"),
                      let app = TargetApp(url) {
                next[path] = app
                current[app.id] = app
                paths.insert(app.id)
            }
        }
        runningCatalog = next
        if mixed != partial { partial = mixed }
        if paths != running { running = paths }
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

    var visible: [TargetApp] {
        let blocked = limited, favorites = favorites, running = running
        let items = applications.filter { app in
            guard app.matches(query) else { return false }
            switch scope {
            case .all: return true
            case .running: return running.contains(app.id)
            case .blocked: return blocked.contains(app.id)
            case .starred: return favorites.contains(app.id)
            }
        }
        // Keep alphabetical order inside each group.
        return items.sorted { lhs, rhs in
            func rank(_ app: TargetApp) -> Int {
                if blocked.contains(app.id) { return 0 }
                if favorites.contains(app.id) { return 1 }
                if running.contains(app.id) { return 2 }
                return 3
            }
            return rank(lhs) < rank(rhs)
        }
    }

    func toggleFavorite(_ app: TargetApp) {
        if !favorites.insert(app.id).inserted { favorites.remove(app.id) }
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
        updateRunning()
        refresh()
        return true
    }

    func act(on app: TargetApp, restoring: Bool) {
        guard working == nil else { return }
        #if SYSTEM_FILTER
        firewall.change(app)
        #else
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
            guard instance.bundleURL?.resolvingSymlinksInPath().path == app.id,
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
        #endif
    }

    func perform(_ request: Restart) {
        guard working == nil else { return }
        let app = request.app
        stage = "正在准备…"
        working = app.id
        Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: [.suddenTerminationDisabled, .automaticTerminationDisabled],
                                                                reason: "切换应用的联网权限")
            defer {
                working = nil
                updateRunning()
                ProcessInfo.processInfo.endActivity(activity)
            }
            var switched = false
            do {
                guard app == TargetApp(app.url) else { throw VailError("应用已更新或移动，请刷新后再试。") }
                if !request.restoring {
                    try await Task.detached(priority: .userInitiated) { try OfflineLauncher.check(app) }.value
                }
                if let plan = request.switchPlan {
                    stage = "正在切换键盘…"
                    try await plan.begin()
                    switched = true
                }
                if let identity = request.identity {
                    if app.currentlySelected {
                        throw VailError("正在使用的输入法发生了变化，请重新确认。")
                    }
                    let current = app.instances()
                    guard current.count == 1, let instance = current.first,
                          instance.bundleURL?.resolvingSymlinksInPath().path == app.id,
                          instance.executableURL?.resolvingSymlinksInPath().path == app.executable.path else {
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
                    if instances.count != 1 || request.identity == nil ||
                        ProcessIdentity(instances[0].processIdentifier) != request.identity {
                        if plan.backend.current()?.id == plan.alternate.id {
                            message += " 为避免普通启动，已保留「\(plan.alternate.name)」。"
                        }
                    } else if !(await plan.restore()) {
                        message += " 请手动选择输入法。"
                    }
                }
                self.error = message
            }
        }
    }
}
