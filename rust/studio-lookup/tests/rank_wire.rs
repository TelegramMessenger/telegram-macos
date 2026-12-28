use telegram_studio_lookup::map_rank;
fn packet() -> Vec<u8> {
    let words = [3u64, 1, 5, 5,
        1, 1, 0, 3f64.to_bits(), 1, 1f64.to_bits(),
        1, 2, 0, 2f64.to_bits(), 1, 1f64.to_bits(),
        3, 0, 3, 2f64.to_bits(), 1, 1f64.to_bits()];
    words.iter().flat_map(|w| w.to_le_bytes()).collect()
}
#[test]
fn exact_and_bounded() {
    let bytes = packet();
    let mut out = [0; 184];
    assert!(map_rank(&bytes, &mut out));
    assert_eq!(u64::from_le_bytes(out[..8].try_into().unwrap()),3);
    assert_eq!(u64::from_le_bytes(out[8..16].try_into().unwrap()),0);
    for i in 0..bytes.len() { assert!(!map_rank(&bytes[..i], &mut out)); }
    assert!(!map_rank(&bytes,&mut out[..183]));
    let mut trailing=bytes;trailing.push(0);assert!(!map_rank(&trailing,&mut out));
}
