//! The plain forms of `\num`, `\si` and `\SI` of siunitx, rewritten as ordinary math.

const PREFIXES: [(&str, &str); 12] = [
    ("pico", "p"), ("nano", "n"), ("micro", "\\mu "), ("milli", "m"), ("centi", "c"), ("deci", "d"), ("deca", "da"),
    ("hecto", "h"), ("kilo", "k"), ("mega", "M"), ("giga", "G"), ("tera", "T"),
];

const UNITS: [(&str, &str); 23] = [
    ("metre", "m"), ("meter", "m"), ("second", "s"), ("gram", "g"), ("kilogram", "kg"), ("kelvin", "K"), ("mole", "mol"),
    ("ampere", "A"), ("candela", "cd"), ("hertz", "Hz"), ("newton", "N"), ("joule", "J"), ("watt", "W"),
    ("pascal", "Pa"), ("volt", "V"), ("coulomb", "C"), ("litre", "L"), ("liter", "L"), ("hour", "h"),
    ("minute", "min"), ("percent", "\\%"), ("ohm", "\\Omega "), ("degreeCelsius", "{}^{\\circ}C"),
];

fn found(table: &[(&str, &'static str)], name: &str) -> Option<&'static str> {
    table.iter().find(|entry| entry.0 == name).map(|entry| entry.1)
}

/// A number with an optional decimal comma, `+-` and an exponent after `e`.
pub(crate) fn number(source: &str) -> String {
    let source = source.replace("+-", "\\pm ").replace(',', "{,}");
    let exponent = source.split_once(['e', 'E']).filter(|(_, power)| {
        let digits = power.strip_prefix(['+', '-']).unwrap_or(power);
        !digits.is_empty() && digits.bytes().all(|byte| byte.is_ascii_digit())
    });
    match exponent {
        Some(("", power)) => format!("10^{{{power}}}"),
        Some((mantissa, power)) => format!("{mantissa}\\times 10^{{{power}}}"),
        None => source,
    }
}

/// A unit written as letters, as in `kg.m/s^2`, or with commands, as in `\kilo\metre\per\second`.
pub(crate) fn unit(source: &str) -> Option<String> {
    let mut out = String::from("\\mathrm{");
    let (mut rest, mut divides, mut after_prefix) = (source.trim(), false, false);
    while let Some(character) = rest.chars().next() {
        let mut length = character.len_utf8();
        if character == '\\' {
            let word = rest[1..].find(|next: char| !next.is_ascii_alphabetic()).unwrap_or(rest.len() - 1);
            length += word;
            let name = &rest[1..length];
            if name == "per" {
                divides = true;
            } else if name == "squared" || name == "cubed" {
                let power = if name == "squared" { 2 } else { 3 };
                match out.strip_suffix("^{-1}").map(str::len) {
                    Some(end) => {
                        out.truncate(end);
                        out.push_str(&format!("^{{-{power}}}"));
                    }
                    None => out.push_str(&format!("^{{{power}}}")),
                }
            } else {
                let prefix = found(&PREFIXES, name);
                let written = prefix.or_else(|| found(&UNITS, name))?;
                if !after_prefix && out.len() > "\\mathrm{".len() {
                    out.push_str("\\,");
                }
                out.push_str(written);
                after_prefix = prefix.is_some();
                if !after_prefix && std::mem::take(&mut divides) {
                    out.push_str("^{-1}");
                }
            }
        } else if character == '.' || character == '~' {
            out.push_str("\\,");
        } else if character == '%' {
            out.push_str("\\%");
        } else {
            out.push(character);
        }
        rest = &rest[length..];
    }
    out.push('}');
    Some(out)
}
