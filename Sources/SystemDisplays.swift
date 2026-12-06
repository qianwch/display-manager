import AppKit
import CoreGraphics
import IOKit

final class SystemDisplays: DisplayBackend {
    private typealias ListFn = @convention(c) (UInt32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?) -> CGError
    private typealias EnableFn = @convention(c) (CGDisplayConfigRef, UInt32, Bool) -> CGError
    private typealias InfoFn = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    private let list: ListFn
    private let configure: EnableFn
    private let info: InfoFn
    private var lastPanel: CGDirectDisplayID?

    init() throws {
        // 框架与进程同寿命，函数指针在整个运行期间有效。
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let core = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY),
              let listSymbol = dlsym(sky, "SLSGetDisplayList"),
              let enableSymbol = dlsym(sky, "SLSConfigureDisplayEnabled"),
              let infoSymbol = dlsym(core, "CoreDisplay_DisplayCreateInfoDictionary") else {
            throw DisplayFailure("此版本 macOS 缺少所需的显示器接口。")
        }
        list = unsafeBitCast(listSymbol, to: ListFn.self)
        configure = unsafeBitCast(enableSymbol, to: EnableFn.self)
        info = unsafeBitCast(infoSymbol, to: InfoFn.self)
    }

    private func allDisplayIDs() throws -> [UInt32] {
        var capacity: UInt32 = 8
        while capacity <= 4096 {
            var ids = [UInt32](repeating: 0, count: Int(capacity))
            var count: UInt32 = 0
            let result = list(capacity, &ids, &count)
            guard result == .success else { throw DisplayFailure("读取显示器列表失败（\(result.rawValue)）。") }
            if count < capacity { return Array(ids.prefix(Int(count))) }
            capacity *= 2
        }
        throw DisplayFailure("系统显示器列表过大，无法确认当前配置。")
    }

    private func lidClosed() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }

    func read() throws -> DisplayState {
        let ids = try allDisplayIDs()
        let panel: CGDirectDisplayID?
        if let current = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            lastPanel = current
            panel = current
        } else if let previous = lastPanel, !ids.contains(previous), CGDisplayIsOnline(previous) == 0 {
            // 软件断开后，部分系统会暂时将内建屏从完整列表移除。
            // 仅在旧 ID 离线且没有分配给其他设备时，用它请求重新启用。
            panel = previous
        } else {
            panel = nil
        }
        var connected: [String] = []
        var usable: [String] = []
        var screens: [LayoutScreen] = []
        for id in ids.sorted() where CGDisplayIsOnline(id) != 0 {
            let attributes = info(id)?.takeRetainedValue() as? [String: Any] ?? [:]
            if attributes["kCGDisplayIsDFR"] as? Bool == true { continue }
            let builtIn = id == panel
            let external = !builtIn && attributes["kCGDisplayIsVirtualDevice"] as? Bool == false
                && attributes["kCGDisplayIsAirPlay"] as? Bool == false
            let name = builtIn ? "内建显示器" : displayName(id: id, attributes: attributes)
            if external { connected.append(name) }
            var source = CGDisplayMirrorsDisplay(id)
            if source == 0 && CGDisplayIsInHWMirrorSet(id) != 0 {
                let primary = CGDisplayPrimaryDisplay(id)
                if primary != id { source = primary }
            }
            let visible = CGDisplayIsActive(id) != 0 || (source != 0 && CGDisplayIsActive(source) != 0)
            guard visible, CGDisplayIsAsleep(id) == 0 else { continue }
            if external { usable.append(name) }
            screens.append(LayoutScreen(id: id, name: name, isPhysical: builtIn || external,
                                        origin: CGDisplayBounds(id).origin, mirrorSource: source == 0 ? nil : source))
        }
        return DisplayState(panel: panel, panelOnline: panel.map { CGDisplayIsOnline($0) != 0 } ?? false,
                            lidClosed: lidClosed(), connectedExternals: connected, usableExternals: usable,
                            layout: DisplayLayout(screens: screens, mainID: CGMainDisplayID()))
    }

    private func displayName(id: UInt32, attributes: [String: Any]) -> String {
        let names = attributes["DisplayProductName"] as? [String: String]
        if let name = names?["zh_CN"] ?? names?["en_US"] ?? names?.values.first { return name }
        if let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }) { return screen.localizedName }
        return "外接显示器 \(id)"
    }

    func setPanel(_ id: UInt32, enabled: Bool) throws {
        try transaction { config in
            let result = configure(config, id, enabled)
            guard result == .success else { throw DisplayFailure("系统拒绝切换内建屏（\(result.rawValue)）。") }
        }
    }

    func applyLayout(_ changes: [LayoutChange]) throws {
        try transaction { config in
            for change in changes {
                let result: CGError
                switch change {
                case let .mirror(id, source):
                    result = CGConfigureDisplayMirrorOfDisplay(config, id, source ?? kCGNullDirectDisplay)
                case let .origin(id, x, y):
                    result = CGConfigureDisplayOrigin(config, id, x, y)
                }
                guard result == .success else { throw DisplayFailure("系统拒绝更改显示器布局（\(result.rawValue)）。") }
            }
        }
    }

    private func transaction(_ stage: (CGDisplayConfigRef) throws -> Void) throws {
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else { throw DisplayFailure("无法开始显示器配置（\(begin.rawValue)）。") }
        do {
            try stage(config)
        } catch {
            CGCancelDisplayConfiguration(config)
            throw error
        }
        // 零值对应 kCGConfigureForAppOnly，配置的有效期为本次应用运行。
        let commit = CGCompleteDisplayConfiguration(config, CGConfigureOption(rawValue: 0))
        guard commit == .success else { throw DisplayFailure("提交显示器配置失败（\(commit.rawValue)）。") }
    }
}
