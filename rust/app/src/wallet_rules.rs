use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_wallet_rules::{gift, hashes, recovery, send};

fn word<const N: usize>(input: &mut &[u8]) -> Option<[u8; N]> {
    let (head, rest) = input.split_first_chunk()?;
    *input = rest;
    Some(*head)
}

fn counted<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    let length = u32::from_le_bytes(word(input)?) as usize;
    let (head, rest) = input.split_at_checked(length)?;
    *input = rest;
    std::str::from_utf8(head).ok()
}

fn list(input: &mut &[u8]) -> Option<Vec<String>> {
    (0..u32::from_le_bytes(word(input)?)).map(|_| counted(input).map(str::to_owned)).collect()
}

fn text(input: &[u8]) -> Option<&str> {
    std::str::from_utf8(input).ok()
}

fn words(input: &[u8]) -> Option<Vec<u8>> {
    let words = recovery::words(text(input)?).ok()?;
    let mut reply = u32::try_from(words.len()).ok()?.to_le_bytes().to_vec();
    for word in &words {
        reply.extend(u32::try_from(word.len()).ok()?.to_le_bytes());
        reply.extend(word.as_bytes());
    }
    Some(reply)
}

fn mismatched(mut input: &[u8]) -> Option<Vec<u8>> {
    let words = list(&mut input)?;
    let phrase = list(&mut input)?;
    let (asked, rest) = input.as_chunks::<8>();
    if !rest.is_empty() {
        return None;
    }
    let asked: Vec<isize> = asked.iter().map(|&i| isize::try_from(i64::from_le_bytes(i))).collect::<Result<_, _>>().ok()?;
    let fields = recovery::mismatched(&words, &phrase, &asked);
    let mut reply = u32::try_from(fields.len()).ok()?.to_le_bytes().to_vec();
    for field in fields {
        reply.extend(u32::try_from(field).ok()?.to_le_bytes());
    }
    Some(reply)
}

fn matches(mut input: &[u8]) -> Option<Vec<u8>> {
    let left = counted(&mut input)?;
    Some(vec![u8::from(hashes::matches(Some(left), Some(text(input)?)).ok()?)])
}

fn intent(input: &mut &[u8]) -> Option<(i64, i64, i32)> {
    Some((i64::from_le_bytes(word(input)?), i64::from_le_bytes(word(input)?), i32::from_le_bytes(word(input)?)))
}

fn request_id(ids: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    let (account, amount, duration) = intent(&mut input)?;
    let date = f64::from_le_bytes(word(&mut input)?);
    let candidate = i64::from_le_bytes(word(&mut input)?);
    let intent = gift::Intent::new(account, text(input)?, amount, duration);
    let ids = find::<Mutex<gift::RequestIds>>(ids)?;
    let id = ids.lock().unwrap_or_else(PoisonError::into_inner).get(intent, date, || candidate).ok()?;
    Some(id.to_le_bytes().to_vec())
}

fn forget(ids: u64, mut input: &[u8]) -> Option<Vec<u8>> {
    let (account, amount, duration) = intent(&mut input)?;
    let intent = gift::Intent::new(account, text(input)?, amount, duration);
    find::<Mutex<gift::RequestIds>>(ids)?.lock().unwrap_or_else(PoisonError::into_inner).forget(&intent);
    Some(Vec::new())
}

pub fn rules(id: u64, operation: u8, input: &[u8]) -> LoomBridgeAnswer {
    match operation {
        64 => bytes(|| words(input)),
        65 => bytes(|| mismatched(input)),
        66 => bytes(|| hashes::message_hash(text(input)?).ok()?.map(|hash| hash.into())),
        67 => bytes(|| hashes::normalized(text(input)?).ok()?.map(String::into_bytes)),
        68 => bytes(|| matches(input)),
        69 => bytes(|| send::collectible_slug(text(input)?).map(String::into_bytes)),
        70 => keep(|_| 0, || Some(Mutex::new(gift::RequestIds::default()))),
        71 => bytes(|| request_id(id, input)),
        72 => bytes(|| forget(id, input)),
        _ => bytes(|| None),
    }
}
