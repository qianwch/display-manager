import Foundation

func testLayouts(_ check: (Bool, String) -> Void) throws {
    func screen(_ id: UInt32, x: Int = 0, y: Int = 0, mirror: UInt32? = nil, physical: Bool = true) -> LayoutScreen {
        LayoutScreen(id: id, name: id == 10 ? "内建屏" : "外接屏", isPhysical: physical,
                     origin: CGPoint(x: x, y: y), mirrorSource: mirror)
    }
    let panel = screen(10)
    let external = screen(20, x: -1920, y: 120)
    let third = screen(30, x: 1440, y: -80)
    let virtual = screen(40, x: 1440, y: 1000, physical: false)
    let extended = DisplayLayout(screens: [panel, external, third, virtual], mainID: 10)
    let mirrorChanges = try extended.changes(for: .mirror)
    check(mirrorChanges == [.mirror(display: 20, source: 10), .mirror(display: 30, source: 10)],
          "所有实体屏镜像当前主屏，独立虚拟屏保留")
    let moved = try extended.changes(for: .makeMain(20))
    check(moved == [.origin(display: 20, x: 0, y: 0), .origin(display: 10, x: 1920, y: -120),
                    .origin(display: 30, x: 3360, y: -200), .origin(display: 40, x: 3360, y: 880)],
          "更换主屏保留负坐标、纵向错位和其他桌面的相对位置")
    let mirrored = DisplayLayout(screens: [panel, screen(20, mirror: 10), screen(30, mirror: 10), virtual], mainID: 10)
    check(mirrored.mode == .mirrored && extended.mode == .extended, "区分完整镜像与扩展")
    check(try mirrored.changes(for: .extend) == [.mirror(display: 20, source: nil), .mirror(display: 30, source: nil)],
          "解除所有实体镜像后恢复扩展")
    let mixed = DisplayLayout(screens: [panel, external, screen(30, mirror: 20), screen(40, mirror: 20, physical: false)], mainID: 10)
    check(mixed.mode == .mixed, "识别部分镜像")
    let normalized = try mixed.changes(for: .mirror)
    check(normalized == [.mirror(display: 30, source: nil), .mirror(display: 40, source: nil),
                         .mirror(display: 20, source: 10), .mirror(display: 30, source: 10), .mirror(display: 40, source: 10)],
          "合并现有镜像组时避免镜像链")
    check(extended.label(for: external) != extended.label(for: third), "菜单区分同名显示器")
    let single = DisplayLayout(screens: [external], mainID: 20)
    check(single.mode == .single, "单个外屏不会被标记为扩展")
    for layout in [single, mirrored, mixed] {
        let rejected = layout.physical.allSatisfy { screen in
            let request = LayoutAction.makeMain(screen.id)
            return !layout.matches(request) && (try? layout.changes(for: request)) == nil
        }
        check(rejected, "\(layout.mode.rawValue)拒绝主屏设置")
    }
    let twoExternals = DisplayLayout(screens: [external, third], mainID: 20)
    check(try twoExternals.changes(for: .mirror) == [.mirror(display: 30, source: 20)],
          "内建屏关闭时允许两台外屏独立切换模式")

    let hardware = FakeDisplays()
    let controller = DisplayController(backend: hardware)
    hardware.layout = extended
    try controller.select(.extend, from: extended, now: 0)
    check(hardware.layoutWrites.isEmpty && !controller.isBusy, "重复选择当前布局不提交事务")
    try controller.select(.mirror, from: extended, now: 1)
    check(hardware.layoutWrites == [mirrorChanges] && controller.isBusy, "菜单操作提交镜像并等待系统确认")
    hardware.layout = mirrored
    controller.reconcile(now: 2)
    check(!controller.isBusy && controller.message == nil, "读回实际镜像状态后结束切换")
    do { try controller.select(.makeMain(20), from: extended, now: 3); fatalError("使用了过期布局") }
    catch is DisplayFailure { check(hardware.layoutWrites.count == 1, "拒绝基于过期菜单更换主屏") }
    hardware.layout = extended
    try controller.select(.makeMain(20), from: extended, now: 4)
    check(controller.reconcile(now: 5) == 4, "切换主屏缺少完成通知时保留截止检查")
    check(controller.reconcile(now: 10) == nil, "布局切换超时后停止定时检查")
    check(!controller.isBusy && controller.message != nil, "主屏未更改时报告验证超时")
    hardware.layout = single
    hardware.online = false
    try controller.select(.mirror, from: single, now: 12)
    controller.reconcile(now: 13)
    check(controller.isBusy && hardware.writes == [true] && hardware.layoutWrites.count == 2,
          "仅用外屏时先启用内建屏并等待双屏")
    hardware.online = true
    hardware.layout = DisplayLayout(screens: [panel, external], mainID: 20)
    controller.reconcile(now: 14)
    check(hardware.layoutWrites.last == [.mirror(display: 10, source: 20)], "外屏作为主屏时由内建屏镜像外屏")
    hardware.layout = DisplayLayout(screens: [screen(10, mirror: 20), external], mainID: 20)
    controller.reconcile(now: 15)
    check(!controller.isBusy && controller.message == nil, "确认单外屏到双屏镜像完成")
    hardware.online = false
    hardware.layout = single
    try controller.select(.extend, from: single, now: 16)
    hardware.online = true
    hardware.layout = DisplayLayout(screens: [panel, third], mainID: 30)
    controller.reconcile(now: 25)
    check(hardware.layoutWrites.count == 3 && !controller.isBusy && controller.message != nil,
          "等待内建屏时更换外屏不会修改新设备")
}
