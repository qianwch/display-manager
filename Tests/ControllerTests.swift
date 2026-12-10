import Foundation

final class FakeDisplays: DisplayBackend {
    var online = true
    var lid: Bool? = false
    var external = true
    var awake = true
    var failRead = false
    var failWrite = false
    var onlyPlaceholderDesktop = false
    var savedConfigurationRestores = 0
    var panel: UInt32? = 10
    var writes: [Bool] = []
    var reads = 0
    var layout = DisplayLayout(screens: [
        LayoutScreen(id: 10, name: "内建屏", isPhysical: true, origin: .zero, mirrorSource: nil)
    ], mainID: 10)
    var layoutWrites: [[LayoutChange]] = []

    func read() throws -> DisplayState {
        reads += 1
        if failRead { throw DisplayFailure("模拟读取失败") }
        return DisplayState(panel: panel, panelOnline: online, lidClosed: lid,
                            connectedExternals: external ? ["测试外屏"] : [],
                            usableExternals: external && awake ? ["测试外屏"] : [],
                            onlyPlaceholderDesktop: onlyPlaceholderDesktop, layout: layout)
    }

    func setPanel(_ id: UInt32, enabled: Bool) throws {
        precondition(id == 10)
        if failWrite { throw DisplayFailure("模拟提交失败") }
        writes.append(enabled)
    }

    func applyLayout(_ changes: [LayoutChange]) throws {
        if failWrite { throw DisplayFailure("模拟布局提交失败") }
        layoutWrites.append(changes)
    }

    func restoreSavedConfigurationIfHeadless() {
        precondition(lid == false && !external && onlyPlaceholderDesktop)
        savedConfigurationRestores += 1
    }
}

@main enum ControllerTests {
    static func main() throws {
        let display = FakeDisplays()
        let controller = DisplayController(backend: display)
        func check(_ value: Bool, _ label: String) {
            if !value { fatalError(label) }
            print("通过　" + label)
        }
        func rejectsDisable() -> Bool {
            do { try controller.select(enabled: false, now: 0); return false }
            catch { return true }
        }
        check(controller.reconcile(now: 0) == nil && display.reads == 0, "普通空闲状态无需读取硬件或设置定时器")
        check(display.writes.isEmpty, "接入外屏时保持手动切换")
        display.external = false
        check(rejectsDisable(), "禁止关闭唯一屏幕")
        display.external = true
        display.awake = false
        check(rejectsDisable(), "熄屏的外屏不能作为切换目标")
        display.awake = true
        display.lid = true
        check(rejectsDisable(), "合盖时不切换")
        display.lid = nil
        check(rejectsDisable(), "未知开盖状态不切换")
        display.lid = false
        display.failWrite = true
        check(rejectsDisable() && !controller.ownsDisconnection, "事务失败不接管恢复")
        display.failWrite = false
        try controller.select(enabled: false, now: 0)
        check(controller.reconcile(now: 1) == 4, "切换尚未生效时只安排截止时间复查")
        check(rejectsDisable() && display.writes == [false], "避免重复提交正在进行的切换")
        display.online = false
        check(controller.reconcile(now: 1) == nil, "稳定仅外屏模式无需定时复查")
        display.awake = false
        check(controller.reconcile(now: 2) == nil, "已连接的外屏休眠时无需轮询")
        check(display.writes == [false] && controller.ownsDisconnection, "已连接的外屏睡眠时保留选择")
        display.external = false
        display.lid = true
        check(controller.reconcile(now: 3) == 3, "无法订阅开盖消息时保留定时复查")
        check(controller.reconcile(now: 3, observesLidChanges: true) == nil, "合盖拔线后等待开盖消息，取消定时复查")
        check(display.writes == [false], "合盖拔线后等待开盖")
        display.lid = nil
        check(controller.reconcile(now: 3, observesLidChanges: true) == 3,
              "盖子状态读取失败时复查")
        display.lid = false
        display.failWrite = true
        check(controller.reconcile(now: 4) == 6, "收到开盖消息后尝试恢复，提交失败则安排重试")
        check(controller.ownsDisconnection && controller.message != nil, "恢复提交失败后继续监测")
        display.failWrite = false
        let readsBeforeRestore = display.reads
        check(controller.reconcile(now: 11) == 5 && display.reads == readsBeforeRestore + 1,
              "一次读取即可提交自动恢复并安排超时检查")
        check(display.writes == [false, true], "最后一个外屏断开后恢复内建屏")
        display.online = true
        check(controller.reconcile(now: 12) == nil, "恢复完成后取消定时复查")
        check(controller.pending == nil && !controller.ownsDisconnection, "确认内建屏上线后结束恢复")
        display.online = false
        controller.reconcile(now: 20)
        check(display.writes == [false, true], "不接管其他程序已停用的内建屏")
        try controller.select(enabled: true, now: 21)
        display.online = true
        controller.reconcile(now: 22)
        check(controller.pending == nil && display.writes.last == true, "可主动恢复已停用的内建屏")
        display.external = true
        display.awake = true
        try controller.select(enabled: false, now: 30)
        controller.reconcile(now: 36)
        check(controller.message != nil && !controller.ownsDisconnection, "系统接受请求但未切换时报告超时")
        try controller.select(enabled: false, now: 40)
        display.online = false
        controller.reconcile(now: 41)
        display.failRead = true
        let firstRetry = controller.reconcile(now: 42)
        check(controller.reconcile(now: 44) == 4, "连续通知沿用原重试时间")
        let secondRetry = controller.reconcile(now: 48)
        check(firstRetry == 6 && secondRetry == 12, "连续读取失败时逐步延长重试间隔")
        display.failRead = false
        check(controller.reconcile(now: 60) == nil, "读回稳定外屏状态后停止重试")
        try testUnplugRecovery(check)
        try testLayouts(check)
    }
}
