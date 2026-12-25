import SwiftUI

struct RGB: Equatable {
    let value: Int
    private init(value: Int) { self.value = value }

    init?(_ raw: String) {
        guard raw.utf8.prefix(129).count <= 128 else { return nil }
        var digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        else if digits.lowercased().hasPrefix("0x") { digits.removeFirst(2) }
        if digits.utf8.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.utf8.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(digits, radix: 16) else { return nil }
        self.value = value
    }

    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB), rgb.redComponent.isFinite,
              rgb.greenComponent.isFinite, rgb.blueComponent.isFinite else { return nil }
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

    private func mapChannels(_ transform: (Double) -> Double) -> RGB {
        func byte(_ shift: Int) -> Int {
            Int(min(255, max(0, transform(Double((value >> shift) & 255)))).rounded())
        }
        return RGB(value: byte(16) << 16 | byte(8) << 8 | byte(0))
    }

    func overlay(_ tint: RGB, opacity: Double) -> RGB {
        func byte(_ shift: Int) -> Int {
            let base = Double((value >> shift) & 255)
            let top = Double((tint.value >> shift) & 255)
            return Int((base + (top - base) * opacity).rounded())
        }
        return RGB(value: byte(16) << 16 | byte(8) << 8 | byte(0))
    }

    // Keep the hue and saturation as we adjust brightness. Only reduce
    // saturation when even the brightest version is too dark to read.
    func readable(on background: RGB, dark: Bool) -> RGB {
        let level = background.luminance + 0.05
        let threshold = (dark ? level * 4.5 : level / 4.5) - 0.05
        func meetsTarget(_ sample: RGB) -> Bool {
            dark ? sample.luminance >= threshold : sample.luminance <= threshold
        }
        if meetsTarget(self) { return self }
        let peak = max(value >> 16, (value >> 8) & 255, value & 255)
        let scale = dark && peak > 0 ? 255 / Double(peak) : 0
        let brightest = mapChannels { $0 * scale }
        let needsLighter = dark && !meetsTarget(brightest)
        let base = needsLighter ? brightest : self
        var best = needsLighter ? RGB(value: 0xFFFFFF) : brightest
        var low = 0.0, high = 1.0
        for _ in 0..<9 {
            let t = (low + high) / 2
            let sample = base.mapChannels { channel in
                channel + ((needsLighter ? 255 : channel * scale) - channel) * t
            }
            if meetsTarget(sample) { high = t; best = sample } else { low = t }
        }
        return best
    }
}

// A valid three-digit prefix is not necessarily the intended colour. Keep
// the starting value until a complete edit is accepted or cancelled.
struct HexDraft {
    private(set) var text: String
    private var original: String?

    init(_ value: String) { text = value }

    mutating func edit(_ value: String, saved: String) -> String? {
        if original == nil { original = saved }
        text = value
        guard let rgb = RGB(value),
              value.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count >= 6 else { return nil }
        return rgb.hex
    }

    mutating func finish(cancelled: Bool = false) -> String? {
        guard let original else { return nil }
        text = cancelled ? original : RGB(text)?.hex ?? original
        self.original = nil
        return text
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
    static let buttonOpacity = 0.12
    let swatch: Color
    let ink: Color
    let buttonInk: Color
    let stroke: Color
    init(choice: AccentChoice, hex: String, scheme: ColorScheme) {
        let base = choice.native(hex)
        let dark = scheme == .dark
        swatch = Color(nsColor: base)
        guard let rgb = RGB(base) else {
            ink = .primary; buttonInk = .primary; stroke = swatch
            return
        }
        // Use the hovered row for both states so the colour stays still.
        let row = RGB(dark ? "#28292B" : "#F5F5F5")!
        let text = rgb.readable(on: row, dark: dark)
        ink = Color(nsColor: text.native)
        let needsContrast = dark ? rgb.luminance < 0.08 : rgb.luminance > 0.70
        stroke = needsContrast ? ink : swatch
        let fill = row.overlay(needsContrast ? text : rgb, opacity: Self.buttonOpacity)
        buttonInk = Color(nsColor: rgb.readable(on: fill, dark: dark).native)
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
    @State private var draft = HexDraft("")
    @State private var copied = false
    @State private var sampler: NSColorSampler?
    @State private var editing = false

    private var valid: RGB? { RGB(draft.text) }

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
        .onAppear { draft = HexDraft(savedHex) }
        .onChange(of: choice) { _, _ in
            finishEditing()
            draft = HexDraft(savedHex)
            copied = false
        }
        .onDisappear { finishEditing() }
    }

    private var customEditor: some View {
        HStack(spacing: 7) {
            ColorPicker("选择颜色", selection: Binding(
                get: { Color(nsColor: AccentChoice.custom.native(savedHex)) },
                set: { new in if let rgb = RGB(NSColor(new)) { apply(rgb) } }
            ), supportsOpacity: false)
                .labelsHidden().frame(width: 15, height: 15).clipShape(Circle())
                .overlay {
                    Circle().fill(palette.swatch).overlay {
                        if copied {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                .foregroundStyle((valid?.luminance ?? 0) > 0.4 ? Color.black : Color.white)
                        } else { Circle().stroke(.primary.opacity(0.12)) }
                    }.allowsHitTesting(false)
                }
                .help("打开调色板，可从屏幕取色")
            HexField(text: Binding(get: { draft.text }, set: { value in
                copied = false
                if let hex = draft.edit(value, saved: savedHex) { savedHex = hex }
            }), editing: $editing, color: NSColor(palette.stroke),
                     onCopy: { raw in if let rgb = RGB(raw) { copied = rgb.copy(to: .general) } },
                     onCancel: { finishEditing(cancelled: true) })
                .frame(width: 59, height: 16)
                .accessibilityAction(named: "复制色号", copyHex)
                .onChange(of: editing) { _, focused in if !focused { finishEditing() } }
        }
        .padding(.leading, 7).padding(.trailing, 4).frame(height: 28)
        .overlay {
            Capsule().strokeBorder(editing ? palette.stroke.opacity(0.8) : .clear).allowsHitTesting(false)
        }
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

    private func finishEditing(cancelled: Bool = false) {
        if let value = draft.finish(cancelled: cancelled), value != savedHex { savedHex = value }
        editing = false
    }

    private func apply(_ rgb: RGB) {
        savedHex = rgb.hex
        draft = HexDraft(rgb.hex)
        copied = false
    }

    private func copyHex() {
        guard let rgb = valid else { return }
        copied = rgb.copy(to: .general)
    }

    private func sample() {
        guard sampler == nil else { return }
        finishEditing()
        let picker = NSColorSampler()
        sampler = picker
        picker.show { color in
            sampler = nil
            if let color, let rgb = RGB(color) { apply(rgb) }
        }
    }
}

// Keep edits and selection scoped to this field, never the shared window editor.
private final class HexSelection: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        for index in 0..<rectCount {
            let rect = rectArray[index]
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
    }
}

final class HexEditor: NSTextView {
    var copyColor: ((String) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 2 else { super.mouseDown(with: event); return }
        selectAll(nil)
        copyColor?(string)
    }

    override func paste(_ sender: Any?) {
        if !pasteColor(from: .general) { NSSound.beep() }
    }

    func pasteColor(from board: NSPasteboard) -> Bool {
        guard let color = RGB.pasted(from: board) else { return false }
        insertText(color.hex, replacementRange: NSRange(location: 0, length: string.utf16.count))
        return true
    }
}

private final class HexCell: NSTextFieldCell {
    let editor = HexEditor(usingTextLayoutManager: false)

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        editor
    }
}

private struct HexField: NSViewRepresentable {
    @Binding var text: String
    @Binding var editing: Bool
    let color: NSColor
    let onCopy: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        let cell = HexCell(textCell: "")
        cell.editor.isFieldEditor = true
        cell.editor.textContainer?.replaceLayoutManager(HexSelection())
        field.cell = cell
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.placeholderString = "#RRGGBB"
        field.setAccessibilityLabel("十六进制色号")
        field.toolTip = "单击编辑或粘贴，双击复制色号"
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.textColor = RGB(text) == nil ? .systemRed : .labelColor
        if let editor = (field.cell as? HexCell)?.editor {
            editor.copyColor = onCopy
            editor.selectedTextAttributes = [.backgroundColor: color.withAlphaComponent(0.4)]
            editor.insertionPointColor = color
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: HexField
        init(_ parent: HexField) { self.parent = parent }

        func controlTextDidBeginEditing(_ notification: Notification) { parent.editing = true }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }
        func controlTextDidEndEditing(_ notification: Notification) { parent.editing = false }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            parent.onCancel()
            control.abortEditing()
            parent.editing = false
            return true
        }
    }
}
