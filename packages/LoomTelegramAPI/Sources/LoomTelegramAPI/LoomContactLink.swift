public enum LoomContactLink {
    public static func delay(expires: Int, now: Int, attempt: Int) -> Double {
        expires > now ? Double(expires) - Double(now) : Double(min(15, 1 << min(4, max(0, attempt))))
    }
}
