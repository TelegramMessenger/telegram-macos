use crate::canvas::Size;
use crate::limits::is_valid_source;

const MARKER: [u8; 18] = [0xff, 0xd8, 0xff, 0xee, 0, 14, b'A', b'd', b'o', b'b', b'e', 0, 100, 0, 0, 0, 0, 0];
const MOST_TABLE_BYTES: usize = 4096;

pub fn joined(strip: &[u8], tables: Option<&[u8]>, is_ycc: bool, cell: Size) -> Option<(Vec<u8>, usize)> {
    if strip.len() <= 4 || !strip.starts_with(&MARKER[..2]) {
        return None;
    }
    let tables = tables.unwrap_or(&[]);
    let tables = &tables[..tables.len().min(MOST_TABLE_BYTES)];
    let tables = tables.get(2..tables.len().saturating_sub(2)).unwrap_or(&[]);
    let mut picture = Vec::with_capacity(MARKER.len() + tables.len() + strip.len());
    picture.extend_from_slice(&MARKER);
    picture[MARKER.len() - 1] = u8::from(is_ycc);
    picture.extend_from_slice(tables);
    picture.extend_from_slice(&strip[2..]);
    let (size, exif_blocks) = header(&picture)?;
    if size.width != cell.width || size.height > cell.height {
        return None;
    }
    for block in exif_blocks {
        picture[block] = 0;
    }
    Some((picture, size.height))
}

fn header(picture: &[u8]) -> Option<(Size, Vec<usize>)> {
    let mut size = Size { width: 0, height: 0 };
    let mut exif_blocks = Vec::new();
    let mut place = 2;
    let integer = |place: usize| Some(usize::from(u16::from_be_bytes(*picture.get(place..)?.first_chunk()?)));
    loop {
        let marker = next_marker(picture, &mut place)?;
        if marker == 0xda {
            break;
        }
        if marker == 0x01 || (0xd0..=0xd9).contains(&marker) {
            return None;
        }
        let start = place + 2;
        let segment = picture.get(start..place + integer(place)?)?;
        if (0xc0..=0xc2).contains(&marker) {
            if size.width != 0 || segment.len() < 5 {
                return None;
            }
            size = Size { width: integer(start + 3)?, height: integer(start + 1)? };
        } else if marker == 0xe1 && segment.starts_with(b"Exif\0\0") {
            exif_blocks.push(start);
        }
        place = start + segment.len();
    }
    is_valid_source(size.width, size.height).then_some((size, exif_blocks))
}

fn next_marker(picture: &[u8], place: &mut usize) -> Option<u8> {
    loop {
        *place += picture.get(*place..)?.iter().position(|byte| *byte == 0xff)?;
        *place += picture[*place..].iter().position(|byte| *byte != 0xff)? + 1;
        if picture[*place - 1] != 0 {
            return Some(picture[*place - 1]);
        }
    }
}
