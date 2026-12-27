use std::error::Error;

use telegram_screen_examples::{File, Index, KeyUses};

type Uses<'a> = (&'a str, Vec<Vec<i64>>, Vec<i64>);

struct Owned<'a> {
    screens: Vec<&'a str>,
    lines: Vec<&'a str>,
    lengths: Vec<usize>,
    uses: Vec<Uses<'a>>,
}

fn numbers(text: &str) -> Vec<i64> {
    text.split(',')
        .filter_map(|number| number.parse().ok())
        .collect()
}

fn answer(
    index: Option<&Index>,
    files: &[Owned],
    limit: usize,
    others: usize,
    query: &str,
) -> String {
    let query = query.replace("\\t", "\t").replace("\\n", "\n");
    let Some(found) = index.and_then(|index| index.search(&query, limit, others)) else {
        return "refused".to_string();
    };
    let examples: Vec<String> = found
        .examples
        .iter()
        .map(|e| {
            let text = files[e.file].lines[e.line_index];
            format!(
                "{};{};{};{};{};{}",
                e.screen, e.file, e.line, text, e.uses, e.key
            )
        })
        .collect();
    format!(
        "{}|{}|{}|{}|{}",
        found.keys.join(";"),
        examples.join("~"),
        found.other_screens.join(";"),
        found.screen_count,
        found.suggestions.join(";")
    )
}

pub fn run(input: &str) -> Result<String, Box<dyn Error>> {
    let mut output = String::new();
    for case in input.split("=\n").filter(|case| !case.is_empty()) {
        let mut files: Vec<Owned> = Vec::new();
        let mut queries = Vec::new();
        for line in case.lines() {
            let (kind, rest) = line.split_once('\t').unwrap_or((line, ""));
            match (kind, files.last_mut()) {
                ("F", _) => files.push(Owned {
                    screens: Vec::new(),
                    lines: Vec::new(),
                    lengths: Vec::new(),
                    uses: Vec::new(),
                }),
                ("S", Some(file)) => file.screens.push(rest),
                ("L", Some(file)) => {
                    file.lines.push(rest);
                    file.lengths.push(rest.chars().count());
                }
                ("U", Some(file)) => {
                    let mut parts = rest.split('\t');
                    let key = parts.next().unwrap_or_default();
                    let shown = parts
                        .next()
                        .unwrap_or_default()
                        .split(';')
                        .map(numbers)
                        .collect();
                    file.uses
                        .push((key, shown, numbers(parts.next().unwrap_or_default())));
                }
                _ => queries.push(rest.splitn(3, '\t').collect::<Vec<_>>()),
            }
        }
        let shown: Vec<Vec<Vec<&[i64]>>> = files
            .iter()
            .map(|file| {
                file.uses
                    .iter()
                    .map(|uses| uses.1.iter().map(Vec::as_slice).collect())
                    .collect()
            })
            .collect();
        let uses: Vec<Vec<KeyUses>> = files
            .iter()
            .zip(&shown)
            .map(|(file, shown)| {
                let pairs = file.uses.iter().zip(shown);
                pairs
                    .map(|((key, _, more), shown)| KeyUses { key, shown, more })
                    .collect()
            })
            .collect();
        let views: Vec<File> = files
            .iter()
            .zip(&uses)
            .map(|(file, uses)| File {
                screens: &file.screens,
                line_lengths: &file.lengths,
                uses,
            })
            .collect();
        let index = Index::new(&views);
        for query in queries {
            let [limit, others, text] = query[..] else {
                return Err("limit, others and query".into());
            };
            let answer = answer(
                index.as_ref(),
                &files,
                limit.parse()?,
                others.parse()?,
                text,
            );
            output.push_str(&(answer + "\n"));
        }
    }
    Ok(output)
}
