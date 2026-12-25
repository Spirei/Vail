import SwiftUI

// Resolve icons serially, off the main actor. Only the flattened Retina
// thumbnail crosses the actor boundary, never an application's full NSImage.
private actor RowIcons {
    static let shared = RowIcons()
    private final class Thumbnail {
        let app: TargetApp
        let image: CGImage
        init(app: TargetApp, image: CGImage) {
            self.app = app
            self.image = image
        }
    }
    private let cache = NSCache<NSString, Thumbnail>()

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = 1_572_864
    }

    func thumbnail(for app: TargetApp) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = app.id as NSString
        if let hit = cache.object(forKey: key), hit.app == app { return hit.image }
        return autoreleasepool {
            let icon = NSWorkspace.shared.icon(forFile: app.id)
            let side = 84
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            var proposed = bounds
            guard !Task.isCancelled,
                  let source = icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
                  let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(source, in: bounds)
            guard let image = context.makeImage() else { return nil }
            cache.setObject(Thumbnail(app: app, image: image), forKey: key, cost: image.bytesPerRow * image.height)
            return image
        }
    }
}

struct AppRow: View {
    @Environment(\.palette) private var palette
    let app: TargetApp
    let running: Bool
    let limited: Bool
    let partial: Bool
    let inactive: String?
    let busy: Bool
    let starred: Bool
    let working: String?
    let stage: String
    let action: () -> Void
    let star: () -> Void
    @State private var hover = false
    @State private var icon: CGImage?

    private var title: String {
        limited ? "允许联网" : "禁止联网"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let icon {
                    Image(decorative: icon, scale: 2).resizable().interpolation(.high)
                } else {
                    Image(systemName: "app").resizable().foregroundStyle(.tertiary)
                }
            }
            .frame(width: 42, height: 42)
            .task(id: app) {
                guard let image = await RowIcons.shared.thumbnail(for: app), !Task.isCancelled else { return }
                icon = image
            }
            .onDisappear { icon = nil }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if working == app.id {
                    Text(stage).foregroundStyle(.secondary)
                } else if let inactive {
                    Text(inactive).foregroundStyle(.secondary)
                } else if limited {
                    #if SYSTEM_FILTER
                    Label("已禁止新连接", systemImage: "wifi.slash").foregroundStyle(palette.ink)
                    #else
                    Label(partial ? "仅部分实例受限" : "主进程已禁止联网", systemImage: "wifi.slash").foregroundStyle(palette.ink)
                    #endif
                } else if running {
                    HStack(spacing: 5) { Circle().fill(.green).frame(width: 6, height: 6); Text("运行中 · 允许联网") }
                        .foregroundStyle(.secondary)
                } else {
                    Text("未运行 · 允许联网").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12)).help(app.id)
            Spacer(minLength: 0)
            Button(action: star) {
                Image(systemName: starred ? "star.fill" : "star")
                    .foregroundStyle(starred ? palette.stroke : Color.secondary)
                    .opacity(starred || hover ? 1 : 0.42)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).help(starred ? "取消收藏" : "收藏")
                .accessibilityLabel(starred ? "取消收藏" : "收藏")
            if app.id == working {
                ProgressView().controlSize(.small).frame(width: 102)
            } else {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Image(systemName: limited ? "wifi" : "wifi.slash").font(.system(size: 12, weight: .medium))
                        Text(title)
                    }
                    .font(.system(size: 12, weight: .medium)).frame(width: 102, height: 30)
                    .background(limited ? palette.stroke.opacity(Palette.buttonOpacity) : Color.primary.opacity(0.065), in: .capsule)
                    .foregroundStyle(limited ? palette.buttonInk : .primary)
                    .contentShape(.capsule)
                }.buttonStyle(.plain).disabled(busy || inactive != nil).accessibilityLabel("\(app.name)，\(title)")
            }
        }
        .padding(.horizontal, 16).frame(height: 64)
        .background(hover ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .contextMenu {
            Button(title, action: action).disabled(busy || inactive != nil)
            Button(starred ? "取消收藏" : "收藏", action: star)
            Divider()
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
        }
    }
}

struct Preferences: View {
    @Binding var icon: IconStyle
    @Binding var choice: AccentChoice
    @Binding var savedHex: String
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("应用图标").font(.headline)
            HStack(spacing: 8) {
                ForEach(IconStyle.allCases) { style in
                    Button { icon = style } label: {
                        VStack(spacing: 3) {
                            Image(nsImage: style.image).resizable().interpolation(.high).frame(width: 72, height: 72)
                            Text(style.rawValue).fontWeight(style == icon ? .semibold : .regular)
                                .foregroundStyle(style == icon ? palette.ink : .secondary)
                        }
                        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 10)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(icon == style ? .isSelected : [])
                }
            }
            Divider()
            AccentSettings(choice: $choice, savedHex: $savedHex)
            Divider()
            DisclosureGroup("使用说明") {
                VStack(alignment: .leading, spacing: 9) {
                    #if SYSTEM_FILTER
                    Text("系统过滤只处理新连接，已有连接可能继续传输。退出 Vail 后规则仍生效，停用过滤即可恢复。")
                    #else
                    Text("「禁止联网」会启动或重启应用，限制主进程及继承限制的子进程直接联网。独立插件和系统代发的请求仍可能联网。")
                    Text("要恢复联网，点「允许联网」，或完全退出目标应用后从访达打开。仅关闭 Vail 不会解除限制。")
                    #endif
                    Text("默认图标为「断网」。切换图标会更新窗口和运行时的程序坞，访达始终使用默认图标。")
                }
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            HStack {
                Text("Vail  ·  \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .foregroundStyle(.secondary).font(.caption)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }.frame(width: 432).padding(24)
    }
}
