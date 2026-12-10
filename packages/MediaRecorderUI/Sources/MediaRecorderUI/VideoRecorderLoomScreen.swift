import InputDataUI
import LoomCore
import TelegramContext
import MediaRecorder

func videoRecorderLoomScreen(
    context: any AccountContextProtocol,
    environment: LoomUIEnvironment,
    recorder: VideoRecorderLoomLibrary.Screen,
    state: [String: Value] = ["limit": .double(VideoRecorderPipeline.videoMessageMaxDuration)],
    onResult: ((Value) -> Void)? = nil
) -> LoomScreenController? {
    LoomScreens.make(
        .bundled(id: "recorder.video", bundle: .module),
        environment: environment,
        account: context,
        state: state,
        libraries: recorder.libraries,
        media: recorder.media,
        images: recorder.images,
        onResult: onResult
    ) as? LoomScreenController
}
