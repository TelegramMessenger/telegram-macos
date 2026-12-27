use std::io::{Read, Write};
use telegram_message_search::{Answer, thread};

fn main() {
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    if std::env::args().nth(1).as_deref() == Some("time") {
        let (root, most_depth, most_nodes, messages) = case(&mut input.lines()).unwrap();
        let mut best = u128::MAX;
        for _ in 0..25 {
            let start = std::time::Instant::now();
            assert!(std::hint::black_box(thread(&messages, root, most_depth, most_nodes)).is_some());
            best = best.min(start.elapsed().as_nanos());
        }
        println!("{:.1}", best as f64 / 1000.0);
        return;
    }
    let mut lines = input.lines();
    let mut output = String::new();
    while let Some((root, most_depth, most_nodes, messages)) = case(&mut lines) {
        let tree = thread(&messages, root, most_depth, most_nodes).unwrap();
        let id = |index: usize| messages[index].id;
        for node in &tree.nodes {
            let children: Vec<&str> = node.children.iter().map(|&child| id(child)).collect();
            output += &format!(
                "[{} {} {} {} {} {}]",
                id(node.message),
                node.parent.map_or("-", id),
                node.depth,
                node.replies,
                children.join(","),
                node.message
            );
        }
        let found = tree.root.map_or("-".to_owned(), |index| index.to_string());
        output += &format!(" {found} {} {} {}\n", tree.nodes.len(), tree.depth, tree.truncated);
    }
    std::io::stdout().write_all(output.as_bytes()).unwrap();
}

type Case<'a> = (&'a str, i64, i64, Vec<Answer<'a>>);

fn case<'a>(lines: &mut std::str::Lines<'a>) -> Option<Case<'a>> {
    let mut head = lines.next()?.split(' ');
    let root = head.next()?;
    let most_depth = head.next()?.parse().ok()?;
    let most_nodes = head.next()?.parse().ok()?;
    let count: usize = head.next()?.parse().ok()?;
    let messages = lines
        .take(count)
        .map(|line| {
            let mut words = line.split(' ');
            let id = words.next().unwrap();
            let reply_to = Some(words.next().unwrap()).filter(|&word| word != "-");
            Answer { id, reply_to, timestamp: words.next().unwrap().parse().unwrap() }
        })
        .collect();
    Some((root, most_depth, most_nodes, messages))
}
