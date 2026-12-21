import LoomCore

public extension LoomAttachmentCommand {
    static func install(_ libraries: LoomLibraries, height: @escaping (String, Double) -> Value,
                        perform: @escaping (Self, LoomCall) -> Void) {
        libraries.implement("app.attachmentHeight") { args in
            guard args.count == 2, let row = args.first?.asString, let width = args.last?.asFiniteDouble, width > 0 else { return .null }
            return height(row, width)
        }
        for name in actions {
            libraries.implementAction(name) { args, call in
                if let command = decode(name, args) { perform(command, call) }
            }
        }
    }
}
