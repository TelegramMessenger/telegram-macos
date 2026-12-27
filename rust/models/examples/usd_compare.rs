use std::collections::HashMap;
use std::io::{BufRead, Write};
use telegram_models::{Limits, Resources, Texture, usd};

fn decode(text: &str) -> Vec<u8> {
    let mut result = Vec::with_capacity(text.len() / 4 * 3);
    let (mut accumulator, mut bits) = (0u32, 0);
    for byte in text.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            _ => continue,
        };
        accumulator = accumulator << 6 | u32::from(value);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            result.push((accumulator >> bits) as u8);
        }
    }
    result
}

fn encode(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut text = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let triple = u32::from(chunk[0]) << 16
            | u32::from(*chunk.get(1).unwrap_or(&0)) << 8
            | u32::from(*chunk.get(2).unwrap_or(&0));
        for index in 0..4 {
            if index <= chunk.len() {
                text.push(char::from(TABLE[(triple >> (18 - 6 * index) & 63) as usize]));
            } else {
                text.push('=');
            }
        }
    }
    text
}

fn limits(index: usize) -> Limits {
    match index {
        0 => Limits::STANDARD,
        1 => Limits::PLUGIN,
        2 => Limits::UNTRUSTED,
        3 => Limits {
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
        _ => Limits {
            max_file_size: 4 << 30,
            max_vertices: 12_000_000,
            max_triangles: 4_000_000,
            max_payload_bytes: 2 << 30,
            max_meshes: 20000,
            max_materials: 1024,
            max_joints: 2048,
            ..Limits::STANDARD
        },
    }
}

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

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    if arguments.len() > 2 && arguments[1] == "dump" {
        let data = std::fs::read(&arguments[2]).unwrap_or_default();
        match usd::dump::layer(&data) {
            Ok(text) => print!("{text}"),
            Err(error) => println!("!{}", error.name()),
        }
        return;
    }
    if arguments.len() > 3 && arguments[1] == "bench" {
        let data = std::fs::read(&arguments[3]).unwrap_or_default();
        let memory = |key: &str| -> u64 {
            std::fs::read_to_string("/proc/self/status")
                .unwrap_or_default()
                .lines()
                .find(|line| line.starts_with(key))
                .and_then(|line| line.split_whitespace().nth(1)?.parse().ok())
                .unwrap_or(0)
        };
        let before = memory("VmRSS:");
        let start = std::time::Instant::now();
        let result = usd::payload(&data, limits(4), &Files(HashMap::new()));
        let elapsed = start.elapsed().as_secs_f64() * 1000.0;
        match result {
            Ok(payload) => {
                let vertices: usize = payload.meshes.iter().map(|mesh| mesh.positions.len() / 3).sum();
                let triangles: usize = payload.meshes.iter().map(|mesh| mesh.indices.len() / 3).sum();
                println!(
                    "ms {elapsed} rss_before_kb {before} peak_kb {} vertices {vertices} triangles {triangles}",
                    memory("VmHWM:")
                );
            }
            Err(error) => println!("ms 0 rss_before_kb 0 peak_kb 0 vertices 0 triangles 0 error {error}"),
        }
        return;
    }
    let threads = std::env::var("USD_THREADS").ok().and_then(|value| value.parse().ok()).unwrap_or(0);
    let stdin = std::io::stdin();
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in stdin.lock().lines() {
        let line = line.unwrap_or_default();
        let parts: Vec<&str> = line.split(' ').collect();
        let data = decode(parts.get(2).copied().unwrap_or(""));
        let result = match parts[0] {
            "layer" => usd::dump::layer(&data).map(|text| usd::dump::fingerprint(&text)),
            "usdc" | "usda" | "usdz" | "usd" => {
                let mut files = HashMap::new();
                for pair in &parts[3.min(parts.len())..] {
                    if let Some((name, content)) = pair.split_once('=') {
                        let bytes: Vec<u8> = (0..name.len() / 2)
                            .filter_map(|at| u8::from_str_radix(&name[at * 2..at * 2 + 2], 16).ok())
                            .collect();
                        files.insert(String::from_utf8_lossy(&bytes).into_owned(), decode(content));
                    }
                }
                let limits = limits(parts[1].parse().unwrap_or(0));
                if data.len() as u64 > limits.max_file_size {
                    Err(telegram_models::Error::TooLarge)
                } else if data.is_empty() {
                    Err(telegram_models::Error::EmptyModel)
                } else {
                    usd::payload_with_threads(&data, limits, &Files(files), threads)
                        .map(|payload| encode(&payload.encode()))
                }
            }
            _ => Err(telegram_models::Error::UnsupportedFormat),
        };
        match result {
            Ok(text) => writeln!(out, "{text}").unwrap_or(()),
            Err(error) => writeln!(out, "!{}", error.name()).unwrap_or(()),
        }
    }
}
