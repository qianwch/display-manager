import Foundation

func testUnplugRecovery(_ check: (Bool, String) -> Void) throws {
    // 拔线之后只有 WindowServer 的占位屏，查询已经消失的 ID 会返回 -1。
    let missing: UInt32 = 0x00c0ffee
    let placeholderID: UInt32 = 32
    check(SystemDisplays.panelID(in: [placeholderID], lastKnown: missing) { _ in 0 } == missing,
          "只剩占位屏时保留已知内屏 ID 以便定向启用")
    check(SystemDisplays.panelID(in: [123, placeholderID], lastKnown: nil) { $0 == 123 ? -1 : 0 } == nil,
          "查询标志返回 -1 时不能把失效 ID 识别为内屏")
    check(SystemDisplays.panelID(in: [missing, placeholderID], lastKnown: missing) { $0 == missing ? -1 : 0 } == missing,
          "枚举和标志查询交错时保留刚刚确认的内屏")
    check(SystemDisplays.panelID(in: [missing, placeholderID], lastKnown: missing) { _ in 0 } == nil,
          "旧 ID 已经出现在其他设备上时不使用缓存")
    check(SystemDisplays.panelID(in: [placeholderID, 9], lastKnown: missing) { $0 == 9 ? 1 : 0 } == 9,
          "内屏重新枚举时优先使用系统确认的新 ID")
    check(SystemDisplays.isPlaceholder(vendor: 0x756e6b6e, model: 0x76697274),
          "WindowServer 无屏占位桌面即使没有虚拟标志也不是实体外屏")
    check(!SystemDisplays.isPlaceholder(vendor: 3299, model: 568),
          "连接 N24188 时保留真实外屏")
    let placeholder = LayoutScreen(id: 30, name: "", isPhysical: false, origin: .zero, mirrorSource: nil)
    for closeLid in [false, true] {
        let hardware = FakeDisplays()
        let controller = DisplayController(backend: hardware)
        let workingPanel = hardware.layout
        try controller.select(enabled: false, now: 0)
        hardware.online = false
        controller.reconcile(now: 1)
        hardware.external = false
        hardware.onlyPlaceholderDesktop = true
        hardware.layout = DisplayLayout(screens: [placeholder], mainID: placeholder.id)
        hardware.online = true
        if closeLid {
            hardware.lid = true
            controller.reconcile(now: 2, observesLidChanges: true)
            check(controller.ownsDisconnection && hardware.writes == [false], "合盖时内屏短暂在线也须继续等待")
            hardware.lid = false
        }
        controller.reconcile(now: 3)
        check(hardware.writes == [false, true] && controller.ownsDisconnection,
              "拔线后只剩占位桌面时恢复内屏（曾合盖：\(closeLid)）")
        controller.reconcile(now: 4)
        check(controller.pending == true, "内屏在线但不可绘制时继续确认恢复")
        hardware.layout = workingPanel
        hardware.onlyPlaceholderDesktop = false
        check(controller.reconcile(now: 5) == nil && !controller.ownsDisconnection,
              "确认内屏回到可用桌面才停止恢复")
    }

    let hardware = FakeDisplays()
    let controller = DisplayController(backend: hardware)
    try controller.select(enabled: false, now: 0)
    hardware.online = false
    controller.reconcile(now: 1)
    hardware.external = false
    hardware.onlyPlaceholderDesktop = true
    hardware.layout = DisplayLayout(screens: [placeholder], mainID: placeholder.id)
    hardware.panel = SystemDisplays.panelID(in: [placeholder.id], lastKnown: hardware.panel) { _ in 0 }
    controller.reconcile(now: 2)
    check(hardware.writes == [false, true] && hardware.savedConfigurationRestores == 0,
          "无实体桌面时优先单独启用已知内屏")
    controller.reconcile(now: 7)
    controller.reconcile(now: 8)
    check(hardware.savedConfigurationRestores == 1 && controller.ownsDisconnection,
          "定向启用未生效且仍只有占位桌面时回到系统保存的配置")
    hardware.panel = nil
    hardware.lid = true
    controller.reconcile(now: 20, observesLidChanges: true)
    check(hardware.savedConfigurationRestores == 1, "合盖时不回滚桌面")
    hardware.lid = false
    hardware.onlyPlaceholderDesktop = false
    controller.reconcile(now: 21)
    check(hardware.savedConfigurationRestores == 1, "独立虚拟桌面不是系统无屏占位桌面")
    hardware.onlyPlaceholderDesktop = true
    controller.reconcile(now: 50)
    check(hardware.savedConfigurationRestores == 2, "内屏 ID 已不可用时仍能请求恢复")
}
