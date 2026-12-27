use telegram_export_text::JsonText;
use telegram_export_text::Node::{self, *};

fn section(value: &[Node]) -> String {
    let mut json = JsonText::new("");
    json.clear();
    json.section("s", value);
    let text = String::from_utf8(json.bytes().into()).unwrap();
    text.strip_prefix(",\n\"s\": ").unwrap().into()
}

#[test]
fn a_whole_file_is_written_in_order() {
    let mut json = JsonText::new("Чаты \"/\"");
    json.section("empty", &[Object(0)]);
    json.section("list", &[List(0)]);
    json.begin_chats("");
    json.begin_chat("A\n", "personal_chat", 0);
    json.message(&[Object(2), Text("text"), Text(""), Text("id"), Integer(1)]);
    json.message(&[Object(2), Text("id"), Integer(-2), Text("list"), List(2), Bool(true), Null]);
    json.end_chat();
    json.begin_chat("", "private_group", i64::MIN);
    json.end_chat();
    json.finish();
    let expected = r#"{
"about": "Чаты \"\/\"",
"empty": {

},
"list": [

],
"chats": {
"about": "",
"list": [
{
"name": "A\n",
"type": "personal_chat",
"id": 0,
"messages": [
{
  "id" : 1,
  "text" : ""
},
{
  "id" : -2,
  "list" : [
    true,
    null
  ]
}]
},
{
"name": "",
"type": "private_group",
"id": -9223372036854775808,
"messages": []
}
]
}
}
"#;
    assert_eq!(std::str::from_utf8(json.bytes()), Ok(expected));
}

#[test]
fn large_texts_keep_every_byte() {
    let text = "Ж字🌍é".repeat(200_000);
    let mut json = JsonText::new(&text);
    json.finish();
    assert!(json.bytes() == format!("{{\n\"about\": \"{text}\"\n}}\n").as_bytes());
}

#[test]
fn every_control_character_is_escaped() {
    let text: String = ('\0'..'\u{21}').chain(['\u{7F}', '\u{2028}']).collect();
    let escaped = "\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f\
                   \\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\
                   \\u001e\\u001f \u{7F}\u{2028}";
    assert_eq!(section(&[List(1), Text(&text)]), format!("[\n  \"{escaped}\"\n]"));
}

#[test]
fn numbers_have_seventeen_digits() {
    for (number, text) in [
        (0.0, "0"),
        (-0.0, "-0"),
        (1.0, "1"),
        (-1234.5, "-1234.5"),
        (0.1, "0.10000000000000001"),
        (41.311081, "41.311081000000001"),
        (0.0001, "0.0001"),
        (1e-7, "9.9999999999999995e-08"),
        (1e16, "10000000000000000"),
        (1e17, "1e+17"),
        (5e-324, "4.9406564584124654e-324"),
        (f64::MIN, "-1.7976931348623157e+308"),
    ] {
        assert_eq!(section(&[List(1), Number(number)]), format!("[\n  {text}\n]"));
        assert_eq!(text.parse(), Ok(number));
    }
}

#[test]
fn a_value_that_json_cannot_hold_is_left_empty() {
    let numbers = [f64::NAN, f64::INFINITY, f64::NEG_INFINITY];
    for number in numbers {
        assert_eq!(section(&[List(1), Number(number)]), "[]");
        assert_eq!(section(&[Object(1), Text("a"), Number(number)]), "{}");
    }
    let damaged: [&[Node]; 10] = [
        &[],
        &[Text("a")],
        &[Object(1)],
        &[Object(1), Text("a")],
        &[Object(1), Integer(1), Integer(2)],
        &[Object(usize::MAX), Text("a"), Null],
        &[Object(0), Null],
        &[Object(1), Text("a"), Object(1), Text("b")],
        &[Object(1), List(0), Null],
        &[Object(2), Text("a"), Null, Text("b")],
    ];
    for nodes in damaged {
        assert_eq!(section(nodes), "{}", "{nodes:?}");
    }
    for nodes in [&[List(1)][..], &[List(usize::MAX), Null], &[List(0), List(0)], &[List(1), Object(1), Null, Null]] {
        assert_eq!(section(nodes), "[]", "{nodes:?}");
    }
}

#[test]
fn depth_is_limited() {
    let deep = |depth: usize| {
        let mut nodes = vec![List(1); depth - 1];
        nodes.push(List(0));
        section(&nodes)
    };
    assert_eq!(deep(512).matches('[').count(), 512);
    assert_eq!(deep(513), "[]");
    assert_eq!(deep(1_000_000), "[]");
    let objects: Vec<_> = (0..600).flat_map(|_| [Object(1), Text("a")]).chain([Null]).collect();
    assert_eq!(section(&objects), "{}");
}

#[test]
fn a_failed_value_leaves_no_trace_in_the_next() {
    let mut json = JsonText::new("");
    let mut deep = vec![List(1); 600];
    deep.splice(0..0, [Object(2), Text("b"), Null, Text("a")]);
    deep.push(Null);
    json.section("deep", &deep);
    json.clear();
    json.section("next", &[Object(2), Text("b"), Integer(2), Text("a"), Integer(1)]);
    assert_eq!(json.bytes(), b",\n\"next\": {\n  \"a\" : 1,\n  \"b\" : 2\n}");
}
