use crate::disk::{entries, json_text, remove, staging, write_atomic};
use crate::fields::{document, integer};
use crate::json::{Document, Value};
use crate::names::{MANIFEST, is_valid_screen_id, skin_name, skin_signature_name};
use crate::sources::Target;
use crate::{ArchiveKind, Error, File, MAX_MANIFEST, Manifest, archive_files};
use std::borrow::Cow;
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::fs;
use std::path::Path;

const ACTIVE: &str = "active.json";
const INDEX: &str = "index.json";
const OPENING: &str = "opening.json";
const CRASHED: &str = "crashed.json";
const ACCEPTED: &str = "accepted.json";
const MAX_RECORD: usize = 4096;
const MAX_IDS: usize = 1 << 16;
const CRASH: &str = "the app quit while it was opening";

pub type Files<'a> = BTreeMap<&'a str, Cow<'a, [u8]>>;

fn record<T>(path: &Path, limit: usize, read: impl FnOnce(Value) -> T) -> Result<T, Error> {
    let bytes = fs::read(path).map_err(|error| Error::new(format!("can't read {}: {error}", path.display())))?;
    let document: Document = document(&bytes, limit)?;
    Ok(read(document.root()))
}

fn field<'a>(root: Value<'a>, name: &str) -> Option<Value<'a>> {
    root.fields([name]).and_then(|[value]| value)
}

fn texts(value: Option<Value>) -> Vec<String> {
    let texts = value.and_then(Value::items);
    let texts = texts.and_then(|items| items.map(|item| item.text().map(String::from)).collect());
    texts.unwrap_or_default()
}

fn pairs(value: Option<Value>) -> BTreeMap<String, String> {
    let mut pairs = BTreeMap::new();
    let Some(members) = value.and_then(Value::members) else { return pairs };
    let mut seen = BTreeSet::new();
    for (key, value) in members {
        if !seen.insert(key.clone()) {
            continue;
        }
        let Some(text) = value.text() else { return BTreeMap::new() };
        pairs.insert(key.into_owned(), text.into_owned());
    }
    pairs
}

fn list<'a>(out: &mut String, texts: impl IntoIterator<Item = &'a str>) {
    out.push('[');
    for (index, text) in texts.into_iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        json_text(out, text);
    }
    out.push(']');
}

fn write(path: &Path, text: &str) {
    if path.parent().is_some_and(|folder| fs::create_dir_all(folder).is_ok()) {
        let _ = write_atomic(path, text.as_bytes());
    }
}

pub fn note_index(folder: &Path, sequence: i64) -> bool {
    let path = folder.join(INDEX);
    let kept = record(&path, MAX_RECORD, |root| integer(field(root, "sequence"), "sequence"));
    let kept = kept.and_then(|kept| kept).unwrap_or(0);
    if sequence > kept {
        write(&path, &format!("{{\"sequence\":{sequence}}}"));
    }
    sequence >= kept
}

pub fn write_opening(folder: &Path, revision: i64, ids: &[&str]) {
    let path = folder.join(OPENING);
    if ids.is_empty() {
        return remove(&path);
    }
    let mut text = String::from("{\"ids\":");
    list(&mut text, ids.iter().copied());
    let _ = write!(text, ",\"revision\":{revision}}}");
    write(&path, &text);
}

fn open_at_crash(folder: &Path, revision: i64) -> Vec<String> {
    let path = folder.join(OPENING);
    let ids = record(&path, MAX_IDS, |root| {
        let is_same = integer(field(root, "revision"), "revision").is_ok_and(|found| found == revision);
        if is_same { texts(field(root, "ids")) } else { Vec::new() }
    });
    remove(&path);
    ids.unwrap_or_default().into_iter().filter(|id| is_valid_screen_id(id)).collect()
}

pub fn active(folder: &Path) -> Result<Option<(i64, String)>, Error> {
    let path = folder.join(ACTIVE);
    if !path.exists() {
        remove(&folder.join(OPENING));
        return Ok(None);
    }
    let revision = record(&path, MAX_RECORD, |root| integer(field(root, "revision"), "revision"))??;
    let text = fs::read_to_string(folder.join(revision.to_string()).join("signature"))
        .map_err(|_| Error::new("the installed archive's signature does not verify"))?;
    Ok(Some((revision, text.trim().to_string())))
}

pub struct Loaded {
    pub served: Vec<File>,
    pub skins: Vec<File>,
    pub rejected: BTreeMap<String, String>,
    pub strings: BTreeMap<String, String>,
    pub fresh: Vec<String>,
}

pub fn load(
    folder: &Path,
    revision: i64,
    target: &Target,
    archive: &[u8],
    inflate: impl Fn(&[u8], usize) -> Option<Vec<u8>>,
) -> Result<Loaded, Error> {
    let files = archive_files(archive, ArchiveKind::Update, |name| name == MANIFEST, inflate)?;
    let manifest = files.get(MANIFEST).ok_or_else(|| Error::new("the installed archive has no manifest"))?;
    let manifest = Manifest::parse(manifest)?;
    let found = Target { flavour: &manifest.flavour, app_build: &manifest.app_build, abi: &manifest.abi };
    target.verify(found, manifest.revision, revision, "update", false)?;
    let base = folder.join(revision.to_string());
    let (accepted, added, skins, mut rejected) = record(&base.join(ACCEPTED), MAX_MANIFEST, |root| {
        let set = |name| texts(field(root, name)).into_iter().collect::<BTreeSet<_>>();
        (set("accepted"), set("added"), set("skins"), pairs(field(root, "rejected")))
    })?;
    let path = base.join(CRASHED);
    let mut crashed: BTreeSet<String> =
        record(&path, MAX_IDS, |root| texts(field(root, "ids"))).unwrap_or_default().into_iter().collect();
    let mut fresh: Vec<String> = open_at_crash(folder, revision).into_iter().filter(|id| !crashed.contains(id)).collect();
    fresh.sort();
    fresh.dedup();
    if !fresh.is_empty() {
        crashed.extend(fresh.iter().cloned());
        let mut text = String::from("{\"ids\":");
        list(&mut text, crashed.iter().map(String::as_str));
        text.push('}');
        write(&path, &text);
    }
    let mut served = Vec::new();
    for mut file in manifest.files.into_iter().filter(|file| accepted.contains(&file.id)) {
        if crashed.contains(&file.id) {
            rejected.insert(file.id, CRASH.to_string());
            continue;
        }
        file.is_added = added.contains(&file.id);
        served.push(file);
    }
    let skins = manifest.skins.into_iter().filter(|skin| skins.contains(&skin.id)).collect();
    Ok(Loaded { served, skins, rejected, strings: manifest.strings, fresh })
}

fn matches(files: &Files, name: &str, entry: &File, sha256: impl Fn(&[u8]) -> String) -> bool {
    files.get(name).is_some_and(|data| data.len() == entry.size && sha256(data) == entry.sha256)
}

pub fn open<'a>(
    target: &Target,
    revision: i64,
    archive: &'a [u8],
    inflate: impl Fn(&[u8], usize) -> Option<Vec<u8>>,
    sha256: impl Fn(&[u8]) -> String,
) -> Result<(Manifest, Files<'a>), Error> {
    let files = archive_files(archive, ArchiveKind::Update, |_| true, inflate)?;
    let manifest = files.get(MANIFEST).ok_or_else(|| Error::new("the archive has no manifest"))?;
    let manifest = Manifest::parse(manifest)?;
    let found = Target { flavour: &manifest.flavour, app_build: &manifest.app_build, abi: &manifest.abi };
    target.verify(found, manifest.revision, revision, "update", false)?;
    let screens = manifest.files.iter().map(|file| format!("{}.loomb", file.id));
    let skins = manifest.skins.iter().flat_map(|skin| [skin_name(&skin.id), skin_signature_name(&skin.id)]);
    let listed: BTreeSet<String> = screens.chain(skins).chain([MANIFEST.to_string()]).collect();
    if !listed.iter().map(String::as_str).eq(files.keys().copied()) {
        return Err(Error::new("the archive's files are not the manifest's"));
    }
    for skin in &manifest.skins {
        if !matches(&files, &skin_name(&skin.id), skin, &sha256) {
            return Err(Error::new(format!("the {} skin does not match its manifest entry", skin.id)));
        }
    }
    for file in &manifest.files {
        if !matches(&files, &format!("{}.loomb", file.id), file, &sha256) {
            return Err(Error::new(format!("{} does not match its manifest entry", file.id)));
        }
    }
    Ok((manifest, files))
}

pub struct Install<'a> {
    pub revision: i64,
    pub signature: &'a str,
    pub accepted: Vec<&'a str>,
    pub skins: Vec<&'a str>,
    pub added: Vec<&'a str>,
    pub rejected: BTreeMap<&'a str, &'a str>,
}

impl Install<'_> {
    fn record(&self) -> String {
        let mut text = String::from("{\"accepted\":");
        list(&mut text, self.accepted.iter().copied());
        text.push_str(",\"added\":");
        list(&mut text, self.added.iter().copied());
        text.push_str(",\"rejected\":{");
        for (index, (id, problem)) in self.rejected.iter().enumerate() {
            if index > 0 {
                text.push(',');
            }
            json_text(&mut text, id);
            text.push(':');
            json_text(&mut text, problem);
        }
        text.push_str("},\"skins\":");
        list(&mut text, self.skins.iter().copied());
        text.push('}');
        text
    }

    fn write(&self, folder: &Path, staging: &Path, archive: &[u8], files: &Files) -> std::io::Result<()> {
        let screens = staging.join("screens");
        fs::create_dir_all(&screens)?;
        fs::write(staging.join("archive.zip"), archive)?;
        fs::write(staging.join("signature"), self.signature)?;
        let member = |name: &str| files.get(name).map(Cow::as_ref).ok_or(std::io::ErrorKind::NotFound);
        for id in &self.accepted {
            let name = format!("{id}.loomb");
            fs::write(screens.join(&name), member(&name)?)?;
        }
        if !self.skins.is_empty() {
            let skins = staging.join("skins");
            fs::create_dir_all(&skins)?;
            for id in &self.skins {
                fs::write(skins.join(format!("{id}.tgskin")), member(&skin_name(id))?)?;
                fs::write(skins.join(format!("{id}.tgskin.sig")), member(&skin_signature_name(id))?)?;
            }
        }
        fs::write(staging.join(ACCEPTED), self.record())?;
        let target = folder.join(self.revision.to_string());
        remove(&target);
        fs::rename(staging, target)?;
        write_atomic(&folder.join(ACTIVE), format!("{{\"revision\":{}}}", self.revision).as_bytes())
    }

    pub fn store(
        &self,
        folder: &Path,
        archive: &[u8],
        inflate: impl Fn(&[u8], usize) -> Option<Vec<u8>>,
    ) -> Result<(), Error> {
        let files = archive_files(archive, ArchiveKind::Update, |_| true, inflate)?;
        let staging = staging(folder);
        self.write(folder, &staging, archive, &files).map_err(|error| {
            remove(&staging);
            Error::new(format!("can't store revision {}: {error}", self.revision))
        })
    }
}

pub fn remove_old_revisions(folder: &Path, revision: i64, keeps_staging: bool) {
    let revision = revision.to_string();
    for (name, path) in entries(folder) {
        let is_kept = [ACTIVE, INDEX, OPENING, revision.as_str()].contains(&name.as_str())
            || (keeps_staging && name.starts_with(".staging-"));
        if !is_kept {
            remove(&path);
        }
    }
}
