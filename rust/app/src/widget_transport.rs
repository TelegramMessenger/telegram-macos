use telegram_widget_render_wire::valid_payload_length;

fn validates_header(packed: u64, input: &[u8], output: &mut [u8]) -> bool {
    let count = packed >> 40;
    let flag = (packed >> 32) & 255;
    let size = (packed & u32::MAX as u64) as usize;
    input.is_empty() && output.is_empty() && flag <= 1 && valid_payload_length(size) && count == 5 + size as u64
}

loom_bridge::border! { fill telegram_widget_payload_header = validates_header; }

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_widget_render_wire::{PAYLOAD, Request};

    #[test]
    fn header_agrees_with_full_wire_contract() {
        for size in [0, 1, 63, 65531, PAYLOAD, PAYLOAD + 1] {
            for flag in [0, 1, 2, 255] {
                let mut wire = vec![flag];
                wire.extend_from_slice(&(size as u32).to_be_bytes());
                wire.resize(5 + size, 42);
                for body_len in [5, wire.len().saturating_sub(1), wire.len(), wire.len() + 1] {
                    let mut full = wire.clone();
                    full.resize(body_len, 42);
                    let packed = ((body_len as u64) << 40) | ((flag as u64) << 32) | size as u64;
                    assert_eq!(validates_header(packed, &[], &mut []), Request::decode(1, &full).is_ok());
                }
            }
        }
        let valid = (6u64 << 40) | 1;
        assert!(validates_header(valid, &[], &mut []));
        assert!(!validates_header(u64::MAX, &[], &mut []));
        assert!(!validates_header(valid, &[0], &mut []));
        assert!(!validates_header(valid, &[], &mut [0]));
    }
}
