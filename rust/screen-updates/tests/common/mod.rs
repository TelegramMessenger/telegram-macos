#![allow(dead_code)]

pub mod cases;

use std::fmt::Write;
use telegram_screen_updates::json::{Document, Value};
use telegram_screen_updates::{
    ArchiveKind, Error, File, Index, Manifest, SignedFile, SourcesKind, SourcesManifest, archive_files, archive_names,
    names, signed_content,
};
use telegram_zip_archive::crc32;

pub fn answer(kind: u8, input: &[u8]) -> String {
    let mut answer = Answer("=".to_owned());
    match answer.read(kind, input) {
        Ok(()) => answer.0,
        Err(error) => format!("!{error}"),
    }
}

pub fn summary(mut answer: impl FnMut(u8, &[u8]) -> Vec<u8>) -> String {
    let mut lines = String::new();
    for (name, cases) in cases::groups() {
        let (mut accepted, mut checksum) = (0, 0);
        for (kind, input) in &cases {
            let answer = answer(*kind, input);
            accepted += usize::from(answer.starts_with(b"="));
            checksum = crc32(checksum, &(answer.len() as u32).to_le_bytes());
            checksum = crc32(checksum, &answer);
        }
        writeln!(lines, "{name}: {accepted} of {}, {checksum:08x}", cases.len()).unwrap();
    }
    lines
}

struct Answer(String);

impl Answer {
    fn text(&mut self, text: &str) {
        write!(self.0, "{}:{text}", text.len()).unwrap();
    }

    fn texts(&mut self, texts: [&str; 3]) {
        texts.into_iter().for_each(|text| self.text(text));
    }

    fn number(&mut self, number: impl std::fmt::Display) {
        write!(self.0, "{number};").unwrap();
    }

    fn flag(&mut self, flag: bool) {
        self.0.push(if flag { 'y' } else { 'n' });
    }

    fn bytes(&mut self, bytes: &[u8]) {
        let letters = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut text = String::new();
        for group in bytes.chunks(3) {
            let bits = (0..3).fold(0, |bits, place| bits << 8 | u32::from(*group.get(place).unwrap_or(&0)));
            for place in 0..4 {
                let letter = char::from(letters[(bits >> (18 - 6 * place)) as usize & 63]);
                text.push(if place > group.len() { '=' } else { letter });
            }
        }
        self.text(&text);
    }

    fn signed(&mut self, file: &SignedFile) {
        self.number(file.message);
        self.number(file.size);
        self.text(&file.sha256);
        self.bytes(&file.signature);
    }

    fn files(&mut self, files: &[File]) {
        self.number(files.len());
        for file in files {
            self.text(&file.id);
            self.text(&file.sha256);
            self.number(file.size);
            self.flag(file.is_added);
        }
    }

    fn value(&mut self, value: Value) {
        if let Some(items) = value.items() {
            self.0.push('[');
            items.for_each(|item| self.value(item));
            self.0.push(']');
        } else if let Some(members) = value.members() {
            let mut sorted: Vec<_> = members.collect();
            sorted.sort_by(|(left, _), (right, _)| left.cmp(right));
            sorted.dedup_by(|(second, _), (first, _)| second == first);
            self.0.push('{');
            for (key, value) in sorted {
                self.text(&key);
                self.value(value);
            }
            self.0.push('}');
        } else if let Some(text) = value.text() {
            self.text(&text);
        } else if let Some(flag) = value.flag() {
            self.flag(flag);
        } else if let Some(number) = value.number() {
            write!(self.0, "#{:x};", number.to_bits()).unwrap();
        } else {
            self.0.push('0');
        }
    }

    fn read(&mut self, kind: u8, input: &[u8]) -> Result<(), Error> {
        let archive = if kind.is_ascii_uppercase() { ArchiveKind::Update } else { ArchiveKind::Sources };
        match kind {
            b'I' => {
                let (flavour, document) = input[1..].split_at(usize::from(input[0]));
                let flavour = String::from_utf8_lossy(flavour);
                let expected = Some(&*flavour).filter(|flavour| !flavour.is_empty());
                let index = Index::parse(document, |_, signature| signature[0] != 0, expected)?;
                self.number(index.sequence);
                self.number(index.builds.len());
                for build in &index.builds {
                    self.texts([&build.flavour, &build.app_build, &build.abi]);
                    self.flag(build.update.is_some());
                    if let Some(update) = &build.update {
                        self.number(update.revision);
                        self.flag(update.is_revert);
                        self.signed(&update.file);
                        self.flag(update.sources.is_some());
                        if let Some(sources) = &update.sources {
                            self.number(sources.revision);
                            self.signed(&sources.file);
                        }
                    }
                    self.flag(build.baseline.is_some());
                    build.baseline.iter().for_each(|file| self.signed(file));
                    self.flag(index.matching_build(&build.flavour, &build.app_build, &build.abi).is_some());
                }
            }
            b'S' => {
                let (content, signature) = signed_content(input)?;
                self.bytes(content);
                self.bytes(&signature);
            }
            b'U' => {
                let manifest = Manifest::parse(input)?;
                self.texts([&manifest.flavour, &manifest.app_build, &manifest.abi]);
                self.number(manifest.revision);
                self.files(&manifest.files);
                self.files(&manifest.skins);
                self.number(manifest.strings.len());
                self.0.push('{');
                for (key, text) in &manifest.strings {
                    self.text(key);
                    self.text(text);
                }
                self.0.push('}');
            }
            b'O' => {
                let manifest = SourcesManifest::parse(input)?;
                self.text(if manifest.kind == SourcesKind::Baseline { "baseline" } else { "revision" });
                self.texts([&manifest.flavour, &manifest.app_build, &manifest.abi]);
                self.number(manifest.revision);
                self.text(&manifest.commit);
                self.files(&manifest.files);
            }
            b'N' | b'n' => archive_names(input, archive)?.into_iter().for_each(|name| self.text(name)),
            b'F' | b'f' | b'M' => {
                let wants = |name: &str| kind != b'M' || name == names::MANIFEST;
                let files = archive_files(input, archive, wants, stored_blocks)?;
                for (name, content) in files {
                    self.text(name);
                    self.number(content.len());
                    self.number(crc32(0, &content));
                }
            }
            b'P' => {
                let text = String::from_utf8_lossy(input);
                self.flag(names::is_valid_screen_id(&text));
                self.flag(names::is_safe_source_path(&text));
                self.flag(names::is_protected(&text));
                self.flag(ArchiveKind::Update.allows(&text));
                self.flag(ArchiveKind::Sources.allows(&text));
                self.text(&names::index_name(&text));
                self.text(&names::index_tag(&text));
                self.text(&names::skin_name(&text));
                self.text(&names::skin_signature_name(&text));
            }
            _ => match Document::read(input) {
                Some(document) => self.value(document.root()),
                None => self.0 = "!no".to_owned(),
            },
        }
        Ok(())
    }
}

fn stored_blocks(mut input: &[u8], limit: usize) -> Option<Vec<u8>> {
    let mut output = Vec::new();
    loop {
        let [head, low, high, not_low, not_high, rest @ ..] = input else { return None };
        let size = usize::from(u16::from_le_bytes([*low, *high]));
        if head & 6 != 0 || [!low, !high] != [*not_low, *not_high] || size > rest.len() || output.len() + size > limit {
            return None;
        }
        output.extend_from_slice(&rest[..size]);
        input = &rest[size..];
        if head & 1 == 1 {
            return input.is_empty().then_some(output);
        }
    }
}
