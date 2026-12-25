import Carbon
import Foundation

/// Use enabled keyboard layouts only. Never add, enable, or remove input sources.
@MainActor
struct InputSwitch {
    struct Source: Equatable {
        let id: String
        let bundle: String
        let name: String

        func belongs(to bundleID: String) -> Bool {
            bundle == bundleID || id == bundleID || id.hasPrefix(bundleID + ".")
        }
    }

    struct Backend {
        let current: () -> Source?
        let alternate: () -> Source?
        let select: (String) -> Bool

        static var system: Backend {
            Backend(current: {
                guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
                return source(current)
            }, alternate: {
                let layouts = enabled([
                    kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
                    kTISPropertyInputSourceIsASCIICapable as String: true
                ]).compactMap(source)
                return layouts.first { $0.id == "com.apple.keylayout.ABC" }
                    ?? layouts.first { $0.id == "com.apple.keylayout.US" }
                    ?? layouts.first
            }, select: { id in
                guard let match = enabled([kTISPropertyInputSourceID as String: id]).first else { return false }
                return TISSelectInputSource(match) == noErr
            })
        }

        private static func enabled(_ filter: [String: Any]) -> [TISInputSource] {
            var match = filter
            match[kTISPropertyInputSourceIsEnabled as String] = true
            match[kTISPropertyInputSourceIsSelectCapable as String] = true
            guard let list = TISCreateInputSourceList(match as CFDictionary, false) else { return [] }
            return list.takeRetainedValue() as? [TISInputSource] ?? []
        }

        private static func source(_ input: TISInputSource) -> Source? {
            func read(_ key: CFString) -> String? {
                guard let value = TISGetInputSourceProperty(input, key) else { return nil }
                return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
            }
            guard let id = read(kTISPropertyInputSourceID) else { return nil }
            return Source(id: id, bundle: read(kTISPropertyBundleID) ?? "",
                          name: read(kTISPropertyLocalizedName) ?? id)
        }
    }

    let original: Source
    let alternate: Source
    let backend: Backend

    static func plan(for bundleID: String, using backend: Backend = .system) throws -> InputSwitch? {
        guard !bundleID.isEmpty, let selected = backend.current() else {
            throw VailError("无法识别当前输入法，未重启任何应用。")
        }
        guard selected.belongs(to: bundleID) else { return nil }
        guard let alternate = backend.alternate(), !alternate.belongs(to: bundleID), alternate.id != selected.id else {
            throw VailError("未找到可临时使用的键盘布局。请先切到另一种输入法，再试一次。")
        }
        return InputSwitch(original: selected, alternate: alternate, backend: backend)
    }

    static func verifyInactive(_ bundleID: String, using backend: Backend = .system) throws {
        guard !bundleID.isEmpty, let selected = backend.current(), !selected.belongs(to: bundleID) else {
            throw VailError("无法确认目标输入法已切出，请检查当前输入法后重试。")
        }
    }

    func begin() async throws {
        guard backend.current()?.id == original.id else {
            throw VailError("当前输入法已改变，请重新确认。")
        }
        let requested = backend.select(alternate.id)
        if requested, await wait(for: alternate.id) { return }
        // A failed or timed-out selection can still change the active layout.
        // Never undo a different selection made manually during the wait.
        guard await restore() else {
            throw VailError("临时切换失败，已取消重启。请从菜单手动选择「\(original.name)」。")
        }
        throw VailError("未能切换到「\(alternate.name)」，已取消重启。请手动切到其他输入法后再试。")
    }

    func restore() async -> Bool {
        // A manual change while the target is restarting takes precedence.
        guard let selected = backend.current() else { return false }
        guard selected.id == alternate.id else { return true }
        guard backend.select(original.id) else { return false }
        return await wait(for: original.id)
    }

    private func wait(for id: String) async -> Bool {
        for _ in 0..<24 {
            if backend.current()?.id == id { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return backend.current()?.id == id
    }
}
