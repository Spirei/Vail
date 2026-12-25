import AppKit

@main
struct AccentTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for (input, expected) in [("#aBc", "#AABBCC"), ("fff", "#FFFFFF"), ("2f6fDB", "#2F6FDB"),
                                  (" #000012\n", "#000012"), ("0x123456", "#123456")] {
            let rgb = RGB(input)!
            precondition(rgb.hex == expected && rgb.copy(to: board))
            precondition(board.string(forType: .string) == expected && RGB.pasted(from: board) == rgb)
            precondition(RGB(rgb.native) == rgb && RGB(rgb.native.usingColorSpace(.displayP3)!) == rgb)
        }
        for invalid in ["", "#", "zzzzzz","x123", "-12345", "12345", "1234", "fffabcdf", "##123456", "#012 34"] {
            board.clearContents()
            board.setString(invalid, forType: .string)
            precondition(RGB.pasted(from: board) == nil)
        }
        for dark in [true, false] {
            let row = RGB(dark ? "#28292B" : "#F5F5F5")!
            func contrast(_ a: RGB, _ b: RGB) -> Double {
                let x = a.luminance + 0.05, y = b.luminance + 0.05
                return max(x, y) / min(x, y)
            }
            for value in ["#FFFFFF", "#FFFF00", "#0080FF", "#000000", "#555555", "#2C2445", "#E33B0A", "#F27C38"] {
                let color = RGB(value)!
                let palette = Palette(choice: .custom, hex: value, scheme: dark ? .dark : .light)
                let fill = row.overlay(RGB(NSColor(palette.stroke))!, opacity: Palette.buttonOpacity)
                let label = RGB(NSColor(palette.ink))!
                let button = RGB(NSColor(palette.buttonInk))!
                precondition(contrast(row, label) >= 4.5 && contrast(fill, button) >= 4.5)
                precondition(RGB(NSColor(palette.swatch)) == color)
                if contrast(color, row) >= 4.5 { precondition(label == color) }
                if dark && value == "#E33B0A" {
                    for text in [label, button] {
                        precondition(text.native.saturationComponent > 0.75)
                        precondition(abs(text.native.hueComponent - color.native.hueComponent) < 1.0 / 360)
                    }
                    print("PASS red-orange accent", value, "status", label.hex, "button", button.hex)
                }
            }
        }
        precondition(AccentChoice.allCases.map(\.rawValue) == ["默认","蓝色","绿色","黄色","粉色","橙色","紫色","白色","自定义"])
        let name = "local.spire.vail.accent-test." + UUID().uuidString
        let prefs = UserDefaults(suiteName: name)!
        defer { prefs.removePersistentDomain(forName: name) }
        prefs.set(AccentChoice.custom.rawValue, forKey: "accentChoice")
        prefs.set("#5A3791", forKey: "accentHex")
        let saved = UserDefaults(suiteName: name)!
        precondition(AccentChoice(rawValue: saved.string(forKey: "accentChoice")!) == .custom)
        precondition(RGB(saved.string(forKey:"accentHex")!)?.hex == "#5A3791")
        print("PASS HEX paste & copy, invalid input, sRGB/P3 roundtrip, light/dark contrast, menu order and stored preferences")
    }
}
