use loom_bridge::border;
use telegram_studio_snapshot::{allowed_path, decode_ranges};

border! {
    fill telegram_studio_snapshot_decode = decode_snapshot;
    fill telegram_studio_snapshot_allowed_path = check_allowed_path;
}

pub fn decode_snapshot(_: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 5 {
        return false;
    }
    let Some(ranges) = decode_ranges(input) else {
        out[0] = 0;
        return true;
    };
    let needed = 5 + ranges.len() * 16;
    if out.len() < needed {
        return false;
    }
    out[0] = 1;
    out[1..5].copy_from_slice(&(ranges.len() as u32).to_le_bytes());
    for (i, (name, data)) in ranges.into_iter().enumerate() {
        let at = 5 + i * 16;
        out[at..at + 4].copy_from_slice(&(name.start as u32).to_le_bytes());
        out[at + 4..at + 8].copy_from_slice(&(name.len() as u32).to_le_bytes());
        out[at + 8..at + 12].copy_from_slice(&(data.start as u32).to_le_bytes());
        out[at + 12..at + 16].copy_from_slice(&(data.len() as u32).to_le_bytes());
    }
    true
}

pub fn check_allowed_path(_: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    out[0] = match std::str::from_utf8(input) {
        Ok(path) => u8::from(allowed_path(path)),
        Err(_) => 0,
    };
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checks_paths_and_rejects_bad_snapshot() {
        let mut out = [0u8; 64];
        assert!(check_allowed_path(0, b"plugin.json", &mut out[..1]));
        assert_eq!(out[0], 1);
        assert!(check_allowed_path(0, b"../etc/passwd", &mut out[..1]));
        assert_eq!(out[0], 0);
        assert!(decode_snapshot(0, b"bad", &mut out));
        assert_eq!(out[0], 0);
    }
}
