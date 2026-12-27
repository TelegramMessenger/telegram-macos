use loom_asset_values::{self as codec, Limits};
use std::fmt::Write;
use telegram_app_manifest::*;

pub const ALLOWED: &[&str] = &["messages.read", "chats.read", "profile.read"];

fn hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        write!(out, "{b:02x}").unwrap();
    }
    out
}

pub fn answer(line: &str) -> String {
    let (cmd, data) = line.split_once(' ').unwrap();
    let data: Vec<_> = (0..data.len()).step_by(2).map(|i| u8::from_str_radix(&data[i..i + 2], 16).unwrap()).collect();
    match cmd {
        "M" => match Manifest::parse(&data, ALLOWED) {
            Ok(m) => hex(m.json().as_bytes()),
            Err(Failure::InvalidManifest) => "invalidManifest".into(),
            Err(Failure::InvalidId) => "invalidID".into(),
            Err(Failure::InvalidTitle) => "invalidTitle".into(),
            Err(Failure::InvalidSize) => "invalidSize".into(),
            Err(Failure::TooManyPermissions) => "tooManyPermissions".into(),
            Err(Failure::UnknownPermission(p)) => format!("unknown {}", hex(p.as_bytes())),
        },
        "I" => icon_size(&data).map_or_else(|| "nil".to_owned(), |(w, h)| format!("{w} {h}")),
        "S" => valid_source(std::str::from_utf8(&data).unwrap()).to_string(),
        "E" => {
            let payload = codec::store(&data[1..], false, Limits::STORE_REGISTRY).unwrap();
            let fields = codec::decode(&payload, Limits::STORE_REGISTRY).unwrap();
            encode(Message::ALL[data[0] as usize], fields, b"blob").map_or_else(|_| "nil".to_owned(), |b| hex(&b))
        }
        "W" => {
            let mut reader = Reader::default();
            let mut out = String::new();
            for chunk in data[1..].chunks(usize::from(data[0])) {
                match reader.append(chunk) {
                    Ok(frames) => {
                        for frame in frames {
                            let m = frame.message;
                            let n = frame.fields().unwrap().int("n").unwrap_or(-1);
                            write!(out, "{}/{}/{}/{};", m.name(), m.from_telegram(), n, hex(&frame.blob)).unwrap();
                        }
                    }
                    Err(WireError::Malformed) => return "malformed".into(),
                    Err(WireError::TooLarge) => return "tooLarge".into(),
                }
            }
            out
        }
        _ => panic!(),
    }
}
