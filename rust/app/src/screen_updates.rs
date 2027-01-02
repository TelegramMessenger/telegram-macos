use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_compiler::changes::record::sha256_hex;
use std::collections::BTreeMap;
use std::path::Path;
use telegram_screen_updates::sources::{Bundled, Kept, Sources, Target, keep, read_record, record_text};
use telegram_screen_updates::store::{self, Install};
use telegram_screen_updates::{Error, File, Index, SignedFile, SourcesKind, disk, names, signed_content};

fn put_u32(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u32).to_le_bytes());
}

fn put_u64(out: &mut Vec<u8>, value: usize) {
    out.extend_from_slice(&(value as u64).to_le_bytes());
}

fn put_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_str(out: &mut Vec<u8>, text: &str) {
    put_u32(out, text.len());
    out.extend_from_slice(text.as_bytes());
}

fn put_error(message: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(1 + message.len());
    out.push(1);
    out.extend_from_slice(message.as_bytes());
    out
}

fn put_signed_file(out: &mut Vec<u8>, file: &SignedFile) {
    out.extend_from_slice(&file.message.to_le_bytes());
    put_u64(out, file.size);
    put_str(out, &file.sha256);
    out.extend_from_slice(&file.signature);
}

fn put_files(out: &mut Vec<u8>, files: &[File]) {
    put_u32(out, files.len());
    for file in files {
        put_str(out, &file.id);
        put_str(out, &file.sha256);
        put_u64(out, file.size);
        out.push(u8::from(file.is_added));
    }
}

fn check_name(kind: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !output.is_empty() {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    match kind {
        0 => names::is_valid_screen_id(text),
        1 => names::is_safe_source_path(text),
        2 => names::is_protected(text),
        3 => names::is_allowed_update_name(text),
        4 => names::is_allowed_source_name(text),
        _ => false,
    }
}

fn signed(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match signed_content(input) {
        Ok((content, signature)) => {
            let mut out = Vec::with_capacity(73);
            out.push(0);
            put_u64(&mut out, content.len());
            out.extend_from_slice(&signature);
            Some(out)
        }
        Err(error) => Some(put_error(&error.to_string())),
    })
}

fn index_parse(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let (&has_expected, rest) = input.split_first()?;
        let (len_bytes, rest) = rest.split_first_chunk::<4>()?;
        let expected_len = u32::from_le_bytes(*len_bytes) as usize;
        let (expected_bytes, document) = rest.split_at_checked(expected_len)?;
        let expected = if has_expected != 0 {
            Some(std::str::from_utf8(expected_bytes).ok()?)
        } else {
            None
        };
        match Index::parse(document, |_, _| true, expected) {
            Ok(index) => {
                let mut out = Vec::with_capacity(64 + index.builds.len() * 128);
                out.push(0);
                put_i64(&mut out, index.sequence);
                put_u32(&mut out, index.builds.len());
                for build in &index.builds {
                    put_str(&mut out, &build.flavour);
                    put_str(&mut out, &build.app_build);
                    put_str(&mut out, &build.abi);
                    match &build.update {
                        Some(update) => {
                            out.push(1);
                            put_i64(&mut out, update.revision);
                            put_signed_file(&mut out, &update.file);
                            out.push(u8::from(update.is_revert));
                            match &update.sources {
                                Some(sources) => {
                                    out.push(1);
                                    put_i64(&mut out, sources.revision);
                                    put_signed_file(&mut out, &sources.file);
                                }
                                None => out.push(0),
                            }
                        }
                        None => out.push(0),
                    }
                    match &build.baseline {
                        Some(baseline) => {
                            out.push(1);
                            put_signed_file(&mut out, baseline);
                        }
                        None => out.push(0),
                    }
                }
                Some(out)
            }
            Err(error) => Some(put_error(&error.to_string())),
        }
    })
}

fn take<'a>(input: &mut &'a [u8]) -> Option<&'a str> {
    let (length, rest) = input.split_first_chunk::<4>()?;
    let (text, rest) = rest.split_at_checked(u32::from_le_bytes(*length) as usize)?;
    *input = rest;
    std::str::from_utf8(text).ok()
}

fn reply(result: Result<Vec<u8>, Error>) -> Vec<u8> {
    result.unwrap_or_else(|error| put_error(&error.to_string()))
}

fn unpack(mut input: &[u8]) -> Option<Vec<u8>> {
    let (&kind, rest) = input.split_first()?;
    let (revision, rest) = rest.split_first_chunk::<8>()?;
    input = rest;
    let folder = Path::new(take(&mut input)?);
    let name = take(&mut input)?;
    let target = target(&mut input)?;
    let (count, rest) = input.split_first_chunk::<4>()?;
    input = rest;
    let mut bundled = Vec::new();
    for _ in 0..u32::from_le_bytes(*count) {
        bundled.push(Bundled { id: take(&mut input)?, binary: take(&mut input)? });
    }
    let kind = if kind == 0 { SourcesKind::Baseline } else { SourcesKind::Revision };
    let revision = i64::from_le_bytes(*revision);
    let sources = Sources { folder, name, kind, revision, target, bundled: &bundled };
    Some(reply(sources.unpack(input, loom_wire_bytes::inflate_raw, sha256_hex).map(|unpacked| {
        let mut out = vec![0];
        put_str(&mut out, &unpacked.commit);
        put_i64(&mut out, unpacked.revision);
        put_u32(&mut out, unpacked.digests.len());
        for (path, digest) in &unpacked.digests {
            put_str(&mut out, path);
            put_str(&mut out, digest);
        }
        put_u32(&mut out, unpacked.screens.len());
        for screen in &unpacked.screens {
            put_str(&mut out, &screen.id);
            put_str(&mut out, &screen.path);
            put_str(&mut out, &screen.sha256);
            out.push(u8::from(screen.is_match));
        }
        out
    })))
}

fn keep_sources(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    let files = Kept { archive: take(&mut input)?, record: take(&mut input)? };
    let abi = take(&mut input)?;
    let signature = take(&mut input)?;
    let (&has_revision, rest) = input.split_first()?;
    let (revision, archive) = rest.split_first_chunk::<8>()?;
    let revision = (has_revision != 0).then(|| i64::from_le_bytes(*revision));
    let record = record_text(abi, signature, revision);
    Some(reply(keep(folder, files, archive, &record).map(|()| vec![0])))
}

fn kept_record(mut input: &[u8]) -> Option<Vec<u8>> {
    let bytes = std::fs::read(take(&mut input)?).ok()?;
    let record = read_record(&bytes, take(&mut input)?)?;
    let mut out = vec![0];
    put_str(&mut out, &record.signature);
    out.push(u8::from(record.revision.is_some()));
    put_i64(&mut out, record.revision.unwrap_or_default());
    Some(out)
}

fn other_builds(mut input: &[u8]) -> Option<Vec<u8>> {
    let root = Path::new(take(&mut input)?);
    disk::remove_other_builds(root, take(&mut input)?, take(&mut input)?);
    Some(vec![0])
}

fn sources(operation: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match operation {
        0 => unpack(input),
        1 => keep_sources(input),
        2 => kept_record(input),
        3 => other_builds(input),
        _ => None,
    })
}

fn integer(input: &mut &[u8]) -> Option<i64> {
    let (bytes, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(i64::from_le_bytes(*bytes))
}

fn texts<'a>(input: &mut &'a [u8]) -> Option<Vec<&'a str>> {
    let (count, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    (0..u32::from_le_bytes(*count)).map(|_| take(input)).collect()
}

fn pairs<'a>(input: &mut &'a [u8]) -> Option<BTreeMap<&'a str, &'a str>> {
    let (count, rest) = input.split_first_chunk::<4>()?;
    *input = rest;
    (0..u32::from_le_bytes(*count)).map(|_| Some((take(input)?, take(input)?))).collect()
}

fn target<'a>(input: &mut &'a [u8]) -> Option<Target<'a>> {
    Some(Target { flavour: take(input)?, app_build: take(input)?, abi: take(input)? })
}

fn put_pairs(out: &mut Vec<u8>, pairs: &BTreeMap<String, String>) {
    put_u32(out, pairs.len());
    for (key, value) in pairs {
        put_str(out, key);
        put_str(out, value);
    }
}

fn put_data(out: &mut Vec<u8>, data: &[u8]) {
    put_u32(out, data.len());
    out.extend_from_slice(data);
}

fn note_index(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    Some(vec![0, u8::from(store::note_index(folder, integer(&mut input)?))])
}

fn write_opening(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    let revision = integer(&mut input)?;
    store::write_opening(folder, revision, &texts(&mut input)?);
    Some(vec![0])
}

fn open_update(mut input: &[u8]) -> Option<Vec<u8>> {
    let target = target(&mut input)?;
    let revision = integer(&mut input)?;
    Some(reply(store::open(&target, revision, input, loom_wire_bytes::inflate_raw, sha256_hex).map(|(manifest, files)| {
        let member = |name: String| files.get(name.as_str()).map(|data| data.as_ref()).unwrap_or_default();
        let mut out = vec![0];
        put_pairs(&mut out, &manifest.strings);
        put_u32(&mut out, manifest.files.len());
        for file in &manifest.files {
            put_str(&mut out, &file.id);
            put_str(&mut out, &file.sha256);
            out.push(u8::from(file.is_added));
            put_data(&mut out, member(format!("{}.loomb", file.id)));
        }
        put_u32(&mut out, manifest.skins.len());
        for skin in &manifest.skins {
            put_str(&mut out, &skin.id);
            put_str(&mut out, &skin.sha256);
            put_data(&mut out, member(names::skin_name(&skin.id)));
            put_data(&mut out, member(names::skin_signature_name(&skin.id)));
        }
        out
    })))
}

fn store_update(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    let install = Install {
        revision: integer(&mut input)?,
        signature: take(&mut input)?,
        accepted: texts(&mut input)?,
        skins: texts(&mut input)?,
        added: texts(&mut input)?,
        rejected: pairs(&mut input)?,
    };
    Some(reply(install.store(folder, input, loom_wire_bytes::inflate_raw).map(|()| vec![0])))
}

fn active(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    Some(reply(store::active(folder).map(|active| {
        let mut out = vec![0, u8::from(active.is_some())];
        if let Some((revision, signature)) = active {
            put_i64(&mut out, revision);
            put_str(&mut out, &signature);
        }
        out
    })))
}

fn load(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    let target = target(&mut input)?;
    let revision = integer(&mut input)?;
    Some(reply(store::load(folder, revision, &target, input, loom_wire_bytes::inflate_raw).map(|loaded| {
        let mut out = vec![0];
        put_files(&mut out, &loaded.served);
        put_files(&mut out, &loaded.skins);
        put_pairs(&mut out, &loaded.rejected);
        put_pairs(&mut out, &loaded.strings);
        put_u32(&mut out, loaded.fresh.len());
        for id in &loaded.fresh {
            put_str(&mut out, id);
        }
        out
    })))
}

fn remove_old(mut input: &[u8]) -> Option<Vec<u8>> {
    let folder = Path::new(take(&mut input)?);
    let revision = integer(&mut input)?;
    store::remove_old_revisions(folder, revision, input.first() == Some(&1));
    Some(vec![0])
}

fn update_store(operation: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match operation {
        0 => note_index(input),
        1 => write_opening(input),
        2 => open_update(input),
        3 => store_update(input),
        4 => active(input),
        5 => load(input),
        6 => remove_old(input),
        _ => None,
    })
}

loom_bridge::border! {
    answer telegram_screen_updates_signed_content = signed;
    answer telegram_screen_updates_index_parse = index_parse;
    answer telegram_screen_updates_sources = sources;
    answer telegram_screen_updates_store = update_store;
}

loom_bridge::border! {
    fill telegram_screen_updates_check_name = check_name;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checks_names_and_rejects_bad_inputs() {
        assert!(check_name(0, b"chat.row", &mut []));
        assert!(!check_name(0, b"components", &mut []));
        assert!(check_name(1, b"packages/A/a.loom", &mut []));
        assert!(check_name(2, b"auth.login", &mut []));
        assert!(check_name(3, b"manifest.json", &mut []));
        assert!(check_name(4, b"sources/a.loom", &mut []));
        assert!(!check_name(99, b"chat.row", &mut []));
        assert!(signed(0, b"unsigned").state == 0);
        assert!(update_store(2, b"{}").state != 0);
    }
}
