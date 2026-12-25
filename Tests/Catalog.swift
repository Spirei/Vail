import AppKit
@main
struct CatalogTest {
    @MainActor static func main() {
        let apps = TargetApp.discover(extras: [])
        print("Detected", apps.count, "local apps")
        let path = "/Library/Input Methods/WeType.app"
        if FileManager.default.fileExists(atPath: path) {
            guard let weType = apps[path] else { fatalError("WeType missing") }
            precondition(weType.isInputMethod)
            for term in ["微信", "微信输入法", "微信键盘", " WeType ", "wetype", "输入法", "wxsrf", "com.tencent.inputmethod.wetype"] {
                precondition(weType.matches(term))
            }
            print("PASS", weType.name, "aliases and input method classification,", weType.instances().count, "running")
        }
        precondition(!apps.values.contains { $0.bundleID == "local.spire.vail" })
    }
}
