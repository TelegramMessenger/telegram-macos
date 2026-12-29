use telegram_widget_render_wire::Request;

fn validates(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    output.is_empty() && match id {
        0 => Request::decode(1, input).is_ok(),
        1 => Request::Decode { payload: &[1], gzip_only: false }.reply(input).is_ok(),
        _ => false,
    }
}

loom_bridge::border! { fill telegram_widget_payload_validates = validates; }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounds_flags_and_text_match_the_contract() {
        assert!(validates(0, &[0, 0, 0, 0, 1, 42], &mut []));
        assert!(!validates(0, &[2, 0, 0, 0, 1, 42], &mut []));
        assert!(!validates(0, &[0, 0, 0, 0, 1], &mut []));
        assert!(!validates(0, &[0, 0, 0, 0, 1, 42, 0], &mut []));
        assert!(validates(1, &[0, 0, 0, 1, b'a'], &mut []));
        assert!(validates(1, &[0, 0, 0, 3, 0xef, 0xbb, 0xbf], &mut []));
        assert!(!validates(1, &[0, 0, 0, 1, 0xff], &mut []));
        assert!(!validates(1, &[0, 0, 0, 0], &mut []));
        assert!(!validates(2, &[0], &mut []));
    }
}
