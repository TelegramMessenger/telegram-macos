use telegram_rich_rows::{
    Alignment, Block, Buttons, TableCell, column_widths, hugging_buttons, justified_buttons, spacing,
};

pub enum Case {
    Table { cells: Vec<TableCell>, columns: usize, empty: i64, available: i64, border: i64 },
    Justified { count: usize, available: f64, inset: f64, rtl: bool },
    Hugging { widths: Vec<f64>, alignment: Alignment, available: f64, inset: f64, rtl: bool },
    Spacing { upper: Option<Block>, lower: Option<Block> },
}

fn block(code: i64) -> Option<Block> {
    use Block::*;
    let credit = code % 2 == 1;
    Some(match code {
        0 => return None,
        1 => Unsupported,
        2 => Heading,
        3 => Paragraph,
        4 => Thinking,
        5 => List,
        6 => Details,
        7 => ButtonRow,
        8 => Anchor,
        9 => Cover,
        10 => ChannelBanner,
        11 => RelatedArticles,
        12 | 13 => Media { credit },
        14 | 15 => Map { credit },
        16 | 17 => File { credit },
        _ => Other,
    })
}

pub fn case(line: &str) -> Case {
    let mut words = line.split(' ');
    let kind = words.next().unwrap();
    let mut int = || words.next().unwrap().parse::<i64>().unwrap();
    let float = |bits: i64| f64::from_bits(bits as u64);
    match kind {
        "t" => {
            let (columns, empty, available, border) = (int() as usize, int(), int(), int());
            let cells = (0..int())
                .map(|_| {
                    let (row, start, end) = (int() as usize, int() as usize, int() as usize);
                    TableCell { row, columns: start..end, minimum: int(), preferred: int() }
                })
                .collect();
            Case::Table { cells, columns, empty, available, border }
        }
        "j" => Case::Justified { count: int() as usize, available: float(int()), inset: float(int()), rtl: int() != 0 },
        "h" => {
            let alignment = [Alignment::Justify, Alignment::Left, Alignment::Center, Alignment::Right][int() as usize];
            let (available, inset, rtl) = (float(int()), float(int()), int() != 0);
            let widths = (0..int()).map(|_| float(int())).collect();
            Case::Hugging { widths, alignment, available, inset, rtl }
        }
        _ => Case::Spacing { upper: block(int()), lower: block(int()) },
    }
}

fn bits(value: f64) -> String {
    if value.is_nan() { "n".to_string() } else { (value.to_bits() as i64).to_string() }
}

fn buttons(result: Buttons) -> String {
    let mut words = vec![bits(result.height)];
    for f in result.frames {
        words.extend([f.x, f.y, f.width, f.height].map(bits));
    }
    words.join(" ")
}

pub fn answer(case: &Case) -> String {
    match case {
        Case::Table { cells, columns, empty, available, border } => {
            let widths = column_widths(cells, *columns, *empty, *available, *border).unwrap();
            widths.iter().map(i64::to_string).collect::<Vec<_>>().join(" ")
        }
        &Case::Justified { count, available, inset, rtl } => buttons(justified_buttons(count, available, inset, rtl)),
        Case::Hugging { widths, alignment, available, inset, rtl } => {
            buttons(hugging_buttons(widths, *alignment, *available, *inset, *rtl))
        }
        &Case::Spacing { upper, lower } => bits(spacing(upper, lower)),
    }
}
