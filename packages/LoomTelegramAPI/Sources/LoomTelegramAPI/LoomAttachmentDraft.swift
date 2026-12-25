import LoomCore

public protocol LoomAttachmentDraft: AnyObject {
    func observeDraft(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void
    func prepareSend(event: String, call: LoomCall)
    func send(event: String, silent: Bool, schedule: String, asSpoiler: Bool?, viaName: String, call: LoomCall)
}
