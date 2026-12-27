use std::io::Write;

pub const OPEN_SANS: &[u8] = include_bytes!("../../../../skins/OfficialSkins/Fonts/OpenSans-Regular.ttf");
const MATH: &[u8] = include_bytes!("../../../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf");

fn stream(fields: &str, bytes: &[u8]) -> Vec<u8> {
    let mut data = format!("<<{fields}/Length {}>>\nstream\n", bytes.len()).into_bytes();
    data.extend_from_slice(bytes);
    data.extend_from_slice(b"\nendstream");
    data
}

fn document(codes: &[u8], font: &str, extra: Vec<Vec<u8>>) -> (Vec<u8>, Vec<u8>) {
    let mut line = b"BT /F 8 Tf 40 900 Td <".to_vec();
    for byte in codes {
        write!(line, "{byte:02X}").unwrap();
    }
    line.extend_from_slice(b"> Tj ET");
    let mut objects = vec![
        b"<</Type/Catalog/Pages 2 0 R>>".to_vec(),
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>".to_vec(),
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 1600 1000]/Resources<</Font<</F 5 0 R>>>>/Contents 4 0 R>>".to_vec(),
        stream("", &line),
        format!("<</Type/Font{font}>>").into_bytes(),
    ];
    objects.extend(extra);
    let mut pdf = b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n".to_vec();
    let mut offsets = String::new();
    for (i, object) in objects.iter().enumerate() {
        offsets.push_str(&format!("{:010} 00000 n \n", pdf.len()));
        writeln!(pdf, "{} 0 obj", i + 1).unwrap();
        pdf.extend_from_slice(object);
        pdf.extend_from_slice(b"\nendobj\n");
    }
    let count = objects.len() + 1;
    let xref = pdf.len();
    writeln!(
        pdf,
        "xref\n0 {count}\n0000000000 65535 f \n{offsets}trailer\n<</Size {count}/Root 1 0 R>>\nstartxref\n{xref}\n%%EOF"
    )
    .unwrap();
    (pdf, codes.to_vec())
}

pub fn western(mac: bool) -> (Vec<u8>, Vec<u8>) {
    let (coding, text) = if mac {
        ("MacRoman", b"Caf\x8e d\x8ej\x88 vu \xd1 \x81ngstr\x9am")
    } else {
        ("WinAnsi", b"Caf\xe9 d\xe9j\xe0 vu \x97 \xc5ngstr\xf6m")
    };
    document(text, &format!("/Subtype/Type1/BaseFont/Helvetica/Encoding/{coding}Encoding"), vec![])
}

pub fn formula() -> (Vec<u8>, Vec<u8>) {
    let font = "/Subtype/Type1/BaseFont/LatinModernMath-Regular/FirstChar 32/LastChar 61
        /Widths[332 278 374 833 500 833 778 278 389 389 500 778 278 333 278 500
                500 500 500 500 500 500 500 500 500 500 278 278 778 778]
        /Encoding/WinAnsiEncoding/FontDescriptor 6 0 R";
    let desc = b"<</Type/FontDescriptor/FontName/LatinModernMath-Regular/Flags 34/ItalicAngle 0
        /Ascent 806/Descent -194/CapHeight 683/StemV 80/FontBBox[-1042 -3060 4082 3560]/FontFile3 7 0 R>>";
    document(b"(12.50 + 7.25) + 8.25 = 28.00", font, vec![desc.to_vec(), stream("/Subtype/OpenType", MATH)])
}

const MIXED: &str =
    "4 begincodespacerange <20> <7e> <8140> <817e> <900100> <9001ff> <a0010200> <a00102ff> endcodespacerange";
const SIMPLE: &str = "1 begincodespacerange <00> <ff> endcodespacerange";

fn cmap(name: &str, kind: u8, mode: u8, spaces: &str, rules: &str) -> Vec<u8> {
    let ordering = if kind == 2 { "UCS" } else { "Identity" };
    let system = format!("<</Registry(Adobe)/Ordering({ordering})/Supplement 0>>");
    let program = format!(
        "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap
        /CIDSystemInfo {system} def /CMapName /{name} def /CMapType {kind} def /WMode {mode} def
        {spaces}
        {rules}
        endcmap CMapName currentdict /CMap defineresource pop end end"
    );
    stream(&format!("/Type/CMap/CMapName/{name}/CIDSystemInfo{system}/WMode {mode}"), program.as_bytes())
}

fn descriptor(flags: u8, stream_id: u8) -> Vec<u8> {
    format!(
        "<</Type/FontDescriptor/FontName/OpenSans-Regular/Flags {flags}/ItalicAngle 0/Ascent 1069/Descent -293
        /CapHeight 714/StemV 80/FontBBox[-549 -272 1202 1048]/FontFile2 {stream_id} 0 R>>"
    )
    .into_bytes()
}

fn open_sans() -> Vec<u8> {
    stream(&format!("/Length1 {}", OPEN_SANS.len()), OPEN_SANS)
}

pub fn ligatures() -> (Vec<u8>, Vec<u8>) {
    let font = "/Subtype/TrueType/BaseFont/OpenSans-Regular/FirstChar 32/LastChar 39
        /Widths[260 476 556 336 562 589 613 252]/FontDescriptor 6 0 R/ToUnicode 8 0 R
        /Encoding<</Type/Encoding/BaseEncoding/WinAnsiEncoding/Differences[32/space/c/a/f/eacute/fi/n/i]>>";
    let unicode = cmap(
        "Simple-UCS",
        2,
        0,
        SIMPLE,
        "8 beginbfchar <20> <0020> <21> <0063> <22> <0061> <23> <0066>
          <24> <00650301> <25> <00660069> <26> <006e> <27> <0069> endbfchar",
    );
    let line = [33, 34, 35, 36, 32, 37, 34, 38, 33, 36, 32, 35, 39, 34, 38, 33, 36, 32];
    document(&line.repeat(16), font, vec![descriptor(32, 7), open_sans(), unicode])
}

pub fn mixed(vertical: bool) -> (Vec<u8>, Vec<u8>) {
    let name = if vertical { "Run-V" } else { "Run-H" };
    let font = format!(
        "/Subtype/Type0/BaseFont/OpenSans-Regular-{name}/Encoding 6 0 R/ToUnicode 7 0 R/DescendantFonts[8 0 R]"
    );
    let encoding = cmap(
        name,
        1,
        vertical.into(),
        MIXED,
        "2 begincidrange <41> <43> 2 <8140> <8142> 5 endcidrange
         3 begincidchar <20> 1 <900101> 8 <a0010203> 9 endcidchar",
    );
    let unicode = cmap(
        "Run-UCS",
        2,
        0,
        MIXED,
        "2 beginbfrange <41> <43> <0041> <8140> <8142> [<00650301> <00660069> <00C5>] endbfrange
         3 beginbfchar <20> <0020> <900101> <0416> <a0010203> <D835DEC0> endbfchar",
    );
    let cid = b"<</Type/Font/Subtype/CIDFontType2/BaseFont/OpenSans-Regular
        /CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>
        /FontDescriptor 9 0 R/CIDToGIDMap 10 0 R/DW 781/W[1 [260 632 646 630] 5 5 562 6 [589 632 841]]
        /DW2[880 -1000]/W2[2 4 -920 315 800 5 [-990 281 850 -980 294 860]]>>";
    let glyphs: Vec<_> =
        [0u16, 3, 36, 37, 38, 171, 907, 135, 431, 373].into_iter().flat_map(u16::to_be_bytes).collect();
    let codes = b"ABC \x81\x40\x81\x41\x81\x42 \x90\x01\x01\xa0\x01\x02\x03 ";
    document(
        &codes.repeat(8),
        &font,
        vec![encoding, unicode, cid.to_vec(), descriptor(4, 11), stream("", &glyphs), open_sans()],
    )
}
