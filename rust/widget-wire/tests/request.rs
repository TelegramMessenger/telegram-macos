use telegram_widget_wire::request::{Call, Request, MAX_LIST_ENTRIES, MAX_REQUEST_BYTES};

fn empty(call: Call) -> Request<'static> {
    Request { call, text: None, texts: None, flag: None, words: None, strings: None, canvas: None }
}

#[test]
fn call_names_and_policy() {
    for (i, name) in ["reset", "setTheme", "ops", "binary", "query", "queryForRenderer", "rewriteMediaQuery", "listen", "preventDefault", "anim", "markLoaded", "warm", "policy", "nativeScrolling", "nativeModel", "collectGarbage", "icons"].into_iter().enumerate() {
        let call=Call::from_name(name).unwrap();
        assert_eq!(call.name(), name);
        assert_eq!(call.needs_answer(), i < 10);
        let b=empty(call).encode().unwrap();
        assert_eq!(Request::decode(&b,b.len()),Some(empty(call)));
        assert!(Request::decode(&b,b.len()-1).is_none());
    }
    assert!(Call::from_name("Reset").is_none());
    assert!(Call::from_name("\u{feff}reset").is_none());
}

#[test]
fn roundtrip_and_damaged_payloads() {
    for mask in 0..64 {
        let r=Request {
            call:Call::Binary,
            text:(mask&1!=0).then_some("\u{feff}é\0😀"),
            texts:(mask&2!=0).then_some(vec!["", "e\u{301}", "中文"]),
            flag:(mask&4!=0).then_some(false),
            words:(mask&8!=0).then_some(&[]),
            strings:(mask&16!=0).then_some(&[1,2,0]),
            canvas:(mask&32!=0).then_some(&[0xff,0xbe]),
        };
        let b=r.encode().unwrap();
        assert_eq!(Request::decode(&b,b.len()),Some(r));
        for n in 0..b.len() { assert!(Request::decode(&b[..n],b.len()).is_none()); }
        let mut trailing=b.clone();trailing.push(0);
        assert!(Request::decode(&trailing,trailing.len()).is_none());
        let slice=[&[0xAA,0xBB][..],&b].concat();
        assert_eq!(Request::decode(&slice[2..],b.len()).unwrap().encode().unwrap(),b);
    }
    let mut b=empty(Call::Reset).encode().unwrap();
    b[9]=2;
    assert!(Request::decode(&b,b.len()).is_none());
    let mut b=empty(Call::Reset).encode().unwrap();
    b[4]=0xff;
    assert!(Request::decode(&b,b.len()).is_none());
}

#[test]
fn entry_and_byte_limits() {
    let list=vec!["";MAX_LIST_ENTRIES+1];
    let mut r=empty(Call::Ops);
    r.texts=Some(list[..MAX_LIST_ENTRIES].to_vec());
    let b=r.encode().unwrap();
    assert_eq!(Request::decode(&b,b.len()),Some(r.clone()));
    r.texts=Some(list);
    let b=r.encode().unwrap();
    assert!(Request::decode(&b,b.len()).is_none());

    let large=vec![0;MAX_REQUEST_BYTES+1];
    let mut r=empty(Call::Binary);
    r.words=Some(&large[..MAX_REQUEST_BYTES]);
    let b=r.encode().unwrap();
    assert_eq!(Request::decode(&b,b.len()).unwrap().words.unwrap().len(),MAX_REQUEST_BYTES);
    r.words=Some(&large);
    let b=r.encode().unwrap();
    assert!(Request::decode(&b,b.len()).is_none());
}
