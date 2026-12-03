import Foundation
import Contacts
import DocumentXPC
import DocumentServer
import Darwin

struct LabFailure: Error { let message: String }

func receive<T>(_ body: (@escaping (T?) -> Void) -> Void) throws -> T? {
    let semaphore = DispatchSemaphore(value: 0)
    var result: T?
    body { result = $0; semaphore.signal() }
    guard semaphore.wait(timeout: .now() + 10) == .success else { throw LabFailure(message: "Callback timed out") }
    return result
}

func names(_ contact: CNContact) -> [String] {
    [contact.givenName, contact.familyName, contact.middleName, contact.namePrefix, contact.nameSuffix, contact.organizationName, contact.jobTitle]
}

func date(_ birthday: DateComponents?) -> [String] {
    [birthday?.era, birthday?.year, birthday?.month, birthday?.day].map { $0.map(String.init) ?? "nil" }
}

func displayed(_ contact: CNContact?) -> [String]? {
    guard let contact else { return nil }
    var result = names(contact) + date(contact.birthday)
    for field in contact.phoneNumbers { result += ["phone", field.label ?? "nil", originalFormatPhoneNumber(field.value.stringValue)] }
    for field in contact.emailAddresses { result += ["email", field.label ?? "nil", field.value as String] }
    for field in contact.urlAddresses { result += ["url", field.label ?? "nil", field.value as String] }
    for field in contact.postalAddresses { result += ["postal", field.label ?? "nil", field.value.street + "\n" + field.value.city + "\n" + field.value.country] }
    for field in contact.socialProfiles { result += ["social", field.value.service, field.value.urlString] }
    for field in contact.instantMessageAddresses { result += ["instantMessage", field.value.service, field.value.username] }
    return result
}

func displayed(_ contact: DocumentContact?) -> [String]? {
    guard let contact, contact.isValid else { return nil }
    var result = [contact.givenName, contact.familyName, contact.middleName, contact.namePrefix, contact.nameSuffix, contact.organizationName, contact.jobTitle] + date(contact.birthday)
    for field in contact.fields { result += [field.kind.rawValue, field.label ?? "nil", field.value] }
    return result
}

final class CrashControl {
    private let lock = NSLock()
    private var confirmedSandbox = false
    private var sent = 0
    private var completed = 0
    private var connections = 0
    private var stages: [(String, UInt64)] = []
    func stages(since start: UInt64) -> [String: UInt64] {
        lock.lock()
        defer { lock.unlock() }
        var result: [String: UInt64] = [:]
        for (stage, time) in stages where time >= start && result[stage] == nil { result[stage] = time - start }
        return result
    }
    var snapshot: (sandbox: Bool, sent: Int, completed: Int, connections: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (confirmedSandbox, sent, completed, connections)
    }
    func record(_ stage: DocumentClient.Stage) {
        lock.lock()
        defer { lock.unlock() }
        if stages.count < 64 { stages.append((stage.rawValue, DispatchTime.now().uptimeNanoseconds)) }
        if stage == .sandboxConfirmed { confirmedSandbox = true }
        switch stage {
        case .requestSent: sent += 1
        case .completionDelivered: completed += 1
        case .connectionStarted: connections += 1
        default: break
        }
    }
}

struct Case: Codable {
    let name: String
    let parity: Bool
    let preview_parity: Bool
    let cold_baseline_ns: UInt64
    let cold_isolated_ns: UInt64
    let cold_preview_ns: UInt64?
    let baseline_ns: [UInt64]
    let isolated_ns: [UInt64]
    let preview_ns: [UInt64]
    let fresh_baseline_ns: [UInt64]
    let fresh_isolated_ns: [UInt64]
    let displayed_complete: Bool
    let displayed_baseline_ns: [UInt64]
    let displayed_isolated_ns: [UInt64]
    let displayed_dwell_ns: [UInt64]
    let prefetch_ready_ns: [UInt64?]
    let recognition_complete: Bool
    let recognition_busy: Bool
    let recognition_baseline_ns: [UInt64]
    let recognition_isolated_ns: [UInt64]
    let recognition_dwell_ns: [UInt64]
}

struct Isolated {
    let value: [String]?
    let preview: UInt64?
    let plainText: Bool
    let openingValue: [String]?
}

func measure<T>(_ body: () throws -> T) rethrows -> (UInt64, T) {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try body()
    return (DispatchTime.now().uptimeNanoseconds - start, result)
}

struct Report: Encodable {
    let baseline_revision = "8c4109ea0"
    let displayed_budget_version = 1
    let displayed_sandbox_verified: Bool
    let sandbox_verified: Bool
    let recovery_verified: Bool
    let parser_crash_verified: Bool
    let fallback_verified: Bool
    let same_payload_rejected: Bool
    let unrelated_recovery_verified: Bool
    let contact_independent_of_recognition: Bool
    let contact_independent_of_pdf: Bool
    let contention_errors: [String]
    let native_only: Bool
    let opening_only: Bool
    let cold_launch_reaction_ns: UInt64
    let cold_launch_ns: [UInt64]
    let cold_launch_baseline_ns: [UInt64]
    let cold_launch_helper_ready_ns: [UInt64]
    let cold_launch_parity: Bool
    let cases: [Case]
}

func run() throws {
    guard CommandLine.arguments.count >= 2 else { throw LabFailure(message: "Expected output directory") }
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    let nativeOnly = CommandLine.arguments.contains("--native-only")
    let openingOnly = CommandLine.arguments.contains("--opening-only")
    guard !nativeOnly || !openingOnly else { throw LabFailure(message: "Choose one diagnostic mode") }
    let crash = CrashControl()
    let client = DocumentClient(trace: { stage, _ in
        crash.record(stage)
    }) {
        if openingOnly { return nil }
        let connection = NSXPCConnection(serviceName: "org.telegram.vcard-lab.DocumentFastService")
        return connection
    }
    let coldOnly = CommandLine.arguments.contains("--cold-only")
    let coldLaunchReaction: UInt64 = 150_000_000
    func coldLaunch(_ data: Data, helper: Int, reaction: UInt64) throws -> ColdLaunchSample {
        let control = CrashControl()
        let fresh = DocumentClient(trace: { stage, _ in control.record(stage) }) { NSXPCConnection(serviceName: coldLaunchServiceName(helper)) }
        let chatWarmth = fresh.keepWarm(prewarm: false)
        defer { chatWarmth.cancel() }
        var row: Row? = Row(client: fresh)
        let window = row!.context.window
        row!.contact.vCardData = String(decoding: data, as: UTF8.self)
        let phone = row!.contact.phoneNumber
        var opening: UInt64?
        var plainText = false
        let loaded = DispatchTime.now().uptimeNanoseconds
        row!.prepareContactPreview()
        while DispatchTime.now().uptimeNanoseconds - loaded < reaction { CFRunLoopRunInMode(.defaultMode, 0.001, false) }
        let start = DispatchTime.now().uptimeNanoseconds
        window.onPresent = { modal in
            opening = DispatchTime.now().uptimeNanoseconds - start
            plainText = modal.value.isValid && modal.value.fields.count == 1 && modal.value.fields.first?.value == phone
            modal.didUpdate = { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        row!.tryPreview()
        row = nil
        guard let modal = window.modal else { throw LabFailure(message: "No cold preview") }
        let deadline = Date(timeIntervalSinceNow: 10)
        while plainText && modal.updateCount < 2 && Date() < deadline { CFRunLoopRunInMode(.defaultMode, 10, true) }
        let total = DispatchTime.now().uptimeNanoseconds - start
        guard !plainText || modal.updateCount >= 2 else { throw LabFailure(message: "Cold validated preview timed out") }
        let value = displayed(modal.value)
        modal.close()
        window.onPresent = nil
        let stages = control.stages(since: loaded)
        let handshake = stages["sandboxConfirmed"]
        return ColdLaunchSample(total: total, opening: opening, handshake: handshake, value: value, helperStarted: stages["connectionStarted"] != nil && stages["sandboxConfirmed"] != nil)
    }
    let preparedSandbox = CrashControl()
    let preparedClient = DocumentClient(trace: { stage, _ in preparedSandbox.record(stage) }) {
        NSXPCConnection(serviceName: "org.telegram.vcard-lab.DocumentFastService")
    }
    func prepared(_ data: Data) throws -> (cost: UInt64, dwell: UInt64, ready: UInt64?, value: [String]?) {
        var row: Row? = Row(client: preparedClient)
        let window = row!.context.window
        row!.contact.vCardData = String(decoding: data, as: UTF8.self)
        let shown = DispatchTime.now().uptimeNanoseconds
        row!.prepareContactPreview()
        var ready: UInt64?
        while DispatchTime.now().uptimeNanoseconds - shown < 300_000_000 {
            CFRunLoopRunInMode(.defaultMode, 0.001, false)
            if ready == nil, row!.prefetchedValue != nil { ready = DispatchTime.now().uptimeNanoseconds - shown }
        }
        let dwell = DispatchTime.now().uptimeNanoseconds - shown
        let start = DispatchTime.now().uptimeNanoseconds
        row!.tryPreview()
        row = nil
        guard let modal = window.modal else { throw LabFailure(message: "No displayed contact preview") }
        let value = displayed(modal.value)
        let cost = DispatchTime.now().uptimeNanoseconds - start
        modal.close()
        return (cost, dwell, ready, value)
    }
    func isolated(_ data: Data, unavailable: Bool = false) throws -> Isolated {
        if nativeOnly {
            return Isolated(value: displayed(DocumentWire.decode(DocumentContact.self, data: DocumentNativeParser.parse(data: data, kind: DocumentNativeKind.contact.rawValue, surface: nil))), preview: nil, plainText: false, openingValue: nil)
        }
        var row: Row? = Row(client: client)
        let window = row!.context.window
        row!.contact.vCardData = String(decoding: data, as: UTF8.self)
        let phone = row!.contact.phoneNumber
        var opening: UInt64?
        var plainText = false
        var openingValue: [String]?
        let start = DispatchTime.now().uptimeNanoseconds
        window.onPresent = { modal in
            opening = DispatchTime.now().uptimeNanoseconds - start
            openingValue = displayed(modal.value)
            plainText = modal.value.isValid && modal.value.fields.count == 1 && modal.value.fields.first?.value == phone
            modal.didUpdate = { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        let completed = crash.snapshot.completed
        row!.tryPreview()
        row = nil
        guard let modal = window.modal else { throw LabFailure(message: "No immediate preview") }
        if unavailable {
            let deadline = Date(timeIntervalSinceNow: 10)
            while crash.snapshot.completed == completed && Date() < deadline {
                CFRunLoopRunInMode(.defaultMode, 0.01, false)
            }
            guard crash.snapshot.completed > completed else { throw LabFailure(message: "Unavailable contact callback timed out") }
            CFRunLoopRunInMode(.defaultMode, 0.01, false)
            guard modal.updateCount == 1 else { throw LabFailure(message: "Unavailable contact did not retain plain text") }
        } else if !openingOnly && plainText {
            if modal.updateCount < 2 { CFRunLoopRunInMode(.defaultMode, 10, false) }
            guard modal.updateCount >= 2 else { throw LabFailure(message: "Validated preview update timed out") }
        }
        let result = Isolated(value: displayed(modal.value), preview: opening, plainText: plainText, openingValue: openingValue)
        modal.close()
        window.onPresent = nil
        return result
    }
    let header = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;Jane;Dr.;Jr.\r\nFN:Dr. Alice Jane Example Jr.\r\nORG:Example\r\nTITLE:Engineer\r\nBDAY:1985-04-12\r\n"
    let small = Data((header + "TEL;TYPE=CELL:+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nEND:VCARD\r\n").utf8)
    let fields = (0..<10).map { "TEL;TYPE=CELL:+141555526\($0)\r\nEMAIL;TYPE=HOME:alice\($0)@example.org\r\nURL;TYPE=HOME:https://example.org/\($0)\r\nADR;TYPE=HOME:;;\($0) Main St;London;;SW1;UK\r\n" }.joined()
    let full = Data((header + fields + "END:VCARD\r\n").utf8)
    var coldLaunchTimes: [UInt64] = []
    var coldLaunchHandshakes: [UInt64] = []
    var coldLaunchBaseline: [UInt64] = []
    var coldLaunchParity = !nativeOnly && !openingOnly
    if !nativeOnly && !openingOnly {
        for index in 0..<coldLaunchHelpers {
            let fresh = Data(String(decoding: small, as: UTF8.self).replacingOccurrences(of: "END:VCARD", with: "X-TELEGRAM-VCARD-LAB-LAUNCH:\(index)\r\nEND:VCARD").utf8)
            let sample = try autoreleasepool { try coldLaunch(fresh, helper: index, reaction: coldLaunchReaction) }
            let original = autoreleasepool { measure { displayed(originalContact(fresh)) } }
            coldLaunchParity = coldLaunchParity && sample.helperStarted && sample.value != nil && sample.value == original.1
            coldLaunchTimes.append(sample.total)
            coldLaunchHandshakes.append(sample.handshake ?? 0)
            coldLaunchBaseline.append(original.0)
            print("Cold launch \(index): reaction_ns=\(coldLaunchReaction) total_ns=\(sample.total) opening_ns=\(sample.opening ?? 0) helper_ready_ns=\(sample.handshake ?? 0) baseline_ns=\(original.0)")
        }
        print("Cold launch after reaction: p95_ns=\(percentile95(coldLaunchTimes)) median_ns=\(coldLaunchTimes.sorted()[coldLaunchTimes.count / 2]) parity=\(coldLaunchParity)")
        if coldOnly { return }
    }
    var cases: [Case] = []
    var busyOperation: BusyDocumentOperation?
    var contentionErrors: [String] = []
    for (name, data) in [("small", small), ("full", full)] {
        let baseline = autoreleasepool { measure { displayed(originalContact(data)) } }
        let coldStart = DispatchTime.now().uptimeNanoseconds
        let isolatedCold = try autoreleasepool { try measure { try isolated(data) } }
        print("Cold stages \(name): \(crash.stages(since: coldStart).sorted { $0.value < $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")) total=\(isolatedCold.0)")
        var parity = baseline.1 != nil && baseline.1 == isolatedCold.1.value
        var previewParity = isolatedCold.1.plainText || isolatedCold.1.openingValue == baseline.1
        var baselineTimes: [UInt64] = []
        var isolatedTimes: [UInt64] = []
        var previewTimes: [UInt64] = []
        for index in 0..<50 {
            let pair = try autoreleasepool { () throws -> ((UInt64, [String]?), (UInt64, Isolated)) in
                if index % 2 == 0 {
                    let original = measure { displayed(originalContact(data)) }
                    return (original, try measure { try isolated(data) })
                } else {
                    let current = try measure { try isolated(data) }
                    return (measure { displayed(originalContact(data)) }, current)
                }
            }
            parity = parity && pair.0.1 != nil && pair.0.1 == pair.1.1.value
            previewParity = previewParity && (pair.1.1.plainText || pair.1.1.openingValue == pair.0.1)
            baselineTimes.append(pair.0.0)
            isolatedTimes.append(pair.1.0)
            if let preview = pair.1.1.preview { previewTimes.append(preview) }
        }
        var freshBaselineTimes: [UInt64] = []
        var freshIsolatedTimes: [UInt64] = []
        for index in 0..<50 {
            let fresh = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "END:VCARD", with: "X-TELEGRAM-VCARD-LAB-SAMPLE:\(name)-\(index)\r\nEND:VCARD").utf8)
            let pair = try autoreleasepool { () throws -> ((UInt64, [String]?), (UInt64, Isolated)) in
                if index % 2 == 0 {
                    let original = measure { displayed(originalContact(fresh)) }
                    return (original, try measure { try isolated(fresh) })
                } else {
                    let current = try measure { try isolated(fresh) }
                    return (measure { displayed(originalContact(fresh)) }, current)
                }
            }
            parity = parity && pair.0.1 != nil && pair.0.1 == pair.1.1.value
            freshBaselineTimes.append(pair.0.0)
            freshIsolatedTimes.append(pair.1.0)
        }
        var displayedComplete = true
        var displayedBaseline: [UInt64] = []
        var displayedIsolated: [UInt64] = []
        var displayedDwell: [UInt64] = []
        var prefetchReady: [UInt64?] = []
        if !nativeOnly && !openingOnly {
            for index in 0..<51 {
                let fresh = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "END:VCARD", with: "X-TELEGRAM-VCARD-LAB-DISPLAYED:\(name)-\(index)\r\nEND:VCARD").utf8)
                let pair = try autoreleasepool { () throws -> ((UInt64, [String]?), (cost: UInt64, dwell: UInt64, ready: UInt64?, value: [String]?)) in
                    if index % 2 == 0 {
                        let original = measure { displayed(originalContact(fresh)) }
                        return (original, try prepared(fresh))
                    } else {
                        let current = try prepared(fresh)
                        return (measure { displayed(originalContact(fresh)) }, current)
                    }
                }
                displayedComplete = displayedComplete && pair.0.1 != nil && pair.0.1 == pair.1.value && pair.1.ready != nil
                displayedBaseline.append(pair.0.0)
                displayedIsolated.append(pair.1.cost)
                displayedDwell.append(pair.1.dwell)
                prefetchReady.append(pair.1.ready)
            }
        }
        var recognitionComplete = true
        var recognitionBaseline: [UInt64] = []
        var recognitionIsolated: [UInt64] = []
        var recognitionDwell: [UInt64] = []
        if !nativeOnly && !openingOnly && contentionErrors.isEmpty {
            do {
                if busyOperation == nil { busyOperation = try BusyDocumentOperation(kind: .recognition, diagnosticDirectory: output) }
                for index in 0..<51 {
                    let fresh = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "END:VCARD", with: "X-TELEGRAM-VCARD-LAB-RECOGNITION:\(name)-\(index)\r\nEND:VCARD").utf8)
                    let pair = try busyOperation!.whileBusy(.recognition) {
                        try autoreleasepool { () throws -> ((UInt64, [String]?), (cost: UInt64, dwell: UInt64, ready: UInt64?, value: [String]?)) in
                            if index % 2 == 0 {
                                let original = measure { displayed(originalContact(fresh)) }
                                return (original, try prepared(fresh))
                            } else {
                                let current = try prepared(fresh)
                                return (measure { displayed(originalContact(fresh)) }, current)
                            }
                        }
                    }
                    recognitionComplete = recognitionComplete && pair.0.1 != nil && pair.0.1 == pair.1.value && pair.1.ready != nil
                    recognitionBaseline.append(pair.0.0)
                    recognitionIsolated.append(pair.1.cost)
                    recognitionDwell.append(pair.1.dwell)
                }
            } catch {
                recognitionComplete = false
                contentionErrors.append(String(describing: error))
                fputs("\(error)\n", stderr)
                busyOperation = nil
            }
        }
        cases.append(Case(name: name, parity: parity, preview_parity: previewParity, cold_baseline_ns: baseline.0, cold_isolated_ns: isolatedCold.0, cold_preview_ns: isolatedCold.1.preview, baseline_ns: baselineTimes, isolated_ns: isolatedTimes, preview_ns: previewTimes, fresh_baseline_ns: freshBaselineTimes, fresh_isolated_ns: freshIsolatedTimes, displayed_complete: displayedComplete, displayed_baseline_ns: displayedBaseline, displayed_isolated_ns: displayedIsolated, displayed_dwell_ns: displayedDwell, prefetch_ready_ns: prefetchReady, recognition_complete: recognitionComplete, recognition_busy: recognitionIsolated.count == 51, recognition_baseline_ns: recognitionBaseline, recognition_isolated_ns: recognitionIsolated, recognition_dwell_ns: recognitionDwell))
    }
    var sandboxVerified = false
    var parserCrashVerified = false
    var fallbackVerified = false
    var samePayloadRejected = false
    var unrelatedRecoveryVerified = false
    if !nativeOnly && !openingOnly {
        sandboxVerified = crash.snapshot.sandbox
        let tooLarge: DocumentContact? = try receive { client.parseContact(data: Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1), completion: $0) }
        guard tooLarge == nil else { throw LabFailure(message: "Oversized contact accepted") }
        let crashCard = Data((header + "X-TELEGRAM-VCARD-LAB-CRASH:1\r\nTEL;TYPE=CELL:+14155552671\r\nEND:VCARD\r\n").utf8)
        let before = crash.snapshot
        let failed = try isolated(crashCard, unavailable: true)
        let afterCrash = crash.snapshot
        fallbackVerified = failed.plainText
        let rejected: DocumentContact? = try receive { client.parseContact(data: crashCard, completion: $0) }
        let afterRejection = crash.snapshot
        samePayloadRejected = rejected == nil && afterRejection.sent == afterCrash.sent
        let recoveryCard = Data((header + "EMAIL;TYPE=HOME:recovery@example.org\r\nEND:VCARD\r\n").utf8)
        let recovered: DocumentContact? = try receive { client.parseContact(data: recoveryCard, completion: $0) }
        let afterRecovery = crash.snapshot
        unrelatedRecoveryVerified = displayed(recovered) == displayed(originalContact(recoveryCard)) && recovered != nil && afterRecovery.sent == afterRejection.sent + 1
        parserCrashVerified = afterCrash.sent == before.sent + 1 && afterRecovery.connections > before.connections && samePayloadRejected
        print("Recovery: parser_crash=\(parserCrashVerified) fallback=\(fallbackVerified) same_payload_rejected=\(samePayloadRejected) unrelated_recovery=\(unrelatedRecoveryVerified)")
    }
    let recoveryVerified = parserCrashVerified && fallbackVerified && samePayloadRejected && unrelatedRecoveryVerified
    var contention = ContentionResults()
    if !nativeOnly && !openingOnly {
        let contact = {
            let fresh = Data((header + "EMAIL:contention-\(UUID().uuidString)@example.org\r\nEND:VCARD\r\n").utf8)
            let value: DocumentContact? = try receive { client.parseContact(data: fresh, completion: $0) }
            guard displayed(value) == displayed(originalContact(fresh)), value != nil else { throw LabFailure(message: "Uncached contact did not complete during native work") }
        }
        contention = verifyContention(recognition: {
            guard let busyOperation else { throw LabFailure(message: "Recognition did not complete its displayed-row check") }
            try busyOperation.whileBusy(.recognition, contact)
        }, pdf: {
            let pdf = try BusyDocumentOperation(kind: .pdf, diagnosticDirectory: output)
            try pdf.whileBusy(.pdf, contact)
        })
        contentionErrors += contention.errors
        for error in contention.errors { fputs("\(error)\n", stderr) }
    }
    let report = Report(displayed_sandbox_verified: preparedSandbox.snapshot.sandbox, sandbox_verified: sandboxVerified, recovery_verified: recoveryVerified, parser_crash_verified: parserCrashVerified, fallback_verified: fallbackVerified, same_payload_rejected: samePayloadRejected, unrelated_recovery_verified: unrelatedRecoveryVerified, contact_independent_of_recognition: contention.recognition, contact_independent_of_pdf: contention.pdf, contention_errors: contentionErrors, native_only: nativeOnly, opening_only: openingOnly, cold_launch_reaction_ns: coldLaunchReaction, cold_launch_ns: coldLaunchTimes, cold_launch_baseline_ns: coldLaunchBaseline, cold_launch_helper_ready_ns: coldLaunchHandshakes, cold_launch_parity: coldLaunchParity, cases: cases)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(report).write(to: output.appendingPathComponent(nativeOnly ? "native-metrics.json" : openingOnly ? "opening-metrics.json" : "metrics.json"))
    print("Measured \(cases.count) cases, 50 repeated and 50 fresh pairs, 51 displayed and 51 recognition-contention pairs each; nativeOnly=\(nativeOnly), openingOnly=\(openingOnly)")
}

do {
    try run()
} catch {
    fputs("VCardLab: \(error)\n", stderr)
    exit(1)
}
