import Foundation

@main
struct HTTP {
    static func main() async throws {
        guard CommandLine.arguments.count >= 2, let endpoint = URL(string: CommandLine.arguments[1]),
              endpoint.scheme == "http", endpoint.host == "127.0.0.1", endpoint.port != nil else { exit(50) }
        if CommandLine.arguments.count > 2 {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 3
            config.timeoutIntervalForResource = 4
            config.connectionProxyDictionary = [:]
            let session = URLSession(configuration: config)
            do {
                let (data, response) = try await session.data(from: endpoint)
                if (response as? HTTPURLResponse)?.statusCode == 200, data == Data("Vail".utf8) { exit(0) }
                exit(51)
            } catch {
                var current: NSError? = error as NSError
                // A timeout, protocol error or listener outage is not proof of denial.
                for _ in 0..<8 {
                    guard let cause = current else { break }
                    if cause.domain == NSPOSIXErrorDomain && cause.code == Int(EPERM) { exit(42) }
                    current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
                }
                print("Unexpected Foundation request error", error)
                exit(52)
            }
        }
        let executable = Bundle.main.executableURL!
        for phase in ["before", "restricted", "after"] {
            let restricted = phase == "restricted"
            let arguments = [endpoint.appendingPathComponent(phase).absoluteString, "fetch"]
            let child = restricted ? OfflineLauncher.command(for: executable, arguments: arguments) : Process()
            if !restricted {
                child.executableURL = executable
                child.arguments = arguments
            }
            child.standardOutput = FileHandle.standardOutput
            child.standardError = FileHandle.standardError
            try child.run()
            child.waitUntilExit()
            print(phase, child.terminationStatus, child.terminationReason.rawValue)
            guard child.terminationReason == .exit, child.terminationStatus == (restricted ? 42 : 0) else { exit(1) }
        }
        print("PASS Foundation URLSession HTTP normal → EPERM → restored")
    }
}
