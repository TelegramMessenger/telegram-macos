use super::crate_file;
use super::layer::{Layer, Specifier};
use super::symbols::{Sym, Symbols};
use super::value::Value;
use crate::Error;
use std::fmt::Write;

fn escape(text: &str) -> String {
    let mut result = String::new();
    for &byte in text.as_bytes() {
        if byte.is_ascii_alphanumeric() || b"_./:{}=-".contains(&byte) {
            result.push(char::from(byte));
        } else {
            let _ = write!(result, "%{byte:02X}");
        }
    }
    result
}

fn hash(bits: impl Iterator<Item = u64>, count: usize) -> String {
    let mut state = 0xcbf2_9ce4_8422_2325u64;
    for value in bits {
        state = (state ^ value).wrapping_mul(0x0100_0000_01b3);
    }
    format!("{count}:{state:016x}")
}

fn show(value: &Value, symbols: &Symbols, as_float: bool) -> String {
    match value {
        Value::None => "none".to_string(),
        Value::Bool(flag) => format!("b{}", u8::from(*flag)),
        Value::Number(number) => format!("n{:016x}", number.to_bits()),
        Value::Str(text) => format!("s{}", escape(symbols.text(*text))),
        Value::Asset(text) => format!("a{}", escape(symbols.text(*text))),
        Value::Numbers(numbers, width) => {
            let bits: Box<dyn Iterator<Item = u64>> = if as_float {
                Box::new((0..numbers.len()).map(|index| u64::from(numbers.get_f32(index).to_bits())))
            } else {
                Box::new((0..numbers.len()).map(|index| numbers.get(index).to_bits()))
            };
            format!("N{width}:{}", hash(bits, numbers.len()))
        }
        Value::Strings(items) => {
            format!("S[{}]", items.iter().map(|&item| escape(symbols.text(item))).collect::<Vec<_>>().join(","))
        }
        Value::References(items) => format!(
            "R[{}]",
            items
                .iter()
                .map(|item| format!("{}|{}", escape(symbols.text(item.asset)), escape(symbols.text(item.prim_path))))
                .collect::<Vec<_>>()
                .join(",")
        ),
        Value::Dictionary(items) => {
            let mut entries: Vec<String> = items
                .iter()
                .map(|(key, item)| format!("{}:{}", escape(symbols.text(*key)), show(item, symbols, as_float)))
                .collect();
            entries.sort();
            format!("D{{{}}}", entries.join(","))
        }
    }
}

fn optional(symbol: Option<Sym>, symbols: &Symbols) -> String {
    symbol.map_or("-".to_string(), |symbol| escape(symbols.text(symbol)))
}

pub fn layer_text(layer: &Layer, symbols: &Symbols) -> String {
    let mut out = String::new();
    let mut lines: Vec<String> = layer
        .metadata
        .iter()
        .map(|(key, item)| format!("LM {} {}", escape(symbols.text(*key)), show(item, symbols, false)))
        .collect();
    lines.sort();
    for line in lines {
        out.push_str(&line);
        out.push('\n');
    }
    for (index, prim) in layer.prims.iter().enumerate() {
        let specifier = match prim.specifier {
            Specifier::Define => "define",
            Specifier::Over => "over",
            Specifier::Abstract => "abstract",
        };
        let children: Vec<String> = prim.children.iter().map(u32::to_string).collect();
        let _ = writeln!(
            out,
            "P {index} {} {} {specifier} {} [{}]",
            escape(symbols.text(prim.name)),
            escape(&layer.path(index as u32, symbols)),
            escape(symbols.text(prim.type_name)),
            children.join(",")
        );
        let mut metadata: Vec<String> = prim
            .metadata
            .iter()
            .map(|(key, item)| format!("PM {index} {} {}", escape(symbols.text(*key)), show(item, symbols, false)))
            .collect();
        metadata.sort();
        for line in metadata {
            out.push_str(&line);
            out.push('\n');
        }
        let mut variants: Vec<String> = Vec::new();
        for (set, names) in prim.variants.iter() {
            for (name, target) in names.iter() {
                variants.push(format!(
                    "PV {index} {} {} {target}",
                    escape(symbols.text(*set)),
                    escape(symbols.text(*name))
                ));
            }
        }
        variants.sort();
        for line in variants {
            out.push_str(&line);
            out.push('\n');
        }
        let mut properties: Vec<String> = Vec::new();
        for (name, property) in prim.properties.iter() {
            let float = super::usda::is_float_family(symbols.text(property.type_name));
            let samples: Vec<String> = property
                .samples
                .iter()
                .map(|(time, item)| format!("{:016x}:{}", time.to_bits(), show(item, symbols, float)))
                .collect();
            properties.push(format!(
                "A {index} {} rel={} over={} interp={} elem={} type={} value={} samples={}[{}] targets={}",
                escape(symbols.text(*name)),
                u8::from(property.is_relationship),
                u8::from(property.overrides_descendants),
                optional(property.interpolation, symbols),
                property.element_size.map_or("-".to_string(), |size| size.to_string()),
                escape(symbols.text(property.type_name)),
                property.value.as_ref().map_or("-".to_string(), |item| show(item, symbols, float)),
                samples.len(),
                samples.join(";"),
                property.targets.as_ref().map_or("-".to_string(), |targets| format!(
                    "[{}]",
                    targets.names().iter().map(|&target| escape(symbols.text(target))).collect::<Vec<_>>().join(",")
                ))
            ));
        }
        properties.sort();
        for line in properties {
            out.push_str(&line);
            out.push('\n');
        }
    }
    out
}

pub fn layer(bytes: &[u8]) -> Result<String, Error> {
    let mut symbols = Symbols::new();
    let layer = if crate_file::is_crate(bytes) {
        crate_file::read(bytes, &mut symbols)?
    } else {
        super::usda::parse(bytes, &mut symbols)?
    };
    Ok(layer_text(&layer, &symbols))
}

pub fn fingerprint(text: &str) -> String {
    hash(text.bytes().map(u64::from), text.len())
}
