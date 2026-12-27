use std::collections::HashMap;
use std::io::{self, BufRead, BufWriter, Write};
use telegram_models::{Limits, Resources, Texture};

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
            ..Limits::STANDARD
        },
    }
}

fn unhex(text: &str) -> Vec<u8> {
    text.as_bytes()
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap_or("0"), 16).unwrap_or(0))
        .collect()
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let line = line?;
        let fields: Vec<&str> = line.split(' ').collect();
        match fields[0] {
            "N" => {
                let (raw, fallback) = (unhex(fields[1]), unhex(fields[2]));
                let name = telegram_models::names::sanitize(
                    &String::from_utf8_lossy(&raw),
                    &String::from_utf8_lossy(&fallback),
                    fields[3].parse()?,
                );
                for byte in name.bytes() {
                    write!(output, "{byte:02x}")?;
                }
                writeln!(output)?;
                continue;
            }
            "F" | "D" => {
                let text = unhex(fields[1]);
                let bits = if fields[0] == "F" {
                    telegram_models::swift_float(&text).map(|value| format!("{:x}", value.to_bits()))
                } else {
                    telegram_models::swift_double(&text).map(|value| format!("{:x}", value.to_bits()))
                };
                writeln!(output, "{}", bits.unwrap_or_else(|| "!".to_owned()))?;
                continue;
            }
            _ => {}
        }
        let policy = limits(fields[1].parse()?);
        let data = unhex(fields[2]);
        let files = Files(
            fields[3..]
                .iter()
                .filter_map(|pair| pair.split_once('='))
                .map(|(path, content)| (String::from_utf8_lossy(&unhex(path)).into_owned(), unhex(content)))
                .collect(),
        );
        let threads = std::env::var("MODELS_THREADS").ok().and_then(|value| value.parse().ok()).unwrap_or(0);
        match telegram_models::read_with_threads(&data, fields[0], policy, &files, threads) {
            Ok(payload) => {
                for byte in payload.encode() {
                    write!(output, "{byte:02x}")?;
                }
            }
            Err(error) => write!(output, "!{}", error.name())?,
        }
        writeln!(output)?;
    }
    Ok(())
}
