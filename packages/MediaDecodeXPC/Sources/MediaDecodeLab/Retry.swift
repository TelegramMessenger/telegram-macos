import Foundation

func mediaLabRetry<T>(deadline: Double, now: () -> Double, wait: () -> Void, retryable: (Error) -> Bool, expired: () -> Error, operation: () throws -> T) throws -> T {
    while true {
        do {
            return try operation()
        } catch {
            guard retryable(error) else { throw error }
            guard now() < deadline else { throw expired() }
            wait()
        }
    }
}
