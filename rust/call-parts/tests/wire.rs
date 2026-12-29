use telegram_call_parts::{Film, Header};

fn film(codec: u8, width: u16, height: u16, count: u32) -> Vec<u8> {
    let mut b = vec![codec];
    b.extend(width.to_be_bytes());
    b.extend(height.to_be_bytes());
    b.extend(count.to_be_bytes());
    b
}

fn frame(b: &mut Vec<u8>, t: u32, key: u8, len: u32, data: &[u8]) {
    b.extend(t.to_be_bytes());
    b.push(key);
    b.extend(len.to_be_bytes());
    b.extend(data);
}

fn tl(b: &mut Vec<u8>, s: &[u8], long: bool) {
    let head = if long {
        b.push(254);
        b.extend((s.len() as u32).to_le_bytes()[..3].iter());
        4
    } else {
        b.push(s.len() as u8);
        1
    };
    b.extend(s);
    b.resize(b.len() + (4 - (head + s.len()) % 4) % 4, 255);
}

fn header(container: &[u8], label: &[u8], events: i32, offset: i32, rotation: i32, bytes: &[u8], long: bool) -> Vec<u8> {
    let mut b = 0xa12e_810d_u32.to_le_bytes().to_vec();
    tl(&mut b, container, long);
    b.extend(1_i32.to_le_bytes());
    b.extend(events.to_le_bytes());
    b.extend(offset.to_le_bytes());
    tl(&mut b, label, long);
    b.extend(rotation.to_le_bytes());
    b.extend(1_i32.to_le_bytes());
    b.extend(bytes);
    b
}

#[test]
fn film_keeps_payload_slices_and_wire_order() {
    let mut b = film(5, 1, 4096, 3);
    frame(&mut b, 60_000_000, 1, 3, b"one");
    frame(&mut b, 0, 0, 0, b"");
    frame(&mut b, 2, 0, 3, b"two");
    let f = Film::read(&b).unwrap();
    assert_eq!((f.codec, f.width, f.height), (5, 1, 4096));
    assert_eq!((f.frames[0].microseconds, f.frames[0].is_key, f.frames[0].bytes), (60_000_000, true, &b"one"[..]));
    assert_eq!(f.frames[0].bytes.as_ptr(), b[18..].as_ptr());
    assert_eq!(f.frames[1].bytes, b"");
    assert_eq!(f.frames[2].bytes, b"two");
    for i in 0..b.len() {
        assert!(Film::read(&b[..i]).is_none());
    }
    b.push(0);
    assert!(Film::read(&b).is_none());
}

#[test]
fn film_bounds_and_exact_lengths() {
    for (codec, width, height, count, t, key, len) in [
        (0, 1, 1, 1, 0, 0, 1),
        (6, 1, 1, 1, 0, 0, 1),
        (1, 0, 1, 1, 0, 0, 1),
        (1, 4097, 1, 1, 0, 0, 1),
        (1, 1, 0, 1, 0, 0, 1),
        (1, 1, 4097, 1, 0, 0, 1),
        (1, 1, 1, 0, 0, 0, 1),
        (1, 1, 1, 513, 0, 0, 1),
        (1, 1, 1, 1, 60_000_001, 0, 1),
        (1, 1, 1, 1, 0, 2, 1),
        (1, 1, 1, 1, 0, 0, 2),
        (1, 1, 1, 1, 0, 0, u32::MAX),
    ] {
        let mut b = film(codec, width, height, count);
        frame(&mut b, t, key, len, b"a");
        assert!(Film::read(&b).is_none(), "{codec} {width} {height} {count} {t} {key} {len}");
    }
    let mut b = film(1, 1, 1, 512);
    for _ in 0..512 { frame(&mut b, 0, 0, 0, b""); }
    assert_eq!(Film::read(&b).unwrap().frames.len(), 512);
    let mut b = film(1, 1, 1, 1);
    let big = vec![7; 8 << 20];
    frame(&mut b, 0, 0, 8 << 20, &big);
    assert_eq!(Film::read(&b).unwrap().frames[0].bytes, big);
    let mut b = film(1, 1, 1, 1);
    let big = vec![7; (8 << 20) + 1];
    frame(&mut b, 0, 0, (8 << 20) + 1, &big);
    assert!(Film::read(&b).is_none());
}

#[test]
fn header_preserves_padding_bom_and_offset() {
    let mut name = vec![0xef, 0xbb, 0xbf];
    name.extend([b'X'; 32]);
    let b = header(&name, "тег".as_bytes(), 1, 1, i32::MIN, b"abc", true);
    let h = Header::read(&b).unwrap();
    assert_eq!(h.container, "X".repeat(32));
    assert_eq!(h.rotation, i32::MIN);
    assert_eq!(h.slice, b"bc");
    assert_eq!(h.slice.as_ptr(), b[b.len() - 2..].as_ptr());
    let b = header(b"mp4", b"", 3, 0, -90, b"x", false);
    for i in 0..b.len() { assert!(Header::read(&b[..i]).is_none()); }
    assert_eq!(Header::read(&b).unwrap().slice, b"x");
}

#[test]
fn header_refuses_invalid_utf8_and_bad_lengths() {
    for b in [
        header(&[0xff], b"", 1, 0, 1, b"a", false),
        header(b"mp4", &[0xff], 1, 0, 1, b"a", false),
        header(&[b'a'; 33], b"", 1, 0, 1, b"a", false),
        header(b"mp4", b"x", 0, 0, 1, b"a", false),
        header(b"mp4", b"x", -1, 0, 1, b"a", false),
        header(b"mp4", b"x", 1, -1, 1, b"a", false),
        header(b"mp4", b"x", 1, 1, 1, b"a", false),
        header(b"mp4", b"x", 1, 2, 1, b"a", false),
        header(b"mp4", b"x", 1, i32::MAX, 1, b"a", false),
    ] { assert!(Header::read(&b).is_none()); }
    let mut wrong_magic = header(b"mp4", b"x", 1, 0, 1, b"a", false);
    wrong_magic[0] ^= 0x80;
    assert!(Header::read(&wrong_magic).is_none());
}

#[test]
fn compact_header_keeps_the_same_fields_after_label_validation() {
    use telegram_call_parts::compact_header;
    let full = header(b"mp4", b"one", 1, 1, -90, b"abc", false);
    let native = Header::read(&full).unwrap();
    let mut compact = full[..20].to_vec();
    compact.extend(&full[24..32]);
    assert_eq!(compact_header(3, &compact), Some((native.container, native.rotation, 1)));
    assert!(compact_header(1, &compact).is_none());
    assert!(compact_header(0, &compact).is_none());
    let mut trailing = compact.clone();
    trailing.push(0);
    assert!(compact_header(3, &trailing).is_none());
    compact[0] ^= 0x80;
    assert!(compact_header(3, &compact).is_none());
}

#[test]
fn film_validation_does_not_materialize_frames() {
    for (count, size) in [(0, 0), (1, 0), (1, 64), (512, 0), (513, 0), (1, 8 << 20), (1, (8 << 20) + 1)] {
        let mut b = film(1, 1280, 720, count);
        let payload = vec![33; size as usize];
        for i in 0..count {
            frame(&mut b, i, u8::from(i == 0), size, &payload);
        }
        assert_eq!(Film::validates(&b), Film::read(&b).is_some());
        for i in [0, 1, 8, b.len().saturating_sub(1)] {
            assert_eq!(Film::validates(&b[..i]), Film::read(&b[..i]).is_some());
        }
        b.push(0);
        assert!(!Film::validates(&b));
    }
}
