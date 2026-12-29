use telegram_call_parts::{Sound, Voice};
fn u(out: &mut Vec<u8>, n: u32) { out.extend(n.to_be_bytes()); }
fn bytes(out: &mut Vec<u8>, b: &[u8]) { u(out,b.len() as u32); out.extend(b); }
fn sound(ms:u32, channels:&[(&str,i32)], voices:&[(u32,u32,&[u8])])->Vec<u8> {
    let mut b=Vec::new();u(&mut b,ms);u(&mut b,channels.len() as u32);
    for &(name,channel) in channels {bytes(&mut b,name.as_bytes());b.extend(channel.to_be_bytes());}
    u(&mut b,voices.len() as u32);
    for &(source,start,samples) in voices {u(&mut b,source);u(&mut b,start);bytes(&mut b,samples);}
    b
}
#[test]
fn first_canonical_key_and_raw_sample_bytes_are_preserved() {
    let b=sound(60_000,&[("é",1),("e\u{301}",2),("\u{feff}é",3),("\u{feff}e\u{301}",4),("가",5),("\u{1100}\u{1161}",6)],&[(u32::MAX,47_999,&[0x01,0xff]), (7,48_000,&[])]);
    let s=Sound::read(&b).unwrap();
    assert_eq!(s.milliseconds,60_000);
    assert_eq!(s.video_channels,vec![("é",1),("\u{feff}é",3),("가",5)]);
    assert_eq!(s.voices,vec![Voice{source:u32::MAX,start:47_999,samples:&[0x01,0xff]},Voice{source:7,start:48_000,samples:&[]}]);
    assert_eq!(s.voices[0].samples.as_ptr(),b[b.len()-14..].as_ptr());
    for end in 0..b.len() { assert!(Sound::read(&b[..end]).is_none()); }
}
#[test]
fn rejects_limits_trimming_and_invalid_text() {
    for b in [
        sound(60_001,&[],&[]),
        sound(0,&[("name",0)],&[]),
        sound(0,&[("name",33)],&[]),
        sound(0,&[(&"a".repeat(256),1)],&[]),
        sound(0,&[("name",1);33],&[]),
        sound(0,&[],&[(1,0,&[][..]);257]),
        sound(0,&[],&[(1,48_001,&[])]),
        sound(0,&[],&[(1,47_999,b"abc")]),
        sound(0,&[],&[(1,48_000,b"ab")]),
        sound(0,&[],&[(1,0,b"a")]),
    ] { assert!(Sound::read(&b).is_none()); }
    let b=sound(0,&[("x",1)],&[]);
    let mut bad=b.clone();bad[12]=0xff;assert!(Sound::read(&bad).is_none());
    let mut extra=b.clone();extra.push(0);assert!(Sound::read(&extra).is_none());
    assert_eq!(Sound::read(&sound(0,&[],&[(7,0,&[][..]);256])).unwrap().voices.len(),256);
    let samples=vec![0x42;96000];
    let b=sound(0,&[],&[(1,0,&samples)]);
    assert_eq!(Sound::read(&b).unwrap().voices[0].samples,samples);
}

#[test]
fn validation_does_not_depend_on_dictionary_materialization() {
    for channels in [vec![("a",1),("a",2)],vec![("é",1),("e\u{301}",2)],vec![("a",0)],vec![("a",32)]] {
        for samples in [&b""[..],&b"a"[..],&b"ab"[..]] {
            let b=sound(1,&channels,&[(7,47_999,samples)]);
            assert_eq!(Sound::validates(&b),Sound::read(&b).is_some());
            for n in 0..b.len() {
                assert_eq!(Sound::validates(&b[..n]),Sound::read(&b[..n]).is_some());
            }
        }
    }
    let b=sound(1,&[],&[(7,0,&[0;96_000][..]);3]);
    assert!(Sound::validates(&b));
    let mut bad=b;
    bad.push(0);
    assert!(!Sound::validates(&bad));
}
