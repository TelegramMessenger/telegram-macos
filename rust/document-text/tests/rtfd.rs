mod common;
use common::{Random, compare};
use telegram_document_text::rtf::read_rtfd;

fn archive(names: &[&[u8]], index: usize, extended: bool) -> Vec<u8> {
    let mut data = b"rtfd\0\0\0\0\x03\0\0\0".to_vec();
    let word = |n: usize| (n as u32).to_le_bytes();
    data.extend(word(names.len()));
    for name in names {
        data.extend(word(name.len()));
        data.extend_from_slice(name)
    }
    let rtf = br"{\rtf1 a\b b\par \u945?}";
    let mut file = word(1).to_vec();
    if extended {
        file.extend(word(0x80000000))
    }
    file.extend(word(rtf.len()));
    if extended {
        file.extend(word(3));
        file.extend(b"xyz")
    }
    file.extend(rtf);
    for i in 0..names.len() {
        data.extend(word(if index == i { file.len() } else { 1 }))
    }
    for i in 0..names.len() {
        if index == i { data.extend(&file) } else { data.push(0) }
    }
    data
}

#[test]
fn flat_documents_match_swift() {
    let mut cases = Vec::new();
    let mut random = Random::new(0x4788);
    let mut add = |data: Vec<u8>| cases.push(("rtfd".into(), data));
    for extended in [true, false] {
        for (names, index) in [
            (&[b"TXT.rtf".as_slice()][..], 0),
            (&[b"a".as_slice(), b"TXT.rtf", b"b"], 1),
            (&[b"a".as_slice(), b"TXT.rtf"], 1),
            (&[b"TXT.rtf".as_slice(), b"TXT.rtf"], 0),
            (&[b"txt.rtf".as_slice()], 0),
            (&[b"".as_slice(), b"TXT.rtf"], 1),
        ] {
            let document = archive(names, index, extended);
            for end in 0..=document.len() {
                add(document[..end].to_vec())
            }
            for _ in 0..100 {
                let mut damaged = document.clone();
                damaged[random.below(document.len())] = *random.pick(&[&0, &255, &1, &128]);
                add(damaged)
            }
            add([document.as_slice(), &[0]].concat());
        }
    }
    compare("rtfd", &cases, |_, data| {
        let Some(doc) = read_rtfd(data, |_| false) else { return vec![b'-'] };
        let mut out = doc.text.into_bytes();
        for r in doc.runs {
            out.extend(r.location.to_le_bytes());
            out.extend(r.length.to_le_bytes());
            out.push(u8::from(r.bold))
        }
        out
    });
}
