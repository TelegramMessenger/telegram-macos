# Tests (tests/<document>.test.loom, optional tests/<document>.mock.json)

```loom
test "shows mentions from work chats" {
    expect(element("title").text == "Mentions")
    expectCall("telegram.messages.search", args: [nil, "@you", 20])
    tap("refresh")
    expect(state("count") == 2)
}
```
Commands: tap("id"), type("id", "text"), set(slot: value), handle("name", args: [...]), scroll(dy, id: "list"), advance(ms), expect(condition), expectCall("library.fn", args: [...], count: n), expectEvent("name"). element("id") has exists, visible, disabled, text, frame. state("slot") reads a state slot.

The mock file scripts library results; telegram reads and confirmed writes have no live account in tests:
```json
{"state": {"context": {"point": "floatingPanel", "peerId": "peer:2:42"}},
 "libraries": {"telegram.messages.search": {"value": [{"id": "message:2:42:0:5", "peerId": "peer:2:42", "text": "@you review?", "timestamp": 1795212000, "isIncoming": true}]}},
 "scenarios": {"empty": {"libraries": {"telegram.messages.search": {"value": []}}}}}
```
A test can start with scenario("empty"). context is filled in for you when the mock file doesn't set it. addon_test also opens every entry point once with a built-in sample account (chats Design Team and Backend in a Work folder, Anna, Mom, Rust News; messages with @you mentions) and reports budget or latency failures.