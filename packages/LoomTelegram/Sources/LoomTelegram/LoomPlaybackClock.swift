import LoomCore

public enum LoomPlaybackClock {
    private static let shape = LoomShape.builder(["begin", "duration", "offset", "seek", "speed"])

    public static func record(duration: Double, begin: Double, offset: Double, speed: Double, seek: Int) -> Value {
        shape.make(.double(begin), .double(duration), .double(offset), .int(seek), .double(speed))
    }
}
