use loom_mini_app_rules::json::{self, Json};
use telegram_developer_protocol::answer;

fn counted(operation: u8, words: &[&str]) -> Vec<u8> {
    let mut message = vec![operation];
    for word in words {
        message.extend((word.len() as u32).to_le_bytes());
        message.extend(word.as_bytes());
    }
    message
}

fn validates(method: &str, params: &[(&str, &str)]) -> bool {
    let words: Vec<&str> = [method].into_iter().chain(params.iter().flat_map(|(key, value)| [*key, *value])).collect();
    answer(&counted(1, &words)).is_some()
}

fn respond(request: &str, initialized: bool) -> Option<Json> {
    let mut message = vec![4, u8::from(initialized)];
    message.extend(request.as_bytes());
    answer(&message).map(|reply| json::parse(&reply).unwrap())
}

fn code(request: &str, initialized: bool) -> Option<String> {
    respond(request, initialized)?.get("error").map(|error| error.get("code").unwrap().written())
}

fn call(name: &str, arguments: &str) -> Json {
    let request = format!(r#"{{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{{"name":"{name}","arguments":{arguments}}}}}"#);
    respond(&request, true).unwrap()
}

fn command(words: &str) -> Option<String> {
    let words: Vec<&str> = words.split(' ').collect();
    answer(&counted(2, &words)).map(|reply| String::from_utf8(reply).unwrap())
}

#[test]
fn malformed_requests_do_not_reach_tools() {
    assert_eq!(code("{", false).as_deref(), Some("-32700"));
    assert_eq!(code("[]", false).as_deref(), Some("-32600"));
    for id in ["null", "false", "{}"] {
        assert_eq!(code(&format!(r#"{{"jsonrpc":"2.0","id":{id},"method":"ping"}}"#), false).as_deref(), Some("-32600"));
    }
    assert_eq!(code(r#"{"jsonrpc":"2.0","id":0,"method":"tools/list"}"#, false).as_deref(), Some("-32601"));
    let initialize = r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}"#;
    assert_eq!(code(initialize, false), None);
    assert_eq!(code(initialize, true).as_deref(), Some("-32602"));
    for (name, arguments) in [("loom_pair", "{}"), ("loom_logs", "[]"), ("loom_read_file", "null")] {
        assert_eq!(call(name, arguments).get("error").and_then(|error| error.get("code")).map(Json::written).as_deref(), Some("-32602"));
    }
}

#[test]
fn a_known_tool_is_named() {
    let reply = call("loom_logs", "{}");
    assert_eq!(reply.get("tool").and_then(Json::string), Some("logs"));
    assert!(reply.get("error").is_none());
}

#[test]
fn deep_values_do_not_hide_the_request() {
    let deep = format!("{}\"]}}\\\"\"{}", "[".repeat(600), "]".repeat(600));
    let reply = call("loom_logs", &format!(r#"{{"project":{deep}}}"#));
    assert_eq!(reply.get("tool").and_then(Json::string), Some("logs"));
    assert_eq!(code(&format!(r#"{{"jsonrpc":"2.0","id":{deep},"method":"ping"}}"#), true).as_deref(), Some("-32600"));
}

#[test]
fn a_leading_mark_stays_in_the_client_name() {
    let initialize = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-11-25\",\"clientInfo\":{\"name\":\"\u{feff}a\"}}}";
    let reply = respond(initialize, false).unwrap();
    assert_eq!(reply.get("client").and_then(Json::string), Some("\u{feff}a"));
}

#[test]
fn lookup_tools_are_described() {
    let list = respond(r#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#, true).unwrap();
    let Some(Json::Array(tools)) = list.get("result").and_then(|result| result.get("tools")) else { panic!() };
    let tool = |name: &str| tools.iter().find(|tool| tool.get("name").and_then(Json::string) == Some(name)).unwrap();
    let schema = |name: &str| tool(name).get("inputSchema").unwrap();
    let property = |name: &str, key: &str| schema(name).get("properties").unwrap().get(key).unwrap();
    let description = |name: &str| tool(name).get("description").and_then(Json::string).unwrap();
    assert_eq!(property("loom_edit_screen", "edits").get("type").and_then(Json::string), Some("array"));
    assert_eq!(property("loom_edit_screen", "dry_run").get("type").and_then(Json::string), Some("boolean"));
    assert!(description("loom_docs").contains("pageInset"));
    for (name, required) in [("loom_examples", "query"), ("loom_api", "query"), ("loom_component", "name"), ("loom_design_review", "id")] {
        assert_eq!(schema(name).get("required").unwrap().written(), format!(r#"["{required}"]"#), "{name}");
        assert!(description(name).len() > 80, "{name}");
    }
    assert_eq!(property("loom_examples", "limit").get("type").and_then(Json::string), Some("integer"));
    assert_eq!(property("loom_examples", "limit").get("maximum").unwrap().written(), "40");
}

#[test]
fn wire_parameter_validation() {
    let long = "a".repeat(300_000);
    let icon = "A".repeat((256 << 10) / 3 * 4 + 4);
    let valid: &[(&str, &[(&str, &str)])] = &[
        ("edit_screen", &[("id", "main.tabbar"), ("edits", "[]"), ("request", "r"), ("dry_run", "true")]),
        ("history", &[("id", "components")]),
        ("list_screens", &[]),
        ("write_screen", &[("id", "settings.main"), ("source", &long)]),
        ("component", &[("name", ".Card()")]),
        ("examples", &[("query", "transition(\"softGrow"), ("limit", "40")]),
        ("list_apps", &[]),
        ("create_app", &[("app", "chats-glance"), ("title", "Chats Glance"), ("permissions", "chats.read")]),
        ("write_app", &[("app", "my.app2"), ("source", "Text(\"Hi\")")]),
        ("create_app", &[("app", "abc"), ("title", "A"), ("icon", &icon)]),
        ("skin_create", &[("brief", "airy mint")]),
        ("skin_create", &[("skin", "violet"), ("template", "desktop-base")]),
        ("skin_create", &[("template", "empty"), ("brief", "violet")]),
        ("skin_screenshot", &[("skin", "desk"), ("screens", "settings.root,drawer")]),
        ("skin_override", &[("skin", "desk"), ("component", "Row"), ("source", "")]),
        ("skin_set_tokens", &[("skin", "desk"), ("theme", r#"{"icons":{}}"#)]),
        ("skin_contracts", &[]),
        ("skin_contracts", &[("query", "bubble"), ("skin", "desk")]),
        ("skin_delete", &[("skin", "desk")]),
        ("check", &[("project", "/p"), ("fix", "true"), ("dry_run", "true")]),
        ("check", &[("screen", "main.tabbar")]),
        ("skin_import", &[("files", "{\"manifest.json\":\"{}\"}")]),
        ("skin_import", &[("source", "{}")]),
    ];
    for (method, params) in valid {
        assert!(validates(method, params), "{method}");
    }
    let screen = "a".repeat((1 << 20) + 1);
    let component = "a".repeat(97);
    let icon = "A".repeat((256 << 10) / 3 * 4 + 5);
    let override_source = "a".repeat((128 << 10) + 1);
    let invalid: &[(&str, &[(&str, &str)])] = &[
        ("task", &[("goal", "fix spacing"), ("screen", "s"), ("budget", "13")]),
        ("tree", &[("project", "x"), ("screen", "s")]),
        ("why", &[("screen", "s"), ("element", "title"), ("question", "why"), ("tokens", "0")]),
        ("edit_screen", &[("id", "main.tabbar")]),
        ("read_screen", &[("id", "a/b")]),
        ("read_screen", &[("id", ".hidden")]),
        ("goto", &[("id", "a"), ("version", "-1")]),
        ("undo", &[("id", "a"), ("steps", "+1")]),
        ("write_screen", &[("id", "a"), ("source", &screen)]),
        ("edit_screen", &[("id", "a"), ("edits", "[]"), ("dry_run", "1")]),
        ("list_screens", &[("project", "p")]),
        ("current_screen", &[("id", "a")]),
        ("examples", &[("query", "x"), ("limit", "0")]),
        ("api", &[("query", "")]),
        ("component", &[("name", "a\u{1}")]),
        ("component", &[("name", &component)]),
        ("design_review", &[("id", "a/b")]),
        ("design_review", &[("id", "a"), ("project", "p")]),
        ("run_app", &[]),
        ("run_app", &[("app", "Chats")]),
        ("run_app", &[("app", "ab")]),
        ("run_app", &[("app", "../x")]),
        ("run_app", &[("app", "a--b")]),
        ("run_app", &[("app", "app-")]),
        ("run_app", &[("app", "1app")]),
        ("create_app", &[("app", "abc")]),
        ("create_app", &[("app", "abc"), ("title", "A"), ("icon", &icon)]),
        ("write_app", &[("app", "abc"), ("source", "")]),
        ("stop_app", &[("app", "abc"), ("project", "p")]),
        ("skin_read", &[("skin", "../file")]),
        ("skin_add_screen", &[("skin", "desk"), ("screen", "drawer"), ("source", "Text(1)"), ("slot", "passcode")]),
        ("skin_screenshot", &[("skin", "desk"), ("screens", "a,b,c,d,e")]),
        ("skin_override", &[("skin", "desk"), ("component", "Row"), ("source", &override_source)]),
        ("skin_export", &[("skin", "desk"), ("path", "/tmp/example")]),
        ("skin_create", &[]),
        ("skin_create", &[("template", "Desktop-Base")]),
        ("skin_create", &[("template", "builtin")]),
        ("skin_set_tokens", &[("skin", "desk")]),
        ("skin_contracts", &[("skin", "../desk")]),
        ("check", &[]),
        ("check", &[("project", "/p"), ("screen", "s")]),
        ("check", &[("app", "abc"), ("fix", "yes")]),
        ("skin_delete", &[]),
        ("skin_delete", &[("skin", "builtin")]),
        ("skin_import", &[]),
        ("skin_import", &[("files", "{}"), ("source", "{}")]),
    ];
    for (method, params) in invalid {
        assert!(!validates(method, params), "{method}");
    }
}

#[test]
fn commands_are_read() {
    assert_eq!(command("screen undo s 2").unwrap(), r#"{"fields":[["id","s"],["steps","2"]],"method":"undo"}"#);
    for (words, target) in [("check p", "project"), ("check screen s", "screen"), ("check app a", "app"), ("check skin d", "skin")] {
        assert!(command(words).unwrap().contains(&format!(r#"["{target}","{}"]"#, words.rsplit(' ').next().unwrap())), "{words}");
    }
    assert_eq!(command("screen undo"), None);
    assert_eq!(command("screen review s dir extra"), None);
}
