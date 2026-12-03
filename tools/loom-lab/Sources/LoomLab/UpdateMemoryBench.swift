import AppKit
import LoomCompiler
import LoomCore
import LoomUI

enum UpdateMemoryBench {
    static func heap() -> (blocks: Int, bytes: Int) {
        var s = malloc_statistics_t()
        malloc_zone_statistics(nil, &s)
        return (Int(s.blocks_in_use), Int(s.size_in_use))
    }

    static func zones() -> String {
        var addresses: UnsafeMutablePointer<vm_address_t>?
        var count: UInt32 = 0
        guard malloc_get_all_zones(mach_task_self_, nil, &addresses, &count) == KERN_SUCCESS, let addresses else { return "" }
        var parts: [String] = []
        for i in 0..<Int(count) {
            guard let zone = UnsafeMutablePointer<malloc_zone_t>(bitPattern: UInt(addresses[i])) else { continue }
            var s = malloc_statistics_t()
            malloc_zone_statistics(zone, &s)
            let name = malloc_get_zone_name(zone).map { String(cString: $0) } ?? "?"
            parts.append("\(name)=\(s.blocks_in_use)/\(s.size_in_use)")
        }
        return parts.joined(separator: " ")
    }

    static var histogram: [Int: Int] = [:]
    static var samples: [Int: [UInt]] = [:]

    static func sizeHistogram() -> [Int: Int] {
        histogram = [:]
        samples = [:]
        var addresses: UnsafeMutablePointer<vm_address_t>?
        var count: UInt32 = 0
        guard malloc_get_all_zones(mach_task_self_, nil, &addresses, &count) == KERN_SUCCESS, let addresses else { return [:] }
        let zoneList = (0..<Int(count)).map { addresses[$0] }
        for z in zoneList {
            guard let zone = UnsafeMutablePointer<malloc_zone_t>(bitPattern: UInt(z)), let intro = zone.pointee.introspect, let enumerate = intro.pointee.enumerator else { continue }
            _ = enumerate(mach_task_self_, nil, UInt32(MALLOC_PTR_IN_USE_RANGE_TYPE), z, { _, address, size, out in
                out?.withMemoryRebound(to: vm_address_t.self, capacity: 1) { p in
                    p.pointee = vm_address_t(address)
                }
                return KERN_SUCCESS
            }, { _, _, _, ranges, n in
                guard let ranges else { return }
                for i in 0..<Int(n) {
                    let r = ranges[i]
                    UpdateMemoryBench.histogram[Int(r.size), default: 0] += 1
                    if UpdateMemoryBench.samples[Int(r.size), default: []].count < 4096 { UpdateMemoryBench.samples[Int(r.size), default: []].append(UInt(r.address)) }
                }
            })
        }
        return histogram
    }

    static let scenes: [(String, String)] = [
        ("nochange", """
        state n = 0
        on tick(dt) { if n < 0 { n = 1 } }
        Text("hello").frame(width: 200)
        """),
        ("slot", """
        state n = 0
        on tick(dt) { n += 1 }
        Text("hello").frame(width: 200)
        """),
        ("text", """
        state n = 0
        on tick(dt) { n += 1 }
        Text("\\(n)")
        """),
        ("text100", """
        state n = 0
        on tick(dt) { n += 1 }
        Text("\\(n % 100)")
        """),
        ("counter", """
        state n = 0
        on tick(dt) { n += 1 }
        Text("\\(n % 1000)").counter()
        """),
        ("listrow", """
        state rows = map(range(30), i => ["id": i, "v": 0])
        state n = 0
        on tick(dt) {
            n += 1
            rows[n % 30].v = n % 97
        }
        List { for r in rows key r.id { HStack { Text("row \\(r.id)"); Spacer(); Text("\\(r.v)") }.frame(height: 24) } }.frame(width: 300, height: 400)
        """),
        ("list8", """
        state n = 0
        on tick(dt) { n += 1 }
        VStack { Text("\\(n % 40)"); List { for i in range(8) key i { Text("row \\(i) \\((n + i) % 9)") } }.frame(height: 200) }
        """),
    ]

    static func run(_ args: [String]) {
        LoomView.framesIgnoreOcclusion = true
        let total = args.firstIndex(of: "--updates").flatMap { i in i + 1 < args.count ? Int(args[i + 1]) : nil } ?? 1_000_000
        let only = args.firstIndex(of: "--scene").flatMap { i in i + 1 < args.count ? args[i + 1] : nil }
        let snapshots = args.firstIndex(of: "--heap").flatMap { i in i + 1 < args.count ? args[i + 1] : nil }
        let drain = args.contains("--drain")
        var lastHistogram: [Int: Int] = [:]
        var lastSamples: [Int: Set<UInt>] = [:]
        var marks: [Int] = []
        var m = 1000
        while m <= total { marks.append(m); m *= 10 }
        if marks.last != total { marks.append(total) }
        print("update-memory bench: LoomView.handle(\"tick\") then CATransaction.flush, app trust, all malloc zones; columns: updates, blocks delta, bytes delta, ns/update")
        for (name, source) in scenes where only == nil || only == name {
            guard let doc = try? LoomCompiler.compile(source) else { print("\(name) failed to compile"); continue }
            autoreleasepool {
                let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 400, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 500), trust: .app)
                window.contentView = view
                view.updateNow()
                for _ in 0..<200 { autoreleasepool { _ = view.handle("tick", [.double(0.008)]); CATransaction.flush() } }
                let h0 = heap()
                var done = 0
                var t0 = DispatchTime.now().uptimeNanoseconds
                var line = "\(name):"
                for mark in marks {
                    while done < mark {
                        autoreleasepool { _ = view.handle("tick", [.double(0.008)]); CATransaction.flush() }
                        if drain { while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {} }
                        done += 1
                    }
                    let ns0 = DispatchTime.now().uptimeNanoseconds
                    if args.contains("--settle-each") { RunLoop.main.run(until: Date().addingTimeInterval(1.5)) }
                    t0 += DispatchTime.now().uptimeNanoseconds - ns0
                    let h = heap()
                    let ns = Double(DispatchTime.now().uptimeNanoseconds - t0) / Double(mark - (marks.firstIndex(of: mark).map { $0 > 0 ? marks[$0 - 1] : 0 } ?? 0))
                    t0 = DispatchTime.now().uptimeNanoseconds
                    line += String(format: " [%d: %+d blocks %+d B %.0f ns]", mark, h.blocks - h0.blocks, h.bytes - h0.bytes, ns)
                    if args.contains("--zones") { line += String(format: " footprint %.1f MB ", Game3DFootprint.mb()) + zones() }
                    print(line); fflush(stdout)
                    if args.contains("--sizes") {
                        let hist = sizeHistogram()
                        let grown = hist.map { ($0.key, $0.value - (lastHistogram[$0.key] ?? 0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(8)
                        print("    enumerated: \(hist.values.reduce(0, +)) blocks, \(hist.reduce(0) { $0 + $1.key * $1.value }) B")
                        print("    sizes grown: " + grown.map { "\($0.0)B x\($0.1)" }.joined(separator: " "))
                        if let dump = args.firstIndex(of: "--dump-size").flatMap({ Int(args[$0 + 1]) }), let old = lastSamples[dump] {
                            let fresh = Set(samples[dump] ?? []).subtracting(old)
                            for a in fresh.prefix(6) {
                                let p = UnsafeRawPointer(bitPattern: a)!
                                let words = (0..<(dump / 8)).map { String(format: "%016llx", p.load(fromByteOffset: $0 * 8, as: UInt64.self)) }
                                var info = Dl_info()
                                let isa = p.load(as: UInt.self) & 0x0000_0fff_ffff_fff8
                                let sym = dladdr(UnsafeRawPointer(bitPattern: isa), &info) != 0 ? (info.dli_sname.map { String(cString: $0) } ?? "-") : "-"
                                let syms = (0..<(dump / 8)).map { i -> String in
                                    var di = Dl_info()
                                    let w = UInt(p.load(fromByteOffset: i * 8, as: UInt64.self))
                                    guard w > 0x100000000, w < 0x300000000, dladdr(UnsafeRawPointer(bitPattern: w), &di) != 0, let n = di.dli_sname else { return "" }
                                    return "[\(i)]=" + String(cString: n)
                                }.filter { !$0.isEmpty }
                                print("    \(String(format: "%llx", UInt64(a))): " + words.joined(separator: " ") + " isa=" + sym + " " + syms.joined(separator: " "))
                            }
                        }
                        lastHistogram = hist
                        lastSamples = samples.mapValues { Set($0) }
                    }
                    if let dir = snapshots {
                        let task = Process()
                        task.executableURL = URL(fileURLWithPath: "/usr/bin/heap")
                        task.arguments = ["\(getpid())"]
                        let out = FileManager.default.createFile(atPath: "\(dir)-\(name)-\(mark).txt", contents: nil) ? FileHandle(forWritingAtPath: "\(dir)-\(name)-\(mark).txt") : nil
                        task.standardOutput = out
                        try? task.run()
                        task.waitUntilExit()
                    }
                    line = "  "
                }
                if args.contains("--settle") {
                    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                    let h = heap()
                    print(String(format: "   settled 1.5 s: %+d blocks %+d B", h.blocks - h0.blocks, h.bytes - h0.bytes) + (args.contains("--zones") ? " " + zones() : ""))
                }
                window.contentView = nil
                window.close()
            }
        }
    }
}

enum Game3DFootprint {
    static func mb() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
