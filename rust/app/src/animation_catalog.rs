use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_animation_catalog::read;

fn put_u32(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn put_str(out: &mut Vec<u8>, text: &str) {
    put_u32(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

fn catalog_read(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let catalog = read(input)?;
        let mut out = Vec::with_capacity(32 + catalog.downloads.len() * 112);
        match catalog.channel_id {
            Some(id) => {
                out.push(1);
                out.extend_from_slice(&id.to_le_bytes());
            }
            None => {
                out.push(0);
                out.extend_from_slice(&0i64.to_le_bytes());
            }
        }
        put_str(&mut out, &catalog.username);
        put_u32(&mut out, catalog.downloads.len());
        for (key, download) in &catalog.downloads {
            put_str(&mut out, key);
            put_str(&mut out, &download.name);
            put_str(&mut out, &download.ext);
            put_str(&mut out, &download.sha256);
            out.extend_from_slice(&download.size.to_le_bytes());
            out.extend_from_slice(&download.message_id.to_le_bytes());
        }
        Some(out)
    })
}

loom_bridge::border! {
    answer telegram_animation_catalog_read = catalog_read;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_animation_catalog_through_border() {
        let json = br#"{"version":1,"channelId":7,"username":"test","entries":[{"name":"Duck","remote":true,"messageId":3,"size":5,"sha256":"2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"}]}"#;
        assert!(format!("{:?}", catalog_read(0, json)).ends_with("state: 0 }"));
        assert!(!format!("{:?}", catalog_read(0, b"bad")).ends_with("state: 0 }"));
    }
}
