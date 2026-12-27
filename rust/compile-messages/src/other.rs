use super::*;
use telegram_characters::is_same;

pub const SKIN: usize = 2 << 20;
const FIELDS: usize = 1 << 20;
const CHAIN: usize = 9 << 20;
const DEVELOPER: usize = 8 << 20;

#[derive(Debug, PartialEq, Eq)]
pub struct EditRequest<'a> {
    pub source: &'a [u8],
    pub fields: &'a [u8],
}

impl<'a> EditRequest<'a> {
    pub fn decode(payload: &'a [u8], maximum: usize) -> Result<Self> {
        let mut input = Reader(payload);
        let source = input.bytes(maximum).ok_or(Refusal::Malformed)?;
        let fields = input.bytes(FIELDS).ok_or(Refusal::Malformed)?;
        finish(input, Self { source, fields })
    }

    pub fn encode(&self, maximum: usize) -> Result<Vec<u8>> {
        let mut out = Writer(Vec::new());
        put(&mut out, self.source, maximum)?;
        put(&mut out, self.fields, FIELDS)?;
        Ok(out.0)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum EditReply<'a> {
    Success(&'a [u8]),
    Failure(&'a str),
}

impl<'a> EditReply<'a> {
    pub const SKIN_REPLY: usize = 16 << 20;
    pub fn decode(payload: &'a [u8], maximum: usize) -> Result<Self> {
        let mut input = Reader(payload);
        let value = if input.bool().ok_or(Refusal::Tag)? {
            Self::Success(input.bytes(maximum).ok_or(Refusal::Malformed)?)
        } else {
            Self::Failure(input.string(MESSAGE).ok_or(Refusal::Malformed)?)
        };
        finish(input, value)
    }

    pub fn encode(&self, maximum: usize) -> Result<Vec<u8>> {
        let mut out = Writer(vec![matches!(self, Self::Success(_)) as u8]);
        match self {
            Self::Success(data) => put(&mut out, data, maximum)?,
            Self::Failure(message) => put(&mut out, bounded(message).as_bytes(), MESSAGE)?,
        }
        Ok(out.0)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct SkinRequest<'a> {
    pub build: i64,
    pub source: &'a [u8],
}

impl<'a> SkinRequest<'a> {
    pub fn decode(payload: &'a [u8]) -> Result<Self> {
        let mut input = Reader(payload);
        let build = input.long().ok_or(Refusal::Truncated)?;
        let source = input.bytes(CHAIN).ok_or(Refusal::Malformed)?;
        finish(input, Self { build, source })
    }

    pub fn encode(&self) -> Result<Vec<u8>> {
        let mut out = Writer(Vec::new());
        out.long(self.build);
        put(&mut out, self.source, CHAIN)?;
        Ok(out.0)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct DeveloperCall<'a> {
    pub id: &'a str,
    pub method: &'a str,
    pub token: Option<&'a str>,
    pub params: Vec<(&'a str, &'a str)>,
}

impl<'a> DeveloperCall<'a> {
    pub const MAX_BYTES: usize = DEVELOPER + 1024;

    pub fn decode(payload: &'a [u8]) -> Result<Self> {
        let mut input = Reader(payload);
        limit(payload.len(), Self::MAX_BYTES)?;
        let id = input.string(64).ok_or(Refusal::Malformed)?;
        let method = input.string(32).ok_or(Refusal::Malformed)?;
        let token = input.optional(|r| r.string(64)).ok_or(Refusal::Malformed)?;
        let params = array(&mut input, 4, 8, |input| {
            Ok((input.string(16).ok_or(Refusal::Malformed)?, input.string(DEVELOPER).ok_or(Refusal::Malformed)?))
        })?;
        let value = finish(input, Self { id, method, token, params })?;
        value.validate()?;
        Ok(value)
    }

    fn validate(&self) -> Result<()> {
        if self.id.is_empty() {
            return Err(Refusal::EmptyId);
        }
        limit(self.params.len(), 4)?;
        for (i, (key, _)) in self.params.iter().enumerate() {
            limit(key.len(), 16)?;
            if self.params[..i].iter().any(|(other, _)| is_same(key, other)) {
                return Err(Refusal::Duplicate);
            }
        }
        Ok(())
    }

    pub fn encode(&self) -> Result<Vec<u8>> {
        self.validate()?;
        let mut out = Writer(Vec::new());
        put(&mut out, self.id.as_bytes(), 64)?;
        put(&mut out, self.method.as_bytes(), 32)?;
        put_optional(&mut out, self.token.map(str::as_bytes), 64)?;
        out.word32(self.params.len() as u32);
        for (key, value) in &self.params {
            put(&mut out, key.as_bytes(), 16)?;
            put(&mut out, value.as_bytes(), DEVELOPER)?;
            limit(out.0.len(), Self::MAX_BYTES)?;
        }
        Ok(out.0)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Operation {
    Compile = 1,
    EditSource,
    EditSkin,
    CompileSkin,
    DeveloperCall,
}

impl Operation {
    pub fn validate_request(self, input: &[u8]) -> Result<()> {
        match self {
            Self::Compile => Request::decode(input).map(drop),
            Self::EditSource => EditRequest::decode(input, SOURCE).map(drop),
            Self::EditSkin => EditRequest::decode(input, SKIN).map(drop),
            Self::CompileSkin => SkinRequest::decode(input).map(drop),
            Self::DeveloperCall if input.is_empty() => Err(Refusal::Truncated),
            Self::DeveloperCall => limit(input.len(), DEVELOPER),
        }
    }

    pub fn validate_reply(self, reply: &[u8], request: &[u8]) -> Result<()> {
        match self {
            Self::Compile => Reply::decode(reply, &Request::decode(request)?).map(drop),
            Self::EditSource | Self::EditSkin => EditReply::decode(reply, SKIN).map(drop),
            Self::CompileSkin => EditReply::decode(reply, EditReply::SKIN_REPLY).map(drop),
            Self::DeveloperCall => DeveloperCall::decode(reply).map(drop),
        }
    }
}
