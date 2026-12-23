import IsolatedProcess
import ModelPreviewGLTF
import ModelPreviewMessages
import PlatformServices

ProcessIsolatedHelper.run(ModelPreviewRequest.helper, channels: ModelPreviewGLTF.host()) { _, _ in
    .failure(.unsupportedInput)
}
