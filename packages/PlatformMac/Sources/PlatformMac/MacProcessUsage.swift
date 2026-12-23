import Darwin
import PlatformServices

final class MacProcessUsage: PlatformProcessUsage {
    var cpuSeconds: Double? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        return Self.seconds(usage.ru_utime) + Self.seconds(usage.ru_stime)
    }

    var memoryBytes: Int? {
        let wordSize = MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / wordSize)
        var words = [integer_t](repeating: 0, count: Int(count))
        guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint),
              task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS,
              case let index = offset / wordSize, index + 1 < min(words.count, Int(count)) else { return nil }
        return Int(UInt32(bitPattern: words[index + 1])) << 32 | Int(UInt32(bitPattern: words[index]))
    }

    private static func seconds(_ time: timeval) -> Double {
        Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000
    }
}
