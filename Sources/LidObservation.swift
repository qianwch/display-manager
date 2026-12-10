import Foundation
import IOKit

/// 注册、回调和销毁均在主线程，在本应用停用内建屏期间监听开合盖。
final class LidObservation {
    private let port: IONotificationPortRef
    private var notification: io_object_t = 0
    private let didChange: () -> Void

    init?(_ didChange: @escaping () -> Void) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        self.port = port
        self.didChange = didChange
        guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else { return nil }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }

        let result = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { context, _, message, _ in
            guard message == lidStateChangeMessage, let context else { return }
            Unmanaged<LidObservation>.fromOpaque(context).takeUnretainedValue().didChange()
        }, Unmanaged.passUnretained(self).toOpaque(), &notification)
        guard result == KERN_SUCCESS else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        IONotificationPortDestroy(port)
    }
}
