use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::Arc;
use telegram_screen_examples::{OwnedFile, OwnedIndex, OwnedKeyUses, Vocabulary, scan_all};

border! {
    answer telegram_screen_examples_scan = scan_sources;
    answer telegram_screen_examples_index_new = index_new;
    answer telegram_screen_examples_index_screens = index_screens;
    answer telegram_screen_examples_index_keys = index_keys;
    answer telegram_screen_examples_index_search = index_search;
}

fn read_u32(rest: &mut &[u8]) -> Option<usize> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = read_u32(rest)?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn read_list<'a>(rest: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let count = read_u32(rest)?;
    if count > rest.len() / 4 {
        return None;
    }
    let mut out = Vec::with_capacity(count);
    for _ in 0..count {
        out.push(read_str(rest)?);
    }
    Some(out)
}

fn push_u32(out: &mut Vec<u8>, value: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

pub fn scan_sources(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let components = read_list(&mut input)?;
        let libraries = read_list(&mut input)?;
        let sources = read_list(&mut input)?;
        if !input.is_empty() {
            return None;
        }
        let vocabulary = Vocabulary::new(components, libraries);
        let result = scan_all(&sources, &vocabulary);
        let mut out = Vec::with_capacity(8 + result.keys.len() * 16 + result.uses.len() * 20);
        push_u32(&mut out, result.keys.len())?;
        for key in &result.keys {
            push_u32(&mut out, key.len())?;
            out.extend_from_slice(key.as_bytes());
        }
        push_u32(&mut out, result.screens.len())?;
        for screen in &result.screens {
            let uses = &result.uses[screen.uses.clone()];
            push_u32(&mut out, uses.len())?;
            for item in uses {
                out.extend_from_slice(&item.key.to_le_bytes());
                out.extend_from_slice(&item.first.number.to_le_bytes());
                out.extend_from_slice(&item.first.bytes.start.to_le_bytes());
                out.extend_from_slice(&item.first.bytes.end.to_le_bytes());
                out.extend_from_slice(&item.count.to_le_bytes());
            }
        }
        Some(out)
    })
}

fn read_i32(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(i32::from_le_bytes(*head).into())
}

fn push_i32(out: &mut Vec<u8>, value: i64) -> Option<()> {
    out.extend_from_slice(&i32::try_from(value).ok()?.to_le_bytes());
    Some(())
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    push_u32(out, text.len())?;
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn push_list(out: &mut Vec<u8>, items: &[Arc<str>]) -> Option<()> {
    push_u32(out, items.len())?;
    items.iter().try_for_each(|item| push_str(out, item))
}

fn read_many<T>(rest: &mut &[u8], read: impl Fn(&mut &[u8]) -> Option<T>) -> Option<Vec<T>> {
    let count = read_u32(rest)?;
    if count > rest.len() / 4 {
        return None;
    }
    (0..count).map(|_| read(rest)).collect()
}

fn read_file(rest: &mut &[u8]) -> Option<OwnedFile> {
    Some(OwnedFile {
        screens: read_list(rest)?.into_iter().map(Arc::from).collect(),
        line_lengths: read_many(rest, read_u32)?,
        uses: read_many(rest, |rest| {
            Some(OwnedKeyUses {
                key: read_str(rest)?.into(),
                shown: read_many(rest, |rest| {
                    Some([
                        read_i32(rest)?,
                        read_i32(rest)?,
                        read_i32(rest)?,
                        read_i32(rest)?,
                    ])
                })?,
                more: read_many(rest, read_i32)?,
            })
        })?,
    })
}

pub fn index_new(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let files = read_many(&mut input, read_file)?;
            input.is_empty().then(|| OwnedIndex::new(files))
        },
    )
}

pub fn index_screens(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let mut out = Vec::new();
        push_list(&mut out, &index.screens(std::str::from_utf8(input).ok()?))?;
        Some(out)
    })
}

pub fn index_keys(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let (keys, suggestions) = index.keys_for(std::str::from_utf8(input).ok()?);
        let mut out = Vec::new();
        push_list(&mut out, &keys)?;
        push_list(&mut out, &suggestions)?;
        Some(out)
    })
}

pub fn index_search(id: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = find::<OwnedIndex>(id)?;
        let limit = read_u32(&mut input)?;
        let others = read_u32(&mut input)?;
        let found = index.search(std::str::from_utf8(input).ok()?, limit, others);
        let mut out = Vec::new();
        push_list(&mut out, &found.keys)?;
        push_u32(&mut out, found.examples.len())?;
        for example in &found.examples {
            push_str(&mut out, &example.screen)?;
            push_u32(&mut out, example.file)?;
            push_u32(&mut out, example.line_index)?;
            push_i32(&mut out, example.line)?;
            push_i32(&mut out, example.uses)?;
            push_str(&mut out, &example.key)?;
        }
        push_list(&mut out, &found.other_screens)?;
        push_u32(&mut out, found.screen_count)?;
        push_list(&mut out, &found.suggestions)?;
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    fn pack_list(out: &mut Vec<u8>, items: &[&str]) {
        out.extend_from_slice(&(items.len() as u32).to_le_bytes());
        for s in items {
            out.extend_from_slice(&(s.len() as u32).to_le_bytes());
            out.extend_from_slice(s.as_bytes());
        }
    }

    #[test]
    fn scans_screens_and_rejects_truncated_input() {
        assert!(bytes_of(scan_sources(0, &[])).is_none());
        let mut req = Vec::new();
        pack_list(&mut req, &["Screen", "Text"]);
        pack_list(&mut req, &["nav"]);
        pack_list(&mut req, &["Screen { Text(\"a\") }\nnav.open(1)"]);
        let out = bytes_of(scan_sources(0, &req)).unwrap();
        let mut rest = out.as_slice();
        assert_eq!(read_u32(&mut rest), Some(3));
        assert_eq!(read_str(&mut rest), Some("Screen"));
        assert_eq!(read_str(&mut rest), Some("Text"));
        assert_eq!(read_str(&mut rest), Some("nav.open"));
        assert_eq!(read_u32(&mut rest), Some(1));
        assert_eq!(read_u32(&mut rest), Some(3));
    }
}
