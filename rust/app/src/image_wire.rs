use telegram_image_wire::{Property, Reply};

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
    match mode {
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
