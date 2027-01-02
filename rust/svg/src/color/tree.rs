use super::sheet::Rules;
use super::timing::{Animation, show_end_shapes, show_end_transforms};
use super::words::{Kind, Name};
use crate::entities::with_style_entities;
use crate::markup::{Attribute, Visitor, decoded, read};
use crate::memory::Error;
use crate::number::starts_number;
use crate::preflight::decoded_legacy;
use crate::scan::{byte, contains, find_byte, find_in_any_case, starts_in_any_case, trimmed, words};
use std::borrow::Cow;

const MOST_BYTES: usize = 1 << 23;
const MOST_ELEMENTS: usize = 1 << 17;
const COST_OF_A_DECLARATION: usize = 8;
const COST_OF_A_CLASS: usize = 8;
const LONGEST_NUMBER: usize = 32;
const LONGEST_VARIABLE: usize = 1024;
const MOST_OWN_ATTRIBUTES: usize = 127;
const MOST_ANCESTORS: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Span {
    start: u32,
    length: u32,
}

impl Span {
    pub fn length(self) -> usize {
        self.length as usize
    }

    pub(super) fn new(start: usize, text: &[u8]) -> Self {
        Self { start: start as u32, length: text.len() as u32 }
    }

    pub(super) fn part(self, from: usize, text: &[u8]) -> Self {
        Self::new(self.start as usize + from, text)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Declaration {
    start: u32,
    length: [u8; 3],
    pub name: Name,
}

impl Declaration {
    pub(super) fn new(name: Name, value: Span) -> Self {
        let [length @ .., _] = value.length.to_le_bytes();
        Self { start: value.start, length, name }
    }

    pub fn value(&self) -> Span {
        let [a, b, c] = self.length;
        Span { start: self.start, length: u32::from_le_bytes([a, b, c, 0]) }
    }
}

#[derive(Clone, Copy, Default)]
pub(super) struct Declarations {
    first: u32,
    urgent: u32,
    end: u32,
}

impl Declarations {
    pub fn read(text: &[u8], place: Span, is_of_a_sheet: bool, declarations: &mut Vec<Declaration>) -> Self {
        let first = declarations.len();
        let mut urgent = Vec::new();
        let mut start = 0;
        for part in text.split(|&byte| byte == b';') {
            let from = start;
            start += part.len() + 1;
            let Some(colon) = find_byte(part, 0, b':') else {
                continue;
            };
            let Some(name) = property(trimmed(&part[..colon]).1) else {
                continue;
            };
            let is_a_variable = name == Name::Variable;
            if !is_a_variable && !name.is_of_a_look() && !name.is_of_a_shape() {
                continue;
            }
            let mark = part[colon + 1..].iter().rposition(|&byte| byte == b'!');
            let end = mark.map_or(part.len(), |mark| colon + 1 + mark);
            let at = if is_a_variable { 0 } else { colon + 1 };
            let value = &part[at..end];
            let (skipped, value) = if name.is_of_a_shape() { without_variable(value) } else { trimmed(value) };
            let needs_a_unit = is_of_a_sheet && matches!(name, Name::Width | Name::Height);
            let allows_negative = matches!(name, Name::X | Name::Y | Name::Cx | Name::Cy);
            if name.is_of_a_shape() && !is_a_length(value, needs_a_unit, allows_negative) {
                continue;
            }
            let declaration = Declaration::new(name, place.part(from + at + skipped, value));
            if mark.is_some() { urgent.push(declaration) } else { declarations.push(declaration) }
        }
        let middle = declarations.len();
        declarations.append(&mut urgent);
        Self { first: first as u32, urgent: middle as u32, end: declarations.len() as u32 }
    }

    pub fn sets_a_shape(&self, all: &[Declaration]) -> bool {
        all[self.first as usize..self.end as usize].iter().any(|it| it.name.is_of_a_shape())
    }

    pub fn usual<'a>(&self, all: &'a [Declaration]) -> &'a [Declaration] {
        &all[self.first as usize..self.urgent as usize]
    }

    pub fn urgent<'a>(&self, all: &'a [Declaration]) -> &'a [Declaration] {
        &all[self.urgent as usize..self.end as usize]
    }
}

fn property(word: &[u8]) -> Option<Name> {
    let lower = word.iter().any(u8::is_ascii_uppercase).then(|| word.to_ascii_lowercase());
    let word = lower.as_deref().unwrap_or(word);
    match word {
        b"translate" => Some(Name::CssTranslate),
        b"rotate" => Some(Name::CssRotate),
        b"scale" => Some(Name::CssScale),
        _ if word.starts_with(b"--") => Some(Name::Variable),
        _ => Name::of(word),
    }
}

fn without_variable(text: &[u8]) -> (usize, &[u8]) {
    let (mut start, mut value) = trimmed(text);
    while starts_in_any_case(value, 0, b"var(")
        && value.ends_with(b")")
        && let Some(comma) = find_byte(value, 0, b',')
    {
        let (skipped, fallback) = trimmed(&value[comma + 1..value.len() - 1]);
        (start, value) = (start + comma + 1 + skipped, fallback);
    }
    (start, value)
}

fn is_a_length(value: &[u8], needs_a_unit: bool, allows_negative: bool) -> bool {
    let end = value.iter().position(|&byte| !matches!(byte, b'0'..=b'9' | b'.' | b'+' | b'-'));
    let (number, unit) = value.split_at(end.unwrap_or(value.len()));
    let number = number
        .strip_prefix(b"+")
        .or_else(|| allows_negative.then(|| number.strip_prefix(b"-")).flatten())
        .unwrap_or(number);
    let is_a_number = number.last().is_some_and(u8::is_ascii_digit)
        && !number.iter().any(|&byte| matches!(byte, b'+' | b'-'))
        && number.iter().filter(|&&byte| byte == b'.').count() <= 1;
    let is_zero = number.iter().all(|&byte| matches!(byte, b'0' | b'.'));
    let units: [&[u8]; 11] = [b"px", b"pt", b"pc", b"mm", b"cm", b"in", b"q", b"%", b"em", b"ex", b"rem"];
    let is_known = units.iter().any(|known| unit.eq_ignore_ascii_case(known));
    is_a_number && (is_known || unit.is_empty() && (is_zero || !needs_a_unit))
}

#[derive(Clone, Copy)]
pub struct Element {
    pub kind: Kind,
    pub is_conditional: bool,
    pub(super) is_xhtml: bool,
    pub(super) has_xhtml_label: bool,
    pub cost: u32,
    name: Span,
    first: u32,
    style: Declarations,
    parent: u32,
    end: u32,
}

impl Element {
    pub fn parent(&self) -> Option<usize> {
        (self.parent != u32::MAX).then_some(self.parent as usize)
    }
}

pub(super) struct Texts<T> {
    file: T,
    more: Vec<u8>,
}

impl<T: AsRef<[u8]>> Texts<T> {
    pub fn get(&self, span: Span) -> &[u8] {
        let (start, length) = (span.start as usize, span.length as usize);
        let file = self.file.as_ref();
        match start.checked_sub(file.len()) {
            None => &file[start..start + length],
            Some(start) => &self.more[start..start + length],
        }
    }

    pub fn add(&mut self, text: &[u8]) -> Span {
        let start = self.file.as_ref().len() + self.more.len();
        self.more.extend_from_slice(text);
        Span::new(start, text)
    }
}

impl<'a> Texts<&'a [u8]> {
    fn place(&self, part: &'a [u8]) -> Span {
        Span::new(part.as_ptr().addr() - self.file.as_ptr().addr(), part)
    }

    fn keep(&mut self, part: Cow<'a, [u8]>) -> Span {
        match part {
            Cow::Borrowed(part) => self.place(trimmed(part).1),
            Cow::Owned(part) => self.add(trimmed(&part).1),
        }
    }
}

impl Element {
    pub(super) fn own(&self) -> std::ops::Range<usize> {
        self.first as usize..self.style.first as usize
    }

    pub(super) fn add_own(&mut self, declarations: &mut Vec<Declaration>, added: Declaration) {
        let own = self.own();
        let style = self.style.first as usize..self.style.end as usize;
        self.first = declarations.len() as u32;
        declarations.extend_from_within(own);
        declarations.push(added);
        let first = declarations.len() as u32;
        declarations.extend_from_within(style);
        self.style = Declarations {
            first,
            urgent: first + (self.style.urgent - self.style.first),
            end: declarations.len() as u32,
        };
    }
}

pub struct Tree {
    pub has_blends: bool,
    pub has_variables: bool,
    pub sets_shapes: bool,
    texts: Texts<Vec<u8>>,
    elements: Vec<Element>,
    declarations: Vec<Declaration>,
    ids: Vec<(Span, u32)>,
    rules: Rules,
}

impl Tree {
    pub fn read(file: Vec<u8>) -> Result<Self, Error> {
        let file = decoded_legacy(&file).unwrap_or(file);
        if file.len() > MOST_BYTES {
            return Err(Error::Refused);
        }
        let file = with_style_entities(&file, MOST_BYTES)?.unwrap_or(file);
        let mut builder = Builder::new(&file);
        read(&file, &mut builder)?;
        let Builder {
            texts,
            mut elements,
            mut declarations,
            mut ids,
            mut sheet,
            mut has_blends,
            mut has_variables,
            mut sets_shapes,
            inherited,
            animations,
            ..
        } = builder;
        if !inherited.is_empty() {
            declarations = with_inherited(&mut elements, &declarations, inherited);
        }
        let more = texts.more;
        let mut texts = Texts { file, more };
        if elements.first().is_none_or(|root| root.kind != Kind::Svg) {
            return Err(Error::Refused);
        }
        has_blends |= holds_blends(&sheet);
        has_variables |= holds_variables(&sheet);
        remove_comments(&mut sheet);
        let sheet = texts.add(&sheet);
        let rules = Rules::read(&texts, sheet, &mut declarations)?;
        ids.sort_by_key(|&(id, _)| texts.get(id));
        ids.dedup_by_key(|(id, _)| texts.get(*id));
        show_end_shapes(&animations, &mut elements, &mut declarations, &texts, &ids);
        show_end_transforms(&animations, &mut elements, &mut declarations, &mut texts, &ids);
        texts.more.shrink_to_fit();
        elements.shrink_to_fit();
        declarations.shrink_to_fit();
        sets_shapes |= rules.sets_shapes;
        Ok(Self { has_blends, has_variables, sets_shapes, texts, elements, declarations, ids, rules })
    }

    pub fn elements(&self) -> &[Element] {
        &self.elements
    }

    pub fn opacity_after(&self, animation: &[u8]) -> Option<f32> {
        self.rules.opacity_after(&self.texts, animation)
    }

    pub fn text(&self, span: Span) -> &[u8] {
        self.texts.get(span)
    }

    pub fn definition(&self, variable: Span) -> (Span, Span) {
        let text = self.text(variable);
        let colon = find_byte(text, 0, b':').unwrap_or(text.len());
        let (skipped, value) = trimmed(text.get(colon + 1..).unwrap_or_default());
        (variable.part(0, trimmed(&text[..colon]).1), variable.part(colon + 1 + skipped, value))
    }

    pub fn variable(&self, value: Span) -> Option<(Span, Option<Span>)> {
        let text = (value.length() <= LONGEST_VARIABLE).then(|| self.text(value))?;
        let text = text.strip_suffix(b")").filter(|text| starts_in_any_case(text, 0, b"var("))?;
        let comma = find_byte(text, 0, b',');
        let part = |from: usize, to: usize| {
            let (skipped, part) = trimmed(&text[from..to]);
            value.part(from + skipped, part)
        };
        Some((part(4, comma.unwrap_or(text.len())), comma.map(|comma| part(comma + 1, text.len()))))
    }

    pub fn text_of(&self, index: usize) -> &[u8] {
        self.text(self.elements[index].name)
    }

    pub fn children(&self, index: usize) -> impl Iterator<Item = usize> {
        let end = self.elements[index].end as usize;
        let within = move |index: usize| (index < end).then_some(index);
        std::iter::successors(within(index + 1), move |&child| within(self.elements[child].end as usize))
    }

    pub(super) fn descendants(&self, index: usize) -> std::ops::Range<usize> {
        index + 1..self.elements[index].end as usize
    }

    pub fn attributes(&self, index: usize) -> &[Declaration] {
        let element = &self.elements[index];
        &self.declarations[element.first as usize..element.style.first as usize]
    }

    pub fn attribute(&self, index: usize, name: Name) -> Option<&[u8]> {
        let attribute = self.attributes(index).iter().find(|attribute| attribute.name == name)?;
        Some(self.text(attribute.value()))
    }

    pub fn element(&self, id: &[u8]) -> Option<usize> {
        let place = self.ids.binary_search_by_key(&id, |&(id, _)| self.text(id)).ok()?;
        Some(self.ids[place].1 as usize)
    }

    pub fn link(&self, index: usize) -> Option<usize> {
        let link = self.attribute(index, Name::Href).or_else(|| self.attribute(index, Name::XlinkHref))?;
        self.element(link.strip_prefix(b"#")?)
    }

    pub fn declarations(&self, index: usize, allows: impl FnMut(usize) -> bool) -> Option<Cow<'_, [Declaration]>> {
        self.declarations_below(0, index, allows)
    }

    pub(super) fn declarations_below(
        &self,
        top: usize,
        index: usize,
        mut allows: impl FnMut(usize) -> bool,
    ) -> Option<Cow<'_, [Declaration]>> {
        let element = &self.elements[index];
        if !allows(element.cost as usize) {
            return None;
        }
        let all = &self.declarations;
        let own = &all[element.first as usize..element.style.end as usize];
        if self.rules.is_empty() {
            return Some(Cow::Borrowed(own));
        }
        let text = self.attribute(index, Name::Class).unwrap_or_default();
        if self.rules.only_classes {
            let mut list = words(text);
            let Some(first) = list.next() else {
                return allows(0).then_some(Cow::Borrowed(own));
            };
            if list.next().is_none() {
                if !allows(COST_OF_A_CLASS) {
                    return None;
                }
                let bodies = self.rules.for_class(&self.texts, first, allows)?;
                return Some(self.cascade(index, own, bodies));
            }
        }
        let classes: Vec<&[u8]> = words(text).collect();
        if !allows(classes.len() * COST_OF_A_CLASS) {
            return None;
        }
        let bodies = self.rules.of(&self.texts, self, top, index, &classes, allows)?;
        Some(self.cascade(index, own, bodies.iter().copied()))
    }

    fn cascade<'a>(
        &'a self,
        index: usize,
        own: &'a [Declaration],
        bodies: impl ExactSizeIterator<Item = Declarations> + Clone,
    ) -> Cow<'a, [Declaration]> {
        if bodies.len() == 0 {
            return Cow::Borrowed(own);
        }
        let all = &self.declarations;
        let style = self.elements[index].style;
        let extra: usize = bodies.clone().map(|body| (body.end - body.first) as usize).sum();
        let mut result = Vec::with_capacity(own.len() + extra);
        result.extend_from_slice(self.attributes(index));
        bodies.clone().for_each(|body| result.extend_from_slice(body.usual(all)));
        result.extend_from_slice(style.usual(all));
        bodies.for_each(|body| result.extend_from_slice(body.urgent(all)));
        result.extend_from_slice(style.urgent(all));
        Cow::Owned(result)
    }
}

fn with_inherited(
    elements: &mut [Element],
    declarations: &[Declaration],
    mut inherited: Vec<(u32, Declaration)>,
) -> Vec<Declaration> {
    inherited.sort_by_key(|&(index, _)| index);
    let mut added = inherited.into_iter().peekable();
    let mut all = Vec::new();
    for (index, element) in elements.iter_mut().enumerate() {
        let style = element.style;
        let attributes = element.first as usize..style.first as usize;
        element.first = all.len() as u32;
        all.extend_from_slice(&declarations[attributes]);
        while let Some((_, declaration)) = added.next_if(|&(owner, _)| owner as usize == index) {
            all.push(declaration);
        }
        let first = all.len() as u32;
        all.extend_from_slice(&declarations[style.first as usize..style.end as usize]);
        element.style = Declarations { first, urgent: first + (style.urgent - style.first), end: all.len() as u32 };
    }
    all.shrink_to_fit();
    all
}

struct Builder<'a> {
    texts: Texts<&'a [u8]>,
    elements: Vec<Element>,
    declarations: Vec<Declaration>,
    ids: Vec<(Span, u32)>,
    sheet: Vec<u8>,
    has_blends: bool,
    has_variables: bool,
    inherited: Vec<(u32, Declaration)>,
    animations: Vec<Animation>,
    sets_shapes: bool,
    prefix: &'a [u8],
    xlink: Option<&'a [u8]>,
    open: Vec<u32>,
    text_depth: usize,
    pieces: usize,
    last_style: Option<(Span, Declarations)>,
}

impl<'a> Builder<'a> {
    fn new(file: &'a [u8]) -> Self {
        Self {
            texts: Texts { file, more: Vec::new() },
            elements: Vec::new(),
            declarations: Vec::new(),
            ids: Vec::new(),
            sheet: Vec::new(),
            has_blends: false,
            has_variables: false,
            inherited: Vec::new(),
            animations: Vec::new(),
            sets_shapes: false,
            prefix: b"",
            xlink: None,
            open: Vec::new(),
            text_depth: 0,
            pieces: 0,
            last_style: None,
        }
    }

    fn add(&mut self, kind: Kind, name: Span) -> &mut Element {
        let first = self.declarations.len() as u32;
        let end = self.elements.len() as u32 + 1;
        self.elements.push(Element {
            kind,
            is_conditional: false,
            is_xhtml: false,
            has_xhtml_label: false,
            cost: 0,
            name,
            first,
            style: Declarations { first, urgent: first, end: first },
            parent: self.open.last().copied().unwrap_or(u32::MAX),
            end,
        });
        &mut self.elements[end as usize - 1]
    }

    fn show_first_frame(&mut self, attributes: &[Attribute<'a>], end: usize) {
        let value = |key: &[u8]| attributes.iter().find(|attribute| attribute.name == key).map(Attribute::decoded);
        let starts_at_once = value(b"begin")
            .is_none_or(|begin| matches!(trimmed(&begin).1, b"0" | b"0s") || trimmed(&begin).1.starts_with(b"-"));
        if !starts_at_once || value(b"attributeName").is_none_or(|name| *name != *b"d") {
            return;
        }
        let Some(&parent) = self.open.last() else {
            return;
        };
        let parent = &self.elements[parent as usize];
        if parent.kind != Kind::Path {
            return;
        }
        let own = parent.first as usize..parent.style.first as usize;
        let animation = self.elements.last().map_or(end, |element| element.first as usize);
        let frames = self.declarations[animation..end].iter().find(|declaration| declaration.name == Name::Values);
        let Some(frames) = frames.map(Declaration::value) else {
            return;
        };
        let text = self.texts.get(frames);
        let first = frames.part(0, &text[..find_byte(text, 0, b';').unwrap_or(text.len())]);
        let mut outlines = self.declarations[own].iter_mut();
        if let Some(outline) = outlines.find(|outline| outline.name == Name::D && outline.value().length() == 0) {
            *outline = Declaration::new(Name::D, first);
        }
    }

    fn show_frozen_value(&mut self, attributes: &[Attribute<'a>], is_set: bool) {
        let value = |key: &[u8]| attributes.iter().find(|attribute| attribute.name == key).map(Attribute::decoded);
        let stays = value(b"fill").is_some_and(|fill| *fill == *b"freeze") || (is_set && value(b"dur").is_none());
        let repeats = value(b"repeatCount").is_some() || value(b"repeatDur").is_some();
        let waits = value(b"begin").is_some_and(|begin| !starts_number(byte(trimmed(&begin).1, 0)));
        if !stays || repeats || waits || value(b"end").is_some() {
            return;
        }
        let Some(name) = value(b"attributeName").and_then(|name| Name::of(&name)) else {
            return;
        };
        let is_opacity = matches!(name, Name::Opacity | Name::FillOpacity | Name::StrokeOpacity);
        if !is_opacity && name != Name::StrokeDashOffset {
            return;
        }
        let Some(last) = value(b"values").or_else(|| value(b"to")) else {
            return;
        };
        let last = trimmed(&last).1;
        let last = last.strip_suffix(b";").unwrap_or(last);
        let last = trimmed(last.rsplit(|&byte| byte == b';').next().unwrap_or(last)).1;
        let Some(&index) = self.open.last() else {
            return;
        };
        let parent = &self.elements[index as usize];
        let own = parent.first as usize..parent.style.first as usize;
        let mut own_values = self.declarations[own.clone()].iter().take(MOST_OWN_ATTRIBUTES);
        let place = own_values.position(|declaration| declaration.name == name);
        let hidden = match place {
            Some(place) => Some(self.declarations[own.start + place]),
            None if name != Name::Opacity => self.inherited_value(name),
            None => None,
        };
        let Some(hidden) = hidden else {
            return;
        };
        let size = |text: &[u8]| {
            let text = (text.len() <= LONGEST_NUMBER).then_some(text)?;
            std::str::from_utf8(trimmed(text).1).ok()?.parse::<f32>().ok()
        };
        let (Some(before), Some(after)) = (size(self.texts.get(hidden.value())), size(last)) else {
            return;
        };
        let shows_more = if is_opacity { after > before } else { after.abs() < before.abs() };
        if !shows_more {
            return;
        }
        let shown = Declaration::new(name, self.texts.add(last));
        match place {
            Some(place) => self.declarations[own.start + place] = shown,
            None => self.inherited.push((index, shown)),
        }
    }

    fn inherited_value(&self, name: Name) -> Option<Declaration> {
        let ancestors = self.open.iter().rev().skip(1).take(MOST_ANCESTORS);
        ancestors
            .filter_map(|&index| {
                let element = &self.elements[index as usize];
                let all = &self.declarations[element.first as usize..element.style.end as usize];
                all.iter().take(MOST_OWN_ATTRIBUTES).rfind(|declaration| declaration.name == name).copied()
            })
            .next()
    }

    fn add_style(&mut self, style: Span) -> Declarations {
        let mut place = style;
        let text = self.texts.get(style);
        if let Some((previous, body)) = self.last_style
            && previous.length == style.length
            && self.texts.get(previous) == text
        {
            let first = self.declarations.len() as u32;
            for index in body.first..body.end {
                let mut declaration = self.declarations[index as usize];
                declaration.start = style.start + (declaration.start - previous.start);
                self.declarations.push(declaration);
            }
            return Declarations {
                first,
                urgent: first + (body.urgent - body.first),
                end: self.declarations.len() as u32,
            };
        }
        self.has_blends |= holds_blends(text);
        self.has_variables |= holds_variables(text);
        if contains(text, b"/*") {
            let mut text = text.to_vec();
            remove_comments(&mut text);
            place = self.texts.add(&text);
        }
        let body = Declarations::read(self.texts.get(place), place, false, &mut self.declarations);
        self.sets_shapes |= body.sets_a_shape(&self.declarations);
        self.last_style = (place == style).then_some((style, body));
        body
    }
}

fn names_english(languages: &[u8]) -> bool {
    languages.split(|&byte| byte == b',').any(|language| {
        let language = language.trim_ascii();
        language.get(..2).is_some_and(|start| start.eq_ignore_ascii_case(b"en"))
            && matches!(language.get(2), None | Some(b'-'))
    })
}

impl<'a> Visitor<'a> for Builder<'a> {
    fn start(&mut self, name: &'a [u8], attributes: &[Attribute<'a>]) -> Result<(), Error> {
        if self.elements.is_empty() {
            let colon = find_byte(name, 0, b':').filter(|&colon| colon > 0);
            self.prefix = colon.map_or(b"", |colon| &name[..=colon]);
        }
        let name = name.strip_prefix(self.prefix).filter(|name| !name.contains(&b':')).unwrap_or(&name[..0]);
        let kind = Kind::of(name).unwrap_or(Kind::Unknown);
        let is_animation = name == b"animate";
        let is_set = name == b"set";
        let tag = name;
        let is_timed = is_animation || is_set || matches!(tag, b"animateTransform" | b"animateMotion");
        let index = self.elements.len() as u32;
        let mut cost = cost(name.len());
        let mut style = None;
        let mut is_conditional = false;
        let mut is_xhtml = false;
        let name = self.texts.place(name);
        self.add(kind, name);
        for attribute in attributes {
            if let Some(prefix) = attribute.name.strip_prefix(b"xmlns:")
                && *attribute.decoded() == *b"http://www.w3.org/1999/xlink"
            {
                self.xlink = Some(prefix);
            }
        }
        for attribute in attributes {
            let is_link = self.xlink.is_some() && attribute.name.strip_suffix(b":href") == self.xlink;
            let known = Name::of(attribute.name).or_else(|| is_link.then_some(Name::XlinkHref));
            if known.is_some_and(Name::is_only_a_style) {
                continue;
            }
            let value = self.texts.keep(attribute.decoded());
            let text = self.texts.get(value);
            cost += self::cost(attribute.name.len());
            if kind != Kind::Image || !text.starts_with(b"data:") {
                cost += self::cost(text.len());
            }
            is_xhtml |= attribute.name == b"xmlns" && text == b"http://www.w3.org/1999/xhtml";
            let Some(name) = known else {
                continue;
            };
            match name {
                Name::Id => self.ids.push((value, index)),
                Name::Style => {
                    cost += cost_of_declarations(text);
                    style = Some(value);
                }
                Name::RequiredExtensions => is_conditional = true,
                Name::SystemLanguage => is_conditional |= !names_english(text),
                _ => {}
            }
            self.has_variables |= starts_in_any_case(text, 0, b"var(");
            self.declarations.push(Declaration::new(name, value));
        }
        let end = self.declarations.len() as u32;
        let style = match style {
            Some(style) => self.add_style(style),
            None => Declarations { first: end, urgent: end, end },
        };
        if is_animation {
            self.show_first_frame(attributes, end as usize);
        }
        if is_animation || is_set {
            self.show_frozen_value(attributes, is_set);
        }
        if is_timed {
            let parent = self.open.last().copied().unwrap_or(u32::MAX);
            let animation = Animation::read(index, parent, tag, attributes, &mut self.texts);
            self.animations.push(animation);
        }
        let element = &mut self.elements[index as usize];
        (element.is_conditional, element.cost, element.style) = (is_conditional, cost as u32, style);
        element.is_xhtml = is_xhtml;
        let mut is_html_label = false;
        if is_xhtml
            && kind.is_html_span()
            && let Some(&parent) = self.open.last()
            && self.elements[parent as usize].kind == Kind::ForeignObject
        {
            self.elements[parent as usize].has_xhtml_label = true;
            is_html_label = true;
        }
        self.open.push(index);
        self.text_depth += usize::from(self.text_depth > 0 || kind == Kind::Text || is_html_label);
        self.check_count()
    }

    fn text(&mut self, text: &'a [u8], is_escaped: bool) -> Result<(), Error> {
        let Some(&parent) = self.open.last() else {
            return Ok(());
        };
        let is_sheet = self.elements[parent as usize].kind == Kind::Style;
        let is_piece = self.text_depth > 0 && self.pieces < MOST_ELEMENTS;
        if !is_sheet && !is_piece {
            return Ok(());
        }
        let text = decoded(text, is_escaped);
        if is_sheet {
            self.sheet.extend_from_slice(&text);
        }
        if is_piece {
            self.pieces += 1;
            let text = match text {
                Cow::Borrowed(text) => self.texts.place(text),
                Cow::Owned(text) => self.texts.add(&text),
            };
            self.add(Kind::Characters, text).cost = cost(0) as u32;
        }
        self.check_count()
    }

    fn end(&mut self, _: &'a [u8]) -> Result<(), Error> {
        let end = self.elements.len() as u32;
        if let Some(index) = self.open.pop() {
            self.elements[index as usize].end = end;
        }
        self.text_depth = self.text_depth.saturating_sub(1);
        Ok(())
    }
}

impl Builder<'_> {
    fn check_count(&self) -> Result<(), Error> {
        if self.elements.len() - self.pieces <= MOST_ELEMENTS { Ok(()) } else { Err(Error::Refused) }
    }
}

pub(super) fn cost(length: usize) -> usize {
    4 + length / 4
}

pub(super) fn cost_of_declarations(text: &[u8]) -> usize {
    text.iter().filter(|&&byte| byte == b';').count() * COST_OF_A_DECLARATION
}

fn holds_blends(text: &[u8]) -> bool {
    contains(text, b"mix-blend-mode")
}

fn holds_variables(text: &[u8]) -> bool {
    find_in_any_case(text, 0, b"var(").is_some()
}

fn remove_comments(text: &mut Vec<u8>) {
    let (mut index, mut end) = (0, 0);
    while index < text.len() {
        if text[index..].starts_with(b"/*") {
            let close = text[index + 2..].windows(2).position(|pair| pair == b"*/");
            index = close.map_or(text.len(), |close| index + 2 + close + 2);
        } else {
            text[end] = text[index];
            (index, end) = (index + 1, end + 1);
        }
    }
    text.truncate(end);
}
