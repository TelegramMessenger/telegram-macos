import Foundation

public final class PreviewSenderPendingActions {
    public final class Token {
        private let validate: () -> Bool
        private var consumed = false

        fileprivate init(validate: @escaping () -> Bool) { self.validate = validate }

        public var isCurrent: Bool { !consumed && validate() }

        public func take() -> Bool {
            guard !consumed else { return false }
            consumed = true
            return validate()
        }
    }

    private var revision = UUID()
    public private(set) var isClosed = false

    public init() {}

    public func invalidate() { revision = UUID() }

    public func close() {
        isClosed = true
        invalidate()
    }

    public func capture() -> () -> Bool {
        let token = captureToken()
        return { token.take() }
    }

    public func captureToken() -> Token {
        invalidate()
        let revision = self.revision
        return Token { [weak self] in
            guard let self, !self.isClosed else { return false }
            return self.revision == revision
        }
    }
}
