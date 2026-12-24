
package struct ForumTopicActionPermissions: Equatable {
    package let canClose: Bool
    package let canDelete: Bool

    package init(threadId: Int64, ownedByMe: Bool, managesTopics: Bool, deletesMessages: Bool) {
        canClose = threadId != 1 && (ownedByMe || managesTopics)
        canDelete = threadId != 1 && deletesMessages
    }
}
