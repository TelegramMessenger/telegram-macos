import argparse
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument("--scratch", type=Path, required=True)
args = parser.parse_args()
repo = Path(__file__).resolve().parents[2]
args.scratch.mkdir(parents=True, exist_ok=True)
model = (repo / "packages/ChatHistoryModel/Sources/ChatHistoryModel/ChatMessageIndexes.swift").read_text()
model = model[model.index("public struct CodeSyntaxThemeKey"):]
bridge = (repo / "packages/InstantPageRendering/Sources/InstantPageRendering/CodeSyntax.swift").read_text()
syntax = bridge[bridge.index("    public static func syntax("):bridge.index("    public static func cachedSyntax(")].replace("public static func", "static func")
controller = (repo / "packages/ChatUI/Sources/ChatUI/ChatController+MessageBlocksActions.swift").read_text()
callback_start = controller.index("signal.startStrict(next: { [weak self] result in", controller.index("chatInteraction.interactionEnqueueCodeSyntax"))
callback = controller[callback_start + len("signal.startStrict(next: "):controller.index("            })", callback_start) + len("            }")]
value_equatable = (repo / "packages/IdentifiedEquatable/Sources/IdentifiedEquatable/ValueEquatable.swift").read_text()
source = value_equatable + r'''
import Cocoa
public struct MessageId: Hashable {
    let value: Int
}
extension NSColor {
    var hexString: String { description }
}
struct SyntaxterTheme {}
struct CodeHighlightSpan {}
final class CodeHighlightClient {
    static let shared = CodeHighlightClient()
    var result: [CodeHighlightSpan]?
    func highlight(code: String, language: String, completion: ([CodeHighlightSpan]?) -> Void) {
        completion(result)
    }
}
final class CodeSyntax {
    static func attributed(code: String, spans: [CodeHighlightSpan], theme: SyntaxterTheme) -> NSAttributedString {
        NSAttributedString(string: code)
    }
'''+syntax+"\n}\n"+model+r'''
let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
func key(_ value: Int, dark: Bool = false, text: String = "let n = 1") -> CodeSyntaxKey {
    CodeSyntaxKey(messageId: MessageId(value: value), range: NSRange(location: 0, length: text.utf16.count), language: "swift", code: text, theme: CodeSyntaxThemeKey(dark: dark, textColor: .black, textFont: font, italicFont: font, mediumFont: font))
}
func result(_ text: String = "let n = 1") -> CodeSyntaxResult {
    CodeSyntaxResult(resut: NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.red]))
}
var completionCalled = false
CodeHighlightClient.shared.result = nil
CodeSyntax.syntax(code: "let n = 1", language: "swift", theme: SyntaxterTheme()) { value in
    precondition(value == nil)
    completionCalled = true
}
precondition(completionCalled)
CodeHighlightClient.shared.result = []
CodeSyntax.syntax(code: "let n = 1", language: "swift", theme: SyntaxterTheme()) { value in
    precondition(value?.string == "let n = 1")
}
print("2 failure-versus-empty-success bridge checks passed")

var cache = CodeSyntaxCache()
for value in 0..<256 {
    cache.insert(result(), for: key(value))
}
precondition(cache.values.count == 256)
precondition(cache.touch(key(0)))
cache.insert(result(), for: key(256))
precondition(cache.values.count == 256)
precondition(cache.values[key(0)] != nil)
precondition(cache.values[key(1)] == nil)
precondition(cache.values[key(256)] != nil)
for value in 257..<1024 {
    cache.insert(result(), for: key(value))
}
precondition(cache.values.count == 256)
precondition(cache.values[key(1023)] != nil)
precondition(cache.values[key(256)] == nil)
print("2 count-bound LRU/continued-admission checks passed")

var byteCache = CodeSyntaxCache(maximumCount: 256, maximumBytes: 1600)
byteCache.insert(result(), for: key(1))
let cost = byteCache.byteCount
precondition(cost > 0)
byteCache.insert(result(), for: key(2))
precondition(byteCache.touch(key(1)))
byteCache.insert(result(), for: key(3))
precondition(byteCache.byteCount == cost * 2)
precondition(byteCache.values[key(1)] != nil)
precondition(byteCache.values[key(2)] == nil)
precondition(byteCache.values[key(3)] != nil)
let beforeOversize = byteCache
let huge = String(repeating: "x", count: 2000)
byteCache.insert(result(huge), for: key(9, text: huge))
precondition(byteCache == beforeOversize)
print("2 byte-bound/oversized-entry checks passed")

var replacements = CodeSyntaxCache()
replacements.insert(result(), for: key(1))
replacements.insert(result(), for: key(1, dark: true))
precondition(replacements.values.count == 1)
precondition(replacements.values[key(1)] == nil)
let edited = "var n = 2"
replacements.insert(result(edited), for: key(1, dark: true, text: edited))
precondition(replacements.values.count == 1)
precondition(replacements.values[key(1, dark: true)] == nil)
precondition(replacements.values[key(1, dark: true, text: edited)] != nil)
print("2 theme/edit replacement checks passed")

var retry = CodeSyntaxCache()
retry.insert(CodeSyntaxResult(resut: nil), for: key(7))
precondition(retry.values[key(7)] == nil)
retry.insert(result(), for: key(7))
precondition(retry.values[key(7)]?.resut != nil)
let original = retry
precondition(retry.touch(key(7)))
precondition(retry == original)
retry.insert(CodeSyntaxResult(resut: nil), for: key(7))
precondition(retry.values.isEmpty && retry.byteCount == 0)
retry.insert(result(), for: key(7))
precondition(retry.values.count == 1)
print("3 failure/retry/access-metadata checks passed")
'''
source += r'''
final class TrackingDisposable {
    var disposed = false
    func dispose() { disposed = true }
}
struct PresentationState {
    var codeSyntaxes = CodeSyntaxCache()
}
final class CompletionController {
    var codeSyntaxHighlightDisposables: [CodeSyntaxKey: TrackingDisposable] = [:]
    var state = PresentationState()
    var updates = 0
    func updateState(_ f: (PresentationState) -> PresentationState) {
        state = f(state)
        updates += 1
    }
    func completion(for key: CodeSyntaxKey) -> (CodeSyntaxResult) -> Void {
        return
'''+callback+r'''
    }
}
let controller = CompletionController()
let failedRequest = TrackingDisposable()
controller.codeSyntaxHighlightDisposables[key(7)] = failedRequest
controller.completion(for: key(7))(CodeSyntaxResult(resut: nil))
precondition(failedRequest.disposed)
precondition(controller.codeSyntaxHighlightDisposables.isEmpty)
precondition(controller.state.codeSyntaxes.values.isEmpty)
precondition(controller.updates == 0)
let retryRequest = TrackingDisposable()
controller.codeSyntaxHighlightDisposables[key(7)] = retryRequest
controller.completion(for: key(7))(result())
precondition(retryRequest.disposed)
precondition(controller.codeSyntaxHighlightDisposables.isEmpty)
precondition(controller.state.codeSyntaxes.values[key(7)] != nil)
precondition(controller.updates == 1)
controller.completion(for: key(8))(result())
precondition(controller.state.codeSyntaxes.values[key(8)] == nil)
precondition(controller.updates == 1)
print("3 controller failure/retry/obsolete-completion checks passed")
'''
source_path = args.scratch / "CodeHighlightChatCacheChecks.swift"
binary_path = args.scratch / "CodeHighlightChatCacheChecks"
source_path.write_text(source)
subprocess.run(["xcrun", "swiftc", "-O", "-module-cache-path", str(args.scratch / "module-cache"), str(source_path), "-o", str(binary_path)], check=True)
subprocess.run([str(binary_path)], check=True)
