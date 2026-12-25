import AppKit

@main
struct ControllerTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let app = TargetApp(URL(fileURLWithPath: CommandLine.arguments[1]))!
        guard app.bundleID == "local.spire.vail.controllerfixture", app.instances().isEmpty else {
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
        try await OfflineLauncher.restore(app)
        try await Task.sleep(for: .milliseconds(700))
        let original = app.instances().first!
        store.updateRunning()
        store.scope = .running
        precondition(store.visible.contains(app))
        store.scope = .blocked
        precondition(store.visible.isEmpty)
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
        let second = AppStore(defaults: prefs)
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
        let normal = app.instances().first!
        precondition(normal.processIdentifier != session.process.pid)
        second.act(on: app, restoring: true)
        precondition(second.error != nil && second.working == nil)
        try await OfflineLauncher.requestQuit(normal, expected: ProcessIdentity(normal.processIdentifier)!)
        print("PASS restored after controller reload, stale request refused")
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
