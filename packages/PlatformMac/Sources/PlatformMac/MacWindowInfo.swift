import PlatformServices

extension MacScreens: PlatformWindowInspecting {
    func inspectWindow(number: Int) -> PlatformWindowInfo? {
        guard number > 0, let id = UInt32(exactly: number), let (pid, layer, owner, title, topY, rect) = windowDetails(id) else { return nil }
        let frame = PlatformScreen.logicalFrame(left: rect.left, bottom: rect.bottom, width: rect.width, height: rect.height, topY: topY)
        return PlatformWindowInfo(processIdentifier: pid, layer: layer, ownerName: owner, title: title.flatMap { $0.isEmpty ? nil : $0 }, frame: frame)
    }
}
