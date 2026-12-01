import Foundation

public struct TelegramBotAttachment: Equatable {
    public enum Kind: String, Equatable {
        case photo
        case document
        case video
        case videoNote
        case animation
        case sticker
        case audio
        case voice
    }

    public var kind: Kind
    public var fileId: String
    public var name: String
    public var mimeType: String
    public var size: Int?

    public init(kind: Kind, fileId: String, name: String, mimeType: String, size: Int?) {
        self.kind = kind
        self.fileId = fileId
        self.name = name
        self.mimeType = mimeType
        self.size = size
    }
}

public struct TelegramBotIncoming: Equatable {
    public var caption: String
    public var notes: [String]
    public var files: [TelegramBotAttachment]
    public var voice: TelegramBotAttachment?
    public var languages: [String]
    public var album: String?

    public init(caption: String = "", notes: [String] = [], files: [TelegramBotAttachment] = [], voice: TelegramBotAttachment? = nil, languages: [String] = [], album: String? = nil) {
        self.caption = caption
        self.notes = notes
        self.files = files
        self.voice = voice
        self.languages = languages
        self.album = album
    }

    public var isPlainText: Bool {
        return notes.isEmpty && files.isEmpty && voice == nil
    }

    mutating func merge(_ part: TelegramBotIncoming) {
        caption = [caption, part.caption].filter { !$0.isEmpty }.joined(separator: "\n\n")
        notes += part.notes
        files += part.files
        voice = voice ?? part.voice
        if languages.isEmpty {
            languages = part.languages
        }
    }
}

public struct TelegramBotFile: Equatable {
    public var name: String
    public var mimeType: String
    public var data: Data

    public init(name: String, mimeType: String, data: Data) {
        self.name = name
        self.mimeType = mimeType
        self.data = data
    }
}

public struct TelegramBotPublicScope: Equatable {
    public var chat: String?
    public var digests: [String]

    public init(chat: String?, digests: [String] = []) {
        self.chat = chat
        self.digests = digests
    }
}

public struct TelegramBotRequest: Equatable {
    public var text: String
    public var own: String?
    public var files: [TelegramBotFile] = []
    public var audio: Data?
    public var languages: [String] = []
    public var chat: String?
    public var temporary = false
    public var fresh = false
    public var outside: String?
    public var restricted = false
    public var publicScope: TelegramBotPublicScope?
    public var outsidePrivate = true
    public var command = false
    public var filesFromOthers = false

    public init(text: String) {
        self.text = text
    }
}

public enum TelegramBotMedia {
    public static let downloadLimit = 20 * 1024 * 1024
    static let vcardLimit = 1500

    public static func parse(_ message: [String: Any], caption: String) -> TelegramBotIncoming? {
        var incoming = TelegramBotIncoming(caption: caption)
        if let code = (message["from"] as? [String: Any])?["language_code"] as? String, !code.isEmpty {
            incoming.languages = [code]
        }
        incoming.album = message["media_group_id"] as? String
        if let sizes = message["photo"] as? [[String: Any]], let best = sizes.filter({ $0["file_id"] is String }).max(by: { area($0) < area($1) }) {
            incoming.files.append(attachment(.photo, best, name: "photo.jpg", mime: "image/jpeg", fixed: true))
        }
        if let animation = message["animation"] as? [String: Any] {
            incoming.files.append(attachment(.animation, animation, name: "animation.mp4", mime: "video/mp4"))
        } else if let document = message["document"] as? [String: Any] {
            incoming.files.append(attachment(.document, document, name: "file", mime: "application/octet-stream"))
        }
        if let video = message["video"] as? [String: Any] {
            incoming.files.append(attachment(.video, video, name: "video.mp4", mime: "video/mp4"))
        }
        if let note = message["video_note"] as? [String: Any] {
            incoming.files.append(attachment(.videoNote, note, name: "video-note.mp4", mime: "video/mp4", fixed: true))
        }
        if let audio = message["audio"] as? [String: Any] {
            let mime = audio["mime_type"] as? String ?? "audio/mpeg"
            incoming.files.append(attachment(.audio, audio, name: mime == "audio/mp4" || mime == "audio/x-m4a" ? "audio.m4a" : "audio.mp3", mime: mime))
            let title = [audio["performer"] as? String, audio["title"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " – ")
            if !title.isEmpty {
                incoming.notes.append("[Audio file: \(title)\(duration(audio).map { ", \($0)" } ?? "")]") //TODOLANG
            }
        }
        if let voice = message["voice"] as? [String: Any], voice["file_id"] is String {
            incoming.voice = attachment(.voice, voice, name: "voice.ogg", mime: "audio/ogg", fixed: true)
        }
        if let sticker = message["sticker"] as? [String: Any] {
            let animated = sticker["is_animated"] as? Bool == true
            let video = sticker["is_video"] as? Bool == true
            incoming.files.append(attachment(.sticker, sticker, name: animated ? "sticker.tgs" : video ? "sticker.webm" : "sticker.webp", mime: animated ? "application/x-tgsticker" : video ? "video/webm" : "image/webp", fixed: true))
            let emoji = (sticker["emoji"] as? String).map { " \($0)" } ?? ""
            let set = (sticker["set_name"] as? String).map { " from the set “\($0)”" } ?? ""
            incoming.notes.append("[A sticker\(emoji)\(set)]") //TODOLANG
        }
        if let venue = message["venue"] as? [String: Any] {
            let point = coordinates(venue["location"] as? [String: Any])
            let title = [venue["title"] as? String, venue["address"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            incoming.notes.append("[A shared place: \(title)\(point.map { " — \($0)" } ?? "")]") //TODOLANG
        } else if let location = message["location"] as? [String: Any], let point = coordinates(location) {
            let live = (location["live_period"] as? NSNumber).map { _ in "live " } ?? ""
            let accuracy = (location["horizontal_accuracy"] as? NSNumber).map { " (±\(Int($0.doubleValue)) m)" } ?? ""
            incoming.notes.append("[A shared \(live)location: \(point)\(accuracy)]") //TODOLANG
        }
        if let contact = message["contact"] as? [String: Any] {
            let name = [contact["first_name"] as? String, contact["last_name"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            var line = "[A shared contact: \(name.isEmpty ? "no name" : name)\((contact["phone_number"] as? String).map { ", \($0)" } ?? "")" //TODOLANG
            if let vcard = contact["vcard"] as? String, !vcard.isEmpty {
                line += "\nvCard:\n" + String(vcard.prefix(vcardLimit))
            }
            incoming.notes.append(line + "]")
        }
        if let poll = message["poll"] as? [String: Any] {
            let options = (poll["options"] as? [[String: Any]] ?? []).map { option in
                "- \(option["text"] as? String ?? "")\((option["voter_count"] as? NSNumber).map { " (\($0.intValue))" } ?? "")"
            }
            var traits = [poll["type"] as? String == "quiz" ? "quiz" : "poll"] //TODOLANG
            if poll["is_anonymous"] as? Bool == true {
                traits.append("anonymous") //TODOLANG
            }
            if poll["allows_multiple_answers"] as? Bool == true {
                traits.append("several answers allowed") //TODOLANG
            }
            if poll["is_closed"] as? Bool == true {
                traits.append("closed") //TODOLANG
            }
            incoming.notes.append((["[A shared \(traits.joined(separator: ", ")): \(poll["question"] as? String ?? "")"] + options).joined(separator: "\n") + "]") //TODOLANG
        }
        if let dice = message["dice"] as? [String: Any], let value = (dice["value"] as? NSNumber)?.intValue {
            incoming.notes.append("[Sent \(dice["emoji"] as? String ?? "🎲"), it landed on \(value)]") //TODOLANG
        }
        return incoming.isPlainText ? nil : incoming
    }

    static func attachment(_ kind: TelegramBotAttachment.Kind, _ object: [String: Any], name: String, mime: String, fixed: Bool = false) -> TelegramBotAttachment {
        let given = fixed ? nil : (object["file_name"] as? String).map(UploadStore.fileName)
        let type = fixed ? mime : (object["mime_type"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? mime
        return TelegramBotAttachment(kind: kind, fileId: object["file_id"] as? String ?? "", name: given ?? name, mimeType: type, size: (object["file_size"] as? NSNumber)?.intValue)
    }

    static func area(_ size: [String: Any]) -> Int {
        let pixels = ((size["width"] as? NSNumber)?.intValue ?? 0) * ((size["height"] as? NSNumber)?.intValue ?? 0)
        return pixels == 0 ? (size["file_size"] as? NSNumber)?.intValue ?? 0 : pixels
    }

    static func coordinates(_ location: [String: Any]?) -> String? {
        guard let latitude = (location?["latitude"] as? NSNumber)?.doubleValue, let longitude = (location?["longitude"] as? NSNumber)?.doubleValue else {
            return nil
        }
        return String(format: "%.5f, %.5f", latitude, longitude) + " https://maps.apple.com/?ll=\(latitude),\(longitude)"
    }

    static func duration(_ object: [String: Any]) -> String? {
        guard let seconds = (object["duration"] as? NSNumber)?.intValue, seconds > 0 else {
            return nil
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public static func megabytes(_ bytes: Int) -> String {
        return String(format: "%.1f", Double(bytes) / 1_048_576)
    }
}

public struct TelegramBotForm: Equatable {
    public struct Field: Equatable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public var fields: [Field]
    public var fileField: String
    public var file: TelegramBotFile

    public init(fields: [Field], fileField: String, file: TelegramBotFile) {
        self.fields = fields
        self.fileField = fileField
        self.file = file
    }

    public static func boundary() -> String {
        return "dictator-" + UUID().uuidString
    }

    public func body(boundary: String) -> Data {
        var body = Data()
        for field in fields {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(TelegramBotForm.quoted(field.name))\"\r\n\r\n\(field.value)\r\n".utf8)
        }
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(TelegramBotForm.quoted(fileField))\"; filename=\"\(TelegramBotForm.quoted(file.name))\"\r\nContent-Type: \(TelegramBotForm.mediaType(file.mimeType))\r\n\r\n".utf8)
        body += file.data
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        return body
    }

    static func quoted(_ text: String) -> String {
        return String(String.UnicodeScalarView(text.unicodeScalars.map { $0 == "\"" || $0 == "\\" || $0.value < 0x20 || $0.value == 0x7F || $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator ? "_" : $0 }))
    }

    static func mediaType(_ type: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$&^_.+-/")
        guard !type.isEmpty, type.count <= 100, type.allSatisfy(allowed.contains), type.split(separator: "/").count == 2 else {
            return "application/octet-stream"
        }
        return type
    }
}

public enum TelegramBotOutgoing {
    public static let captionLimit = 1024
    public static let photoLimit = 10 * 1024 * 1024

    public enum Step: Equatable {
        case upload(method: String, form: TelegramBotForm)
        case text(String)
    }

    public static func plan(_ params: [String: Any], chat: Int64) -> [Step] {
        let caption = (params["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let widget = params["widget"] as? [String: Any] {
            let title = caption.isEmpty ? (widget["name"] as? String).flatMap { $0.isEmpty ? nil : "“\($0)”" } ?? "A widget" : caption //TODOLANG
            return [.text(CoreL10n.tr("telegramBotMedia.this.is.an.interactive.widget.only.telegram.on", CoreL10n.argument(title)))] //TODOLANG
        }
        guard let file = params["file"] as? [String: Any] else {
            return caption.isEmpty ? [] : [.text(caption)]
        }
        guard let encoded = file["data"] as? String, let data = Data(base64Encoded: encoded) else {
            return []
        }
        let name = UploadStore.fileName(file["name"] as? String ?? "file")
        let mime = (file["mime"] as? String ?? "").lowercased()
        let voice = file["voice"] as? [String: Any]
        let (method, field) = kind(mime: mime, bytes: data.count, voice: voice != nil)
        var fields = [TelegramBotForm.Field(name: "chat_id", value: String(chat))]
        if let seconds = (voice?["duration"] as? NSNumber)?.intValue {
            fields.append(.init(name: "duration", value: String(seconds)))
        }
        if method == "sendVideo" {
            fields.append(.init(name: "supports_streaming", value: "true"))
        }
        let fits = !caption.isEmpty && caption.utf16.count <= captionLimit
        if fits {
            fields.append(.init(name: "caption", value: caption))
        }
        var steps: [Step] = [.upload(method: method, form: TelegramBotForm(fields: fields, fileField: field, file: TelegramBotFile(name: name, mimeType: mime.isEmpty ? "application/octet-stream" : mime, data: data)))]
        if !caption.isEmpty, !fits {
            steps.append(.text(caption))
        }
        return steps
    }

    static func kind(mime: String, bytes: Int, voice: Bool) -> (method: String, field: String) {
        if voice {
            return ("sendVoice", "voice")
        }
        switch mime {
        case "image/jpeg", "image/jpg", "image/png":
            return bytes <= photoLimit ? ("sendPhoto", "photo") : ("sendDocument", "document")
        case "image/gif":
            return ("sendAnimation", "animation")
        case "audio/mpeg", "audio/mp3", "audio/mp4", "audio/x-m4a", "audio/m4a":
            return ("sendAudio", "audio")
        case "video/mp4":
            return ("sendVideo", "video")
        default:
            return ("sendDocument", "document")
        }
    }

    static func asDocument(_ form: TelegramBotForm) -> TelegramBotForm {
        var document = form
        document.fileField = "document"
        document.fields = form.fields.filter { $0.name == "chat_id" || $0.name == "caption" }
        return document
    }
}

public enum TelegramBotLanguages {
    private static let aliases: [String: String] = ["nb": "no", "iw": "he", "fil": "tl", "jv": "jw"]
    private static let lock = NSLock()
    private static var keyboards: [String] = []

    public static func code(_ identifier: String) -> String? {
        let base = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? ""
        guard (2 ... 3).contains(base.count), base.allSatisfy({ $0.isLetter && $0.isASCII }) else {
            return nil
        }
        return aliases[base] ?? base
    }

    public static func candidates(owner: [String], mac: [String]) -> [String] {
        var result: [String] = []
        for identifier in mac {
            if let code = code(identifier), !result.contains(code) {
                result.append(code)
            }
        }
        guard !result.isEmpty else {
            return []
        }
        for identifier in owner {
            if let code = code(identifier), !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }

    public static func mac() -> [String] {
        refreshKeyboards()
        lock.lock()
        defer { lock.unlock() }
        return Locale.preferredLanguages + keyboards
    }

    public static func refreshKeyboards() {
        let read = {
            let found = DictationLanguageCandidates.keyboardLanguages()
            lock.lock()
            keyboards = found
            lock.unlock()
        }
        if Thread.isMainThread {
            read()
        } else {
            DispatchQueue.main.async(execute: read)
        }
    }
}
