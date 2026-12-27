use std::collections::HashMap;
use telegram_models::{Limits, NoResources, Resources, Texture, read, usd};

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
fn answers_recorded_from_swift() {
    let lines: Vec<&str> = include_str!("usd.txt").lines().collect();
    assert!(lines.len() > 30);
    for line in &lines {
        let fields: Vec<&str> = line.split('\t').collect();
        let data = unhex(fields[2]);
        let files = fields[3]
            .split(',')
            .filter_map(|pair| pair.split_once(':'))
            .map(|(name, content)| (String::from_utf8(unhex(name)).expect("name"), unhex(content)))
            .collect();
        let result = read(&data, fields[0], limits(fields[1].parse().expect("limit")), &Files(files));
        let answer = match result {
            Ok(payload) => fingerprint(&payload.encode()),
            Err(error) => format!("!{}", error.name()),
        };
        let recorded_on_linux = !fields[4].starts_with('!');
        if recorded_on_linux && cfg!(target_vendor = "apple") {
            assert!(!answer.starts_with('!'), "{} limit {} {}", fields[0], fields[1], fields[2]);
            continue;
        }
        assert_eq!(answer, fields[4], "{} limit {} {}", fields[0], fields[1], fields[2]);
    }
}

#[test]
fn damaged_files_are_refused_without_a_panic() {
    let lines: Vec<&str> = include_str!("usd.txt").lines().filter(|line| !line.contains("\t!")).take(12).collect();
    for line in lines {
        let data = unhex(line.split('\t').nth(2).expect("data"));
        let files = Files(HashMap::new());
        for end in 0..data.len() {
            let _ = read(&data[..end], "usdc", Limits::STANDARD, &files);
        }
        for at in 0..data.len() {
            for value in [0u8, 1, 0x7f, 0x80, 0xff] {
                let mut copy = data.clone();
                copy[at] = value;
                let _ = read(&copy, "usdc", Limits::STANDARD, &files);
            }
        }
    }
}

#[test]
fn a_doubled_key_of_a_dictionary_takes_the_last_value() {
    let mut text = String::from("#usda 1.0\ndef \"A\" (\n customData = {\n");
    for index in 0..20 {
        text.push_str(&format!("int k{index} = {index}\n"));
    }
    text.push_str("int k0 = 7\n}\n) {\n}\n");
    let dump = usd::dump::layer(text.as_bytes()).expect("layer");
    assert_eq!(dump.matches("k0:").count(), 1, "{dump}");
    assert!(dump.contains("k0:n401c000000000000"), "{dump}");
}

#[test]
fn the_deepest_composition_fits_a_small_stack() {
    let mut text = String::from("#usda 1.0\n(\n defaultPrim = \"D0\"\n)\n");
    for index in 0..61 {
        text.push_str(&format!("def Xform \"D{index}\" {{\n"));
    }
    text.push_str("def Xform \"end\" (\n references = </C0>\n) {\n}\n");
    text.push_str(&"}\n".repeat(61));
    for index in 0..61 {
        text.push_str(&format!("def \"C{index}\" (\n references = </C{}>\n) {{\n}}\n", index + 1));
    }
    let nested = format!("{}1{}", "[".repeat(61), "]".repeat(61));
    let dictionaries = format!("{}{}", "{ dictionary d = ".repeat(60), "{}".to_string() + &" }".repeat(60));
    text.push_str(&format!("def Mesh \"C61\" (\n a = {nested}\n b = {dictionaries}\n) {{\n"));
    text.push_str("int[] faceVertexCounts = [3]\nint[] faceVertexIndices = [0, 1, 2]\n");
    text.push_str("point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n}\n");
    let thread = std::thread::Builder::new().stack_size(512 * 1024);
    let handle = thread.spawn(move || read(text.as_bytes(), "usda", Limits::STANDARD, &NoResources).map(|_| ()));
    assert_eq!(handle.expect("thread").join().expect("no overflow"), Ok(()));
}
