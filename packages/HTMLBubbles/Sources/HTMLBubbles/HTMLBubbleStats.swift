import Foundation
import Darwin
import LoomCore
import WidgetSandbox

enum HTMLProcessUsage {
    static func appCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    static func appFootprint() -> UInt64 {
        let wordSize = MemoryLayout<integer_t>.size
        guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint) else {
            return 0
        }
        let index = offset / wordSize
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / wordSize)
        var words = [integer_t](repeating: 0, count: Int(count))
        guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS, Int(count) > index + 1 else {
            return 0
        }
        return UInt64(UInt32(bitPattern: words[index + 1])) << 32 | UInt64(UInt32(bitPattern: words[index]))
    }

    private static func seconds(_ time: timeval) -> Double {
        return Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }
}

final class HTMLBubbleStatsOverlay {
    static var isEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "HTMLBubbleLiveStats")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "HTMLBubbleLiveStats")
            NotificationCenter.default.post(name: HTMLBubbleStatsOverlay.didChangeNotification, object: nil)
        }
    }
    
    static func isEnabled(for state: HTMLBubbleState?) -> Bool {
        return isEnabled && (state?.showsStats ?? true)
    }

    static let didChangeNotification = Notification.Name("HTMLBubbleStatsOverlayDidChange")

    struct SourceSize {
        let total: Int
        let zlibTotal: Int
        let zlibImages: Int
    }

    static func sourceSize(_ html: String) -> SourceSize {
        let bytes = Array(html.utf8)
        var imageBytes: [UInt8] = []
        var index = 0
        let dataImage = Array("data:image/".utf8)
        let svgOpen = Array("<svg".utf8)
        let svgClose = Array("</svg>".utf8)
        func matches(_ pattern: [UInt8], at position: Int) -> Bool {
            guard position + pattern.count <= bytes.count else {
                return false
            }
            for offset in 0 ..< pattern.count {
                let byte = bytes[position + offset]
                let folded = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
                if folded != pattern[offset] {
                    return false
                }
            }
            return true
        }
        while index < bytes.count {
            if matches(dataImage, at: index) {
                var end = index + dataImage.count
                while end < bytes.count, !(bytes[end] == 0x22 || bytes[end] == 0x27 || bytes[end] == 0x29 || bytes[end] == 0x3C || bytes[end] == 0x20 || bytes[end] == 0x0A || bytes[end] == 0x0D || bytes[end] == 0x09) {
                    end += 1
                }
                imageBytes.append(contentsOf: bytes[index ..< end])
                index = end
            } else if matches(svgOpen, at: index), index + svgOpen.count < bytes.count, bytes[index + svgOpen.count] == 0x20 || bytes[index + svgOpen.count] == 0x3E || bytes[index + svgOpen.count] == 0x0A || bytes[index + svgOpen.count] == 0x09 {
                var end = index + svgOpen.count
                while end < bytes.count, !matches(svgClose, at: end) {
                    end += 1
                }
                end = min(bytes.count, end + svgClose.count)
                imageBytes.append(contentsOf: bytes[index ..< end])
                index = end
            } else {
                index += 1
            }
        }
        return SourceSize(total: bytes.count, zlibTotal: HTMLWidgetPayload.compressedSize(bytes), zlibImages: HTMLWidgetPayload.compressedSize(imageBytes))
    }

    static func reservedHeight(_ state: HTMLBubbleState) -> CGFloat {
        isEnabled(for: state) ? HTMLBubbleView.statsHeight : 0
    }

    private var cachedSize: (version: Int, size: SourceSize)?

    func reset() {
        cachedSize = nil
    }

    func sample(_ state: HTMLBubbleState) -> Value {
        let sandbox = state.twidgetSandboxStats
        let renderer = state.twidgetRendererStats
        let sourceSize: SourceSize
        if let cachedSize = cachedSize, cachedSize.version == state.contentVersion {
            sourceSize = cachedSize.size
        } else {
            sourceSize = HTMLBubbleStatsOverlay.sourceSize(state.source)
            cachedSize = (state.contentVersion, sourceSize)
        }
        return .record([
            "time": .double(ProcessInfo.processInfo.systemUptime),
            "cpu": .double(HTMLProcessUsage.appCPUSeconds()),
            "memory": .double(Double(HTMLProcessUsage.appFootprint())),
            "js": .double(sandbox?.jsMs ?? 0),
            "heap": sandbox.map { .int($0.memoryBytes) } ?? .null,
            "pool": .int(RendererPool.shared.count),
            "recycled": .int(RendererPool.shared.recycled),
            "render": renderer.map { .double($0.update + $0.draw) } ?? .null,
            "layers": .int(renderer?.composited ?? 0),
            "zlib": .int(sourceSize.zlibTotal),
            "raw": .int(sourceSize.total),
            "images": .int(sourceSize.zlibImages)
        ])
    }
}
