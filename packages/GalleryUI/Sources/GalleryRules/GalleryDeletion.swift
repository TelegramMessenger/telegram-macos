package struct GalleryDeletion {
    package struct Message {
        let canDelete, canDeleteForEveryone, mustDeleteForEveryone, isProtectedIncoming: Bool

        package init(canDelete: Bool, canDeleteForEveryone: Bool, mustDeleteForEveryone: Bool, isProtectedIncoming: Bool) {
            self.canDelete = canDelete
            self.canDeleteForEveryone = canDeleteForEveryone
            self.mustDeleteForEveryone = mustDeleteForEveryone
            self.isProtectedIncoming = isProtectedIncoming
        }
    }

    package let offersEveryone, mustDeleteForEveryone: Bool

    package init?(_ messages: [Message], isSavedMessages: Bool) {
        guard messages.allSatisfy(\.canDelete) else { return nil }
        offersEveryone = !isSavedMessages && messages.allSatisfy(\.canDeleteForEveryone) && !messages.allSatisfy(\.isProtectedIncoming)
        mustDeleteForEveryone = messages.allSatisfy(\.mustDeleteForEveryone)
    }
}
