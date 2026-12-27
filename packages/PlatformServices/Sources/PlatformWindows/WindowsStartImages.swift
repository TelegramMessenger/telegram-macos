import Foundation
#if os(Windows)
import WinSDK

public enum WindowsStartImages {
    public static func prefetch() {
        let thread = Thread {
            let window = "loom_gpui.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
            var ranges = [GetModuleHandleW(nil), window].compactMap { $0 }.map { image -> WIN32_MEMORY_RANGE_ENTRY in
                let base = UnsafeMutableRawPointer(image)
                let header = Int(base.load(fromByteOffset: 0x3C, as: Int32.self))
                let size = base.load(fromByteOffset: header + 0x50, as: UInt32.self)
                return WIN32_MEMORY_RANGE_ENTRY(VirtualAddress: base, NumberOfBytes: SIZE_T(size))
            }
            _ = PrefetchVirtualMemory(GetCurrentProcess(), ULONG_PTR(ranges.count), &ranges, 0)
        }
        thread.name = "start-images"
        thread.start()
    }
}
#endif
