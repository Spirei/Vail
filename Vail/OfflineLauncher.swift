import AppKit
import Security

struct Session: Codable, Equatable {
    let appPath: String
    let executable: String
    let process: ProcessIdentity

    var isActive: Bool {
        appPath.lowercased().hasSuffix(".app") && executable.hasPrefix(appPath + "/") &&
            ProcessIdentity(process.pid) == process && ProcessIdentity.path(for: process.pid) == executable
    }

    @MainActor
    func isOnlyReadyInstance(of app: TargetApp) -> Bool {
        let instances = app.instances()
        guard instances.count == 1, let instance = instances.first else { return false }
        return instance.processIdentifier == process.pid && instance.isFinishedLaunching &&
            app.id == appPath && app.matches(instance) && isActive
    }

    // Record the restricted child before waiting for the input method to
    // register. Even when registration fails, it can still be running.
    @MainActor
    func waitForInputMethod(_ app: TargetApp) async throws {
        let start = ContinuousClock.now
        while isActive && start.duration(to: .now) < .seconds(4) {
            if isOnlyReadyInstance(of: app) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw VailError("未能确认「\(app.name)」是唯一就绪的受限输入法进程。请检查运行状态。")
    }
}

enum OfflineLauncher {
    static let sandbox = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
    // Keep local Unix IPC for multi-process apps. IP sockets, including loopback,
    // remain denied so a local HTTP/SOCKS proxy cannot undo the restriction.
    static let profile = """
    (version 1)
    (allow default)
    (deny network*)
    (allow network* (local unix-socket) (remote unix-socket))
    """

    // macOS initializes App Sandbox before an app reaches main. A second
    // sandbox can prevent that initialization, so check before requesting quit.
    private static func usesAppSandbox(_ app: TargetApp) throws -> Bool {
        var code: SecStaticCode?
        var info: CFDictionary?
        let failure = VailError("无法读取「\(app.name)」的签名权限，已取消断网启动。")
        guard SecStaticCodeCreateWithPath(app.executable as CFURL, [], &code) == errSecSuccess,
              let code else { throw failure }
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        if status == errSecCSUnsigned { return false }
        guard status == errSecSuccess, let signature = info as? [String: Any] else { throw failure }
        guard let raw = signature[kSecCodeInfoEntitlementsDict as String] else { return false }
        guard let entitlements = raw as? [String: Any] else { throw failure }
        guard let sandbox = entitlements["com.apple.security.app-sandbox"] else { return false }
        guard let enabled = sandbox as? Bool else { throw failure }
        return enabled
    }

    static func check(_ app: TargetApp) throws {
        guard FileManager.default.isExecutableFile(atPath: sandbox.path) else {
            throw VailError("这台 Mac 缺少 sandbox-exec，无法断网启动。")
        }
        guard app == TargetApp(app.url) else { throw VailError("应用已移动或更新，请刷新列表后再试。") }
        if try usesAppSandbox(app) {
            throw VailError("「\(app.name)」启用了 App Sandbox，无法安全叠加轻量版限制。请使用已获授权的系统过滤版。")
        }
    }

    static func command(for executable: URL, arguments: [String] = []) -> Process {
        let task = Process()
        task.executableURL = sandbox
        task.arguments = ["-p", profile, executable.path] + arguments
        task.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        // Avoid passing shell secrets, custom service names or debugger flags
        // from the process which happened to launch Vail into another app.
        let allowed = ["HOME", "USER", "LOGNAME", "SHELL", "PATH", "TMPDIR", "LANG",
                       "LC_CTYPE", "LC_ALL", "LC_MESSAGES", "TZ", "__CF_USER_TEXT_ENCODING"]
        task.environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return task
    }

    @MainActor
    static func launch(_ app: TargetApp) async throws -> Session {
        try await Task.detached(priority: .userInitiated) {
            try check(app)
            try ProcessIdentity.checkForOtherInstances(of: app.executable.path)
        }.value
        guard app == TargetApp(app.url) else { throw VailError("应用已移动或更新，请刷新列表后再试。") }
        guard app.instances().isEmpty else { throw VailError("应用仍在运行，无法让已有进程进入断网模式。请先完全退出它。") }
        let task = command(for: app.executable)
        try task.run()
        let pid = task.processIdentifier
        // Only credit the actual child of sandbox-exec, never a different PID
        // to which it might forward a Launch Services request.
        let start = ContinuousClock.now
        while start.duration(to: .now) < .seconds(5) {
            try await Task.sleep(for: .milliseconds(20))
            guard task.isRunning else { break }
            guard let identity = ProcessIdentity(pid), let path = ProcessIdentity.path(for: pid),
                  path == app.executable.path else { continue }
            let session = Session(appPath: app.id, executable: path, process: identity)
            let instance = NSRunningApplication(processIdentifier: pid)
            // Finish as soon as Launch Services has registered a ready app.
            // Background processes might never register. Keep verifying their
            // process identity while giving Launch Services a chance to catch up.
            if instance?.isFinishedLaunching != true && start.duration(to: .now) < .milliseconds(900) { continue }
            guard task.isRunning && session.isActive else { break }
            if !app.isInputMethod { instance?.activate(options: []) }
            return session
        }
        throw VailError("未能确认断网启动。应用可能不支持此模式，或将启动请求转交给其他进程。Vail 不会自动改用普通启动。")
    }

    @MainActor
    static func requestQuit(_ instance: NSRunningApplication, expected: ProcessIdentity) async throws {
        guard !instance.isTerminated, ProcessIdentity(instance.processIdentifier) == expected,
              let executable = instance.executableURL?.resolvingSymlinksInPath().path,
              ProcessIdentity.path(for: expected.pid) == executable,
              instance.terminate() else {
            throw VailError("应用未接受退出请求。请手动保存并完全退出后再试。")
        }
        let start = ContinuousClock.now
        while start.duration(to: .now) < .seconds(30) {
            if instance.isTerminated && ProcessIdentity(expected.pid) != expected { return }
            try await Task.sleep(for: start.duration(to: .now) < .seconds(1) ? .milliseconds(20) : .milliseconds(125))
        }
        throw VailError("应用尚未退出，已取消本次重启。请检查是否有待保存的文件。")
    }

    @MainActor
    static func restore(_ app: TargetApp) async throws {
        try await Task.detached(priority: .userInitiated) {
            try ProcessIdentity.checkForOtherInstances(of: app.executable.path)
        }.value
        guard app == TargetApp(app.url) else { throw VailError("应用已移动，请从访达正常打开。") }
        guard app.instances().isEmpty else { throw VailError("应用或其他副本仍在运行，请先完全退出后再试。") }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = !app.isInputMethod
        let opened = try await NSWorkspace.shared.openApplication(at: app.url, configuration: config)
        guard app.matches(opened), ProcessIdentity.path(for: opened.processIdentifier) == app.executable.path else {
            throw VailError("系统未正常打开指定的应用副本，请检查运行状态。")
        }
    }
}

extension ProcessIdentity {
    // Launch Services may not know about a background process. Only check
    // the current user's executables immediately before an operation.
    static func checkForOtherInstances(of executable: String, excluding expected: ProcessIdentity? = nil) throws {
        let kind = UInt32(PROC_UID_ONLY)
        let uid = getuid()
        let stride = MemoryLayout<pid_t>.stride
        let required = Int(proc_listpids(kind, uid, nil, 0))
        guard required > 0 else { throw VailError("无法读取运行状态，请稍后重试。") }
        var pids = [pid_t](repeating: 0, count: required / stride + 64)
        let capacity = Int32(pids.count * stride)
        let count = proc_listpids(kind, uid, &pids, capacity)
        guard count > 0 && count < capacity else { throw VailError("无法确认运行状态，请稍后重试。") }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = UInt32(path.count)
        for pid in pids.prefix(Int(count) / stride) where pid > 0 {
            guard proc_pidpath(pid, &path, length) > 0, String(cString: path) == executable,
                  let identity = ProcessIdentity(pid), identity != expected else { continue }
            throw VailError("同一应用的其他进程仍在运行，请先完全退出后再试。")
        }
    }
}
