import Foundation
import AppKit
import AVFoundation
import CoreGraphics
import ImageIO

public struct PeerId: Hashable {
    let raw: Int64
}

struct Arguments {
    var output: URL
    var password: String
    var iterations: Int = EncryptedWebExport.defaultIterations
    var chunkSize: Int = EncryptedWebExport.defaultChunkSize
    var bigFileSize: Int = 9 * 1024 * 1024 + 123

    init() {
        let values = CommandLine.arguments
        guard values.count >= 3 else {
            FileHandle.standardError.write(Data("usage: tgx-fixture <output> <password> [--iterations N] [--chunk N] [--big N]\n".utf8))
            exit(2)
        }
        output = URL(fileURLWithPath: values[1], isDirectory: true)
        password = values[2]
        var index = 3
        while index + 1 < values.count {
            let value = Int(values[index + 1]) ?? 0
            switch values[index] {
            case "--iterations":
                iterations = value
            case "--chunk":
                chunkSize = value
            case "--big":
                bigFileSize = value
            default:
                break
            }
            index += 2
        }
    }
}

let theme = ExportThemeColors(background: "#ffffff", text: "#000000", secondaryText: "#70757a", accent: "#3390ec", link: "#168acd", surface: "#f4f4f5", border: "#e7e7e8")

func ensureDirectory(_ url: URL) {
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
}

func writeJPEG(_ url: URL, width: Int, height: Int, hue: CGFloat, label: String) {
    ensureDirectory(url.deletingLastPathComponent())
    let space = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return
    }
    let top = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor
    let bottom = NSColor(hue: fmod(hue + 0.12, 1), saturation: 0.85, brightness: 0.65, alpha: 1).cgColor
    if let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1]) {
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
    }
    context.setFillColor(NSColor(white: 1, alpha: 0.35).cgColor)
    context.fillEllipse(in: CGRect(x: CGFloat(width) * 0.55, y: CGFloat(height) * 0.5, width: CGFloat(width) * 0.3, height: CGFloat(width) * 0.3))
    context.fillEllipse(in: CGRect(x: CGFloat(width) * 0.1, y: CGFloat(height) * 0.1, width: CGFloat(width) * 0.18, height: CGFloat(width) * 0.18))
    let graphics = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: CGFloat(height) / 6), .foregroundColor: NSColor.white]
    (label as NSString).draw(at: CGPoint(x: CGFloat(width) * 0.08, y: CGFloat(height) * 0.42), withAttributes: attributes)
    NSGraphicsContext.restoreGraphicsState()
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
        return
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    CGImageDestinationFinalize(destination)
}

func writePNG(_ url: URL, size: Int) {
    ensureDirectory(url.deletingLastPathComponent())
    let space = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return
    }
    context.setFillColor(NSColor.systemYellow.cgColor)
    context.fillEllipse(in: CGRect(x: 8, y: 8, width: size - 16, height: size - 16))
    context.setFillColor(NSColor.black.cgColor)
    context.fillEllipse(in: CGRect(x: size / 3 - 10, y: size * 3 / 5, width: 20, height: 24))
    context.fillEllipse(in: CGRect(x: size * 2 / 3 - 10, y: size * 3 / 5, width: 20, height: 24))
    context.setStrokeColor(NSColor.black.cgColor)
    context.setLineWidth(8)
    context.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: CGFloat(size) / 4, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false)
    context.strokePath()
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        return
    }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
}

func writePDF(_ url: URL, title: String) {
    ensureDirectory(url.deletingLastPathComponent())
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
        return
    }
    context.beginPDFPage(nil)
    let graphics = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    (title as NSString).draw(at: CGPoint(x: 60, y: 760), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28)])
    NSGraphicsContext.restoreGraphicsState()
    context.endPDFPage()
    context.closePDF()
}

func writeMP4(_ url: URL, width: Int, height: Int, frames: Int, hue: CGFloat) {
    ensureDirectory(url.deletingLastPathComponent())
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
        return
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for frame in 0 ..< frames {
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.005)
        }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32ARGB, [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer)
        guard let pixels = buffer else {
            continue
        }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
            let progress = CGFloat(frame) / CGFloat(max(1, frames - 1))
            context.setFillColor(NSColor(hue: fmod(hue + progress * 0.3, 1), saturation: 0.7, brightness: 0.9, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(NSColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: CGFloat(width - 80) * progress, y: CGFloat(height) / 2 - 40, width: 80, height: 80))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting {
        done.signal()
    }
    done.wait()
}

func pseudoRandom(_ count: Int, seed: UInt64) -> Data {
    var state = seed
    var bytes = [UInt8](repeating: 0, count: count)
    for index in 0 ..< count {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        bytes[index] = UInt8(truncatingIfNeeded: state >> 33)
    }
    return Data(bytes)
}

let exportLocale = Locale(identifier: "en_GB")
let escape = { ChatExportHtmlWriter.escapePlain($0, convertNewlines: true) }

func writeChat(at base: URL, title: String, peer: Int64, pageSize: Int, richMedia: Bool, bigFileSize: Int) throws -> URL {
    ensureDirectory(base)
    writeJPEG(base.appendingPathComponent("photos/avatar.jpg"), width: 160, height: 160, hue: 0.58, label: String(title.prefix(1)))
    let writer = ChatExportHtmlWriter(baseURL: base, chatName: title, avatarSrc: "photos/avatar.jpg", colorIndex: 2, initials: String(title.prefix(1)), subtitle: "last seen recently", messagesPerPage: pageSize, themeColors: theme)
    try writer.begin()
    let me = PeerId(raw: 1)
    let other = PeerId(raw: peer)
    var id: Int32 = 1
    var time: Int32 = 1_731_500_000
    func message(_ author: PeerId, _ text: String, media: [ExportMediaRender] = [], reply: Int32? = nil) throws {
        let isMe = author == me
        try writer.appendMessage(ExportMessageModel(id: id, timestamp: time, authorId: author, authorName: isMe ? "Me" : title, colorIndex: isMe ? 0 : 3, initials: isMe ? "M" : String(title.prefix(1)), textHtml: escape(text), forwardedFrom: nil, replyToId: reply, viaBot: nil, editedSuffix: nil, media: media, reactions: id % 4 == 0 ? [(emoji: "👍", count: 2)] : [], signature: nil))
        id += 1
        time += 97
    }
    try writer.appendService(id: nil, html: "\(escape(title)) created the chat", timestamp: time)
    try message(other, "Hi! Here are the photos from the trip 🌍")
    if richMedia {
        writeJPEG(base.appendingPathComponent("photos/photo_2_0.jpg"), width: 640, height: 420, hue: 0.08, label: "Trip #1")
        try message(other, "Sunset at the beach", media: [.photo(src: "photos/photo_2_0.jpg", width: 320, height: 210)])
        writeJPEG(base.appendingPathComponent("photos/photo_3_0.jpg"), width: 420, height: 560, hue: 0.33, label: "Trip #2")
        try message(me, "Wow, the second one is my favourite", media: [.photo(src: "photos/photo_3_0.jpg", width: 210, height: 280)], reply: 2)
        writeMP4(base.appendingPathComponent("video_files/video_4.mp4"), width: 320, height: 240, frames: 45, hue: 0.6)
        writeJPEG(base.appendingPathComponent("thumbs/thumb_4_0.jpg"), width: 320, height: 240, hue: 0.6, label: "▶ Clip")
        try message(other, "And a short clip", media: [.video(thumb: "thumbs/thumb_4_0.jpg", src: "video_files/video_4.mp4", duration: "00:01", width: 320, height: 240)])
        try pseudoRandom(18_000, seed: 7).write(to: { ensureDirectory(base.appendingPathComponent("voice_messages")); return base.appendingPathComponent("voice_messages/audio_5.ogg") }())
        try message(me, "", media: [.voice(src: "voice_messages/audio_5.ogg", status: "00:04, 17.6 KB")])
        writePDF(base.appendingPathComponent("files/Quarterly Report Q3 — финал.pdf"), title: "Quarterly report")
        try message(other, "The report", media: [.file(src: "files/Quarterly Report Q3 — финал.pdf", thumb: nil, title: "Quarterly Report Q3 — финал.pdf", status: "12 KB")])
        writePNG(base.appendingPathComponent("stickers/sticker_7.png"), size: 256)
        try message(me, "", media: [.sticker(src: "stickers/sticker_7.png", width: 128, height: 128, emoji: "😀")])
        try pseudoRandom(bigFileSize, seed: 11).write(to: base.appendingPathComponent("files/big_archive.bin"))
        try message(other, "The raw footage archive", media: [.file(src: "files/big_archive.bin", thumb: nil, title: "big_archive.bin", status: "9 MB")])
        try message(other, "Details: https://telegram.org and #travel", media: [])
    }
    for line in 0 ..< pageSize + 3 {
        try message(line % 2 == 0 ? me : other, "Message number \(line + 1) <b>not bold</b> & \"quoted\"")
    }
    try message(me, "See you!", reply: 3)
    return try writer.finish()
}

func makeFullExport(at root: URL, bigFileSize: Int) throws {
    let overview = ExportOverviewWriter(baseURL: root, themeColors: theme)
    try overview.writeAssets()
    writeJPEG(root.appendingPathComponent("profile_pictures/photo.jpg"), width: 320, height: 320, hue: 0.75, label: "Me")
    writeJPEG(root.appendingPathComponent("profile_pictures/photo_1.jpg"), width: 320, height: 320, hue: 0.9, label: "Old")
    var menu: [ExportMenuItem] = []
    overview.writePersonalInfo(fileName: "personal_information.html", title: "Personal information", name: "Test User", colorIndex: 1, initials: "TU", photoSrcs: ["profile_pictures/photo.jpg", "profile_pictures/photo_1.jpg"], rows: [ExportInfoRow(label: "Name", value: "Test User"), ExportInfoRow(label: "Phone number", value: "+1 555 0100")])
    menu.append(ExportMenuItem(title: "Personal information", counter: nil, href: "personal_information.html"))
    writeJPEG(root.appendingPathComponent("avatars/contact_1.jpg"), width: 96, height: 96, hue: 0.15, label: "A")
    overview.writeListPage(fileName: "contacts.html", title: "Contacts", about: nil, entries: [
        ExportListEntry(colorIndex: 1, initials: "AC", title: "Alice Cooper", subtitle: "+1 555 0101", photoSrc: "avatars/contact_1.jpg"),
        ExportListEntry(colorIndex: 4, initials: "BD", title: "Bob Dylan", subtitle: "+1 555 0102")
    ])
    menu.append(ExportMenuItem(title: "Contacts", counter: "2", href: "contacts.html"))
    writeJPEG(root.appendingPathComponent("stories/photo_0.jpg"), width: 360, height: 640, hue: 0.45, label: "Story")
    writeMP4(root.appendingPathComponent("stories/video_1.mp4"), width: 240, height: 426, frames: 30, hue: 0.0)
    writeJPEG(root.appendingPathComponent("stories/thumb_1.jpg"), width: 240, height: 426, hue: 0.0, label: "▶")
    overview.writeStoriesGrid(fileName: "stories.html", title: "Story archive", about: nil, items: [
        ExportStoryGridItem(mediaSrc: "stories/photo_0.jpg", thumbSrc: "stories/photo_0.jpg", isVideo: false, caption: "Mountains", dateBadge: "12 Nov", colorIndex: 1),
        ExportStoryGridItem(mediaSrc: "stories/video_1.mp4", thumbSrc: "stories/thumb_1.jpg", isVideo: true, caption: "Clip", dateBadge: "13 Nov", colorIndex: 2)
    ])
    menu.append(ExportMenuItem(title: "Story archive", counter: "2", href: "stories.html"))
    let chats: [(String, Int64, Bool)] = [("Alice Cooper", 2, true), ("Привет 🌍 Group", 3, false)]
    var pane: [ExportChatPaneItem] = []
    for (index, chat) in chats.enumerated() {
        let folder = String(format: "%04ld", index) + "_" + chat.0
        let chatURL = root.appendingPathComponent("chats").appendingPathComponent(folder)
        let entry = try writeChat(at: chatURL, title: chat.0, peer: chat.1, pageSize: 6, richMedia: chat.2, bigFileSize: bigFileSize)
        pane.append(ExportChatPaneItem(colorIndex: index + 2, initials: String(chat.0.prefix(1)), title: chat.0, subtitle: "Personal chat · 20 messages", messagesHref: "chats/\(folder)/\(entry.lastPathComponent)", photoSrc: "chats/\(folder)/photos/avatar.jpg"))
    }
    overview.writeChatsPane(fileName: "chats.html", title: "Chats", chats: pane)
    menu.insert(ExportMenuItem(title: "Chats", counter: "\(pane.count)", href: "chats.html"), at: 1)
    overview.writeIndex(fileName: "export_results.html", title: "Telegram Data Export", accountName: "Test User", accountAvatarSrc: "profile_pictures/photo.jpg", accountColorIndex: 1, accountInitials: "TU", menu: menu, chatsHeader: nil, chats: [])
}

func makeJsonExport(at root: URL) throws {
    let writer = ExportJsonWriter(baseURL: root)
    try writer.begin(about: "Machine-readable export")
    writer.beginChats(about: "Chats")
    writer.beginChat(name: "Alice Cooper", type: "personal_chat", id: 2)
    writer.appendMessage(["id": 1, "type": "message", "text": "Hello from JSON", "photo": "chats/0000_Alice Cooper/photos/photo_1.jpg"])
    writer.endChat()
    writer.endChats()
    _ = writer.finish()
    writeJPEG(root.appendingPathComponent("chats/0000_Alice Cooper/photos/photo_1.jpg"), width: 200, height: 120, hue: 0.2, label: "JSON")
}

func encrypt(_ folder: URL, into destination: URL, arguments: Arguments) throws -> URL {
    ensureDirectory(destination)
    return try EncryptedWebExport.write(folder: folder, destinationDirectory: destination, baseName: EncryptedWebExport.neutralBaseName(date: Date()), password: arguments.password, removesSourceFiles: false, chunkSize: arguments.chunkSize, iterations: arguments.iterations, isCancelled: { false }, progress: { _ in })
}

let arguments = Arguments()
let plain = arguments.output.appendingPathComponent("plain", isDirectory: true)
try? FileManager.default.removeItem(at: arguments.output)
let full = plain.appendingPathComponent("Telegram_Export_2026-11-14", isDirectory: true)
let chat = plain.appendingPathComponent("ChatExport_Alice Cooper", isDirectory: true)
let json = plain.appendingPathComponent("Telegram_Export_JSON", isDirectory: true)
try makeFullExport(at: full, bigFileSize: arguments.bigFileSize)
_ = try writeChat(at: chat, title: "Alice Cooper", peer: 2, pageSize: 8, richMedia: true, bigFileSize: arguments.bigFileSize)
try makeJsonExport(at: json)
let results: [String: String] = [
    "full": try encrypt(full, into: arguments.output.appendingPathComponent("encrypted/full"), arguments: arguments).path,
    "chat": try encrypt(chat, into: arguments.output.appendingPathComponent("encrypted/chat"), arguments: arguments).path,
    "json": try encrypt(json, into: arguments.output.appendingPathComponent("encrypted/json"), arguments: arguments).path,
    "plainFull": full.path,
    "plainChat": chat.path,
    "plainJson": json.path
]
let output = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(output)
FileHandle.standardOutput.write(Data("\n".utf8))
