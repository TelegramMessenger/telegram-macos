use telegram_lottie_request::*;

fn bytes(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let operation: u32 = fields.next().unwrap().parse().unwrap();
    let body = bytes(fields.next().unwrap());
    let reply = bytes(fields.next().unwrap());
    let duration = f64::from_bits(fields.next().unwrap().parse().unwrap());
    let operation = Operation::from_raw(operation).unwrap();
    let request = match Request::decode(operation, &body) {
        None => "refused".to_string(),
        Some(request) => {
            let encoded = request.encode().unwrap();
            let target = request.operation() as u32;
            format!("{target}:{}:{}", hex(&encoded), u8::from(request.accepts_reply(&reply)))
        }
    };
    let open = OpenReply::decode(&reply).map_or("-".to_string(), |reply| hex(&reply.encode().unwrap()));
    let frame_bytes = reply.len().saturating_sub(TIMING_BYTES);
    let timing = render_duration(&reply, frame_bytes).map_or(-1, |seconds| seconds.to_bits() as i64);
    let written = encode_render_reply(Vec::new(), if duration.is_nan() { 0.0 } else { duration }).unwrap();
    format!("{request} {open} {timing} {}", hex(&written))
}
