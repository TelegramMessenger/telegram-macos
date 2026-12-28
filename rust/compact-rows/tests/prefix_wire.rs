use telegram_compact_rows::map_prefix;
#[test]
fn exact_and_bounded() {
    let old="prefix😀";
    let new="prefix😁tail";
    let mut input=old.as_bytes().to_vec();
    input.extend(new.as_bytes());
    let mut output=[0;16];
    assert!(map_prefix(old.len() as u64,&input,&mut output));
    assert_eq!(i64::from_le_bytes(output[..8].try_into().unwrap()),7);
    assert_eq!(i64::from_le_bytes(output[8..].try_into().unwrap()),12);
    assert!(!map_prefix(old.len() as u64,&input,&mut output[..15]));
    assert!(!map_prefix(u64::MAX,&input,&mut output));
    assert!(!map_prefix(1,&[0xff,0xff],&mut output));
    assert!(map_prefix(0,&[],&mut output));
    assert_eq!(output,[0;16]);
}
