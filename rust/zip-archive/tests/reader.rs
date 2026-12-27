mod common;

use std::borrow::Cow;
use telegram_zip_archive::{Error, Limits, crc32, directory, payload, read, store};

const ANSWERS: &str = include_str!("swift/directories.txt");

fn answer(bytes: &[u8], limits: &Limits, refused: &str) -> (char, String) {
    let allows = |name: &str| refused.is_empty() || !name.starts_with(refused);
    let entries = match directory(bytes, limits, allows) {
        Ok(entries) => entries,
        Err(Error::Malformed) => return ('M', "malformed".to_owned()),
        Err(Error::Unsupported) => return ('U', "unsupported".to_owned()),
        Err(Error::SizeLimit) => return ('S', "size".to_owned()),
        Err(Error::UnexpectedEntry(name)) => return ('N', format!("unexpected {name}")),
        Err(Error::Output) => unreachable!(),
    };
    let mut code = 'k';
    let mut lines = Vec::new();
    for entry in &entries {
        let place = match payload(entry, bytes) {
            Ok(payload) => {
                let start = payload.as_ptr().addr() - bytes.as_ptr().addr();
                format!("{start}-{}", start + payload.len())
            }
            Err(error) => {
                assert_eq!(error, Error::Malformed);
                code = 'p';
                "refused".to_owned()
            }
        };
        lines.push(format!(
            "{}|{}|{}|{}|{}|{}|{place}",
            entry.name,
            entry.method,
            entry.flags,
            entry.compressed_size,
            entry.uncompressed_size,
            entry.local_header_offset
        ));
    }
    (code, lines.join("\n"))
}

#[test]
fn directories_are_read_as_swift_reads_them() {
    let narrow = Limits {
        name_bytes: 6,
        member_bytes: 5,
        allows_deflate: false,
        allows_empty: true,
        ..Limits::new(400, 2)
    };
    let mut answers = ANSWERS.lines();
    for (group, archives) in common::archives() {
        for (name, limits, refused) in
            [("wide", Limits::new(70000, 8), ""), ("narrow", narrow, "b")]
        {
            let (codes, texts): (String, Vec<String>) = archives
                .iter()
                .map(|bytes| answer(bytes, &limits, refused))
                .unzip();
            let checksum = crc32(0, texts.join("\n\n").as_bytes());
            let ours = format!("{group} {name} {codes} {checksum:08x}");
            assert_eq!(Some(ours.as_str()), answers.next());
        }
    }
    assert_eq!(answers.next(), None);
}

#[test]
fn the_caller_decides_about_two_spellings_of_a_name() {
    let archive = store(&[("é", b"1"), ("e\u{301}", b"2")], usize::MAX).unwrap();
    let limits = Limits::new(1000, 2);
    assert_eq!(directory(&archive, &limits, |_| true).unwrap().len(), 2);
    let mut names = Vec::new();
    let result = directory(&archive, &limits, |name| {
        names.push(name.to_owned());
        names.len() < 2
    });
    assert_eq!(result, Err(Error::UnexpectedEntry("e\u{301}".to_owned())));
    assert_eq!(names, ["é", "e\u{301}"]);
}

#[test]
fn a_member_is_given_only_with_its_exact_size() {
    let mut archive = store(&[("a", b"packed")], usize::MAX).unwrap();
    let limits = Limits::new(1000, 1);
    let entry = directory(&archive, &limits, |_| true).unwrap()[0];
    assert!(matches!(
        read(&entry, &archive, |_, _| None),
        Ok(Cow::Borrowed(b"packed"))
    ));
    let directory_start = archive.len() - 22 - 47;
    archive[8] = 8;
    archive[directory_start + 10] = 8;
    archive[directory_start + 24] = 9;
    let entry = directory(&archive, &limits, |_| true).unwrap()[0];
    for (size, is_given) in [(8, false), (9, true), (10, false)] {
        let result = read(&entry, &archive, |bytes, limit| {
            assert_eq!((bytes, limit), (&b"packed"[..], 9));
            Some(vec![1; size])
        });
        assert_eq!(result.is_ok(), is_given);
    }
    assert_eq!(read(&entry, &archive, |_, _| None), Err(Error::Malformed));
}
