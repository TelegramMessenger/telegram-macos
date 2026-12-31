import LoomGeometry

package func pipOrigin(in screen: CGRect, size: CGSize) -> CGPoint {
    NSMakePoint(NSMaxX(screen) - size.width - 30, NSMaxY(screen) - size.height - 50)
}

package func pipRotatedFrame(_ frame: CGRect) -> CGRect {
    NSMakeRect(NSMidX(frame) - frame.size.height / 2, NSMidY(frame) - frame.size.width / 2, frame.size.height, frame.size.width)
}

package func pipAdjustedFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
    func shift(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start < 0 ? min(30 - start, end) : end < 0 ? max(end - 30, -start) : 0 }
    return NSOffsetRect(frame, shift(NSMinX(frame) - NSMinX(visible), NSMaxX(visible) - NSMaxX(frame)),
                               shift(NSMinY(frame) - NSMinY(visible), NSMaxY(visible) - NSMaxY(frame)))
}

package func shouldResumePip(forcePaused: Bool, isPlaying: Bool) -> Bool {
    return forcePaused && !isPlaying
}

package func endFullScreenPlayback(isFullscreen: Bool, exit: () -> Void, pause: () -> Void) {
    guard isFullscreen else { return }
    exit()
    pause()
}
