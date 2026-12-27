use std::fmt::Write;
use telegram_widget_render_wire::*;

fn hex(bytes: &[u8]) -> String {
    let mut out = String::from("=");
    for byte in bytes {
        write!(out, "{byte:02x}").unwrap();
    }
    out
}

pub fn answer(line: &str) -> Option<String> {
    let mut parts = line.split(' ');
    let mode = parts.next()?;
    let kind = parts.next()?.parse().ok()?;
    let flags: u8 = parts.next()?.parse().ok()?;
    let bytes = parts
        .next()?
        .as_bytes()
        .as_chunks::<2>()
        .0
        .iter()
        .map(|p| u8::from_str_radix(std::str::from_utf8(p).ok()?, 16).ok())
        .collect::<Option<Vec<_>>>()?;
    let h = Header {
        kind,
        reply: flags & 1 != 0,
        files: usize::from(flags & 2 != 0),
        surfaces: usize::from((flags >> 2) & 3),
        frame_surface: flags & 16 == 0,
    };
    let (tag, result) = match mode {
        "t" => {
            let mut trust = InputTrust::default();
            let names =
                ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick", "contextmenu", "keydown"];
            let mut result = Vec::new();
            for (i, b) in bytes.iter().copied().enumerate() {
                let time = i as f64 / 4.0;
                match b & 15 {
                    0..=3 => trust.receive([Kind::Down, Kind::Drag, Kind::Up, Kind::Move][usize::from(b & 3)], time),
                    4 => trust.keys(time),
                    5 => trust.grant_menu(time),
                    6 => trust.revoke_menu(),
                    _ => {
                        let ty = if b & 15 == 7 { "gesture" } else { "event" };
                        result.push(trust.admit(Some(ty), Some(names[usize::from(b & 7)]), b >= 128, time) as u8);
                    }
                }
            }
            (kind, result)
        }
        "d" => {
            let mut v = bytes.as_chunks::<8>().0.iter().copied().map(f64::from_be_bytes);
            let d = Resize {
                old: v.next()?,
                new: v.next()?,
                top: v.next()?,
                bottom: v.next()?,
                from: v.next(),
                to: v.next(),
                keeps_bottom: false,
            }
            .bounded();
            (kind, [d.old, d.new, d.top, d.bottom, d.from?, d.to?].into_iter().flat_map(f64::to_be_bytes).collect())
        }
        "s" => {
            let (header, b) = Service::decode(h, &bytes).ok()?.encode().ok()?;
            (header.kind, b)
        }
        "c" => {
            let (header, b) = Client::decode(h, &bytes).ok()?.encode().ok()?;
            (header.kind, b)
        }
        "q" => Request::decode(kind, &bytes).ok()?.encode().ok()?,
        "r" => {
            let request = Request::Decode { payload: b"x", gzip_only: false };
            (kind, encode_page(request.reply(&bytes).ok()?).ok()?)
        }
        _ => return None,
    };
    Some(format!("{tag}{}", hex(&result)))
}
