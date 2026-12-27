use crate::fields::{document, flag, has_digest_length, integer, is_text, lowercase, objects, string};
use crate::json::Value;
use crate::signed::{Signature, decode_signature, signed_content};
use crate::{Error, INDEX_FORMAT, MAX_ARCHIVE, MAX_BUILDS, MAX_INDEX};
use telegram_characters::is_same;

const SIGNED_FIELDS: [&str; 4] = ["message", "size", "sha256", "signature"];

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SignedFile {
    pub message: i32,
    pub size: usize,
    pub sha256: String,
    pub signature: Signature,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Sources {
    pub revision: i64,
    pub file: SignedFile,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Update {
    pub revision: i64,
    pub file: SignedFile,
    pub is_revert: bool,
    pub sources: Option<Sources>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Build {
    pub flavour: String,
    pub app_build: String,
    pub abi: String,
    pub update: Option<Update>,
    pub baseline: Option<SignedFile>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Index {
    pub sequence: i64,
    pub builds: Vec<Build>,
}

impl SignedFile {
    fn parse(entry: Value, what: &str) -> Result<Self, Error> {
        let [message, size, sha256, signature] = entry.fields(SIGNED_FIELDS).unwrap_or_default();
        let message = integer(message, "message")?;
        let size = integer(size, "size")?;
        let sha256 = string(sha256, "sha256")?;
        let signature = string(signature, "signature")?;
        let file = || {
            Some(Self {
                message: i32::try_from(message).ok().filter(|message| *message > 0)?,
                size: usize::try_from(size).ok().filter(|size| (1..=MAX_ARCHIVE).contains(size))?,
                sha256: has_digest_length(&sha256).then(|| lowercase(&sha256))?,
                signature: decode_signature(&signature)?,
            })
        };
        file().ok_or_else(|| Error::new(format!("{what} entry is malformed")))
    }
}

impl Sources {
    fn parse(entry: Value) -> Result<Self, Error> {
        let file = SignedFile::parse(entry, "a sources")?;
        let [revision] = entry.fields(["revision"]).unwrap_or_default();
        Ok(Self { revision: integer(revision, "revision")?, file })
    }
}

impl Update {
    fn parse(entry: Value) -> Result<Self, Error> {
        let file = SignedFile::parse(entry, "an update")?;
        let [revision, revert, sources] = entry.fields(["revision", "revert", "sources"]).unwrap_or_default();
        let revision = integer(revision, "revision")?;
        let is_revert = flag(revert);
        let sources = sources.filter(|_| !is_revert).and_then(|entry| Sources::parse(entry).ok());
        Ok(Self { revision, file, is_revert, sources: sources.filter(|sources| sources.revision == revision) })
    }
}

impl Build {
    fn parse([flavour, app_build, abi, update, baseline]: [Option<Value>; 5]) -> Result<Self, Error> {
        let is_object = |value: &Value| value.members().is_some();
        let update = update.filter(is_object).map(Update::parse).transpose()?;
        let baseline = baseline.and_then(|entry| SignedFile::parse(entry, "a baseline").ok());
        Ok(Self {
            flavour: string(flavour, "flavour")?,
            app_build: string(app_build, "appBuild")?,
            abi: string(abi, "abi")?,
            update,
            baseline,
        })
    }
}

impl Index {
    pub fn parse(
        signed: &[u8],
        verify: impl FnOnce(&[u8], &Signature) -> bool,
        expected_flavour: Option<&str>,
    ) -> Result<Self, Error> {
        let (content, signature) = signed_content(signed)?;
        if !verify(content, &signature) {
            return Err(Error::new("the index signature does not verify"));
        }
        let document = document(content, MAX_INDEX)?;
        let fields = document.root().fields(["format", "builds", "flavour", "sequence"]);
        let [format, builds, flavour, sequence] = fields.unwrap_or_default();
        let builds = objects(builds, MAX_BUILDS, ["flavour", "appBuild", "abi", "update", "baseline"])
            .filter(|_| is_text(format, INDEX_FORMAT))
            .ok_or_else(|| Error::new("not a Loom update index"))?;
        let index = Self {
            sequence: if sequence.is_none() { 0 } else { integer(sequence, "sequence")? },
            builds: builds.into_iter().map(Build::parse).collect::<Result<_, _>>()?,
        };
        if let Some(expected) = expected_flavour {
            let flavour = flavour.and_then(Value::text);
            index.check_flavour(expected, flavour.as_deref(), sequence.is_some())?;
        }
        Ok(index)
    }

    fn check_flavour(&self, expected: &str, flavour: Option<&str>, has_sequence: bool) -> Result<(), Error> {
        let Some(flavour) = flavour else {
            return Err(Error::new(format!("the index names no flavour, so it is not {expected}'s")));
        };
        if !is_same(flavour, expected) {
            return Err(Error::new(format!("the index is {flavour}'s, not {expected}'s")));
        }
        if !has_sequence {
            return Err(Error::new(format!("the {expected} index has no sequence")));
        }
        match self.builds.iter().find(|build| !is_same(&build.flavour, expected)) {
            Some(stray) => Err(Error::new(format!("the {expected} index lists a {} build", stray.flavour))),
            None => Ok(()),
        }
    }

    pub fn build(&self, flavour: &str, app_build: &str) -> Option<&Build> {
        self.builds.iter().find(|build| is_same(&build.flavour, flavour) && is_same(&build.app_build, app_build))
    }

    pub fn matching_build(&self, flavour: &str, app_build: &str, abi: &str) -> Option<&Build> {
        self.build(flavour, app_build).filter(|build| is_same(&build.abi, abi))
    }
}
