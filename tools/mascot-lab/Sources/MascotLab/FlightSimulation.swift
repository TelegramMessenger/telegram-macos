import simd

struct FlightSimulation {
    var position = SIMD3<Float>(0.48, 0.08, 0)
    var velocity = SIMD3<Float>(0, 0.06, -0.3)
    var forward = SIMD3<Float>(0, 0, -1)
    var bank: Float = 0
    private var phase: Float = 0
    private var accumulator: Float = 0
    let step: Float = 1 / 120

    var right: SIMD3<Float> {
        let lateral = simd_normalize(simd_cross(forward, SIMD3<Float>(0,1,0)))
        let vertical = simd_normalize(simd_cross(lateral, forward))
        return lateral * cos(bank) + vertical * sin(bank)
    }

    var up: SIMD3<Float> { simd_normalize(simd_cross(right, forward)) }

    mutating func advance(delta: Float, speed: Float) {
        accumulator += min(max(delta, 0), 0.1)
        while accumulator >= step {
            integrate(speed: speed)
            accumulator -= step
        }
    }

    private mutating func integrate(speed: Float) {
        let rate = max(speed, 0.1)
        phase += step * rate
        let target = SIMD3<Float>(0.48*cos(phase), 0.08+0.12*sin(phase*2), -0.37*sin(phase))
        let targetVelocity = SIMD3<Float>(-0.48*sin(phase),0.24*cos(phase*2),-0.37*cos(phase)) * rate
        let wind = SIMD3<Float>(sin(phase*3.1),cos(phase*2.3)*0.4,sin(phase*1.7)) * 0.025
        var acceleration = (target-position)*9 + (targetVelocity-velocity)*4.5 + wind - velocity*simd_length(velocity)*0.12
        let force = simd_length(acceleration)
        if force > 2.8 { acceleration *= 2.8/force }
        velocity += acceleration*step
        position += velocity*step
        if simd_length(velocity) > 0.001 {
            let desired = simd_normalize(velocity)
            forward = simd_normalize(forward+(desired-forward)*(1-exp(-step*7)))
        }
        let lateral = simd_normalize(simd_cross(forward,SIMD3<Float>(0,1,0)))
        let targetBank = max(-0.8,min(0.8,-atan2(simd_dot(acceleration,lateral),1.1)))
        bank += (targetBank-bank)*(1-exp(-step*4))
    }
}
