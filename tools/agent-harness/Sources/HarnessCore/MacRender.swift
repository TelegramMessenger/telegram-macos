import CryptoKit
import Foundation

public struct MacRenderOptions: Equatable {
    public var engine = "cycles"
    public var samples: Int?
    public var width: Int?
    public var height: Int?
    public var frame: Int?
    public var format = "png"
    public var camera: String?

    public init() {}

    public static func parse(_ arguments: ToolArguments) -> Result<MacRenderOptions, HarnessFailure> {
        var options = MacRenderOptions()
        let engine = arguments.trimmed("engine").lowercased()
        if !engine.isEmpty {
            guard ["cycles", "eevee", "workbench"].contains(engine) else {
                return .failure(HarnessFailure("engine is cycles, eevee or workbench"))
            }
            options.engine = engine
        }
        let format = arguments.trimmed("format").lowercased()
        if !format.isEmpty {
            guard ["png", "jpg", "jpeg", "exr"].contains(format) else {
                return .failure(HarnessFailure("format is png, jpg or exr"))
            }
            options.format = format == "jpeg" ? "jpg" : format
        }
        for (key, range) in [("samples", 1 ... 8192), ("width", 16 ... 8192), ("height", 16 ... 8192), ("frame", -100_000 ... 100_000)] {
            guard let raw = arguments[key] else { continue }
            guard let value = (raw as? NSNumber)?.intValue ?? (raw as? String).flatMap({ Int($0) }), range.contains(value) else {
                return .failure(HarnessFailure("\(key) must be a whole number from \(range.lowerBound) to \(range.upperBound)"))
            }
            switch key {
            case "samples": options.samples = value
            case "width": options.width = value
            case "height": options.height = value
            default: options.frame = value
            }
        }
        let camera = arguments.trimmed("camera")
        options.camera = camera.isEmpty ? nil : String(camera.prefix(64))
        return .success(options)
    }

    var json: [String: Any] {
        var object: [String: Any] = ["engine": engine, "format": format]
        object["samples"] = samples
        object["width"] = width
        object["height"] = height
        object["frame"] = frame
        object["camera"] = camera
        return object
    }

    var summary: String {
        var parts = [engine.capitalized]
        if let width, let height {
            parts.append("\(width)×\(height)")
        }
        if let samples {
            parts.append("\(samples) samples")
        }
        if let frame {
            parts.append("frame \(frame)")
        }
        return parts.joined(separator: ", ")
    }
}

public final class MacRenderer {
    public struct Job {
        public let id: Int
        public let name: String
        public let options: MacRenderOptions
        public let started: Date
        public var finished: Date?
        public var output: URL?
        public var device: String?
        public var error: String?
        public var log: URL?
    }

    public static let waitSeconds: TimeInterval = 270
    static let progressTools: Set<String> = ["render_on_mac", "mac_render_status"]

    static func progress(fromLog text: String) -> ToolProgressUpdate? {
        let lines = text.components(separatedBy: CharacterSet(charactersIn: "\n\r")).reversed()
        let patterns = [#"Sample (\d+)/(\d+)"#, #"Rendering (\d+) / (\d+) samples"#, #"Rendered (\d+)/(\d+) Tiles"#]
        for line in lines.prefix(40) {
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let doneRange = Range(match.range(at: 1), in: line), let totalRange = Range(match.range(at: 2), in: line), let done = Int(line[doneRange]), let total = Int(line[totalRange]), total > 0 else {
                    continue
                }
                let frame = line.range(of: #"Fra:(-?\d+)"#, options: .regularExpression).map { String(line[$0].dropFirst(4)) }
                let text = (frame.map { CoreL10n.tr("macRender.frame", CoreL10n.argument($0)) } ?? "") + CoreL10n.tr("macRender.sample", CoreL10n.argument(done), CoreL10n.argument(total)) //TODOLANG
                return ToolProgressUpdate(text: text, title: CoreL10n.tr("macRender.render.on.mac"), done: done, total: total) //TODOLANG
            }
        }
        return nil
    }

    public func progress(_ id: Int) -> ToolProgressUpdate? {
        condition.lock()
        let log = jobs[id]?.log
        let finished = jobs[id]?.finished != nil
        condition.unlock()
        guard !finished, let log, let handle = try? FileHandle(forReadingFrom: log) else {
            return nil
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        let data = (try? handle.readToEnd()) ?? Data()
        return MacRenderer.progress(fromLog: String(decoding: data, as: UTF8.self))
    }
    public static let timeout: TimeInterval = 3 * 3600
    public static let candidates = ["/Applications/Blender.app/Contents/MacOS/Blender", NSHomeDirectory() + "/Applications/Blender.app/Contents/MacOS/Blender"]

    private let condition = NSCondition()
    private let journal: Journal
    private let folder: URL
    private let blender: () -> String?
    private var jobs: [Int: Job] = [:]
    private var nextId = 1
    private var approvedScripts: Set<String> = []
    public var confirm: (MacConfirmation) -> Bool = { _ in false }

    public init(journal: Journal, folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("agent-harness-render"), blender: @escaping () -> String? = MacRenderer.findBlender) {
        self.journal = journal
        self.folder = folder
        self.blender = blender
    }

    public static func findBlender() -> String? {
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static let driver = #"""
import bpy, json, sys
options = json.loads(sys.argv[sys.argv.index("--") + 1])
scene = bpy.context.scene
engines = {"cycles": "CYCLES", "eevee": "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items] else "BLENDER_EEVEE", "workbench": "BLENDER_WORKBENCH"}
scene.render.engine = engines[options["engine"]]
device = "CPU"
if options["engine"] == "cycles":
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        names = []
        for d in prefs.devices:
            d.use = d.type != "CPU"
            if d.use:
                names.append(d.name)
        if names:
            scene.cycles.device = "GPU"
            device = "Metal GPU: " + ", ".join(names)
    except Exception as error:
        device = "CPU (no Metal: %s)" % error
    if options.get("samples"):
        scene.cycles.samples = options["samples"]
else:
    device = "Metal GPU"
    if options.get("samples") and hasattr(scene, "eevee"):
        scene.eevee.taa_render_samples = options["samples"]
if options.get("width"):
    scene.render.resolution_x = options["width"]
if options.get("height"):
    scene.render.resolution_y = options["height"]
if options.get("width") or options.get("height"):
    scene.render.resolution_percentage = 100
if options.get("frame") is not None:
    scene.frame_set(options["frame"])
if options.get("camera"):
    camera = bpy.data.objects.get(options["camera"])
    if camera is None:
        raise SystemExit("HARNESS_ERROR: no camera named %s" % options["camera"])
    scene.camera = camera
if scene.camera is None:
    raise SystemExit("HARNESS_ERROR: the scene has no camera")
formats = {"png": "PNG", "jpg": "JPEG", "exr": "OPEN_EXR"}
scene.render.image_settings.file_format = formats[options["format"]]
scene.render.filepath = options["output"]
print("HARNESS_DEVICE: " + device, flush=True)
bpy.ops.render.render(write_still=True)
print("HARNESS_DONE", flush=True)
"""#

    public func start(name rawName: String, data: Data, options: MacRenderOptions) -> Result<Job, HarnessFailure> {
        let name = (rawName as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        guard ext == "blend" || ext == "py" else {
            return .failure(HarnessFailure("give a .blend scene or a .py script that builds the scene with bpy"))
        }
        guard let blender = blender() else {
            return .failure(HarnessFailure("Blender isn't installed on the Mac (looked in /Applications). The user can install it from blender.org."))
        }
        if ext == "py" {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            condition.lock()
            let approved = approvedScripts.contains(digest)
            condition.unlock()
            if !approved {
                let preview = String(decoding: data.prefix(500), as: UTF8.self)
                guard confirm(MacConfirmation(script: "macrender", title: CoreL10n.tr("macRender.run.a.blender.script.on.your.mac"), text: CoreL10n.tr("macRender.the.agent.wants.blender.on.this.mac.to", CoreL10n.argument(name), CoreL10n.argument(options.summary), CoreL10n.argument(preview)))) else {
                    journal.log("render", "\(name) declined by the user")
                    return .failure(HarnessFailure("the user declined running \(name) on the Mac"))
                }
                condition.lock()
                approvedScripts.insert(digest)
                condition.unlock()
            }
        }
        condition.lock()
        if let busy = jobs.values.first(where: { $0.finished == nil }) {
            condition.unlock()
            return .failure(HarnessFailure("the Mac is already rendering job \(busy.id) (\(busy.name)); wait for it with mac_render_status"))
        }
        let id = nextId
        nextId += 1
        let job = Job(id: id, name: name, options: options, started: Date())
        jobs[id] = job
        condition.unlock()

        let directory = folder.appendingPathComponent("job-\(id)-\(UUID().uuidString.prefix(8))")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name))
            try MacRenderer.driver.write(to: directory.appendingPathComponent("harness_render.py"), atomically: true, encoding: .utf8)
        } catch {
            finish(id, output: nil, device: nil, error: "couldn't prepare the render folder: \(error.localizedDescription)")
            return .failure(HarnessFailure("couldn't prepare the render folder"))
        }
        var settings = options.json
        settings["output"] = directory.appendingPathComponent("render").path
        let settingsJSON = String(decoding: (try? JSONSerialization.data(withJSONObject: settings)) ?? Data("{}".utf8), as: UTF8.self)
        var arguments = ["-b"]
        if ext == "blend" {
            arguments += [directory.appendingPathComponent(name).path, "--disable-autoexec", "--python-exit-code", "1"]
        } else {
            arguments += ["--factory-startup", "--python-exit-code", "1", "--python", directory.appendingPathComponent(name).path]
        }
        arguments += ["--python", directory.appendingPathComponent("harness_render.py").path, "--", settingsJSON]
        journal.log("render", "job \(id): \(name), \(options.summary)")
        Thread.detachNewThread { [weak self] in
            self?.run(id, blender: blender, arguments: arguments, directory: directory, format: options.format)
        }
        return .success(job)
    }

    private func run(_ id: Int, blender: String, arguments: [String], directory: URL, format: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: blender)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let log = directory.appendingPathComponent("blender.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        condition.lock()
        jobs[id]?.log = log
        condition.unlock()
        let handle = try? FileHandle(forWritingTo: log)
        process.standardOutput = handle
        process.standardError = handle
        do {
            try process.run()
        } catch {
            finish(id, output: nil, device: nil, error: "Blender didn't start: \(error.localizedDescription)")
            return
        }
        let deadline = Date().addingTimeInterval(MacRenderer.timeout)
        while process.isRunning {
            if Date() > deadline {
                process.terminate()
                break
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        try? handle?.close()
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let device = text.components(separatedBy: "\n").first { $0.hasPrefix("HARNESS_DEVICE: ") }.map { String($0.dropFirst("HARNESS_DEVICE: ".count)) }
        let extensions = format == "jpg" ? ["jpg", "jpeg"] : [format]
        let output = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.hasPrefix("render") && extensions.contains($0.pathExtension.lowercased()) }
        if let output, text.contains("HARNESS_DONE") {
            finish(id, output: output, device: device, error: nil)
            return
        }
        let reported = text.components(separatedBy: "\n").first { $0.contains("HARNESS_ERROR: ") }.map { String($0[$0.range(of: "HARNESS_ERROR: ")!.upperBound...]) }
        let tail = text.components(separatedBy: "\n").filter { !$0.isEmpty }.suffix(12).joined(separator: "\n")
        finish(id, output: nil, device: device, error: reported ?? (Date() > deadline ? "the render took longer than 3 hours and was stopped" : "Blender failed:\n\(tail)"))
    }

    private func finish(_ id: Int, output: URL?, device: String?, error: String?) {
        condition.lock()
        jobs[id]?.finished = Date()
        jobs[id]?.output = output
        jobs[id]?.device = device
        jobs[id]?.error = error
        let job = jobs[id]
        condition.broadcast()
        condition.unlock()
        if let job {
            let seconds = Int((job.finished ?? Date()).timeIntervalSince(job.started))
            journal.log("render", "job \(id) \(error == nil ? "finished" : "failed") after \(seconds)s\(device.map { " on \($0)" } ?? "")")
        }
    }

    public func wait(_ id: Int, seconds: TimeInterval = MacRenderer.waitSeconds) -> Job? {
        let deadline = Date().addingTimeInterval(seconds)
        condition.lock()
        defer { condition.unlock() }
        while let job = jobs[id], job.finished == nil {
            if !condition.wait(until: deadline) {
                break
            }
        }
        return jobs[id]
    }

    public func result(_ job: Job) -> Result<[String: Any], HarnessFailure> {
        var result: [String: Any] = ["job": job.id, "scene": job.name, "settings": job.options.summary]
        let end = job.finished ?? Date()
        result["seconds"] = Int(end.timeIntervalSince(job.started))
        result["device"] = job.device
        guard job.finished != nil else {
            result["status"] = "rendering"
            result["next"] = "Still rendering on the Mac. Tell the user, then call mac_render_status with this job to wait for the image."
            return .success(result)
        }
        if let error = job.error {
            return .failure(HarnessFailure(error))
        }
        guard let output = job.output, let data = try? Data(contentsOf: output) else {
            return .failure(HarnessFailure("the render finished but its image is missing"))
        }
        guard data.count <= MacFileGate.sizeLimit else {
            return .failure(HarnessFailure("the image is \(data.count / 1_048_576) MB, over the 40 MB limit; render a jpg or a smaller size"))
        }
        result["status"] = "done"
        result["name"] = job.name.replacingOccurrences(of: ".blend", with: "").replacingOccurrences(of: ".py", with: "") + "." + output.pathExtension
        result["mac_path"] = output.path
        result["mime_type"] = MacFileGate.mimeType(output)
        result["bytes"] = data.count
        result["data"] = data.base64EncodedString()
        return .success(result)
    }

    public func job(_ id: Int) -> Job? {
        condition.lock()
        defer { condition.unlock() }
        return jobs[id]
    }
}
