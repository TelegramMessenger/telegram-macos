use loom_bridge::{LoomBridgeAnswer, bytes};

fn encode(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id >> 51 != 0 {
            return None;
        }
        let width = (id & ((1 << 25) - 1)) as i64;
        let height = ((id >> 25) & ((1 << 25) - 1)) as i64;
        let compressed = (id >> 50) & 1 != 0;
        telegram_png_writer::encode(width, height, input, compressed)
    })
}

fn deflate(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if flags > 3 {
            return None;
        }
        telegram_png_writer::compress(input, flags & 1 != 0, flags & 2 != 0)
    })
}

loom_bridge::border! {
    answer telegram_png_encode = encode;
    answer telegram_deflate = deflate;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    #[test]
    fn encodes_and_rejects_bad_dimensions() {
        let id = 2u64 | (2u64 << 25) | (1u64 << 50);
        assert!(is_done(encode(id, &[255u8; 16])));
        assert!(is_done(encode(2u64 | (2u64 << 25), &[255u8; 16])));
        assert!(!is_done(encode(id, &[0u8; 12])));
        assert!(!is_done(encode(1u64 << 51, &[255u8; 16])));
        assert!(!is_done(encode(0, &[])));
    }

    #[test]
    fn rejects_invalid_deflate_arguments() {
        assert!(!is_done(deflate(4, &[])));
    }
}
