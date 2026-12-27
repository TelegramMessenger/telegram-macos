use loom_compiler::{Document, Node, NodeKind, Prop, PropKey, PropValue, Record, Value};
use loom_wire_bytes::decode_base64;
use telegram_compile_messages::*;

pub fn document(nodes: Vec<Node>) -> Document {
    Document {
        title: "".into(),
        state: vec![],
        exprs: vec![],
        actions: vec![],
        nodes,
        root: 0,
        functions: vec![],
        handlers: vec![],
        sources: Box::default(),
        meta: Record::empty(),
        extra: None,
    }
}

pub fn request(source: &[u8]) -> Request<'_> {
    Request {
        profile: Profile::Widget,
        trust: Trust::Untrusted,
        source,
        checks: false,
        reads: false,
        source_id: None,
        prelude: None,
        modules: Some(vec![]),
    }
}

fn round_trip(tag: &str, input: &[u8]) -> Result<Vec<u8>, Refusal> {
    let req = request(&[]);
    match tag {
        "0" => Request::decode(input)?.encode(),
        "1" | "2" | "3" => Reply::decode(input, &req)?.encode(&req),
        "4" => EditRequest::decode(input, 1024)?.encode(1024),
        "5" => EditReply::decode(input, 1024)?.encode(1024),
        "6" => SkinRequest::decode(input)?.encode(),
        "7" => DeveloperCall::decode(input)?.encode(),
        _ => panic!("unknown fixture"),
    }
}

pub fn tilemap(width: i64) -> Value {
    let set = Value::Record(Record::from_pairs([("pixels".into(), Value::Record(Record::empty()))]));
    Value::Record(Record::from_pairs([
        ("w".into(), Value::Int(width)),
        ("h".into(), Value::Int(2)),
        ("tw".into(), Value::Int(16)),
        ("th".into(), Value::Int(16)),
        ("tilesets".into(), Value::List(vec![set].into())),
        ("layers".into(), Value::List(vec![].into())),
    ]))
}

pub fn agrees(line: &str) -> bool {
    let (tag, rest) = line.split_once(' ').unwrap();
    let (profile, node, expected) = match tag {
        "v" => {
            let mut parts = rest.splitn(4, ' ');
            let profile = [Sandbox::Plugin, Sandbox::Background, Sandbox::Widget, Sandbox::Overlay]
                [parts.next().unwrap().parse::<usize>().unwrap()];
            let kind = parts.next().unwrap().parse::<u8>().unwrap();
            let key = parts.next().unwrap().parse::<u16>().unwrap();
            let Some(&kind) = NodeKind::ALL.iter().find(|&&k| k as u8 == kind) else {
                return false;
            };
            let Some(&key) = PropKey::ALL.iter().find(|&&k| k as u16 == key) else {
                return false;
            };
            (profile, Node::new(kind, vec![Prop::new(key, PropValue::Binding(0))], vec![]), parts.next().unwrap())
        }
        "m" => {
            let (width, expected) = rest.split_once(' ').unwrap();
            let map = tilemap(width.parse().unwrap());
            let fields = Record::from_pairs([("kind".into(), Value::string("tilemap")), ("map".into(), map)]);
            (
                Sandbox::Widget,
                Node::new(
                    NodeKind::Rect,
                    vec![Prop::new(PropKey::Game, PropValue::Constant(Value::Record(fields)))],
                    vec![],
                ),
                expected,
            )
        }
        "p" => {
            let (bits, expected) = rest.split_once(' ').unwrap();
            let fields = Record::from_pairs([("size".into(), Value::Double(f64::from_bits(bits.parse().unwrap())))]);
            (
                Sandbox::Widget,
                Node::new(
                    NodeKind::Particles,
                    vec![Prop::new(PropKey::Particles, PropValue::Constant(Value::Record(fields)))],
                    vec![],
                ),
                expected,
            )
        }
        _ => {
            let (data, expected) = rest.split_once(' ').unwrap();
            let data = decode_base64(data.as_bytes()).unwrap();
            let actual = round_trip(tag, &data);
            return if expected == "-" {
                actual.is_err()
            } else {
                actual == Ok(decode_base64(expected.as_bytes()).unwrap())
            };
        }
    };
    let doc = document(vec![node]);
    let result = if profile == Sandbox::Widget { widget::violation(&doc, 0) } else { profile.rules().violation(&doc) };
    result.as_deref().unwrap_or("-") == expected
}
