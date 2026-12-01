import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentProfilePhoto: Equatable {
    public let date: Int32
    public let video: Bool

    public init(date: Int32, video: Bool) {
        self.date = date
        self.video = video
    }

    static func day(_ date: Int32) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = .current
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(date)))
    }
}

public protocol LocalAgentProfilePhotosEnvironment: AnyObject {
    func profilePhotos() -> [LocalAgentProfilePhoto]?
    func deleteProfilePhoto(at index: Int) -> String?
    func makeProfilePhotoMain(at index: Int) -> String?
}

public extension LocalAgentProfilePhotosEnvironment {
    func profilePhotos() -> [LocalAgentProfilePhoto]? {
        return nil
    }

    func deleteProfilePhoto(at index: Int) -> String? {
        return "profile photos are not supported here"
    }

    func makeProfilePhotoMain(at index: Int) -> String? {
        return "profile photos are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performProfilePhotos(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "my_profile_photos" else {
            return nil
        }
        guard let photos = environment.profilePhotos() else {
            return .failure(.failed(L10n.profilePhotosActionsPhotosLoadFailed))
        }
        let listed: [[String: Any]] = photos.enumerated().map { index, photo in
            var item: [String: Any] = ["number": index + 1, "date": LocalAgentProfilePhoto.day(photo.date)]
            if photo.video {
                item["video"] = true
            }
            if index == 0 {
                item["main"] = true
            }
            return item
        }
        let task = LocalAgentActionDispatcher.string(params["action"]) ?? "list"
        guard task != "list" else {
            return .success(["photos": listed, "count": photos.count, "note": "profile_photo shows what is on the main one; set_photo adds a new one."])
        }
        guard ["delete", "make_main"].contains(task) else {
            return .failure(.invalid("action is list, delete or make_main"))
        }
        guard let number = LocalAgentActionDispatcher.optionalInt(params["number"]), number >= 1, photos.indices.contains(number - 1) else {
            return .failure(.invalid(photos.isEmpty ? "you have no profile photos" : "number is 1 to \(photos.count), from action list"))
        }
        let date = LocalAgentProfilePhoto.day(photos[number - 1].date)
        if task == "make_main" {
            guard number > 1 else {
                return .success(["main": 1, "note": "It already is the main photo."])
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.profilePhotosActionsChangeYourProfilePhoto, text: L10n.profilePhotosActionsChangePhotoInfo(date), actionTitle: L10n.profilePhotosActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.makeProfilePhotoMain(at: number - 1).map { .failure(.failed($0)) } ?? .success(["main": date])
            }
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.profilePhotosActionsDeleteAProfilePhoto, text: L10n.profilePhotosActionsDeletePhotoInfo(date, number == 1 ? L10n.profilePhotosActionsYourCurrentOne : ""), actionTitle: L10n.profilePhotosActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.deleteProfilePhoto(at: number - 1).map { .failure(.failed($0)) } ?? .success(["deleted": date, "left": photos.count - 1])
        }
    }
}

extension TelegramAgentEnvironment {
    private func loadProfilePhotos() -> [TelegramPeerPhoto]? {
        return wait(context.engine.peers.requestPeerPhotos(peerId: context.peerId) |> take(1), timeout: 20)
    }

    func profilePhotos() -> [LocalAgentProfilePhoto]? {
        return loadProfilePhotos()?.map { LocalAgentProfilePhoto(date: $0.date, video: !$0.image.videoRepresentations.isEmpty) }
    }

    func deleteProfilePhoto(at index: Int) -> String? {
        guard let photos = loadProfilePhotos(), photos.indices.contains(index), let reference = photos[index].image.reference else {
            return L10n.profilePhotosActionsPhotoGone
        }
        return wait(context.engine.accountData.removeAccountPhoto(reference: reference) |> take(1), timeout: 20) == nil ? L10n.profilePhotosActionsDeleteTimedOut : nil
    }

    func makeProfilePhotoMain(at index: Int) -> String? {
        guard let photos = loadProfilePhotos(), photos.indices.contains(index), let reference = photos[index].image.reference else {
            return L10n.profilePhotosActionsPhotoGone
        }
        let photo = photos[index].image
        return wait(context.engine.accountData.updatePeerPhotoExisting(reference: reference, representations: photo.representations, videoRepresentations: photo.videoRepresentations) |> take(1), timeout: 20) == nil ? L10n.profilePhotosActionsChangeTimedOut : nil
    }
}
