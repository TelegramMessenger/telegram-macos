import Foundation

@objc public protocol WidgetValidatorServiceXPC {
    func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void)
    func validatorSend(_ request: Data)
    func validatorCall(_ request: Data, reply: @escaping (Data) -> Void)
}

extension WidgetValidatorXPCInterface {
    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetValidatorServiceXPC.self)
    }
}
