import Foundation

extension Harness {
    var smallModelRouter: SmallModelRouter {
        return SmallModelRouter(onDevice: OnDeviceAI.modelStatus == "available" ? { system, user, timeout in
            OnDeviceAI.respond(instructions: system, prompt: user, timeout: timeout)
        } : nil, supportsLanguage: OnDeviceAI.supports(language:), detectLanguage: OnDeviceAI.language, main: { [weak self] system, user in
            guard let self, let proxy = self.currentProxy else {
                return .failure(HarnessFailure("The agent isn't running. Start it in Dictator."))
            }
            return proxy.quickCompletion(system: system, user: user)
        }, journal: journal)
    }
}
