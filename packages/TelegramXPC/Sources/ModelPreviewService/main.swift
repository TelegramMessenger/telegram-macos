import IsolatedProcess
import ModelPreviewCore
import ModelPreviewServer
import PlatformServices

ProcessIsolatedHelper.run(ModelPreviewRequest.helper, channels: ModelPreviewGLTF.host()) { _, _ in
    .failure(.unsupportedInput)
}
