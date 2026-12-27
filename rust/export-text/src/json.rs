use crate::escape::write_json;
use crate::number::{write_integer, write_number};

const DEEPEST: usize = 512;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Node<'a> {
    Null,
    Bool(bool),
    Integer(i64),
    Number(f64),
    Text(&'a str),
    List(usize),
    Object(usize),
}

#[derive(Default)]
struct Writer {
    ends: Vec<usize>,
    keys: Vec<usize>,
}

fn end(nodes: &[Node], ends: &[usize], index: usize) -> Option<usize> {
    let mut next = index + 1;
    match nodes[index] {
        Node::List(count) => {
            for _ in 0..count {
                next = *ends.get(next)?;
            }
        }
        Node::Object(count) => {
            for _ in 0..count {
                if !matches!(nodes.get(next), Some(Node::Text(_))) {
                    return None;
                }
                next = *ends.get(next + 1)?;
            }
        }
        Node::Number(value) if !value.is_finite() => return None,
        _ => {}
    }
    Some(next)
}

fn key<'a>(nodes: &[Node<'a>], index: usize) -> &'a str {
    if let Node::Text(key) = nodes[index] { key } else { "" }
}

fn new_line(depth: usize, out: &mut Vec<u8>) {
    out.push(b'\n');
    out.resize(out.len() + depth * 2, b' ');
}

impl Writer {
    fn write(&mut self, nodes: &[Node], out: &mut Vec<u8>) {
        let start = out.len();
        self.keys.clear();
        if !(self.measure(nodes) && self.write_node(nodes, 0, 1, out)) {
            out.truncate(start);
            let is_list = matches!(nodes.first(), Some(Node::List(_)));
            out.extend_from_slice(if is_list { b"[]" } else { b"{}" });
        }
    }

    fn measure(&mut self, nodes: &[Node]) -> bool {
        self.ends.clear();
        self.ends.resize(nodes.len(), 0);
        for index in (0..nodes.len()).rev() {
            let Some(end) = end(nodes, &self.ends, index) else { return false };
            self.ends[index] = end;
        }
        matches!(nodes.first(), Some(Node::List(_) | Node::Object(_))) && self.ends[0] == nodes.len()
    }

    fn write_node(&mut self, nodes: &[Node], index: usize, depth: usize, out: &mut Vec<u8>) -> bool {
        match nodes[index] {
            Node::Null => out.extend_from_slice(b"null"),
            Node::Bool(value) => out.extend_from_slice(if value { b"true" } else { b"false" }),
            Node::Integer(value) => write_integer(value, out),
            Node::Number(value) => write_number(value, out),
            Node::Text(text) => write_json(text, out),
            Node::List(count) => return self.write_list(nodes, index, count, depth, out),
            Node::Object(count) => return self.write_object(nodes, index, count, depth, out),
        }
        true
    }

    fn write_list(&mut self, nodes: &[Node], index: usize, count: usize, depth: usize, out: &mut Vec<u8>) -> bool {
        let mut next = index + 1;
        out.push(b'[');
        for number in 0..count {
            separate(number == 0, depth, out);
            if depth == DEEPEST || !self.write_node(nodes, next, depth + 1, out) {
                return false;
            }
            next = self.ends[next];
        }
        close(count == 0, depth, b']', out);
        true
    }

    fn write_object(&mut self, nodes: &[Node], index: usize, count: usize, depth: usize, out: &mut Vec<u8>) -> bool {
        let start = self.keys.len();
        let mut next = index + 1;
        for _ in 0..count {
            self.keys.push(next);
            next = self.ends[next + 1];
        }
        let keys = &mut self.keys[start..];
        if !keys.is_sorted_by_key(|&index| key(nodes, index)) {
            keys.sort_unstable_by_key(|&index| (key(nodes, index), index));
        }
        out.push(b'{');
        for number in 0..count {
            let index = self.keys[start + number];
            separate(number == 0, depth, out);
            write_json(key(nodes, index), out);
            out.extend_from_slice(b" : ");
            if depth == DEEPEST || !self.write_node(nodes, index + 1, depth + 1, out) {
                return false;
            }
        }
        self.keys.truncate(start);
        close(count == 0, depth, b'}', out);
        true
    }
}

fn separate(is_first: bool, depth: usize, out: &mut Vec<u8>) {
    if !is_first {
        out.push(b',');
    }
    new_line(depth, out);
}

fn close(is_empty: bool, depth: usize, bracket: u8, out: &mut Vec<u8>) {
    if is_empty {
        out.push(b'\n');
    }
    new_line(depth - 1, out);
    out.push(bracket);
}

pub struct JsonText {
    out: Vec<u8>,
    writer: Writer,
    has_open_chats: bool,
    has_chats: bool,
    has_messages: bool,
}

impl JsonText {
    pub fn new(about: &str) -> Self {
        let mut text = Self {
            out: b"{\n".to_vec(),
            writer: Writer::default(),
            has_open_chats: false,
            has_chats: false,
            has_messages: false,
        };
        text.field("about", about);
        text
    }

    fn put(&mut self, text: &str) {
        self.out.extend_from_slice(text.as_bytes());
    }

    fn field(&mut self, name: &str, value: &str) {
        write_json(name, &mut self.out);
        self.put(": ");
        write_json(value, &mut self.out);
    }

    pub fn section(&mut self, name: &str, value: &[Node]) {
        self.put(",\n");
        write_json(name, &mut self.out);
        self.put(": ");
        self.writer.write(value, &mut self.out);
    }

    pub fn begin_chats(&mut self, about: &str) {
        self.put(",\n\"chats\": {\n");
        self.field("about", about);
        self.put(",\n\"list\": [");
        (self.has_open_chats, self.has_chats) = (true, false);
    }

    pub fn begin_chat(&mut self, name: &str, kind: &str, id: i64) {
        self.put(if self.has_chats { ",\n{\n" } else { "\n{\n" });
        self.field("name", name);
        self.put(",\n");
        self.field("type", kind);
        self.put(",\n\"id\": ");
        write_integer(id, &mut self.out);
        self.put(",\n\"messages\": [");
        (self.has_chats, self.has_messages) = (true, false);
    }

    pub fn message(&mut self, message: &[Node]) {
        self.put(if self.has_messages { ",\n" } else { "\n" });
        self.has_messages = true;
        self.writer.write(message, &mut self.out);
    }

    pub fn end_chat(&mut self) {
        self.put("]\n}");
    }

    pub fn end_chats(&mut self) {
        if self.has_open_chats {
            self.put("\n]\n}");
            self.has_open_chats = false;
        }
    }

    pub fn finish(&mut self) {
        self.end_chats();
        self.put("\n}\n");
    }

    pub fn bytes(&self) -> &[u8] {
        &self.out
    }

    pub fn clear(&mut self) {
        self.out.clear();
    }
}
