package struct SettingsAccounts<Account, ID: Equatable> {
    package let accounts: [Account]
    package let current: ID
    package let support, hiddenChatsPrivate, premiumBlocked: Bool

    package init(accounts: [Account], current: ID, support: Bool, hiddenChatsPrivate: Bool, premiumBlocked: Bool) {
        (self.accounts, self.current, self.support) = (accounts, current, support)
        (self.hiddenChatsPrivate, self.premiumBlocked) = (hiddenChatsPrivate, premiumBlocked)
    }

    package func canManage(_ id: ID) -> Bool { !support && (id != current || hiddenChatsPrivate) }
    package func canAdd(limit: Int) -> Bool { !support && accounts.count < limit + (premiumBlocked ? 0 : 1) }
    package func requiresPremium(limit: Int, isPremium: (Account) -> Bool) -> Bool {
        accounts.count == limit && !accounts.contains(where: isPremium)
    }
}
