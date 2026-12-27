use std::io::{BufRead, Write};

use telegram_table_editing::{Cell, Editor, Rect, Row, Table, TableMap};

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", answer(&line.unwrap())).unwrap();
    }
}

type Block = (bool, i64);

struct Numbers(i64);

impl Editor for Numbers {
    type Id = i64;
    type Block = Block;
    type Style = i64;

    fn new_id(&mut self) -> i64 {
        self.0 += 1;
        self.0
    }

    fn paragraph(&mut self) -> Block {
        (true, self.new_id())
    }

    fn is_filler(&self, block: &Block) -> bool {
        block.0
    }
}

fn number(word: &str) -> i64 {
    word.parse().unwrap()
}

pub fn answer(line: &str) -> String {
    let (table, commands) = line.split_once('|').unwrap();
    let mut parts = table.split(';');
    let columns = parts.next().unwrap().split_whitespace().map(|w| w.parse().unwrap()).collect();
    let rows = parts
        .enumerate()
        .map(|(at, row)| {
            let mut words = row.split_whitespace();
            let height = words.next().unwrap().parse().ok();
            let cells = words
                .map(|cell| {
                    let w: Vec<&str> = cell.split(',').collect();
                    let block = |b: &&str| (b.starts_with('f'), number(&b[1..]));
                    Cell {
                        id: number(w[0]),
                        colspan: number(w[1]),
                        rowspan: number(w[2]),
                        is_header: w[3] == "1",
                        style: number(w[4]),
                        blocks: w[5..].iter().map(block).collect(),
                    }
                })
                .collect();
            Row { id: at as i64, height, cells }
        })
        .collect();
    let mut table = Table { columns, rows };
    let mut numbers = Numbers(1_000_000);
    let mut result = String::new();
    for command in commands.split(';') {
        let w: Vec<&str> = command.split(' ').collect();
        let n = |at: usize| number(w[at]);
        match w[0] {
            "ir" => table.insert_row(&mut numbers, n(1)),
            "ic" => table.insert_column(&mut numbers, n(1), n(2) as f64),
            "rr" => table.remove_row(usize::try_from(n(1)).unwrap_or(usize::MAX)),
            "rc" => table.remove_column(usize::try_from(n(1)).unwrap_or(usize::MAX)),
            "rrs" => table.remove_rows(n(1), n(2)),
            "rcs" => table.remove_columns(n(1), n(2)),
            "m" => {
                let rect = Rect { top: n(1), left: n(2), bottom: n(3), right: n(4) };
                table.merge(&mut numbers, rect);
            }
            _ => {
                if let (Ok(row), Ok(column)) = (usize::try_from(n(1)), usize::try_from(n(2))) {
                    table.split(&mut numbers, row, column);
                }
            }
        }
        result += &written(&table);
        result += if TableMap::new(&table).is_well_formed() { ";whole" } else { ";holes" };
        result.push('/');
    }
    result
}

fn written(table: &Table<i64, Block, i64>) -> String {
    let name = |id: i64| if id >= 1_000_000 { "n".to_owned() } else { id.to_string() };
    let widths: Vec<String> = table.columns.iter().map(|width| format!("{width}")).collect();
    let mut result = widths.join(" ");
    for row in &table.rows {
        let height = row.height.map_or_else(|| "-".to_owned(), |h| format!("{h}"));
        let id = if row.id >= 1_000_000 { "n".to_owned() } else { "o".to_owned() };
        result += &format!(";{id} {height}");
        for cell in &row.cells {
            let header = u8::from(cell.is_header);
            let (id, cols, rows) = (name(cell.id), cell.colspan, cell.rowspan);
            result += &format!(" {id},{cols},{rows},{header},{}", cell.style);
            for block in cell.blocks.iter() {
                let kind = if block.0 { 'f' } else { 'e' };
                result += &format!(",{kind}{}", name(block.1));
            }
        }
    }
    result
}
