
public let normalAccountsLimit: Int = 3

public func canAddAccount(count: Int, premium: Bool) -> Bool { count < normalAccountsLimit + (premium ? 1 : 0) }
