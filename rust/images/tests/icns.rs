use telegram_images::icns;

fn icns_element(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [kind.as_slice(), &(body.len() as u32 + 8).to_be_bytes(), body].concat()
}

#[test]
fn icns_picks_the_smallest_large_enough() {
    let elements = [icns_element(b"ic08", b"big"), icns_element(b"icp5", b"mid"), icns_element(b"ic07", b"")].concat();
    let data = [b"icns".as_slice(), &(elements.len() as u32 + 8).to_be_bytes(), &elements].concat();
    assert_eq!(icns::representation(&data, 32), Some(27..30));
    assert_eq!(icns::representation(&data, 33), Some(16..19));
    assert_eq!(icns::representation(&data, 300), None);
    assert!(icns::reads_elements(&data, |_, _| true));
    assert!(!icns::reads_elements(&data, |kind, _| &kind != b"icp5"));
}

#[test]
fn icns_refuses_broken_lengths() {
    assert!(!icns::reads_elements(b"icns", |_, _| true));
    assert!(!icns::reads_elements(b"icnx12345678", |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\xff\xff\xff\xff"].concat(), |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\0\0\0\x07"].concat(), |_, _| true));
    assert!(!icns::reads_elements(&[b"icns\0\0\0\x10".as_slice(), b"ic07\0\0\0\x08x"].concat(), |_, _| true));
    assert!(icns::reads_elements(b"icns\0\0\0\x08", |_, _| false));
}
