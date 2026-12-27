mod common;
use common::*;
use update_delta::{
    DeltaArchive, DeltaLimits, Encoding, Kind, Style, is_safe_name, output_within_limits,
};

fn message(xml: &str, limits: DeltaLimits) -> Option<String> {
    let fixture = Fixture::new(xml.as_bytes(), &[]);
    fixture
        .open(&fixture.archive, limits)
        .err()
        .map(|e| e.to_string())
}

fn error(files: &str) -> Option<String> {
    message(&table(files), Default::default())
}

#[test]
fn entries_keep_order_and_fields() {
    let files = format!(
        r#"<file id="1"><name>Contents</name><type>directory</type><mode>0755</mode>
          <file id="2"><type> file </type><extract>true</extract><mode>0644</mode><name enctype="base64">YSBi</name>
            <data><length>5</length><offset>2</offset><size>5</size><extracted-checksum style="sha256">{HASH}</extracted-checksum></data></file>
          <file id="3"><name>a&amp;&#x62;<![CDATA[<c>]]></name><type>symlink</type><extract/><link>../x</link></file>
          <file id="4"><name>gone</name><type>file</type><delete>true</delete></file>
          <file id="5"><name>tool</name><type>file</type><mod-permissions>493</mod-permissions></file></file>"#
    );
    let mut fixture = Fixture::new(table(&files).as_bytes(), b"\0\0plain");
    let archive = fixture.open(&fixture.archive, Default::default()).unwrap();
    assert_eq!(archive.before, [b'a'; 40]);
    assert_eq!(archive.after, [b'a'; 40]);
    let entries: Vec<_> = archive.entries().collect();
    assert_eq!(
        entries
            .iter()
            .map(|e| str::from_utf8(e.path()).unwrap())
            .collect::<Vec<_>>(),
        [
            "Contents",
            "Contents/a b",
            "Contents/a&b<c>",
            "Contents/gone",
            "Contents/tool"
        ]
    );
    assert_eq!(
        entries.iter().map(|e| e.kind).collect::<Vec<_>>(),
        [Kind::Folder, Kind::File, Kind::Link, Kind::File, Kind::File]
    );
    assert_eq!(
        entries.iter().map(|e| e.only_removes()).collect::<Vec<_>>(),
        [false, false, false, true, false]
    );
    assert_eq!(entries[2].target().unwrap(), b"../x");
    assert_eq!(entries[4].permissions(), Some(0o755));
    assert_eq!(entries[1].mode(), Some(0o644));
    assert_eq!(entries[1].encoding(), Some(Encoding::Stored));
    assert_eq!(entries[1].size(), Some(5));
    let mut scratch = Vec::new();
    let plain = entries[1]
        .contents(&mut scratch, no_inflate, digest)
        .unwrap();
    assert_eq!(plain, b"plain");
    assert_eq!(
        plain.as_ptr(),
        fixture.archive.last_chunk::<5>().unwrap().as_ptr()
    );
    *fixture.archive.last_mut().unwrap() = b'm';
    let changed = fixture.open(&fixture.archive, Default::default()).unwrap();
    let entry = changed.entries().nth(1).unwrap();
    assert_eq!(
        entry
            .contents(&mut scratch, no_inflate, digest)
            .unwrap_err()
            .to_string(),
        "Contents/a b doesn't match its checksum"
    );
}

#[test]
fn unsafe_entries() {
    for name in [
        "",
        ".",
        "..",
        "a/b",
        "/a",
        "a\nb",
        "&#x7f;",
        &"n".repeat(256),
    ] {
        assert_eq!(
            error(&file(name, "")).as_deref(),
            Some("the delta has an unsafe entry path"),
            "{name}"
        );
    }
    assert_eq!(error(&file("a", "")), None);
    assert_eq!(
        error(&file("a", "").repeat(2)).as_deref(),
        Some("the delta lists a twice")
    );
    let link = |extra| {
        format!(
            "<file><name>l</name><type>symlink</type>{}</file>",
            file("a", extra)
        )
    };
    assert_eq!(
        error(&link("<extract/>")).as_deref(),
        Some("the delta has an entry under a link")
    );
    assert_eq!(error(&link("<delete/>")), None);
    assert_eq!(
        error("<file><name>a</name><type>hardlink</type></file>").as_deref(),
        Some("the delta has an unsupported entry")
    );
    for (extra, reason) in [
        ("<ea/>", "an unsupported entry"),
        ("<acl/>", "an unsupported entry"),
        ("<flags/>", "an unsupported entry"),
        ("<ext2/>", "an unsupported entry"),
        ("<FinderInfo/>", "an unsupported entry"),
        ("<name>b</name>", "an unsupported entry name"),
        ("<mode>4755</mode><extract/>", "an unsupported mode"),
        ("<mode>0888</mode>", "an unsupported mode"),
        ("<mode>10000</mode>", "an unsupported mode"),
        (
            "<mod-permissions>511</mod-permissions>",
            "unsupported permissions",
        ),
        ("<binary-delta/>", "a patch without data"),
        ("<data><length>1</length></data>", "incomplete data"),
        (
            "<data><encoding style='lzma'/></data>",
            "an unsupported encoding",
        ),
        (
            "<data><extracted-checksum style='md5'/></data>",
            "an unsupported checksum",
        ),
        (
            "<data><extracted-checksum style='sha1'>xz</extracted-checksum></data>",
            "an unsupported checksum",
        ),
    ] {
        assert_eq!(
            error(&file("a", extra)),
            Some(format!("the delta has {reason}")),
            "{extra}"
        );
    }
    let data = format!(
        "<data><length>1</length><offset>18446744073709551615</offset><size>1</size><extracted-checksum style='sha1'>{}</extracted-checksum></data>",
        "0".repeat(40)
    );
    assert_eq!(
        error(&file("a", &data)).as_deref(),
        Some("the delta's data is out of bounds")
    );
    let limits = DeltaLimits {
        entries: 1,
        ..Default::default()
    };
    assert_eq!(
        message(&table(&(file("a", "") + &file("b", ""))), limits).as_deref(),
        Some("the delta has too many entries")
    );
    assert_eq!(
        message(
            &table(&file("a", "")).replace(">2<", ">3<"),
            Default::default()
        )
        .as_deref(),
        Some("unsupported delta version")
    );
}

#[test]
fn cut_archive_and_header() {
    let xml = table(&file("a", ""));
    let f = Fixture::new(xml.as_bytes(), &[]);
    assert!(f.open(&f.archive, Default::default()).is_ok());
    for count in 0..f.archive.len() {
        assert!(f.open(&f.archive[..count], Default::default()).is_err())
    }
    for (offset, n) in [(8, u64::MAX), (16, 0), (16, (64 << 20) + 1), (16, u64::MAX)] {
        let mut bytes = f.archive.clone();
        bytes[offset..offset + 8].copy_from_slice(&n.to_be_bytes());
        assert!(DeltaArchive::open(&bytes, Default::default(), |_, _, _| panic!()).is_err());
    }
    let mut bytes = f.archive.clone();
    bytes[16..24].copy_from_slice(&(64u64 << 20).to_be_bytes());
    let mut called = false;
    assert!(
        DeltaArchive::open(&bytes, Default::default(), |_, size, _| {
            called = true;
            assert_eq!(size, 64 << 20);
            false
        })
        .is_err()
    );
    assert!(called);
    for delta in [0, 1] {
        let limits = DeltaLimits {
            table_bytes: xml.len() - delta,
            ..Default::default()
        };
        assert_eq!(f.open(&f.archive, limits).is_ok(), delta == 0);
    }
    assert!(
        DeltaArchive::open(&f.archive, Default::default(), |_, _, out| {
            out.write_all(&f.xml).unwrap();
            assert!(out.write_all(&[0]).is_err());
            true
        })
        .is_err()
    );
}

#[test]
fn paths_and_targets() {
    let limits = DeltaLimits::default();
    assert_eq!(
        (
            limits.entries,
            limits.table_bytes,
            limits.file_bytes,
            limits.path_bytes,
            limits.name_bytes
        ),
        (100000, 64 << 20, 1 << 30, 1024, 255)
    );
    for unsafe_path in [
        "../escape.txt",
        "Contents/../../escape.txt",
        "../../escape.txt",
        "/tmp/escape.txt",
        "Contents//Info.plist",
        "Contents/./Info.plist",
        ".",
        "..",
        "",
        "Contents/",
        "Contents/a\nb",
        &"x".repeat(300),
    ] {
        assert!(!limits.is_safe_entry_path(unsafe_path.as_bytes()));
    }
    for safe in [
        "Contents",
        "Contents/Info.plist",
        "Contents/Frameworks/Lab.framework/Versions/A/Lab",
        "Contents/..hidden",
        "Contents/a b",
    ] {
        assert!(limits.is_safe_entry_path(safe.as_bytes()));
    }
    assert!(is_safe_name(b"app"));
    assert!(!is_safe_name(b"a\\b"));
    assert!(!is_safe_name(b"a\"b"));
    assert!(limits.is_safe_component(&[b'a'; 255]));
    assert!(!limits.is_safe_component(&[b'a'; 256]));
    for n in [511, 512] {
        let path = format!("{}/{}/a", "a".repeat(255), "b".repeat(n - 258));
        assert_eq!(path.len(), n);
        assert_eq!(limits.is_safe_entry_path(path.as_bytes()), n == 511);
        assert_eq!(
            error(&file(
                &"a".repeat(255),
                &file(&"b".repeat(n - 258), &file("a", ""))
            ))
            .is_none(),
            n == 511
        );
    }
    for n in [0, 1023, 1024] {
        let link = format!(
            "<file><name>l</name><type>symlink</type><link>{}</link><extract/></file>",
            "a".repeat(n)
        );
        assert_eq!(error(&link).is_none(), n == 1023);
    }
    for name in ["AA==", "YS=Q=", "@@@"] {
        assert_eq!(
            error(&format!(
                "<file><name enctype='base64'>{name}</name><type>file</type></file>"
            ))
            .as_deref(),
            Some("the delta has an unsupported entry name")
        );
    }
}

#[test]
fn file_and_output_limits() {
    let data = |size| {
        format!(
            "<data><length>0</length><offset>0</offset><size>{size}</size><encoding style='application/x-bzip2'/><extracted-checksum style='sha256'>{HASH}</extracted-checksum></data>"
        )
    };
    let xml = table(&file("a", &data(1 << 30)));
    let f = Fixture::new(xml.as_bytes(), &[]);
    let archive = f.open(&f.archive, Default::default()).unwrap();
    let mut scratch = Vec::new();
    assert!(
        archive
            .entries()
            .next()
            .unwrap()
            .contents(&mut scratch, no_inflate, digest)
            .is_err()
    );
    assert!(scratch.capacity() <= 1 << 16);
    assert_eq!(
        error(&file("a", &data((1 << 30) + 1))).as_deref(),
        Some("the delta has an entry that is too large")
    );
    assert!(output_within_limits(10, 42, (2 << 30) + 10, 100042));
    assert!(!output_within_limits(10, 42, (2 << 30) + 11, 100042));
    assert!(!output_within_limits(10, 42, 10, 100043));
    assert!(output_within_limits(u64::MAX, u64::MAX, u64::MAX, u64::MAX));
    assert!(!output_within_limits(0, 0, u64::MAX, u64::MAX));
}

#[test]
fn duplicate_paths_checked_after_entries() {
    let duplicate = file("a", "").repeat(2);
    assert_eq!(
        error(&(duplicate + &file("b", "<ea/>"))).as_deref(),
        Some("the delta has an unsupported entry")
    );
    let files = (0..100000)
        .map(|i| file(&i.to_string(), ""))
        .collect::<String>();
    assert_eq!(error(&files), None);
    assert_eq!(
        error(&(files + &file("last", ""))).as_deref(),
        Some("the delta has too many entries")
    );
}

#[test]
fn archived_checksum_before_decompression() {
    let data = format!(
        "<data><length>5</length><offset>0</offset><size>6</size><encoding style='application/x-gzip'/><archived-checksum style='sha256'>{HASH}</archived-checksum><extracted-checksum style='sha512'>{}</extracted-checksum></data>",
        "ab".repeat(64)
    );
    let fixture = Fixture::new(table(&file("a", &data)).as_bytes(), b"plain");
    let archive = fixture.open(&fixture.archive, Default::default()).unwrap();
    let entry = archive.entries().next().unwrap();
    let mut scratch = Vec::new();
    let err = entry
        .contents(&mut scratch, |_, _, _| panic!(), |_, _| [0; 32])
        .unwrap_err();
    assert_eq!(err.to_string(), "a doesn't match its archived checksum");
    let output = entry
        .contents(
            &mut scratch,
            |input, n, sink| {
                assert_eq!(input, b"plain");
                assert_eq!(n, 6);
                sink.write_all(b"output").is_ok()
            },
            |style, input| match style {
                Style::Sha256 => digest(style, input).to_vec(),
                Style::Sha512 => {
                    assert_eq!(input, b"output");
                    vec![0xab; 64]
                }
                _ => panic!(),
            },
        )
        .unwrap();
    assert_eq!(output, b"output");
}

#[test]
fn bzip2_contents() {
    let packed =
        "425a6839314159265359c1c080e2000001410000100244a00030cd00c3462997177245385090c1c080e2";
    let heap: Vec<_> = (0..packed.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&packed[i..i + 2], 16).unwrap())
        .collect();
    for size in [5, 6, 7] {
        let data = format!(
            "<data><length>{}</length><offset>0</offset><size>{size}</size><encoding style='application/x-bzip2'/><extracted-checksum style='sha1'>{}</extracted-checksum></data>",
            heap.len(),
            "01".repeat(20)
        );
        let fixture = Fixture::new(table(&file("a", &data)).as_bytes(), &heap);
        let archive = fixture.open(&fixture.archive, Default::default()).unwrap();
        let entry = archive.entries().next().unwrap();
        let mut scratch = Vec::new();
        let result = entry.contents(&mut scratch, no_inflate, |style, data| {
            assert_eq!(style, Style::Sha1);
            assert_eq!(data, b"hello\n");
            [1; 20]
        });
        assert_eq!(result.is_ok(), size == 6);
    }
}

#[test]
fn package_limit() {
    let input = vec![0; (256 << 20) + 1];
    for (len, reason) in [
        (256 << 20, "the delta is not a xar archive"),
        (input.len(), "the delta is too large"),
    ] {
        assert_eq!(
            DeltaArchive::open(&input[..len], Default::default(), no_inflate)
                .err()
                .unwrap()
                .to_string(),
            reason
        );
    }
}

#[test]
fn metadata_and_custom_limits() {
    let default = DeltaLimits::default();
    let h = "a".repeat(40);
    let xml = table("").replace(&h, "invalid");
    assert_eq!(
        message(&xml, default).as_deref(),
        Some("the delta has no tree hashes")
    );
    let xml = table("").replace("</toc>", "</toc><toc/>");
    assert_eq!(
        message(&xml, default).as_deref(),
        Some("the delta's table of contents is malformed")
    );
    let xml = table("")
        .replace(">2<", ">02<")
        .replace(&h, &format!(" {h}\n"));
    assert_eq!(message(&xml, default), None);
    let xml = table(&file("ab", ""));
    assert!(
        message(
            &xml,
            DeltaLimits {
                name_bytes: 1,
                ..default
            }
        )
        .is_some()
    );
    assert!(
        message(
            &xml,
            DeltaLimits {
                path_bytes: 4,
                ..default
            }
        )
        .is_some()
    );
    assert!(
        message(
            &xml,
            DeltaLimits {
                path_bytes: 6,
                ..default
            }
        )
        .is_none()
    );
    assert!(
        message(
            &table(&file(&"a".repeat(256), "")),
            DeltaLimits {
                name_bytes: usize::MAX,
                ..default
            }
        )
        .is_some()
    );
    let data = format!(
        "<data><length>0</length><offset>0</offset><size>2</size><extracted-checksum style='sha256'>{HASH}</extracted-checksum></data>"
    );
    assert_eq!(
        message(
            &table(&file("a", &data)),
            DeltaLimits {
                file_bytes: 1,
                ..default
            }
        )
        .as_deref(),
        Some("the delta has an entry that is too large")
    );
}

#[test]
fn duplicate_base64_path_preserves_raw_bytes() {
    let files = "<file><name enctype='base64'> /w== </name><type>file</type></file>".repeat(2);
    let fixture = Fixture::new(table(&files).as_bytes(), &[]);
    let failure = fixture
        .open(&fixture.archive, Default::default())
        .err()
        .unwrap();
    assert_eq!(failure.0, b"the delta lists \xff twice");
}

#[test]
fn deep_file_walk_and_modes() {
    let mut xml = String::new();
    for _ in 0..253 {
        xml = format!("<file><name>x</name><type>directory</type>{xml}</file>");
    }
    let fixture = Fixture::new(table(&xml).as_bytes(), &[]);
    let archive = fixture.open(&fixture.archive, Default::default()).unwrap();
    assert_eq!(archive.entries().len(), 253);
    assert_eq!(archive.entries().last().unwrap().path().len(), 505);
    assert_eq!(
        error(&file("x", &xml)).as_deref(),
        Some("the delta's table of contents is malformed")
    );
    for (kind, mode, accepted) in [
        ("directory", "0644", false),
        ("directory", "0755", true),
        ("file", "0644", true),
        ("file", "0755", true),
        ("file", "0777", false),
    ] {
        let files =
            format!("<file><name>x</name><type>{kind}</type><mode>{mode}</mode><extract/></file>");
        assert_eq!(error(&files).is_none(), accepted);
    }
}
