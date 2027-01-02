use telegram_chart_columns::read_as;

const COLUMNS: &str = r#""columns":[["x",0,23],["a",10,20]]"#;
const TYPES: &str = r#""types":{"x":"x","a":"line"}"#;
const NAMES: &str = r#""names":{"a":"Views"}"#;
const COLORS: &str = r##""colors":{"a":"#112233"}"##;

fn graph(fields: &[&str]) -> String {
    format!("{{{}}}", fields.join(","))
}

fn assert_invalid(input: &str) {
    for apple in [false, true] {
        assert!(read_as(input, apple).is_none(), "{input}; apple={apple}");
    }
}

#[test]
fn fractional_values_are_preserved() {
    let input = graph(&[r#""columns":[["x",0,23],["a",0.1,1234567.89]]"#, TYPES, NAMES, COLORS]);
    for apple in [false, true] {
        let chart = read_as(&input, apple).unwrap();
        assert_eq!(chart.series.len(), 1);
        assert_eq!(chart.series[0].name.as_ref(), "Views");
        assert_eq!(chart.series[0].color.as_ref(), "#112233");
        assert_eq!(chart.series[0].values, [0.1, 1234567.89]);
    }
}

#[test]
fn hourly_axis_ends_at_23_and_step_uses_milliseconds_after_that() {
    let input =
        graph(&[r#""columns":[["x",0,23,24,1000],["a",1,2,3,4]]"#, r#""types":{"x":"x","a":"step"}"#, NAMES, COLORS]);
    for apple in [false, true] {
        let chart = read_as(&input, apple).unwrap();
        assert_eq!(chart.x, [0.0, 23.0, 0.024000048637390137, 1.0]);
    }
}

#[test]
fn named_colors_take_priority_over_fallbacks_and_hex_drops_alpha() {
    let cases = [
        ("red", "#FF3B30"),
        ("green", "#34C759"),
        ("blue", "#007AFF"),
        ("golden", "#FFCC00"),
        ("yellow", "#FFCC00"),
        ("lightgreen", "#7ED321"),
        ("lightblue", "#5AC8FA"),
        ("seablue", "#35AFDC"),
        ("orange", "#FF9500"),
        ("violet", "#AF52DE"),
        ("emerald", "#50E3C2"),
        ("pink", "#FF2D55"),
        ("indigo", "#5E5CE6"),
        ("Red#abcdef", "#FF3B30"),
        ("unknown#abcDEF", "#ABCDEF"),
        ("abcdef00", "#ABCDEF"),
        ("#000001", "#000001"),
    ];
    for (literal, expected) in cases {
        let colors = format!(r#""colors":{{"a":"{literal}"}}"#);
        let input = graph(&[COLUMNS, TYPES, NAMES, &colors]);
        for apple in [false, true] {
            let chart = read_as(&input, apple).unwrap();
            assert_eq!(chart.series[0].color.as_ref(), expected, "{literal}; apple={apple}");
        }
    }
}

#[test]
fn incomplete_series_and_invalid_values_fail_as_a_unit() {
    let fields = [COLUMNS, TYPES, NAMES, COLORS];
    for omitted in 0..fields.len() {
        let fields: Vec<_> =
            fields.iter().enumerate().filter_map(|(index, field)| (index != omitted).then_some(*field)).collect();
        assert_invalid(&graph(&fields));
    }
    let invalid_columns = [
        "[]",
        r#"[["x",1]]"#,
        r#"[["a",2]]"#,
        r#"[["x"],["a"]]"#,
        r#"[["x",1,2],["a",3]]"#,
        r#"[["x",1],["z",3]]"#,
        r#"[["x",1],["a",null]]"#,
        r#"[["x","NaN"],["a",1]]"#,
    ];
    for columns in invalid_columns {
        let columns = format!(r#""columns":{columns}"#);
        assert_invalid(&graph(&[&columns, TYPES, NAMES, COLORS]));
    }
    for literal in ["", "#123", "#nothex", "unknown", "#00ABCCDD00"] {
        let colors = format!(r#""colors":{{"a":"{literal}"}}"#);
        assert_invalid(&graph(&[COLUMNS, TYPES, NAMES, &colors]));
    }
}
