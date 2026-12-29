use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use std::borrow::Cow;
use std::collections::HashSet;
use telegram_characters::{canonical, cluster_end};

const MAX_BYTES: usize = 8 << 20;

type Text<'a> = Cow<'a, str>;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Library<'a> {
    pub name: Text<'a>,
    pub summary: Text<'a>,
    pub binding: Option<Text<'a>>,
    pub scope: Option<Text<'a>>,
    pub functions: Vec<Function<'a>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Function<'a> {
    pub name: Text<'a>,
    pub summary: Text<'a>,
    pub kind: Text<'a>,
    pub access: Text<'a>,
    pub parameters: Vec<Text<'a>>,
    pub parameter_types: Vec<Text<'a>>,
    pub optional: usize,
    pub return_type: Option<Text<'a>>,
    pub permission: Option<Text<'a>>,
    pub example: Option<Text<'a>>,
    pub sensitive: Option<Text<'a>>,
}

enum Field<'a> {
    Null,
    Text(Text<'a>),
    Integer(i64),
    List(Vec<Field<'a>>),
    Record(Fields<'a>),
    Other,
}

struct Fields<'a>(Vec<(Text<'a>, Field<'a>)>);

fn array<'a>(
    input: &mut Scanner<'a>,
    nodes: &mut usize,
    depth: usize,
    mut accept: impl FnMut(Field<'a>),
) -> Option<()> {
    if !input.take(b']') {
        loop {
            accept(read(input, nodes, depth)?);
            if input.take_container_end(b']', false)? {
                break;
            }
        }
    }
    Some(())
}

fn read<'a>(input: &mut Scanner<'a>, nodes: &mut usize, depth: usize) -> Option<Field<'a>> {
    *nodes = nodes.checked_sub(1)?;
    Some(match input.read_value_start(depth > 0, NumberMode::Exact, false)? {
        ValueStart::Null => Field::Null,
        ValueStart::String(s) => Field::Text(s),
        ValueStart::Number(Number::Int(n)) => Field::Integer(n),
        ValueStart::Array => {
            let mut items = Vec::new();
            array(input, nodes, depth - 1, |v| items.push(v))?;
            Field::List(items)
        }
        ValueStart::Object => {
            let mut fields = Vec::new();
            if !input.take(b'}') {
                loop {
                    let key = input.read_string(false)?;
                    let key = if key.is_ascii() { key } else { Cow::Owned(canonical(&key).into_owned()) };
                    if !input.take_member_separator() {
                        return None;
                    }
                    fields.push((key, read(input, nodes, depth - 1)?));
                    if input.take_container_end(b'}', false)? {
                        break;
                    }
                }
            }
            fields.sort_unstable_by(|a, b| a.0.cmp(&b.0));
            if fields.windows(2).any(|pair| pair[0].0 == pair[1].0) {
                return None;
            }
            Field::Record(Fields(fields))
        }
        _ => Field::Other,
    })
}

fn entries<'a>(bytes: &'a [u8], accept: impl FnMut(Field<'a>)) -> Option<()> {
    if bytes.len() > MAX_BYTES {
        return None;
    }
    let mut input = Scanner::from_text(std::str::from_utf8(bytes).ok()?, true);
    input.skip_whitespace();
    let ValueStart::Array = input.read_value_start(true, NumberMode::Exact, false)? else { return None };
    let mut nodes = 500_000 - 1;
    array(&mut input, &mut nodes, 48 - 1, accept)?;
    input.skip_whitespace();
    input.is_at_end().then_some(())
}

fn prefixed(name: &str, prefix: &str) -> bool {
    if name.starts_with(prefix) {
        return cluster_end(name, prefix.len() - 1) == prefix.len();
    }
    if prefix.is_ascii() && name.is_ascii() {
        return false;
    }
    let name = canonical(name);
    let prefix = canonical(prefix);
    name.starts_with(prefix.as_ref()) && cluster_end(&name, prefix.len() - 1) == prefix.len()
}

fn qualify(name: &mut Text<'_>, prefix: &str, remaining: &mut usize) -> Result<(), String> {
    if !prefixed(name, prefix) {
        *remaining = remaining.checked_sub(prefix.len()).ok_or("Library prefixes exceed 8 MiB")?;
        *name = format!("{prefix}{name}").into();
    }
    Ok(())
}

impl<'a> Field<'a> {
    fn fields(self) -> Result<Fields<'a>, String> {
        if let Self::Record(fields) = self { Ok(fields) } else { Err("Expected a declaration".into()) }
    }
}

impl<'a> Fields<'a> {
    fn take(&mut self, key: &str) -> Field<'a> {
        match self.0.iter().position(|(name, _)| name == key) {
            Some(index) => self.0.swap_remove(index).1,
            None => Field::Null,
        }
    }

    fn string(&mut self, key: &str) -> Result<Option<Text<'a>>, String> {
        match self.take(key) {
            Field::Null => Ok(None),
            Field::Text(value) => Ok(Some(value)),
            _ => Err(format!("Expected a string for {key}")),
        }
    }

    fn strings(&mut self, key: &str) -> Result<Vec<Text<'a>>, String> {
        match self.take(key) {
            Field::Null => Ok(Vec::new()),
            Field::List(list) => list
                .into_iter()
                .map(|item| match item {
                    Field::Text(s) => Ok(s),
                    _ => Err(format!("Expected strings in {key}")),
                })
                .collect(),
            _ => Err(format!("Expected a list for {key}")),
        }
    }

    fn sensitivity(&mut self) -> Result<Option<Text<'a>>, String> {
        let value = self.string("sensitive")?;
        match value.as_deref() {
            None
            | Some("signIn" | "security" | "sessions" | "account" | "secrets" | "money" | "developer" | "connection") => {
                Ok(value)
            }
            Some(other) => Err(format!("Unknown sensitivity {other}")),
        }
    }

    fn function(
        mut self,
        prefix: &str,
        sensitive: &Option<Text<'a>>,
        remaining: &mut usize,
    ) -> Result<Function<'a>, String> {
        let invalid = || format!("Invalid function declaration in {prefix}");
        let mut required = |key| self.string(key).ok().flatten().ok_or_else(invalid);
        let mut name = required("name")?;
        let summary = required("summary")?;
        let kind = required("kind")?;
        let access = required("access")?;
        if !matches!(kind.as_ref(), "pure" | "action" | "source" | "async")
            || !matches!(access.as_ref(), "public" | "user" | "app")
        {
            return Err(invalid());
        }
        let parameters = self.strings("parameters")?;
        let optional = match self.take("optional") {
            Field::Null => 0,
            Field::Integer(n) if (0..=parameters.len() as i64).contains(&n) => n as usize,
            _ => return Err(format!("Invalid optional parameter count for {prefix}{name}")),
        };
        qualify(&mut name, prefix, remaining)?;
        Ok(Function {
            name,
            summary,
            kind,
            access,
            parameters,
            optional,
            parameter_types: self.strings("parameterTypes")?,
            return_type: self.string("returnType")?,
            permission: self.string("permission")?,
            example: self.string("example")?,
            sensitive: self.sensitivity()?.or_else(|| sensitive.clone()),
        })
    }
}

pub fn parse<'a>(input: &'a [u8]) -> Result<Vec<Library<'a>>, String> {
    let mut libraries = Vec::new();
    let mut remaining = MAX_BYTES;
    let mut names = HashSet::new();
    let mut append = |entry: Field<'a>| -> Result<(), String> {
        let mut fields = entry.fields()?;
        let missing = "Missing required library fields";
        let name = fields.string("name")?.ok_or(missing)?;
        let summary = fields.string("summary")?.ok_or(missing)?;
        let Field::List(items) = fields.take("functions") else { return Err(missing.into()) };
        if !names.insert(canonical(&name).into_owned()) {
            return Err(format!("Duplicate library {name}"));
        }
        let sensitive = fields.sensitivity()?;
        let prefix = format!("{name}.");
        let mut functions = items
            .into_iter()
            .map(|item| item.fields()?.function(&prefix, &sensitive, &mut remaining))
            .collect::<Result<Vec<_>, _>>()?;
        let mut seen = HashSet::with_capacity(functions.len());
        for function in &functions {
            if !seen.insert((function.kind == "async", canonical(&function.name))) {
                return Err(format!("Duplicate function {}", function.name));
            }
        }
        let binding = fields.string("binding")?;
        let scope = fields.string("scope")?;
        if let Some(other) = scope.as_deref()
            && !matches!(other, "registry" | "host")
        {
            return Err(format!("Unknown scope {other}"));
        }
        for function in &mut functions {
            qualify(&mut function.name, &prefix, &mut remaining)?;
        }
        libraries.push(Library { name, summary, binding, scope, functions });
        Ok(())
    };
    let mut result = Ok(());
    entries(input, |entry| {
        if result.is_ok() {
            result = append(entry);
        }
    })
    .ok_or("Expected a JSON array of library declarations")?;
    result?;
    Ok(libraries)
}
