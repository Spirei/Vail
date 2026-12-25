import AppKit

@main
struct Integration {
    @MainActor
    static func main() async {
        do { try await runTests() }
        catch { print("FAIL", error.localizedDescription); exit(1) }
    }

    @MainActor
    static func runTests() async throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath: args[1], isDirectory: true)
        let client = dir.appendingPathComponent("probe")
        for (index, port) in args.dropFirst(3).enumerated() {
            let test = [index < 2 ? "4" : "6", String(index % 2), port]
            for mode in 0..<4 {
                let task: Process
                if mode == 1 {
                    task = OfflineLauncher.command(for: client, arguments: test)
                } else if mode == 2 {
                    task = OfflineLauncher.command(for: URL(fileURLWithPath: "/bin/sh"),
                          arguments: ["-c", "\"$@\"; exit $?", "child", client.path] + test)
                } else {
                    task = Process()
                    task.executableURL = client
                    task.arguments = test
                }
                try task.run()
                task.waitUntilExit()
                let code = task.terminationStatus
                guard task.terminationReason == .exit, code == (mode == 1 || mode == 2 ? 42 : 0) else {
                    throw VailError("Failed probe \(test), mode \(mode), code \(code)")
                }
            }
            print("PASS IPv\(test[0]) \(index % 2 == 0 ? "TCP" : "UDP") echo → denied → child denied → echo")
        }
        let fixtures = TargetApp.discover(extras: [], roots: [dir]).filter { $0.value.fileName == "Vail Test" }
        precondition(fixtures.count == 1)
        let test = fixtures.values.first!
        precondition(test.matches("TEST") && test.matches("fixture") && !test.matches("Nonexistent"))
        // An independent server records connections from the exact fixture PID.
        // A missing distributed notification alone cannot prove a block.
        func received(_ pid: pid_t) -> Bool {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent("received-\(pid)").path)
        }
        func verifyNormalLaunch() async throws {
            try await OfflineLauncher.restore(test)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while ContinuousClock.now < deadline {
                if let normal = test.instances().first, let identity = ProcessIdentity(normal.processIdentifier),
                   received(identity.pid) {
                    try await OfflineLauncher.requestQuit(normal, expected: identity)
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw VailError("Normal GUI did not connect")
        }
        if args[2] == "sandboxed" {
            // macOS may terminate nested App Sandbox processes at startup.
            // Check the rejection without ever attempting the incompatible launch.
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
        precondition(session == decoded && decoded.isActive)
        try await Task.sleep(for: .seconds(1))
        guard !received(session.process.pid), let instance = test.instances().first,
              instance.processIdentifier == session.process.pid else { throw VailError("Blocked GUI connected or failed to register") }
        print("PASS graphical launch verified blocked + saved identity")
        do {
            _ = try await OfflineLauncher.launch(test)
            throw NSError(domain: "second launch succeeded", code: 1)
        } catch is VailError { print("PASS duplicate launch refused") }
        try await OfflineLauncher.requestQuit(instance, expected: session.process)
        precondition(!session.isActive)
        try await verifyNormalLaunch()
        print("PASS graceful restart and normal connection")
    }
}
