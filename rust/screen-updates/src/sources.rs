use crate::disk::{entries, json_text, remove, staging, write_atomic};
use crate::fields::{document, integer, is_text};
use crate::json::Value;
use crate::names::{MANIFEST, SOURCES_PREFIX};
use crate::{ArchiveKind, Error, SourcesKind, SourcesManifest, archive_files};
use std::collections::{BTreeMap, HashSet};
use std::path::Path;

const MAX_RECORD: usize = 4096;

#[derive(Clone, Copy)]
pub struct Target<'a> {
    pub flavour: &'a str,
    pub app_build: &'a str,
    pub abi: &'a str,
}

impl Target<'_> {
    pub fn verify(
        &self,
        found: Target,
        revision: i64,
        expected: i64,
        what: &str,
        is_plural: bool,
    ) -> Result<(), Error> {
        let (verb, built) = if is_plural { ("are", "were") } else { ("is", "was") };
        let Self { flavour, app_build, abi } = *self;
        if found.flavour != flavour || found.app_build != app_build {
            let (theirs, build) = (found.flavour, found.app_build);
            return Err(Error::new(format!("the {what} {verb} for {theirs} {build}, not {flavour} {app_build}")));
        }
        if found.abi != abi {
            return Err(Error::new(format!("the {what} {built} built for another Loom ABI")));
        }
        if revision != expected {
            return Err(Error::new(format!("the {what} {verb} revision {revision}, not {expected}")));
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SourceFile {
    Document,
    Companion,
}

pub fn source_file(path: &str) -> Option<SourceFile> {
    let mut parts = [""; 6];
    let mut count = 0;
    for part in path.split('/').filter(|part| !part.is_empty()) {
        *parts.get_mut(count)? = part;
        count += 1;
    }
    let (&["packages", _, "Sources", .., "Loom", name], 5 | 6) = (&parts[..count], count) else {
        return None;
    };
    if name.ends_with(".test.loom") || name.ends_with(".mock.loom") {
        None
    } else if name.ends_with(".loom") {
        Some(SourceFile::Document)
    } else {
        name.ends_with(".mock.json").then_some(SourceFile::Companion)
    }
}

pub fn source_of<'a>(binary: &str, paths: &'a [String]) -> Option<&'a str> {
    if let [only] = paths {
        return Some(only);
    }
    let parts = Path::new(binary).components().rev();
    let bundle = parts.filter_map(|part| part.as_os_str().to_str()).find(|part| part.ends_with(".bundle"));
    let package = bundle.and_then(|name| name.split('_').find(|part| !part.is_empty())).unwrap_or_default();
    let prefix = format!("packages/{package}/");
    paths.iter().find(|path| path.starts_with(&prefix)).map(String::as_str)
}

pub struct Bundled<'a> {
    pub id: &'a str,
    pub binary: &'a str,
}

pub struct Screen {
    pub id: String,
    pub path: String,
    pub sha256: String,
    pub is_match: bool,
}

pub struct Unpacked {
    pub commit: String,
    pub revision: i64,
    pub digests: Vec<(String, String)>,
    pub screens: Vec<Screen>,
}

pub struct Sources<'a> {
    pub folder: &'a Path,
    pub name: &'a str,
    pub kind: SourcesKind,
    pub revision: i64,
    pub target: Target<'a>,
    pub bundled: &'a [Bundled<'a>],
}

impl Sources<'_> {
    pub fn unpack(
        &self,
        archive: &[u8],
        inflate: impl Fn(&[u8], usize) -> Option<Vec<u8>>,
        sha256: impl Fn(&[u8]) -> String,
    ) -> Result<Unpacked, Error> {
        let files = archive_files(archive, ArchiveKind::Sources, |_| true, inflate)?;
        let manifest = files.get(MANIFEST).ok_or_else(|| Error::new("the sources have no manifest"))?;
        let manifest = SourcesManifest::parse(manifest)?;
        if manifest.kind != self.kind {
            let name = |kind| if kind == SourcesKind::Baseline { "baseline" } else { "revision" };
            let (theirs, ours) = (name(manifest.kind), name(self.kind));
            return Err(Error::new(format!("the sources are a {theirs}, not a {ours}")));
        }
        let found = Target { flavour: &manifest.flavour, app_build: &manifest.app_build, abi: &manifest.abi };
        self.target.verify(found, manifest.revision, self.revision, "sources", true)?;
        for (name, path) in entries(self.folder) {
            if name.starts_with(".staging-") {
                remove(&path);
            }
        }
        let staging = staging(self.folder);
        let target = self.folder.join(self.name);
        let mut documents: BTreeMap<&str, Vec<String>> = BTreeMap::new();
        let mut digests = Vec::new();
        let written = (|| {
            std::fs::create_dir_all(&staging)?;
            let mut folders = HashSet::new();
            for (name, data) in &files {
                let Some(path) = name.strip_prefix(SOURCES_PREFIX) else { continue };
                let (Some(file), Some((parent, last))) = (source_file(path), path.rsplit_once('/')) else {
                    continue;
                };
                if folders.insert(parent) {
                    std::fs::create_dir_all(staging.join(parent))?;
                }
                std::fs::write(staging.join(path), data)?;
                digests.push((path.to_owned(), sha256(data)));
                if file == SourceFile::Document {
                    let id = last.strip_suffix(".loom").unwrap_or(last);
                    documents.entry(id).or_default().push(path.to_owned());
                }
            }
            remove(&target);
            std::fs::rename(&staging, &target)
        })();
        if let Err(error) = written {
            remove(&staging);
            return Err(Error::new(format!("can't unpack the sources: {error}")));
        }
        let path_of = |id: &str, binary: &str| {
            documents.get(id).and_then(|paths| source_of(binary, paths)).map(String::from)
        };
        let screens = if self.kind == SourcesKind::Baseline {
            let mut recorded = BTreeMap::new();
            for file in &manifest.files {
                recorded.entry(file.id.as_str()).or_insert(file.sha256.as_str());
            }
            let screen = |bundled: &Bundled| {
                let path = path_of(bundled.id, bundled.binary)?;
                let digest = std::fs::read(bundled.binary).ok().map(|data| sha256(&data));
                let is_match = digest.is_some() && digest.as_deref() == recorded.get(bundled.id).copied();
                Some(Screen { id: bundled.id.to_owned(), path, sha256: String::new(), is_match })
            };
            self.bundled.iter().filter_map(screen).collect()
        } else {
            let binaries: BTreeMap<&str, &str> = self.bundled.iter().map(|item| (item.id, item.binary)).collect();
            let mut listed: Vec<_> = manifest.files.iter().collect();
            listed.sort_by(|one, other| one.id.cmp(&other.id));
            let screen = |file: &crate::File| {
                let path = path_of(&file.id, binaries.get(file.id.as_str())?)?;
                Some(Screen { id: file.id.clone(), path, sha256: file.sha256.clone(), is_match: false })
            };
            listed.into_iter().filter_map(screen).collect()
        };
        Ok(Unpacked { commit: manifest.commit, revision: manifest.revision, digests, screens })
    }
}

#[derive(Clone, Copy)]
pub struct Kept<'a> {
    pub archive: &'a str,
    pub record: &'a str,
}

pub struct Record {
    pub signature: String,
    pub revision: Option<i64>,
}

pub fn record_text(abi: &str, signature: &str, revision: Option<i64>) -> String {
    let mut out = String::from("{\"abi\":");
    json_text(&mut out, abi);
    if let Some(revision) = revision {
        out.push_str(&format!(",\"revision\":{revision}"));
    }
    out.push_str(",\"signature\":");
    json_text(&mut out, signature);
    out.push('}');
    out
}

pub fn read_record(bytes: &[u8], abi: &str) -> Option<Record> {
    let document = document(bytes, MAX_RECORD).ok()?;
    let [found, signature, revision] = document.root().fields(["abi", "signature", "revision"])?;
    let signature = signature.and_then(Value::text)?.into_owned();
    let revision = match revision {
        Some(value) => integer(Some(value), "revision").ok(),
        None => Some(0),
    };
    is_text(found, abi).then_some(Record { signature, revision })
}

pub fn keep(folder: &Path, files: Kept, archive: &[u8], record: &str) -> Result<(), Error> {
    write_atomic(&folder.join(files.archive), archive)
        .and_then(|()| write_atomic(&folder.join(files.record), record.as_bytes()))
        .map_err(|error| Error::new(format!("can't keep the sources: {error}")))
}
