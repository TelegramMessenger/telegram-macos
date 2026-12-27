mod common;

#[test]
fn recorded_answers() {
    for line in include_str!("swift.txt").lines() {
        assert!(common::agrees(line), "{line}");
    }
}

use common::{document, request};
use loom_compiler::{
    Action, ActionOp, Expr, Instr, Node, NodeKind, Overlap, Prop, PropKey, PropValue, StateSlot, Value,
};
use telegram_compile_messages::*;

#[test]
fn lengths_and_trust() {
    let mut r = request(b"Text(1)");
    r.source_id = Some("main");
    r.modules =
        Some(vec![(Import { path: "file", importer: Some("main") }, Module::Source { id: "lib", text: "Text(2)" })]);
    let mut data = r.encode().unwrap();
    assert_eq!(Request::decode(&data), Ok(r));
    for n in 0..data.len() {
        assert!(Request::decode(&data[..n]).is_err());
    }
    data[1] = 1;
    assert_eq!(Request::decode(&data), Err(Refusal::Profile));
    data[1] = 0;
    data[4..8].fill(255);
    assert_eq!(Request::decode(&data), Err(Refusal::Malformed));
    let bytes = vec![0; widget::SOURCE + 1];
    let mut r = request(&bytes);
    r.profile = Profile::Screen;
    let mut payload = r.encode().unwrap();
    payload[0] = 3;
    assert_eq!(Request::decode(&payload), Err(Refusal::Malformed));
    r.prelude = Some(b"");
    payload = r.encode().unwrap();
    payload[0] = 2;
    assert_eq!(Request::decode(&payload), Err(Refusal::Profile));
    let mut data = request(b"").encode().unwrap();
    data[11..].copy_from_slice(&256_u32.to_be_bytes());
    assert_eq!(Request::decode(&data), Err(Refusal::Truncated));
    data[11..].fill(255);
    assert_eq!(Request::decode(&data), Err(Refusal::Limit));
}

#[test]
fn import_chain() {
    let mut req = request(b"");
    req.source_id = Some("main");
    req.modules = Some(vec![(Import { path: "file", importer: Some("main") }, Module::Source { id: "é", text: "" })]);
    let reply = Reply::Imports(vec![Import { path: "next", importer: Some("e\u{301}") }]);
    let data = reply.encode(&req).unwrap();
    assert_eq!(Reply::decode(&data, &req), Ok(reply));
    req.modules = Some(vec![]);
    assert_eq!(Reply::decode(&data, &req), Err(Refusal::Import));
    let keys = vec![("é", ""), ("e\u{301}", "")];
    let call = DeveloperCall { id: "1", method: "", token: None, params: keys };
    assert_eq!(call.encode(), Err(Refusal::Duplicate));
    let mut data = vec![3, 0, 0, 0, 2];
    data.extend_from_slice(b"\0\0\0\x02\xc3\xa9\0\0\0\0\x03e\xcc\x81\0");
    assert_eq!(Reply::decode(&data, &request(b"")), Err(Refusal::Import));
}

#[test]
fn diagnostic_boundaries() {
    let text = "a".repeat(511) + "👩‍💻";
    assert_eq!(bounded(&text).len(), 511);
    let row = |line, column| Diagnostic { is_error: true, file: "é", line, column, message: "", fix: None };
    let rows = [row(0, 0), row(1, 2), row(1, 3), row(2, 2), row(2, 3), row(3, 1), row(0, 1)];
    assert_eq!(located(&rows, "👩‍💻\r\ne\u{301}\n", "e\u{301}"), [0, 1, 3, 5]);
    let mut data = Reply::Failed(row(1, 1)).encode(&request(b"")).unwrap();
    data.pop();
    data.extend([1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 64, 0]);
    data.extend(std::iter::repeat_n(b'a', 16384));
    data.extend([0, 0, 0, 1, b'b']);
    assert_eq!(Reply::decode(&data, &request(b"")), Ok(Reply::Failed(row(1, 1))));
}

#[test]
fn widget_limits() {
    let mut doc = document(vec![Node::new(NodeKind::Text, vec![], vec![])]);
    doc.functions = vec!["format.bytes".into(), "time.sleep".into()];
    assert_eq!(widget::violation(&doc, widget::DOCUMENT), None);
    doc.functions.push("time.media".into());
    assert_eq!(widget::violation(&doc, 0).as_deref(), Some("unknown function time.media"));
    doc.functions.push("other".into());
    doc.exprs.push(Expr::new(vec![Instr::Host(3, 0)]));
    doc.actions.push(Action { ops: vec![], overlap: Overlap::Exclusive });
    assert_eq!(widget::violation(&doc, 0).as_deref(), Some("unknown function other"));
    doc.functions.clear();
    doc.state.push(StateSlot { name: "x".into(), initial: Value::String("x".repeat(widget::DOCUMENT - 32).into()) });
    assert_eq!(widget::violation(&doc, 0), None);
    doc.state.push(StateSlot { name: "y".into(), initial: Value::Null });
    assert!(widget::violation(&doc, 0).is_some());
    doc.state.clear();
    doc.actions[0].ops =
        vec![ActionOp::IfElse { cond: 0, then: vec![], otherwise: vec![ActionOp::Toggle { slot: 0 }; 129] }];
    assert_eq!(widget::violation(&doc, 0).as_deref(), Some("Widget action exceeds 128 operations"));
}

#[test]
fn procedural_art() {
    let mut doc = document(vec![
        Node::new(NodeKind::List, vec![], vec![]),
        Node::new(NodeKind::Rect, vec![Prop::new(PropKey::Game, PropValue::Expr(0))], vec![]),
    ]);
    doc.exprs.push(Expr::new(vec![
        Instr::Push(Value::string("tilemap")),
        Instr::Push(common::tilemap(4096)),
        Instr::MakeRecord(vec!["kind".into(), "map".into()].into()),
    ]));
    assert_eq!(widget::violation(&doc, 0), None);
    doc.nodes[0].children = vec![0, 1];
    assert!(widget::violation(&doc, 0).unwrap().contains("outside loops"));
    doc.nodes[0].kind = NodeKind::Hlist;
    assert_eq!(widget::violation(&doc, 0), None);
    doc.nodes[1].props[0].value = PropValue::Expr(-1);
    assert!(widget::violation(&doc, 0).unwrap().contains("unsupported view"));
}

#[test]
fn operation_limits() {
    let large = vec![0; SOURCE + 1];
    let input = EditRequest { source: &large, fields: b"" }.encode(SKIN).unwrap();
    assert_eq!(Operation::EditSource.validate_request(&input), Err(Refusal::Malformed));
    assert_eq!(Operation::EditSkin.validate_request(&input), Ok(()));
    let reply = EditReply::Success(&large).encode(SKIN).unwrap();
    assert_eq!(Operation::EditSource.validate_reply(&reply, b""), Ok(()));
    assert_eq!(Operation::DeveloperCall.validate_request(b""), Err(Refusal::Truncated));
    let json = br#"{"v":1,"id":"1","method":"m","params":{}}"#;
    assert_eq!(Operation::DeveloperCall.validate_request(json), Ok(()));
    assert!(Operation::DeveloperCall.validate_reply(json, b"").is_err());
    let reply = DeveloperCall { id: "1", method: "m", token: None, params: vec![] }.encode().unwrap();
    assert_eq!(Operation::DeveloperCall.validate_reply(&reply, json), Ok(()));
}
