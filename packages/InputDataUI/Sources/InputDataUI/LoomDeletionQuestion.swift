import LoomCore
import PlatformServices

extension LoomAppUI {
    public struct DeletionNotice {
        public let title, forEveryone, forMe: String
    }

    private static let deletion = LoomDocumentEvaluator(
        id: "chat.delete.confirm", document: try? LoomScreenSource.bundled(id: "chat.delete.confirm", bundle: .module).bundledDocument(),
        environment: { LoomMenuHost.Strings() }, libraries: .standard, trust: .app)

    public static func askToDelete(_ question: Value, for window: PlatformWindow, reply: @escaping (_ everyone: Bool, _ notice: DeletionNotice) -> Void) {
        guard case let .record(texts)? = deletion.value("format", [question], slot: "output"), case let .record(lockdown)? = texts["lockdown"],
              let title = texts["title"]?.asString, let text = texts["text"]?.asString, let ok = texts["ok"]?.asString,
              let noticeTitle = lockdown["title"]?.asString, let forEveryone = lockdown["forEveryone"]?.asString, let forMe = lockdown["forMe"]?.asString else { return }
        ask(text, title: title, ok: ok, cancel: texts["cancel"]?.asString, option: texts["option"]?.asString, checked: texts["checked"]?.isTruthy == true, destructive: true, for: window) { answer in
            if answer.ok { reply(answer.checked, .init(title: noticeTitle, forEveryone: forEveryone, forMe: forMe)) }
        }
    }
}
