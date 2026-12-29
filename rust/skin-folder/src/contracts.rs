use crate::json::{self, Object, Value};
use std::borrow::Cow;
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
        let mut path = Vec::new();
        let mut seen = HashSet::new();
        let mut current = name;
        loop {
            path.push(current);
            let key = composed(current);
            let Some(base) = self.links.get(key.as_ref()).and_then(|link| link.base.as_deref()) else { break };
            seen.insert(key);
            if seen.contains(&composed(base)) {
                break;
            }
            current = base;
        }
        path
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
        let mut output = String::from("| Contract | Family | Version | Parameters | Events | Ids and roles |\n");
        output.push_str("| --- | --- | --- | --- | --- | --- |");
        let mut contracts: Vec<_> = self.all.values().collect();
        contracts.sort_unstable_by_key(|c| (composed(&c.family), &c.name));
        for c in contracts {
            let events = c.events.keys().map(String::as_str).collect::<Vec<_>>().join(", ");
            let ids = c.ids.iter().map(|id| format!("`{id}`"));
            let roles = c.roles.iter().map(|role| format!("role {role}"));
            let marks = ids.chain(roles).collect::<Vec<_>>().join(", ");
            let path = self.path(&c.name).join(" ← ");
            let parameters = c.parameters.join(", ");
            write!(output, "\n| `{path}` | {} | {} | `{parameters}` | {events} | {marks} |", c.family, c.version)
                .unwrap();
        }
        output
    }
}
