use telegram_image_wire::*;

fn bytes(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn sorted(value: &mut Property) {
    match value {
        Property::Dictionary(fields) => {
            fields.sort_by(|a, b| a.0.as_bytes().cmp(b.0.as_bytes()));
            fields.iter_mut().for_each(|(_, value)| sorted(value));
        }
        Property::Array(items) => items.iter_mut().for_each(sorted),
        _ => {}
    }
}

pub fn answer(line: &str) -> String {
    let (kind, head) = line.split_once(' ').unwrap();
    let head = bytes(head);
    if kind == "q" {
        return match Request::decode(&head) {
            None => "refused".to_string(),
            Some(request) => format!("{} {}", u8::from(request.has_valid_options()), hex(&request.encode())),
        };
    }
    match Reply::decode(&head) {
        None => "refused".to_string(),
        Some(mut reply) => {
            reply.properties.sort_by(|a, b| a.0.as_bytes().cmp(b.0.as_bytes()));
            reply.properties.iter_mut().for_each(|(_, value)| sorted(value));
            hex(&reply.encode())
        }
    }
}
