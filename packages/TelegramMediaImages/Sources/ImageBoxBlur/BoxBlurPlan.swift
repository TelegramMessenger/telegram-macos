package struct BoxBlurPlan {
    package let boxSize: Int
    package let iterations: Int
    package var isIdentity: Bool { boxSize == 1 || iterations == 0 }

    package init?(radius: Double, iterations: Int) {
        guard radius.isFinite, iterations >= 0,
              let size = UInt32(exactly: max(0, radius).rounded(.towardZero)) else { return nil }
        self.boxSize = Int(size | 1)
        self.iterations = iterations
    }

    package func apply(to pixels: consuming [UInt8], width: Int, height: Int, rowBytes: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= rowBytes / 4, height <= pixels.count / rowBytes else { return nil }
        if isIdentity { return pixels }
        guard isValidBoxBlur(pixelsCount: pixels.count, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize) else {
            return nil
        }
        var current = pixels
        var next = makeBlurOutput(from: current, width: width, height: height, rowBytes: rowBytes)
        if boxSize <= maxFastBoxSize {
            var columns = ContiguousArray<SIMD4<UInt32>>(repeating: .zero, count: width)
            for _ in 0 ..< iterations {
                boxBlurPassFast(current, into: &next, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize)
                swap(&current, &next)
            }
        } else {
            var columns = ContiguousArray<SIMD4<UInt64>>(repeating: .zero, count: width)
            for _ in 0 ..< iterations {
                boxBlurPassWide(current, into: &next, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize)
                swap(&current, &next)
            }
        }
        return current
    }
}
