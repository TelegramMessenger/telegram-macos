use telegram_lottie_request::{OpenReply, Operation, Request, Target, render_duration};

fn request_rule(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(operation) = u32::try_from(id).ok().and_then(Operation::from_raw) else { return false; };
    let Some(request) = Request::decode(operation, input) else { return false; };
    let rule = match request {
        Request::Open { .. } => u64::MAX,
        Request::Render { batch, target, .. } => 1 + if target == Target::Reply { batch.byte_count() as u64 } else { 0 },
        Request::Close { .. } | Request::WarmUp => 0,
    };
    if output.len() != 8 { return false; }
    output.copy_from_slice(&rule.to_le_bytes());
    true
}

fn validate_reply(rule: u64, input: &[u8], output: &mut [u8]) -> bool {
    output.is_empty() && match rule {
        u64::MAX => OpenReply::decode(input).is_some(),
        0 => input.is_empty(),
        _ => usize::try_from(rule - 1).ok().is_some_and(|count| render_duration(input, count).is_some()),
    }
}

loom_bridge::border! {
    fill telegram_lottie_request_rule = request_rule;
    fill telegram_lottie_validate_reply = validate_reply;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn open_request_and_reply_limits() {
        let mut data = vec![0, 0, 0, 0, 0, 0, 0, 1, 42];
        let mut rule = [0; 8];
        assert!(request_rule(1, &data, &mut rule));
        assert_eq!(u64::from_le_bytes(rule), u64::MAX);
        let reply = OpenReply { id: 1, start: 0, end: 100, fps: 30 }.encode().unwrap();
        assert!(validate_reply(u64::MAX, &reply, &mut []));
        assert!(!validate_reply(u64::MAX, &reply[..19], &mut []));
        assert!(!request_rule(1, &data[..8], &mut rule));
        data.push(0);
        assert!(!request_rule(1, &data, &mut rule));
        assert!(!request_rule(2, &[], &mut rule));
        assert!(request_rule(7, &[], &mut rule));
        assert_eq!(rule, [0; 8]);
        assert!(validate_reply(0, &[], &mut []));
        assert!(!validate_reply(0, &[1], &mut []));
    }

    #[test]
    fn rendering_reply_rule_distinguishes_surface_and_pixel_data() {
        let mut request = 1i64.to_be_bytes().to_vec();
        for field in [0i32, 1, 1, 4, 4, 16, 0] { request.extend_from_slice(&field.to_be_bytes()); }
        let mut rule = [0; 8];
        assert!(request_rule(3, &request, &mut rule));
        assert_eq!(u64::from_le_bytes(rule), 65);
        assert!(validate_reply(65, &[0; 72], &mut []));
        assert!(!validate_reply(65, &[0; 8], &mut []));
        for operation in [5, 6] {
            assert!(request_rule(operation, &request, &mut rule));
            assert_eq!(u64::from_le_bytes(rule), 1);
            assert!(validate_reply(1, &[0; 8], &mut []));
            assert!(!validate_reply(1, &[0xff; 8], &mut []));
        }
        assert!(!request_rule(3, &request[..35], &mut rule));
    }
}
