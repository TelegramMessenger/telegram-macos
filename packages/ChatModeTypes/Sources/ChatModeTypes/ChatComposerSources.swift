import TelegramCore

public enum ChatTodoSource {
    case create
    case edit(EngineMessage, taskId: Int32?)
    case addOption(EngineMessage)
}

public enum ChatPollSource {
    case new
    case setup(isQuiz: Bool?)
    case addOption(messageId: EngineMessage.Id, existingOptions: [String])
}
