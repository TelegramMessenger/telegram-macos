use super::message::*;

pub struct Limit {
    pub name: &'static str,
    pub within: Vec<u8>,
    pub beyond: Vec<u8>,
}

fn limit(name: &'static str, most: usize, make: impl Fn(usize) -> Draft) -> Limit {
    Limit { name, within: make(most).message(), beyond: make(most + 1).message() }
}

pub(crate) fn paragraphs(count: usize) -> Draft {
    let mut draft = Draft::default();
    (1..=count as u32).for_each(|identity| draft.run("a", Look::default(), &[part(identity, PARAGRAPH)]));
    draft
}

fn line(look: Look) -> Draft {
    let mut draft = Draft::default();
    draft.run("a", look, &[part(1, PARAGRAPH)]);
    draft
}

fn nested(kinds: &[u32], depth: usize) -> Draft {
    let mut parts: Vec<_> = (0..depth * kinds.len()).map(|at| part(at as u32 + 2, kinds[at % kinds.len()])).collect();
    parts.insert(0, part(1, PARAGRAPH));
    let mut draft = Draft::default();
    draft.run("a", Look::default(), &parts);
    draft
}

pub(crate) fn table(rows: usize, columns: usize, first_cell: u32) -> Draft {
    const SIDES: [u32; 33] = [0; 33];
    let mut draft = Draft::default();
    let table = Part { columns: &SIDES[..columns], ..part(1, TABLE) };
    for at in 0..rows * columns {
        let (row, column) = ((at / columns) as u32, (at % columns) as u32);
        let cell = Part { value: column, ..part(first_cell + at as u32, CELL) };
        let kind = if row == 0 { HEADER_ROW } else { ROW };
        draft.run("a", Look::default(), &[cell, Part { value: row, ..part(row + 2, kind) }, table]);
    }
    draft
}

fn formulas(drawn: usize, others: usize) -> Draft {
    let mut draft = Draft::default();
    for number in 0..drawn + others {
        let name = format!("TGMDMATH{number}TGMD");
        draft.run(&name, Look::default(), &[part(1, PARAGRAPH)]);
        draft.formula(&name, "x", false, (number < drawn).then_some((1, 1, [1.0, 1.0, 20.0, 1.0, 1.0])));
    }
    draft
}

fn formula(latex: &str, is_block: bool, digits: usize, picture: [f64; 5]) -> Draft {
    let mut draft = line(Look::default());
    draft.formula(&format!("TGMDMATH{}TGMD", "1".repeat(digits)), latex, is_block, Some((1, 1, picture)));
    draft
}

pub fn limits() -> Vec<Limit> {
    const PICTURE: [f64; 5] = [1.0, 1.0, 20.0, 1.0, 1.0];
    let hint = |count| -> &'static str { "h".repeat(count).leak() };
    let mut limits = vec![
        limit("units of the text", 400_000, |count| {
            let mut draft = paragraphs(count % 2);
            draft.run(&"😀".repeat(count / 2), Look::default(), &[part(9, PARAGRAPH)]);
            draft
        }),
        limit("runs", 20_000, |count| {
            let mut draft = Draft::default();
            (0..count).for_each(|_| draft.run("a", Look::default(), &[part(1, PARAGRAPH)]));
            draft
        }),
        limit("parts around a run", 127, |count| nested(&[QUOTE], count)),
        limit("parts of a message", 9_999, |count| {
            let mut draft = Draft::default();
            let quote = part(100_000, QUOTE);
            (1..=count as u32)
                .for_each(|identity| draft.run("a", Look::default(), &[part(identity, PARAGRAPH), quote]));
            draft
        }),
        limit("identities", 100_000, |identity| {
            let mut draft = Draft::default();
            draft.run("a", Look::default(), &[part(identity as u32, PARAGRAPH)]);
            draft
        }),
        limit("lists in lists", 42, |count| nested(&[ITEM, BULLETS], count)),
        limit("rows in rows", 63, |count| nested(&[ROW], count)),
        limit("blocks", 5_000, paragraphs),
        limit("blocks with anchors", 2_500, |count| {
            let mut draft = Draft::default();
            for identity in 1..=count as u32 {
                draft.run("a", Look::default(), &[Part { value: 1, ..part(identity, HEADING) }]);
            }
            draft
        }),
        limit("blocks in lists", 4_999, |count| {
            let mut draft = Draft::default();
            let (item, list) = (part(100_000, ITEM), part(99_999, BULLETS));
            (1..=count as u32)
                .for_each(|identity| draft.run("a", Look::default(), &[part(identity, PARAGRAPH), item, list]));
            draft
        }),
        limit("wide tables", 62, |rows| table(rows, 32, 10_000)),
        limit("cells", 200, |rows| table(rows, 10, 10_000)),
        limit("columns", 32, |columns| table(1, columns, 10_000)),
        limit("open tags", 32, |count| {
            let mut draft = Draft::default();
            let look = Look { style: HTML, ..Look::default() };
            (0..count).for_each(|_| draft.run("<u>", look, &[part(1, PARAGRAPH)]));
            draft.run("a", Look::default(), &[part(1, PARAGRAPH)]);
            draft
        }),
        limit("styles", 0x1FF, |style| line(Look { style: style as u32, ..Look::default() })),
        limit("bytes of a link", 8_192, |count| {
            let link = format!("https://a.b/{}", "a".repeat(count - 12));
            line(Look { link: Some(&link), ..Look::default() })
        }),
        limit("bytes of a title", 2 << 20, |count| {
            let title = "a".repeat(count);
            line(Look { title: Some(&title), ..Look::default() })
        }),
        limit("bytes of all titles", 16 << 20, |count| {
            let mut draft = Draft::default();
            let title = "a".repeat(2 << 20);
            for at in 0..=8 {
                let title = &title[..title.len().min(count - at * title.len())];
                draft.run("a", Look { title: Some(title), ..Look::default() }, &[part(1, PARAGRAPH)]);
            }
            draft
        }),
        limit("bytes of a language", 32 << 10, |count| {
            let mut draft = Draft::default();
            draft.run("a", Look::default(), &[Part { hint: Some(hint(count)), ..part(1, CODE) }]);
            draft
        }),
        limit("drawn formulas", 100, |count| formulas(count, 9)),
        limit("formulas", 200, |count| formulas(9, count - 9)),
        limit("units of a formula", 256, |count| formula(&"é".repeat(count), false, 1, PICTURE)),
        limit("units of a block formula", 4_096, |count| formula(&"é".repeat(count), true, 1, PICTURE)),
        limit("units of all formulas", 20_000, |count| {
            let mut draft = line(Look::default());
            for at in 0..5 {
                let latex = "x".repeat(4_000 + if at == 4 { count - 20_000 } else { 0 });
                draft.formula(&format!("TGMDMATH{at}TGMD"), &latex, true, None);
            }
            draft
        }),
        limit("digits of a formula", 20, |count| formula("x", false, count, PICTURE)),
        limit("bytes of pictures", 1, |count| {
            let mut draft = formula("x", false, 1, PICTURE);
            let height = 2_047 + count as u32;
            draft.formula("TGMDMATH2TGMD", "x", false, Some((2_048, height - 1, PICTURE)));
            draft.formula("TGMDMATH3TGMD", "x", false, Some((2_047, 1, PICTURE)));
            draft
        }),
        limit("size of a letter", 256, |size| formula("x", false, 1, [1.0, 1.0, size as f64, 1.0, 1.0])),
        limit("height of a formula", 2, |height| formula("x", false, 1, [1.0, 1.0, 20.0, height as f64 - 1.0, 1.0])),
    ];
    let numbers = [("smallest letter", 1.0, 0.99), ("letter", 20.0, f64::NAN)];
    for (name, within, beyond) in numbers {
        let make = |size| formula("x", false, 1, [1.0, 1.0, size, 1.0, 1.0]).message();
        limits.push(Limit { name, within: make(within), beyond: make(beyond) });
    }
    limits
}
