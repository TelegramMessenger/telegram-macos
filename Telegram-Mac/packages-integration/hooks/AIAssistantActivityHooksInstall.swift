import AIAssistantUI
import NeuralActivityViews

extension ChatNeuralActivityView: @retroactive AIAssistantActivityView {}

func installAIAssistantActivityHooks() {
    AIAssistantActivityHooks.makeView = { ChatNeuralActivityView(frame: $0) }
}
