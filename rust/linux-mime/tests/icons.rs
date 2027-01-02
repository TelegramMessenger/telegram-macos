#![forbid(unsafe_code)]

use telegram_linux_mime::{Database, Directory};

fn icon(database: &Database, mime: Option<&str>) -> String {
    mime.map_or_else(|| "unknown".to_owned(), |mime| database.icon_names(mime)[0].clone())
}

#[test]
fn mime_queries_use_shared_globs() {
    let home = Directory {
        globs: b"50:application/pdf:*.pdf
50:application/xml:*.xml
50:audio/mpeg:*.mp3
50:audio/mpeg:*.mpga
60:application/x-compressed-tar:*.tar.gz
50:application/gzip:*.gz
50:text/cs:*.C:cs
50:text/plain:*.txt
50:text/plain:*.asc
50:text/first:*.shared
50:application/second:*.shared
50:text/home:*.priority
50:text/blocked:__NOGLOBS__",
        aliases: b"application/x-pdf application/pdf\ntext/xml application/xml\n",
        ..Directory::default()
    };
    let fallback =
        Directory { globs: b"50:text/fallback:*.priority\n50:text/blocked:*.blocked\n", ..Directory::default() };
    let database = Database::load(&[home, fallback]).unwrap();
    for (extension, mime) in [
        ("tar.gz", Some("application/x-compressed-tar")),
        (".C", Some("text/cs")),
        ("shared", None),
        ("priority", Some("text/home")),
        ("blocked", None),
        ("", None),
        ("a/b", None),
    ] {
        assert_eq!(database.mime_type_for_extension(extension), mime, "{extension}");
    }
    for (mime, extension) in [
        ("audio/mpeg", Some("mp3")),
        ("application/x-pdf", Some("pdf")),
        ("text/xml", Some("xml")),
        ("text/plain", Some("txt")),
        ("text/cs", Some("C")),
        ("image/png; charset=binary", None),
        ("application/unknown", None),
    ] {
        assert_eq!(database.filename_extension(mime), extension, "{mime}");
    }
}

#[test]
fn missing_theme_type_uses_shared_mime_names_and_extensions() {
    let own = Directory {
        globs: b"0:text/old:__NOGLOBS__\n50:text/old:*.new\n50:text/own:*.abc",
        icons: b"application/x-compressed-tar:archive\n",
        ..Directory::default()
    };
    let system = Directory {
        globs: b"50:text/old:*.old
50:text/other:*.abc
50:application/gzip:*.gz
50:application/x-compressed-tar:*.tar.gz
60:application/custom:*.pkg.gz
30:text/build:Makefile.gz
50:text/lower:*.c
50:text/upper:*.C:cs,future:extra
50:text/one:*.shared
50:text/two:*.shared
50:text/example:file.xyz
50:text/bad:*.x?z
50:application/x-trash:*~
50:application/x-trash:*%
50:text/plain:*,v
50:text/saved:*.save~
30:text/literal:Makefile~
40:text/weak:*.log~
60:text/strong:*draft~",
        ..Directory::default()
    };
    let database = Database::load(&[own, system]).unwrap();
    let theme = Some("image/png");
    assert_eq!(icon(&database, theme.or(database.mime_type_for_extension("tar.gz"))), "image-png");
    for (extension, expected) in [
        (".tar.gz", "archive"),
        ("pkg.gz", "application-custom"),
        ("C", "text-upper"),
        ("c", "text-lower"),
        ("abc", "text-own"),
        ("old", "unknown"),
        ("new", "text-old"),
        ("shared", "unknown"),
        ("xyz", "unknown"),
        ("txt~", "unknown"),
    ] {
        assert_eq!(icon(&database, database.mime_type_for_extension(extension)), expected, "{extension}");
    }
    for (path, expected) in [
        ("/missing/a.TAR.GZ", "archive"),
        ("/missing/Makefile.gz", "text-build"),
        ("/missing/file.xyz", "text-example"),
        ("/missing/notes.txt~", "application-x-trash"),
        ("/missing/draft%", "application-x-trash"),
        ("/missing/document,v", "text-plain"),
        ("/missing/document,V", "text-plain"),
        ("/missing/notes.save~", "text-saved"),
        ("/missing/Makefile~", "text-literal"),
        ("/missing/debug.log~", "application-x-trash"),
        ("/missing/a.draft~", "text-strong"),
    ] {
        let name = path.rsplit('/').next().unwrap();
        assert_eq!(icon(&database, database.mime_type(name)), expected, "{path}");
    }
    assert_eq!(database.filename_extension("application/x-trash"), None);
}

#[test]
fn canonical_icon_order_across_data_directories() {
    let own = Directory {
        aliases: b"# aliases\r\nimage/old text/middle\r\ntext/middle text/new # chain\r\ntext/a text/b\ntext/b text/a",
        icons: b"text/new:custom\r\ntext/plain:..\r\ntext/a:../bad",
        subclasses: b"text/new text/base\r\ntext/plain application/root\napplication/root image/old",
        generic_icons: b"text/new:generic # first\r\ntext/plain:generic\ntext/a:bad/path",
        ..Directory::default()
    };
    let system = Directory {
        aliases: b"image/old image/wrong\ntext/base text/plain",
        icons: b"text/new:wrong\ntext/plain:document\napplication/root:base",
        subclasses: b"text/new text/plain\ntext/new application/other\ntext/new ../bad",
        generic_icons: b"text/new:wrong\napplication/root:root-generic",
        ..Directory::default()
    };
    let database = Database::load(&[own, system]).unwrap();
    let expected = [
        "custom",
        "text-new",
        "generic",
        "document",
        "text-plain",
        "application-other",
        "base",
        "application-root",
        "root-generic",
        "text-x-generic",
        "unknown",
    ];
    assert_eq!(database.icon_names(&"Image/Old".to_lowercase()), expected);
    assert_eq!(database.icon_names("text/a"), ["text-a", "text-x-generic", "unknown"]);
}

#[test]
fn media_keeps_its_own_generic_icon_ahead_of_its_parent_types() {
    let database = Database::load(&[Directory {
        subclasses: b"audio/ogg application/ogg\nimage/svg+xml application/xml\n\
application/vnd.android.package-archive application/java-archive\n",
        generic_icons: b"application/ogg:video-x-generic\napplication/xml:text-html\n\
application/java-archive:package-x-generic\n",
        ..Directory::default()
    }])
    .unwrap();
    let theme = [
        "audio-x-generic",
        "image-x-generic",
        "video-x-generic",
        "text-html",
        "package-x-generic",
        "application-x-generic",
    ];
    for (mime, expected) in [
        ("audio/ogg", "audio-x-generic"),
        ("image/svg+xml", "image-x-generic"),
        ("application/vnd.android.package-archive", "package-x-generic"),
    ] {
        let names = database.icon_names(mime);
        let found = names.iter().find(|name| theme.contains(&name.as_str()));
        assert_eq!(found.map(AsRef::as_ref), Some(expected), "{mime}");
    }
}
