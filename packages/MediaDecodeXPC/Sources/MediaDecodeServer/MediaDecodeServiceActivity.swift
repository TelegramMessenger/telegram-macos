import XPC

final class MediaDecodeServiceActivity {
    init() { xpc_transaction_begin() }
    deinit { xpc_transaction_end() }
}
