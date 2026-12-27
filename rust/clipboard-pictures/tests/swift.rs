mod common;

use common::Case;
use telegram_clipboard_pictures::{Bitmap, write_bitmap};

fn mix(hash: u64, value: u32) -> u64 {
    let hash = (hash ^ u64::from(value)).wrapping_mul(0x100_0000_01b3);
    hash ^ hash >> 29
}

fn answer(case: Case) -> Option<(usize, usize, Vec<u8>)> {
    match case {
        Case::Read { bytes, maximum_pixels } => {
            let bitmap = Bitmap::new(&bytes, maximum_pixels)?;
            Some((bitmap.width, bitmap.height, bitmap.premultiplied_rgba()))
        }
        Case::Write { width, height, pixels } => Some((width, height, write_bitmap(width, height, &pixels)?)),
    }
}

#[test]
fn pictures_are_read_and_written_as_swift_does_it() {
    let mut groups: Vec<(String, String, u64)> = Vec::new();
    common::visit(|name, case| {
        if groups.last().is_none_or(|group| group.0 != name) {
            groups.push((name.to_owned(), String::new(), 0));
        }
        let Some((_, codes, hash)) = groups.last_mut() else { return };
        let Some((width, height, bytes)) = answer(case) else { return codes.push('-') };
        codes.push('+');
        *hash = [width as u32, height as u32].into_iter().fold(*hash, mix);
        *hash = bytes.as_chunks().0.iter().fold(*hash, |hash, word| mix(hash, u32::from_le_bytes(*word)));
    });
    let mut theirs = include_str!("swift/answers.txt").lines();
    for (name, codes, hash) in groups {
        assert_eq!(Some(format!("{name} {codes} {hash:016x}").as_str()), theirs.next());
    }
    assert_eq!(theirs.next(), None);
}
