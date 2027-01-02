use super::*;
use loom_compiler::Trust as Access;

#[test]
fn rejects_six_deeply_nested_forms() {
    let depth = 100_000;
    let libraries = loom_compiler::libraries::Libraries::standard();
    let options = loom_compiler::Options { trust: Access::Untrusted, ..language::options(&libraries) };
    for source in [
        format!("state x = {}1{}\nText(\"\")", "(".repeat(depth), ")".repeat(depth)),
        format!("state x = {}{}\nText(\"\")", "[".repeat(depth), "]".repeat(depth)),
        format!("{}{}", "VStack { ".repeat(depth), "}".repeat(depth)),
        format!("state x = 1\nButton(\"a\") {{ {}{} }}", "if true { ".repeat(depth), "}".repeat(depth)),
        format!("state x = {}1\nText(\"\")", "-".repeat(depth)),
        format!("state x = {}true\nText(\"\")", "!".repeat(depth)),
    ] {
        assert!(loom_compiler::compile(&source, &options).is_err());
    }
}

fn check_syntax(mut seed: u64, prefix: &str, pieces: &[&str], valid: &str, invalid: &str) {
    let libraries = loom_compiler::libraries::Libraries::standard();
    let options = loom_compiler::Options { trust: Access::Untrusted, ..language::options(&libraries) };
    let mut below = |n: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % n as u64) as usize
    };
    for _ in 0..2000 {
        let mut source = prefix.to_owned();
        for _ in 0..1 + below(10) {
            source.push_str(pieces[below(pieces.len())]);
        }
        let _ = loom_compiler::compile(&source, &options);
    }
    loom_compiler::compile(valid, &options).unwrap();
    assert!(loom_compiler::compile(invalid, &options).is_err());
}

#[test]
fn search_field_syntax() {
    check_syntax(
        0x5EA2_C4F1_E1D0_0050,
        "state q = \"\"\n",
        &[
            "SearchField",
            "(",
            ")",
            "\"Find\"",
            "text:",
            "$q",
            "q",
            ",",
            "1",
            "nil",
            ".id(\"s\")",
            ".onChange { q = newValue }",
            "{",
            "}",
            ".frame(height: 30)",
            "placeholder:",
            "[]",
        ],
        "state q = \"\"\nSearchField(\"Find\", text: $q).id(\"s\").onChange { q = newValue }",
        "state q = \"\"\nSearchField(\"Find\", text: $q, wings: 2)",
    );
}

#[test]
fn fire_timer_syntax() {
    check_syntax(
        0xF1E7_1AE7_0053_0053,
        "state d = 0\n",
        &[
            "FireTimer",
            "(",
            ")",
            "deadline:",
            "timeout:",
            "colors:",
            "disc:",
            "lineWidth:",
            "d",
            "600",
            "-1",
            "1e308",
            ",",
            "[\"red.darker\", \"accent.lighter\"]",
            "[]",
            "nil",
            "\"x\"",
            ".id(\"t\")",
            ".frame(width: 50, height: 50)",
            "{",
            "}",
        ],
        "state d = 0\nFireTimer(deadline: d, timeout: 600, colors: [\"green.darker\", \"red\"], disc: 36).lineWidth(2)",
        "FireTimer(5)",
    );
}

#[test]
fn time_picker_syntax() {
    check_syntax(
        0x7130_D1CC_E036_0036,
        "state t = nil\n",
        &[
            "TimePicker",
            "(",
            ")",
            "time:",
            "t",
            "[\"hours\": 25, \"minutes\": -1, \"seconds\": nil]",
            "[:]",
            "[]",
            "nil",
            "\"x\"",
            "1e308",
            ",",
            ".id(\"t\")",
            ".glass(radius: 16)",
            ".frame(width: 120, height: 30)",
            ".onChange { t = newValue }",
            "{",
            "}",
        ],
        "state t = [\"hours\": 9, \"minutes\": 5, \"seconds\": nil]\nTimePicker(time: t).frame(width: 120, height: 30).glass(radius: 16).onChange { t = newValue }",
        "TimePicker(5)",
    );
}
