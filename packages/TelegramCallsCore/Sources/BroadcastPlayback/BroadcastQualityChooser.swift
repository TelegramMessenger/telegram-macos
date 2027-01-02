// Ported from hls.js v1.7.3 (src/controller/abr-controller.ts, src/utils/ewma-bandwidth-estimator.ts), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

import Foundation

enum BroadcastQualityChooser {
    static func choose(_ channels: [BroadcastVideoChannelRequest], lastChosen: [String: BroadcastQuality], bitsPerSecond: [Double],
                       fixedBitsPerSecond: Double, estimate: Double, bufferStarvationDelay: Double, ttfbSeconds: Double) -> [BroadcastQuality] {
        if channels.isEmpty {
            return []
        }
        let floors = channels.map { min($0.minQuality, $0.maxQuality) }
        let previous = channels.map { lastChosen[$0.endpointId] }
        // Step 1: a choice that never rebuffers (only with something buffered); step 2: up to one segment of rebuffering.
        let starvations: [Double] = bufferStarvationDelay > 0.0 ? [0.0, 1.0] : [1.0]
        for maxStarvation in starvations {
            var levels = channels.map(\.maxQuality)
            while true {
                // hls.js judges the first choice against the top level.
                let isUpSwitch = zip(levels, previous).contains(where: { level, last in level > last ?? .full })
                let bandwidth = (isUpSwitch ? 0.7 : 0.95) * estimate
                var bits = fixedBitsPerSecond
                for level in levels {
                    bits += bitsPerSecond[level.rawValue]
                }
                let fetchDuration = ttfbSeconds + bits / bandwidth
                let fetchAllows = fetchDuration <= ttfbSeconds || !fetchDuration.isFinite || fetchDuration < bufferStarvationDelay + maxStarvation
                if bandwidth >= bits && fetchAllows {
                    return levels
                }
                guard let index = levels.indices.first(where: { levels[$0] > floors[$0] }), let lower = BroadcastQuality(rawValue: levels[index].rawValue - 1) else {
                    break
                }
                levels[index] = lower
            }
        }
        // Step 3: nothing fits; the floors if they are cheaper than the current choice.
        let current = channels.indices.map { min(max(previous[$0] ?? channels[$0].maxQuality, floors[$0]), channels[$0].maxQuality) }
        let floorBits = floors.reduce(0.0, { $0 + bitsPerSecond[$1.rawValue] })
        let currentBits = current.reduce(0.0, { $0 + bitsPerSecond[$1.rawValue] })
        return floorBits < currentBits ? floors : current
    }
}
