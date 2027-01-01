#![forbid(unsafe_code)]

use telegram_skin_folder::{Files, Versions, pack, split};

fn field(text: &str) -> String {
    let mut result = String::new();
    let mut chars = text.chars();
    while let Some(c) = chars.next() {
        result.push(if c == '\\' {
            match chars.next().unwrap() {
                'n' => '\n',
                't' => '\t',
                'r' => '\r',
                '\\' => '\\',
                other => panic!("unknown escape {other}"),
            }
        } else {
            c
        });
    }
    result
}

#[test]
fn swift() {
    let versions = Versions::from([("Row".into(), 2), ("Box".into(), 1)]);
    for case in include_str!("swift.txt").trim_end_matches('\n').split("\n\n") {
        let mut files = Files::new();
        let mut output = Files::new();
        let mut packed = None;
        let mut skin = None;
        let mut error = None;
        for line in case.lines() {
            let mut fields = line.split('\t');
            let tag = fields.next().unwrap();
            let text = field(fields.next().unwrap_or_default());
            match tag {
                "in" => {
                    files.insert(text, field(fields.next().unwrap()));
                }
                "packed" => packed = Some(text),
                "skin" => skin = Some(text),
                "out" => {
                    output.insert(text, field(fields.next().unwrap()));
                }
                "error" => error = Some(text),
                _ => panic!("{tag}"),
            }
        }
        let text = if let Some(text) = skin {
            text
        } else {
            let result = pack(&files, &versions);
            if let Some(text) = packed {
                assert_eq!(result, Ok(text.clone()), "{case}");
                text
            } else {
                assert_eq!(result, Err(error.unwrap()), "{case}");
                continue;
            }
        };
        assert_eq!(split(&text, &versions), error.map_or(Ok(output), Err), "{case}");
    }
}

#[test]
fn depth() {
    let nested = |n| format!(r#"{{"x":{}0{}}}"#, "[".repeat(n), "]".repeat(n));
    let versions = Versions::new();
    let files = |n| Files::from([("skin.json".into(), nested(n))]);
    assert!(pack(&files(511), &versions).is_ok());
    assert!(split(&nested(511), &versions).is_ok());
    assert!(pack(&files(512), &versions).is_err());
    assert!(split(&nested(512), &versions).is_err());
}

#[test]
fn nested_manifest() {
    let text = format!("{}0{}", "{\"manifest\":".repeat(512), "}".repeat(512));
    let versions = Versions::new();
    let files = split(&text, &versions).unwrap();
    assert_eq!(pack(&files, &versions), Ok(text));
}

#[test]
fn an_empty_utf16_theme_packs_like_an_empty_utf8_theme() {
    let versions = Versions::new();
    let pack_theme = |theme: &str| {
        let files = Files::from([
            ("manifest.json".into(), r#"{"id":"plain"}"#.into()),
            ("theme.json".into(), theme.into()),
        ]);
        pack(&files, &versions)
    };
    let expected = pack_theme("{}").unwrap();
    for theme in ["{\0}\0", "\0{\0}"] {
        assert_eq!(pack_theme(theme).unwrap(), expected);
        assert!(pack_theme(&theme[..3]).is_err());
    }
}

#[test]
fn json_encodings() {
    let versions = Versions::new();
    let text = r#"{"x":1}"#;
    let expected = split(text, &versions);
    for width in [2, 4] {
        let zeros = "\0".repeat(width - 1);
        for little in [true, false] {
            let encoded: String =
                text.chars().map(|c| if little { format!("{c}{zeros}") } else { format!("{zeros}{c}") }).collect();
            assert_eq!(split(&encoded, &versions), expected);
            assert!(split(&encoded[..encoded.len() - 1], &versions).is_err());
        }
    }
}
