import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LoomAssetClient

private let appStoreLookupQueue = DispatchQueue(label: "ChatListUI.appStoreLookup", qos: .utility)

public func checkForAppstoreUpdate(completion: @escaping (Bool) -> Void) {
    guard let bundleID = Bundle.main.bundleIdentifier, var components = URLComponents(string: "https://itunes.apple.com/lookup") else {
        return
    }
    components.queryItems = [URLQueryItem(name: "bundleId", value: bundleID)]
    guard let url = components.url else {
        return
    }
    URLSession.shared.dataTask(with: url) { data, _, error in
        guard let data, error == nil else {
            return
        }
        appStoreLookupQueue.async {
            let response = (try? LoomAssetClient.shared.value(data, operation: .json))?.foundationObject as? [String: Any]
            guard let results = response?["results"] as? [[String: Any]], let appStoreVersion = results.first?["version"] as? String else {
                return
            }
            let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            DispatchQueue.main.async {
                if let currentVersion, currentVersion < appStoreVersion {
                    completion(true)
                } else {
                    completion(false)
                }
            }
        }
    }.resume()
}
