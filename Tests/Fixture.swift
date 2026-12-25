import AppKit

let app = NSApplication.shared
let port = Bundle.main.object(forInfoDictionaryKey: "VailPort") as! Int

func testConnection() -> String {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return errno == EPERM ? "blocked" : "error" }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(port).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard rc == 0 else { return errno == EPERM ? "blocked" : "error" }
    let marker = String(getpid())
    let written = marker.withCString { send(fd, $0, strlen($0), 0) }
    return written == marker.utf8.count ? "allowed" : "error"
}

let result = testConnection()
if CommandLine.arguments.contains("--probe") {
    exit(result == "blocked" ? 42 : (result == "allowed" ? 0 : 72))
}
if result == "error" { exit(72) }
// The regular fixture can write in its own temporary directory. Require a
// positive EPERM report from the actual GUI PID, independently of the server.
if Bundle.main.object(forInfoDictionaryKey: "VailReport") as? Bool == true {
    let file = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("result-\(getpid())")
    do { try Data(result.utf8).write(to: file, options: .atomic) }
    catch { exit(73) }
}
Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
