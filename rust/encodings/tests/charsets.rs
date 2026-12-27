use telegram_encodings::Charset;

const ANSWERS_OF_SWIFT: [(Charset, u64); 19] = [
    (Charset::Iso8859_1, 0xDB2B_AE8C_101A_3DA5),
    (Charset::Iso8859_2, 0xFD34_093B_D19A_9234),
    (Charset::Iso8859_5, 0xC008_1875_43AB_0EAD),
    (Charset::Iso8859_7, 0xF09A_A8DB_0145_9DB8),
    (Charset::Iso8859_9, 0x9429_2023_6718_D210),
    (Charset::Iso8859_15, 0x53FD_2631_3E6F_4F32),
    (Charset::Windows1250, 0x30BE_D06E_2547_9769),
    (Charset::Windows1251, 0x517A_3000_87B0_108D),
    (Charset::Windows1252, 0xB37F_034F_8F2D_8A0A),
    (Charset::Windows1253, 0x3B6C_59BC_C60B_8E13),
    (Charset::Windows1254, 0xD82F_F705_961A_3FB0),
    (Charset::Koi8R, 0x100E_7020_9B0E_71B9),
    (Charset::Koi8U, 0x6270_BD95_0295_DE45),
    (Charset::MacRoman, 0xCAAA_CD40_BD51_661D),
    (Charset::ShiftJis, 0xA56C_D572_7D23_CA2F),
    (Charset::EucJp, 0x8755_AF4F_1EAF_9B29),
    (Charset::Gb18030, 0x8C41_25A3_BDF0_5E63),
    (Charset::Big5, 0xF083_CDCB_BBF0_9797),
    (Charset::EucKr, 0xE6A5_CD50_379E_4A66),
];

struct Hash(u64);

impl Hash {
    fn add(&mut self, charset: Charset, bytes: &[u8]) {
        let answer = charset.decode(bytes).map_or(vec![0xFF], |text| [text.as_bytes(), &[0xFE]].concat());
        self.0 = answer.iter().fold(self.0, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3));
    }
}

fn long_code(index: u32) -> [u8; 4] {
    [0x81 + index / 12_600, 0x30 + index % 12_600 / 1_260, 0x81 + index % 1_260 / 10, 0x30 + index % 10]
        .map(|byte| byte as u8)
}

fn hash_of_every_code(charset: Charset) -> u64 {
    let mut hash = Hash(0xCBF2_9CE4_8422_2325);
    for first in 0..=u8::MAX {
        hash.add(charset, &[first]);
        (0..=u8::MAX).for_each(|second| hash.add(charset, &[first, second]));
    }
    if charset == Charset::EucJp {
        (0..=u16::MAX).for_each(|code| hash.add(charset, &[&[0x8F], &code.to_be_bytes()[..]].concat()));
    }
    if charset == Charset::Gb18030 {
        (0..1_587_600).for_each(|index| hash.add(charset, &long_code(index)));
    }
    hash.0
}

#[test]
fn every_code_is_read_as_swift_reads_it() {
    let different: Vec<_> =
        ANSWERS_OF_SWIFT.into_iter().filter(|&(charset, answer)| hash_of_every_code(charset) != answer).collect();
    assert!(different.is_empty(), "{different:X?}");
}

#[test]
fn words_are_read() {
    for (charset, bytes, text) in [
        (Charset::Windows1251, &b"\xCF\xF0\xE8\xE2\xE5\xF2"[..], "Привет"),
        (Charset::Koi8R, b"\xF0\xD2\xC9\xD7\xC5\xD4", "Привет"),
        (Charset::MacRoman, b"Caf\x8E \xDE", "Café ﬁ"),
        (Charset::ShiftJis, b"\x8E\x52\x93\x63 \xB6", "山田 ｶ"),
        (Charset::EucJp, b"\xBB\xB3\xC5\xC4 \x8E\xB6", "山田 ｶ"),
        (Charset::ShiftJis, b"\xB6\x1A\x1C\x7F", "ｶ\x1C\x7F\x1A"),
        (Charset::EucJp, b"\x8E\xB6\x1A\x1C\x7F", "ｶ\x1C\x7F\x1A"),
        (Charset::ShiftJis, b"\x1A\x1C\x7F", "\x1A\x1C\x7F"),
        (Charset::Big5, b"\xA4\xFD\x1A\x80", "王\x1A\u{80}"),
        (Charset::Gb18030, b"\xCD\xF5 \x94\x39\xDA\x33", "王 💩"),
        (Charset::Big5, b"\xA4\xFD", "王"),
        (Charset::EucKr, b"\xB1\xE8", "김"),
    ] {
        assert_eq!(charset.decode(bytes).as_deref(), Some(text));
    }
}

#[test]
fn a_cut_or_unknown_code_is_refused() {
    for (charset, bytes) in [
        (Charset::ShiftJis, &b"a\x8E"[..]),
        (Charset::EucJp, b"\xBB"),
        (Charset::EucJp, b"\x8F\xBB\xB3"),
        (Charset::EucJp, b"\x8E\xE0"),
        (Charset::Gb18030, b"\x94\x39\xDA"),
        (Charset::Gb18030, b"\xFE\x39\xFE\x39"),
        (Charset::Big5, b"\xA4\x20"),
        (Charset::EucKr, b"\xB1\x41"),
        (Charset::Windows1252, b"\x81"),
        (Charset::Iso8859_7, b"\xFF"),
    ] {
        assert_eq!(charset.decode(bytes), None, "{charset:?} {bytes:x?}");
    }
}
