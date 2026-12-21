
struct ForumTopicActionPermissions: Equatable {
    let canClose: Bool
    let canDelete: Bool

    init(threadId: Int64, ownedByMe: Bool, managesTopics: Bool, deletesMessages: Bool) {
        canClose = threadId != 1 && (ownedByMe || managesTopics)
        canDelete = threadId != 1 && deletesMessages
    }
}
