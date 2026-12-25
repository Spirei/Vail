import SwiftUI

struct RGB: Equatable {
    let value: Int

    init?(_ raw: String) {
        var digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        else if digits.lowercased().hasPrefix("0x") { digits.removeFirst(2) }
        if digits.utf8.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.utf8.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(digits, radix: 16) else { return nil }
        self.value = value
    }

    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ c: CGFloat) -> Int { Int((min(max(c, 0), 1) * 255).rounded()) }
        value = byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
    }

    func copy(to board: NSPasteboard) -> Bool {
        board.clearContents()
        return board.setString(hex, forType: .string)
    }

    static func pasted(from board: NSPasteboard) -> RGB? {
        guard let value = board.string(forType: .string) else { return nil }
        return RGB(value)
    }

    var hex: String { String(format: "#%06X", value) }
    var native: NSColor {
        NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    var luminance: Double {
        func linear(_ byte: Int) -> Double {
            let n = Double(byte & 255) / 255
            return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(value >> 16) + 0.7152 * linear(value >> 8) + 0.0722 * linear(value)
    }

    // Adapt text only. The stored value, picker and clipboard keep the exact sRGB colour.
    func readable(dark: Bool) -> RGB {
        let goal = dark ? NSColor.white : NSColor.black
        var result = self
        for step in 1...20 {
            if dark ? result.luminance >= 0.36 : result.luminance <= 0.135 { break }
            guard let tint = native.blended(withFraction: CGFloat(step) / 20, of: goal),
                  let next = RGB(tint) else { break }
            result = next
        }
        return result
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case system = "默认", blue = "蓝色", green = "绿色", yellow = "黄色", pink = "粉色"
    case orange = "橙色", purple = "紫色", white = "白色", custom = "自定义"

    var id: String { rawValue }
    func native(_ customHex: String) -> NSColor {
        switch self {
        case .system: return .controlAccentColor
        case .blue: return .systemBlue
        case .green: return .systemGreen
        case .yellow: return .systemYellow
        case .pink: return .systemPink
        case .orange: return .systemOrange
        case .purple: return .systemPurple
        case .white: return .white
        case .custom: return RGB(customHex)?.native ?? .systemOrange
        }
    }

    func dot(_ hex: String) -> NSImage {
        let fill = native(hex)
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            let circle = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 12, height: 12))
            fill.setFill()
            circle.fill()
            NSColor.labelColor.withAlphaComponent(0.2).setStroke()
            circle.lineWidth = 0.6
            circle.stroke()
            return true
        }
        icon.isTemplate = false
        return icon
    }
}

struct Palette {
    let swatch: Color
    let ink: Color
    let stroke: Color
    init(choice: AccentChoice, hex: String, scheme: ColorScheme) {
        let base = choice.native(hex)
        let rgb = RGB(base)
        let dark = scheme == .dark
        swatch = Color(nsColor: base)
        ink = rgb.map { Color(nsColor: $0.readable(dark: dark).native) } ?? .primary
        let needsContrast = rgb.map { dark ? $0.luminance < 0.08 : $0.luminance > 0.70 } ?? false
        stroke = needsContrast ? ink : swatch
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette(choice: .system, hex: "", scheme: .light)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

struct AccentSettings: View {
    @Binding var choice: AccentChoice
    @Binding var savedHex: String
    @Environment(\.palette) private var palette
    @State private var draft = ""
    @State private var copied = false
    @State private var sampler: NSColorSampler?
    @FocusState private var editing: Bool

    private var valid: RGB? { RGB(draft) }

    var body: some View {
        HStack(spacing: 10) {
            Text("强调色").font(.headline)
            Spacer(minLength: 8)
            Menu {
                Picker("强调色", selection: $choice) {
                    ForEach(AccentChoice.allCases) { option in
                        if option == .custom {
                            Text(option.rawValue).tag(option)
                        } else {
                            Label { Text(option.rawValue) } icon: {
                                Image(nsImage: option.dot(savedHex)).renderingMode(.original)
                            }.tag(option)
                        }
                    }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 6) {
                    if choice != .custom {
                        Circle().fill(palette.swatch).frame(width: 11, height: 11)
                            .overlay { Circle().stroke(.primary.opacity(0.13)) }
                    }
                    Text(choice.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11).frame(height: 28)
                .background(.primary.opacity(0.065), in: .capsule)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("强调色，\(choice.rawValue)")
            if choice == .custom { customEditor }
        }
        .onAppear { draft = savedHex }
        .onChange(of: choice) { _, _ in draft = savedHex; copied = false }
    }

    private var customEditor: some View {
        HStack(spacing: 4) {
            ColorPicker("选择颜色", selection: Binding(
                get: { Color(nsColor: AccentChoice.custom.native(savedHex)) },
                set: { new in if let rgb = RGB(NSColor(new)) { apply(rgb) } }
            ), supportsOpacity: false)
                .labelsHidden().frame(width: 15, height: 15).clipShape(Circle())
                .overlay { Circle().fill(palette.swatch).overlay { Circle().stroke(.primary.opacity(0.12)) }.allowsHitTesting(false) }
                .help("打开调色板").padding(.trailing, 3)
            TextField("#RRGGBB", text: $draft)
                .font(.system(size: 12, design: .monospaced)).textFieldStyle(.plain)
                .frame(width: 64).focused($editing).accessibilityLabel("十六进制色号")
                .foregroundStyle(valid == nil ? Color.red : .primary)
                .help("输入或粘贴 HEX 色号，例如 #E87535")
                .onChange(of: draft) { _, value in
                    copied = false
                    if let rgb = RGB(value) { savedHex = rgb.hex }
                }
                .onSubmit { finishEditing() }
                .onExitCommand { draft = savedHex; editing = false }
                .onChange(of: editing) { _, focused in if !focused { finishEditing() } }
            Button(action: copyHex) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12)).frame(width: 20, height: 24)
                    .foregroundStyle(copied ? palette.ink : .secondary)
            }.disabled(valid == nil).help("复制色号").accessibilityLabel("复制色号")
            Divider().frame(height: 12).padding(.horizontal, 1)
            Button(action: sample) {
                Image(systemName: "eyedropper").font(.system(size: 13)).frame(width: 20, height: 24)
                    .foregroundStyle(.secondary)
            }.disabled(sampler != nil).help("屏幕取色 · Esc 取消").accessibilityLabel("屏幕取色")
        }
        .buttonStyle(.plain)
        .padding(.leading, 9).padding(.trailing, 7).frame(height: 28)
        .background(.primary.opacity(0.065), in: .capsule)
        .overlay { Capsule().strokeBorder(editing ? palette.stroke.opacity(0.8) : .clear).allowsHitTesting(false) }
        .contextMenu {
            Button("复制色号", action: copyHex).disabled(valid == nil)
            Button("粘贴色号") {
                if let rgb = RGB.pasted(from: .general) { apply(rgb) } else { NSSound.beep() }
            }
            Button("屏幕取色", action: sample)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { copied = false }
        }
    }

    private func finishEditing() {
        if let rgb = valid { apply(rgb) } else { draft = savedHex }
    }

    private func apply(_ rgb: RGB) {
        savedHex = rgb.hex
        draft = rgb.hex
    }

    private func copyHex() {
        if let rgb = valid { copied = rgb.copy(to: .general) }
    }

    private func sample() {
        editing = false
        let picker = NSColorSampler()
        sampler = picker
        picker.show { color in
            sampler = nil
            if let color, let rgb = RGB(color) { apply(rgb) }
        }
    }
}
