import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import InputTextView
import LoomCore
import LoomUI

enum ChatInputDocumentKinds {
    static let recordingPanelID = "chat.input.recording.panel"

    static func hasRequiredDocuments(load: (String) -> Document? = document) -> Bool {
        load("chat.input") != nil && load(recordingPanelID) != nil
    }

    static let ids: [String: String] = [
        "chat.input.state": "state",
        "chat.input.news": "news",
        "chat.input.selection": "selection",
        "chat.input.keyboard": "keyboard",
        "chat.input.chips": "chips",
        "chat.input.staged": "staged",
        "chat.input.accessory": "accessory",
        "chat.input.fieldbuttons": "fieldbuttons",
        "chat.input.iconbutton": "iconbutton",
        "chat.input.botmenu": "botmenu",
        "chat.input.icon": "icon",
        "chat.input.recordmode": "recordmode",
        "chat.input.paidstars": "paidstars",
        "chat.input.send": "send",
        "chat.input.sendcluster": "sendcluster",
        "chat.input.slowmode": "slowmode",
        "chat.input.recording": "recording",
        "chat.input.recording.trim": "recording.trim",
        "chat.input.trimpill": "trimpill",
        "chat.input.trimwave": "trimwave",
        "chat.input.glass": "glass",
        "chat.input.sendas": "sendas",
        recordingPanelID: "recording.panel",
        "chat.input.actionchips": "actionchips",
        "chat.input.transcription": "transcription",
        "chat.input.dictation.enhance": "dictation.enhance",
        "chat.input.transcription.aura": "transcription.aura",
        "chat.input.recording.round": "recording.round",
        "chat.input.recording.lock": "recording.lock",
    ]

    private static var bundled: [String: Document] = [:]
    private static var missing: Set<String> = []

    static func document(_ id: String) -> Document? {
        if let document = bundled[id] { return document }
        guard !missing.contains(id) else { return nil }
        do {
            let document = try LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
            bundled[id] = document
            return document
        } catch {
            NSLog("Loom screen %@ failed to load: %@", id, String(describing: error))
            missing.insert(id)
            return nil
        }
    }

    static func initialState(_ document: Document, state: [String: Value]) -> [String: Value] {
        var initial: [String: Value] = [:]
        for slot in document.state {
            initial[slot.name] = state[slot.name] ?? slot.initial
        }
        return initial
    }
}

enum ChatInputPartHandlers {
    static let setters: [String: [String: [String]]] = [
        "state": ["update": ["s"], "press": ["pressed"]],
        "news": ["update": ["s"]],
        "selection": ["update": ["s"], "hold": ["held"], "glass": ["glass"]],
        "chips": ["update": ["c"]],
        "staged": ["update": ["s"]],
        "accessory": ["update": ["acc"]],
        "fieldbuttons": ["update": ["s"]],
        "iconbutton": ["update": ["s"]],
        "botmenu": ["update": ["s"]],
        "icon": ["update": ["s"]],
        "recordmode": ["update": ["s"]],
        "paidstars": ["update": ["p"]],
        "send": ["update": ["s"], "fly": ["flight"], "field": ["shown"], "press": ["pressed"], "capsule": ["capsule"], "show": ["shown", "flight"]],
        "sendcluster": ["cluster": ["c"], "parts": ["vo", "sp", "st", "ic", "sl"], "sendBuild": ["s", "capsule", "shown", "pressed", "sp"], "update": ["s"], "fly": ["flight"], "field": ["shown"], "press": ["pressed"], "capsule": ["capsule"], "show": ["shown", "flight"]],
        "slowmode": ["update": ["s"]],
        "recording": ["update": ["s"], "timer": ["timer"], "blink": ["blink"]],
        "recording.trim": ["update": ["t"], "progress": ["progress"], "motion": ["m"]],
        "trimwave": ["update": ["w"], "progress": ["progress"]],
        "glass": ["update": ["g", "a", "t", "v", "b", "k"], "glass": ["g"]],
        "sendas": ["update": ["s"]],
        "recording.panel": ["update": ["s"], "timer": ["timer"], "blink": ["blink"], "progress": ["progress"]],
        "actionchips": ["update": ["c"]],
        "transcription": ["update": ["s"]],
        "dictation.enhance": ["update": ["e"]],
        "transcription.aura": ["update": ["a"]],
        "recording.round": ["update": ["s"]],
        "recording.lock": ["update": ["s"]],
    ]

    static func apply(kind: String, name: String, arguments: [Value], state: inout [String: Value]) -> Bool {
        func arg(_ i: Int) -> Value { i < arguments.count ? arguments[i] : .null }
        switch (kind, name) {
        case ("keyboard", "update"):
            state["motion"] = .int(0)
            state["kb"] = .record(LoomRecord(["width": arg(0), "scale": arg(1), "radius": arg(2), "rows": arg(3), "revision": arg(4)]))
            return true
        case ("keyboard", "resize"):
            var radius: Value = .null
            var rows: Value = .null
            var revision: Value = .null
            if case let .record(kb)? = state["kb"] {
                radius = kb["radius"] ?? .null
                rows = kb["rows"] ?? .null
                revision = kb["revision"] ?? .null
            }
            state["motion"] = arg(2)
            state["kb"] = .record(LoomRecord(["width": arg(0), "scale": arg(1), "radius": radius, "rows": rows, "revision": revision]))
            return true
        case ("trimpill", "update"):
            let value = arg(0)
            state["s"] = value
            if case let .record(s) = value, s["showText"] == .bool(true), let text = s["text"], text != .string("") {
                state["accessibilityDuration"] = text
            } else {
                state["accessibilityDuration"] = .null
            }
            return true
        default:
            guard let slots = setters[kind]?[name] else { return false }
            for (i, slot) in slots.enumerated() {
                state[slot] = arg(i)
            }
            return true
        }
    }
}

enum ChatInputDocumentUnique {
    static func objects<T>(_ items: [T?]) -> [T] {
        var seen = Set<ObjectIdentifier>()
        var result: [T] = []
        for item in items {
            guard let item, seen.insert(ObjectIdentifier(item as AnyObject)).inserted else { continue }
            result.append(item)
        }
        return result
    }
}
