import AppKit
import Sparkle

final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private lazy var hardware = Result { try SystemDisplays() }
    private var controller: DisplayController?
    private var lidObservation: LidObservation?
    private var timer: Timer?
    private var refreshQueued = false
    private let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var displayedLayout: DisplayLayout?
    private let updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        let image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "显示器切换")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "显示器切换"
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        updates.startUpdater()
        NotificationCenter.default.addObserver(self, selector: #selector(displayStateChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayStateChanged), name: event, object: nil)
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @objc private func displayStateChanged() {
        guard !refreshQueued, let controller, controller.isBusy || controller.ownsDisconnection else { return }
        refreshQueued = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            self?.refreshQueued = false
            self?.refresh()
        }
    }

    @objc private func refresh() {
        timer?.invalidate()
        timer = nil
        guard let controller else { return }
        var waitingForLid = false
        let delay = controller.reconcile(now: now) {
            waitingForLid = true
            if lidObservation == nil {
                lidObservation = LidObservation { [weak self] in self?.displayStateChanged() }
                // 注册后再核对一次，覆盖读取合盖状态与订阅之间发生的开盖。
                if lidObservation != nil { displayStateChanged() }
            }
            return lidObservation != nil
        }
        if !waitingForLid { lidObservation = nil }
        guard let delay else { return }
        let next = Timer(timeInterval: delay, target: self, selector: #selector(refresh), userInfo: nil, repeats: false)
        next.tolerance = min(1, delay * 0.1)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        var state: DisplayState?
        var detail = controller?.message
        do {
            let backend = try hardware.get()
            if controller == nil { controller = DisplayController(backend: backend) }
            state = try backend.read()
        } catch { detail = error.localizedDescription }
        let busy = controller?.isBusy == true
        displayedLayout = state?.layout
        add(busy ? "正在切换显示器…" : state?.description ?? "无法读取显示器", enabled: false)
        if let detail { add(detail, enabled: false) }
        if let state, !state.connectedExternals.isEmpty {
            add(state.connectedExternals.joined(separator: "、"), enabled: false)
            menu.addItem(.separator())
            addDisplayControls(for: state, busy: busy)
        }
        menu.addItem(.separator())
        let updateItem = add("检查更新…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                             enabled: updates.updater.canCheckForUpdates)
        updateItem.target = updates
        add("退出显示器切换", action: #selector(quit), enabled: true, key: "q")
    }

    private func addDisplayControls(for state: DisplayState, busy: Bool) {
        add("仅使用外接屏", action: #selector(externalOnly), enabled: !busy && state.canDisable)
        add("恢复内建屏", action: #selector(restore), enabled: !busy && state.canEnable)
        menu.addItem(.separator())
        let layout = state.layout
        let mode = layout.mode
        let canSelectMode = !busy && (mode != .single || state.canRestoreForLayout)
        let mirror = add("镜像模式", action: #selector(mirrorDisplays), enabled: canSelectMode)
        mirror.state = mode == .mirrored ? .on : .off
        let extend = add("扩展模式", action: #selector(extendDisplays), enabled: canSelectMode)
        extend.state = mode == .extended ? .on : .off
        if mode == .mixed { add("当前为部分镜像", enabled: false) }
        if mode == .extended {
            let main = add("主显示器", enabled: !busy)
            let choices = NSMenu()
            choices.autoenablesItems = false
            for screen in layout.physical {
                let choice = NSMenuItem(title: layout.label(for: screen), action: #selector(chooseMain(_:)), keyEquivalent: "")
                choice.target = self
                choice.tag = Int(screen.id)
                choice.state = layout.mainID == screen.id ? .on : .off
                choice.isEnabled = !busy
                choices.addItem(choice)
            }
            main.submenu = choices
        }
    }

    @discardableResult
    private func add(_ title: String, action: Selector? = nil, enabled: Bool, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
        return item
    }

    @objc private func externalOnly() { select(enabled: false) }
    @objc private func restore() { select(enabled: true) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func mirrorDisplays() { applyLayout(.mirror) }
    @objc private func extendDisplays() { applyLayout(.extend) }
    @objc private func chooseMain(_ sender: NSMenuItem) { applyLayout(.makeMain(UInt32(sender.tag))) }

    private func applyLayout(_ action: LayoutAction) {
        guard let displayedLayout else { return }
        performChange { try controller?.select(action, from: displayedLayout, now: now) }
    }

    private func select(enabled: Bool) {
        performChange { try controller?.select(enabled: enabled, now: now) }
    }

    private func performChange(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法切换显示器"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
        refresh()
    }
}

if CommandLine.arguments.contains("--status") {
    do {
        let state = try SystemDisplays().read()
        print("当前状态　\(state.description)")
        print("内建屏　　\(state.panel.map(String.init) ?? "未识别")")
        print("实体外屏　\(state.connectedExternals.joined(separator: "、"))")
        print("仅用外屏　\(state.canDisable ? "可切换" : "不可切换")")
        print("恢复内屏　\(state.canEnable ? "可切换" : "不可切换")")
        print("桌面模式　\(state.layout.mode.rawValue)")
        print("主显示器　\(state.layout.mainScreen.map { state.layout.label(for: $0) } ?? "未识别")")
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
} else {
    let app = NSApplication.shared
    let delegate = MenuApp()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
