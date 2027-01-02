#[inline(always)]
pub fn scaled(color: u32, alpha: u32) -> u32 {
    if alpha == 255 {
        return color;
    }
    let pair = |channels: u32| {
        let product = (channels & 0x00FF_00FF).wrapping_mul(alpha).wrapping_add(0x0080_0080);
        (product.wrapping_add(product >> 8 & 0x00FF_00FF)) >> 8 & 0x00FF_00FF
    };
    pair(color) | pair(color >> 8) << 8
}

#[inline(always)]
pub fn shifted(pixel: u32, code: u32) -> u32 {
    let pairs = (code | code << 8) & 0x00FF_00FF;
    let nibbles = (pairs | pairs << 4) & 0x0F0F_0F0F;
    let sum = ((pixel & 0x7F7F_7F7F) + nibbles) ^ (pixel & 0x8080_8080);
    ((sum | 0x8080_8080).wrapping_sub(0x0808_0808)) ^ (!sum & 0x8080_8080)
}

#[inline(always)]
fn shift(left: u32, pixel: u32) -> Option<u32> {
    let difference = ((pixel | 0x8080_8080).wrapping_sub(left & 0x7F7F_7F7F)) ^ ((pixel ^ !left) & 0x8080_8080);
    let biased = ((difference & 0x7F7F_7F7F) + 0x0808_0808) ^ (difference & 0x8080_8080);
    if biased & 0xF0F0_F0F0 != 0 {
        return None;
    }
    let pairs = (biased | biased >> 4) & 0x00FF_00FF;
    Some((pairs | pairs >> 8) & 0xFFFF)
}

#[inline(always)]
pub fn classify(pixel: u32, left: u32, opaque: &mut u32) -> (usize, u32) {
    let alpha = pixel >> 24;
    if alpha == 255 {
        if *opaque == pixel {
            return (0, 255);
        }
        if let Some(code) = shift(left, pixel) {
            return (1, code);
        }
        *opaque = pixel;
        return (if left >> 24 == 255 { 2 } else { 3 }, pixel);
    }
    if scaled(*opaque, alpha) == pixel {
        return (0, alpha);
    }
    if let Some(code) = shift(left, pixel) {
        return (1, code);
    }
    (if alpha == left >> 24 { 2 } else { 3 }, pixel)
}
