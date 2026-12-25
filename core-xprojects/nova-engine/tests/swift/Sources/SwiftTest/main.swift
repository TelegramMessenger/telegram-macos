import NovaEngineFFI

let source = Array("[1, 2, 3].map(x => x * 2).join('-')".utf8)
var result = nova_result()
guard let engine = nova_engine_new(32 << 20, 0, { _, _, _, _, _ in }, nil, nil, &result) else { fatalError("no engine") }
nova_result_free(&result)
precondition(nova_engine_eval(engine, source, source.count, false, &result) == Int32(NOVA_OK))
precondition(String(decoding: UnsafeBufferPointer(start: result.bytes, count: result.len), as: UTF8.self) == "2-4-6")
nova_result_free(&result)
nova_engine_free(engine)
print("swift ok")
