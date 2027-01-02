mod birthday;
mod labels;
mod lines;
mod names;
mod property;

use crate::contact::{Contact, Field, FieldKind};
use crate::json::utf16;
use crate::limits::{CONTACT_BYTES, CONTACT_CARDS, CONTACT_FIELDS, CONTACT_FIELDS_OF_A_KIND, PHONE_UNITS};
use crate::signs::{Skip, each, is, parts, split, trimmed, unescaped, upper};
use crate::units::is_within;
use birthday::birthday;
use lines::{Lines, is_blank, is_boundary};
use property::Property;
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::canonical;

const BEGIN: &str = "BEGIN:VCARD";
const END: &str = "END:VCARD";
const OLD_VERSION: &str = "3.0";

fn joined(bytes: &[u8]) -> Vec<u8> {
    let mut result = Vec::with_capacity(bytes.len());
    for &byte in bytes {
        while byte & 0xC0 == 0x80 && (result.ends_with(b"\r\n ") || result.ends_with(b"\r\n\t")) {
            result.truncate(result.len() - 3);
        }
        result.push(byte);
    }
    result
}

fn text(bytes: &[u8]) -> Option<Cow<'_, str>> {
    match *bytes {
        _ if bytes.len() > CONTACT_BYTES => return None,
        [0xEF, 0xBB, 0xBF, ..] => return None,
        [0xFF, 0xFE, ref rest @ ..] => return utf16(rest, u16::from_le_bytes).map(Cow::Owned),
        [0xFE, 0xFF, ref rest @ ..] => return utf16(rest, u16::from_be_bytes).map(Cow::Owned),
        [0, second, _, _, ..] if second != 0 => return utf16(bytes, u16::from_be_bytes).map(Cow::Owned),
        [first, 0, _, _, ..] if first != 0 => return utf16(bytes, u16::from_le_bytes).map(Cow::Owned),
        _ => {}
    }
    if let Ok(text) = str::from_utf8(bytes) {
        return Some(text.into());
    }
    let text = String::from_utf8(joined(bytes)).ok()?;
    Some(Cow::Owned(text.strip_prefix('\u{FEFF}').map(String::from).unwrap_or(text)))
}

struct Cards<'a> {
    lines: Lines<'a>,
    is_broken: bool,
}

impl<'a> Cards<'a> {
    fn new(text: &'a str) -> Self {
        Self { lines: Lines::new(text), is_broken: false }
    }

    fn body(&mut self) -> Option<Vec<Cow<'a, str>>> {
        let (mut body, mut depth, mut is_nested) = (Vec::new(), 1, false);
        loop {
            let line = self.lines.next()?;
            if is_boundary(&line, BEGIN) {
                (depth, is_nested) = (depth + 1, true);
                body.clear();
            } else if is_boundary(&line, END) {
                depth -= 1;
                if depth == 0 {
                    return Some(body);
                }
            } else if !is_nested || depth > 1 {
                body.push(line);
            }
        }
    }
}

impl<'a> Iterator for Cards<'a> {
    type Item = Vec<Cow<'a, str>>;

    fn next(&mut self) -> Option<Vec<Cow<'a, str>>> {
        let start = self.lines.find(|line| !is_blank(line)).filter(|_| !self.is_broken)?;
        let body = if is_boundary(&start, BEGIN) { self.body() } else { None };
        self.is_broken = body.is_none();
        body
    }
}

fn is_about_others(property: &Property) -> bool {
    property.name == "VERSION" || property.name == "X-ABLABEL" && property.group.is_some()
}

fn holds_a_property(body: &[Cow<str>]) -> bool {
    body.iter().filter_map(|line| Property::read(line)).any(|property| !is_about_others(&property))
}

fn read<'a>(body: &[Cow<'a, str>]) -> Option<Contact<'a>> {
    let lines = body.iter().map(|line| if let Cow::Borrowed(line) = line { Some(*line) } else { None });
    match lines.collect::<Option<Vec<_>>>() {
        Some(lines) => read_lines(&lines),
        None => read_lines(&body.iter().map(|line| &**line).collect::<Vec<_>>()).map(Contact::into_owned),
    }
}

struct Reading<'a> {
    contact: Contact<'a>,
    labels: HashMap<Cow<'a, str>, Cow<'a, str>>,
    ranked: Vec<(u32, Field<'a>)>,
    counts: [usize; FieldKind::ALL.len()],
    messengers: HashMap<String, usize>,
    formatted_name: Option<Cow<'a, str>>,
    has_a_name: bool,
    is_a_company: bool,
    is_v21: bool,
}

fn group_key(group: &str) -> Cow<'_, str> {
    let mut key = canonical(group);
    if key.bytes().any(|byte| byte.is_ascii_uppercase()) {
        key.to_mut().make_ascii_lowercase();
    }
    key
}

fn read_lines<'a>(lines: &[&'a str]) -> Option<Contact<'a>> {
    let mut version = OLD_VERSION;
    let (mut properties, mut labels) = (Vec::with_capacity(lines.len()), HashMap::new());
    for property in lines.iter().filter_map(|line| Property::read(line)) {
        match (&*property.name, property.group) {
            ("VERSION", _) => version = property.value,
            ("X-ABLABEL", Some(group)) => {
                labels.insert(group_key(group), each(property.decoded(version), unescaped));
            }
            _ => properties.push(property),
        }
    }
    if properties.is_empty() {
        return None;
    }
    let mut reading = Reading {
        contact: Contact::default(),
        labels,
        ranked: Vec::new(),
        counts: [0; FieldKind::ALL.len()],
        messengers: HashMap::new(),
        formatted_name: None,
        has_a_name: false,
        is_a_company: false,
        is_v21: version == "2.1",
    };
    properties.iter().for_each(|property| reading.add(property, version));
    Some(reading.finish())
}

fn without_scheme(number: &str) -> &str {
    match number.split_at_checked(4) {
        Some((scheme, rest)) if scheme.eq_ignore_ascii_case("tel:") => rest,
        _ => number,
    }
}

fn split_up<const COUNT: usize>(text: Cow<'_, str>) -> [Cow<'_, str>; COUNT] {
    parts(text, |text| {
        let mut values = split(text, b';', Skip::Escaped);
        std::array::from_fn(|_| each(values.next().map_or("".into(), unescaped), |part| trimmed(part).into()))
    })
}

impl<'a> Reading<'a> {
    fn add(&mut self, property: &Property<'a>, version: &str) {
        let decoded = || property.decoded(version);
        let value = || each(decoded(), unescaped);
        let trimmed_value = || each(value(), |value| trimmed(value).into());
        match &*property.name {
            "N" => {
                let names = property.encoded_parts(version, false).unwrap_or_else(|| split_up(decoded()));
                if names.iter().any(|name| !name.is_empty()) {
                    let [family, given, middle, prefix, suffix] = names;
                    self.contact.set_names([prefix, given, middle, family, suffix]);
                    self.has_a_name = true;
                }
            }
            "FN" => self.formatted_name = Some(value()),
            "ORG" => {
                let [organization, ..] = property.encoded_parts::<4>(version, true).unwrap_or_else(|| split_up(decoded()));
                self.contact.organization = organization;
            }
            "TITLE" => {
                self.contact.job_title = property.encoded_parts(version, false).map_or_else(trimmed_value, |[title]| title);
            }
            "BDAY" => {
                let date = birthday(&value(), property);
                if date.is_some() || property.parameter("ALTID").is_none() {
                    self.contact.birthday = date;
                }
            }
            "X-ABSHOWAS" => self.is_a_company = upper(&value()) == "COMPANY",
            "TEL" => {
                let mut number = trimmed_value();
                if property.parameter("VALUE").is_some_and(|kind| is(kind, "URI")) {
                    number = each(number, |value| without_scheme(value).into());
                }
                self.push_filled(FieldKind::Phone, property, number, labels::of_a_phone);
            }
            "EMAIL" => self.push_filled(FieldKind::Email, property, trimmed_value(), labels::of_an_address),
            "URL" | "CALURI" | "CALADRURI" | "FBURL" | "X-EVOLUTION-BLOG-URL" | "X-EVOLUTION-VIDEO-URL" => {
                let link = trimmed_value();
                let show = if property.name == "URL" {
                    split(&link, b';', Skip::Nothing).next() != Some("")
                } else {
                    link.starts_with(['h', 'H']) && crate::is_safe_link(&link)
                };
                if show {
                    self.push_filled(FieldKind::Link, property, link, labels::of_an_address);
                }
            }
            "ADR" => {
                let [box_number, extension, street, city, region, postcode, country] =
                    property.encoded_parts(version, false).unwrap_or_else(|| split_up(decoded()));
                let lines: Vec<_> = [box_number, street, extension, city, region, postcode, country]
                    .into_iter()
                    .filter(|line| !line.is_empty())
                    .collect();
                self.push_filled(FieldKind::Address, property, lines.join("\n").into(), labels::of_a_place);
            }
            "X-SOCIALPROFILE" | "SOCIALPROFILE" => {
                let (service, value) = labels::profile(value(), property);
                self.push(FieldKind::Profile, property.rank(), service, value);
            }
            name => {
                if let Some((service, user)) = labels::messenger(name, value, property) {
                    self.push_messenger(property.rank(), service, user);
                }
            }
        }
    }

    fn label(&self, property: &Property<'a>, standard: fn(&Property<'a>) -> &'a str) -> Cow<'a, str> {
        let label = property.group.and_then(|group| self.labels.get(&group_key(group)));
        if let Some(label) = label.filter(|label| !label.is_empty()) {
            return label.clone();
        }
        let label = standard(property);
        if self.is_v21 && matches!(&*property.name, "TEL" | "EMAIL" | "ADR") {
            return labels::v21_type(label, property.name == "ADR").into();
        }
        label.into()
    }

    fn push(&mut self, kind: FieldKind, rank: u32, label: Cow<'a, str>, value: Cow<'a, str>) {
        let count = &mut self.counts[kind as usize];
        let identifier = format!("{}-{count}", kind.identifier());
        *count += 1;
        self.ranked.push((rank, Field { kind, label: Some(label), value, identifier: identifier.into() }));
    }

    fn push_filled(
        &mut self,
        kind: FieldKind,
        property: &Property<'a>,
        value: Cow<'a, str>,
        standard: fn(&Property<'a>) -> &'a str,
    ) {
        if !value.is_empty() {
            self.push(kind, property.rank(), self.label(property, standard), value);
        }
    }

    fn push_messenger(&mut self, rank: u32, service: Cow<'a, str>, user: Cow<'a, str>) {
        let key = canonical(&[&*service, &*user].join("\u{1E}")).into_owned();
        let index = *self.messengers.entry(key).or_insert(self.ranked.len());
        match self.ranked.get_mut(index) {
            Some((known, _)) => *known = rank.min(*known),
            None => self.push(FieldKind::Messenger, rank, service, user),
        }
    }

    fn finish(mut self) -> Contact<'a> {
        if let Some(name) = self.formatted_name.take().filter(|_| !self.has_a_name) {
            let [prefix, given, middle, family] = parts(name, names::from_formatted);
            self.contact.set_names([prefix, given, middle, family, "".into()]);
        }
        if self.is_a_company {
            self.contact.set_names(Default::default());
        }
        self.ranked.sort_by_key(|(rank, field)| (field.kind as usize, *rank));
        self.contact.fields = self.ranked.into_iter().map(|(_, field)| field).collect();
        self.contact
    }
}

fn all(text: &str) -> Option<Vec<Contact<'_>>> {
    let mut cards = Cards::new(text);
    let contacts: Vec<_> = cards.by_ref().filter_map(|body| read(&body)).collect();
    (!cards.is_broken || !contacts.is_empty()).then_some(contacts)
}

fn only(text: &str, mut format_phone: impl FnMut(&str) -> Option<String>) -> Option<Contact<'_>> {
    let mut cards = Cards::new(text);
    let mut contact = cards.find_map(|body| read(&body))?;
    if cards.filter(|body| holds_a_property(body)).nth(CONTACT_CARDS - 1).is_some() {
        return None;
    }
    let is_too_long = |kind| contact.of_kind(kind).count() > CONTACT_FIELDS_OF_A_KIND;
    if contact.fields.len() > CONTACT_FIELDS || FieldKind::ALL.into_iter().any(is_too_long) {
        return None;
    }
    for field in contact.fields.iter_mut().filter(|field| field.kind == FieldKind::Phone) {
        field.value = Some(&field.value)
            .filter(|value| is_within(value, PHONE_UNITS))
            .and_then(|value| format_phone(value))?
            .into();
    }
    contact.is_valid().then_some(contact)
}

pub fn cards(bytes: &[u8]) -> Option<Vec<Contact<'_>>> {
    match text(bytes)? {
        Cow::Borrowed(text) => all(text),
        Cow::Owned(text) => Some(all(&text)?.into_iter().map(Contact::into_owned).collect()),
    }
}

pub fn contact(bytes: &[u8], format_phone: impl FnMut(&str) -> Option<String>) -> Option<Contact<'_>> {
    match text(bytes)? {
        Cow::Borrowed(text) => only(text, format_phone),
        Cow::Owned(text) => only(&text, format_phone).map(Contact::into_owned),
    }
}
