use crate::bytes::{Reader, Writer};
use crate::limits::{CONTACT_FIELDS, CONTACT_FIELDS_OF_A_KIND, CONTACT_REPLY_BYTES, CONTACT_UNITS};
use crate::units::{is_within, units};
use std::borrow::Cow;
use telegram_characters::is_same;

const MAGIC: &[u8; 8] = b"DOCCARD\x01";
const NAMES: usize = 7;
const NAME_BYTES: usize = 4096;
const VALUE_BYTES: usize = 8192;
const LABEL_BYTES: usize = 512;
const NAME_UNITS: usize = 1024;
const VALUE_UNITS: usize = 2048;
const LABEL_UNITS: usize = 128;
const TAKEN_IDENTIFIERS: [&str; 3] = ["job_company", "job_title", "birthday"];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldKind {
    Phone,
    Email,
    Link,
    Address,
    Profile,
    Messenger,
}

impl FieldKind {
    pub const ALL: [Self; 6] = [Self::Phone, Self::Email, Self::Link, Self::Address, Self::Profile, Self::Messenger];

    pub(crate) fn identifier(self) -> &'static str {
        match self {
            Self::Phone => "phone",
            Self::Email => "email",
            Self::Link => "url",
            Self::Address => "postal",
            Self::Profile => "social",
            Self::Messenger => "im",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Field<'a> {
    pub kind: FieldKind,
    pub label: Option<Cow<'a, str>>,
    pub value: Cow<'a, str>,
    pub identifier: Cow<'a, str>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Birthday {
    pub era: Option<u32>,
    pub year: Option<u32>,
    pub month: Option<u32>,
    pub day: Option<u32>,
}

impl Birthday {
    fn is_valid(&self) -> bool {
        self.era.is_none_or(|era| era <= 1)
            && self.year.is_none_or(|year| (1..=10_000).contains(&year))
            && self.month.is_none_or(|month| (1..=12).contains(&month))
            && self.day.is_none_or(|day| (1..=31).contains(&day))
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Contact<'a> {
    pub given_name: Cow<'a, str>,
    pub family_name: Cow<'a, str>,
    pub middle_name: Cow<'a, str>,
    pub name_prefix: Cow<'a, str>,
    pub name_suffix: Cow<'a, str>,
    pub organization: Cow<'a, str>,
    pub job_title: Cow<'a, str>,
    pub birthday: Option<Birthday>,
    pub fields: Vec<Field<'a>>,
}

fn owned(text: Cow<str>) -> Cow<'static, str> {
    text.into_owned().into()
}

impl<'a> Contact<'a> {
    pub fn into_owned(self) -> Contact<'static> {
        let fields = self.fields.into_iter().map(|field| Field {
            kind: field.kind,
            label: field.label.map(owned),
            value: owned(field.value),
            identifier: owned(field.identifier),
        });
        Contact {
            given_name: owned(self.given_name),
            family_name: owned(self.family_name),
            middle_name: owned(self.middle_name),
            name_prefix: owned(self.name_prefix),
            name_suffix: owned(self.name_suffix),
            organization: owned(self.organization),
            job_title: owned(self.job_title),
            birthday: self.birthday,
            fields: fields.collect(),
        }
    }

    pub(crate) fn set_names(&mut self, names: [Cow<'a, str>; 5]) {
        [self.name_prefix, self.given_name, self.middle_name, self.family_name, self.name_suffix] = names;
    }

    fn names(&self) -> [&str; NAMES] {
        [
            &self.given_name,
            &self.family_name,
            &self.middle_name,
            &self.name_prefix,
            &self.name_suffix,
            &self.organization,
            &self.job_title,
        ]
    }

    pub fn is_valid(&self) -> bool {
        let mut total = self.names().into_iter().map(units).sum::<usize>();
        let mut identifiers = Vec::from(TAKEN_IDENTIFIERS);
        self.fields.len() <= CONTACT_FIELDS
            && self.names().into_iter().all(|name| is_within(name, NAME_UNITS))
            && self.birthday.is_none_or(|birthday| birthday.is_valid())
            && FieldKind::ALL.into_iter().all(|kind| self.of_kind(kind).count() <= CONTACT_FIELDS_OF_A_KIND)
            && self.fields.iter().all(|field| {
                let label = field.label.as_deref().unwrap_or_default();
                let is_new = !identifiers.iter().any(|identifier| is_same(identifier, &field.identifier));
                identifiers.push(&field.identifier);
                total += units(label) + units(&field.value) + units(&field.identifier);
                is_new
                    && !field.identifier.is_empty()
                    && is_within(&field.identifier, LABEL_UNITS)
                    && is_within(label, LABEL_UNITS)
                    && is_within(&field.value, VALUE_UNITS)
                    && total <= CONTACT_UNITS
            })
    }

    pub fn of_kind(&self, kind: FieldKind) -> impl Iterator<Item = &Field<'a>> {
        self.fields.iter().filter(move |field| field.kind == kind)
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, MAGIC, CONTACT_REPLY_BYTES)?;
        let mut contact = Self::default();
        for name in [
            &mut contact.given_name,
            &mut contact.family_name,
            &mut contact.middle_name,
            &mut contact.name_prefix,
            &mut contact.name_suffix,
            &mut contact.organization,
            &mut contact.job_title,
        ] {
            *name = reader.string(NAME_BYTES)?.into();
        }
        if reader.flag()? {
            let mut part = || reader.integer().map(|part| part.checked_sub(1));
            contact.birthday = Some(Birthday { era: part()?, year: part()?, month: part()?, day: part()? });
        }
        let count = reader.integer()? as usize;
        if count > CONTACT_FIELDS {
            return None;
        }
        for _ in 0..count {
            contact.fields.push(Field {
                kind: *FieldKind::ALL.get(reader.integer()? as usize)?,
                label: reader.optional_string(LABEL_BYTES)?.map(Cow::from),
                value: reader.string(VALUE_BYTES)?.into(),
                identifier: reader.string(LABEL_BYTES)?.into(),
            });
        }
        reader.close(contact).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut writer = Writer::new(MAGIC, 0);
        self.names().into_iter().for_each(|name| writer.string(name));
        writer.flag(self.birthday.is_some());
        if let Some(Birthday { era, year, month, day }) = self.birthday {
            [era, year, month, day].iter().for_each(|part| writer.integer(part.map_or(0, |part| part + 1)));
        }
        writer.integer(self.fields.len() as u32);
        for field in &self.fields {
            writer.integer(field.kind as u32);
            writer.optional_string(field.label.as_deref());
            writer.string(&field.value);
            writer.string(&field.identifier);
        }
        writer.finish(CONTACT_REPLY_BYTES)
    }
}
