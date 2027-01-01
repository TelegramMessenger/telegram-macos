use std::io::Write;

use telegram_formulas::*;

fn quoted(bytes: &mut Vec<u8>, text: &str) {
    write!(bytes, "{}:{text}", text.len()).unwrap();
}

fn list(bytes: &mut Vec<u8>, formula: &Formula, list_: Option<List>) {
    let Some(list_) = list_ else { return bytes.push(b'-') };
    bytes.push(b'(');
    for value in formula.atoms(list_) {
        atom(bytes, formula, value);
    }
    bytes.push(b')');
}

fn boundary(bytes: &mut Vec<u8>, delimiter: Delimiter) {
    quoted(bytes, &delimiter.character().map(String::from).unwrap_or_default());
}

fn kind(kind: Kind) -> u32 {
    match kind {
        Kind::Ordinary => 1,
        Kind::Number => 2,
        Kind::Variable => 3,
        Kind::LargeOperator => 4,
        Kind::BinaryOperator => 5,
        Kind::Relation => 7,
        Kind::Open => 8,
        Kind::Close => 9,
        Kind::Fraction => 10,
        Kind::Radical => 11,
        Kind::Punctuation => 12,
        Kind::Placeholder => 13,
        Kind::Inner => 14,
        Kind::Underline => 15,
        Kind::Overline => 16,
        Kind::Accent => 17,
        Kind::Space => 201,
        Kind::Style => 202,
        Kind::Table => 1001,
    }
}

fn letter(alignment: Alignment) -> char {
    match alignment {
        Alignment::Left => 'l',
        Alignment::Center => 'c',
        Alignment::Right => 'r',
    }
}

fn atom(bytes: &mut Vec<u8>, formula: &Formula, atom: &Atom) {
    write!(bytes, "{}.{} ", kind(atom.kind), atom.font as u8).unwrap();
    match atom.content {
        Content::Text(span) | Content::Operator { name: span, .. } => quoted(bytes, formula.text(span)),
        Content::Accent { mark, .. } => quoted(bytes, &mark.character().to_string()),
        _ => quoted(bytes, ""),
    }
    match atom.content {
        Content::Text(_) => {}
        Content::Fraction { numerator, denominator, has_rule, brackets, continued } => {
            write!(bytes, "F{}", u8::from(has_rule)).unwrap();
            let (left, right) = brackets.characters().unzip();
            quoted(bytes, &left.map(String::from).unwrap_or_default());
            quoted(bytes, &right.map(String::from).unwrap_or_default());
            bytes.push(if continued.is_some() { b'c' } else { b'n' });
            write!(bytes, "{}", letter(continued.unwrap_or(Alignment::Center))).unwrap();
            list(bytes, formula, Some(numerator));
            list(bytes, formula, Some(denominator));
        }
        Content::Radical { radicand, degree } => {
            bytes.push(b'R');
            list(bytes, formula, degree);
            list(bytes, formula, Some(radicand));
        }
        Content::Operator { limits, .. } => write!(bytes, "O{}0-", u8::from(limits != Limits::Side)).unwrap(),
        Content::Arrow { character, .. } => {
            bytes.push(b'X');
            quoted(bytes, &character.to_string());
        }
        Content::Stack { base, spacing, limits } => {
            write!(bytes, "O{}{}", u8::from(limits != Limits::Side), i32::from(spacing) * 10).unwrap();
            list(bytes, formula, Some(base));
        }
        Content::Inner { list: inner, left, right, size } => {
            bytes.push(b'I');
            boundary(bytes, left);
            boundary(bytes, right);
            match size.ems() {
                Some(ems) => write!(bytes, "{}", (ems * 10.0).round()).unwrap(),
                None => bytes.push(b'-'),
            }
            list(bytes, formula, Some(inner));
        }
        Content::Overline(inner) => {
            bytes.push(b'V');
            list(bytes, formula, Some(inner));
        }
        Content::Underline(inner) => {
            bytes.push(b'U');
            list(bytes, formula, Some(inner));
        }
        Content::Boxed(inner) => {
            bytes.push(b'B');
            list(bytes, formula, Some(inner));
        }
        Content::Accent { mark, list: inner } => {
            bytes.push(b'A');
            let family = match mark {
                Mark::Vector => "vector ",
                Mark::LeftArrow | Mark::RightArrow | Mark::BothArrow => "arrow ",
                Mark::WideHat | Mark::WideTilde => "wide ",
                _ => "regular",
            };
            write!(bytes, "{family}{}", mark.glyph_name().unwrap_or("")).unwrap();
            list(bytes, formula, Some(inner));
        }
        Content::Brace { list: inner, is_above } => {
            bytes.extend([b'E', b'0' + u8::from(is_above)]);
            list(bytes, formula, Some(inner));
        }
        Content::Phantom { list: inner, has_width, has_height } => {
            bytes.extend([b'P', b'0' + u8::from(has_width), b'0' + u8::from(has_height)]);
            list(bytes, formula, Some(inner));
        }
        Content::Resized { list: inner, left_halves, has_width, has_ascent, has_descent } => {
            let sizes = [has_width, has_ascent, has_descent].map(|is_kept| b'0' + u8::from(is_kept));
            bytes.extend([b'Z', b'0' + left_halves]);
            bytes.extend(sizes);
            list(bytes, formula, Some(inner));
        }
        Content::Crossed { list: inner, rises, falls } => {
            bytes.extend([b'X', b'0' + u8::from(rises), b'0' + u8::from(falls)]);
            list(bytes, formula, Some(inner));
        }
        Content::Middle(delimiter) => {
            bytes.push(b'M');
            boundary(bytes, delimiter);
        }
        Content::Rule { width, height, raise } => write!(bytes, "R{width} {height} {raise}").unwrap(),
        Content::Space(space) => write!(bytes, "S{}", i32::from(space) * 10).unwrap(),
        Content::Style(style) => write!(bytes, "Y{}", style as u8).unwrap(),
        Content::Table(id) => table(bytes, formula, formula.table(id)),
    }
    if atom.superscript.is_some() {
        bytes.push(b'^');
        list(bytes, formula, atom.superscript);
    }
    if atom.subscript.is_some() {
        bytes.push(b'_');
        list(bytes, formula, atom.subscript);
    }
    bytes.push(b';');
}

fn table(bytes: &mut Vec<u8>, formula: &Formula, table: &Table) {
    bytes.push(b'T');
    match table.cell_style {
        Some(style) => write!(bytes, "{}", style as u8).unwrap(),
        None => bytes.push(b'-'),
    }
    let spacing = [table.column_spacing, table.row_spacing].map(|spacing| i32::from(spacing) * 10);
    write!(bytes, " {} {} {} ", table.columns, spacing[0], spacing[1]).unwrap();
    bytes.extend(formula.alignments(table).map(|alignment| letter(alignment) as u8));
    let mut rows = 0;
    let mut starts_row = true;
    for cell in formula.cells(table) {
        if starts_row {
            bytes.push(b'{');
            rows += 1;
        }
        if cell.has_rule_above {
            bytes.push(b'=');
        }
        list(bytes, formula, Some(cell.list));
        starts_row = cell.ends_row;
        if starts_row {
            bytes.push(b'}');
        }
    }
    if table.ends_with_rule {
        bytes.push(b'=');
    }
    assert!(starts_row && rows == table.rows);
}

pub fn reading(latex: &str) -> Vec<u8> {
    let mut bytes = Vec::new();
    let authored = read_for_authoring(latex);
    match read(latex) {
        Ok(formula) => {
            bytes.push(if authored.is_some() { b'A' } else { b'R' });
            list(&mut bytes, &formula, Some(formula.root()));
        }
        Err(error) => {
            assert!(authored.is_none());
            write!(bytes, "E{} {}", error.code as u8, error.message).unwrap();
        }
    }
    bytes
}
