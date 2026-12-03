from pathlib import Path
import subprocess
import sys
from harness import source

root = Path(__file__).resolve().parents[3]
output = Path(sys.argv[1]).resolve()
output.mkdir(parents=True, exist_ok=True)
model = (root / 'packages/DocumentXPC/Sources/DocumentXPC/DocumentNativeParsing.swift').read_text()
model = model[model.index('public struct DocumentContact:'):model.index('public struct DocumentPassport:')]
limits = (root / 'packages/DocumentXPC/Sources/DocumentXPC/DocumentContactWire.swift').read_text()
limits = limits[limits.index('public enum DocumentContactLimits'):limits.index('enum DocumentContactWire')]
stubs = '''
final class DocumentCancellation {
    var isCancelled = false
    func cancel() { isCancelled = true }
}
final class DocumentContactPreview {
    var value: DocumentContact?
    var isCancelled = false
    func cancel() { isCancelled = true }
}
final class DocumentClient {
    var cached: DocumentContact?
    var callbacks: [(DocumentContact?) -> Void] = []
    var tokens: [DocumentCancellation] = []
    let preview = DocumentContactPreview()
    func prefetchContact(message: String, vCard: String) -> DocumentContactPreview { preview }
    func cachedContact(vCard: String) -> DocumentContact? { cached }
    func parseContact(vCard: String, completion: @escaping (DocumentContact?) -> Void) -> DocumentCancellation {
        callbacks.append(completion)
        let token = DocumentCancellation()
        tokens.append(token)
        return token
    }
}
'''
checks = '''
func drain() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
let client = DocumentClient()
let row = Row(client: client)
var presentations = 0
row.context.window.onPresent = { _ in presentations += 1 }
row.tryPreview()
let first = row.context.window.modal!
precondition(presentations == 1 && first.value.isValid && first.value.fields[0].value == row.contact.phoneNumber, "Opening a preview must not wait for helper launch or its reply")
client.callbacks.removeFirst()(nil)
drain()
precondition(presentations == 1 && first.value.fields[0].value == row.contact.phoneNumber, "Failure must retain plain text without reopening the modal")
first.close()
row.contact.phoneNumber = String(repeating: "😀", count: 3000)
row.tryPreview()
precondition(row.context.window.modal!.value.isValid, "Fallback must remain bounded in UTF16 units")
client.callbacks.removeFirst()(nil)
drain()
let value = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")
row.tryPreview()
let old = row.context.window.modal!
client.callbacks.removeFirst()(value)
old.close()
row.tryPreview()
let current = row.context.window.modal!
drain()
precondition(old.value.givenName.isEmpty && current.value.givenName.isEmpty, "An old queued UI completion must not update after replacement")
client.callbacks.removeFirst()(value)
drain()
precondition(current.value.givenName == "Alice" && presentations == 4, "Validated fields must update the already displayed modal")
precondition(client.tokens.dropLast().allSatisfy { $0.isCancelled })
current.close()
row.tryPreview()
let dismissed = row.context.window.modal!
let dismissedCount = dismissed.updateCount
let dismissalToken = client.tokens.last!
dismissed.close()
precondition(dismissalToken.isCancelled, "Closing a modal must cancel its own request")
client.callbacks.removeFirst()(value)
drain()
precondition(dismissed.updateCount == dismissedCount, "A dismissed modal must ignore replies already queued on main")
row.tryPreview()
let replacement = client.tokens.last!
dismissed.close()
precondition(!replacement.isCancelled, "An old modal must not cancel a replacement request")
let invalid = DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil)
client.callbacks.removeFirst()(invalid)
drain()
precondition(row.context.window.modal!.value.givenName.isEmpty && row.context.window.modal!.value.isValid)
var temporary: Row? = Row(client: client)
weak var released = temporary
temporary?.tryPreview()
let remaining = temporary!.context.window.modal!
let token = client.tokens.last!
temporary = nil
precondition(released == nil && !token.isCancelled, "An open modal must retain its request after its row is destroyed")
client.callbacks.removeFirst()(value)
drain()
precondition(remaining.value.givenName == "Alice", "An open modal must receive complete details after its row is replaced")
remaining.close()
precondition(token.isCancelled, "Closing the surviving modal must cancel its request")
row.tryPreview()
let background = row.context.window.modal!
let backgroundToken = client.tokens.last!
row.tryPreview()
let foreground = row.context.window.modal!
let foregroundToken = client.tokens.last!
precondition(!backgroundToken.isCancelled && !foregroundToken.isCancelled, "Two visible modals must own independent requests")
client.callbacks.removeFirst()(value)
client.callbacks.removeFirst()(value)
drain()
precondition(background.value.givenName == "Alice" && foreground.value.givenName == "Alice", "Each visible modal must receive its own reply")
background.close()
precondition(backgroundToken.isCancelled && !foregroundToken.isCancelled, "Closing one modal must leave another modal's request active")
foreground.close()
row.tryPreview()
weak var destroyedModal = row.context.window.modal
let destroyedToken = client.tokens.last!
row.context.window.modal = nil
precondition(destroyedModal == nil && destroyedToken.isCancelled, "Modal destruction must cancel without retaining the modal or row")
client.callbacks.removeFirst()(value)
drain()
client.cached = value
let requestsBefore = client.callbacks.count
row.tryPreview()
precondition(row.context.window.modal!.value.givenName == "Alice", "A cached validated contact must present complete details immediately")
precondition(client.callbacks.count == requestsBefore, "Reopening a validated contact must not parse again")
client.cached = nil
var prepared: Row? = Row(client: client)
prepared!.prepareContactPreview()
client.preview.value = value
prepared!.tryPreview()
precondition(prepared!.context.window.modal!.value.givenName == "Alice" && client.callbacks.count == requestsBefore, "A displayed row must open complete prefetched details without dispatch")
prepared = nil
precondition(client.preview.isCancelled, "Replacing a row must cancel its prefetch and warm lease")
print("14 contact caller checks passed")
'''
path = output / 'main.swift'
path.write_text(source(root) + model + limits + stubs + checks)
signals = sorted((root / 'submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source').glob('*.swift'))
base = ['xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(output / 'module-cache')]
cross = output / 'x86'
cross.mkdir(exist_ok=True)
subprocess.run(base + ['-target', 'x86_64-apple-macos10.13', '-emit-module', '-module-name', 'SwiftSignalKit', '-emit-module-path', str(cross / 'SwiftSignalKit.swiftmodule')] + list(map(str, signals)), check=True)
subprocess.run(base + ['-typecheck', '-target', 'x86_64-apple-macos10.13', '-I', str(cross), str(path)], check=True)
subprocess.run(base + ['-emit-library', '-emit-module', '-module-name', 'SwiftSignalKit', '-emit-module-path', str(output / 'SwiftSignalKit.swiftmodule'), '-o', str(output / 'libSwiftSignalKit.dylib')] + list(map(str, signals)), check=True)
subprocess.run(base + ['-I', str(output), '-L', str(output), '-lSwiftSignalKit', str(path), '-o', str(output / 'checks')], check=True)
subprocess.run([str(output / 'checks')], check=True)
