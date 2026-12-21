public enum PageDirection: UInt8, Hashable, Codable {
    case older
    case newer
}

public enum PositionEvent: Hashable {
    case inputBegan(UserInputKind)
    case inputStep(UserInputKind, settleAfter: Double)
    case inputEnded(UserInputKind)
    case frame
    case navigationMotionEnded(IntentId)
    case timer(TimerRequest)
    case visibility(Bool)
    case pageFailed(PageDirection)
    case motionPolicy(MotionPolicy)
}
