use loom_bridge::{LoomBridgeAnswer, border, bytes};
use std::collections::HashSet;
use telegram_script_arguments::{
    Kind, LinkTarget, Parameter, Value, chat_cursor, check, day_date, media_id, message_cursor,
    message_id, message_link, peer_id, without_hidden,
};

border! {
    answer telegram_script_arguments_without_hidden = filter_hidden;
}

border! {
    fill telegram_script_arguments_check = check_arguments;
    fill telegram_script_arguments_parse = parse_id;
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

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = usize::try_from(read_u32(rest)?).ok()?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn read_params(rest: &mut &[u8]) -> Option<Vec<Parameter>> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() / 2 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        let kind_index = usize::from(read_u8(rest)?);
        let flags = read_u8(rest)?;
        let &kind = Kind::ALL.get(kind_index)?;
        out.push(Parameter {
            kind,
            omittable: (flags & 1) != 0,
            nullable: (flags & 2) != 0,
        });
    }
    Some(out)
}

fn read_value<'a>(rest: &mut &'a [u8], depth: usize) -> Option<Value<'a>> {
    match read_u8(rest)? {
        0 => Some(Value::Null),
        1 => Some(Value::Bool(read_u8(rest)? != 0)),
        2 => Some(Value::Int(read_i64(rest)?)),
        3 => Some(Value::Text(read_str(rest)?)),
        4 if depth < 4 => {
            let count = usize::try_from(read_u32(rest)?).ok()?;
            if count > rest.len() {
                return None;
            }
            let mut items = Vec::with_capacity(count);
            for _ in 0..count {
                items.push(read_value(rest, depth + 1)?);
            }
            Some(Value::List(items))
        }
        5 => Some(Value::Other),
        _ => None,
    }
}

fn read_values<'a>(rest: &mut &'a [u8]) -> Option<Vec<Value<'a>>> {
    let count = usize::try_from(read_u32(rest)?).ok()?;
    if count > rest.len() {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(read_value(rest, 0)?);
    }
    Some(out)
}

pub fn check_arguments(_: u64, mut input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Some(params) = read_params(&mut input) else { return false };
    let Some(values) = read_values(&mut input) else { return false };
    if !input.is_empty() {
        return false;
    }
    out[0] = u8::from(check(&params, &values));
    true
}

pub fn filter_hidden(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let hidden_count = usize::try_from(read_u32(&mut input)?).ok()?;
        if hidden_count > input.len() / 4 {
            return None;
        }
        let mut hidden = HashSet::with_capacity(hidden_count);
        for _ in 0..hidden_count {
            let text = read_str(&mut input)?;
            if let Some(peer) = peer_id(text) {
                hidden.insert((peer.namespace, peer.id));
            }
        }
        let params = read_params(&mut input)?;
        let values = read_values(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        let Some(visible) = without_hidden(&params, &values, &|p| hidden.contains(&(p.namespace, p.id))) else {
            return Some(vec![0]);
        };
        let mut patches = Vec::new();
        for (index, (param, value)) in params.iter().zip(&visible).enumerate() {
            if matches!(param.kind, Kind::PeerIds | Kind::MessageIds | Kind::NonemptyMessageIds)
                && let Value::List(items) = value
            {
                patches.push((index, items));
            }
        }
        let mut out = Vec::with_capacity(5 + patches.len() * 16);
        out.push(1);
        out.extend_from_slice(&u32::try_from(patches.len()).ok()?.to_le_bytes());
        for (index, items) in patches {
            out.extend_from_slice(&u32::try_from(index).ok()?.to_le_bytes());
            out.extend_from_slice(&u32::try_from(items.len()).ok()?.to_le_bytes());
            for item in items {
                let Value::Text(text) = item else { return None };
                out.extend_from_slice(&u32::try_from(text.len()).ok()?.to_le_bytes());
                out.extend_from_slice(text.as_bytes());
            }
        }
        Some(out)
    })
}

pub fn parse_id(op: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        out[0] = 0;
        return true;
    };
    match op {
        0 if out.len() >= 13 => {
            if let Some(peer) = peer_id(text) {
                out[0] = 1;
                out[1..5].copy_from_slice(&peer.namespace.to_le_bytes());
                out[5..13].copy_from_slice(&peer.id.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        1 if out.len() >= 21 => {
            if let Some(msg) = message_id(text) {
                out[0] = 1;
                out[1..5].copy_from_slice(&msg.peer.namespace.to_le_bytes());
                out[5..13].copy_from_slice(&msg.peer.id.to_le_bytes());
                out[13..17].copy_from_slice(&msg.namespace.to_le_bytes());
                out[17..21].copy_from_slice(&msg.id.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        2 if out.len() >= 13 => {
            if let Some(media) = media_id(text) {
                out[0] = 1;
                out[1..5].copy_from_slice(&media.namespace.to_le_bytes());
                out[5..13].copy_from_slice(&media.id.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        3 if out.len() >= 25 => {
            if let Some(day) = day_date(text) {
                out[0] = 1;
                out[1..9].copy_from_slice(&day.year.to_le_bytes());
                out[9..17].copy_from_slice(&day.month.to_le_bytes());
                out[17..25].copy_from_slice(&day.day.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        4 if out.len() >= 25 => {
            if let Some(cursor) = message_cursor(text) {
                out[0] = 1;
                out[1..5].copy_from_slice(&cursor.message.peer.namespace.to_le_bytes());
                out[5..13].copy_from_slice(&cursor.message.peer.id.to_le_bytes());
                out[13..17].copy_from_slice(&cursor.message.namespace.to_le_bytes());
                out[17..21].copy_from_slice(&cursor.message.id.to_le_bytes());
                out[21..25].copy_from_slice(&cursor.timestamp.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        5 if out.len() >= 30 => {
            if let Some(cursor) = chat_cursor(text) {
                out[0] = 1;
                out[1..5].copy_from_slice(&cursor.peer.namespace.to_le_bytes());
                out[5..13].copy_from_slice(&cursor.peer.id.to_le_bytes());
                out[13] = u8::from(cursor.pin_index.is_some());
                out[14..18].copy_from_slice(&cursor.pin_index.unwrap_or(-1).to_le_bytes());
                out[18..22].copy_from_slice(&cursor.namespace.to_le_bytes());
                out[22..26].copy_from_slice(&cursor.message.to_le_bytes());
                out[26..30].copy_from_slice(&cursor.timestamp.to_le_bytes());
            } else {
                out[0] = 0;
            }
            true
        }
        6 if out.len() >= 80 => {
            if let Some(link) = message_link(text) {
                out[0] = 1;
                out[2..6].copy_from_slice(&link.message.to_le_bytes());
                out[6] = u8::from(link.thread.is_some());
                out[7..11].copy_from_slice(&link.thread.unwrap_or(0).to_le_bytes());
                match link.target {
                    LinkTarget::Username(name) => {
                        let len = name.len();
                        if 15 + len > out.len() {
                            return false;
                        }
                        out[1] = 0;
                        out[11..15].copy_from_slice(&(len as u32).to_le_bytes());
                        out[15..15 + len].copy_from_slice(name.as_bytes());
                    }
                    LinkTarget::Channel(id) => {
                        out[1] = 1;
                        out[11..19].copy_from_slice(&id.to_le_bytes());
                    }
                }
            } else {
                out[0] = 0;
            }
            true
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ids_and_checks_arguments() {
        let mut out = [0u8; 80];
        assert!(parse_id(0, b"peer:2:12345", &mut out));
        assert_eq!(out[0], 1);
        assert_eq!(i32::from_le_bytes(out[1..5].try_into().unwrap()), 2);
        assert_eq!(i64::from_le_bytes(out[5..13].try_into().unwrap()), 12345);

        assert!(parse_id(3, b"2024-02-29", &mut out));
        assert_eq!(out[0], 1);
        assert_eq!(i64::from_le_bytes(out[1..9].try_into().unwrap()), 2024);

        assert!(parse_id(6, b"https://t.me/telegram/12/34", &mut out));
        assert_eq!(out[0], 1);
        assert_eq!(out[1], 0);
        assert_eq!(i32::from_le_bytes(out[2..6].try_into().unwrap()), 34);
        assert_eq!(out[6], 1);
        assert_eq!(i32::from_le_bytes(out[7..11].try_into().unwrap()), 12);
        let len = u32::from_le_bytes(out[11..15].try_into().unwrap()) as usize;
        assert_eq!(&out[15..15 + len], b"telegram");

        let mut req = Vec::new();
        req.extend_from_slice(&1u32.to_le_bytes());
        req.extend_from_slice(&[7, 0]);
        req.extend_from_slice(&1u32.to_le_bytes());
        req.push(3);
        req.extend_from_slice(&9u32.to_le_bytes());
        req.extend_from_slice(b"peer:0:42");
        assert!(check_arguments(0, &req, &mut out[..1]));
        assert_eq!(out[0], 1);
    }
}
