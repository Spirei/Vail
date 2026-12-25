import Foundation

@main
struct RulesTest {
    static func main() {
        let weType = "/Library/Input Methods/WeType.app"
        let rules = FilterRules([weType, weType, "/", ".app", "/tmp/../test.app", "/Applications"])
        precondition(rules.paths == [weType])
        precondition(FilterRules(stored: rules.configuration) == rules)
        precondition(FilterRules(stored: [FilterRules.key: "invalid"]) == nil)
        precondition(FilterRules(stored: [FilterRules.key: [weType, "/"]]) == nil)
        precondition(FilterRules(stored: [FilterRules.key: [weType], "newRule": true]) == nil)
        precondition(FilterRules(stored: nil) == nil)
        precondition(FilterRules(["/tmp/Invalid\0.app", "/.app", "/tmp/.APP", "/a//b.app"]).paths.isEmpty)
        precondition(rules.setting("/bad/../path.app", blocked: true) == rules.paths)
        func owned(_ provider: String?, packet: String? = nil, sockets: Bool = true, packets: Bool = false) -> FilterRules? {
            FilterRules.ownedConfiguration(rules.configuration, expected: "local.vail", dataProvider: provider,
                                           packetProvider: packet, sockets: sockets, packets: packets)
        }
        precondition(owned("local.vail") == rules)
        precondition(owned(nil) == nil && owned("other") == nil)
        precondition(owned("local.vail", packet: "other") == nil)
        precondition(owned("local.vail", packets: true) == nil)
        precondition(owned("local.vail", sockets: false) == nil)
        print("PASS unknown and mixed provider configurations rejected without rewriting")
        precondition(rules.setting(weType, blocked: true) == rules.paths)
        precondition(rules.setting(weType, blocked: false).isEmpty)
        let changed = FilterRules([weType, "/Applications/Other.app"])
        precondition(changed.setting(weType, blocked: false) == ["/Applications/Other.app"])
        precondition(changed.setting("/Applications/Missing.app", blocked: false) == changed.paths)
        precondition(rules.matches(weType + "/Contents/MacOS/WeType"))
        precondition(rules.matches(weType + "/Contents/PlugIns/WeTypeFinderSync.appex/Contents/MacOS/WeTypeFinderSync"))
        precondition(rules.matches(weType + "/Contents/MacOS/WeTypeSettings.app/Contents/MacOS/WeTypeSettings"))
        precondition(!rules.matches(weType + ".bak/Contents/MacOS/WeType"))
        precondition(!rules.matches(weType + "/../Other.app/Contents/MacOS/WeType"))
        precondition(!rules.matches(weType + "//Contents/MacOS/WeType"))
        precondition(!rules.matches(weType + "/"))
        precondition(!rules.matches("/Applications/WeType.app/Contents/MacOS/WeType"))
        precondition(!rules.matches("/Applications/WeChat.app/Contents/MacOS/WeChat"))
        precondition(!rules.shouldBlock(source: nil, process: Data([1,2,3])))
        print("PASS WeType + nested plug-ins, unrelated installations unaffected")

        var token = audit_token_t()
        var count = mach_msg_type_number_t(MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let rc = withUnsafeMutablePointer(to: &token) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        precondition(rc == KERN_SUCCESS)
        let data = withUnsafeBytes(of: &token) { Data($0) }
        let executable = FilterRules.path(data)!
        precondition(executable == ProcessIdentity.path(for: getpid()))
        let parent = URL(fileURLWithPath: executable).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let own = FilterRules([parent])
        precondition(own.shouldBlock(source: data, process: nil))
        precondition(own.shouldBlock(source: nil, process: data))
        precondition(!rules.shouldBlock(source: data, process: data))
        precondition(!FilterRules([]).shouldBlock(source: data, process: data))
        print("PASS resolved a live macOS audit token as app and as delegated process")
    }
}
