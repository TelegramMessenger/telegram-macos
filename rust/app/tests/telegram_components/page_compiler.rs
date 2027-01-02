use super::*;
use loom_compiler::Trust as Access;

#[test]
fn telegram_prelude_compiles_a_screen() {
    let source = r#"state on = false
Screen { SectionGap(); Header(text: "H"); Card { SwitchRow(title: "T", on: on, id: "a"); RowSeparator(); LinkRow(title: "L", id: "b", value: "v"); RowSeparator(); ActionRow(title: "A", id: "c") }; Footer(text: "F") }"#;
    let prelude = loom_compiler::Prelude::parse(&prelude()).unwrap();
    let libraries = loom_compiler::libraries::Libraries::standard();
    let options = loom_compiler::Options { trust: Access::Untrusted, prelude: Some(&prelude), ..language::options(&libraries) };
    assert!(loom_compiler::compile(source, &options).unwrap().document.nodes.len() > 10);
}

#[test]
fn imports_function_kind_arity_and_access() {
    let libraries = language::declared(&[
        r#"{"name":"account","summary":"Account.","functions":[{"name":"name","access":"user"},{"name":"logout","kind":"action","access":"app"},{"name":"ping","parameters":["n"],"kind":"action","access":"public"}]}"#,
    ]);
    let source = r#"import format
import account
state size = 1536
VStack {
    Text("\(account.name()) · \(format.bytes(size))")
    Button("Out") { account.ping(size); account.logout() }
}"#;
    let app = language::options(&libraries);
    loom_compiler::compile(source, &app).unwrap();
    let user = loom_compiler::Options { trust: Access::User, ..language::options(&libraries) };
    for (source, opts, expected) in [
        (source, &user, "account.logout needs app access"),
        ("Text(format.bytes(1))", &app, "add `import format`"),
        ("import format\nText(format.nope(1))", &app, "unknown function format.nope"),
        ("import nope\nText(nope.x())", &app, "unknown library nope"),
        ("import account\nText(\"\\(account.logout())\")", &app, "is an action"),
        ("import account\nButton(\"a\") { account.name() }", &app, "returns a value"),
        ("import format\nText(format.bytes())", &app, "takes 1 arguments"),
        ("import format\nText(format.percent(1, 2, 3))", &app, "takes 1…2 arguments"),
    ] {
        let error = loom_compiler::compile(source, opts).err().unwrap();
        assert!(error.message.contains(expected), "{error}");
    }
}
