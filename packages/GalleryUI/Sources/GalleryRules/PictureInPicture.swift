import Foundation

package func pipOrigin(in screen: CGRect, size: CGSize) -> CGPoint {
    CGPoint(x: screen.maxX - size.width - 30, y: screen.maxY - size.height - 50)
}

package func pipRotatedFrame(_ frame: CGRect) -> CGRect {
    CGRect(x: frame.midX - frame.height / 2, y: frame.midY - frame.width / 2, width: frame.height, height: frame.width)
}

package func pipAdjustedFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
    func shift(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start < 0 ? min(30 - start, end) : end < 0 ? max(end - 30, -start) : 0 }
    return frame.offsetBy(dx: shift(frame.minX - visible.minX, visible.maxX - frame.maxX),
                          dy: shift(frame.minY - visible.minY, visible.maxY - frame.maxY))
}

package func shouldResumePip(forcePaused: Bool, isPlaying: Bool) -> Bool {
    return forcePaused && !isPlaying
}

package func endFullScreenPlayback(isFullscreen: Bool, exit: () -> Void, pause: () -> Void) {
    guard isFullscreen else { return }
    exit()
    pause()
}
