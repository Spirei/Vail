import AppKit

@main
struct ControllerTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let app = TargetApp(URL(fileURLWithPath: CommandLine.arguments[1]))!
        guard app.bundleID == "local.spire.vail.controllerfixture." + app.url.deletingLastPathComponent().lastPathComponent,
              app.instances().isEmpty else {
            throw VailError("Expected an unused controller test fixture")
        }
        let key = "local.spire.vail.tests.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: key)!
        defer { prefs.removePersistentDomain(forName: key) }
        let store = AppStore(defaults: prefs)
        precondition(store.add([app.url]))
        precondition(store.favorites.contains(app.id))
        precondition(store.scope == .starred && store.visible.contains(app))
        checkVisibleCache(app, store: store)
        try await waitForCatalog(store, app)
        try await checkUnregisteredProcess(app, store: store)
        try await OfflineLauncher.restore(app)
        let original = try await waitForFixture(app)
        store.updateRunning()
        store.scope = .running
        precondition(store.visible.contains(app))
        store.scope = .blocked
        precondition(store.visible.isEmpty)
        store.act(on: app, restoring: false)
        let cancelled = store.confirmation!
        store.cancelConfirmation()
        store.perform(cancelled)
        precondition(store.working == nil && !original.isTerminated)
        let promptStart = ContinuousClock.now
        store.act(on: app, restoring: false)
        print("prompt latency", promptStart.duration(to: .now))
        let confirmation = store.confirmation!
        precondition(confirmation.action == "禁止联网" && confirmation.identity?.pid == original.processIdentifier)
        precondition(store.limited.isEmpty && !original.isTerminated)
        store.confirmation = nil
        print("PASS add, favorite, explicit action wording and no quit before confirmation")
        let blockStart = ContinuousClock.now
        store.perform(confirmation)
        try await waitForOperation(store)
        print("block latency", blockStart.duration(to: .now))
        guard store.limited == [app.id], let session = store.sessions.first, session.isActive else { throw VailError("Expected active restriction") }
        precondition(store.scope == .blocked && store.visible == [app])
        print("PASS restart into restricted session through controller")
        store.perform(confirmation)
        precondition(store.working == nil && session.isActive)
        print("PASS cancelled and already consumed confirmations rejected")
        let second = AppStore(defaults: prefs)
        try await waitForCatalog(second, app)
        precondition(second.limited.contains(app.id))
        try await session.waitForInputMethod(app)
        precondition(session.isOnlyReadyInstance(of: app))
        try await checkSecondInstance(app, session: session, store: second)
        second.scope = .blocked
        precondition(second.visible == [app])
        second.act(on: app, restoring: true)
        let release = second.confirmation!
        precondition(release.action == "允许联网" && release.identity == session.process)
        let allowStart = ContinuousClock.now
        second.perform(release)
        try await waitForOperation(second)
        print("allow latency", allowStart.duration(to: .now))
        precondition(!session.isActive && second.limited.isEmpty)
        precondition(second.scope == .blocked && second.visible.isEmpty)
        second.scope = .starred
        precondition(second.visible == [app])
        print("PASS blocked list updated on restriction, reload and release")
        let normal = try await waitForFixture(app)
        precondition(normal.processIdentifier != session.process.pid)
        second.act(on: app, restoring: true)
        precondition(second.error != nil && second.working == nil)
        try await OfflineLauncher.requestQuit(normal, expected: ProcessIdentity(normal.processIdentifier)!)
        print("PASS restored after controller reload, stale request refused")
        // Favorites selected from the running list can live outside the
        // normal search roots and have never been explicitly added.
        prefs.removeObject(forKey: "extras")
        let reloaded = AppStore(defaults: prefs)
        try await waitForCatalog(reloaded, app)
        reloaded.scope = .starred
        precondition(reloaded.visible == [app] && !reloaded.running.contains(app.id))
        print("PASS external favorite retained after it quit and the catalog reloaded")
        // Same name, bundle ID, executable path and bytes, but a different
        // file on disk. A previously selected row must no longer authorize it.
        let sibling = app.executable.appendingPathExtension("replacement")
        try FileManager.default.copyItem(at: app.executable, to: sibling)
        guard rename(sibling.path, app.executable.path) == 0 else { throw VailError("Fixture replacement failed") }
        precondition(app != TargetApp(app.url))
        do { try OfflineLauncher.check(app); fatalError("Accepted a replaced executable") }
        catch is VailError {}
        print("PASS executable replaced at the same path rejected")
    }

    @MainActor static func waitForCatalog(_ store: AppStore, _ app: TargetApp) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while store.loading && .now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        guard !store.loading, store.applications.contains(app) else { throw VailError("Fixture missing after catalog load") }
    }

    @MainActor static func waitForFixture(_ app: TargetApp) async throws -> NSRunningApplication {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while .now < deadline {
            if let instance = app.instances().first, app.matches(instance), instance.isFinishedLaunching { return instance }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw VailError("Fixture did not register in time")
    }

    @MainActor static func checkUnregisteredProcess(_ app: TargetApp, store: AppStore) async throws {
        let child = Process()
        let pipe = Pipe()
        child.executableURL = app.executable
        child.arguments = ["--background"]
        child.standardInput = pipe
        try child.run()
        defer {
            pipe.fileHandleForWriting.closeFile()
            child.waitUntilExit()
        }
        precondition(child.isRunning && app.instances().isEmpty)
        store.act(on: app, restoring: false)
        guard let prompt = store.confirmation, prompt.identity == nil else { throw VailError("Unexpected background prompt") }
        store.perform(prompt)
        do {
            try await waitForOperation(store)
            throw VailError("Unexpectedly launched a second copy")
        } catch let failure as VailError where failure.detail.contains("仍在运行") {
            guard child.isRunning, store.sessions.isEmpty else { throw VailError("Hidden process state changed") }
            store.error = nil
        }
        print("PASS unregistered background instance left alone, duplicate refused")
    }

    @MainActor static func checkVisibleCache(_ app: TargetApp, store: AppStore) {
        // Prime each result and read again immediately after changing a single input.
        precondition(store.query.isEmpty && store.visible == [app])
        store.query = "no-match-" + UUID().uuidString
        precondition(store.visible.isEmpty)
        store.query = "  cOnTrOl TeSt  "
        precondition(store.visible == [app])
        store.query = "   "
        precondition(store.visible == [app])
        store.query = "no-match-" + UUID().uuidString
        precondition(store.visible.isEmpty)
        store.query = ""
        precondition(store.visible == [app])
        store.toggleFavorite(app)
        precondition(store.visible.isEmpty)
        store.scope = .all
        precondition(store.visible.contains(app))
        store.scope = .running
        precondition(!store.visible.contains(app))
        store.scope = .starred
        precondition(store.visible.isEmpty)
        store.toggleFavorite(app)
        precondition(store.visible == [app])
        print("PASS visible list immediately follows search, scope and favorite changes")
    }

    @MainActor static func checkSecondInstance(_ app: TargetApp, session: Session, store: AppStore) async throws {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        let extra = try await NSWorkspace.shared.openApplication(at: app.url, configuration: config)
        guard extra.processIdentifier != session.process.pid,
              extra.bundleURL?.resolvingSymlinksInPath().path == app.id,
              let identity = ProcessIdentity(extra.processIdentifier) else {
            throw VailError("Expected a new unrestricted instance of the temporary fixture")
        }
        defer {
            if !extra.isTerminated, ProcessIdentity(extra.processIdentifier) == identity { extra.terminate() }
        }
        for _ in 0..<100 {
            if Set(app.instances().map(\.processIdentifier)) == [identity.pid, session.process.pid] { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        store.updateRunning()
        guard store.partial.contains(app.id), session.isActive, app.instances().count == 2,
              !session.isOnlyReadyInstance(of: app) else {
            throw VailError("A second instance must be shown as partially restricted")
        }
        store.act(on: app, restoring: true)
        guard store.error != nil, store.confirmation == nil, store.working == nil,
              session.isActive, !extra.isTerminated else {
            throw VailError("Controller did not refuse an ambiguous multi-instance restart")
        }
        store.error = nil
        try await OfflineLauncher.requestQuit(extra, expected: identity)
        store.updateRunning()
        guard !store.partial.contains(app.id), store.limited.contains(app.id), session.isActive else {
            throw VailError("Expected only the restricted instance after the second instance quit")
        }
        print("PASS partial restriction detected, ambiguous restart refused, single restricted instance restored")
    }

    @MainActor static func waitForOperation(_ store: AppStore) async throws {
        for _ in 0..<360 {
            if store.working == nil {
                if let error = store.error { throw VailError(error) }
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw VailError("Controller timed out")
    }
}
