import Foundation

final class FakeDisplays: DisplayBackend {
    var online = true
    var lid: Bool? = false
    var external = true
    var awake = true
    var failWrite = false
    var panel: UInt32? = 10
    var writes: [Bool] = []
    var layout = DisplayLayout(screens: [], mainID: 10)
    var layoutWrites: [[LayoutChange]] = []

    func read() -> DisplayState {
        DisplayState(panel: panel, panelOnline: online, lidClosed: lid,
                     connectedExternals: external ? ["测试外屏"] : [],
                     usableExternals: external && awake ? ["测试外屏"] : [], layout: layout)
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
        controller.reconcile(now: 0)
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
        check(rejectsDisable() && display.writes == [false], "避免重复提交正在进行的切换")
        display.online = false
        controller.reconcile(now: 1)
        display.awake = false
        controller.reconcile(now: 2)
        check(display.writes == [false] && controller.ownsDisconnection, "已连接的外屏睡眠时保留选择")
        display.external = false
        display.lid = true
        controller.reconcile(now: 3)
        check(display.writes == [false], "合盖拔线后等待开盖")
        display.lid = false
        display.failWrite = true
        controller.reconcile(now: 4)
        check(controller.ownsDisconnection && controller.message != nil, "恢复提交失败后继续监测")
        display.failWrite = false
        controller.reconcile(now: 11)
        check(display.writes == [false, true], "最后一个外屏断开后恢复内建屏")
        display.online = true
        controller.reconcile(now: 12)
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
        try testLayouts(check)
    }
}
