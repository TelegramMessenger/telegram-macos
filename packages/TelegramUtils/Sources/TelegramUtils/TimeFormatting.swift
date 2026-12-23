
public func autoremoveLocalized(_ ttl: Int, roundToCeil: Bool = false) -> String {
    if ttl < 60 { return L.timer.seconds(ttl) }
    if ttl < 3600 { return L.timer.minutes(ttl / 60) }
    if ttl < 86400 { return L.timer.hours(ttl / 3600) }
    if ttl < 604800 { return L.timer.days(roundToCeil ? 1 + (ttl - 1) / 86400 : ttl / 86400) }
    if roundToCeil { return L.timer.weeks(1 + (ttl - 1) / 604800) }
    if ttl >= 365 * 86400 { return L.timer.years(ttl / (365 * 86400)) }
    let weeks = ttl / 604800
    return weeks >= 4 ? L.timer.months(weeks / 4) : L.timer.weeks(weeks)
}

private func paddedTwoDigits(_ value: Int) -> String {
    value < 10 ? "0\(value)" : "\(value)"
}

public func slowModeTooltipText(_ timeout: Int32) -> String {
    L.channel.slowModeToolTip(paddedTwoDigits(Int(timeout / 60)), paddedTwoDigits(Int(timeout % 60)))
}

public func timeIntervalString(_ value: Int) -> String {
    if value < 60 { return L.timer.seconds(value) }
    if value < 3600 { return L.timer.minutes(value / 60) }
    if value < 86400 { return L.timer.hours(value / 3600) }
    if value < 7 * 86400 { return L.timer.days(value / 86400) }
    if value < 30 * 86400 { return L.timer.weeks(value / (7 * 86400)) }
    if value < 360 * 86400 { return L.timer.months(value / (30 * 86400)) }
    return L.timer.years(max(1, value / (365 * 86400)))
}

public func timerText(_ durationValue: Int, addminus: Bool = true) -> String {
    let duration = Int(clamping: durationValue.magnitude)
    let formatted = duration >= 86400 ? timeIntervalString(duration) : timerClock(duration)
    return addminus && durationValue < 0 ? "-" + formatted : formatted
}

func timerClock(_ duration: Int, alwaysShowHours: Bool = false) -> String {
    let hours = duration / 3600
    let prefix = alwaysShowHours || hours != 0 ? paddedTwoDigits(hours) + ":" : ""
    return prefix + paddedTwoDigits(duration / 60 % 60) + ":" + paddedTwoDigits(duration % 60)
}
