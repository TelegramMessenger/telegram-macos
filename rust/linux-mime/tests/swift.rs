#![forbid(unsafe_code)]

use telegram_linux_mime::{Database, Directory};

#[test]
fn linux_file_icons_database_and_globs() {
    compare(include_str!("swift.txt"));
}

fn compare(cases: &str) {
    for case in cases.trim_end().split("\n\n") {
        let mut files: [[Vec<u8>; 5]; 2] = Default::default();
        let mut lines = case.lines().peekable();
        while let Some(line) = lines.next_if(|line| line.starts_with("A ") || line.starts_with("B ")) {
            let (path, body) = line[2..].split_once(' ').unwrap();
            let index = ["aliases", "icons", "subclasses", "generic-icons", "globs2"]
                .iter()
                .position(|key| *key == path)
                .unwrap();
            let file = &mut files[usize::from(line.starts_with('B'))][index];
            file.extend_from_slice(body.as_bytes());
            file.push(b'\n');
        }
        let dirs = files.each_ref().map(|[aliases, icons, subclasses, generic_icons, globs]| Directory {
            aliases,
            icons,
            subclasses,
            generic_icons,
            globs,
        });
        let db = Database::load(&dirs).unwrap();
        for line in lines {
            let (query, expected) = line.rsplit_once('\t').unwrap();
            let (op, value) = query.split_once(' ').unwrap();
            let result = match op {
                "name" => db.mime_type(value),
                "ext" => db.mime_type_for_extension(value),
                "type" => db.filename_extension(value),
                "icons" => {
                    assert_eq!(db.icon_names(value).join(","), expected, "{query}");
                    continue;
                }
                _ => panic!("{op}"),
            };
            assert_eq!(result.unwrap_or("-"), expected, "{query}");
        }
    }
}

#[test]
fn bounds_and_damaged_rules() {
    let parents: String = (0..130).map(|i| format!("test/{i} test/{}\n", i + 1)).collect();
    let db = Database::load(&[Directory {
        globs: b"bad\n50:text/a:*.a\r\n40:text/b:*.\xff\n",
        subclasses: parents.as_bytes(),
        ..Directory::default()
    }])
    .unwrap();
    assert_eq!(db.mime_type("file.\u{fffd}"), Some("text/b"));
    assert_eq!(db.mime_type(&format!("{}.a", "x".repeat(258))), Some("text/a"));
    assert_eq!(db.mime_type(&format!("{}.a", "x".repeat(259))), None);
    let icons = db.icon_names("test/0");
    assert!(icons.iter().any(|name| name == "test-127"));
    assert!(!icons.iter().any(|name| name == "test-128"));
    assert!(Database::load(&[Directory { globs: &vec![0; (16 << 20) + 1], ..Directory::default() }]).is_none());
}

#[test]
fn final_sigma_lowercases_per_scalar() {
    let db = Database::load(&[Directory {
        globs: "50:text/demo:*.ΟΣ\n60:text/exact:*.ΟΣ:cs\n".as_bytes(),
        ..Directory::default()
    }])
    .unwrap();
    assert_eq!(db.mime_type("a.οσ"), Some("text/demo"));
    assert_eq!(db.mime_type("a.ΟΣ"), Some("text/exact"));
    assert_eq!(db.filename_extension("text/demo"), Some("οσ"));
    assert_eq!(db.filename_extension("text/exact"), Some("ΟΣ"));
}

#[test]
fn names_in_capitals_are_found_in_ascii_and_beyond() {
    let globs = "50:text/x-readme:readme\n50:application/x-compressed-tar:*.TAR.GZ\n50:image/png:*.пнг\n";
    let database = Database::load(&[Directory { globs: globs.as_bytes(), ..Default::default() }]).unwrap();
    assert_eq!(database.mime_type("README"), Some("text/x-readme"));
    assert_eq!(database.mime_type("Backup 2026.Tar.Gz"), Some("application/x-compressed-tar"));
    assert_eq!(database.mime_type("Отпуск.ПНГ"), Some("image/png"));
    assert_eq!(database.mime_type("Отпуск.tar.gz"), Some("application/x-compressed-tar"));
}

#[test]
fn the_extension_named_like_the_type_goes_before_its_neighbours_of_equal_weight() {
    let globs = b"60:video/mp4:*.f4v\n50:video/mp4:*.lrv\n50:video/mp4:*.mp4\n50:image/jpeg:*.jfif\n\
50:image/jpeg:*.jpeg\n50:image/jpeg:*.jpg\n50:video/quicktime:*.mov\n50:video/quicktime:*.qt\n\
50:audio/ogg:*.opus\n50:audio/ogg:*.OGG\n50:text/markdown:*.md\n50:text/markdown:*.markdown\n";
    let db = Database::load(&[Directory { globs, ..Directory::default() }]).unwrap();
    for (mime, extension) in [
        ("video/mp4", "f4v"),
        ("image/jpeg", "jpeg"),
        ("video/quicktime", "mov"),
        ("audio/ogg", "ogg"),
        ("text/markdown", "md"),
    ] {
        assert_eq!(db.filename_extension(mime), Some(extension), "{mime}");
    }
    let equal = b"50:video/mp4:*.lrv\n50:video/mp4:*.mp4\n";
    let db = Database::load(&[Directory { globs: equal, ..Directory::default() }]).unwrap();
    assert_eq!(db.filename_extension("video/mp4"), Some("mp4"));
}

#[test]
fn unicode_crlf_alias_cycles_and_long_suffixes() {
    let long_suffix = format!("50:text/long:*{}\n", "a".repeat(261));
    let mut globs = "50:text/kelvin:*.K:cs\n50:text/kelvin-ci:*.\u{212a}\n".to_owned();
    globs.push_str("50:text/comb:*\u{0301}x\n");
    globs.push_str("50:text/crlf:*a\r\nb\n");
    globs.push_str("50:text/dot:*.txt\n");
    globs.push_str("50:text/nondot:*~\n");
    globs.push_str("50:text/dup:*.dup\n50:text/dup:*.dup\n");
    globs.push_str("50:text/tie:*.tie\n50:text/tie2:*.tie\n");
    globs.push_str(&long_suffix);
    let aliases = b"text/self text/self\n\
text/c1 text/c2\ntext/c2 text/c1\n\
text/d1 text/d2\ntext/d2 text/d3\ntext/d3 text/d2\n\
text/chain1 text/chain2\ntext/chain2 text/dot\n";
    let db = Database::load(&[Directory { globs: globs.as_bytes(), aliases, ..Directory::default() }]).unwrap();
    assert_eq!(db.mime_type("file.K"), Some("text/kelvin"));
    assert_eq!(db.mime_type("file.k"), Some("text/kelvin-ci"));
    assert_eq!(db.mime_type("file.\u{212a}"), Some("text/kelvin"));
    assert_eq!(db.mime_type_for_extension("K"), Some("text/kelvin"));
    assert_eq!(db.mime_type_for_extension("k"), Some("text/kelvin-ci"));
    assert_eq!(db.mime_type("a\u{0301}x"), None);
    assert_eq!(db.mime_type("notes.txt~"), Some("text/nondot"));
    assert_eq!(db.mime_type("a.dup"), Some("text/dup"));
    assert_eq!(db.mime_type("a.tie"), None);
    assert_eq!(db.mime_type("xa"), Some("text/crlf"));
    assert_eq!(db.mime_type(&"z".repeat(260)), None);
    assert_eq!(db.mime_type_for_extension("\u{0301}"), None);
    assert_eq!(db.mime_type_for_extension("a\r\n.txt"), Some("text/dot"));
    assert_eq!(db.filename_extension("text/self"), None);
    assert_eq!(db.filename_extension("text/c1"), None);
    assert_eq!(db.filename_extension("text/d1"), None);
    assert_eq!(db.filename_extension("text/chain1"), Some("txt"));
    assert_eq!(db.filename_extension("TEXT/CHAIN1"), Some("txt"));
    assert_eq!(db.icon_names("text/d1")[0], "text-d1");
}
