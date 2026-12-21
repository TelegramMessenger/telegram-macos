import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomTelegram
import LoomTelegramAddons
import LoomTelegramAPI

enum StudioCapabilities {
    static let topics = ["overview", "points", "permissions", "telegram", "images", "libraries", "views", "design", "language", "tests", "examples", "screens", "limits"]

    struct Point: Decodable {
        let point: LoomPluginPoint
        let place: String
        let context: String
        let asks: String
    }

    typealias PlatformRule = TelegramUnavailableArea

    static let points = StudioResources.decode([Point].self, "extension-points.json")

    static var describedPoints: [Point] {
        var out = points
        for point in LoomPluginPoint.allCases where !point.background && !points.contains(where: { $0.point == point }) {
            var place = "A foreground \(point.rawValue) place declared in plugin.json extensions."
            if let permission = point.surfacePermission { place += " Needs \(permission)." }
            out.append(Point(point: point, place: place, context: "peerId when opened from a chat", asks: ""))
        }
        return out
    }

    static var permissionRows: [(String, String)] {
        var rows = Set(TelegramReadSource.allCases.map { $0.permission.rawValue }).sorted().map { ($0, "Read \($0.replacingOccurrences(of: ".read", with: "")) data through telegram.* functions marked with it.") }
        for permission in TelegramWritePermission.all.sorted(by: { $0.rawValue < $1.rawValue }) {
            rows.append((permission.rawValue, "Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal."))
        }
        rows.append(("store", "Private key-value storage for this add-on (import store) that persists between sessions: notes, settings, counters."))
        rows.append(("network:<host>", "HTTPS GET to this exact lowercase DNS host."))
        rows.append(("assets.3d", "Render bundled USDZ or OBJ models in foreground Scene3D views. Declare a publisher reason and provide verified asset or package hashes."))
        rows.append(("notifications", "plugin.notify(text) shows a short notice attributed to the add-on (at most every 30 s)."))
        rows.append((LoomPluginManifest.overlayPermission, "Draw overlay entries over their target screen or window. Clicks pass through to the screen below."))
        return rows
    }

    static func signature(_ name: String, parameters: [TelegramReadParameter], type: (TelegramReadParameter.Kind) -> String) -> String {
        let params = parameters.map { parameter -> String in
            var text = parameter.name + ": " + type(parameter.kind)
            if parameter.nullable { text += "?" }
            if parameter.omittable { text = "[" + text + "]" }
            return text
        }
        return name + "(" + params.joined(separator: ", ") + ")"
    }

    static func text(_ topic: String) -> String? {
        switch topic {
        case "overview": return overview
        case "points": return pointsText
        case "permissions": return permissionsText
        case "telegram": return telegramText
        case "images": return imagesText
        case "libraries": return LoomDocs.librariesReference(LoomPluginLibraries.declarations())
        case "views": return viewsText
        case "design": return designText
        case "language": return LoomDocs.languageReference + "\n\n" + addonLanguageNotes
        case "tests": return testsText
        case "examples": return examplesText
        case "screens": return screensText
        case "limits": return limitsText
        default: return nil
        }
    }

    static func writePermissions(_ operation: TelegramWriteOperation) -> String {
        if operation == .undo { return "grant used for the original write" }
        return operation.acceptedPermissions.map(\.rawValue).sorted().joined(separator: " or ")
    }

    static let platformRules: [PlatformRule] = [
        PlatformRule(name: "builtInScreens",
                     covers: ["smaller chat list", "compact chat list", "dense", "row height", "font size", "redesign", "spacing"],
                     summary: "Add-ons can't change the layout of Telegram's own screens (chat list rows, fonts, spacing); they add panels, buttons, badges and widgets through extension points. Built-in screens change with loom_read_screen and loom_write_screen."),
        PlatformRule(name: "backgroundWrites",
                     covers: ["auto send", "auto reply", "automatic reply", "background send"],
                     summary: "Background entries (timer, newMessage, messageDelete, reaction, call) can't call telegram.write.*; every write needs a foreground button and the user's approval in Telegram. Pair a watcher notice with a foreground reply button.")
    ]

    static func search(_ query: String) -> [String: Any] {
        StudioLookup.reply(query)
    }

    static let overview = StudioResources.text("overview.md", fields: [
        ("starters", StudioTemplates.kinds.map { "- \($0.kind): \($0.summary)" }.joined(separator: "\n")),
        ("nodes", "\(LoomPluginBudget.initial.nodes)"),
        ("liveElements", "\(LoomPluginLimits.liveElements)")
    ])

    static var pointsText: String {
        StudioResources.text("points.md", fields: [
            ("tableRows", describedPoints.map { "| \($0.point.rawValue) | \($0.place) | \($0.context) | \($0.asks) |\n" }.joined()),
            ("overlayInteractionGuide", LoomPluginOverlayProfile.interactionGuide),
            ("overlayTargets", LoomPluginOverlayTarget.documented.map { "- \($0.target): \($0.covers)." }.joined(separator: "\n"))
        ])
    }

    static var permissionsText: String {
        StudioResources.text("permissions.md", fields: [
            ("tableRows", permissionRows.map { "| \($0.0) | \($0.1) |\n" }.joined())
        ])
    }

    static var recordsText: String {
        [("peer", "Peer"), ("chat row", "Chat"), ("message", "Message"), ("media", "Media")].map { label, name in
            label + " {" + (RecordNames.known.first { $0.0 == name }?.1.sorted() ?? []).joined(separator: ", ") + "}"
        }.joined(separator: "; ")
    }

    static var peerIdFields: [String] {
        var fields: [String] = []
        for name in ["Peer", "Chat", "Message"] {
            guard let record = TelegramAPICatalog.record(named: name) else { continue }
            for field in record.fields where field.type == "PeerID" { fields.append(name + "." + field.name) }
            for field in record.fields where field.type == "Peer" { fields.append(name + "." + field.name + ".id") }
        }
        return fields
    }

    static var imagesSummary: String {
        var lines: [String] = []
        for form in LoomPluginImageHandle.forms {
            let carried = form.name == "avatar" ? form.carriedBy + " (" + peerIdFields.joined(separator: ", ") + ")" : form.carriedBy
            lines.append("Image(\(form.handle)) shows \(form.shows); take it from \(carried); needs \(form.anyOf.joined(separator: " or ")).")
        }
        lines.append("Telegram images arrive at most \(LoomPluginImageHandle.maxPixelSize) px: size with .frame(width:, height:), round with .cornerRadius.")
        let formats = LoomPluginAssetImages.formats.joined(separator: "/")
        lines.append("Bundled: Image(\"name.png\") shows assets/name.png from the package (\(formats), up to \(LoomPluginAssetImages.maxBytes / 1024) KB and \(LoomPluginAssetImages.maxPixelSize) px; \(LoomPluginAssetImages.maxTotalPixels / (1024 * 1024)) MP decoded per view).")
        lines.append("No image yet for \(LoomPluginImageHandle.missing): show their kind, title or mimeType as text.")
        return lines.joined(separator: " ")
    }

    static var imagesText: String {
        var out = "## Images\n\n| Image(handle) | shows | take it from | needs one of |\n|---|---|---|---|\n"
        for form in LoomPluginImageHandle.forms {
            let carried = form.name == "avatar" ? form.carriedBy + ": " + peerIdFields.joined(separator: ", ") : form.carriedBy
            out += "| `Image(\(form.handle))` | \(form.shows) | \(carried) | \(form.anyOf.joined(separator: ", ")) |\n"
        }
        let formats = LoomPluginAssetImages.formats.joined(separator: ", ")
        out += "| `Image(\"name.png\")` | assets/name.png bundled in the package | \(formats), up to \(LoomPluginAssetImages.maxBytes / 1024) KB and \(LoomPluginAssetImages.maxPixelSize) px | none |\n\n"
        out += "Telegram images arrive at most \(LoomPluginImageHandle.maxPixelSize) px and all images in a view decode to at most \(LoomPluginAssetImages.maxTotalPixels / (1024 * 1024)) MP. Size them with .frame(width:, height:) and round avatars with .cornerRadius. A handle the add-on may not see, or one without its permission, draws nothing. There is no image yet for \(LoomPluginImageHandle.missing); show their kind, title or mimeType as text.\n\n"
        return out
    }

    static var telegramText: String {
        var out = "# Telegram data (import telegram)\n\nUse as a live source: `state chats = nil from telegram.chats.list(folder: \"root\", count: 30)`. Results re-arrive when data changes. Arguments in [] can be omitted; ? accepts nil. Records: \(recordsText); chat list {items, hasEarlier, hasLater, isLoading}; messages.search {messages, totalCount, isComplete}; folder {id, title, emoticon} (use telegram.chats.folderChats to read chats in a custom folder). Counts are 1–200, folder is \"root\" or \"archive\".\n\n"
        out += imagesText
        let grouped = Dictionary(grouping: TelegramReadSource.allCases, by: { $0.permission.rawValue })
        for permission in grouped.keys.sorted() {
            out += "## \(permission)\n\n"
            for source in grouped[permission]!.sorted(by: { $0.rawValue < $1.rawValue }) {
                out += "- `\(signature(source.rawValue, parameters: source.parameters) { "\($0)" })` — \(source.summary)\n"
            }
            out += "\n"
        }
        out += "## Confirmed writes\n\nUse await from a user-triggered foreground action with the matching granted permission. Every proposal requires the user's approval in Telegram's app-owned write sheet. The app currently declines forwarding because it cannot verify the exact preview.\n\n"
        for operation in TelegramWriteOperation.allCases {
            out += "- `\(operation.rawValue)` — \(operation.title) (\(writePermissions(operation))).\n"
        }
        out += "\nPayments, wallets, phone numbers and secret chats are unavailable to add-ons.\n"
        return out
    }

    static var allowedViews: [String] { LoomPluginRuntime.allowedViews }

    static var designText: String {
        if let addons = LoomDesignGuide.addons { return addons }
        let names = LoomAddonPrelude.components.joined(separator: ", ")
        return "# Telegram look for add-ons\n\nBuild views from Telegram's components: \(names)."
    }

    static var viewsText: String {
        StudioResources.text("views.md", fields: [
            ("views", allowedViews.joined(separator: ", ")),
            ("addonComponents", LoomAddonPrelude.components.joined(separator: ", ")),
            ("surfaceGuide", LoomSandboxViews.surfaceGuide),
            ("effectsGuide", LoomSandboxViews.effectsGuide),
            ("unavailablePluginViews", LoomSandboxViews.notAllowed(.plugin)),
            ("overlayViews", LoomSandboxViews.allowedViews(.overlay).joined(separator: ", ")),
            ("shaders", LoomShaderCode.curated.sorted().joined(separator: ", ")),
            ("overlayGuide", LoomPluginOverlayProfile.guide),
            ("unavailableOverlayViews", LoomSandboxViews.notAllowed(.overlay)),
            ("loomReference", LoomDocs.reference(prelude: nil, components: nil, host: LoomDocs.HostVocabulary()))
        ])
    }

    static let addonLanguageNotes = StudioResources.text("language-notes.md", fields: [
        ("rememberedKeys", "\(LoomPluginLimits.rememberedKeys)"),
        ("rememberedValueBytes", "\(LoomPluginLimits.rememberedValueBytes)")
    ])

    static let testsText = StudioResources.text("tests.md")

    static var examplesText: String {
        "# Starters (addon_new kind)\n\n" + StudioTemplates.kinds.map { $0.guideSection + "\n\n" }.joined()
    }

    static let screensText = StudioResources.text("screens.md")

    static let limitsText = StudioResources.text("limits.md", fields: [
        ("documents", "\(LoomPluginLimits.documents)"),
        ("extensions", "\(LoomPluginLimits.extensions)"),
        ("nodes", "\(LoomPluginBudget.initial.nodes)"),
        ("expressions", "\(LoomPluginBudget.initial.expressions)"),
        ("actions", "\(LoomPluginBudget.initial.actions)"),
        ("sources", "\(LoomPluginBudget.initial.sources)"),
        ("stateSlots", "\(LoomPluginBudget.initial.stateSlots)"),
        ("documentKB", "\(LoomPluginBudget.initial.documentBytes / 1024)"),
        ("liveElements", "\(LoomPluginLimits.liveElements)"),
        ("stateMB", "\(LoomPluginLimits.stateBytes / (1024 * 1024))"),
        ("slowUpdatesInARow", "\(LoomPluginLimits.slowUpdatesInARow)"),
        ("slowUpdateMilliseconds", "\(Int(LoomPluginLimits.slowUpdateMilliseconds))"),
        ("maxUpdateMilliseconds", "\(Int(LoomPluginLimits.maxUpdateMilliseconds))"),
        ("responseMB", "\(LoomPluginLimits.telegramResponseBytes / (1024 * 1024))"),
        ("hostImagePixels", "\(LoomPluginLimits.hostImagePixelDimension)"),
        ("imageMP", "\(LoomPluginLimits.imagePixelsPerView / (1024 * 1024))"),
        ("overlayEntries", "\(LoomPluginLimits.overlayEntries)"),
        ("overlaysPerTarget", "\(LoomPluginLimits.overlaysPerTarget)"),
        ("overlayLiveElements", "\(LoomPluginLimits.overlayLiveElements)"),
        ("overlayEmitters", "\(LoomPluginLimits.overlayEmitters)"),
        ("overlayParticles", "\(LoomPluginLimits.overlayParticles)"),
        ("overlayShaders", "\(LoomPluginLimits.overlayShaders)"),
        ("overlayScenes", "\(LoomPluginLimits.overlayScenes)")
    ])
}
