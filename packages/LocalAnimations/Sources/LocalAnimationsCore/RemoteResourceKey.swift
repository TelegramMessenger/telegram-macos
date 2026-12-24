public func remoteResourceKey(name: String, ext: String) -> String {
    return ext.isEmpty ? name : "\(name).\(ext)"
}
