#if os(Windows)
import Foundation
import WinSDK

public enum HelperProcesses {
    public typealias ID = DWORD

    public static func running(_ name: String) -> [ID] {
        var found: [ID] = [], entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        snapshot(TH32CS_SNAPPROCESS) { list in
            var isFound = Process32FirstW(list, &entry)
            while isFound {
                let program = String(decoding: Mirror(reflecting: entry.szExeFile).children.compactMap { $0.value as? WCHAR }.prefix { $0 != 0 }, as: UTF16.self)
                if entry.th32ParentProcessID == GetCurrentProcessId(), program == name + ".exe" { found.append(entry.th32ProcessID) }
                isFound = Process32NextW(list, &entry)
            }
        }
        return found
    }

    public static func stop(_ process: ID) -> Bool { change(process) { SuspendThread($0) } }
    public static func resume(_ process: ID) -> Bool { change(process) { ResumeThread($0) } }

    public static func end(_ process: ID) -> Bool {
        guard let handle = OpenProcess(DWORD(PROCESS_TERMINATE), false, process) else { return false }
        defer { CloseHandle(handle) }
        return TerminateProcess(handle, 1)
    }

    public static func peakMemory(_ process: ID) -> Int? {
        guard let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, process) else { return nil }
        defer { CloseHandle(handle) }
        var used = PROCESS_MEMORY_COUNTERS()
        return K32GetProcessMemoryInfo(handle, &used, DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)) ? Int(used.PeakWorkingSetSize) : nil
    }

    private static func change(_ process: ID, _ action: (HANDLE) -> DWORD) -> Bool {
        var changed: [Bool] = [], entry = THREADENTRY32()
        entry.dwSize = DWORD(MemoryLayout<THREADENTRY32>.size)
        snapshot(TH32CS_SNAPTHREAD) { list in
            var isFound = Thread32First(list, &entry)
            while isFound {
                if entry.th32OwnerProcessID == process, let thread = OpenThread(DWORD(THREAD_SUSPEND_RESUME), false, entry.th32ThreadID) {
                    changed.append(action(thread) != DWORD.max)
                    CloseHandle(thread)
                }
                isFound = Thread32Next(list, &entry)
            }
        }
        return !changed.isEmpty && !changed.contains(false)
    }

    private static func snapshot(_ kind: Int32, _ read: (HANDLE) -> Void) {
        guard let list = CreateToolhelp32Snapshot(DWORD(kind), 0), list != INVALID_HANDLE_VALUE else { return }
        read(list)
        CloseHandle(list)
    }
}
#elseif os(Linux)
import Foundation
#if canImport(Glibc)
import Glibc
#else
import Musl
#endif

public enum HelperProcesses {
    public typealias ID = pid_t

    public static func running(_ name: String) -> [ID] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        let children = tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { ID($0) } }
        return children.filter { (try? String(contentsOfFile: "/proc/\($0)/comm", encoding: .utf8)) == String(name.prefix(15)) + "\n" }
    }

    public static func stop(_ process: ID) -> Bool {
        guard kill(process, SIGSTOP) == 0 else { return false }
        let limit = Date(timeIntervalSinceNow: 30)
        while (try? status("\(process)"))?["State"]?.hasPrefix("T") != true {
            guard Date() < limit else { return false }
            Thread.sleep(forTimeInterval: 0.002)
        }
        return true
    }

    public static func resume(_ process: ID) -> Bool { kill(process, SIGCONT) == 0 }
    public static func end(_ process: ID) -> Bool { kill(process, SIGKILL) == 0 }

    public static func peakMemory(_ process: ID) -> Int? {
        (try? status("\(process)"))?["VmHWM"]?.split(separator: " ").first.flatMap { Int($0) }.map { $0 * 1024 }
    }

    public static func status(_ process: String) throws -> [String: String] {
        let lines = try String(contentsOfFile: "/proc/\(process)/status", encoding: .utf8).split(separator: "\n").map { $0.split(separator: ":", maxSplits: 1) }
        return Dictionary(lines.filter { $0.count == 2 }.map { (String($0[0]), $0[1].trimmingCharacters(in: .whitespaces)) }, uniquingKeysWith: { first, _ in first })
    }
}
#endif
