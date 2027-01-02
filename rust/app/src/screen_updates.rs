use loom_bridge::{LoomBridgeAnswer, bytes};
use loom_compiler::changes::record::sha256_hex;
use std::collections::HashSet;
use std::path::Path;
use telegram_screen_updates::sources::{Bundled, Kept, Sources, Target, keep, read_record, record_text};
use telegram_screen_updates::{
    ArchiveKind, Error, File, Index, Manifest, SignedFile, SourcesKind, archive_files, archive_names, disk,
    names, signed_content,
};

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

fn manifest_parse(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match Manifest::parse(input) {
        Ok(manifest) => {
            let mut out = Vec::with_capacity(128 + manifest.files.len() * 96);
            out.push(0);
            put_str(&mut out, &manifest.flavour);
            put_str(&mut out, &manifest.app_build);
            put_str(&mut out, &manifest.abi);
            put_i64(&mut out, manifest.revision);
            put_files(&mut out, &manifest.files);
            put_u32(&mut out, manifest.strings.len());
            for (key, value) in &manifest.strings {
                put_str(&mut out, key);
                put_str(&mut out, value);
            }
            put_files(&mut out, &manifest.skins);
            Some(out)
        }
        Err(error) => Some(put_error(&error.to_string())),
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
    let target = Target { flavour: take(&mut input)?, app_build: take(&mut input)?, abi: take(&mut input)? };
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

fn archive_kind(id: u64) -> Option<ArchiveKind> {
    match id {
        0 => Some(ArchiveKind::Update),
        1 => Some(ArchiveKind::Sources),
        _ => None,
    }
}

fn archive_names_border(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kind = archive_kind(id)?;
        match archive_names(input, kind) {
            Ok(list) => {
                let mut out = Vec::with_capacity(5 + list.iter().map(|s| 4 + s.len()).sum::<usize>());
                out.push(0);
                put_u32(&mut out, list.len());
                for name in list {
                    put_str(&mut out, name);
                }
                Some(out)
            }
            Err(error) => Some(put_error(&error.to_string())),
        }
    })
}

fn archive_files_border(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kind = archive_kind(id)?;
        let (&has_only, mut rest) = input.split_first()?;
        let (count_bytes, after) = rest.split_first_chunk::<4>()?;
        let only_count = u32::from_le_bytes(*count_bytes) as usize;
        rest = after;
        let only = if has_only != 0 {
            let mut set = HashSet::with_capacity(only_count.min(1024));
            for _ in 0..only_count {
                let (len_bytes, after) = rest.split_first_chunk::<4>()?;
                let len = u32::from_le_bytes(*len_bytes) as usize;
                let (name_bytes, next) = after.split_at_checked(len)?;
                set.insert(std::str::from_utf8(name_bytes).ok()?);
                rest = next;
            }
            Some(set)
        } else {
            None
        };
        match archive_files(
            rest,
            kind,
            |name| only.as_ref().is_none_or(|set| set.contains(name)),
            |compressed, expected| loom_wire_bytes::inflate_raw(compressed, expected),
        ) {
            Ok(files) => {
                let total: usize = files.iter().map(|(k, v)| 8 + k.len() + v.len()).sum();
                let mut out = Vec::with_capacity(5 + total);
                out.push(0);
                put_u32(&mut out, files.len());
                for (name, data) in files {
                    put_str(&mut out, name);
                    put_u32(&mut out, data.len());
                    out.extend_from_slice(&data);
                }
                Some(out)
            }
            Err(error) => Some(put_error(&error.to_string())),
        }
    })
}

loom_bridge::border! {
    answer telegram_screen_updates_signed_content = signed;
    answer telegram_screen_updates_index_parse = index_parse;
    answer telegram_screen_updates_manifest_parse = manifest_parse;
    answer telegram_screen_updates_sources = sources;
    answer telegram_screen_updates_archive_names = archive_names_border;
    answer telegram_screen_updates_archive_files = archive_files_border;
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
        assert!(manifest_parse(0, b"{}").state == 0);
    }
}
