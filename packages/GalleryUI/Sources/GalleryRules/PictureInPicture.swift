import Foundation

package func pipOrigin(in screen: CGRect, size: CGSize) -> CGPoint {
    CGPoint(x: screen.maxX - size.width - 30, y: screen.maxY - size.height - 50)
}

package func pipRotatedFrame(_ frame: CGRect) -> CGRect {
    CGRect(x: frame.midX - frame.height / 2, y: frame.midY - frame.width / 2, width: frame.height, height: frame.width)
}

package func pipAdjustedFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
    var adjusted = frame
    if frame.maxX > visible.maxX && frame.minX < visible.maxX { adjusted.origin.x = visible.maxX - frame.width - 30 }
    if frame.minY < visible.minY { adjusted.origin.y = visible.minY + 30 }
    if frame.minX < visible.minX { adjusted.origin.x = visible.minX + 30 }
    return adjusted
}

package func shouldResumePip(forcePaused: Bool, isPlaying: Bool) -> Bool {
    return forcePaused && !isPlaying
}

package func endFullScreenPlayback(isFullscreen: Bool, exit: () -> Void, pause: () -> Void) {
    guard isFullscreen else { return }
    exit()
    pause()
}
