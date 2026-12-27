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
