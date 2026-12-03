import AppKit
import LoomCore
import LoomUI

enum ScreensShot {
    static func run(out: String, files: [String], width: CGFloat) {
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let env = Runner.env(dark: false)
        let size = NSSize(width: width, height: 1400)
        let side = LabSide(origin: NSPoint(x: 40, y: 40), size: size, env: env)
        for path in files {
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            guard let source = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let doc: Document
            do { doc = try LabLoom.compile(source) } catch { print("\(name): compile failed: \(error)"); continue }
            let view = LabLoom.make(doc, env: env, size: size, state: [:])
            side.install(view)
            view.updateNow()
            pump(0.15)
            view.updateNow()
            guard let image = side.capture() else { print("\(name): capture failed"); continue }
            LabImage.write(image, dir.appendingPathComponent(name + ".png"))
            var lines: [String] = []
            func dump(_ e: Element, _ d: Int) {
                lines.append(String(repeating: " ", count: d) + "\(e.kind) \(e.frame) \(e.style.text.prefix(30))")
                e.children.forEach { dump($0, d + 1) }
            }
            dump(view.runtime.root, 0)
            try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
            print("\(name): ok")
        }
        side.close()
    }
}
