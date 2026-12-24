import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientAccess {
    var forwarding: Bool?
    var joinToSend: Bool?
    var approve: Bool?
}

protocol ClientProfiles: AnyObject {
    func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError>
    func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure>
    func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure>
    func setBirthday(_ birthday: TelegramBirthday?) -> Signal<Never, ClientFailure>
    func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure>
    func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure>
    func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure>
}
