mod common;
use common::*;
use std::{fmt::Write as _, io};
use update_delta::{BinaryPatch, DeltaFailure, Kind};

fn hex(bytes: &[u8]) -> String {
    let mut out = String::new();
    for byte in bytes {
        write!(out, "{byte:02x}").unwrap()
    }
    out
}

fn describe(fixture: &Fixture, bytes: &[u8]) -> Result<String, DeltaFailure> {
    let archive = fixture.open(bytes, Default::default())?;
    let mut out = String::from("ok");
    for entry in archive.entries() {
        let mut scratch = Vec::new();
        let data = entry.contents(&mut scratch, no_inflate, digest)?;
        let flags = u8::from(entry.removes())
            | u8::from(entry.extracts()) << 1
            | u8::from(entry.patches()) << 2;
        let kind = match entry.kind {
            Kind::File => "file",
            Kind::Folder => "folder",
            Kind::Link => "link",
        };
        write!(
            out,
            " {}:{kind}:{}:{flags}:{}:{}:{}",
            hex(entry.path()),
            entry.mode().map_or(-1, i32::from),
            entry.permissions().map_or(-1, i32::from),
            hex(entry.target().unwrap_or_default()),
            hex(data)
        )
        .unwrap();
    }
    Ok(out)
}

fn answer(fixture: &Fixture, bytes: &[u8]) -> String {
    describe(fixture, bytes).unwrap_or_else(|err| format!("error {}", hex(&err.0)))
}

fn rows(kind: &str) -> impl Iterator<Item = (&'static str, &'static str)> {
    include_str!("answers.tsv").lines().filter_map(move |line| {
        let mut fields = line.split('\t');
        (fields.next()? == kind).then(|| (fields.next().unwrap(), fields.next().unwrap()))
    })
}

#[test]
fn swift_entries_and_errors() {
    assert_eq!(rows("xml").count(), 58);
    for (files, expected) in rows("xml") {
        let fixture = Fixture::new(table(files).as_bytes(), b"plain");
        assert_eq!(answer(&fixture, &fixture.archive), expected, "{files}");
    }
}

#[test]
fn swift_every_cut_and_changed_byte() {
    let files = file(
        "app",
        &format!(
            "<extract/><data><length>5</length><offset>0</offset><size>5</size><extracted-checksum style='sha256'>{HASH}</extracted-checksum></data>"
        ),
    );
    let fixture = Fixture::new(table(&files).as_bytes(), b"plain");
    for operation in ["cut", "flip"] {
        let mut changes = rows(operation)
            .map(|(i, value)| (i.parse::<usize>().unwrap(), value))
            .peekable();
        let mut expected = "";
        for i in 0..fixture.archive.len() {
            if let Some((_, next)) = changes.next_if(|&(start, _)| start == i) {
                expected = next
            }
            let mut bytes = fixture.archive.clone();
            if operation == "cut" {
                bytes.truncate(i)
            } else {
                bytes[i] ^= 1
            }
            assert_eq!(answer(&fixture, &bytes), expected, "{operation} at {i}");
        }
        assert!(changes.next().is_none());
    }
}

struct Sum(u64);

impl io::Write for Sum {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        assert!(buf.len() <= 1 << 20);
        for &byte in buf {
            self.0 = (self.0 ^ u64::from(byte)).wrapping_mul(1099511628211)
        }
        Ok(buf.len())
    }
    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

#[test]
fn swift_large_patch() {
    let (size, expected) = rows("large").next().unwrap();
    let size = size.parse::<usize>().unwrap();
    assert_eq!(size, 128 << 20);
    let mut patch = Vec::with_capacity(size + 56);
    patch.extend(b"BSDIFN40");
    for value in [24, size, size, size, 0, 0] {
        patch.extend((value as u64).to_le_bytes())
    }
    patch.resize(size + 56, 1);
    let mut sum = Sum(14695981039346656037);
    BinaryPatch::new(&patch, 1 << 30)
        .unwrap()
        .apply(&vec![255; size], &mut sum)
        .unwrap();
    assert_eq!(sum.0.to_string(), expected);
}
