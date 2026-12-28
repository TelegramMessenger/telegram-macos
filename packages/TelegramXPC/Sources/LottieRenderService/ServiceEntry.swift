import IsolatedProcess
import LottieRenderCore
import LottieRenderPortable

@_cdecl("isolated_helper_main")
public func runLottieRenderHelper() {
    ProcessIsolatedHelper.run(.lottieRender, work: LottieMemoryGate().answer)
}
