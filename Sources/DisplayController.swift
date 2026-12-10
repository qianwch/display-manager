import Foundation
import OSLog

struct DisplayState {
    let panel: UInt32?
    let panelOnline: Bool
    let lidClosed: Bool?
    let connectedExternals: [String]
    let usableExternals: [String]
    let onlyPlaceholderDesktop: Bool
    let layout: DisplayLayout

    // 在线的面板在合盖、睡眠或重建桌面时仍可能不可用。
    var panelUsable: Bool {
        panelOnline && layout.screens.contains { $0.isPhysical && $0.id == panel }
    }

    var canDisable: Bool {
        panel != nil && panelOnline && lidClosed == false && !usableExternals.isEmpty
    }

    var canEnable: Bool {
        panel != nil && lidClosed == false && (!panelOnline || (connectedExternals.isEmpty && !panelUsable))
    }

    var canRestoreForLayout: Bool {
        canEnable && layout.physical.count == 1 && !usableExternals.isEmpty
    }

    var description: String {
        if lidClosed == true { return "笔记本已合盖" }
        if lidClosed == nil { return "无法读取开盖状态" }
        if onlyPlaceholderDesktop { return "当前只有系统占位桌面" }
        if panel == nil { return "未识别到内建屏" }
        if panelOnline && !panelUsable { return "内建屏在线，尚未进入可用桌面" }
        if panelOnline { return usableExternals.isEmpty ? "正在使用内建屏" : "内建屏与外接屏均已启用" }
        return usableExternals.isEmpty ? "内建屏已停用" : "仅使用外接屏"
    }
}

struct DisplayFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

protocol DisplayBackend {
    func read() throws -> DisplayState
    func setPanel(_ id: UInt32, enabled: Bool) throws
    func restoreSavedConfigurationIfHeadless() throws
    func applyLayout(_ changes: [LayoutChange]) throws
}

/// 所有调用都由主线程串行执行。系统通知与定时检查共用同一套状态转换。
final class DisplayController {
    private enum LayoutRequest {
        case waitingForPanel(LayoutAction, external: UInt32)
        case applying(LayoutAction)
    }
    private let backend: DisplayBackend
    private let log = Logger(subsystem: "local.display-manager.menubar", category: "recovery")
    private(set) var ownsDisconnection = false
    private(set) var pending: Bool?
    private var pendingLayout: LayoutRequest?
    var isBusy: Bool { pending != nil || pendingLayout != nil }
    private var deadline: TimeInterval = 0
    private var nextRecovery: TimeInterval = 0
    private var recoveryInterval: TimeInterval = 6
    private var lastRecoveryPanel: UInt32?
    private(set) var message: String?

    init(backend: DisplayBackend) { self.backend = backend }

    func select(enabled: Bool, now: TimeInterval) throws {
        guard !isBusy else { throw DisplayFailure("正在切换显示器，请稍候。") }
        try setPanel(enabled: enabled, from: backend.read(), now: now)
    }

    private func setPanel(enabled: Bool, from state: DisplayState, now: TimeInterval) throws {
        guard let id = state.panel, enabled ? state.canEnable : state.canDisable else {
            throw DisplayFailure(enabled ? "请打开笔记本并确认系统可以识别内建屏。" : "请打开笔记本，并确认至少一台实体外接屏已经亮起。")
        }
        try backend.setPanel(id, enabled: enabled)
        log.notice("已提交内建屏切换，ID \(id, privacy: .public)，启用 \(enabled, privacy: .public)")
        if !enabled { ownsDisconnection = true }
        pending = enabled
        deadline = now + 5
        message = nil
    }

    func select(_ action: LayoutAction, from displayedLayout: DisplayLayout, now: TimeInterval) throws {
        guard !isBusy else { throw DisplayFailure("正在切换显示器，请稍候。") }
        let state = try backend.read()
        let layout = state.layout
        guard layout == displayedLayout else { throw DisplayFailure("显示器配置已变化，请重新打开菜单。") }
        if (action == .mirror || action == .extend), state.canRestoreForLayout,
           let id = state.panel, let external = layout.physical.first {
            try backend.setPanel(id, enabled: true)
            pendingLayout = .waitingForPanel(action, external: external.id)
            deadline = now + 8
            message = nil
            return
        }
        try beginLayout(action, layout: layout, now: now)
    }

    private func beginLayout(_ action: LayoutAction, layout: DisplayLayout, now: TimeInterval) throws {
        let changes = try layout.changes(for: action)
        pendingLayout = nil
        message = nil
        guard !changes.isEmpty else { return }
        try backend.applyLayout(changes)
        pendingLayout = .applying(action)
        deadline = now + 5
    }

    private func checkLayout(_ request: LayoutRequest, state: DisplayState, now: TimeInterval) {
        let layout = state.layout
        switch request {
        case let .waitingForPanel(action, external):
            let participants = Set(layout.physical.map(\.id))
            if let panel = state.panel, state.panelOnline, participants == [external, panel] {
                do { try beginLayout(action, layout: layout, now: now) }
                catch {
                    pendingLayout = nil
                    message = "内建屏已恢复。\(error.localizedDescription)"
                }
            } else if now >= deadline {
                pendingLayout = nil
                message = "未能同时识别原外接屏和内建屏，请检查连接后重试。"
            }
        case let .applying(target):
            if layout.matches(target) {
                pendingLayout = nil
                message = nil
            } else if layout.physical.count < 2 || now >= deadline {
                pendingLayout = nil
                message = "系统未应用所选显示器配置，请检查连接后重试。"
            }
        }
    }

    private func postponeRecovery(now: TimeInterval) {
        guard now >= nextRecovery else { return }
        nextRecovery = now + recoveryInterval
        recoveryInterval = min(60, recoveryInterval * 2)
    }

    /// 返回距离下次必要检查的秒数。稳定状态只等待系统通知。
    @discardableResult
    func reconcile(now: TimeInterval, observesLidChanges: Bool = false) -> TimeInterval? {
        guard ownsDisconnection || isBusy else { return nil }
        do {
            let state = try backend.read()
            if let request = pendingLayout { checkLayout(request, state: state, now: now) }
            let panelRestored = state.lidClosed == false && state.panelUsable
            if let target = pending {
                if target ? panelRestored : !state.panelOnline {
                    pending = nil
                    message = nil
                } else if now >= deadline {
                    pending = nil
                    message = target ? "系统尚未恢复内建屏，可再次点击恢复。" : "内建屏仍在线，请重新切换。"
                }
            }
            if ownsDisconnection && panelRestored && pending != false {
                log.notice("内建屏已进入可用桌面，结束自动恢复")
                ownsDisconnection = false
            }
            if !ownsDisconnection || !state.connectedExternals.isEmpty {
                nextRecovery = 0
                recoveryInterval = 6
                lastRecoveryPanel = nil
            } else if !isBusy {
                if state.lidClosed == true && observesLidChanges { return nil }
                guard state.lidClosed == false else { return 3 }
                guard now >= nextRecovery else { return nextRecovery - now }
                postponeRecovery(now: now)
                if state.onlyPlaceholderDesktop && (state.panel == nil || state.panel == lastRecoveryPanel) {
                    // 没有可寻址的内屏，或上次启用同一内屏后仍只有占位桌面。
                    log.notice("仅有系统占位桌面，请求恢复已保存的显示配置")
                    try backend.restoreSavedConfigurationIfHeadless()
                    lastRecoveryPanel = nil
                    pending = true
                    deadline = now + 5
                    message = nil
                } else {
                    log.notice("最后一台实体外屏已断开，尝试启用内建屏 ID \(String(describing: state.panel), privacy: .public)")
                    lastRecoveryPanel = state.panel
                    try setPanel(enabled: true, from: state, now: now)
                }
            }
        } catch {
            log.error("核对显示配置失败：\(error.localizedDescription, privacy: .public)")
            if now >= deadline {
                pending = nil
                pendingLayout = nil
            }
            message = error.localizedDescription
            if ownsDisconnection && !isBusy {
                postponeRecovery(now: now)
                return nextRecovery - now
            }
        }
        return isBusy ? max(0, deadline - now) : nil
    }
}
