use telegram_pdf::{
    Bytes, Dict, File, Lexer, Object,
    budget::{Budget, PAGE_WORK},
    jbig2, jpeg,
    picture::Plate,
};

const MINIMAL: &[u8] = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>";

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).expect("hex")).collect()
}

fn dictionary(data: &[u8]) -> Dict<'_> {
    let Some(Object::Dictionary(dict)) = Lexer::new(data, true).next() else { panic!("dictionary") };
    dict
}

fn filtered(header: &str, data: &str) -> Option<Vec<u8>> {
    let (header, data) = (bytes(header), bytes(data));
    let mut file = File::open(MINIMAL)?;
    let result = file.decode(Bytes::new(&data), &dictionary(&header))?;
    Some(result.bytes.to_vec())
}

fn painted(steps: &str, header: &str, data: &str) -> Option<Vec<u8>> {
    let [x, y] = *steps.as_bytes() else { panic!("steps") };
    let (header, data) = (bytes(header), bytes(data));
    let mut file = File::open(MINIMAL)?;
    let plate = Plate::read(Bytes::new(&data), &dictionary(&header), &Dict::default(), &mut file, false, [1.; 2])?;
    let (x, y) = (usize::from(x - b'0'), usize::from(y - b'0'));
    let picture = plate.picture(x, y, None, None, plate.is_smooth(), &mut file.budget)?;
    Some(picture.pixels().to_vec())
}

fn scanned(size: &str, data: &str) -> Option<Vec<u8>> {
    let (width, height) = size.split_once('x').expect("size");
    let (shared, data) = data.split_once('/').expect("shared data");
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let (width, height) = (width.parse().expect("width"), height.parse().expect("height"));
    jbig2::decode(&bytes(data), &bytes(shared), width, height, &mut budget)
}

fn photo(transform: &str, data: &str) -> Option<Vec<u8>> {
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    Some(jpeg::decode(&bytes(data), transform.parse().ok(), &mut budget)?.samples.to_vec())
}

fn summary(answer: Option<Vec<u8>>) -> String {
    let Some(answer) = answer else { return "-".into() };
    let hash = answer
        .iter()
        .fold(0xcbf2_9ce4_8422_2325, |hash: u64, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3));
    format!("{}:{hash:016x}", answer.len())
}

#[test]
fn whole_streams_have_the_answers_of_swift() {
    for (index, line) in include_str!("whole_streams.txt").lines().enumerate() {
        let parts: Vec<_> = line.split(' ').collect();
        let [kind, first, second, expected] = parts[..] else { panic!("line {index}") };
        let answer = match kind {
            "filter" => filtered(first, second),
            "jpeg" => photo(first, second),
            "jbig2" => scanned(first, second),
            _ => painted(&kind[3..], first, second),
        };
        assert_eq!(summary(answer), expected, "{kind} in line {index}");
    }
}
