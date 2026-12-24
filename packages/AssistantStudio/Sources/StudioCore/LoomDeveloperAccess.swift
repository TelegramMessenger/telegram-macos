import LoomCore

public enum LoomDeveloperAccess: String, CaseIterable {
    case full
    case user
    case app

    public var trust: LoomTrust { self == .app ? .app : .user }
}
