import AppKit

@main
struct Integration {
    @MainActor
    static func main() async {
        do { try await runTests() }
        catch { print("FAIL", error.localizedDescription); exit(1) }
    }

    static func testProgram(_ client: URL, arguments: [String], offlineCode: Int32) throws {
        for mode in 0..<4 {
            let task: Process
            if mode == 1 {
                task = OfflineLauncher.command(for: client, arguments: arguments)
            } else if mode == 2 {
                task = OfflineLauncher.command(for: URL(fileURLWithPath: "/bin/sh"),
                                              arguments: ["-c", "\"$@\"; exit $?", "child", client.path] + arguments)
            } else {
                task = Process()
                task.executableURL = client
                task.arguments = arguments
            }
            try task.run()
            task.waitUntilExit()
            let code = task.terminationStatus
            guard task.terminationReason == .exit, code == (mode == 1 || mode == 2 ? offlineCode : 0) else {
                throw VailError("Failed probe \(arguments), mode \(mode), code \(code)")
            }
        }
    }

    @MainActor
    static func runTests() async throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let client = dir.appendingPathComponent("probe")
        if args.count > 3 {
            guard args.count == 7 else { throw VailError("Expected four loopback ports") }
            for (index, port) in args.dropFirst(3).enumerated() {
                let family = index < 2 ? "4" : "6"
                for kind in index % 2 == 0 ? ["tcp"] : ["udp", "udp-connected"] {
                    try testProgram(client, arguments: [family, kind, port], offlineCode: 42)
                    print("PASS IPv\(family) \(kind) echo → EPERM → child EPERM → echo")
                }
            }
            try testProgram(client, arguments: ["local"], offlineCode: 0)
            print("PASS Unix socketpair IPC retained in ordinary, offline, and child processes")
            guard ProcessInfo.processInfo.environment["VAIL_TEST_PARENT_SECRET"] == "fixture-only" else {
                throw VailError("Parent environment probe was not configured")
            }
            let env = OfflineLauncher.command(for: client, arguments: ["env"])
            try env.run()
            env.waitUntilExit()
            guard env.terminationReason == .exit, env.terminationStatus == 0 else {
                throw VailError("Unexpected environment inheritance")
            }
            print("PASS private parent variable absent from offline child")
        }
        let fixtures = TargetApp.discover(extras: [], roots: [dir]).filter { $0.value.fileName == "Vail Test" }
        guard fixtures.count == 1, let test = fixtures.values.first,
              test.matches("TEST"), test.matches("fixture"), !test.matches("Nonexistent") else {
            throw VailError("Fixture not discoverable")
        }
        func received(_ pid: pid_t) -> Bool {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent("received-\(pid)").path)
        }
        func result(_ pid: pid_t) -> String? {
            try? String(contentsOf: dir.appendingPathComponent("result-\(pid)"), encoding: .utf8)
        }
        // Never quit a different installation even when a bundle ID matches.
        func ownedInstance() -> NSRunningApplication? {
            test.instances().first { instance in
                instance.bundleURL?.resolvingSymlinksInPath().path == test.id &&
                    instance.executableURL?.resolvingSymlinksInPath() == test.executable
            }
        }
        guard test.instances().isEmpty else { throw VailError("Test fixture already running") }
        defer { _ = ownedInstance()?.terminate() }
        func verifyNormalLaunch() async throws {
            try await OfflineLauncher.restore(test)
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            while ContinuousClock.now < deadline {
                if let normal = ownedInstance(), let identity = ProcessIdentity(normal.processIdentifier),
                   normal.isFinishedLaunching, received(identity.pid),
                   args[2] == "sandboxed" || result(identity.pid) == "allowed" {
                    try await OfflineLauncher.requestQuit(normal, expected: identity)
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw VailError("Normal GUI did not connect")
        }
        if args[2] == "sandboxed" {
            // Never attempt a nested App Sandbox launch. Verify rejection first.
            do {
                try OfflineLauncher.check(test)
                throw VailError("Missing preflight for sandboxed fixture")
            } catch let error as VailError where error.detail.contains("App Sandbox") {
                print("PASS App Sandbox + network.client preflight rejected incompatible launch")
            }
            try await verifyNormalLaunch()
            print("PASS App Sandbox + network.client normal GUI connected and quit")
            return
        }

        try OfflineLauncher.check(test)
        let probe = OfflineLauncher.command(for: test.executable, arguments: ["--probe"])
        try probe.run()
        probe.waitUntilExit()
        guard probe.terminationReason == .exit && probe.terminationStatus == 42 else {
            throw VailError("AppKit executable did not report EPERM")
        }
        print("PASS AppKit executable reported EPERM")
        let session = try await OfflineLauncher.launch(test)
        guard session.isActive else { throw VailError("session not alive") }
        let saved = try JSONEncoder().encode(session)
        let decoded = try JSONDecoder().decode(Session.self, from: saved)
        guard session == decoded && decoded.isActive else { throw VailError("Session roundtrip failed") }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline, !session.isOnlyReadyInstance(of: test) || result(session.process.pid) == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard session.isOnlyReadyInstance(of: test), result(session.process.pid) == "blocked",
              !received(session.process.pid), let instance = ownedInstance(),
              instance.processIdentifier == session.process.pid else {
            throw VailError("Restricted GUI did not confirm EPERM, leaked traffic, or failed registration")
        }
        print("PASS restricted GUI PID reported EPERM, server saw no connection, saved identity validated")
        do {
            _ = try await OfflineLauncher.launch(test)
            throw VailError("Duplicate launch succeeded")
        } catch let error as VailError where error.detail.contains("仍在运行") || error.detail.contains("已在运行") {
            print("PASS duplicate launch refused")
        }
        do {
            try await OfflineLauncher.restore(test)
            throw VailError("Restore opened another copy while restricted process was alive")
        } catch let error as VailError where error.detail.contains("仍在运行") {
            print("PASS premature restore refused")
        }
        let wrong = Session(appPath: test.id, executable: client.path, process: session.process)
        guard !wrong.isActive else { throw VailError("Incorrect executable accepted") }
        let other = try JSONDecoder().decode(ProcessIdentity.self, from: JSONSerialization.data(withJSONObject: [
            "pid": session.process.pid, "seconds": session.process.seconds + 1, "microseconds": session.process.microseconds
        ] as [String: Any]))
        try ProcessIdentity.checkForOtherInstances(of: test.executable.path, excluding: session.process)
        do {
            try ProcessIdentity.checkForOtherInstances(of: test.executable.path, excluding: other)
            throw VailError("Reused PID excluded a different live process")
        } catch let error as VailError where error.detail.contains("仍在运行") {
            print("PASS stale PID exclusion did not hide a live process")
        }
        do {
            try await OfflineLauncher.requestQuit(instance, expected: other)
            throw NSError(domain: "Wrong identity accepted", code: 1)
        } catch is VailError {
            guard session.isActive else { throw VailError("Wrong identity quit the fixture") }
            print("PASS wrong executable and stale quit identity rejected")
        }
        try await OfflineLauncher.requestQuit(instance, expected: session.process)
        guard !session.isActive && !decoded.isActive else { throw VailError("Stale session remained active") }
        try await verifyNormalLaunch()
        print("PASS graceful restart and normal connection")
    }
}
