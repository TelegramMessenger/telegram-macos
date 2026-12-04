import Foundation
import SwiftSignalKit
import LoomCore
import LocalAgent

public enum AIAssistantLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementAction("ai.saveAgent") { args, call in
            guard args.count == 5, let id = args[1].asInt else { return }
            let event = args[0].text
            let name = args[2].text
            let instructions = args[3].text
            let avatar = LocalAgentAvatar(loom: args[4])
            _ = (AIAssistantService.shared.perform { $0.saveAgent(id: id, name: name, instructions: instructions, avatar: avatar, speed: nil) } |> deliverOnMainQueue).start(next: { saved in
                call.send(event, [.string(""), saved.loomValue])
            }, error: { error in
                call.send(event, [.string(AIAssistantChatContents.describe(error)), .null])
            })
        }
    }
}

extension LocalAgentAvatar {
    init?(loom value: Value) {
        guard case let .record(fields) = value, let emoji = fields["emoji"]?.asString, !emoji.isEmpty else {
            return nil
        }
        self.init(emoji: emoji, palette: fields["palette"]?.asInt ?? 0, shape: fields["shape"]?.asInt ?? 0)
    }

    var loomValue: Value {
        return .record(["emoji": .string(emoji), "palette": .int(palette), "shape": .int(shape)])
    }
}

extension LocalAgentCustomAgent {
    init?(loom value: Value) {
        guard case let .record(fields) = value, let id = fields["id"]?.asInt, let name = fields["name"]?.asString else {
            return nil
        }
        self.init(id: id, name: name, instructions: fields["instructions"]?.asString ?? "", speed: fields["speed"]?.asString ?? "auto", created: fields["created"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, avatar: fields["avatar"].flatMap { LocalAgentAvatar(loom: $0) }, role: fields["role"]?.asString ?? "", routines: fields["routines"]?.asInt ?? 0)
    }

    var loomValue: Value {
        var fields: [String: Value] = ["id": .int(id), "name": .string(name), "instructions": .string(instructions), "speed": .string(speed), "avatar": avatar.loomValue, "role": .string(role), "routines": .int(routines)]
        if let created {
            fields["created"] = .double(created.timeIntervalSince1970)
        }
        return .record(fields)
    }
}
