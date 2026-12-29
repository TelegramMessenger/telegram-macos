#![forbid(unsafe_code)]

use telegram_compile_messages::catalog::parse;

const INPUT: &str = include_str!("catalog.json");
const INVALID: &str = "Expected a JSON array of library declarations";

#[test]
fn swift_library_and_function_records() {
    let libraries = parse(INPUT.as_bytes()).unwrap();
    let scopes: Vec<_> = libraries.iter().map(|l| (l.name.as_ref(), l.scope.as_deref())).collect();
    assert_eq!(scopes, [("test", None), ("internal", Some("host")), ("extra", Some("registry"))]);
    let library = &libraries[0];
    assert_eq!(library.binding.as_deref(), Some("Test"));
    assert_eq!(library.summary, "Shared");
    let [action, reply] = library.functions.as_slice() else { panic!() };
    assert_eq!(action.name, "test.go");
    assert_eq!(action.kind, "action");
    assert_eq!(action.access, "app");
    assert_eq!(action.summary, "Update");
    assert_eq!(action.parameters, ["x", "y"]);
    assert_eq!(action.parameter_types, ["int"]);
    assert_eq!(action.optional, 1);
    assert_eq!(action.example.as_deref(), Some("test.go(1)"));
    assert_eq!(action.permission.as_deref(), Some("write"));
    assert_eq!(action.sensitive.as_deref(), Some("money"));
    assert_eq!(reply.name, action.name);
    assert_eq!(reply.kind, "async");
    assert_eq!(reply.return_type.as_deref(), Some("bool"));
    assert_eq!(reply.sensitive.as_deref(), Some("sessions"));
    assert!(reply.parameters.is_empty());
    assert_eq!(reply.optional, 0);
}

#[test]
fn swift_refusals() {
    for (from, to, error) in [
        (r#""async""#, r#""source""#, "Duplicate function test.go"),
        (r#""host""#, r#""local""#, "Unknown scope local"),
        (r#""money""#, r#""other""#, "Unknown sensitivity other"),
        (r#""binding":"Test""#, r#""binding":false"#, "Expected a string for binding"),
        (r#""int""#, "null", "Expected strings in parameterTypes"),
        (r#""app""#, r#""local""#, "Invalid function declaration in test."),
        (r#""Shared""#, r#""Shared","unknown":{"x":1,"x":2}"#, INVALID),
        (r#""Shared""#, r#""Shared","extra":[1,]"#, INVALID),
    ] {
        assert_eq!(parse(INPUT.replace(from, to).as_bytes()).unwrap_err(), error);
    }
    for value in ["-1", "3", "true", "1.0", "1e0"] {
        let input = INPUT.replace(r#""optional":1"#, &format!(r#""optional":{value}"#));
        assert_eq!(parse(input.as_bytes()).unwrap_err(), "Invalid optional parameter count for test.go");
    }
}

#[test]
fn invalid_json_after_a_bad_declaration_takes_precedence() {
    assert_eq!(parse(br#"[{"name":false},{}]"#).unwrap_err(), "Expected a string for name");
    let input = r#"[{"name":false},{"extra":{"é":0,"e\u0301":1}}]"#;
    assert_eq!(parse(input.as_bytes()).unwrap_err(), INVALID);
}

#[test]
fn names_compare_as_swift_characters() {
    let input = r#"[{"name":"é","summary":"","functions":[]},{"name":"e\u0301","summary":"","functions":[]}]"#;
    assert_eq!(parse(input.as_bytes()).unwrap_err(), "Duplicate library e\u{301}");
    let unqualified = INPUT.replace(r#""name":"go""#, r#""name":"\u0301go""#);
    assert_eq!(parse(unqualified.as_bytes()).unwrap()[0].functions[0].name, "test.test.\u{301}go");
    let names = INPUT.replace("test.go\",", "test.\\u0301go\",");
    assert_eq!(parse(names.as_bytes()).unwrap()[0].functions[1].name, "test.test.\u{301}go");
}

#[test]
fn limits_include_ignored_values() {
    for (count, accepted) in [(500_000, true), (500_001, false)] {
        let items = "0,".repeat(count - 7);
        let data = format!(r#"[{{"name":"x","summary":"","functions":[],"extra":[{items}0]}}]"#);
        assert_eq!(parse(data.as_bytes()).is_ok(), accepted);
    }
    let mut bytes = b"[]".to_vec();
    bytes.resize(8 << 20, b' ');
    assert!(parse(&bytes).unwrap().is_empty());
    bytes.push(b' ');
    assert_eq!(parse(&bytes).unwrap_err(), INVALID);
    for (depth, accepted) in [(46, true), (47, false)] {
        let extra = format!("{}null{}", "[".repeat(depth), "]".repeat(depth));
        let data = format!(r#"[{{"name":"x","summary":"","functions":[],"extra":{extra}}}]"#);
        assert_eq!(parse(data.as_bytes()).is_ok(), accepted);
    }
}

#[test]
fn limits_the_total_size_of_added_prefixes() {
    let functions = (0..1024)
        .map(|i| format!(r#"{{"name":"f{i}","summary":"","kind":"pure","access":"app"}}"#))
        .collect::<Vec<_>>()
        .join(",");
    let catalog = |size| format!(r#"[{{"name":"{}","summary":"","functions":[{functions}]}}]"#, "x".repeat(size));
    assert_eq!(parse(catalog(8191).as_bytes()).unwrap()[0].functions.len(), 1024);
    assert_eq!(parse(catalog(8192).as_bytes()).unwrap_err(), "Library prefixes exceed 8 MiB");
}
