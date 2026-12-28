import Foundation
#if os(Windows)
import WinSDK

public enum WindowsStartImages {
    public static func prefetch() {
        let thread = Thread {
            let window = "loom_gpui.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
            var ranges = [GetModuleHandleW(nil), window].compactMap { $0 }.compactMap { image -> WIN32_MEMORY_RANGE_ENTRY? in
                var info = MODULEINFO()
                guard K32GetModuleInformation(GetCurrentProcess(), image, &info, DWORD(MemoryLayout<MODULEINFO>.size)) else { return nil }
                return WIN32_MEMORY_RANGE_ENTRY(VirtualAddress: info.lpBaseOfDll, NumberOfBytes: SIZE_T(info.SizeOfImage))
            }
            _ = PrefetchVirtualMemory(GetCurrentProcess(), ULONG_PTR(ranges.count), &ranges, 0)
        }
        thread.name = "start-images"
        thread.start()
    }
}
#endif
