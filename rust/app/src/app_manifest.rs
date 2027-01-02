use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_app_manifest::{
    CallTarget, Decision, DenyReason, Failure, Manifest, Policy, ReadTarget, RequestKind,
    filter_grants, icon_size, valid_id, valid_source, valid_title,
};
use telegram_script_arguments::{Kind, Parameter};

loom_bridge::border! {
    answer telegram_loom_app_manifest = manifest;
}

loom_bridge::border! {
    fill telegram_loom_app_id = app_op;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&head, tail) = rest.split_first()?;
    *rest = tail;
    Some(head)
}

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
}

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_bytes<'a>(rest: &mut &'a [u8]) -> Option<&'a [u8]> {
    let len = usize::try_from(read_u32(rest)?).ok()?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    Some(head)
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    std::str::from_utf8(read_bytes(rest)?).ok()
}

fn read_strings<'a>(rest: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() / 4 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(read_str(rest)?);
    }
    Some(out)
}

fn read_tail_params(rest: &[u8]) -> Option<Vec<Parameter>> {
    if !rest.len().is_multiple_of(2) {
        return None;
    }
    let mut out = Vec::with_capacity(rest.len() / 2);
    for pair in rest.chunks_exact(2) {
        let &kind = Kind::ALL.get(usize::from(pair[0]))?;
        out.push(Parameter {
            kind,
            omittable: (pair[1] & 1) != 0,
            nullable: (pair[1] & 2) != 0,
        });
    }
    Some(out)
}

fn read_allowed(rest: &[u8]) -> Option<Vec<&str>> {
    Some(std::str::from_utf8(rest).ok()?.split_terminator('\0').collect())
}

fn app_op(op: u64, input: &[u8], out: &mut [u8]) -> bool {
    match op {
        0 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_id),
        1 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_title),
        2 => out.is_empty() && std::str::from_utf8(input).is_ok_and(valid_source),
        3 => {
            if out.len() != 8 {
                return false;
            }
            let Some((width, height)) = icon_size(input) else {
                return false;
            };
            out[0..4].copy_from_slice(&width.to_le_bytes());
            out[4..8].copy_from_slice(&height.to_le_bytes());
            true
        }
        4 => policy_subscribe(input, out).is_some(),
        5 => policy_call(input, out).is_some(),
        _ => false,
    }
}

fn policy_subscribe(mut input: &[u8], out: &mut [u8]) -> Option<()> {
    if out.len() != 1 {
        return None;
    }
    let grants = read_strings(&mut input)?;
    let arg_count = usize::try_from(read_u32(&mut input)?).ok()?;
    let encoded_args = read_bytes(&mut input)?;
    let permission = read_strings(&mut input)?;
    let params = read_tail_params(input)?;
    let target = match permission.as_slice() {
        [] if params.is_empty() => None,
        [perm] => Some(ReadTarget { permission: perm, parameters: &params }),
        _ => return None,
    };
    let decision = Policy::from_grants(&grants).subscribe_store(target, arg_count, encoded_args);
    out[0] = match decision {
        Decision::Allow(RequestKind::Read) => 0,
        Decision::Deny(reason) => reason.code(),
        _ => DenyReason::InvalidArguments.code(),
    };
    Some(())
}

fn policy_call(mut input: &[u8], out: &mut [u8]) -> Option<()> {
    if out.len() != 1 {
        return None;
    }
    let grants = read_strings(&mut input)?;
    let arg_count = usize::try_from(read_u32(&mut input)?).ok()?;
    let encoded_args = read_bytes(&mut input)?;
    let names = read_strings(&mut input)?;
    let target_kind = read_u8(&mut input)?;
    if !input.is_empty() {
        return None;
    }
    let (&name, accepted) = names.split_first()?;
    let target = match target_kind {
        0 if accepted.is_empty() => CallTarget::Unknown,
        1 => CallTarget::Write { accepted_permissions: accepted },
        2 if accepted.is_empty() => CallTarget::Read,
        _ => return None,
    };
    let decision = Policy::from_grants(&grants).call_store(name, target, arg_count, encoded_args);
    out[0] = match decision {
        Decision::Allow(RequestKind::OpenChat) => 0,
        Decision::Allow(RequestKind::Write) => 1,
        Decision::Deny(reason) => reason.code(),
        _ => DenyReason::InvalidArguments.code(),
    };
    Some(())
}

fn manifest(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match id & 7 {
        0 => {
            let length = usize::try_from(id >> 3).ok()?;
            let (json, names) = input.split_at_checked(length)?;
            let allowed = read_allowed(names)?;
            Some(encode_manifest(Manifest::parse(json, &allowed)))
        }
        1 => {
            let width = read_i64(&mut input)?;
            let height = read_i64(&mut input)?;
            let strings = read_strings(&mut input)?;
            let (app_id, rest) = strings.split_first()?;
            let (title, permissions) = rest.split_first()?;
            let allowed = read_allowed(input)?;
            Some(encode_manifest(Manifest::new(app_id, title, permissions, width, height, &allowed)))
        }
        2 => {
            let width = read_i64(&mut input)?;
            let height = read_i64(&mut input)?;
            let strings = read_strings(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let (&app_id, rest) = strings.split_first()?;
            let (&title, permissions) = rest.split_first()?;
            let app = Manifest {
                id: app_id.to_owned(),
                title: title.to_owned(),
                permissions: permissions.iter().map(|&p| p.to_owned()).collect(),
                width,
                height,
            };
            Some(app.json().into_bytes())
        }
        3 => {
            let list_count = usize::from(read_u8(&mut input)?);
            let mut lists = Vec::with_capacity(list_count);
            for _ in 0..list_count {
                lists.push(read_strings(&mut input)?);
            }
            let allowed = read_allowed(input)?;
            let refs: Vec<&[&str]> = lists.iter().map(Vec::as_slice).collect();
            Some(filter_grants(&refs, &allowed).join("\0").into_bytes())
        }
        _ => None,
    })
}

fn encode_manifest(result: Result<Manifest, Failure>) -> Vec<u8> {
    let app = match result {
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
        assert_eq!(encode_manifest(Manifest::parse(json, &["r"])), b"\0h\x01\x08\x02abc\0A\0r");
        assert_eq!(encode_manifest(Manifest::parse(json, &[])), b"\x05r");
        assert_eq!(
            encode_manifest(Manifest::parse(
                br#"{"id":"abc","title":"A","permissions":["a\u0000b"]}"#,
                &[]
            )),
            b"\x05a\0b"
        );
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"A","title":"A"}"#, &[])), [1]);
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"abc","title":""}"#, &[])), [2]);
        assert_eq!(encode_manifest(Manifest::parse(br#"{"id":"abc","title":"A","height":2}"#, &[])), [4]);
        assert!(encode_manifest(Manifest::parse(b"{", &[])).is_empty());
    }

    #[test]
    fn app_ops_check_title_source_and_icon() {
        assert!(app_op(0, b"chats-glance", &mut []));
        assert!(!app_op(0, b"Chats", &mut []));
        assert!(app_op(1, b"Chats Glance", &mut []));
        assert!(!app_op(1, b" padded", &mut []));
        assert!(app_op(2, b"Text(\"hi\")", &mut []));
        assert!(!app_op(2, b"a\0b", &mut []));
        let mut out = [0u8; 8];
        let png = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\x01\0\0\0\x01\0";
        assert!(app_op(3, png, &mut out));
        assert_eq!(u32::from_le_bytes(out[0..4].try_into().unwrap()), 256);
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()), 256);
        assert!(!app_op(3, b"GIF89a", &mut out));
    }
}
