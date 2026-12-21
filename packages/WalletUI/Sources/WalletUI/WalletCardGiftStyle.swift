import WalletContext

@available(macOS 10.15, *)
func walletCardStyleKey(_ style: WalletContext.CardGiftStyle?) -> String {
    guard let style else {
        return "stock"
    }
    return "\(style.innerColor)_\(style.outerColor)"
}
