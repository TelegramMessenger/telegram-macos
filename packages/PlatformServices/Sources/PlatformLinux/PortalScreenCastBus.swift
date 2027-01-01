public protocol PortalScreenCastBus: AnyObject {
    func availableSourceTypes(reply: @escaping (_ types: UInt32?) -> Void)
}
