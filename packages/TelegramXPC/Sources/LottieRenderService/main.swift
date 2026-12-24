import IsolatedProcess
import LottieRenderCore
import LottieRenderHelper
import LottieRenderPortable

let gate = LottieMemoryGate()
ProcessIsolatedHelper.run(.lottieRender) { request, isCancelled in gate.answer(request, isCancelled: isCancelled) }
