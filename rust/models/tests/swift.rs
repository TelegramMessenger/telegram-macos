use std::collections::HashMap;
use telegram_models::{Limits, Resources, Texture, read};

struct Files(HashMap<String, Vec<u8>>);

impl Resources for Files {
    fn file(&self, path: &str, maximum: usize) -> Option<Vec<u8>> {
        self.0.get(path).filter(|data| data.len() <= maximum).cloned()
    }

    fn texture(&self, data: &[u8], _: usize) -> Option<Texture> {
        if data.len() < 2 {
            return None;
        }
        let (width, height) = (usize::from(data[0]) % 5, usize::from(data[1]) % 5);
        if width == 0 || height == 0 {
            return None;
        }
        let mut pixels: Vec<u8> = (0..width * height * 4).map(|index| data[(index + 2) % data.len()]).collect();
        if data[0] & 0x80 != 0 {
            pixels.push(0);
        }
        Some(Texture { width, height, pixels })
    }
}

fn limits(index: usize) -> Limits {
    match index {
        0 => Limits::STANDARD,
        1 => Limits::PLUGIN,
        2 => Limits::UNTRUSTED,
        _ => Limits {
            max_file_size: 4096,
            max_meshes: 2,
            max_materials: 2,
            max_textures: 1,
            max_vertices: 30,
            max_triangles: 12,
            max_texture_dimension: 3,
            max_texture_bytes: 100,
            max_payload_bytes: 1500,
            ..Limits::UNTRUSTED
        },
    }
}

fn unhex(text: &str) -> Vec<u8> {
    text.as_bytes()
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).expect("hex"), 16).expect("hex"))
        .collect()
}

fn fingerprint(bytes: &[u8]) -> String {
    let hash = bytes
        .iter()
        .fold(0xcbf2_9ce4_8422_2325u64, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x0000_0100_0000_01b3));
    format!("{}:{hash:016x}", bytes.len())
}

#[test]
fn the_answers_of_swift_are_reproduced() {
    let mut checked = 0;
    for line in include_str!("swift.txt").lines() {
        let fields: Vec<&str> = line.split('\t').collect();
        let files = Files(
            fields[3]
                .split(',')
                .filter_map(|pair| pair.split_once(':'))
                .map(|(path, content)| (String::from_utf8(unhex(path)).expect("path"), unhex(content)))
                .collect(),
        );
        let result = read(&unhex(fields[2]), fields[0], limits(fields[1].parse().expect("limits")), &files);
        let answer = match result {
            Ok(payload) => fingerprint(&payload.encode()),
            Err(error) => format!("!{}", error.name()),
        };
        let (apple, others) = fields[4].split_once('|').unwrap_or((fields[4], fields[4]));
        assert_eq!(answer, if cfg!(target_vendor = "apple") { apple } else { others }, "{line}");
        checked += 1;
    }
    assert!(checked > 100);
}
