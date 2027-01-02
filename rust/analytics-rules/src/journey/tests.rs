use crate::journey::*;

pub(crate) fn describe(mut bytes: &[u8]) -> String {
    fn byte(bytes: &mut &[u8]) -> u8 {
        let (first, rest) = bytes.split_first().unwrap();
        *bytes = rest;
        *first
    }
    fn name<'a>(bytes: &mut &'a [u8]) -> &'a str {
        let length = usize::from(byte(bytes));
        let (name, rest) = bytes.split_at(length);
        *bytes = rest;
        std::str::from_utf8(name).unwrap()
    }
    let mut out = Vec::new();
    while !bytes.is_empty() {
        out.push(match byte(&mut bytes) {
            SET => {
                let key = name(&mut bytes);
                match byte(&mut bytes) {
                    0 => format!("{key}=nil"),
                    1 => format!("{key}={}", byte(&mut bytes)),
                    _ => format!("{key}={}", name(&mut bytes)),
                }
            }
            STEP => name(&mut bytes).to_owned(),
            FINISH => format!("!{}", name(&mut bytes)),
            DISCARD => "discard".to_owned(),
            _ => format!("granted {}", byte(&mut bytes)),
        });
    }
    out.join(" ")
}

pub(crate) fn text(event: u8, text: &str) -> Vec<u8> {
    let mut message = vec![event];
    message.extend_from_slice(&(text.len() as u32).to_le_bytes());
    message.extend_from_slice(text.as_bytes());
    message
}
