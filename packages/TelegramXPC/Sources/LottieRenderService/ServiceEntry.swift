import IsolatedProcess
import LottieRenderCore

@_cdecl("isolated_helper_main")
public func runLottieRenderHelper() {
    ProcessIsolatedHelper.run(.lottieRender, work: LottieHelper().answer)
}
