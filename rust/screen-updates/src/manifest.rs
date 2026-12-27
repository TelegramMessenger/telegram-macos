use crate::fields::{
    document, first_characters, flag, has_digest_length, integer, is_text, lowercase, objects, string,
};
use crate::json::Value;
use crate::names::is_valid_screen_id;
use crate::{
    Error, MAX_FILE, MAX_FILES, MAX_MANIFEST, MAX_SKIN, MAX_SKINS, MAX_SOURCE_FILES, MAX_STRING_KEY, MAX_STRING_VALUE,
    MAX_STRINGS, SOURCES_FORMAT, UPDATE_FORMAT,
};
use std::collections::{BTreeMap, HashSet};
use telegram_characters::canonical;

const FILE_FIELDS: [&str; 4] = ["id", "sha256", "size", "added"];
const COMMIT_CHARACTERS: usize = 40;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct File {
    pub id: String,
    pub sha256: String,
    pub size: usize,
    pub is_added: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Manifest {
    pub flavour: String,
    pub app_build: String,
    pub abi: String,
    pub revision: i64,
    pub files: Vec<File>,
    pub strings: BTreeMap<String, String>,
    pub skins: Vec<File>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SourcesKind {
    Baseline,
    Revision,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SourcesManifest {
    pub kind: SourcesKind,
    pub flavour: String,
    pub app_build: String,
    pub abi: String,
    pub revision: i64,
    pub commit: String,
    pub files: Vec<File>,
}

struct FileList {
    manifest: &'static str,
    noun: &'static str,
    max_size: usize,
    allows_added: bool,
}

impl FileList {
    fn parse(&self, entries: Vec<[Option<Value>; 4]>) -> Result<Vec<File>, Error> {
        let Self { manifest, noun, .. } = self;
        let files = entries.into_iter().map(|entry| self.file(entry)).collect::<Result<Vec<_>, _>>()?;
        let ids: HashSet<_> = files.iter().map(|file| &file.id).collect();
        if ids.len() != files.len() {
            return Err(Error::new(format!("{manifest} lists a {noun} twice")));
        }
        Ok(files)
    }

    fn file(&self, [id, sha256, size, added]: [Option<Value>; 4]) -> Result<File, Error> {
        let Self { manifest, noun, .. } = self;
        let id = string(id, "id")?;
        let sha256 = string(sha256, "sha256")?;
        let size = usize::try_from(integer(size, "size")?).unwrap_or(usize::MAX);
        if !is_valid_screen_id(&id) || !has_digest_length(&sha256) || !(1..=self.max_size).contains(&size) {
            return Err(Error::new(format!("{manifest} lists an invalid {noun}")));
        }
        Ok(File { id, sha256: lowercase(&sha256), size, is_added: self.allows_added && flag(added) })
    }
}

impl Manifest {
    pub fn parse(bytes: &[u8]) -> Result<Self, Error> {
        let document = document(bytes, MAX_MANIFEST)?;
        let names = ["format", "files", "flavour", "appBuild", "abi", "revision", "strings", "skins"];
        let fields = document.root().fields(names).unwrap_or_default();
        let [format, files, flavour, app_build, abi, revision, strings, skins] = fields;
        let files = objects(files, MAX_FILES, FILE_FIELDS)
            .filter(|_| is_text(format, UPDATE_FORMAT))
            .ok_or_else(|| Error::new("not a Loom update manifest"))?;
        let list = FileList { manifest: "the manifest", noun: "screen", max_size: MAX_FILE, allows_added: true };
        let files = list.parse(files)?;
        Ok(Self {
            flavour: string(flavour, "flavour")?,
            app_build: string(app_build, "appBuild")?,
            abi: string(abi, "abi")?,
            revision: integer(revision, "revision")?,
            files,
            strings: strings.map(parse_strings).transpose()?.unwrap_or_default(),
            skins: skins.map(parse_skins).transpose()?.unwrap_or_default(),
        })
    }
}

fn parse_skins(value: Value) -> Result<Vec<File>, Error> {
    let entries = objects(Some(value), MAX_SKINS, FILE_FIELDS)
        .ok_or_else(|| Error::new(format!("the manifest's skins are not a list of at most {MAX_SKINS}")))?;
    FileList { manifest: "the manifest", noun: "skin", max_size: MAX_SKIN, allows_added: false }.parse(entries)
}

fn parse_strings(value: Value) -> Result<BTreeMap<String, String>, Error> {
    let texts = distinct_texts(value)
        .ok_or_else(|| Error::new(format!("the manifest's strings are not a table of at most {MAX_STRINGS} texts")))?;
    let is_visible = |character: char| character > ' ' && character != '\u{7F}';
    let is_valid = |(key, text): (&String, &String)| {
        (1..=MAX_STRING_KEY).contains(&key.len()) && key.chars().all(is_visible) && text.len() <= MAX_STRING_VALUE
    };
    if texts.iter().all(is_valid) { Ok(texts) } else { Err(Error::new("the manifest's strings hold an invalid entry")) }
}

fn distinct_texts(value: Value) -> Option<BTreeMap<String, String>> {
    let mut texts = BTreeMap::new();
    let mut spellings = HashSet::new();
    let mut names = HashSet::new();
    for (key, value) in value.members()? {
        if !spellings.insert(key.clone()) {
            continue;
        }
        let text = value.text()?;
        let name = if key.is_ascii() { key.clone() } else { canonical(&key).into_owned().into() };
        if names.insert(name) {
            if texts.len() == MAX_STRINGS {
                return None;
            }
            texts.insert(key.into_owned(), text.into_owned());
        }
    }
    Some(texts)
}

impl SourcesManifest {
    pub fn parse(bytes: &[u8]) -> Result<Self, Error> {
        let document = document(bytes, MAX_MANIFEST)?;
        let names = ["format", "kind", "files", "flavour", "appBuild", "abi", "revision", "commit"];
        let fields = document.root().fields(names).unwrap_or_default();
        let [format, kind, files, flavour, app_build, abi, revision, commit] = fields;
        let kinds = [("baseline", SourcesKind::Baseline), ("revision", SourcesKind::Revision)];
        let kind = kinds.into_iter().find(|(name, _)| is_text(kind, name)).map(|(_, kind)| kind);
        let files = objects(files, MAX_SOURCE_FILES, FILE_FIELDS).filter(|_| is_text(format, SOURCES_FORMAT));
        let (kind, files) = kind.zip(files).ok_or_else(|| Error::new("not a Loom sources manifest"))?;
        let list =
            FileList { manifest: "the sources manifest", noun: "screen", max_size: MAX_FILE, allows_added: false };
        let files = list.parse(files)?;
        let revision = if kind == SourcesKind::Revision { integer(revision, "revision")? } else { 0 };
        let commit = commit.and_then(Value::text).unwrap_or_default();
        Ok(Self {
            kind,
            flavour: string(flavour, "flavour")?,
            app_build: string(app_build, "appBuild")?,
            abi: string(abi, "abi")?,
            revision,
            commit: first_characters(&commit, COMMIT_CHARACTERS).to_owned(),
            files,
        })
    }
}
