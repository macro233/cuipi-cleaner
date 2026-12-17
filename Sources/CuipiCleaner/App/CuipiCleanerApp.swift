import AppKit
import Combine
import SwiftUI

@main
struct CuipiCleanerEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = CuipiAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class CuipiAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private let appState = AppState()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()
    private var defaultsObserver: NSObjectProtocol?

    // 缓存顶部栏图标与上一次渲染快照，避免定时重读磁盘与无意义重绘
    private lazy var cachedMenuBarIcon: NSImage? = {
        if let iconURL = Bundle.main.url(forResource: "MenuBarIcon@2x", withExtension: "png")
            ?? Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let img = NSImage(contentsOf: iconURL) {
            img.isTemplate = true
            img.size = NSSize(width: 17, height: 17)
            return img
        }
        return NSImage(systemSymbolName: "sparkles", accessibilityDescription: "脆皮清理")
    }()
    private var cachedSymbols: [String: NSImage] = [:]
    private let statusBarFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    private var lastStatusBarKey: String = ""
    private var isPopoverOpen: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: appState.isDarkTheme ? .darkAqua : .aqua)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let appIcon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = appIcon
        }
        setupMainMenu()
        setupMainWindow()
        setupStatusBarItem()
        observeState()

        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 如果开启了顶部栏常驻，关闭主窗口后留在顶部栏后台守护；否则退出
        let menuBarEnabled = UserDefaults.standard.object(forKey: "cuipi.menubar.enabled") as? Bool ?? true
        return !menuBarEnabled
    }

    /// 注册标准 macOS 主菜单（含 Edit 菜单），确保所有输入框支持 ⌘V 粘贴 / ⌘C 复制 / ⌘A 全选 / ⌘X 剪切 / ⌘Z 撤销
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "脆皮清理")
        appMenu.addItem(withTitle: "隐藏脆皮清理", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出脆皮清理", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 编辑菜单（负责 ⌘C / ⌘V / ⌘X / ⌘A / ⌘Z）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMainWindow() {
        let rootView = RootWindowContainer(appState: appState)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "脆皮清理"
        window.setContentSize(NSSize(width: 1160, height: 740))
        window.minSize = NSSize(width: 980, height: 640)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

        mainWindow = window
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
        updateStatusBarLabel()

        let pop = NSPopover()
        pop.behavior = .transient
        pop.delegate = self
        pop.contentSize = NSSize(width: 326, height: 440)
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverWrapper(
                appState: appState,
                onOpenMain: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.showMainWindow()
                },
                onOpenSettings: { [weak self] in
                    self?.popover?.performClose(nil)
                    self?.appState.selectedTab = .settings
                    self?.showMainWindow()
                }
            )
        )
        popover = pop

        let enabled = UserDefaults.standard.object(forKey: "cuipi.menubar.enabled") as? Bool ?? true
        item.isVisible = enabled
    }

    private func observeState() {
        appState.$diskStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBarLabel()
            }
            .store(in: &cancellables)

        appState.systemMonitor.$metrics
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBarLabel()
            }
            .store(in: &cancellables)

        appState.$selectedTab
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.recomputeMonitorMode()
            }
            .store(in: &cancellables)

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let enabled = UserDefaults.standard.object(forKey: "cuipi.menubar.enabled") as? Bool ?? true
                if self.statusItem?.isVisible != enabled {
                    self.statusItem?.isVisible = enabled
                }
                self.recomputeMonitorMode()
                self.updateStatusBarLabel()
            }
        }
        recomputeMonitorMode()
    }

    // MARK: - 省电调度：按窗口可见性、当前标签与顶部栏状态动态降频/休眠

    private func recomputeMonitorMode() {
        let ud = UserDefaults.standard
        let menuBarEnabled = ud.object(forKey: "cuipi.menubar.enabled") as? Bool ?? true
        let showNet = ud.object(forKey: "cuipi.menubar.showNetwork") as? Bool ?? true

        let isMainVisible: Bool = {
            guard let w = mainWindow, w.isVisible, !w.isMiniaturized else { return false }
            return w.occlusionState.contains(.visible)
        }()

        if isPopoverOpen || (isMainVisible && appState.selectedTab == .overview) {
            appState.systemMonitor.setMode(.foreground)
        } else if menuBarEnabled {
            appState.systemMonitor.setMode(showNet ? .menuBarLive : .menuBarLight)
        } else {
            appState.systemMonitor.setMode(.paused)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        recomputeMonitorMode()
        appState.refreshDiskStatus(force: true)
        if appState.selectedTab == .overview {
            appState.systemMonitor.refreshOnce()
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        recomputeMonitorMode()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        recomputeMonitorMode()
    }

    func windowWillClose(_ notification: Notification) {
        // 延迟一帧待窗口真正隐藏后再切省电模式
        DispatchQueue.main.async { [weak self] in
            self?.recomputeMonitorMode()
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        recomputeMonitorMode()
    }

    func popoverWillShow(_ notification: Notification) {
        isPopoverOpen = true
        recomputeMonitorMode()
        appState.refreshDiskStatus(force: true)
        appState.systemMonitor.refreshOnce()
    }

    func popoverDidClose(_ notification: Notification) {
        isPopoverOpen = false
        recomputeMonitorMode()
    }

    private func cachedSymbolImage(_ name: String) -> NSImage? {
        if let existing = cachedSymbols[name] { return existing }
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        let configured = sym.withSymbolConfiguration(cfg) ?? sym
        configured.isTemplate = true
        cachedSymbols[name] = configured
        return configured
    }

    private func updateStatusBarLabel() {
        guard let statusItem, statusItem.isVisible, let button = statusItem.button else { return }
        let ud = UserDefaults.standard
        let showNet = ud.object(forKey: "cuipi.menubar.showNetwork") as? Bool ?? true
        let showDisk = ud.object(forKey: "cuipi.menubar.showDisk") as? Bool ?? true
        let showCPU = ud.object(forKey: "cuipi.menubar.showCPU") as? Bool ?? false
        let showMem = ud.object(forKey: "cuipi.menubar.showMemory") as? Bool ?? true

        let m = appState.systemMonitor.metrics
        let gb = appState.diskStatus.availableGB

        let down = showNet ? SystemMetrics.formatCompactSpeed(m.downloadBytesPerSec) : ""
        let up = showNet ? SystemMetrics.formatCompactSpeed(m.uploadBytesPerSec) : ""
        let memStr = showMem ? String(format: "%.1fG", m.memoryFreeGB) : ""
        let diskStr = showDisk ? String(format: "%.0fG", gb) : ""
        let cpuStr = showCPU ? String(format: "%.0f%%", m.cpuUsagePercent) : ""

        let renderKey = "\(showNet)|\(showMem)|\(showDisk)|\(showCPU)|\(down)|\(up)|\(memStr)|\(diskStr)|\(cpuStr)"
        guard renderKey != lastStatusBarKey else { return }
        lastStatusBarKey = renderKey

        if button.image !== cachedMenuBarIcon {
            button.image = cachedMenuBarIcon
            button.imagePosition = .imageLeading
        }

        let font = statusBarFont
        let attr = NSMutableAttributedString()

        func appendSymbol(_ name: String, value: String) {
            if attr.length > 0 {
                attr.append(NSAttributedString(string: "  ", attributes: [.font: font]))
            } else {
                attr.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            if let configured = cachedSymbolImage(name) {
                let attachment = NSTextAttachment()
                attachment.image = configured
                attachment.bounds = CGRect(x: 0, y: -1.5, width: configured.size.width, height: configured.size.height)
                attr.append(NSAttributedString(attachment: attachment))
                attr.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            attr.append(NSAttributedString(string: value, attributes: [.font: font]))
        }

        if showNet {
            let prefix = attr.length == 0 ? " " : "  "
            attr.append(NSAttributedString(string: "\(prefix)↓\(down) ↑\(up)", attributes: [.font: font]))
        }
        if showMem {
            appendSymbol("memorychip", value: memStr)
        }
        if showDisk {
            appendSymbol("internaldrive", value: diskStr)
        }
        if showCPU {
            appendSymbol("cpu", value: cpuStr)
        }

        button.attributedTitle = attr
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func showMainWindow() {
        if mainWindow == nil {
            setupMainWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }
}

private struct RootWindowContainer: View {
    @ObservedObject var appState: AppState

    var body: some View {
        MainView()
            .environmentObject(appState)
            .environment(\.palette, CuipiPalette.forScheme(appState.isDarkTheme))
    }
}

private struct MenuBarPopoverWrapper: View {
    @ObservedObject var appState: AppState
    let onOpenMain: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        MenuBarPopoverView(monitor: appState.systemMonitor, onOpenMain: onOpenMain, onOpenSettings: onOpenSettings)
            .environmentObject(appState)
            .environment(\.palette, CuipiPalette.forScheme(appState.isDarkTheme))
    }
}

/// 顶部栏常驻小标签点击弹出的脆皮风快捷控制卡（实时网速 + CPU/内存/磁盘 + 快速腾空间 + 自动守护）
private struct MenuBarPopoverView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var monitor: SystemMonitorService
    @Environment(\.palette) private var p
    let onOpenMain: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let url = Bundle.main.url(forResource: "BrandLogo", withExtension: "png"),
                   let nsImg = NSImage(contentsOf: url) {
                    Image(nsImage: nsImg)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(p.ink)
                        .frame(width: 26, height: 26)
                } else {
                    ZStack {
                        Circle()
                            .fill(p.ctaSolid)
                            .frame(width: 28, height: 28)
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.ctaInk)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("脆皮清理")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(p.ink)
                    Text(String(format: "磁盘剩余 %.1f GB / 共 %.0f GB",
                                appState.diskStatus.availableGB,
                                Double(appState.diskStatus.totalBytes) / 1_073_741_824.0))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(p.mute)
                }
                Spacer()
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(p.ink)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(p.chip))
                }
                .buttonStyle(.plain)
                .help("打开设置")
            }

            // 实时网速 / CPU / 内存监控卡
            CuipiGroup(padding: 12) {
                VStack(spacing: 9) {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.primary)
                            Text("下载 \(SystemMetrics.formatSpeed(monitor.metrics.downloadBytesPerSec))")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(p.ink)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(p.success)
                            Text("上传 \(SystemMetrics.formatSpeed(monitor.metrics.uploadBytesPerSec))")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(p.ink)
                        }
                    }

                    CuipiDashedDivider()

                    HStack(spacing: 12) {
                        miniMetric(title: "CPU", value: String(format: "%.0f%%", monitor.metrics.cpuUsagePercent), ratio: monitor.metrics.cpuUsagePercent / 100.0, tint: p.primary)
                        miniMetric(title: "内存剩余", value: String(format: "%.1f/%.0fG", monitor.metrics.memoryFreeGB, monitor.metrics.memoryTotalGB), ratio: monitor.metrics.memoryUsagePercent / 100.0, tint: p.warning)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("快速腾空间")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(p.mute)
                HStack(spacing: 8) {
                    ForEach([20.0, 50.0, 100.0], id: \.self) { gb in
                        CuipiPillButton(title: "腾出 \(Int(gb))G", kind: .neutral, height: 32, fullWidth: true) {
                            onOpenMain()
                            appState.openQuickClean(targetGB: gb)
                        }
                    }
                }
            }

            CuipiGroup(padding: 12) {
                VStack(spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("低空间自动清除")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(p.ink)
                            Text(String(format: "低于 %.0f GB 自动触发", appState.autoDaemon.config.thresholdGB))
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(p.mute)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { appState.autoDaemon.config.enabled },
                            set: { val in
                                appState.setAutoCleanEnabled(val)
                            }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    }

                    CuipiDashedDivider()

                    HStack(spacing: 6) {
                        ForEach([20.0, 50.0, 80.0, 100.0], id: \.self) { preset in
                            let active = appState.autoDaemon.config.thresholdGB == preset
                            Button {
                                appState.autoDaemon.config.thresholdGB = preset
                            } label: {
                                Text("\(Int(preset))G")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(active ? p.primary : p.chipInk)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 28)
                                    .background(Capsule().fill(active ? p.primarySoft : p.chip))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                CuipiPillButton(title: "打开主界面", icon: "macwindow", kind: .cta, height: 34, fullWidth: true, action: onOpenMain)
                CuipiPillButton(title: "退出", kind: .neutral, height: 34) {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(16)
        .frame(width: 326)
        .background(p.page)
    }

    private func miniMetric(title: String, value: String, ratio: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.mute)
                Spacer()
                Text(value)
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.chip)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * min(1.0, max(0.0, ratio))))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }
}
