use super::*;
use std::{borrow::Cow, collections::HashSet};
use telegram_characters::canonical;

const IMPORTS: usize = 256;
const PRELUDE: usize = 3 << 20;
const DOCUMENT: usize = 4 << 20;
const MAP: usize = 12 << 20;
const WARNINGS: usize = 32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Profile {
    Screen = 1,
    Plugin,
    Widget,
}

impl Profile {
    pub fn ceiling(self) -> Trust {
        match self {
            Self::Screen => Trust::App,
            Self::Plugin => Trust::User,
            Self::Widget => Trust::Untrusted,
        }
    }

    fn validate(self, trust: Trust, prelude: bool) -> Result<()> {
        if trust > self.ceiling() || (prelude && self != Self::Screen) { Err(Refusal::Profile) } else { Ok(()) }
    }

    fn source(self) -> usize {
        if self == Self::Widget { widget::SOURCE } else { SOURCE }
    }
    fn document(self) -> usize {
        if self == Self::Widget { widget::DOCUMENT } else { DOCUMENT }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Import<'a> {
    pub path: &'a str,
    pub importer: Option<&'a str>,
}

impl<'a> Import<'a> {
    fn read(input: &mut Reader<'a>) -> Result<Self> {
        Ok(Self {
            path: input.string(PATH).ok_or(Refusal::Malformed)?,
            importer: input.optional(|r| r.string(PATH)).ok_or(Refusal::Malformed)?,
        })
    }

    fn write(&self, out: &mut Writer) -> Result<()> {
        put(out, self.path.as_bytes(), PATH)?;
        put_optional(out, self.importer.map(str::as_bytes), PATH)
    }

    fn key(&self) -> (Cow<'a, str>, Option<Cow<'a, str>>) {
        (canonical(self.path), self.importer.map(canonical))
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Module<'a> {
    Source { id: &'a str, text: &'a str },
    Refused(&'a str),
}

#[derive(Debug, PartialEq, Eq)]
pub struct Request<'a> {
    pub profile: Profile,
    pub trust: Trust,
    pub reads: bool,
    pub checks: bool,
    pub source: &'a [u8],
    pub prelude: Option<&'a [u8]>,
    pub source_id: Option<&'a str>,
    pub modules: Option<Vec<(Import<'a>, Module<'a>)>>,
}

impl<'a> Request<'a> {
    pub const MAX_BYTES: usize = 24 << 20;

    pub fn decode(payload: &'a [u8]) -> Result<Self> {
        let mut input = Reader(payload);
        limit(payload.len(), Self::MAX_BYTES)?;
        let profile = match input.byte().ok_or(Refusal::Truncated)? {
            1 => Profile::Screen,
            2 => Profile::Plugin,
            3 => Profile::Widget,
            _ => return Err(Refusal::Tag),
        };
        let trust = match input.byte().ok_or(Refusal::Truncated)? {
            0 => Trust::Untrusted,
            1 => Trust::User,
            2 => Trust::App,
            _ => return Err(Refusal::Tag),
        };
        let reads = input.bool().ok_or(Refusal::Tag)?;
        let checks = input.bool().ok_or(Refusal::Tag)?;
        let source = input.bytes(profile.source()).ok_or(Refusal::Malformed)?;
        let prelude = input.optional(|r| r.bytes(PRELUDE)).ok_or(Refusal::Malformed)?;
        profile.validate(trust, prelude.is_some())?;
        let source_id = input.optional(|r| r.string(PATH)).ok_or(Refusal::Malformed)?;
        let modules = if input.bool().ok_or(Refusal::Tag)? {
            let mut keys = HashSet::new();
            Some(array(&mut input, IMPORTS, 10, |input| {
                let key = Import::read(input)?;
                let value = if input.bool().ok_or(Refusal::Tag)? {
                    Module::Source {
                        id: input.string(PATH).ok_or(Refusal::Malformed)?,
                        text: input.string(MODULE).ok_or(Refusal::Malformed)?,
                    }
                } else {
                    Module::Refused(input.string(MESSAGE).ok_or(Refusal::Malformed)?)
                };
                if !keys.insert(key.key()) {
                    return Err(Refusal::Duplicate);
                }
                Ok((key, value))
            })?)
        } else {
            None
        };
        finish(input, Self { profile, trust, reads, checks, source, prelude, source_id, modules })
    }

    pub fn encode(&self) -> Result<Vec<u8>> {
        self.profile.validate(self.trust, self.prelude.is_some())?;
        let mut out = Writer(vec![self.profile as u8, self.trust as u8, self.reads as u8, self.checks as u8]);
        put(&mut out, self.source, self.profile.source())?;
        put_optional(&mut out, self.prelude, PRELUDE)?;
        put_optional(&mut out, self.source_id.map(str::as_bytes), PATH)?;
        out.byte(self.modules.is_some() as u8);
        if let Some(entries) = &self.modules {
            limit(entries.len(), IMPORTS)?;
            out.word32(entries.len() as u32);
            let mut keys = HashSet::new();
            for (key, module) in entries {
                key.write(&mut out)?;
                if !keys.insert(key.key()) {
                    return Err(Refusal::Duplicate);
                }
                match module {
                    Module::Source { id, text } => {
                        out.byte(1);
                        put(&mut out, id.as_bytes(), PATH)?;
                        put(&mut out, text.as_bytes(), MODULE)?;
                    }
                    Module::Refused(message) => {
                        out.byte(0);
                        put(&mut out, bounded(message).as_bytes(), MESSAGE)?;
                    }
                }
                limit(out.0.len(), Self::MAX_BYTES)?;
            }
        }
        Ok(out.0)
    }

    fn imports(&self, items: &[Import]) -> Result<()> {
        let entries = self.modules.as_ref().ok_or(Refusal::Import)?;
        limit(entries.len(), IMPORTS)?;
        limit(items.len(), IMPORTS - entries.len())?;
        if items.is_empty() {
            return Err(Refusal::Import);
        }
        let mut known = HashSet::new();
        let mut ids = HashSet::from([self.source_id.map(canonical)]);
        for (key, module) in entries {
            known.insert(key.key());
            if let Module::Source { id, .. } = module {
                ids.insert(Some(canonical(id)));
            }
        }
        for item in items {
            limit(item.path.len(), PATH)?;
            limit(item.importer.map_or(0, str::len), PATH)?;
            let key = item.key();
            if !ids.contains(&key.1) || !known.insert(key) {
                return Err(Refusal::Import);
            }
        }
        Ok(())
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Reply<'a> {
    Compiled { document: &'a [u8], source_map: &'a [u8], warnings: Vec<Diagnostic<'a>> },
    Failed(Diagnostic<'a>),
    Imports(Vec<Import<'a>>),
}

impl<'a> Reply<'a> {
    pub const MAX_BYTES: usize = DOCUMENT + MAP + (1 << 20);

    pub fn decode(payload: &'a [u8], request: &Request) -> Result<Self> {
        let mut input = Reader(payload);
        limit(payload.len(), Self::MAX_BYTES)?;
        let value = match input.byte().ok_or(Refusal::Truncated)? {
            1 => Self::Compiled {
                document: input.bytes(request.profile.document()).ok_or(Refusal::Malformed)?,
                source_map: input.bytes(MAP).ok_or(Refusal::Malformed)?,
                warnings: array(&mut input, WARNINGS, 18, Diagnostic::read)?,
            },
            2 => Self::Failed(Diagnostic::read(&mut input)?),
            3 => {
                let items = array(&mut input, IMPORTS, 5, Import::read)?;
                request.imports(&items)?;
                Self::Imports(items)
            }
            _ => return Err(Refusal::Tag),
        };
        finish(input, value)
    }

    pub fn encode(&self, request: &Request) -> Result<Vec<u8>> {
        let mut out = Writer(Vec::new());
        match self {
            Self::Compiled { document, source_map, warnings } => {
                limit(warnings.len(), WARNINGS)?;
                out.byte(1);
                put(&mut out, document, request.profile.document())?;
                put(&mut out, source_map, MAP)?;
                out.word32(warnings.len() as u32);
                for warning in warnings {
                    warning.write(&mut out)?;
                }
            }
            Self::Failed(row) => {
                out.byte(2);
                row.write(&mut out)?;
            }
            Self::Imports(items) => {
                request.imports(items)?;
                out.byte(3);
                out.word32(items.len() as u32);
                for item in items {
                    item.write(&mut out)?;
                }
            }
        }
        limit(out.0.len(), Self::MAX_BYTES)?;
        Ok(out.0)
    }
}
