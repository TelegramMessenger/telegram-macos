use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_app_manifest::{Failure, Manifest, valid_id};

loom_bridge::border! {
    answer telegram_loom_app_manifest = manifest;
}

loom_bridge::border! {
    fill telegram_loom_app_id = app_id;
}

fn app_id(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    std::str::from_utf8(input).is_ok_and(valid_id)
}

fn manifest(length: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (json, names) = input.split_at_checked(usize::try_from(length).ok()?)?;
        let allowed: Vec<_> = std::str::from_utf8(names)
            .ok()?
            .split_terminator('\0')
            .collect();
        Some(read(json, &allowed))
    })
}

fn read(json: &[u8], allowed: &[&str]) -> Vec<u8> {
    let app = match Manifest::parse(json, allowed) {
        Ok(app) => app,
        Err(Failure::InvalidId) => return vec![1],
        Err(Failure::InvalidTitle) => return vec![2],
        Err(Failure::TooManyPermissions) => return vec![3],
        Err(Failure::InvalidSize) => return vec![4],
        Err(Failure::UnknownPermission(name)) => {
            let mut out = vec![5];
            out.extend_from_slice(name.as_bytes());
            return out;
        }
        Err(Failure::InvalidManifest) => return Vec::new(),
    };
    let mut out = vec![0];
    out.extend_from_slice(&(app.width as u16).to_le_bytes());
    out.extend_from_slice(&(app.height as u16).to_le_bytes());
    out.extend_from_slice(app.id.as_bytes());
    for name in std::iter::once(app.title).chain(app.permissions) {
        out.push(0);
        out.extend_from_slice(name.as_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn manifest_fields_and_failures() {
        let json = br#"{"id":"abc","title":"A","permissions":["r","r"]}"#;
        assert_eq!(read(json, &["r"]), b"\0h\x01\x08\x02abc\0A\0r");
        assert_eq!(read(json, &[]), b"\x05r");
        assert_eq!(
            read(
                br#"{"id":"abc","title":"A","permissions":["a\u0000b"]}"#,
                &[]
            ),
            b"\x05a\0b"
        );
        assert_eq!(read(br#"{"id":"A","title":"A"}"#, &[]), [1]);
        assert_eq!(read(br#"{"id":"abc","title":""}"#, &[]), [2]);
        assert_eq!(read(br#"{"id":"abc","title":"A","height":2}"#, &[]), [4]);
        assert!(read(b"{", &[]).is_empty());
    }
}
