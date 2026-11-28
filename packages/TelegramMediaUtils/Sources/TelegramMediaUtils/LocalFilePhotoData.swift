import Foundation

func localFilePhotoData(path: String, justThumbail: Bool) -> (thumbnail: Data?, fullSize: Data?) {
    let fullSizeData = try? Data(contentsOf: URL(fileURLWithPath: path))
    return (justThumbail ? fullSizeData : nil, fullSizeData)
}
