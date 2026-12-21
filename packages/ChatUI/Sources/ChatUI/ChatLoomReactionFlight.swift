import ChatCompactRows
import InputDataUI
import LoomCore
import SceneEffects

enum ChatLoomReactionFlight {
    private static let document = try? LoomScreenSource.bundled(id: "chat.history.drawn.reaction-flight", bundle: .module).bundledDocument()

    static let starsEffectConfiguration: StarsButtonEffectLayer.Configuration? = document.flatMap { document in
        let runtime = LoomRuntime(document: document, trust: .app)
        return ChatLoomDrawnStarsReactionEffect.configuration(recipe: runtime.value(of: "reactionFlightStarsEmitterRecipe"))
    }

    static func makeStarsEffect() -> ChatLoomDrawnStarsReactionEffect {
        ChatLoomDrawnStarsReactionEffect(configuration: starsEffectConfiguration ?? .init())
    }
}
