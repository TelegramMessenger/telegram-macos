import Foundation

package enum CallDredSettings {
    static let customParametersKey = "audio_dred"

    static func serverValue(customParameters: String?) -> Bool? {
        guard let object = self.object(customParameters), let value = object[self.customParametersKey] as? NSNumber else {
            return nil
        }
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else {
            return nil
        }
        return value.boolValue
    }

    package static func requested(customParameters: String?) -> Bool {
        return self.serverValue(customParameters: customParameters) ?? true
    }

    static func usesWeights(customParameters: String?, bridgeSupportsDred: Bool) -> Bool {
        return bridgeSupportsDred && self.requested(customParameters: customParameters)
    }

    package struct CallStart: Equatable {
        package var weights: Data?
        package var prefetches: Bool
    }

    package static func callStart(customParameters: String?, bridgeSupportsDred: Bool, inMemoryWeights: Data?) -> CallStart {
        guard self.usesWeights(customParameters: customParameters, bridgeSupportsDred: bridgeSupportsDred) else {
            return CallStart(weights: nil, prefetches: false)
        }
        if let inMemoryWeights {
            return CallStart(weights: inMemoryWeights, prefetches: false)
        }
        return CallStart(weights: nil, prefetches: true)
    }

    package static func logLine(customParameters: String?, bridgeSupportsDred: Bool, weightsSize: Int?) -> String {
        let server = self.serverValue(customParameters: customParameters).map { $0 ? "true" : "false" } ?? "absent"
        let weights = weightsSize.map { "\($0) bytes" } ?? "none"
        return "Opus DRED (1:1): server audio_dred \(server), weights \(weights)\(bridgeSupportsDred ? "" : ", not in this build")"
    }

    private static func object(_ customParameters: String?) -> [String: Any]? {
        guard let customParameters, let data = customParameters.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
