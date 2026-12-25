import Foundation

@main
struct InputSwitchTests {
    @MainActor static func main() async throws {
        let original = InputSwitch.Source(id: "local.mock.zh", bundle: "local.mock", name: "中文")
        let abc = InputSwitch.Source(id: "com.apple.keylayout.ABC", bundle: "apple", name: "ABC")
        let manual = InputSwitch.Source(id: "other", bundle: "other", name: "Other")
        var active: InputSwitch.Source? = original
        var calls = [String]()
        let backend = InputSwitch.Backend(current: { active }, alternate: { abc }, select: { id in
            calls.append(id)
            active = id == original.id ? original : abc
            return true
        })
        guard let transition = try InputSwitch.plan(for: original.bundle, using: backend) else { fatalError() }
        try await transition.begin()
        precondition(active == abc)
        let irrelevant = try InputSwitch.plan(for: original.bundle, using: backend)
        precondition(irrelevant == nil)
        let restored = await transition.restore()
        precondition(restored && active == original)
        try await transition.begin()
        active = manual
        let kept = await transition.restore()
        precondition(kept && active == manual && calls == [abc.id, original.id, abc.id])
        do { try await transition.begin(); fatalError() } catch is VailError {}
        active = original
        try await transition.begin()
        active = nil
        let callsBeforeRestore = calls
        let unknown = await transition.restore()
        precondition(!unknown && active == nil && calls == callsBeforeRestore)
        print("PASS unknown current input source reports restore failure without selecting a keyboard")
        do {
            let missing = InputSwitch.Backend(current: { original }, alternate: { nil }, select: { _ in fatalError() })
            _ = try InputSwitch.plan(for: original.bundle, using: missing)
            fatalError()
        } catch is VailError {}
        do {
            let denied = InputSwitch.Backend(current: { original }, alternate: { abc }, select: { _ in false })
            let transition = try InputSwitch.plan(for: original.bundle, using: denied)!
            try await transition.begin()
            fatalError()
        } catch is VailError {}
        print("PASS simulated temporary input switch, restore, manual overrides, missing/denied keyboard selection")
        // Only enumeration on the actual computer. Real input sources are never changed in tests.
        let platform = InputSwitch.Backend.system
        precondition(platform.current() != nil)
        print("Enabled fallback layout available:", platform.alternate() != nil)
    }
}
