#if DEBUG
import AppKit
import AppLabCapture

enum AppLabDiagnostics {
    static func capture(_ window: NSWindow, options: CGWindowImageOption = .boundsIgnoreFraming) -> CGImage? {
        CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), options)
    }

    static func capture(_ windows: ReversedCollection<[NSWindow]>, bounds: CGRect) -> CGImage? {
        AppLabCaptureWindows(bounds, windows.map { NSNumber(value: CGWindowID($0.windowNumber)) })
    }

    static func ledgerFootprintPeak() -> Int64 {
        typealias TaskInfo = task_vm_info_data_t
        let wordSize = MemoryLayout<integer_t>.size
        guard let offset = MemoryLayout<TaskInfo>.offset(of: \.ledger_phys_footprint_peak) else { return 0 }
        let index = offset / wordSize
        var count = mach_msg_type_number_t(MemoryLayout<TaskInfo>.size / wordSize)
        var words = [integer_t](repeating: 0, count: Int(count))
        guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS, Int(count) > index + 1 else { return 0 }
        let low = UInt64(UInt32(bitPattern: words[index]))
        let high = UInt64(UInt32(bitPattern: words[index + 1])) << 32
        return Int64(bitPattern: high | low)
    }

    static func isLocalIPv6(_ address: in6_addr) -> Bool {
        let bytes = address.__u6_addr.__u6_addr8
        let firstTenAreZero = bytes.0 == 0 && bytes.1 == 0 && bytes.2 == 0 && bytes.3 == 0 && bytes.4 == 0
            && bytes.5 == 0 && bytes.6 == 0 && bytes.7 == 0 && bytes.8 == 0 && bytes.9 == 0
        return firstTenAreZero && (
            (bytes.10 == 0 && bytes.11 == 0 && bytes.12 == 0 && bytes.13 == 0 && bytes.14 == 0 && bytes.15 <= 1)
                || (bytes.10 == 0xff && bytes.11 == 0xff && bytes.12 == 127)
        )
    }
}
#endif
