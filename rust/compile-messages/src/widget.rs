use crate::Sandbox;
use loom_compiler::{
    ActionOp, Document, Instr, NodeKind, Overlap, PropKey, PropValue, Record, Trust, Value, libraries::Libraries,
};
use std::sync::OnceLock;

pub const SOURCE: usize = 64 << 10;
pub const PACKAGE: usize = 256 << 10;
pub const PACKAGE_DOCUMENTS: usize = 24;
pub const DOCUMENT: usize = 512 << 10;
pub const ELEMENTS: usize = 2048;

pub fn libraries() -> &'static Libraries {
    static WIDGET: OnceLock<Libraries> = OnceLock::new();
    WIDGET.get_or_init(|| {
        let mut granted = Libraries::default();
        for mut library in Libraries::standard()
            .all()
            .filter(|l| matches!(l.name.as_str(), "format" | "text" | "time" | "motion" | "p2d" | "g3d"))
            .cloned()
        {
            library.functions.retain(|f| f.access <= Trust::User);
            library.modifiers.clear();
            granted.declare(library);
        }
        granted
    })
}

fn charge(value: &Value, remaining: usize, depth: usize) -> Option<usize> {
    if depth > 16 {
        return None;
    }
    let left = remaining.checked_sub(32)?;
    match value {
        Value::String(s) => left.checked_sub(s.len()),
        Value::List(items) => items.iter().try_fold(left, |n, v| charge(v, n, depth + 1)),
        Value::Record(fields) => {
            fields.iter().try_fold(left, |n, (k, v)| charge(v, n.checked_sub(k.len())?, depth + 1))
        }
        _ => Some(left),
    }
}

fn action_blocks(doc: &Document) -> impl Iterator<Item = &[ActionOp]> {
    let mut pending: Vec<_> = doc.actions.iter().rev().map(|a| a.ops.as_slice()).collect();
    std::iter::from_fn(move || {
        let block = pending.pop()?;
        for op in block.iter().rev() {
            match op {
                ActionOp::Animate { ops, .. } | ActionOp::Timer { ops, .. } => pending.push(ops),
                ActionOp::IfElse { then, otherwise, .. } => {
                    pending.push(otherwise);
                    pending.push(then);
                }
                _ => {}
            }
        }
        Some(block)
    })
}

fn library_violation(doc: &Document) -> Option<String> {
    if doc.functions.is_empty() {
        return None;
    }
    let libraries = libraries();
    let check = |name: &str| match libraries.function(name).map(|f| f.access) {
        Some(Trust::Untrusted) => None,
        Some(Trust::User) => Some(format!("{name} needs user access; this screen is untrusted")),
        _ => Some(format!("unknown function {name}")),
    };
    if doc.functions.iter().all(|name| libraries.function(name).is_some_and(|f| f.access == Trust::Untrusted)) {
        return None;
    }
    let asynchronous = doc.actions.iter().any(|a| a.overlap != Overlap::Together)
        || action_blocks(doc)
            .flatten()
            .any(|op| matches!(op, ActionOp::AwaitHost { .. } | ActionOp::AwaitGroup { .. } | ActionOp::Jump { .. }));
    if asynchronous {
        let at = |i: i32| doc.functions.get(i as usize).and_then(|name| check(name));
        for instr in doc.exprs.iter().flat_map(|e| &e.code) {
            if let Instr::Host(i, _) = instr
                && let Some(message) = at(*i)
            {
                return Some(message);
            }
        }
        for source in &doc.sources {
            if let Some(message) = at(source.function) {
                return Some(message);
            }
        }
        let mut pending: Vec<_> = doc.actions.iter().rev().map(|a| a.ops.iter()).collect();
        while let Some(block) = pending.last_mut() {
            let Some(op) = block.next() else {
                pending.pop();
                continue;
            };
            let violation = match op {
                ActionOp::Host { function, .. } | ActionOp::AwaitHost { function, .. } => at(*function),
                ActionOp::AwaitGroup { branches, .. } => branches.iter().find_map(|b| at(b.function)),
                ActionOp::Animate { ops, .. } => {
                    pending.push(ops.iter());
                    None
                }
                ActionOp::IfElse { then, otherwise, .. } => {
                    pending.push(otherwise.iter());
                    pending.push(then.iter());
                    None
                }
                _ => None,
            };
            if violation.is_some() {
                return violation;
            }
        }
    }
    doc.functions.iter().find_map(|name| check(name))
}

pub fn violation(doc: &Document, encoded_bytes: usize) -> Option<String> {
    if let Some(message) = library_violation(doc) {
        return Some(message);
    }
    if doc.nodes.len() > 1024
        || doc.exprs.len() > 4096
        || doc.actions.len() > 512
        || doc.state.len() > 128
        || doc.sources.len() > 12
        || encoded_bytes > DOCUMENT
        || doc.state.iter().try_fold(512 << 10, |n, s| charge(&s.initial, n, 0)).is_none()
    {
        return Some(
            "Widget exceeds 1024 views, 4096 expressions, 512 actions, 128 slots, 12 sources or 512 KiB compiled"
                .into(),
        );
    }
    if let Some(message) = Sandbox::Widget.rules().violation(doc) {
        return Some(message);
    }
    if !doc.vectors().is_empty()
        || doc.nodes.iter().any(|node| {
            node.props.iter().any(|prop| match prop.key {
                PropKey::Game => !game(&prop.value, doc),
                PropKey::Particles => !particles(&prop.value),
                PropKey::Image => node.kind == NodeKind::Particles,
                PropKey::Node3d => !procedural(&prop.value, doc),
                _ => false,
            })
        })
    {
        return Some(
            "Widget uses an unsupported view, effect or asset. Use procedural game art and SF Symbols.".into(),
        );
    }
    let mut emitters = 0;
    let mut maps = 0;
    let mut effects = [false; 1024];
    for (index, node) in doc.nodes.iter().enumerate() {
        let emitter = node.kind == NodeKind::Particles || node.prop(PropKey::Particles).is_some();
        let map = node.prop(PropKey::Game).is_some_and(|p| asset(p, doc, false).is_some());
        emitters += usize::from(emitter);
        maps += usize::from(map);
        effects[index] = emitter || map;
    }
    if emitters > 4 || maps > 1 || (emitters + maps > 0 && repeats(doc, &effects)) {
        return Some("Use at most four procedural emitters and one tilemap, outside loops".into());
    }
    action_blocks(doc).any(|ops| ops.len() > 128).then(|| "Widget action exceeds 128 operations".into())
}

fn repeats(doc: &Document, effects: &[bool]) -> bool {
    let mut seen = [false; 1024];
    let mut pending = Vec::new();
    for node in &doc.nodes {
        if matches!(node.kind, NodeKind::ForEach | NodeKind::List) {
            pending.extend_from_slice(&node.children);
        }
    }
    while let Some(i) = pending.pop() {
        let i = i as usize;
        let Some(node) = doc.nodes.get(i) else {
            return true;
        };
        if effects[i] {
            return true;
        }
        if !std::mem::replace(&mut seen[i], true) {
            pending.extend_from_slice(&node.children);
        }
    }
    false
}

fn procedural(prop: &PropValue, doc: &Document) -> bool {
    match prop {
        PropValue::Constant(Value::Record(fields)) => {
            fields.get("asset").is_none() && fields.get("kind").and_then(Value::as_str) != Some("model")
        }
        PropValue::Expr(i) => {
            let last = doc.exprs.get(*i as usize).and_then(|e| e.code.last());
            matches!(last,Some(Instr::MakeRecord(keys)) if !keys.iter().any(|k| &**k=="asset"))
        }
        _ => false,
    }
}

fn particles(prop: &PropValue) -> bool {
    let PropValue::Constant(Value::Record(fields)) = prop else {
        return false;
    };
    fields.iter().all(|(key, value)| {
        let bound = match &**key {
            "engine" | "file" | "image" | "cells" => return false,
            "size" => 32.0,
            "lifetime" => 5.0,
            "lifetimeRange" => 2.0,
            "birthRate" => 100.0,
            _ => return value.as_double().is_none_or(|v| v.abs() <= 1000.0),
        };
        value.as_double().is_some_and(|v| v.abs() <= bound)
    })
}

fn asset<'a>(prop: &'a PropValue, doc: &'a Document, sheet: bool) -> Option<&'a Record> {
    let (kind, key, other) = if sheet { ("sprite", "sheet", "map") } else { ("tilemap", "map", "sheet") };
    match prop {
        PropValue::Constant(Value::Record(fields))
            if fields.get("kind")?.as_str()? == kind && fields.get(other).is_none() =>
        {
            fields.get(key)?.as_record()
        }
        PropValue::Expr(i) => {
            let [Instr::Push(Value::String(name)), .., Instr::Push(Value::Record(fields)), Instr::MakeRecord(keys)] =
                doc.exprs.get(*i as usize)?.code.as_slice()
            else {
                return None;
            };
            (&**name == kind
                && &**keys.first()? == "kind"
                && &**keys.last()? == key
                && !keys.iter().any(|k| &**k == other))
            .then_some(fields)
        }
        _ => None,
    }
}

fn game(prop: &PropValue, doc: &Document) -> bool {
    let pixels = |r: &Record| matches!(r.get("pixels"), Some(Value::Record(_)));
    if asset(prop, doc, true).is_some_and(pixels) {
        return true;
    }
    let Some(map) = asset(prop, doc, false) else {
        return false;
    };
    let n = |key| map.get(key).and_then(Value::as_int).unwrap_or(0);
    let w = n("w");
    (1..=8192).contains(&w)
        && (1..=8192 / w).contains(&n("h"))
        && (1..=16).contains(&n("tw"))
        && (1..=16).contains(&n("th"))
        && map
            .get("tilesets")
            .and_then(Value::as_list)
            .is_some_and(|sets| !sets.is_empty() && sets.iter().all(|s| s.as_record().is_some_and(pixels)))
        && map.get("layers").and_then(Value::as_list).is_some_and(|layers| layers.len() <= 4)
}
