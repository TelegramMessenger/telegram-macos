package func mutedAfterScreenCapturePicker(mutedAtOpen: Bool, isMuted: Bool, wantsToSpeak: Bool) -> Bool {
    let changedInPicker = wantsToSpeak == mutedAtOpen
    return changedInPicker ? !wantsToSpeak : isMuted
}
