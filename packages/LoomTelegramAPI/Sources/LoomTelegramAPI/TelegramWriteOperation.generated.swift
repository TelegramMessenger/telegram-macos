import LoomCore

public enum TelegramWriteOperation: String, CaseIterable, Equatable, Hashable {
    case sendText = "telegram.write.sendText"
    case reply = "telegram.write.reply"
    case forward = "telegram.write.forward"
    case react = "telegram.write.react"
    case markRead = "telegram.write.markRead"
    case saveDraft = "telegram.write.saveDraft"
    case pin = "telegram.write.pin"
    case unpin = "telegram.write.unpin"
    case addToFolder = "telegram.write.addToFolder"
    case mute = "telegram.write.mute"
    case unmute = "telegram.write.unmute"
    case scheduleMessage = "telegram.write.scheduleMessage"
    case createPoll = "telegram.write.createPoll"
    case undo = "telegram.write.undo"
    case editMessage = "telegram.write.editMessage"
    case deleteMessages = "telegram.write.deleteMessages"
    case closePoll = "telegram.write.closePoll"
    case unpinAllMessages = "telegram.write.unpinAllMessages"
    case markTopicRead = "telegram.write.markTopicRead"
    case archiveChat = "telegram.write.archiveChat"
    case unarchiveChat = "telegram.write.unarchiveChat"
    case pinChat = "telegram.write.pinChat"
    case unpinChat = "telegram.write.unpinChat"
    case markChatUnread = "telegram.write.markChatUnread"
    case removeFromFolder = "telegram.write.removeFromFolder"
    case setChatTitle = "telegram.write.setChatTitle"
    case setChatDescription = "telegram.write.setChatDescription"
    case createTopic = "telegram.write.createTopic"
    case closeTopic = "telegram.write.closeTopic"
    case reopenTopic = "telegram.write.reopenTopic"
    case addContact = "telegram.write.addContact"

    public var permission: TelegramReadPermission {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .scheduleMessage, .createPoll, .undo, .editMessage, .deleteMessages, .closePoll, .unpinAllMessages, .markTopicRead: return .init(rawValue: "messages.write")
        case .addToFolder, .mute, .unmute, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic: return .init(rawValue: "chats.write")
        case .addContact: return .init(rawValue: "contacts.write")
        }
    }

    public var acceptedPermissions: Set<TelegramReadPermission> {
        switch self {
        case .sendText, .reply, .forward, .react, .pin, .unpin, .scheduleMessage, .createPoll, .undo, .editMessage, .deleteMessages, .closePoll, .unpinAllMessages: return [.init(rawValue: "messages.write")]
        case .markRead, .markTopicRead: return [.init(rawValue: "messages.write"), .init(rawValue: "messages.markRead")]
        case .saveDraft: return [.init(rawValue: "messages.write"), .init(rawValue: "drafts.write")]
        case .addToFolder, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic: return [.init(rawValue: "chats.write")]
        case .mute, .unmute: return [.init(rawValue: "chats.write"), .init(rawValue: "chats.mute"), .init(rawValue: "chats.mute.scheduled")]
        case .addContact: return [.init(rawValue: "contacts.write")]
        }
    }

    public var parameters: [TelegramReadParameter] {
        switch self {
        case .sendText: return [.init("peerId", .peerId), .init("text", .writeText), .init("replyToMessageId", .messageId, omittable: true, nullable: true), .init("threadId", .int64, omittable: true, nullable: true), .init("silent", .bool, omittable: true)]
        case .reply: return [.init("peerId", .peerId), .init("replyToMessageId", .messageId), .init("text", .writeText), .init("threadId", .int64, omittable: true, nullable: true), .init("silent", .bool, omittable: true)]
        case .forward: return [.init("fromPeerId", .peerId), .init("messageIds", .nonemptyMessageIds), .init("toPeerId", .peerId), .init("hideAuthor", .bool, omittable: true), .init("silent", .bool, omittable: true)]
        case .react: return [.init("messageId", .messageId), .init("reaction", .reactionKey), .init("remove", .bool, omittable: true)]
        case .markRead: return [.init("peerId", .peerId), .init("maxMessageId", .messageId, omittable: true, nullable: true)]
        case .saveDraft: return [.init("peerId", .peerId), .init("text", .draftText), .init("replyToMessageId", .messageId, omittable: true, nullable: true), .init("threadId", .int64, omittable: true, nullable: true)]
        case .pin: return [.init("peerId", .peerId), .init("messageId", .messageId), .init("silent", .bool, omittable: true), .init("bothSides", .bool, omittable: true)]
        case .unpin: return [.init("peerId", .peerId), .init("messageId", .messageId)]
        case .addToFolder, .removeFromFolder: return [.init("folderId", .int32), .init("peerId", .peerId)]
        case .mute: return [.init("peerId", .peerId), .init("durationSeconds", .muteDuration, omittable: true, nullable: true)]
        case .unmute, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread: return [.init("peerId", .peerId)]
        case .scheduleMessage: return [.init("peerId", .peerId), .init("text", .writeText), .init("scheduleAt", .scheduleTimestamp), .init("replyToMessageId", .messageId, omittable: true, nullable: true), .init("threadId", .int64, omittable: true, nullable: true), .init("silent", .bool, omittable: true)]
        case .createPoll: return [.init("peerId", .peerId), .init("question", .pollQuestion), .init("options", .pollOptions), .init("anonymous", .bool, omittable: true), .init("multipleAnswers", .bool, omittable: true), .init("quizCorrectOption", .int32, omittable: true, nullable: true), .init("threadId", .int64, omittable: true, nullable: true)]
        case .undo: return [.init("undoToken", .cursor)]
        case .editMessage: return [.init("messageId", .messageId), .init("text", .writeText)]
        case .deleteMessages: return [.init("peerId", .peerId), .init("messageIds", .nonemptyMessageIds)]
        case .closePoll: return [.init("messageId", .messageId)]
        case .unpinAllMessages: return [.init("peerId", .peerId), .init("threadId", .int64, omittable: true, nullable: true)]
        case .markTopicRead, .closeTopic, .reopenTopic: return [.init("peerId", .peerId), .init("threadId", .int64)]
        case .setChatTitle, .createTopic: return [.init("peerId", .peerId), .init("title", .pollQuestion)]
        case .setChatDescription: return [.init("peerId", .peerId), .init("description", .draftText)]
        case .addContact: return [.init("peerId", .peerId), .init("firstName", .pollQuestion), .init("lastName", .draftText, omittable: true)]
        }
    }

    public var isUndoable: Bool {
        switch self {
        case .sendText, .reply, .forward, .react, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .editMessage, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic, .addContact: return true
        case .markRead, .undo, .deleteMessages, .closePoll, .unpinAllMessages, .markTopicRead: return false
        }
    }

    public var isDestructive: Bool {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .editMessage, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic, .addContact: return false
        case .unpin, .undo, .deleteMessages, .closePoll, .unpinAllMessages: return true
        }
    }

    public var isGenerated: Bool {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo: return false
        case .editMessage, .deleteMessages, .closePoll, .unpinAllMessages, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic, .addContact: return true
        }
    }

    public var adminRight: TelegramWriteAdminRight? {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo, .editMessage, .deleteMessages, .closePoll, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .addContact: return nil
        case .pin, .unpin, .unpinAllMessages: return .pinMessages
        case .setChatTitle, .setChatDescription: return .changeInfo
        case .createTopic, .closeTopic, .reopenTopic: return .manageTopics
        }
    }

    public var targetParameter: Int? {
        switch self {
        case .sendText, .reply, .react, .markRead, .saveDraft, .pin, .unpin, .mute, .unmute, .scheduleMessage, .createPoll, .editMessage, .deleteMessages, .closePoll, .unpinAllMessages, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic, .addContact: return 0
        case .forward: return 2
        case .addToFolder, .removeFromFolder: return 1
        case .undo: return nil
        }
    }

    public var ownMessagesParameter: Int? {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo, .unpinAllMessages, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .setChatTitle, .setChatDescription, .createTopic, .closeTopic, .reopenTopic, .addContact: return nil
        case .editMessage, .closePoll: return 0
        case .deleteMessages: return 1
        }
    }

    public var exactTextParameter: Int? {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo, .deleteMessages, .closePoll, .unpinAllMessages, .markTopicRead, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .removeFromFolder, .closeTopic, .reopenTopic, .addContact: return nil
        case .editMessage, .setChatTitle, .setChatDescription, .createTopic: return 1
        }
    }

    public var previewSentence: String? {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo, .editMessage, .setChatTitle, .setChatDescription, .createTopic: return nil
        case .deleteMessages: return "Delete {messageIds} for everyone in {chat}"
        case .closePoll: return "Stop the poll {messageId} in {chat}"
        case .unpinAllMessages: return "Unpin all messages in {chat}"
        case .markTopicRead: return "Mark topic {threadId} in {chat} as read"
        case .archiveChat: return "Move {chat} to the archive"
        case .unarchiveChat: return "Move {chat} out of the archive"
        case .pinChat: return "Pin {chat} in the chat list"
        case .unpinChat: return "Unpin {chat} in the chat list"
        case .markChatUnread: return "Mark {chat} as unread"
        case .removeFromFolder: return "Remove {chat} from folder #{folderId}"
        case .closeTopic: return "Close topic {threadId} in {chat}"
        case .reopenTopic: return "Reopen topic {threadId} in {chat}"
        case .addContact: return "Add {chat} to contacts as {firstName} {lastName}"
        }
    }

    public var previewFields: [TelegramWritePreviewSlot] {
        switch self {
        case .sendText, .reply, .forward, .react, .markRead, .saveDraft, .pin, .unpin, .addToFolder, .mute, .unmute, .scheduleMessage, .createPoll, .undo, .editMessage, .deleteMessages, .closePoll, .archiveChat, .unarchiveChat, .pinChat, .unpinChat, .markChatUnread, .setChatTitle, .setChatDescription, .createTopic: return []
        case .unpinAllMessages, .markTopicRead, .closeTopic, .reopenTopic: return [.init(label: "Topic", parameter: 1)]
        case .removeFromFolder: return [.init(label: "Folder ID", parameter: 0)]
        case .addContact: return [.init(label: "First name", parameter: 1), .init(label: "Last name", parameter: 2), .init(label: "Phone number", value: "Not shared")]
        }
    }

    public var title: String { descriptionFields.title }
    public var summary: String { descriptionFields.summary }
    public var example: String { descriptionFields.example }

    private var descriptionFields: (title: String, summary: String, example: String) {
        switch self {
        case .sendText: return ("Send Message", "Async confirmed write. Send text message with exact preview. Permission messages.write.", "let r = await telegram.write.sendText(\"peer:2:42\", \"Shipped v3!\")")
        case .reply: return ("Send Reply", "Async confirmed write. Reply to a message with exact preview. Permission messages.write.", "let r = await telegram.write.reply(\"peer:2:42\", \"message:2:42:0:7\", \"Looks great!\")")
        case .forward: return ("Forward Messages", "Async confirmed write. Forward messages to another chat. Permission messages.write.", "let r = await telegram.write.forward(\"peer:2:42\", [\"message:2:42:0:7\"], \"peer:0:9\")")
        case .react: return ("React to Message", "Async confirmed write. Add or remove a reaction on a message. Permission messages.write.", "let r = await telegram.write.react(\"message:2:42:0:7\", \"🔥\")")
        case .markRead: return ("Mark Chat as Read", "Async confirmed write. Mark messages as read in a chat. Permission messages.write.", "let r = await telegram.write.markRead(\"peer:2:42\", \"message:2:42:0:7\")")
        case .saveDraft: return ("Save Draft", "Async confirmed write. Save or clear a chat input draft. Permission messages.write.", "let r = await telegram.write.saveDraft(\"peer:2:42\", \"Working on notes…\")")
        case .pin: return ("Pin Message", "Async confirmed write. Pin a message if admin. Permission messages.write.", "let r = await telegram.write.pin(\"peer:2:42\", \"message:2:42:0:7\", true)")
        case .unpin: return ("Unpin Message", "Async confirmed write. Unpin a message if admin. Permission messages.write.", "let r = await telegram.write.unpin(\"peer:2:42\", \"message:2:42:0:7\")")
        case .addToFolder: return ("Add Chat to Folder", "Async confirmed write. Add a chat to a folder. Permission chats.write.", "let r = await telegram.write.addToFolder(2, \"peer:0:9\")")
        case .mute: return ("Mute Chat", "Async confirmed write. Mute notifications for a chat. Permission chats.write.", "let r = await telegram.write.mute(\"peer:2:42\", 3600)")
        case .unmute: return ("Unmute Chat", "Async confirmed write. Unmute notifications for a chat. Permission chats.write.", "let r = await telegram.write.unmute(\"peer:2:42\")")
        case .scheduleMessage: return ("Schedule Message", "Async confirmed write. Schedule a text message for future delivery. Permission messages.write.", "let r = await telegram.write.scheduleMessage(\"peer:2:42\", \"Standup reminder\", 1796000000)")
        case .createPoll: return ("Create Poll", "Async confirmed write. Create a poll in a chat. Permission messages.write.", "let r = await telegram.write.createPoll(\"peer:2:42\", \"Release today?\", [\"Yes\", \"Tomorrow\"])")
        case .undo: return ("Undo Previous Action", "Async confirmed write. Undo a previously confirmed undoable write. Permission matches original write.", "let r = await telegram.write.undo(previous.undoToken)")
        case .editMessage: return ("Edit Message", "Async confirmed write. Replace the text of one of your own messages; the sheet shows the current and the new text. Permission messages.write.", "let r = await telegram.write.editMessage(\"message:2:42:0:7\", \"Fixed typo\")")
        case .deleteMessages: return ("Delete Messages", "Async confirmed write. Delete your own messages for everyone; the sheet lists the exact text of each message. Cannot be undone. Permission messages.write.", "let r = await telegram.write.deleteMessages(\"peer:2:42\", [\"message:2:42:0:7\"])")
        case .closePoll: return ("Stop Poll", "Async confirmed write. Stop one of your own polls so nobody can vote. Cannot be undone. Permission messages.write.", "let r = await telegram.write.closePoll(\"message:2:42:0:7\")")
        case .unpinAllMessages: return ("Unpin All Messages", "Async confirmed write. Unpin every pinned message in a chat or topic you can pin in. Cannot be undone. Permission messages.write.", "let r = await telegram.write.unpinAllMessages(\"peer:2:42\")")
        case .markTopicRead: return ("Mark Topic as Read", "Async confirmed write. Mark every message in a forum topic as read. Permission messages.write.", "let r = await telegram.write.markTopicRead(\"peer:2:42\", \"7\")")
        case .archiveChat: return ("Archive Chat", "Async confirmed write. Move a chat to the archive. Permission chats.write.", "let r = await telegram.write.archiveChat(\"peer:2:42\")")
        case .unarchiveChat: return ("Unarchive Chat", "Async confirmed write. Move a chat from the archive back to the chat list. Permission chats.write.", "let r = await telegram.write.unarchiveChat(\"peer:2:42\")")
        case .pinChat: return ("Pin Chat", "Async confirmed write. Pin a chat to the top of the main chat list. Permission chats.write.", "let r = await telegram.write.pinChat(\"peer:2:42\")")
        case .unpinChat: return ("Unpin Chat", "Async confirmed write. Unpin a chat from the top of the main chat list. Permission chats.write.", "let r = await telegram.write.unpinChat(\"peer:2:42\")")
        case .markChatUnread: return ("Mark Chat as Unread", "Async confirmed write. Put the unread mark on a chat. Permission chats.write.", "let r = await telegram.write.markChatUnread(\"peer:2:42\")")
        case .removeFromFolder: return ("Remove Chat from Folder", "Async confirmed write. Remove a chat from a chat folder. Permission chats.write.", "let r = await telegram.write.removeFromFolder(2, \"peer:2:42\")")
        case .setChatTitle: return ("Rename Chat", "Async confirmed write. Rename a group or channel where you can change info. Permission chats.write.", "let r = await telegram.write.setChatTitle(\"peer:2:42\", \"Release crew\")")
        case .setChatDescription: return ("Change Chat Description", "Async confirmed write. Replace the description of a group or channel where you can change info; an empty text clears it. Permission chats.write.", "let r = await telegram.write.setChatDescription(\"peer:2:42\", \"Weekly release notes\")")
        case .createTopic: return ("Create Topic", "Async confirmed write. Create a topic in a forum where you can manage topics. Permission chats.write.", "let r = await telegram.write.createTopic(\"peer:2:42\", \"Release 3.0\")")
        case .closeTopic: return ("Close Topic", "Async confirmed write. Close a forum topic where you can manage topics. Permission chats.write.", "let r = await telegram.write.closeTopic(\"peer:2:42\", \"7\")")
        case .reopenTopic: return ("Reopen Topic", "Async confirmed write. Reopen a closed forum topic where you can manage topics. Permission chats.write.", "let r = await telegram.write.reopenTopic(\"peer:2:42\", \"7\")")
        case .addContact: return ("Add Contact", "Async confirmed write. Add a person to your contacts under the given name without sharing your phone number. Permission contacts.write.", "let r = await telegram.write.addContact(\"peer:0:9\", \"Alex\")")
        }
    }
}
