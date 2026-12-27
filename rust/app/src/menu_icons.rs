use loom_bridge::border;
use telegram_menu_icons::{Layout, Pixels};

border! {
    fill telegram_menu_icons_capture = capture;
    fill telegram_menu_icons_expand = expand;
}

pub fn capture(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let width = (id & 0xF_FFFF) as usize;
    let height = ((id >> 20) & 0xF_FFFF) as usize;
    let stride = (id >> 40) as usize;
    let Some(layout) = Layout::new(width, height, stride) else {
        return false;
    };
    let Some(plane_len) = width.checked_mul(height) else {
        return false;
    };
    let Some(bytes_len) = height.checked_mul(stride) else {
        return false;
    };
    let Some(needed) = plane_len
        .checked_add(bytes_len)
        .and_then(|n| n.checked_add(5))
    else {
        return false;
    };
    if output.len() != needed {
        return false;
    }
    let Some((plane, pixels)) = layout.capture(input) else {
        return false;
    };
    output[5..5 + plane_len].copy_from_slice(&plane);
    match pixels {
        Pixels::Mask(color) => {
            output[0] = 0;
            output[1..5].copy_from_slice(&color);
        }
        Pixels::Bytes(bytes) => {
            output[0] = 1;
            output[1..5].fill(0);
            output[5 + plane_len..needed].copy_from_slice(&bytes);
        }
    }
    true
}

pub fn expand(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let color = [id as u8, (id >> 8) as u8, (id >> 16) as u8, 255];
    let width = ((id >> 24) & 0xF_FFFF) as usize;
    let height = ((id >> 44) & 0xF_FFFF) as usize;
    if height == 0 || !output.len().is_multiple_of(height) {
        return false;
    }
    let stride = output.len() / height;
    let Some(layout) = Layout::new(width, height, stride) else {
        return false;
    };
    let pixels = Pixels::Mask(color);
    let Some(bytes) = layout.bytes(&pixels, input) else {
        return false;
    };
    if bytes.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&bytes);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capture_and_expand_round_trip_and_validate() {
        let source = [200, 100, 50, 255, 0, 0, 0, 0, 100, 50, 25, 128, 0, 0, 0, 0];
        let key = 1u64 | (2u64 << 20) | (8u64 << 40);
        let mut captured = [0u8; 5 + 2 + 16];
        assert!(capture(key, &source, &mut captured));
        assert_eq!(captured[0], 0);
        assert_eq!(&captured[1..5], &[200, 100, 50, 255]);
        assert_eq!(&captured[5..7], &[255, 128]);

        let expand_key = 200u64 | (100u64 << 8) | (50u64 << 16) | (1u64 << 24) | (2u64 << 44);
        let mut expanded = [0u8; 16];
        assert!(expand(expand_key, &captured[5..7], &mut expanded));
        assert_eq!(expanded, source);

        let mixed = [8, 21, 46, 128, 16, 42, 90, 255];
        let mixed_key = 2u64 | (1u64 << 20) | (8u64 << 40);
        let mut mixed_out = [0u8; 5 + 2 + 8];
        assert!(capture(mixed_key, &mixed, &mut mixed_out));
        assert_eq!(mixed_out[0], 1);
        assert_eq!(&mixed_out[7..15], &mixed);

        assert!(!capture(key, &source[..8], &mut captured));
        assert!(!capture(key, &source, &mut captured[..10]));
        assert!(!expand(expand_key, &captured[5..6], &mut expanded));
        assert!(!expand(expand_key, &captured[5..7], &mut expanded[..15]));
    }
}
