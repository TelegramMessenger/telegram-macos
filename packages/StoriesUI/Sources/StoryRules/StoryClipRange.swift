extension ClosedRange<Double> {
    package func nearest(_ time: Double) -> Double { Swift.min(upperBound, Swift.max(lowerBound, time)) }
    package func frameTime(_ time: Double) -> Double { Swift.max(lowerBound, Swift.min(time, upperBound - 0.01)) }
    package func resumeTime(_ time: Double) -> Double { contains(time) && time < upperBound - 0.05 ? time : lowerBound }
}
