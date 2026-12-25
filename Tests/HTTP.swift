import Foundation

@main
struct HTTP {
    static func main() async throws {
        if CommandLine.arguments.count > 2 {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 3
            config.timeoutIntervalForResource = 4
            config.connectionProxyDictionary = [:]
            let session = URLSession(configuration: config)
            do {
                let (data, response) = try await session.data(from: URL(string: CommandLine.arguments[1])!)
                if (response as? HTTPURLResponse)?.statusCode == 200, data == Data("Vail".utf8) { exit(0) }
                exit(51)
            } catch {
                let failure = error as NSError
                print("Foundation request failed with", failure.domain, failure.code)
                let refused = failure.domain == NSPOSIXErrorDomain && failure.code == Int(EPERM)
                let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError
                let wrapped = underlying?.domain == NSPOSIXErrorDomain && underlying?.code == Int(EPERM)
                exit(refused || wrapped ? 42 : 52)
            }
        }
        let executable = Bundle.main.executableURL!
        let arguments = [CommandLine.arguments[1], "fetch"]
        for restricted in [false, true, false] {
            let child = restricted ? OfflineLauncher.command(for: executable, arguments: arguments) : Process()
            if !restricted {
                child.executableURL = executable
                child.arguments = arguments
            }
            child.standardOutput = FileHandle.standardOutput
            child.standardError = FileHandle.standardError
            try child.run()
            child.waitUntilExit()
            print(restricted ? "restricted" : "open", child.terminationStatus, child.terminationReason.rawValue)
            guard child.terminationStatus == (restricted ? 42 : 0) else { exit(1) }
        }
        print("PASS Foundation URLSession HTTP normal → refused → restored")
    }
}
