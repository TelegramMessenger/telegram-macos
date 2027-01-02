use telegram_image_wire::{
    Format, Options, Property, Reply, allocation_bytes, needs_thumbnail, raster, scaled_size, thumbnail_side,
    valid_frame, valid_output, valid_payload, valid_pixels, valid_surface,
};

const PROPERTY_SIZE: usize = 24;
const INLINE_PROPERTIES: usize = 16;
const REPLY_HEADER_SIZE: usize = 128;
const REPLY_PACKET_SIZE: usize = REPLY_HEADER_SIZE + INLINE_PROPERTIES * PROPERTY_SIZE;

fn write_u64_at(bytes: &mut [u8], offset: usize, value: u64) {
    bytes[offset..offset + 8].copy_from_slice(&value.to_ne_bytes());
}

fn write_u32_at(bytes: &mut [u8], offset: usize, value: u32) {
    bytes[offset..offset + 4].copy_from_slice(&value.to_ne_bytes());
}

fn slice_range(base: &[u8], sub: &[u8], shift: u64) -> Option<(u64, u64)> {
    if sub.is_empty() {
        return Some((0, 0));
    }
    let offset = (sub.as_ptr() as usize).checked_sub(base.as_ptr() as usize)?;
    if offset.checked_add(sub.len())? > base.len() {
        return None;
    }
    Some(((offset as u64).checked_add(shift)?, sub.len() as u64))
}

#[derive(Clone, Copy)]
struct WireProperty {
    value: u64,
    key_offset: u32,
    key_length: u32,
    value_length: u32,
    kind: u32,
}

impl WireProperty {
    fn write(&self, out: &mut [u8], offset: usize) {
        write_u64_at(out, offset, self.value);
        write_u32_at(out, offset + 8, self.key_offset);
        write_u32_at(out, offset + 12, self.key_length);
        write_u32_at(out, offset + 16, self.value_length);
        write_u32_at(out, offset + 20, self.kind);
    }
}

fn flatten_property(input: &[u8], shift: u64, key: Option<&str>, property: &Property<'_>, out: &mut Vec<WireProperty>) -> Option<()> {
    let (key_offset, key_length) = match key {
        Some(name) => {
            let (off, len) = slice_range(input, name.as_bytes(), shift)?;
            (u32::try_from(off).ok()?, len as u32)
        }
        None => (0, 0),
    };
    match property {
        Property::Bool(v) => out.push(WireProperty { value: u64::from(*v), key_offset, key_length, value_length: 0, kind: 0 }),
        Property::Integer(v) => out.push(WireProperty { value: *v as u64, key_offset, key_length, value_length: 0, kind: 1 }),
        Property::Double(v) => out.push(WireProperty { value: v.to_bits(), key_offset, key_length, value_length: 0, kind: 2 }),
        Property::String(v) => {
            let (off, len) = slice_range(input, v.as_bytes(), shift)?;
            out.push(WireProperty { value: off, key_offset, key_length, value_length: len as u32, kind: 3 });
        }
        Property::Dictionary(fields) => {
            out.push(WireProperty { value: 0, key_offset, key_length, value_length: fields.len() as u32, kind: 4 });
            for (name, item) in fields {
                flatten_property(input, shift, Some(name), item, out)?;
            }
        }
        Property::Array(items) => {
            out.push(WireProperty { value: 0, key_offset, key_length, value_length: items.len() as u32, kind: 5 });
            for item in items {
                flatten_property(input, shift, None, item, out)?;
            }
        }
    }
    Some(())
}

fn write_decoded_reply(
    input: &[u8],
    reply: &Reply<'_>,
    has_color_space: bool,
    color_space_offset: u64,
    color_space_length: u64,
    property_shift: u64,
    output: &mut [u8],
) -> bool {
    if output.len() < REPLY_PACKET_SIZE {
        return false;
    }
    let Some((type_offset, type_length)) =
        reply.type_name.map_or(Some((0, 0)), |name| slice_range(input, name.as_bytes(), 0))
    else {
        return false;
    };
    let mut nodes = Vec::with_capacity(1 + reply.properties.len());
    nodes.push(WireProperty { value: 0, key_offset: 0, key_length: 0, value_length: reply.properties.len() as u32, kind: 4 });
    for (name, item) in &reply.properties {
        if flatten_property(input, property_shift, Some(name), item, &mut nodes).is_none() {
            return false;
        }
    }
    let property_handle = if nodes.len() <= INLINE_PROPERTIES {
        for (index, node) in nodes.iter().enumerate() {
            node.write(output, REPLY_HEADER_SIZE + index * PROPERTY_SIZE);
        }
        0
    } else {
        let mut raw = vec![0u8; nodes.len() * PROPERTY_SIZE];
        for (index, node) in nodes.iter().enumerate() {
            node.write(&mut raw, index * PROPERTY_SIZE);
        }
        let kept = loom_bridge::bytes(|| Some(raw));
        if kept.state != 0 || kept.id == 0 {
            return false;
        }
        kept.id
    };
    let words = [
        reply.width as u64,
        reply.height as u64,
        reply.count as u64,
        reply.orientation as u64,
        reply.pixel_width as u64,
        reply.pixel_height as u64,
        reply.row_bytes as u64,
        type_offset,
        type_length,
        color_space_offset,
        color_space_length,
        reply.named_color_space.unwrap_or(0) as u64,
        reply.source_bits_per_component.unwrap_or(0) as u64,
        nodes.len() as u64,
        property_handle,
    ];
    for (index, value) in words.into_iter().enumerate() {
        write_u64_at(output, index * 8, value);
    }
    output[120..128].copy_from_slice(&[
        u8::from(reply.opaque),
        u8::from(reply.type_name.is_some()),
        u8::from(has_color_space),
        u8::from(reply.named_color_space.is_some()),
        u8::from(reply.source_bits_per_component.is_some()),
        0,
        0,
        0,
    ]);
    true
}

pub fn decode_reply(mode: u64, input: &[u8], output: &mut [u8]) -> bool {
    if mode == 4 {
        if let Ok(result) = <&mut [u8; 8]>::try_from(&mut *output) {
            let (words, []) = input.as_chunks::<8>() else { return false };
            let Ok(fields) = <&[[u8; 8]; 8]>::try_from(words) else { return false };
            let [width, height, count, webp, bytes, overhead, limit, side] = fields.map(i64::from_ne_bytes);
            let Some(retained) = telegram_images::picture_header::retained_animation_bytes(
                width, height, count, webp != 0, bytes, overhead, limit, side,
            ) else { return false };
            *result = retained.to_ne_bytes();
            return true;
        }
        let ([index, count], []) = input.as_chunks::<8>() else { return false };
        let [valid] = output else { return false };
        *valid = u8::from(valid_frame(i64::from_ne_bytes(*index), i64::from_ne_bytes(*count)));
        return true;
    }
    if mode == 3 {
        let (words, []) = input.as_chunks::<8>() else { return false };
        let value = |word: &[u8; 8]| i64::from_ne_bytes(*word);
        if let Ok(result) = <&mut [u8; 8]>::try_from(&mut *output) {
            let Some(size) = (match words {
                [row, height, alignment] => allocation_bytes(value(row), value(height), value(alignment)),
                [w, h, requested, pixel, limit] if telegram_images::limits::valid_source(value(w), value(h)) => {
                    thumbnail_side(value(w), value(h), value(requested), value(pixel), value(limit))
                }
                _ => None,
            }) else { return false };
            *result = size.to_ne_bytes();
            return true;
        }
        if let ([first, second], []) = output.as_chunks_mut::<8>() {
            let pair = match words {
                [w, h, maximum] => scaled_size(value(w), value(h), value(maximum)),
                [w, h, maximum, depth, subsample, webp] => {
                    let Some(pair) = raster(
                        value(w), value(h), value(maximum), value(depth), value(subsample) != 0, value(webp) != 0,
                    ) else { return false };
                    pair
                }
                _ => return false,
            };
            [*first, *second] = pair.map(i64::to_ne_bytes);
            return true;
        }
        let [valid] = output else { return false };
        *valid = u8::from(match words {
            [maximum, index, format, slots, bytes, inc, gif, webp, color, depth, profile, w, h, scale, side, plugin] => {
                let Some(format) = u8::try_from(value(format)).ok().and_then(Format::from_raw) else { return false };
                let (Ok(slot_count), Ok(slot_bytes)) = (usize::try_from(value(slots)), usize::try_from(value(bytes)))
                else { return false };
                let options = Options {
                    max_pixel_size: value(maximum),
                    frame_index: value(index),
                    format,
                    slot_count,
                    slot_bytes,
                    incremental: value(inc) != 0,
                    gif_session: value(gif) != 0,
                    web_p_session: value(webp) != 0,
                    preserve_source_color_space: value(color) != 0,
                    preserve_source_bit_depth: value(depth) != 0,
                    has_profile: value(profile) != 0,
                    size: [f64::from_ne_bytes(*w), f64::from_ne_bytes(*h)],
                    scale: f64::from_ne_bytes(*scale),
                    sticker_side: f64::from_ne_bytes(*side),
                };
                match value(plugin) {
                    0 => options.valid(),
                    1 => options.is_valid_plugin_image(),
                    _ => return false,
                }
            }
            [w, h] => telegram_images::limits::valid_source(value(w), value(h)),
            [w, h, pixel] => valid_output(value(w), value(h), value(pixel)),
            [w, h, requested, thumbnail] => needs_thumbnail(value(w), value(h), value(requested), value(thumbnail) != 0),
            [w, h, pixel, row, bytes, maximum] => {
                valid_pixels(value(w), value(h), value(pixel), value(row), value(bytes), value(maximum))
            }
            [w, h, format, stride, planes, row, allocation] => {
                valid_surface(value(w), value(h), value(format), value(stride), value(planes), value(row), value(allocation))
            }
            _ => return false,
        });
        return true;
    }
    if !valid_payload((mode >> 9) as i64, mode & 0x100 != 0) {
        return false;
    }
    match mode & 0xff {
        0 => {
            let Some(reply) = Reply::decode(input) else {
                return false;
            };
            let Some((cs_off, cs_len)) =
                reply.color_space.map_or(Some((0, 0)), |bytes| slice_range(input, bytes, 0))
            else {
                return false;
            };
            write_decoded_reply(input, &reply, reply.color_space.is_some(), cs_off, cs_len, 0, output)
        }
        1 => {
            if output.len() < 16 {
                return false;
            }
            let Some((meta_len, cs_len)) = Reply::read_prefix_header(input) else {
                return false;
            };
            write_u64_at(output, 0, meta_len as u64);
            write_u64_at(output, 8, u64::from(cs_len));
            true
        }
        2 => {
            let Some((reply, cs_span)) = Reply::decode_stripped(input) else {
                return false;
            };
            let (has_cs, cs_off, cs_len) = cs_span.map_or((false, 0, 0), |(off, len)| (true, off, len));
            write_decoded_reply(input, &reply, has_cs, cs_off, cs_len, cs_len, output)
        }
        _ => false,
    }
}

pub fn take_reply_properties(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(raw) = loom_bridge::find::<Vec<u8>>(id) else {
        return false;
    };
    if raw.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&raw);
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_image_wire::MAXIMUM_COLOR_SPACE_BYTES;

    fn read_u64(bytes: &[u8], offset: usize) -> u64 {
        u64::from_ne_bytes(bytes[offset..offset + 8].try_into().unwrap())
    }

    fn read_u32(bytes: &[u8], offset: usize) -> u32 {
        u32::from_ne_bytes(bytes[offset..offset + 4].try_into().unwrap())
    }

    #[test]
    fn animation_frame_limit_and_retention() {
        let mut out = [0; 8];
        let fields = [1024_i64, 1024, 64, 1, 1000, 20 << 20, 512 << 20, 0].map(i64::to_ne_bytes);
        assert!(decode_reply(4, fields.as_flattened(), &mut out));
        assert_eq!(i64::from_ne_bytes(out), 65536 + 2000 + (272 << 20));
        assert!(!decode_reply(4, &fields.as_flattened()[..63], &mut out));
        assert!(!decode_reply(4, fields.as_flattened(), &mut [0]));
        let mut valid = [0];
        assert!(decode_reply(4, [4095_i64, 4096].map(i64::to_ne_bytes).as_flattened(), &mut valid));
        assert_eq!(valid, [1]);
    }

    #[test]
    fn plugin_preflight_and_full_options() {
        let mut fields = [0_i64; 16];
        fields[0] = 512;
        fields[2] = 6;
        fields[11..15].copy_from_slice(&[512.0_f64, 512.0, 1.0, 512.0].map(|v| v.to_bits() as i64));
        let accepts = |fields: [i64; 16]| {
            let mut ok = [0];
            assert!(decode_reply(3, fields.map(i64::to_ne_bytes).as_flattened(), &mut ok));
            ok == [1]
        };
        for plugin_only in [0, 1] {
            fields[15] = plugin_only;
            assert!(accepts(fields));
            for index in [1, 3, 5, 6, 7, 8, 9, 10] {
                let mut bad = fields;
                bad[index] = 1;
                assert!(!accepts(bad));
            }
            let mut bad = fields;
            bad[13] = 4.1_f64.to_bits() as i64;
            assert_eq!(accepts(bad), plugin_only == 1);
        }
    }

    #[test]
    fn decodes_reply_empty_inline_stripped_overflow_and_oversized() {
        let make = |cs: Option<&[u8]>, props: Vec<(&str, Property<'_>)>| {
            Reply {
                width: 640,
                height: 480,
                count: 2,
                orientation: 6,
                pixel_width: 320,
                pixel_height: 240,
                row_bytes: 1280,
                opaque: true,
                type_name: Some("public.png"),
                color_space: cs,
                named_color_space: Some(1),
                source_bits_per_component: Some(16),
                properties: props,
            }
            .encode()
        };
        let mut packet = [0u8; REPLY_PACKET_SIZE];
        assert!(decode_reply(0, &make(None, Vec::new()), &mut packet));
        assert_eq!((read_u64(&packet, 104), read_u64(&packet, 112)), (1, 0));

        let inline = make(Some(&[]), vec![("a", Property::Integer(7)), ("b", Property::Bool(true))]);
        assert!(decode_reply(0, &inline, &mut packet));
        assert!(decode_reply(0x100, &inline, &mut packet));
        assert!(!decode_reply(0x100 | (1 << 9), &inline, &mut packet));
        assert!(!decode_reply(((64 << 20) + 1) << 9, &inline, &mut packet));
        let mut valid = [0];
        let pixels = [3_i64, 2, 4, 12, 24, 8192].map(i64::to_ne_bytes).concat();
        assert!(decode_reply(3, &pixels, &mut valid));
        assert_eq!(valid, [1]);
        assert!(!decode_reply(3, &pixels[..47], &mut valid));
        assert_eq!((read_u64(&packet, 104), read_u64(&packet, 112), packet[122]), (3, 0, 1));

        let mut span = [0u8; 16];
        assert!(decode_reply(1, &inline, &mut span));
        assert_eq!(read_u64(&span, 8), 0);
        assert!(decode_reply(2, &inline, &mut packet));
        assert_eq!((packet[122], read_u64(&packet, 80)), (1, 0));

        let keys: Vec<String> = (0..20).map(|i| format!("k{i}")).collect();
        let props: Vec<(&str, Property<'_>)> = keys.iter().enumerate().map(|(i, k)| (k.as_str(), Property::Integer(i as i64))).collect();
        let cs = vec![0x3Cu8; 8192];
        let head = make(Some(&cs), props);
        assert!(decode_reply(1, &head[..323], &mut span));
        let (meta_len, cs_len) = (read_u64(&span, 0) as usize, read_u64(&span, 8) as usize);
        assert_eq!(cs_len, 8192);
        let stripped = [&head[..meta_len], &head[meta_len + cs_len..]].concat();
        assert!(decode_reply(2, &stripped, &mut packet));
        let handle = read_u64(&packet, 112);
        assert_eq!(read_u64(&packet, 104), 21);
        assert_ne!(handle, 0);
        let mut nodes = vec![0u8; 21 * PROPERTY_SIZE];
        assert!(take_reply_properties(handle, &[], &mut nodes) && loom_bridge::loom_bridge_free(handle));
        let (k0_off, k0_len) = (read_u32(&nodes, PROPERTY_SIZE + 8) as usize, read_u32(&nodes, PROPERTY_SIZE + 12) as usize);
        assert_eq!((&head[k0_off..k0_off + k0_len], read_u64(&nodes, 20 * PROPERTY_SIZE)), (&b"k0"[..], 19));

        assert!(!decode_reply(0, &make(Some(&vec![7u8; MAXIMUM_COLOR_SPACE_BYTES + 1]), Vec::new()), &mut packet));
        let big_str = "x".repeat(1025);
        assert!(!decode_reply(0, &make(None, vec![("text", Property::String(&big_str))]), &mut packet));
        let many_keys: Vec<String> = (0..129).map(|i| format!("k{i}")).collect();
        let big_dict = many_keys.iter().enumerate().map(|(i, k)| (k.as_str(), Property::Integer(i as i64))).collect();
        assert!(!decode_reply(0, &make(None, big_dict), &mut packet));
    }
}
