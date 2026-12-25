import AppKit

let app = NSApplication.shared
let port = Bundle.main.object(forInfoDictionaryKey: "VailPort") as! Int
let fd = socket(AF_INET, SOCK_STREAM, 0)
var addr = sockaddr_in()
addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
addr.sin_family = sa_family_t(AF_INET)
addr.sin_port = UInt16(port).bigEndian
addr.sin_addr.s_addr = inet_addr("127.0.0.1")
let rc = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
}
let result = rc == 0 ? "allowed" : (errno == EPERM ? "blocked" : "error")
if rc == 0 {
    let marker = String(getpid())
    _ = marker.withCString { send(fd, $0, strlen($0), 0) }
}
close(fd)
if CommandLine.arguments.contains("--probe") {
    exit(result == "blocked" ? 42 : (result == "allowed" ? 0 : 72))
}
Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in NSApp.terminate(nil) }
app.run()
