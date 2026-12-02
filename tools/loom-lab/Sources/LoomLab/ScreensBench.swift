import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

enum ScreensBench {
    static func files(_ paths: [String]) -> [URL] {
        var out: [URL] = []
        for p in paths {
            let url = URL(fileURLWithPath: p)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                var binaries: [URL] = []
                var sources: [URL] = []
                let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
                while let u = e?.nextObject() as? URL {
                    if u.path.contains("/.build/") || u.path.contains("/.cache/") { continue }
                    if u.pathExtension == "loomb" {
                        binaries.append(u)
                    } else if LoomScreenBuild.isCompiled(u.lastPathComponent) {
                        sources.append(u)
                    }
                }
                out += binaries.isEmpty ? sources : binaries
            } else if url.pathExtension == "loomb" || LoomScreenBuild.isCompiled(url.lastPathComponent) {
                out.append(url)
            }
        }
        return out.sorted { $0.path < $1.path }
    }

    static func updateValue(_ v: Value, _ k: Int) -> Value? {
        switch v {
        case let .bool(b): return .bool(k % 2 == 0 ? !b : b)
        case let .int(i): return .int(i + k + 1)
        case let .double(d): return .double(d + Double(k + 1))
        case let .string(s): return .string(s + String(k))
        default: return nil
        }
    }

    static func run(_ paths: [String]) {
        let size = NSSize(width: 420, height: 720)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false)
        window.colorSpace = .sRGB
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        pump(0.1)
        var totals = [Double](repeating: 0, count: 3)
        var bytes = 0
        var prepared: (prelude: LoomCompiler.PreparedPrelude, libraries: LoomLibraries)?
        print("screen                                     bytes  decode ms  first frame ms  update ms")
        for url in files(paths) {
            let data: Data
            if url.pathExtension == "loomb" {
                guard let raw = try? Data(contentsOf: url) else { continue }
                data = raw
            } else {
                do {
                    if prepared == nil {
                        LoomHostProfile.current = .telegram
                        prepared = (try LoomCompiler.PreparedPrelude(LoomPrelude.telegram), LoomTelegramLibraries.registry())
                    }
                    guard let prepared, let compiled = try LoomScreenBuild.compile(file: url, prelude: prepared.prelude, libraries: prepared.libraries).binary else { continue }
                    data = compiled
                } catch {
                    print("\(url.lastPathComponent): compile failed: \(error)")
                    continue
                }
            }
            bytes += data.count
            var decodes: [Double] = []
            var doc: Document?
            for _ in 0..<20 {
                let t0 = CACurrentMediaTime()
                doc = try? Document(data: data)
                decodes.append((CACurrentMediaTime() - t0) * 1000)
            }
            guard let doc else { print("\(url.lastPathComponent): decode failed"); continue }
            var firsts: [Double] = []
            var view: LoomView?
            for _ in 0..<5 {
                window.contentView = nil
                view = nil
                let t0 = CACurrentMediaTime()
                let v = LoomView(document: doc, frame: NSRect(origin: .zero, size: size))
                window.contentView = v
                v.updateNow()
                CATransaction.flush()
                firsts.append((CACurrentMediaTime() - t0) * 1000)
                view = v
            }
            var updates: [Double] = []
            if let view, let slot = doc.state.indices.first(where: { updateValue(doc.state[$0].initial, 0) != nil }) {
                for k in 0..<10 {
                    guard let v = updateValue(doc.state[slot].initial, k) else { break }
                    let t0 = CACurrentMediaTime()
                    view.runtime.set(slot: slot, v)
                    view.updateNow()
                    CATransaction.flush()
                    updates.append((CACurrentMediaTime() - t0) * 1000)
                }
            }
            let row = [Bench.median(decodes), Bench.median(firsts), Bench.median(updates)]
            for i in 0..<3 { totals[i] += row[i] }
            print(String(format: "%-40@ %7d %10.3f %15.3f %10.3f", url.deletingPathExtension().lastPathComponent as NSString, data.count, row[0], row[1], row[2]))
        }
        print(String(format: "TOTAL %41d %10.3f %15.3f %10.3f", bytes, totals[0], totals[1], totals[2]))
    }
}
