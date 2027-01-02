use crate::json::{self, Object, Value};
use std::borrow::Cow;
use std::collections::btree_map::Entry;
use std::collections::{BTreeMap, HashSet};
use std::fmt::Write;
use telegram_characters::{cluster_end, composed};

type Text<'a> = Cow<'a, str>;
type Map<T> = BTreeMap<String, T>;

#[derive(Debug, PartialEq, Eq)]
pub struct Contract<'a> {
    pub name: String,
    pub family: Text<'a>,
    pub version: i64,
    pub summary: Text<'a>,
    pub parameters: Vec<Text<'a>>,
    pub events: Map<Vec<i64>>,
    pub ids: Vec<Text<'a>>,
    pub roles: Vec<Text<'a>>,
    pub sizes: Map<Map<Text<'a>>>,
    pub protected: bool,
    pub variants: Vec<Text<'a>>,
    pub sample: Text<'a>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Link<'a> {
    pub base: Option<Text<'a>>,
    pub variant: Option<Text<'a>>,
    pub component: Option<Text<'a>>,
    pub map: Option<Map<Text<'a>>>,
    pub allowed_values: Option<Map<Vec<Text<'a>>>>,
    pub content: Option<bool>,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Catalog<'a> {
    pub all: Map<Contract<'a>>,
    pub links: Map<Link<'a>>,
}

fn text(value: Value<'_>) -> Option<Text<'_>> {
    if let Value::String(s) = value { Some(s) } else { None }
}

fn integer(value: Value<'_>) -> Option<i64> {
    if let Value::Atom(n) = value { n.parse().ok() } else { None }
}

fn boolean(value: Value<'_>) -> Option<bool> {
    if let Value::Atom(b) = value { b.parse().ok() } else { None }
}

fn list<'a, T>(value: Value<'a>, decode: impl Fn(Value<'a>) -> Option<T>) -> Option<Vec<T>> {
    let Value::Array(items) = value else { return None };
    items.into_iter().map(decode).collect()
}

fn strings(value: Value<'_>) -> Option<Vec<Text<'_>>> {
    list(value, text)
}

fn map<'a, T>(value: Value<'a>, decode: impl Fn(Value<'a>) -> Option<T>) -> Option<Map<T>> {
    value.object()?.into_iter().map(|(k, v)| Some((k, decode(v)?))).collect()
}

fn optional<'a, T>(value: Option<Value<'a>>, decode: impl FnOnce(Value<'a>) -> Option<T>) -> Option<Option<T>> {
    match value {
        None => Some(None),
        Some(Value::Atom(s)) if s == "null" => Some(None),
        Some(v) => decode(v).map(Some),
    }
}

fn contract<'a>(name: &str, fields: &mut Object<'a>) -> Option<Contract<'a>> {
    let _ = optional(fields.remove("name"), text)?;
    Some(Contract {
        name: name.to_owned(),
        family: text(fields.remove("family")?)?,
        version: integer(fields.remove("version")?)?,
        summary: text(fields.remove("summary")?)?,
        parameters: strings(fields.remove("parameters")?)?,
        events: optional(fields.remove("events"), |v| map(v, |a| list(a, integer)))?.unwrap_or_default(),
        ids: optional(fields.remove("ids"), strings)?.unwrap_or_default(),
        roles: optional(fields.remove("roles"), strings)?.unwrap_or_default(),
        sizes: optional(fields.remove("sizes"), |v| map(v, |m| map(m, text)))?.unwrap_or_default(),
        protected: optional(fields.remove("protected"), boolean)?.unwrap_or_default(),
        variants: optional(fields.remove("variants"), strings)?.unwrap_or_default(),
        sample: text(fields.remove("sample")?)?,
    })
}

fn link<'a>(fields: &mut Object<'a>) -> Option<Link<'a>> {
    Some(Link {
        base: optional(fields.remove("base"), text)?,
        variant: optional(fields.remove("variant"), text)?,
        component: optional(fields.remove("component"), text)?,
        map: optional(fields.remove("map"), |v| map(v, text))?,
        allowed_values: optional(fields.remove("allowedValues"), |v| map(v, strings))?,
        content: optional(fields.remove("content"), boolean)?,
    })
}

fn normalized(key: &str) -> bool {
    key.is_ascii() || composed(key) == key
}

fn normalized_keys<T>(map: &Map<T>) -> bool {
    map.keys().all(|k| normalized(k))
}

pub fn parse(input: &str) -> Option<Catalog<'_>> {
    if let Some(catalog) = parse_fast(input) {
        return Some(catalog);
    }
    parse_slow(input)
}

fn parse_slow(input: &str) -> Option<Catalog<'_>> {
    let entries = json::parse_integers(input)?.remove("contracts")?.object()?;
    let mut all = Some(Map::new());
    let mut links = Some(Map::new());
    for (name, value) in entries {
        let Some(mut fields) = value.object() else { return Some(Catalog::default()) };
        if !normalized(&name) {
            return None;
        }
        if let Some(records) = &mut all {
            if let Some(record) = contract(&name, &mut fields) {
                if !normalized_keys(&record.events)
                    || !normalized_keys(&record.sizes)
                    || !record.sizes.values().all(normalized_keys)
                {
                    return None;
                }
                records.insert(name.clone(), record);
            } else {
                all = None;
            }
        }
        if let Some(records) = &mut links {
            if let Some(record) = link(&mut fields) {
                if !record.map.iter().all(normalized_keys) || !record.allowed_values.iter().all(normalized_keys) {
                    return None;
                }
                records.insert(name, record);
            } else {
                links = None;
            }
        }
    }
    Some(Catalog { all: all.unwrap_or_default(), links: links.unwrap_or_default() })
}

const WS: [bool; 256] = {
    let mut table = [false; 256];
    table[b' ' as usize] = true;
    table[b'\n' as usize] = true;
    table[b'\r' as usize] = true;
    table[b'\t' as usize] = true;
    table
};

struct Fast<'a>(&'a str);

impl<'a> Fast<'a> {
    #[inline]
    fn ws(&mut self) {
        let bytes = self.0.as_bytes();
        let mut i = 0;
        while i < bytes.len() && WS[bytes[i] as usize] {
            i += 1;
        }
        self.0 = &self.0[i..];
    }

    #[inline]
    fn peek(&self) -> Option<u8> {
        self.0.as_bytes().first().copied()
    }

    #[inline]
    fn eat(&mut self, byte: u8) -> bool {
        if self.peek() == Some(byte) {
            self.0 = &self.0[1..];
            true
        } else {
            false
        }
    }

    #[inline]
    fn eat_str(&mut self, prefix: &str) -> bool {
        if let Some(rest) = self.0.strip_prefix(prefix) {
            self.0 = rest;
            true
        } else {
            false
        }
    }

    #[inline]
    fn key(&mut self) -> Option<&'a str> {
        if !self.eat(b'"') {
            return None;
        }
        let n = json::string_mark(self.0.as_bytes(), false)?;
        if self.0.as_bytes().get(n) != Some(&b'"') {
            return None;
        }
        let k = &self.0[..n];
        self.0 = &self.0[n + 1..];
        Some(k)
    }

    fn hex(&mut self) -> Option<u32> {
        let digits = self.0.get(..4)?;
        if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        self.0 = &self.0[4..];
        u32::from_str_radix(digits, 16).ok()
    }

    fn string(&mut self) -> Option<Text<'a>> {
        if !self.eat(b'"') {
            return None;
        }
        let n = json::string_mark(self.0.as_bytes(), false)?;
        let part = &self.0[..n];
        self.0 = &self.0[n..];
        if self.eat(b'"') {
            return Some(Cow::Borrowed(part));
        }
        if !self.eat(b'\\') {
            return None;
        }
        let mut out = String::with_capacity(n.saturating_add(64));
        out.push_str(part);
        loop {
            let b = *self.0.as_bytes().first()?;
            if !b.is_ascii() {
                return None;
            }
            self.0 = &self.0[1..];
            out.push(match b {
                b'"' => '"',
                b'\\' => '\\',
                b'/' => '/',
                b'b' => '\x08',
                b'f' => '\x0c',
                b'n' => '\n',
                b'r' => '\r',
                b't' => '\t',
                b'u' => {
                    let mut code = self.hex()?;
                    if (0xd800..=0xdbff).contains(&code) {
                        if !self.eat_str("\\u") {
                            return None;
                        }
                        let low = self.hex()?;
                        if !(0xdc00..=0xdfff).contains(&low) {
                            return None;
                        }
                        code = 0x10000 + ((code - 0xd800) << 10) + low - 0xdc00;
                    }
                    char::from_u32(code)?
                }
                _ => return None,
            });
            let m = json::string_mark(self.0.as_bytes(), false)?;
            out.push_str(&self.0[..m]);
            self.0 = &self.0[m..];
            if self.eat(b'"') {
                return Some(Cow::Owned(out));
            }
            if !self.eat(b'\\') {
                return None;
            }
        }
    }

    fn int(&mut self) -> Option<i64> {
        let neg = self.eat(b'-');
        let bytes = self.0.as_bytes();
        let first = *bytes.first()?;
        if !first.is_ascii_digit() {
            return None;
        }
        if first == b'0' && bytes.get(1).is_some_and(u8::is_ascii_digit) {
            return None;
        }
        let mut val = if neg { -i64::from(first - b'0') } else { i64::from(first - b'0') };
        let mut i = 1;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            let d = i64::from(bytes[i] - b'0');
            val = if neg {
                val.checked_mul(10)?.checked_sub(d)?
            } else {
                val.checked_mul(10)?.checked_add(d)?
            };
            i += 1;
        }
        if matches!(bytes.get(i), Some(b'.' | b'e' | b'E')) {
            return None;
        }
        self.0 = &self.0[i..];
        Some(val)
    }

    fn bool(&mut self) -> Option<bool> {
        if self.eat_str("true") {
            Some(true)
        } else if self.eat_str("false") {
            Some(false)
        } else {
            None
        }
    }

    fn optional<T>(&mut self, decode: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.eat_str("null") { Some(None) } else { decode(self).map(Some) }
    }

    fn strings(&mut self) -> Option<Vec<Text<'a>>> {
        if !self.eat(b'[') {
            return None;
        }
        let mut items = Vec::new();
        self.ws();
        if self.eat(b']') {
            return Some(items);
        }
        loop {
            items.push(self.string()?);
            self.ws();
            if self.eat(b']') {
                return Some(items);
            }
            if !self.eat(b',') {
                return None;
            }
            self.ws();
        }
    }

    fn ints(&mut self) -> Option<Vec<i64>> {
        if !self.eat(b'[') {
            return None;
        }
        let mut items = Vec::new();
        self.ws();
        if self.eat(b']') {
            return Some(items);
        }
        loop {
            items.push(self.int()?);
            self.ws();
            if self.eat(b']') {
                return Some(items);
            }
            if !self.eat(b',') {
                return None;
            }
            self.ws();
        }
    }

    fn map<T>(&mut self, mut decode: impl FnMut(&mut Self) -> Option<T>) -> Option<Map<T>> {
        if !self.eat(b'{') {
            return None;
        }
        let mut out = Map::new();
        self.ws();
        if self.eat(b'}') {
            return Some(out);
        }
        loop {
            let k = self.key()?;
            if !normalized(k) {
                return None;
            }
            self.ws();
            if !self.eat(b':') {
                return None;
            }
            self.ws();
            let v = decode(self)?;
            match out.entry(k.to_owned()) {
                Entry::Vacant(slot) => {
                    slot.insert(v);
                }
                Entry::Occupied(_) => return None,
            }
            self.ws();
            if self.eat(b'}') {
                return Some(out);
            }
            if !self.eat(b',') {
                return None;
            }
            self.ws();
        }
    }

    fn entry(&mut self, name: &str) -> Option<(Contract<'a>, Link<'a>)> {
        if !self.eat(b'{') {
            return None;
        }
        let mut family = None;
        let mut version = None;
        let mut summary = None;
        let mut parameters = None;
        let mut events = None;
        let mut ids = None;
        let mut roles = None;
        let mut sizes = None;
        let mut protected = None;
        let mut variants = None;
        let mut sample = None;
        let mut base = None;
        let mut variant = None;
        let mut component = None;
        let mut map = None;
        let mut allowed_values = None;
        let mut content = None;
        let mut seen = 0u32;
        self.ws();
        if self.eat(b'}') {
            return None;
        }
        loop {
            let k = self.key()?;
            self.ws();
            if !self.eat(b':') {
                return None;
            }
            self.ws();
            let bit = match k {
                "name" => {
                    let _ = self.optional(Self::string)?;
                    0
                }
                "family" => {
                    family = Some(self.string()?);
                    1
                }
                "version" => {
                    version = Some(self.int()?);
                    2
                }
                "summary" => {
                    summary = Some(self.string()?);
                    3
                }
                "parameters" => {
                    parameters = Some(self.strings()?);
                    4
                }
                "events" => {
                    events = self.optional(|r| r.map(Self::ints))?;
                    5
                }
                "ids" => {
                    ids = self.optional(Self::strings)?;
                    6
                }
                "roles" => {
                    roles = self.optional(Self::strings)?;
                    7
                }
                "sizes" => {
                    sizes = self.optional(|r| r.map(|r| r.map(Self::string)))?;
                    8
                }
                "protected" => {
                    protected = self.optional(Self::bool)?;
                    9
                }
                "variants" => {
                    variants = self.optional(Self::strings)?;
                    10
                }
                "sample" => {
                    sample = Some(self.string()?);
                    11
                }
                "base" => {
                    base = self.optional(Self::string)?;
                    12
                }
                "variant" => {
                    variant = self.optional(Self::string)?;
                    13
                }
                "component" => {
                    component = self.optional(Self::string)?;
                    14
                }
                "map" => {
                    map = self.optional(|r| r.map(Self::string))?;
                    15
                }
                "allowedValues" => {
                    allowed_values = self.optional(|r| r.map(Self::strings))?;
                    16
                }
                "content" => {
                    content = self.optional(Self::bool)?;
                    17
                }
                _ => return None,
            };
            let mask = 1u32 << bit;
            if seen & mask != 0 {
                return None;
            }
            seen |= mask;
            self.ws();
            if self.eat(b'}') {
                break;
            }
            if !self.eat(b',') {
                return None;
            }
            self.ws();
        }
        let c = Contract {
            name: name.to_owned(),
            family: family?,
            version: version?,
            summary: summary?,
            parameters: parameters?,
            events: events.unwrap_or_default(),
            ids: ids.unwrap_or_default(),
            roles: roles.unwrap_or_default(),
            sizes: sizes.unwrap_or_default(),
            protected: protected.unwrap_or_default(),
            variants: variants.unwrap_or_default(),
            sample: sample?,
        };
        let l = Link { base, variant, component, map, allowed_values, content };
        Some((c, l))
    }
}

fn parse_fast(input: &str) -> Option<Catalog<'_>> {
    if input.starts_with('\u{feff}') {
        return None;
    }
    let mut r = Fast(input);
    r.ws();
    if !r.eat(b'{') {
        return None;
    }
    r.ws();
    let mut seen_contracts = false;
    let mut seen_version = false;
    let mut all = Map::new();
    let mut links = Map::new();
    if r.eat(b'}') {
        return None;
    }
    loop {
        let k = r.key()?;
        r.ws();
        if !r.eat(b':') {
            return None;
        }
        r.ws();
        match k {
            "version" if !seen_version => {
                seen_version = true;
                let _ = r.int()?;
            }
            "contracts" if !seen_contracts => {
                seen_contracts = true;
                if !r.eat(b'{') {
                    return None;
                }
                r.ws();
                if !r.eat(b'}') {
                    loop {
                        let name = r.key()?;
                        if !normalized(name) {
                            return None;
                        }
                        r.ws();
                        if !r.eat(b':') {
                            return None;
                        }
                        r.ws();
                        let (c, l) = r.entry(name)?;
                        match all.entry(name.to_owned()) {
                            Entry::Vacant(slot) => {
                                let key = slot.key().clone();
                                slot.insert(c);
                                links.insert(key, l);
                            }
                            Entry::Occupied(_) => return None,
                        }
                        r.ws();
                        if r.eat(b'}') {
                            break;
                        }
                        if !r.eat(b',') {
                            return None;
                        }
                        r.ws();
                    }
                }
            }
            _ => return None,
        }
        r.ws();
        if r.eat(b'}') {
            break;
        }
        if !r.eat(b',') {
            return None;
        }
        r.ws();
    }
    r.ws();
    (seen_contracts && r.0.is_empty()).then_some(Catalog { all, links })
}

fn parameter_key(parameter: &str) -> &str {
    let mut i = 0;
    while i < parameter.len() {
        let next = cluster_end(parameter, i);
        if matches!(&parameter[i..next], " " | "=" | ":") {
            break;
        }
        i = next;
    }
    &parameter[..i]
}

impl Catalog<'_> {
    pub fn component<'a>(&'a self, name: &'a str) -> &'a str {
        self.links.get(composed(name).as_ref()).and_then(|link| link.component.as_deref()).unwrap_or(name)
    }

    pub fn derived(&self) -> Vec<&str> {
        self.links.iter().filter_map(|(name, link)| link.base.as_ref().map(|_| name.as_str())).collect()
    }

    pub fn path<'a>(&'a self, name: &'a str) -> Vec<&'a str> {
        let key = if name.is_ascii() { Cow::Borrowed(name) } else { composed(name) };
        let Some(first_base) = self.links.get(key.as_ref()).and_then(|link| link.base.as_deref()) else {
            return vec![name];
        };
        let mut path = vec![name];
        let mut seen = HashSet::new();
        seen.insert(key);
        let mut current = first_base;
        loop {
            let next_key = if current.is_ascii() { Cow::Borrowed(current) } else { composed(current) };
            if seen.contains(next_key.as_ref()) {
                break;
            }
            path.push(current);
            let Some(base) = self.links.get(next_key.as_ref()).and_then(|link| link.base.as_deref()) else {
                break;
            };
            seen.insert(next_key);
            current = base;
        }
        path
    }

    fn write_path_from(&self, output: &mut String, name: &str, first_base: Option<&str>) {
        let Some(first_base) = first_base else {
            output.push_str(name);
            return;
        };
        output.push_str(name);
        let key = if name.is_ascii() { Cow::Borrowed(name) } else { composed(name) };
        let mut seen = HashSet::new();
        seen.insert(key);
        let mut current = first_base;
        loop {
            let next_key = if current.is_ascii() { Cow::Borrowed(current) } else { composed(current) };
            if seen.contains(next_key.as_ref()) {
                break;
            }
            output.push_str(" ← ");
            output.push_str(current);
            let Some(base) = self.links.get(next_key.as_ref()).and_then(|link| link.base.as_deref()) else {
                break;
            };
            seen.insert(next_key);
            current = base;
        }
    }

    pub fn forwarding(&self) -> String {
        let mut output = String::new();
        for (name, link) in &self.links {
            let Some(base) = link.base.as_deref() else { continue };
            let Some(contract) = self.all.get(name) else { continue };
            let base = self.component(base);
            let mut arguments: Vec<_> = contract
                .parameters
                .iter()
                .map(|parameter| {
                    let key = parameter_key(parameter);
                    let mapped = link.map.as_ref().and_then(|m| m.get(composed(key).as_ref()));
                    let target = mapped.map_or(key, |s| s.as_ref());
                    format!("{target}: {key}")
                })
                .collect();
            if let Some(variant) = &link.variant {
                arguments.push(format!("variant: .{variant}"))
            }
            let content = if link.content == Some(true) { " { content }" } else { "" };
            let name = self.component(name);
            let parameters = contract.parameters.join(", ");
            let arguments = arguments.join(", ");
            writeln!(output, "component {name}({parameters}) {{ {base}({arguments}){content} }}").unwrap();
        }
        output
    }

    pub fn markdown(&self) -> String {
        let mut output = String::with_capacity(128 + self.all.len().saturating_mul(128));
        output.push_str("| Contract | Family | Version | Parameters | Events | Ids and roles |\n");
        output.push_str("| --- | --- | --- | --- | --- | --- |");
        let mut links_iter = self.links.iter().peekable();
        let mut contracts: Vec<_> = self
            .all
            .iter()
            .map(|(name, c)| {
                let first_base = if name.is_ascii() {
                    while links_iter.peek().is_some_and(|(lk, _)| *lk < name) {
                        links_iter.next();
                    }
                    links_iter.peek().filter(|(lk, _)| *lk == name).and_then(|(_, l)| l.base.as_deref())
                } else {
                    self.links.get(composed(name).as_ref()).and_then(|l| l.base.as_deref())
                };
                let family = if c.family.is_ascii() { Cow::Borrowed(c.family.as_ref()) } else { composed(&c.family) };
                (family, c, first_base)
            })
            .collect();
        contracts.sort_unstable_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.name.cmp(&b.1.name)));
        for (_, c, first_base) in contracts {
            output.push_str("\n| `");
            self.write_path_from(&mut output, &c.name, first_base);
            output.push_str("` | ");
            output.push_str(&c.family);
            output.push_str(" | ");
            let _ = write!(output, "{}", c.version);
            output.push_str(" | `");
            for (i, p) in c.parameters.iter().enumerate() {
                if i > 0 {
                    output.push_str(", ");
                }
                output.push_str(p);
            }
            output.push_str("` | ");
            for (i, e) in c.events.keys().enumerate() {
                if i > 0 {
                    output.push_str(", ");
                }
                output.push_str(e);
            }
            output.push_str(" | ");
            let mut first = true;
            for id in &c.ids {
                if !first {
                    output.push_str(", ");
                }
                first = false;
                output.push('`');
                output.push_str(id);
                output.push('`');
            }
            for role in &c.roles {
                if !first {
                    output.push_str(", ");
                }
                first = false;
                output.push_str("role ");
                output.push_str(role);
            }
            output.push_str(" |");
        }
        output
    }
}
