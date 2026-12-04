import Loom3D
import LoomGLTF

enum DemoModels {
    static func register() {
        DemoCharacter3D.register()
        if let payload = try? GLTFImporter.payload(from: DemoGLTF3D.glb()) {
            ModelLibrary.register(name: DemoGLTF3D.name, payload: payload)
        }
    }
}
