import LoomApp
import PlatformServices

extension LoomAppUI {
    private static let deletion = LoomDocumentEvaluator(
        id: "chat.delete.confirm", document: try? LoomScreenSource.bundled(id: "chat.delete.confirm", bundle: .module).bundledDocument(),
        environment: { LoomStrings.shared }, libraries: .standard, trust: .app)

    public static func askToDelete(_ question: Value, for window: PlatformWindow, reply: @escaping (_ everyone: Bool, _ notice: LoomRecord) -> Void) {
        guard case let .record(spec)? = deletion.value("format", [question], slot: "output"), case let .record(notice)? = spec["lockdown"] else { return }
        ask(spec: .record(spec), for: window) { answer in
            if answer.ok { reply(answer.checked, notice) }
        }
    }
}
