import DocumentRecords
import PlatformServices

extension DocumentOperation {
    public var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
    public init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }
}
