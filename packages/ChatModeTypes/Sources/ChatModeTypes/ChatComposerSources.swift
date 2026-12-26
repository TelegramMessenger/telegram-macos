import Postbox

public enum ChatTodoSource {
    case create
    case edit(Message, taskId: Int32?)
    case addOption(Message)
}

public enum ChatPollSource {
    case new
    case setup(isQuiz: Bool?)
    case addOption(messageId: MessageId, existingOptions: [String])
}
