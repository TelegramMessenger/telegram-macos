#![allow(dead_code)]

use std::sync::OnceLock;
use telegram_pdf::{
    Document, Unpack,
    font::{FontSource, Style},
};

pub const WHITE: [u8; 4] = [255, 255, 255, 255];
pub const RED: [u8; 4] = [255, 0, 0, 255];
pub const GREEN: [u8; 4] = [0, 255, 0, 255];
pub const BLUE: [u8; 4] = [0, 0, 255, 255];
pub const BLACK: [u8; 4] = [0, 0, 0, 255];

pub struct Blocks;

impl FontSource for Blocks {
    fn replacements(&self, _: Style) -> Vec<&[u8]> {
        vec![blocks()]
    }
}

fn blocks() -> &'static [u8] {
    static FONT: OnceLock<Vec<u8>> = OnceLock::new();
    FONT.get_or_init(|| {
        let words = |values: &[i32]| -> Vec<u8> {
            values.iter().flat_map(|&v| [(v >> 8) as u8, v as u8]).collect()
        };
        let first = 0x21i32;
        let last = 0x4FFi32;
        let letters = vec![1i32; (last - first + 1) as usize];
        let mut codes = vec![
            4,
            32 + (letters.len() as i32) * 2,
            0,
            4,
            0,
            0,
            0,
            last,
            0xFFFF,
            0,
            first,
            0xFFFF,
            0,
            1,
            4,
            0,
        ];
        codes.extend(letters);
        let mut block = words(&[1, 0, 0, 1000, 1000, 3, 0]);
        block.extend([1, 1, 1, 1]);
        block.extend(words(&[0, 1000, 0, -1000, 0, 0, 1000, 0]));

        let mut cmap = vec![0, 1, 3, 1, 0, 12];
        cmap.extend(codes);
        let mut head_words = vec![0; 9];
        head_words.push(1000);
        head_words.extend(vec![0; 17]);
        let mut hhea_words = vec![0; 17];
        hhea_words.push(1);

        let tables: [(&str, Vec<u8>); 7] = [
            ("cmap", words(&cmap)),
            ("glyf", block.clone()),
            ("head", words(&head_words)),
            ("hhea", words(&hhea_words)),
            ("hmtx", words(&[1000, 0, 0])),
            ("loca", words(&[0, 0, (block.len() / 2) as i32])),
            ("maxp", words(&[1, 0, 2])),
        ];
        let mut head = words(&[1, 0, tables.len() as i32, 0, 0, 0]);
        let mut body = Vec::new();
        for (name, table) in &tables {
            let place = (12 + tables.len() * 16 + body.len()) as i32;
            head.extend_from_slice(name.as_bytes());
            head.extend(words(&[0, 0, place >> 16, place, 0, table.len() as i32]));
            body.extend_from_slice(table);
        }
        head.extend(body);
        head
    })
}

pub fn file(
    content: &str,
    resources: &str,
    page: &str,
    objects: &[(&str, Option<&[u8]>)],
    width: usize,
    height: usize,
    trailer: &str,
) -> Vec<u8> {
    let mut data = b"%PDF-1.7\n".to_vec();
    let mut places = Vec::new();
    let mut add = |text: &str, stream: Option<&[u8]>| {
        places.push(data.len());
        let number = places.len();
        if let Some(bytes) = stream {
            let prefix = &text[..text.len() - 2];
            data.extend(format!("{number} 0 obj\n{prefix}/Length {}>>\nstream\n", bytes.len()).as_bytes());
            data.extend_from_slice(bytes);
            data.extend_from_slice(b"\nendstream\nendobj\n");
        } else {
            data.extend(format!("{number} 0 obj\n{text}\nendobj\n").as_bytes());
        }
    };
    add("<</Type/Catalog/Pages 2 0 R>>", None);
    add(&format!("<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 {width} {height}]>>"), None);
    add(&format!("<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<{resources}>>{page}>>"), None);
    add("<<>>", Some(content.as_bytes()));
    for &(text, stream) in objects {
        add(text, stream);
    }
    let start = data.len();
    data.extend(format!("xref\n0 {}\n0000000000 65535 f \n", places.len() + 1).as_bytes());
    for place in &places {
        data.extend(format!("{place:010} 00000 n \n").as_bytes());
    }
    data.extend(
        format!("trailer\n<</Size {}/Root 1 0 R{trailer}>>\nstartxref\n{start}\n%%EOF\n", places.len() + 1)
            .as_bytes(),
    );
    data
}

pub fn sample(content: &str) -> Vec<u8> {
    file(content, "", "", &[], 40, 20, "")
}

pub fn hex_bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

pub fn base64_bytes(text: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(text.len() * 3 / 4);
    let mut buf = 0u32;
    let mut bits = 0u8;
    for byte in text.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b'\n' | b'\r' | b' ' | b'\t' => continue,
            other => panic!("invalid base64 byte {other}"),
        };
        buf = (buf << 6) | u32::from(value);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
        }
    }
    out
}

pub fn check(data: &[u8], points: &[(usize, usize, [u8; 4])], tolerance: i16) {
    check_with_unpack(data, &(), points, tolerance);
}

pub fn check_with_unpack(data: &[u8], unpack: &dyn Unpack, points: &[(usize, usize, [u8; 4])], tolerance: i16) {
    let mut document = Document::with_options(data, &|| false, unpack, &Blocks).expect("document");
    let (w, h) = document.size(0).expect("page size");
    let (width, height) = (w as usize, h as usize);
    let pixels = document.pixels(0, width, height).expect("pixels");
    assert_eq!(pixels.len(), width * height * 4);
    for &(x, y, expected) in points {
        let start = (y * width + x) * 4;
        let color = [pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3]];
        assert!(
            color.iter().zip(expected).all(|(&a, b)| (i16::from(a) - i16::from(b)).abs() <= tolerance),
            "{x}, {y}: {color:?}, not {expected:?}"
        );
    }
}
