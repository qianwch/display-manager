import Foundation
import CoreGraphics

struct LayoutScreen: Equatable {
    let id: UInt32
    let name: String
    let isPhysical: Bool
    let origin: CGPoint
    let mirrorSource: UInt32?
}

enum DesktopMode: String {
    case single = "单屏"
    case mirrored = "镜像模式"
    case extended = "扩展模式"
    case mixed = "部分镜像"
}

enum LayoutAction: Equatable {
    case mirror
    case extend
    case makeMain(UInt32)
}

enum LayoutChange: Equatable {
    case mirror(display: UInt32, source: UInt32?)
    case origin(display: UInt32, x: Int32, y: Int32)
}

struct DisplayLayout: Equatable {
    let screens: [LayoutScreen]
    let mainID: UInt32

    var physical: [LayoutScreen] { screens.filter(\.isPhysical) }
    var mainScreen: LayoutScreen? { screens.first { $0.id == mainID } }

    func label(for screen: LayoutScreen) -> String {
        physical.contains { $0.id != screen.id && $0.name == screen.name }
            ? "\(screen.name)（\(screen.id)）" : screen.name
    }

    var mode: DesktopMode {
        let devices = physical
        guard devices.count > 1 else { return .single }
        if devices.allSatisfy({ $0.mirrorSource == nil }) { return .extended }
        let sources = Set(devices.map { $0.mirrorSource ?? $0.id })
        return sources.count == 1 ? .mirrored : .mixed
    }

    func matches(_ action: LayoutAction) -> Bool {
        switch action {
        case .mirror: return mode == .mirrored
        case .extend: return mode == .extended
        case let .makeMain(id): return mode == .extended && id == mainID
        }
    }

    func changes(for action: LayoutAction) throws -> [LayoutChange] {
        let devices = physical
        guard devices.count >= 2 else { throw DisplayFailure("请先启用至少两台实体显示器。") }
        guard !matches(action) else { return [] }

        // 先计算最终镜像关系，再按解除、建立的顺序放入同一事务。
        var mirrors: [UInt32: UInt32] = [:]
        for screen in screens { mirrors[screen.id] = screen.mirrorSource }
        switch action {
        case .extend:
            for screen in devices { mirrors.removeValue(forKey: screen.id) }
        case .mirror:
            let source = devices.first { $0.id == mainID } ?? devices.first { $0.mirrorSource == nil } ?? devices[0]
            let physicalIDs = Set(devices.map(\.id))
            for screen in devices { mirrors[screen.id] = screen.id == source.id ? nil : source.id }
            // 已镜像某个实体屏的虚拟屏须跟随新源，不能创建多级镜像。
            for screen in screens where !screen.isPhysical {
                if let old = screen.mirrorSource, physicalIDs.contains(old) { mirrors[screen.id] = source.id }
            }
        case let .makeMain(id):
            guard mode == .extended else { throw DisplayFailure("请先切换到扩展模式，再设置主显示器。") }
            guard let target = devices.first(where: { $0.id == id }) else {
                throw DisplayFailure("选中的显示器已断开，请重新打开菜单。")
            }
            var origins: [LayoutChange] = [.origin(display: id, x: 0, y: 0)]
            for screen in screens where screen.id != id && screen.mirrorSource == nil {
                guard let x = Int32(exactly: screen.origin.x - target.origin.x),
                      let y = Int32(exactly: screen.origin.y - target.origin.y) else {
                    throw DisplayFailure("显示器坐标超出可设置范围。")
                }
                origins.append(.origin(display: screen.id, x: x, y: y))
            }
            return origins
        }
        var detach: [LayoutChange] = []
        var attach: [LayoutChange] = []
        for screen in screens where screen.mirrorSource != mirrors[screen.id] {
            if screen.mirrorSource != nil { detach.append(.mirror(display: screen.id, source: nil)) }
            if let source = mirrors[screen.id] { attach.append(.mirror(display: screen.id, source: source)) }
        }
        return detach + attach
    }
}
