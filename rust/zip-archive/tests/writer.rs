mod common;

use std::io::{Cursor, Error as Failure, Result as Done, Seek, SeekFrom, Write};
use telegram_zip_archive::{Error, Writer, crc32, store};

const ANSWERS: &str = include_str!("swift/archives.txt");
const MODIFIED: u32 = ((2001 - 1980) << 9 | 2 << 5 | 3) << 16 | 4 << 11 | 5 << 5 | 3;

fn write(files: &[(&str, &[u8])], threads: usize, piece: usize) -> Vec<u8> {
    let mut writer = Writer::new(Cursor::new(Vec::new()), threads);
    for (name, bytes) in files {
        writer.begin(name, MODIFIED).unwrap();
        for bytes in bytes.chunks(piece) {
            writer.write(bytes).unwrap();
        }
    }
    writer.finish().unwrap().into_inner()
}

fn check(name: &str, archive: &[u8]) {
    let line = format!("{name} {} {:08x}", archive.len(), crc32(0, archive));
    let theirs = ANSWERS
        .lines()
        .find(|line| line.split(' ').next() == Some(name));
    assert_eq!(Some(line.as_str()), theirs);
}

#[test]
fn archives_have_the_bytes_that_swift_writes() {
    let files = common::files();
    let names: Vec<_> = (0..)
        .zip(&files)
        .map(|(index, (name, _))| format!("{index:02}-{name}"))
        .collect();
    let files: Vec<_> = names
        .iter()
        .map(String::as_str)
        .zip(files.iter().map(|(_, bytes)| &bytes[..]))
        .collect();
    for (index, file) in files.iter().enumerate() {
        check(file.0, &write(&[*file], 1 + index % 4, 1 + index * 1000));
    }
    for threads in [1, 3, 8] {
        check("all", &write(&files, threads, 1 << 16));
    }
    for count in [65534, 65535, 65537] {
        check(
            &format!("many-{count}"),
            &write(&vec![files[0]; count], 4, 1),
        );
    }
}

#[test]
fn stored_archives_have_the_bytes_that_swift_writes() {
    let files: [(&str, &[u8]); 3] = [("ä/one", &[1, 2, 3]), ("", &[]), ("two", &[9; 1000])];
    let archive = store(&files, usize::MAX).unwrap();
    check("stored", &archive);
    assert_eq!(store(&files, archive.len()), Ok(archive.clone()));
    assert_eq!(store(&files, archive.len() - 1), Err(Error::SizeLimit));
    assert_eq!(store(&[], 21), Err(Error::SizeLimit));
    assert_eq!(
        store(&vec![("", &[][..]); 65535], usize::MAX),
        Err(Error::SizeLimit)
    );
    assert_eq!(
        store(&vec![("", &[][..]); 65536], usize::MAX),
        Err(Error::SizeLimit)
    );
    let name = "n".repeat(65536);
    assert_eq!(store(&[(&name, &[])], usize::MAX), Err(Error::SizeLimit));
    assert!(store(&[(&name[1..], &[])], usize::MAX).is_ok());
}

#[test]
fn a_name_that_does_not_fit_is_refused() {
    let name = "n".repeat(65536);
    let mut writer = Writer::new(Cursor::new(Vec::new()), 1);
    assert_eq!(writer.begin(&name, 0), Err(Error::SizeLimit));
    assert_eq!(writer.begin(&name[1..], 0), Ok(()));
    assert!(writer.finish().is_ok());
}

struct Disk {
    bytes: Cursor<Vec<u8>>,
    room: usize,
}

impl Write for Disk {
    fn write(&mut self, bytes: &[u8]) -> Done<usize> {
        let room = self.room - self.bytes.position() as usize;
        if room == 0 {
            self.room = usize::MAX;
            return Err(Failure::other("full"));
        }
        self.bytes.write(&bytes[..room.min(bytes.len())])
    }

    fn flush(&mut self) -> Done<()> {
        Ok(())
    }
}

impl Seek for Disk {
    fn seek(&mut self, place: SeekFrom) -> Done<u64> {
        self.bytes.seek(place)
    }
}

#[test]
fn a_full_disk_is_an_error() {
    let (_, bytes) = common::files().pop().unwrap();
    let size = write(&[("a", &bytes)], 1, 1 << 16).len();
    for room in [0, 20, 100_000, size - 100, size - 1, size] {
        let disk = Disk {
            bytes: Cursor::new(Vec::new()),
            room,
        };
        let mut writer = Writer::new(disk, 1);
        writer.begin("a", 0).unwrap();
        let _ = writer.write(&bytes);
        let result = writer.finish();
        assert_eq!(
            result.map(|_| ()),
            if room == size {
                Ok(())
            } else {
                Err(Error::Output)
            }
        );
    }
}

#[test]
fn checksum_is_the_standard_one_however_the_bytes_are_split() {
    assert_eq!(crc32(0, b""), 0);
    assert_eq!(crc32(0, &[b'a'; 64]), 0x89b4_6555);
    let padded = b"\x00\x01\x02123456789\x03\x04";
    assert_eq!(crc32(0, &padded[3..12]), 0xcbf4_3926);
    let bytes = b"123456789";
    for length in 0..=bytes.len() {
        let (head, tail) = bytes.split_at(length);
        assert_eq!(crc32(crc32(0, head), tail), 0xcbf4_3926, "{length}");
    }
}
