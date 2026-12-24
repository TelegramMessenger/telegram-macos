import Foundation
import PlatformServices

private final class LinuxCaptureInput: PlatformCaptureInput {
    let uniqueID: String
    let localizedName: String
    let isConnected = true
    let isSuspended = false
    let capturesVideo: Bool
    let capturesMuxedMedia = false

    init(_ device: LinuxDevice, capturesVideo: Bool) {
        (uniqueID, localizedName, self.capturesVideo) = (device.id, device.name, capturesVideo)
    }
}

private struct LinuxDevice: Equatable {
    let id: String
    let name: String
}

private struct LinuxSoundDevice: Equatable {
    let card: UInt32
    let number: UInt32
    let cardID: String
    let cardName: String
    let name: String
    let directions: Set<String>
}

private struct LinuxDevices: Equatable {
    let cameras: [LinuxDevice]
    let microphones: [LinuxDevice]
    let outputs: [PlatformAudioOutput]
}

public final class LinuxCaptureDevices: PlatformCaptureDevices {
    public static var hostMicrophone: LinuxMicrophoneBus?
    private let root: URL
    private let interval: TimeInterval
    private let microphone: LinuxMicrophoneBus?

    public init(root: URL = URL(fileURLWithPath: "/"), interval: TimeInterval = 3, microphone: LinuxMicrophoneBus? = LinuxCaptureDevices.hostMicrophone) {
        self.root = root.resolvingSymlinksInPath()
        self.interval = interval
        self.microphone = microphone
    }

    public func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { listedCameras.map { LinuxCaptureInput($0, capturesVideo: true) } }
    public var microphones: [PlatformCaptureInput] { sound("capture").map { LinuxCaptureInput($0.device, capturesVideo: false) } }
    public var defaultCamera: PlatformCaptureInput? { cameras(includingMuxed: false).first }
    public var defaultMicrophone: PlatformCaptureInput? { microphones.first }
    public var audioOutputs: [PlatformAudioOutput] { sound("playback").map { PlatformAudioOutput(id: $0.number, uniqueID: $0.device.id, localizedName: $0.device.name) } }
    public var defaultAudioOutputID: String { audioOutputs.first?.uniqueID ?? "" }

    public func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation {
        var isKnown = false
        let watch = PlatformWatch<LinuxDevices>(queue: queue) { _ in
            if isKnown { handler() }
            isKnown = true
        }
        let read: () -> Void = { [weak watch, self] in watch?.refresh { $0(devices) } }
        read()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "linux-capture-devices", qos: .utility))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 200)))
        timer.setEventHandler(handler: read)
        timer.resume()
        watch.follow(PlatformBlockObservation { timer.cancel() })
        return watch
    }

    public func startMicrophone(uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformMicrophone {
        let device = uniqueID.flatMap { id in sound("capture").first { $0.device.id == id }?.number }
        guard let microphone, uniqueID == nil || device != nil else { throw PlatformMicrophoneError.unavailable }
        return try LinuxMicrophone(bus: microphone, device: device, queue: queue, handler: handler)
    }

    public func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation {
        let files = outputs.flatMap { output -> [URL] in
            let pcm = root.appendingPathComponent("proc/asound/card\(output.id >> 8)/pcm\(output.id & 255)p")
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: pcm.path)) ?? []
            return entries.filter { $0.hasPrefix("sub") }.map { pcm.appendingPathComponent("\($0)/hw_params") }
        }
        guard !files.isEmpty else { return PlatformBlockObservation {} }
        var rates = files.map(sampleRate)
        let watch = PlatformWatch<[UInt32?]>(queue: .main) { readings in
            var changed = false
            for (index, rate) in readings.enumerated() {
                guard let rate else { continue }
                if let previous = rates[index], previous != rate { changed = true }
                rates[index] = rate
            }
            if changed { handler() }
        }
        watch.follow(PlatformBlockObservation.repeating(every: interval) { [weak watch, self] in
            watch?.refresh { $0(files.map(sampleRate)) }
        })
        return watch
    }

    private func sampleRate(_ file: URL) -> UInt32? {
        guard let line = text(file)?.split(separator: "\n").first(where: { $0.hasPrefix("rate: ") }),
              let value = line.dropFirst(6).split(separator: " ").first else { return nil }
        return UInt32(value)
    }

    public func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
    public func afterCameraPreviewChanges(_ action: @escaping () -> Void) { DispatchQueue.main.async(execute: action) }

    private var devices: LinuxDevices {
        LinuxDevices(cameras: listedCameras, microphones: sound("capture").map(\.device), outputs: audioOutputs)
    }

    private func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
    private func line(_ url: URL) -> String? { text(url)?.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var listedCameras: [LinuxDevice] { cameraNodes.map(\.device) }

    func videoNode(uniqueID: String) -> UInt32? {
        cameraNodes.first { $0.device.id == uniqueID }?.number
    }

    private var cameraNodes: [(device: LinuxDevice, number: UInt32)] {
        let folder = root.appendingPathComponent("sys/class/video4linux")
        let nodes = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { name in
            name.hasPrefix("video") ? UInt32(name.dropFirst(5)) : nil
        }
        var known: Set<String> = []
        return nodes.sorted().compactMap { number in
            let node = folder.appendingPathComponent("video\(number)")
            guard captures(node), let written = line(node.appendingPathComponent("name")) else { return nil }
            let path = node.resolvingSymlinksInPath().path.dropFirst(root.path == "/" ? 1 : root.path.count + 1)
            let isVirtual = path.hasPrefix("sys/devices/virtual/")
            let id = isVirtual ? String(path) : path.components(separatedBy: "/video4linux/")[0]
            guard known.insert(id).inserted else { return nil }
            let parts = written.components(separatedBy: ": ")
            let name = parts.count == 2 && parts[0].hasPrefix(parts[1]) ? parts[0] : written
            return (LinuxDevice(id: id, name: name.isEmpty ? "video\(number)" : name), number)
        }
    }

    private func captures(_ node: URL) -> Bool {
        if let device = line(node.appendingPathComponent("dev")), !device.contains("/"),
           let properties = text(root.appendingPathComponent("run/udev/data/c\(device)"))?.split(separator: "\n"),
           let capabilities = properties.first(where: { $0.hasPrefix("E:ID_V4L_CAPABILITIES=") }) {
            return capabilities.contains(":capture:")
        }
        return line(node.appendingPathComponent("index")) == "0"
    }

    private func sound(_ direction: String) -> [(number: UInt32, device: LinuxDevice)] {
        let found = soundDevices.filter { $0.directions.contains(direction) }.sorted { ($0.card, $0.number) < ($1.card, $1.number) }
        let counts = Dictionary(found.map { ($0.card, 1) }, uniquingKeysWith: +)
        return found.map { device in
            let name = counts[device.card] == 1 || device.name.isEmpty ? device.cardName : "\(device.cardName), \(device.name)"
            return (device.card << 8 | device.number, LinuxDevice(id: "hw:CARD=\(device.cardID),DEV=\(device.number)", name: name))
        }
    }

    private var soundDevices: [LinuxSoundDevice] {
        let folder = root.appendingPathComponent("proc/asound")
        guard let listings = text(folder.appendingPathComponent("cards")), let pcm = text(folder.appendingPathComponent("pcm")) else {
            return soundNodes
        }
        var cards: [UInt32: (id: String, name: String)] = [:]
        for line in listings.split(separator: "\n") {
            guard let open = line.firstIndex(of: "["), let number = UInt32(line[..<open].trimmingCharacters(in: .whitespaces)),
                  let close = line[open...].range(of: "]: ") else { continue }
            let id = line[line.index(after: open)..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            let name = line[close.upperBound...].range(of: " - ").map { line[$0.upperBound...].trimmingCharacters(in: .whitespaces) } ?? ""
            if !id.isEmpty { cards[number] = (id, name.isEmpty ? id : name) }
        }
        return pcm.split(separator: "\n").compactMap { line in
            let fields = line.components(separatedBy: ": ").map { $0.trimmingCharacters(in: .whitespaces) }
            let numbers = fields[0].split(separator: "-").map { UInt32($0) }
            guard fields.count > 3, numbers.count == 2, let card = numbers[0], let number = numbers[1], card < 256, number < 256, let owner = cards[card] else { return nil }
            let directions = fields[3...].compactMap { $0.split(separator: " ").first.map(String.init) }
            return LinuxSoundDevice(card: card, number: number, cardID: owner.id, cardName: owner.name, name: fields[2].isEmpty ? fields[1] : fields[2], directions: Set(directions))
        }
    }

    private var soundNodes: [LinuxSoundDevice] {
        let folder = root.appendingPathComponent("sys/class/sound")
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var cards: [UInt32: String] = [:]
        for entry in entries where entry.hasPrefix("card") {
            guard let card = UInt32(entry.dropFirst(4)), card < 256,
                  let id = line(folder.appendingPathComponent(entry + "/id")), !id.isEmpty else { continue }
            cards[card] = id
        }
        return entries.compactMap { entry in
            guard entry.hasPrefix("pcmC"), entry.last == "p" || entry.last == "c" else { return nil }
            let pair = entry.dropFirst(4).dropLast().split(separator: "D", omittingEmptySubsequences: false)
            guard pair.count == 2, let card = UInt32(pair[0]), let id = cards[card],
                  let number = UInt32(pair[1]), number < 256 else { return nil }
            return LinuxSoundDevice(card: card, number: number, cardID: id, cardName: id, name: "PCM \(number)",
                                    directions: [entry.last == "p" ? "playback" : "capture"])
        }
    }
}
