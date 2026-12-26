import Foundation
import PlatformServices

enum WindowsWebScripts {
    static func bridge(_ name: String) -> String {
        """
        (() => {
            const channel = window.chrome && window.chrome.webview;
            if (!channel) return;
            const send = channel.postMessage.bind(channel), text = JSON.stringify, origin = String(self.origin);
            delete window.chrome.webview;
            const postMessage = body => {
                const fields = {__proto__: null};
                if (body !== null && typeof body === "object" && !Array.isArray(body))
                    for (const key of Object.keys(body)) if (typeof body[key] === "string") fields[key] = body[key];
                send(text({__proto__: null, origin, fields}));
            };
            window.navigation?.addEventListener("navigate", event => {
                if (event.destination.sameDocument) return;
                const source = event.sourceElement, name = source?.localName;
                const isForm = !!event.formData || name === "form" || !!source?.form;
                const isLink = name === "a" || name === "area" || event.userInitiated && !isForm;
                send(text({__proto__: null, notLink: isLink ? "" : event.destination.url}));
            });
            const handlers = Object.freeze({[\(literal(name))]: Object.freeze({postMessage})});
            Object.defineProperty(window, "webkit", {value: Object.freeze({messageHandlers: handlers})});
        })();
        """
    }

    static func wrapped(_ script: PlatformWebScript) -> String {
        let source = script.time == .documentStart ? script.source : "document.addEventListener(\"DOMContentLoaded\", () => {\n\(script.source)\n}, {once: true});"
        return script.mainFrameOnly ? "if (window === window.top) {\n\(source)\n}" : source
    }

    static func literal(_ value: String) -> String { json([value]).map { String($0.dropFirst().dropLast()) } ?? "\"\"" }

    static func json(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func object(_ text: String?) -> [String: Any]? {
        text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [String: Any]
    }

    static func function(_ body: String, _ arguments: [String: Any]) -> String? {
        let names = arguments.keys.sorted()
        guard let values = json(names.compactMap { arguments[$0] }) else { return nil }
        return "(async function(\(names.joined(separator: ", "))) {\n\(body)\n}).apply(undefined, \(values))"
    }

    static func result(_ answer: String?) -> Result<Any?, PlatformWebScriptError> {
        guard let answer = object(answer) else { return .failure(PlatformWebScriptError("The page didn't answer.")) }
        if let details = answer["exceptionDetails"] as? [String: Any] {
            let thrown = details["exception"] as? [String: Any]
            let message = thrown?["description"] as? String ?? thrown?["value"].map { "\($0)" } ?? details["text"] as? String ?? ""
            return .failure(PlatformWebScriptError(message.components(separatedBy: "\n    at ")[0]))
        }
        let value = (answer["result"] as? [String: Any])?["value"]
        return .success(value is NSNull ? nil : value)
    }
}
