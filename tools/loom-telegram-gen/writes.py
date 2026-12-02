from dataclasses import dataclass, field


PERMISSIONS = {
    "messages.write": "Send, edit, forward, react to or delete your own messages.",
    "chats.write": "Change chat settings: archive, pin, mute, folders, read marks, and info or topics in chats you administer.",
    "drafts.write": "Save or clear a chat draft.",
    "messages.markRead": "Mark messages as read.",
    "chats.mute": "Mute or unmute chats.",
    "chats.mute.scheduled": "Mute or unmute chats inside a saved quiet-hours policy.",
    "contacts.write": "Add a person to contacts.",
}

ADMIN_RIGHTS = ("pinMessages", "changeInfo", "manageTopics")


@dataclass
class Write:
    case: str
    title: str
    permission: str
    parameters: str
    summary: str
    example: str
    engine: str = ""
    accepted: str = ""
    call: str = ""
    capture: str = ""
    result: str = ""
    undo: str = ""
    undo_value: str = ""
    preview: str = ""
    text: str = ""
    fields: tuple = ()
    admin: str = ""
    own: str = ""
    target: str = ""
    destructive: bool = False
    undoable: bool = None
    permission_note: str = ""
    hand: bool = False
    extra: dict = field(default_factory=dict)

    @property
    def name(self):
        return "telegram.write." + self.case

    @property
    def is_undoable(self):
        if self.undoable is not None:
            return self.undoable
        return bool(self.undo)

    @property
    def full_summary(self):
        note = self.permission_note or f"Permission {self.permission}."
        return f"Async confirmed write. {self.summary} {note}"


def hand(case, title, permission, parameters, summary, example, **options):
    return Write(case, title, permission, parameters, summary, example, hand=True, **options)


def write(case, title, permission, parameters, summary, example, **options):
    return Write(case, title, permission, parameters, summary, example, **options)


WRITES = [
    hand("sendText", "Send Message", "messages.write",
         "peerId:peerId text:writeText replyToMessageId:messageId?=nil threadId:int64?=nil silent:bool=false",
         "Send text message with exact preview.", 'let r = await telegram.write.sendText("peer:2:42", "Shipped v3!")',
         engine="Messages.enqueueOutgoingMessage", undoable=True),
    hand("reply", "Send Reply", "messages.write",
         "peerId:peerId replyToMessageId:messageId text:writeText threadId:int64?=nil silent:bool=false",
         "Reply to a message with exact preview.", 'let r = await telegram.write.reply("peer:2:42", "message:2:42:0:7", "Looks great!")',
         engine="Messages.enqueueOutgoingMessage", undoable=True),
    hand("forward", "Forward Messages", "messages.write",
         "fromPeerId:peerId messageIds:nonemptyMessageIds toPeerId:peerId hideAuthor:bool=false silent:bool=false",
         "Forward messages to another chat.", 'let r = await telegram.write.forward("peer:2:42", ["message:2:42:0:7"], "peer:0:9")',
         target="toPeerId", undoable=True),
    hand("react", "React to Message", "messages.write",
         "messageId:messageId reaction:reactionKey remove:bool=false",
         "Add or remove a reaction on a message.", 'let r = await telegram.write.react("message:2:42:0:7", "🔥")',
         undoable=True),
    hand("markRead", "Mark Chat as Read", "messages.write",
         "peerId:peerId maxMessageId:messageId?=nil",
         "Mark messages as read in a chat.", 'let r = await telegram.write.markRead("peer:2:42", "message:2:42:0:7")',
         engine="Messages.applyMaxReadIndexInteractively", accepted="messages.markRead", undoable=False),
    hand("saveDraft", "Save Draft", "messages.write",
         "peerId:peerId text:draftText replyToMessageId:messageId?=nil threadId:int64?=nil",
         "Save or clear a chat input draft.", 'let r = await telegram.write.saveDraft("peer:2:42", "Working on notes…")',
         accepted="drafts.write", undoable=True),
    hand("pin", "Pin Message", "messages.write",
         "peerId:peerId messageId:messageId silent:bool=false bothSides:bool=true",
         "Pin a message if admin.", 'let r = await telegram.write.pin("peer:2:42", "message:2:42:0:7", true)',
         engine="Messages.requestUpdatePinnedMessage", admin="pinMessages", undoable=True),
    hand("unpin", "Unpin Message", "messages.write",
         "peerId:peerId messageId:messageId",
         "Unpin a message if admin.", 'let r = await telegram.write.unpin("peer:2:42", "message:2:42:0:7")',
         engine="Messages.requestUpdatePinnedMessage", admin="pinMessages", destructive=True, undoable=True),
    hand("addToFolder", "Add Chat to Folder", "chats.write",
         "folderId:int32 peerId:peerId",
         "Add a chat to a folder.", 'let r = await telegram.write.addToFolder(2, "peer:0:9")',
         engine="Peers.updateChatListFiltersInteractively", undoable=True),
    hand("mute", "Mute Chat", "chats.write",
         "peerId:peerId durationSeconds:muteDuration?=nil",
         "Mute notifications for a chat.", 'let r = await telegram.write.mute("peer:2:42", 3600)',
         engine="Peers.updatePeerMuteSetting", accepted="chats.mute chats.mute.scheduled", undoable=True),
    hand("unmute", "Unmute Chat", "chats.write",
         "peerId:peerId",
         "Unmute notifications for a chat.", 'let r = await telegram.write.unmute("peer:2:42")',
         engine="Peers.updatePeerMuteSetting", accepted="chats.mute chats.mute.scheduled", undoable=True),
    hand("scheduleMessage", "Schedule Message", "messages.write",
         "peerId:peerId text:writeText scheduleAt:scheduleTimestamp replyToMessageId:messageId?=nil threadId:int64?=nil silent:bool=false",
         "Schedule a text message for future delivery.", 'let r = await telegram.write.scheduleMessage("peer:2:42", "Standup reminder", 1796000000)',
         undoable=True),
    hand("createPoll", "Create Poll", "messages.write",
         "peerId:peerId question:pollQuestion options:pollOptions anonymous:bool=true multipleAnswers:bool=false quizCorrectOption:int32?=nil threadId:int64?=nil",
         "Create a poll in a chat.", 'let r = await telegram.write.createPoll("peer:2:42", "Release today?", ["Yes", "Tomorrow"])',
         undoable=True),
    hand("undo", "Undo Previous Action", "messages.write",
         "undoToken:cursor",
         "Undo a previously confirmed undoable write.", "let r = await telegram.write.undo(previous.undoToken)",
         destructive=True, undoable=False, permission_note="Permission matches original write."),

    write("editMessage", "Edit Message", "messages.write", "messageId:messageId text:writeText",
          "Replace the text of one of your own messages; the sheet shows the current and the new text.",
          'let r = await telegram.write.editMessage("message:2:42:0:7", "Fixed typo")',
          engine="Messages.requestEditMessage", own="messageId", text="text",
          call="engine.messages.requestEditMessage(messageId: messageId, text: text, media: .keep, entities: nil, richText: nil, inlineStickers: [:])",
          capture="currentMessageText(messageId)",
          undo="engine.messages.requestEditMessage(messageId: messageId, text: previous.asString ?? \"\", media: .keep, entities: nil, richText: nil, inlineStickers: [:])"),
    write("deleteMessages", "Delete Messages", "messages.write", "peerId:peerId messageIds:nonemptyMessageIds",
          "Delete your own messages for everyone; the sheet lists the exact text of each message. Cannot be undone.",
          'let r = await telegram.write.deleteMessages("peer:2:42", ["message:2:42:0:7"])',
          engine="Messages.deleteMessagesInteractively", own="messageIds", destructive=True,
          call="engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone)",
          preview="Delete {messageIds} for everyone in {chat}"),
    write("closePoll", "Stop Poll", "messages.write", "messageId:messageId",
          "Stop one of your own polls so nobody can vote. Cannot be undone.",
          'let r = await telegram.write.closePoll("message:2:42:0:7")',
          engine="Messages.requestClosePoll", own="messageId", destructive=True,
          call="engine.messages.requestClosePoll(messageId: messageId)",
          preview="Stop the poll {messageId} in {chat}"),
    write("unpinAllMessages", "Unpin All Messages", "messages.write", "peerId:peerId threadId:int64?=nil",
          "Unpin every pinned message in a chat or topic you can pin in. Cannot be undone.",
          'let r = await telegram.write.unpinAllMessages("peer:2:42")',
          engine="Messages.requestUnpinAllMessages", admin="pinMessages", destructive=True,
          call="engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: threadId)",
          preview="Unpin all messages in {chat}", fields=(("Topic", "threadId"),)),
    write("markTopicRead", "Mark Topic as Read", "messages.write", "peerId:peerId threadId:int64",
          "Mark every message in a forum topic as read.",
          'let r = await telegram.write.markTopicRead("peer:2:42", "7")',
          engine="Messages.markForumThreadAsRead", accepted="messages.markRead",
          call="engine.messages.markForumThreadAsRead(peerId: peerId, threadId: threadId)",
          preview="Mark topic {threadId} in {chat} as read", fields=(("Topic", "threadId"),)),

    write("archiveChat", "Archive Chat", "chats.write", "peerId:peerId",
          "Move a chat to the archive.", 'let r = await telegram.write.archiveChat("peer:2:42")',
          engine="Peers.updatePeersGroupIdInteractively",
          call="engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive)",
          undo="engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root)",
          preview="Move {chat} to the archive"),
    write("unarchiveChat", "Unarchive Chat", "chats.write", "peerId:peerId",
          "Move a chat from the archive back to the chat list.", 'let r = await telegram.write.unarchiveChat("peer:2:42")',
          engine="Peers.updatePeersGroupIdInteractively",
          call="engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root)",
          undo="engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive)",
          preview="Move {chat} out of the archive"),
    write("pinChat", "Pin Chat", "chats.write", "peerId:peerId",
          "Pin a chat to the top of the main chat list.", 'let r = await telegram.write.pinChat("peer:2:42")',
          engine="Peers.toggleItemPinned",
          call="setChatPinned(peerId, pinned: true)",
          undo="setChatPinned(peerId, pinned: previous == .bool(true))",
          undo_value="value.map(Value.bool) ?? .null",
          preview="Pin {chat} in the chat list"),
    write("unpinChat", "Unpin Chat", "chats.write", "peerId:peerId",
          "Unpin a chat from the top of the main chat list.", 'let r = await telegram.write.unpinChat("peer:2:42")',
          engine="Peers.toggleItemPinned",
          call="setChatPinned(peerId, pinned: false)",
          undo="setChatPinned(peerId, pinned: previous != .bool(false))",
          undo_value="value.map(Value.bool) ?? .null",
          preview="Unpin {chat} in the chat list"),
    write("markChatUnread", "Mark Chat as Unread", "chats.write", "peerId:peerId",
          "Put the unread mark on a chat.", 'let r = await telegram.write.markChatUnread("peer:2:42")',
          engine="Messages.togglePeersUnreadMarkInteractively",
          call="engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: true)",
          undo="engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false)",
          preview="Mark {chat} as unread"),
    write("removeFromFolder", "Remove Chat from Folder", "chats.write", "folderId:int32 peerId:peerId",
          "Remove a chat from a chat folder.", 'let r = await telegram.write.removeFromFolder(2, "peer:2:42")',
          engine="Peers.updateChatListFiltersInteractively",
          call="setChatInFolder(folderId, peerId: peerId, included: false)",
          undo="setChatInFolder(folderId, peerId: peerId, included: previous == .bool(true))",
          undo_value="value.map(Value.bool) ?? .null",
          preview="Remove {chat} from folder #{folderId}", fields=(("Folder ID", "folderId"),)),
    write("setChatTitle", "Rename Chat", "chats.write", "peerId:peerId title:pollQuestion",
          "Rename a group or channel where you can change info.", 'let r = await telegram.write.setChatTitle("peer:2:42", "Release crew")',
          engine="Peers.updatePeerTitle", admin="changeInfo", text="title",
          call="engine.peers.updatePeerTitle(peerId: peerId, title: title)",
          capture="currentPeerTitle(peerId)",
          undo="engine.peers.updatePeerTitle(peerId: peerId, title: previous.asString ?? title)"),
    write("setChatDescription", "Change Chat Description", "chats.write", "peerId:peerId description:draftText",
          "Replace the description of a group or channel where you can change info; an empty text clears it.",
          'let r = await telegram.write.setChatDescription("peer:2:42", "Weekly release notes")',
          engine="Peers.updatePeerDescription", admin="changeInfo", text="description",
          call="engine.peers.updatePeerDescription(peerId: peerId, description: description.isEmpty ? nil : description)",
          capture="currentPeerDescription(peerId)",
          undo="engine.peers.updatePeerDescription(peerId: peerId, description: previous.asString)"),
    write("createTopic", "Create Topic", "chats.write", "peerId:peerId title:pollQuestion",
          "Create a topic in a forum where you can manage topics.", 'let r = await telegram.write.createTopic("peer:2:42", "Release 3.0")',
          engine="Peers.createForumChannelTopic", admin="manageTopics", text="title",
          call="engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: 0x6FB9F0, iconFileId: nil)",
          result='["threadId": value.map { Value.string(String($0)) } ?? .null]',
          undo="removeCreatedTopic(peerId, threadId: previous)",
          undo_value="value.map { Value.string(String($0)) } ?? .null"),
    write("closeTopic", "Close Topic", "chats.write", "peerId:peerId threadId:int64",
          "Close a forum topic where you can manage topics.", 'let r = await telegram.write.closeTopic("peer:2:42", "7")',
          engine="Peers.setForumChannelTopicClosed", admin="manageTopics",
          call="engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true)",
          undo="engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false)",
          preview="Close topic {threadId} in {chat}", fields=(("Topic", "threadId"),)),
    write("reopenTopic", "Reopen Topic", "chats.write", "peerId:peerId threadId:int64",
          "Reopen a closed forum topic where you can manage topics.", 'let r = await telegram.write.reopenTopic("peer:2:42", "7")',
          engine="Peers.setForumChannelTopicClosed", admin="manageTopics",
          call="engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false)",
          undo="engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true)",
          preview="Reopen topic {threadId} in {chat}", fields=(("Topic", "threadId"),)),

    write("addContact", "Add Contact", "contacts.write", "peerId:peerId firstName:pollQuestion lastName:draftText=\"\"",
          "Add a person to your contacts under the given name without sharing your phone number.",
          'let r = await telegram.write.addContact("peer:0:9", "Alex")',
          engine="Contacts.addContactInteractively",
          call="engine.contacts.addContactInteractively(peerId: peerId, firstName: firstName, lastName: lastName, phoneNumber: \"\", noteText: \"\", noteEntities: [], addToPrivacyExceptions: false)",
          capture="currentContactName(peerId)",
          undo="restoreContact(peerId, previous: previous)",
          preview="Add {chat} to contacts as {firstName} {lastName}",
          fields=(("First name", "firstName"), ("Last name", "lastName")),
          extra={"Phone number": "Not shared"}),
]


EXCLUDED = {
    "messages.history": ("Deletes chat history or many messages at once and cannot be undone.",
                         "Messages.clearHistoryInteractively Messages.clearAuthorHistory Messages.deleteAllMessagesWithAuthor "
                         "Messages.deleteAllMessagesWithForwardAuthor Messages.deleteAllReactionsWithAuthor Messages.deleteReaction "
                         "Messages.clearCallHistory Messages.deleteAllWelcomeMessages Messages.deleteMessages Messages.clearCloudDraftsInteractively"),
    "chats.delete": ("Deletes or leaves chats, channels or folders.",
                     "Peers.removePeerChat Peers.removePeerChats Peers.deleteChannel Peers.leaveChatFolder Peers.removeForumChannelThread "
                     "Peers.removeForumChannelThreads Peers.deleteChatFolderLink Peers.convertGroupToSupergroup"),
    "chats.moderation": ("Changes members, bans, admin rights, ownership or join rules of other people.",
                         "Peers.updateChannelMemberBannedRights Peers.removeChannelMember Peers.updateDefaultChannelMemberBannedRights "
                         "Peers.removePeerMember Peers.addGroupAdmin Peers.removeGroupAdmin Peers.updateChannelAdminRights Peers.updateChatOwnership "
                         "Peers.addGroupMember Peers.addChannelMember Peers.addChannelMembers Peers.toggleChannelJoinToSend Peers.toggleChannelJoinRequest "
                         "Peers.toggleCommunityParticipantBanned Peers.updateChatRank Peers.updateChannelHistoryAvailabilitySettingsInteractively "
                         "Peers.toggleMessageCopyProtection Peers.toggleShouldChannelMessagesSignatures Peers.updateChannelSlowModeInteractively"),
    "chats.links": ("Creates, edits or revokes invite and folder links that grant other people access.",
                    "Peers.createPeerExportedInvitation Peers.editPeerExportedInvitation Peers.revokePeerExportedInvitation "
                    "Peers.deletePeerExportedInvitation Peers.deleteAllRevokedPeerExportedInvitations Peers.revokePersistentPeerExportedInvitation "
                    "Peers.exportChatFolder Peers.editChatFolderLink"),
    "chats.join": ("Joins chats, channels, folders or calls on the user's behalf.",
                   "Peers.joinChannel Peers.joinChatInteractively Peers.joinChatFolderLink Peers.joinAvailableChatsInFolder "
                   "Calls.joinGroupCall Calls.joinGroupCallAsScreencast Calls.createGroupCall Calls.createConferenceCall Calls.inviteToGroupCall "
                   "Calls.inviteConferenceCallParticipant Calls.startScheduledGroupCall Calls.stopGroupCall Calls.leaveGroupCall"),
    "account.profile": ("Changes the account's own profile, username, photo, status or business settings.",
                        "AccountData.updateProfile AccountData.updateAccountPeerName AccountData.updateAbout AccountData.updateBirthday "
                        "AccountData.updateNameColorAndEmoji AccountData.updateAccountPhoto AccountData.updatePeerPhotoExisting AccountData.removeAccountPhoto "
                        "AccountData.updateFallbackPhoto AccountData.removeFallbackPhoto AccountData.setEmojiStatus AccountData.setEmojiStatusWithResult "
                        "AccountData.setStarGiftStatus AccountData.setStarGiftStatusWithResult AccountData.updateAccountBusinessHours "
                        "AccountData.updateAccountBusinessLocation AccountData.updateBusinessGreetingMessage AccountData.updateBusinessAwayMessage "
                        "AccountData.updateBusinessIntro AccountData.updatePersonalChannel AccountData.updateAdMessagesEnabled "
                        "Peers.updateAddressName Peers.deactivateAllAddressNames Peers.toggleAddressNameActive Peers.reorderAddressNames"),
    "account.bots": ("Gives a bot access to the account or its chats.",
                     "AccountData.setAccountConnectedBot Messages.allowBotSendMessages Messages.addBotToAttachMenu Messages.acceptAttachMenuBotDisclaimer "
                     "Messages.inviteUsersToBot Messages.requestMessageActionCallback Messages.sendWebViewData Peers.sendBotRequestedPeer Peers.createBot"),
    "account.contacts": ("Deletes contacts or changes contact sync for the whole account.",
                         "Contacts.deleteContactPeerInteractively Contacts.deleteContacts Contacts.deleteAllContacts Contacts.resetSavedContacts "
                         "Contacts.updateIsContactSynchronizationEnabled Contacts.importContact Contacts.acceptAndShareContact"),
    "account.notifications": ("Resets notification settings for the whole account.",
                              "Peers.resetAllPeerNotificationSettings Peers.removeCustomNotificationSettings"),
    "account.reports": ("Reports people or content to Telegram moderators.",
                        "Peers.reportPeer Peers.reportPeerPhoto Peers.reportPeerMessages Peers.reportPeerStory Peers.reportPeerReaction "
                        "Peers.reportBotInvitationSpam Peers.reportRepliesMessage Messages.reportContent Messages.reportAdMessage"),
    "payments": ("Spends Stars or money, or boosts with paid slots.",
                 "Peers.applyChannelBoost Calls.rateCall"),
    "stories.media": ("Posting or editing a story needs media chosen by the user; add-ons have no media input yet.",
                      "Messages.uploadStory Messages.editStory Messages.deleteStories Messages.beginStoryLivestream"),
}


def excluded_reasons():
    reasons = {}
    for group, (reason, names) in EXCLUDED.items():
        for name in names.split():
            if name in reasons:
                raise ValueError(f"{name} is excluded twice")
            reasons[name] = (group, reason)
    return reasons
