use std::collections::{HashMap, HashSet, VecDeque};

#[derive(Clone, Copy, Debug)]
pub struct Answer<'a> {
    pub id: &'a str,
    pub reply_to: Option<&'a str>,
    pub timestamp: i64,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Node {
    pub message: usize,
    pub parent: Option<usize>,
    pub depth: usize,
    pub replies: usize,
    pub children: Vec<usize>,
}

#[derive(Debug, Default, Eq, PartialEq)]
pub struct Thread {
    pub root: Option<usize>,
    pub nodes: Vec<Node>,
    pub depth: usize,
    pub truncated: bool,
}

#[must_use]
pub fn thread(messages: &[Answer<'_>], root: &str, most_depth: i64, most_nodes: i64) -> Option<Thread> {
    let mut ids = messages.iter().flat_map(|message| [Some(message.id), message.reply_to]).flatten();
    if !root.is_ascii() || !ids.all(str::is_ascii) {
        return None;
    }
    let most_depth = most_depth.clamp(1, 8) as usize;
    let most_nodes = most_nodes.clamp(1, 200) as usize;
    let mut found = None;
    let mut answers: HashMap<&str, Vec<usize>> = HashMap::new();
    for (index, message) in messages.iter().enumerate() {
        if message.id == root {
            found = Some(index);
        }
        if let Some(parent) = message.reply_to.filter(|&parent| parent != message.id) {
            answers.entry(parent).or_default().push(index);
        }
    }
    let Some(first) = found else { return Some(Thread::default()) };
    for children in answers.values_mut() {
        children.sort_by_key(|&index| (messages[index].timestamp, messages[index].id));
    }
    let mut visited = HashSet::from([messages[first].id]);
    let mut queue = VecDeque::from([(first, None, 0)]);
    let mut thread = Thread { root: Some(first), ..Thread::default() };
    while let Some((message, parent, depth)) = queue.pop_front() {
        let id = messages[message].id;
        let direct: Vec<usize> = answers
            .get(id)
            .into_iter()
            .flatten()
            .copied()
            .filter(|&child| !visited.contains(messages[child].id))
            .collect();
        if direct.is_empty() {
            answers.remove(id);
        }
        let mut admitted = Vec::new();
        if depth < most_depth {
            for &child in &direct {
                if visited.len() >= most_nodes {
                    thread.truncated = true;
                    break;
                }
                visited.insert(messages[child].id);
                admitted.push(child);
                queue.push_back((child, Some(message), depth + 1));
            }
        } else if !direct.is_empty() {
            thread.truncated = true;
        }
        thread.depth = thread.depth.max(depth);
        thread.nodes.push(Node { message, parent, depth, replies: direct.len(), children: admitted });
    }
    Some(thread)
}
