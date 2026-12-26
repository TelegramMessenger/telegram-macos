import InAppSettings

public func isLite(_ key: LiteModeKey) -> Bool {
    let (mode, battery) = LiteMode.current()
    return mode.isLite(key, batteryLevel: battery)
}
