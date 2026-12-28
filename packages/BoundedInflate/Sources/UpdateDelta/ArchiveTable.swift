import TelegramRust

struct ArchiveTable {
    struct Malformed: Error {}

    init(_ bytes: [UInt8]) throws {
        guard let out = telegram_update_delta_check_table(0, bytes, bytes.count).bytes, out.first == 1 else {
            throw Malformed()
        }
    }
}
