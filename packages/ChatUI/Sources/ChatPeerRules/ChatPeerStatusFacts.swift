import TelegramCore

package struct ChatPeerStatusFacts: Encodable {
    static let names: KeyValuePairs<PeerStatusSettings.Flags, String> = [.canReport: "report", .canBlock: "block", .canAddContact: "add", .canShareContact: "share", .autoArchived: "archived", .spam: "spam", .addExceptionWhenAddingContact: "exception", .suggestAddMembers: "members"]
    let flags: [String]
    let addable, inviter, requestTitle, requestDate: Bool

    package init(_ settings: PeerStatusSettings, addable: Bool) {
        flags = Self.names.filter { settings.contains($0.key) }.map(\.value)
        self.addable = addable
        inviter = settings.botInviterId != nil
        requestTitle = settings.requestChatTitle != nil
        requestDate = settings.requestChatDate != nil
    }
}

extension PeerStatusSettings {
    package func invitedBotActions(allowsBlock: Bool) -> Flags {
        var actions = flags.intersection(.suspiciousPeer)
        if !allowsBlock {
            actions.remove(.canBlock)
        }
        return actions
    }
}
