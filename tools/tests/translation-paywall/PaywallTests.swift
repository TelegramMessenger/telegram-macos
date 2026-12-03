import Foundation

__SETTINGS__

enum Flag: Hashable { case translationHidden }
protocol CachedData: AnyObject { var flags: Set<Flag> { get set } }
class CachedChannelData: CachedData { var flags: Set<Flag> = [] }
class CachedGroupData: CachedData { var flags: Set<Flag> = [] }
class CachedUserData: CachedData { var flags: Set<Flag> = [] }
struct Peer { var isPremium: Bool }
struct Settings { var paywall: TranslatePaywall? }
struct TranslationState { var paywall = false }

func visibility(_ cachedData: Any?, premium: Bool, paywall: TranslatePaywall?) -> (hidden: Bool, paywall: Bool?) {
    let peer: Peer? = Peer(isPremium: premium)
    let settings = Settings(paywall: paywall)
    let translationState: TranslationState? = TranslationState()
    do {
        __VISIBILITY__
        return (isHidden, translationState?.paywall)
    }
}

var failures = 0
func check(_ passed: Bool, _ name: String) {
    print("\(passed ? "PASS" : "FAIL"): \(name)")
    if !passed { failures += 1 }
}

let now = Int32(Date().timeIntervalSince1970)
let eligible = TranslatePaywall(timestamp: now - 60, count: 3)
let dismissed = TranslatePaywall(timestamp: now + 7 * 24 * 60 * 60, count: 1)
let expired = TranslatePaywall(timestamp: now - 1, count: dismissed.count + 2)

for cachedData: any CachedData in [CachedChannelData(), CachedGroupData(), CachedUserData()] {
    let kind = String(describing: type(of: cachedData))
    let before = visibility(cachedData, premium: false, paywall: eligible)
    check(!before.hidden && before.paywall == true, "\(kind): eligible non-Premium prompt appears")
    check(visibility(cachedData, premium: false, paywall: nil).hidden == false, "\(kind): initial prompt remains available")
    check(visibility(cachedData, premium: false, paywall: dismissed).hidden, "\(kind): stored legacy cooldown suppresses prompt")
    check(visibility(cachedData, premium: false, paywall: dismissed).hidden, "\(kind): reopening respects stored legacy cooldown")
    let increased = dismissed.increase().increase().increase()
    check(visibility(cachedData, premium: false, paywall: increased).hidden, "\(kind): activity cannot bypass cooldown")
    check(!visibility(cachedData, premium: false, paywall: expired).hidden, "\(kind): eligible prompt returns after cooldown")
    let premium = visibility(cachedData, premium: true, paywall: dismissed)
    check(!premium.hidden && premium.paywall == false, "\(kind): Premium translation remains available")

    cachedData.flags.insert(.translationHidden)
    check(visibility(cachedData, premium: false, paywall: nil).hidden, "\(kind): per-chat flag hides the initial non-Premium prompt")
    check(visibility(cachedData, premium: true, paywall: eligible).hidden, "\(kind): per-chat flag hides the Premium bar")
    check(!visibility(CachedUserData(), premium: false, paywall: nil).hidden, "\(kind): hiding one chat leaves another chat visible")

    cachedData.flags.remove(.translationHidden)
    check(!visibility(cachedData, premium: false, paywall: nil).hidden, "\(kind): clearing the flag restores the non-Premium prompt")
    check(!visibility(cachedData, premium: true, paywall: eligible).hidden, "\(kind): clearing the flag restores the Premium bar")
}

check(visibility(nil, premium: false, paywall: eligible).hidden, "missing chat data stays hidden")
if failures > 0 { exit(1) }
