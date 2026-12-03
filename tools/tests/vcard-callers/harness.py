def source(root):
    row = (root / 'packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift').read_text()
    fields = row[row.index('public class ChatContactRowItem: ChatRowItem {') + len('public class ChatContactRowItem: ChatRowItem {'):row.index('    public let contactPeer:')]
    method = row[row.index('    private func prepareContactPreview('):row.index('    public var actionText:')]
    method = method.replace('private func tryPreview', 'func tryPreview').replace('private func prepareContactPreview', 'func prepareContactPreview').replace('DocumentClient.fast', 'client')
    return '''import Foundation
import AppKit
import SwiftSignalKit

struct TelegramMediaContact {
    var peerId: String?
    var vCardData: String? = "BEGIN:VCARD"
    var phoneNumber = "+14155552671"
}
final class LabModal {
    private(set) var value: DocumentContact
    private(set) var updateCount = 0
    var didUpdate: (() -> Void)?
    private var disposable: Disposable?
    private let onClose: () -> Void
    init(value: DocumentContact, updates: Signal<DocumentContact, NoError>, onClose: @escaping () -> Void) {
        precondition(value.isValid)
        self.value = value
        self.onClose = onClose
        disposable = updates.start(next: { [weak self] value in
            self?.value = value
            self?.updateCount += 1
            self?.didUpdate?()
        })
    }
    func close() { onClose() }
    deinit { disposable?.dispose(); onClose() }
}
final class LabWindow {
    var modal: LabModal?
    var onPresent: ((LabModal) -> Void)?
}
struct LabAccount { let peerId = "account" }
struct LabMessage { let id = "message" }
final class Context { let window = LabWindow(); let account = LabAccount() }
func VCardModalController(context: Context, vCard: DocumentContact, contact: TelegramMediaContact, updates: Signal<DocumentContact, NoError>, onClose: @escaping () -> Void) -> LabModal? {
    LabModal(value: vCard, updates: updates, onClose: onClose)
}
func showModal(with value: LabModal, for window: LabWindow, morphSource: (() -> NSView?)?) {
    window.modal = value
    window.onPresent?(value)
}
final class Row {
FIELDS
    var contact = TelegramMediaContact()
    let message: LabMessage? = LabMessage()
    let context = Context()
    let client: DocumentClient
    var prefetchedValue: DocumentContact? { contactPreview?.value }
    init(client: DocumentClient) { self.client = client }
METHOD
}
'''.replace('FIELDS', fields).replace('METHOD', method)
