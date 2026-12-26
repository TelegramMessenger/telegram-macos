import Foundation
import PlatformServices
import PlatformWindows
#if canImport(FoundationXML)
import FoundationXML
#endif

final class ToastDocument: NSObject, XMLParserDelegate {
    private(set) var texts: [String] = []
    private var elements: [(name: String, attributes: [String: String])] = []
    private var isText = false

    init?(_ xml: String) {
        super.init()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil, elements.first?.name == "toast" else { return nil }
    }

    func attributes(_ name: String) -> [[String: String]] { elements.filter { $0.name == name }.map(\.attributes) }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        elements.append((name, attributes))
        isText = name == "text"
        if isText { texts.append("") }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { isText = false }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isText { texts[texts.count - 1] += string }
    }
}

final class FakeToasts: WindowsToastBus {
    enum Failure: Error {
        case content
        case size
        case tag
        case refused
    }

    var setting = WindowsToastSetting.enabled
    var unrestricted = true
    var refuses = false
    var hidesList = false
    private(set) var posted: [WindowsToast] = []
    private(set) var shown: [WindowsToast] = []
    private(set) var questions = 0
    private var handlers: [UUID: (String, String?) -> Void] = [:]

    var isUnrestricted: Bool { questions += 1; return unrestricted }
    var observers: Int { handlers.count }
    var titles: [String] { shown.map { ToastDocument($0.xml)?.texts.first ?? "" } }
    var silent: [Bool] { shown.map { ToastDocument($0.xml)?.attributes("audio") == [["silent": "true"]] } }

    func observe(_ activated: @escaping (String, String?) -> Void) -> PlatformObservation {
        let id = UUID()
        handlers[id] = activated
        return PlatformBlockObservation { [weak self] in self?.handlers[id] = nil }
    }

    func show(_ toast: WindowsToast) throws {
        guard !refuses else { throw Failure.refused }
        guard ToastDocument(toast.xml) != nil else { throw Failure.content }
        guard toast.xml.utf8.count <= WindowsToast.sizeLimit else { throw Failure.size }
        guard toast.tag.utf16.count <= 64, toast.group.utf16.count <= 64 else { throw Failure.tag }
        posted.append(toast)
        remove(tag: toast.tag, group: toast.group)
        shown.append(toast)
    }

    func shownTags(in group: String) throws -> Set<String> {
        guard !hidesList else { throw Failure.refused }
        return Set(shown.filter { $0.group == group }.map(\.tag))
    }

    func remove(tag: String, group: String) { shown.removeAll { $0.tag == tag && $0.group == group } }

    func removeAll() { shown = [] }

    func dismiss(_ title: String) { shown.removeAll { ToastDocument($0.xml)?.texts.first == title } }

    func arguments(_ title: String, button: String? = nil) -> String {
        guard let toast = shown.last(where: { ToastDocument($0.xml)?.texts.first == title }), let document = ToastDocument(toast.xml) else { return "" }
        guard let button = button else { return document.attributes("toast").first?["launch"] ?? "" }
        return document.attributes("action").first { $0["content"] == button }?["arguments"] ?? ""
    }

    func activate(_ title: String, button: String? = nil, input: String? = nil) {
        let arguments = self.arguments(title, button: button)
        dismiss(title)
        emit(arguments, input)
    }

    func emit(_ arguments: String, _ input: String? = nil) { Array(handlers.values).forEach { $0(arguments, input) } }
}

final class PlainToasts: WindowsToastBus {
    private let toasts: FakeToasts

    init(_ toasts: FakeToasts) { self.toasts = toasts }

    var setting: WindowsToastSetting { toasts.setting }

    func observe(_ activated: @escaping (String, String?) -> Void) -> PlatformObservation { toasts.observe(activated) }
    func show(_ toast: WindowsToast) throws { try toasts.show(toast) }
    func shownTags(in group: String) throws -> Set<String> { try toasts.shownTags(in: group) }
    func remove(tag: String, group: String) { toasts.remove(tag: tag, group: group) }
    func removeAll() { toasts.removeAll() }
}

final class PlayedSounds: PlatformSounds {
    private(set) var played: [String] = []

    func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
    func beep() {}
    func playSystemSound(contentsOf url: URL) -> Bool { played.append(url.path); return true }
    func sound(named name: String) -> PlatformSound? { played.append(name); return nil }
    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { nil }
    func sound(data: Data) -> PlatformSound? { nil }
}
