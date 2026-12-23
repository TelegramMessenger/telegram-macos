import ClientPlatform
import Foundation

enum ClientInstance {
    static var received: ([String]) -> Void = { _ in }

    static func hand(_ links: [String], in folder: String) -> Bool {
        client_instance(folder, links.joined(separator: "\n")) { message in
            let links = String(cString: message).split(separator: "\n").map(String.init)
            DispatchQueue.main.async { ClientInstance.received(links) }
        }
    }

    static func release() { client_instance_release() }
}
