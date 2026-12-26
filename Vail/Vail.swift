import SwiftUI
import Combine

@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    weak var store: AppStore?
    private var quitObserver: AnyCancellable?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store, store.working != nil else { return .terminateNow }
        // The window can close before the restart or keyboard switch completes.
        quitObserver = store.$working.first(where: { $0 == nil })
            .receive(on: RunLoop.main)
            .sink { _ in NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

#if !VAIL_DOCS
@main
struct VailApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @Environment(\.openWindow) private var openWindow
    @StateObject private var store = AppStore()
    @AppStorage("icon") private var icon = IconStyle.offline

    init() {
        if UserDefaults.standard.string(forKey: "icon") == "伏特" {
            UserDefaults.standard.set(IconStyle.offline.rawValue, forKey: "icon")
        }
    }

    var body: some Scene {
        Window("Vail", id: "main") {
            MainView(store: store, icon: $icon)
                .onAppear { lifecycle.store = store }
                .onChange(of: icon, initial: true) { _, style in
                    NSApp.applicationIconImage = style.image
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 570, height: 652)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加应用…") { store.choose() }.keyboardShortcut("o")
                Button("搜索应用") { store.focusSearch = true }.keyboardShortcut("f")
                Button("刷新应用列表") { store.refresh() }.keyboardShortcut("r")
            }
            CommandGroup(replacing: .appSettings) {
                Button("外观与使用说明…") { store.showInfo = true }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Button("Vail 使用说明") { store.showInfo = true }
            }
        }

        MenuBarExtra("Vail", systemImage: "powerplug.fill") {
            Button("打开 Vail") { showMainWindow() }
            Button("外观与使用说明…") {
                showMainWindow()
                store.showInfo = true
            }
            Divider()
            Button("退出 Vail") { NSApp.terminate(nil) }
        }
        .menuBarExtraStyle(.menu)
    }

    private func showMainWindow() {
        NSApp.unhide(nil)
        openWindow(id: "main")
        NSApp.activate()
    }
}

#endif

enum IconStyle: String, CaseIterable, Identifiable {
    case amber = "琥珀", orange = "蜜橘", red = "朱砂", offline = "断网", nebula = "星云"
    var id: String { rawValue }
    var image: NSImage {
        NSImage(named: rawValue) ?? NSImage(named: "Vail") ?? NSImage.applicationIconNameImage
    }
}

private extension NSImage {
    static var applicationIconNameImage: NSImage { NSImage(named: NSImage.applicationIconName) ?? NSImage() }
}

struct MainView: View {
    @ObservedObject var store: AppStore
    @Binding var icon: IconStyle
    @FocusState private var searching: Bool
    @State private var dropping = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("accentChoice") private var choice = AccentChoice.system
    @AppStorage("accentHex") private var savedHex = "#F27C38"

    var body: some View {
        let palette = Palette(choice: choice, hex: savedHex, scheme: scheme)
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索应用", text: $store.query)
                        .textFieldStyle(.plain).focused($searching)
                        .onExitCommand { store.query = ""; searching = false }
                    if !store.query.isEmpty {
                        Button { store.query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("清空搜索")
                    }
                }
                .padding(.horizontal, 11).frame(height: 32)
                .background(.background, in: .capsule)
                .overlay(Capsule().stroke(searching ? palette.stroke.opacity(0.8) : .primary.opacity(0.10), lineWidth: searching ? 2 : 1))
                Picker("应用筛选", selection: $store.scope) {
                    ForEach(Scope.allCases) { scope in Text(scope.rawValue).tag(scope) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.large)
            }
            #if SYSTEM_FILTER
            FirewallControls(firewall: store.firewall)
            #endif
            appList
            footer
        }
        .padding(.horizontal, 20).padding(.top, 7).padding(.bottom, 16)
        .frame(minWidth: 510, minHeight: 445)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: store.focusSearch) { _, value in
            if value { searching = true; store.focusSearch = false }
        }
        .dropDestination(for: URL.self) { urls, _ in store.add(urls) } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 21).fill(.ultraThinMaterial)
                    .overlay { Label("松开以添加到收藏", systemImage: "plus.circle.fill").font(.title2.weight(.medium)) }
                    .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(palette.stroke, style: .init(lineWidth: 2, dash: [8, 4])) }
                    .padding(9).allowsHitTesting(false)
            }
        }
        .environment(\.palette, palette)
        .tint(palette.stroke)
        .sheet(isPresented: $store.showInfo) {
            Preferences(icon: $icon, choice: $choice, savedHex: $savedHex)
                .environment(\.palette, palette).tint(palette.stroke)
        }
        .alert("无法完成操作", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(store.error ?? "") }
        .alert(store.confirmation?.title ?? "确认操作",
               isPresented: Binding(get: { store.confirmation != nil }, set: { if !$0 { store.confirmation = nil } }),
               presenting: store.confirmation) { request in
            Button("取消", role: .cancel, action: store.cancelConfirmation)
            Button(request.action) { store.perform(request) }
        } message: { request in
            Text(request.message)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { store.showInfo = true } label: {
                Image(nsImage: icon.image).resizable().interpolation(.high).frame(width: 53, height: 53)
            }.buttonStyle(.plain).help("更换图标").accessibilityLabel("更换图标")
            VStack(alignment: .leading, spacing: 2) {
                Text("Vail").font(.system(size: 24, weight: .bold, design: .rounded))
                Text("应用网络控制").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button { store.choose() } label: { Label("添加应用", systemImage: "plus").padding(.horizontal, 3) }
                .buttonStyle(.borderedProminent).controlSize(.large).help("从访达选择应用，也可以直接拖入窗口")
            Button { store.showInfo = true } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
                    .foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("外观与使用说明").accessibilityLabel("外观与使用说明")
        }
    }

    private var appList: some View {
        let apps = store.visible
        let blocked = store.limited
        #if SYSTEM_FILTER
        let inactive: String? = !store.firewall.statusKnown ? "过滤状态待确认" :
            store.firewall.isEnabled ? nil : "未启用过滤"
        let busy = store.firewall.busy
        #else
        let inactive: String? = nil
        let busy = store.working != nil
        #endif
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(apps) { app in
                        AppRow(app: app, running: store.running.contains(app.id), limited: blocked.contains(app.id),
                               partial: store.partial.contains(app.id), inactive: inactive, busy: busy,
                               starred: store.favorites.contains(app.id), working: store.working, stage: store.stage,
                               action: { store.act(on: app, restoring: blocked.contains(app.id)) }, star: { store.toggleFavorite(app) })
                        .overlay(alignment: .bottom) {
                            if app.id != apps.last?.id { Divider().padding(.leading, 70).opacity(0.70) }
                        }
                        .id(app.id)
                    }
                }
            }
            .overlay {
                if apps.isEmpty {
                    if store.loading {
                        ProgressView().controlSize(.small)
                    } else {
                        ContentUnavailableView {
                            Label(store.scope == .blocked ? inactive ?? emptyTitle : emptyTitle, systemImage: emptySymbol)
                        } description: {
                            if store.scope == .blocked && inactive != nil {
                                Text("请先检查系统过滤状态。")
                            } else { Text(emptyMessage) }
                        }
                    }
                }
            }
            .onChange(of: store.scope) { _, _ in if let app = apps.first { proxy.scrollTo(app.id, anchor: .top) } }
            .onChange(of: store.query) { _, _ in if let app = apps.first { proxy.scrollTo(app.id, anchor: .top) } }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.09), lineWidth: 1) }
    }

    private var emptyTitle: String {
        if !store.query.isEmpty { return "没有匹配的应用" }
        switch store.scope {
        case .blocked: return "暂无限制"
        case .starred: return "还没有收藏"
        default: return "未找到应用"
        }
    }
    private var emptySymbol: String {
        if !store.query.isEmpty { return "magnifyingglass" }
        return store.scope == .starred ? "star" : "app.dashed"
    }
    private var emptyMessage: String {
        if !store.query.isEmpty { return "试试其他名称，或切换到「全部」。" }
        switch store.scope {
        case .blocked: return "限制联网的应用会出现在这里。"
        case .starred: return "点按应用旁的星标，或将应用拖入窗口。"
        default: return "可从访达拖入应用。"
        }
    }

    private var footer: some View {
        HStack {
            Button { store.showInfo = true } label: {
                #if SYSTEM_FILTER
                Label("系统过滤 · 作用于新连接", systemImage: "info.circle")
                #else
                Label("仅限制本次启动的进程", systemImage: "info.circle")
                #endif
            }.buttonStyle(.plain).help("查看断网范围与恢复方法")
            Spacer()
            #if SYSTEM_FILTER
            if store.firewall.isEnabled {
                Text("已限制 \(store.limited.count) 项").monospacedDigit()
            } else if store.firewall.statusKnown {
                Text("已存 \(store.firewall.paths.count) 条规则").monospacedDigit()
            }
            #else
            Text("已限制 \(store.limited.count) 项").monospacedDigit()
            #endif
            Divider().frame(height: 12).padding(.horizontal, 4)
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).help("刷新列表").accessibilityLabel("刷新列表")
        }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 4)
    }
}
