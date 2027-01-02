use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::str;
use telegram_palette_file::{Color, Theme, Wallpaper, color, patched, read};

border! {
    answer telegram_palette_file_read = read_palette;
    answer telegram_palette_file_patched = read_patched;
}

border! {
    fill telegram_palette_file_color = read_color;
}

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    push_u32(out, u32::try_from(text.len()).ok()?);
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn push_color(out: &mut Vec<u8>, value: Color) {
    out.extend_from_slice(&value.red.to_le_bytes());
    out.extend_from_slice(&value.green.to_le_bytes());
    out.extend_from_slice(&value.blue.to_le_bytes());
    out.extend_from_slice(&value.alpha.to_le_bytes());
}

fn theme_code(theme: Theme) -> u8 {
    match theme {
        Theme::Day => 0,
        Theme::DayClassic => 1,
        Theme::Dark => 2,
        Theme::NightAccent => 3,
        Theme::System => 4,
        Theme::Monochrome => 5,
        Theme::MonochromeDark => 6,
    }
}

pub fn read_palette(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match read(input) {
        Ok(file) => {
            let mut out = Vec::with_capacity(128 + file.entries.len() * 56);
            out.push(0);
            push_str(&mut out, &file.name)?;
            out.push(theme_code(file.parent));
            out.push(u8::from(file.is_dark) | (u8::from(file.tinted) << 1));
            match file.wallpaper {
                None => out.push(0),
                Some(Wallpaper::None) => out.push(1),
                Some(Wallpaper::Builtin) => out.push(2),
                Some(Wallpaper::Url(url)) => {
                    out.push(3);
                    push_str(&mut out, &url)?;
                }
                Some(Wallpaper::Color(value)) => {
                    out.push(4);
                    push_color(&mut out, value);
                }
            }
            push_str(&mut out, &file.copyright)?;
            push_u32(&mut out, u32::try_from(file.accent_list.len()).ok()?);
            for item in &file.accent_list {
                push_color(&mut out, item.accent);
                match &item.messages {
                    None => out.push(0),
                    Some(list) => {
                        out.push(1);
                        push_u32(&mut out, u32::try_from(list.len()).ok()?);
                        for value in list {
                            push_color(&mut out, *value);
                        }
                    }
                }
            }
            push_u32(&mut out, u32::try_from(file.entries.len()).ok()?);
            for (key, value) in &file.entries {
                push_str(&mut out, key)?;
                push_color(&mut out, *value);
            }
            push_u32(&mut out, u32::try_from(file.outgoing.len()).ok()?);
            for value in &file.outgoing {
                push_color(&mut out, *value);
            }
            Some(out)
        }
        Err(message) => {
            let mut out = Vec::with_capacity(5 + message.len());
            out.push(1);
            push_str(&mut out, &message)?;
            Some(out)
        }
    })
}

pub fn read_color(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 32 {
        return false;
    }
    let Ok(text) = str::from_utf8(input) else {
        return false;
    };
    let Some(value) = color(text) else {
        return false;
    };
    output[0..8].copy_from_slice(&value.red.to_le_bytes());
    output[8..16].copy_from_slice(&value.green.to_le_bytes());
    output[16..24].copy_from_slice(&value.blue.to_le_bytes());
    output[24..32].copy_from_slice(&value.alpha.to_le_bytes());
    true
}

pub fn read_patched(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (head, mut rest) = input.split_at_checked(4)?;
        let count = usize::try_from(u32::from_le_bytes(head.try_into().ok()?)).ok()?;
        if count > rest.len() / 8 {
            return None;
        }
        let mut pairs = Vec::with_capacity(count);
        for _ in 0..count {
            let (klen, after_klen) = rest.split_at_checked(4)?;
            let klen = usize::try_from(u32::from_le_bytes(klen.try_into().ok()?)).ok()?;
            let (key_bytes, after_key) = after_klen.split_at_checked(klen)?;
            let (vlen, after_vlen) = after_key.split_at_checked(4)?;
            let vlen = usize::try_from(u32::from_le_bytes(vlen.try_into().ok()?)).ok()?;
            let (val_bytes, after_val) = after_vlen.split_at_checked(vlen)?;
            rest = after_val;
            pairs.push((str::from_utf8(key_bytes).ok()?, str::from_utf8(val_bytes).ok()?));
        }
        if !rest.is_empty() {
            return None;
        }
        let parsed = patched(&pairs);
        let mut out = Vec::with_capacity(4 + parsed.len() * 48);
        push_u32(&mut out, u32::try_from(parsed.len()).ok()?);
        for (key, value) in parsed {
            push_str(&mut out, key)?;
            push_color(&mut out, value);
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn palette_file_border_reads_colors_and_errors() {
        let mut color_out = [0u8; 32];
        assert!(read_color(0, b"#3366cc:0.5", &mut color_out));
        assert_eq!(f64::from_le_bytes(color_out[24..32].try_into().unwrap()), 0.5);
        assert!(!read_color(0, b"red", &mut color_out));

        let id = answer_id(read_palette(0, br##"{"name":"Test","colors":{"text":"#112233"}}"##)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        assert_eq!(data[0], 0);

        let err_id = answer_id(read_palette(0, b"{}")).unwrap();
        let err = find::<Vec<u8>>(err_id).unwrap();
        assert_eq!(err[0], 1);
    }

    #[test]
    fn refuses_patched_count_exceeding_remaining_input_without_reserving() {
        let input = u32::MAX.to_le_bytes();
        assert_ne!(read_patched(0, &input).state, 0);
    }
}
