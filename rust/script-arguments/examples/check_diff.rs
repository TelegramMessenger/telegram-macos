use std::io::{BufRead, BufWriter, Write};
use std::time::Instant;
use telegram_script_arguments::{
    Kind, LinkTarget, Parameter, PeerId, Value, chat_cursor, check, day_date, media_id, message_cursor, message_id,
    message_link, peer_id, without_hidden,
};

fn plain(hex: &str) -> String {
    let bytes = (0..hex.len() / 2).filter_map(|i| u8::from_str_radix(hex.get(2 * i..2 * i + 2)?, 16).ok()).collect();
    String::from_utf8(bytes).unwrap_or_default()
}

enum Node {
    Null,
    Bool(bool),
    Int(i64),
    Text(String),
    List(Vec<Node>),
    Other,
}

fn node<'a>(tokens: &mut impl Iterator<Item = &'a str>) -> Option<Node> {
    let token = tokens.next()?;
    let rest = token.get(1..)?;
    Some(match token.as_bytes()[0] {
        b'n' => Node::Null,
        b'b' => Node::Bool(rest == "1"),
        b'i' => Node::Int(rest.parse().ok()?),
        b't' => Node::Text(plain(rest)),
        b'l' => Node::List((0..rest.parse().ok()?).map(|_| node(tokens)).collect::<Option<_>>()?),
        _ => Node::Other,
    })
}

fn value(node: &Node) -> Value<'_> {
    match node {
        Node::Null => Value::Null,
        Node::Bool(flag) => Value::Bool(*flag),
        Node::Int(number) => Value::Int(*number),
        Node::Text(text) => Value::Text(text),
        Node::List(nodes) => Value::List(nodes.iter().map(value).collect()),
        Node::Other => Value::Other,
    }
}

fn written(value: &Value, out: &mut String) {
    match value {
        Value::Null => out.push_str(" n"),
        Value::Bool(flag) => out.push_str(if *flag { " b1" } else { " b0" }),
        Value::Int(number) => out.push_str(&format!(" i{number}")),
        Value::Text(text) => {
            out.push_str(" t");
            text.bytes().for_each(|byte| out.push_str(&format!("{byte:02x}")));
        }
        Value::List(values) => {
            out.push_str(&format!(" l{}", values.len()));
            values.iter().for_each(|value| written(value, out));
        }
        Value::Other => out.push_str(" o"),
    }
}

/// Every field of everything the seven readers take out of one text.
fn read(text: &str, out: &mut String) {
    if let Some(p) = peer_id(text) {
        out.push_str(&format!(" P{},{}", p.namespace, p.id));
    }
    if let Some(m) = message_id(text) {
        out.push_str(&format!(" M{},{},{},{}", m.peer.namespace, m.peer.id, m.namespace, m.id));
    }
    if let Some(m) = media_id(text) {
        out.push_str(&format!(" E{},{}", m.namespace, m.id));
    }
    if let Some(d) = day_date(text) {
        out.push_str(&format!(" D{},{},{}", d.year, d.month, d.day));
    }
    if let Some(c) = message_cursor(text) {
        let m = c.message;
        out.push_str(&format!(" U{},{},{},{},{}", m.peer.namespace, m.peer.id, m.namespace, m.id, c.timestamp));
    }
    if let Some(c) = chat_cursor(text) {
        let pin = c.pin_index.map_or("-".to_owned(), |pin| pin.to_string());
        let (namespace, peer) = (c.peer.namespace, c.peer.id);
        out.push_str(&format!(" C{namespace},{peer},{pin},{},{},{}", c.namespace, c.message, c.timestamp));
    }
    if let Some(l) = message_link(text) {
        let target = match l.target {
            LinkTarget::Username(name) => format!("u{name}"),
            LinkTarget::Channel(id) => format!("c{id}"),
        };
        let thread = l.thread.map_or("-".to_owned(), |thread| thread.to_string());
        out.push_str(&format!(" L{target},{},{thread}", l.message));
    }
}

fn fields(value: &Value, out: &mut String) {
    match value {
        Value::Text(text) => read(text, out),
        Value::List(values) => values.iter().for_each(|value| fields(value, out)),
        _ => {}
    }
}

fn parsed(line: &str) -> (Vec<Parameter>, Vec<Node>, Vec<String>) {
    let columns: Vec<&str> = line.split('\t').collect();
    let parameters = columns[0]
        .split(',')
        .filter_map(|field| {
            let (kind, flags) = field.split_once(':')?;
            let flags: u8 = flags.parse().ok()?;
            let kind = Kind::ALL[kind.parse::<usize>().ok()?];
            Some(Parameter { kind, omittable: flags & 1 == 1, nullable: flags & 2 == 2 })
        })
        .collect();
    let mut tokens = columns[1].split(' ').filter(|token| !token.is_empty());
    let nodes = std::iter::from_fn(|| node(&mut tokens)).collect();
    let hidden = columns[2].split(' ').filter(|token| !token.is_empty()).map(plain).collect();
    (parameters, nodes, hidden)
}

/// The answer to one line, as compare.py writes it.
pub fn replay(line: &str) -> String {
    let (parameters, nodes, hidden) = parsed(line);
    let values: Vec<Value> = nodes.iter().map(value).collect();
    let is_hidden = |peer: PeerId| hidden.iter().any(|one| *one == format!("peer:{}:{}", peer.namespace, peer.id));
    let mut text = "no".to_owned();
    if check(&parameters, &values) {
        text = "yes".to_owned();
        match without_hidden(&parameters, &values, &is_hidden) {
            Some(visible) => visible.iter().for_each(|value| written(value, &mut text)),
            None => text.push_str(" hidden"),
        }
    }
    text.push('|');
    values.iter().for_each(|value| fields(value, &mut text));
    text
}

fn main() {
    let bench = std::env::args().any(|argument| argument == "bench");
    let mut out = BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let (parameters, nodes, _) = parsed(&line);
        let values: Vec<Value> = nodes.iter().map(value).collect();
        if bench {
            let reps = (4_000_000 / (line.len() + 400)).max(1);
            let mut times: Vec<f64> = (0..15)
                .map(|_| {
                    let start = Instant::now();
                    for _ in 0..reps {
                        std::hint::black_box(check(&parameters, std::hint::black_box(&values)));
                    }
                    start.elapsed().as_secs_f64() * 1e6 / reps as f64
                })
                .collect();
            times.sort_by(f64::total_cmp);
            let _ = writeln!(out, "{:.3}", times[7]);
            continue;
        }
        let _ = writeln!(out, "{}", replay(&line));
    }
}
