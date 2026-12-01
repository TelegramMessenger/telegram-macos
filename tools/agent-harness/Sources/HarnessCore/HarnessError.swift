import Foundation

public enum HarnessError: Error, CustomStringConvertible, LocalizedError {
    case invalidArgument(String)
    case missingSecret(SecretKind)
    case keychain(OSStatus)
    case notProvisioned
    case provisioning(String)
    case virtualMachine(String)
    case download(String)

    public var description: String {
        switch self {
        case let .invalidArgument(message): return message
        case let .missingSecret(kind): return "missing secret \(kind.rawValue); run: agent-harness secret set \(kind.rawValue)"
        case let .keychain(status): return "keychain error \(status): \(SecCopyErrorMessageString(status, nil) as String? ?? "")"
        case .notProvisioned: return "the VM is not provisioned yet; run: agent-harness provision"
        case let .provisioning(message): return "provisioning failed: \(message)"
        case let .virtualMachine(message): return "virtual machine: \(message)"
        case let .download(message): return "download failed: \(message)"
        }
    }

    public var errorDescription: String? {
        switch self {
        case let .invalidArgument(message): return CoreL10n.diagnostic(message)
        case let .missingSecret(kind): return CoreL10n.tr("harnessError.missingSecret", kind.rawValue, kind.rawValue)
        case let .keychain(status): return CoreL10n.tr("harnessError.keychain", CoreL10n.argument(status), SecCopyErrorMessageString(status, nil) as String? ?? "")
        case .notProvisioned: return CoreL10n.tr("harnessError.notProvisioned")
        case let .provisioning(message): return CoreL10n.tr("harnessError.provisioning", CoreL10n.diagnostic(message))
        case let .virtualMachine(message): return CoreL10n.tr("harnessError.vm", CoreL10n.diagnostic(message))
        case let .download(message): return CoreL10n.tr("harnessError.download", CoreL10n.diagnostic(message))
        }
    }

}

public enum HarnessMessage {
    public static func diagnostic(_ error: Error) -> String {
        if let failure = error as? HarnessFailure { return failure.message }
        if let clipboard = error as? DictationPasteError { return clipboard.englishDescription ?? "\(clipboard)" }
        if let harness = error as? HarnessError { return harness.description }
        if let link = error as? AgentLinkError { return link.description }
        if let recognition = error as? DictationRecognitionError { return recognition.message }
        return (error as NSError).localizedDescription
    }

    public static func text(_ error: Error) -> String {
        if let failure = error as? HarnessFailure {
            return failure.localizedMessage
        }
        if let harnessError = error as? HarnessError {
            return harnessError.localizedDescription
        }
        if let linkError = error as? AgentLinkError {
            return linkError.localizedDescription
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        let bridged = error as NSError
        if [NSURLErrorDomain, NSCocoaErrorDomain, NSPOSIXErrorDomain].contains(bridged.domain) {
            return bridged.localizedDescription
        }
        return CoreL10n.diagnostic("\(error)")
    }
}
