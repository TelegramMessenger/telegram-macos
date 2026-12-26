use std::{
    env, fs,
    io::{self, BufWriter, Write},
    time::Instant,
};
use telegram_pdf::{
    Bytes, Dict, File, Lexer, Object, Unpack,
    budget::{Budget, PAGE_WORK},
    filters::FaxRows,
    picture::Plate,
};

struct Expanded<'a>(&'a [u8]);

impl Unpack for Expanded<'_> {
    fn unpack(&self, _: &str, _: &[u8], _: &Dict<'_>, limit: usize, _: &mut Budget<'_>) -> Option<Vec<u8>> {
        (self.0.len() <= limit).then(|| self.0.to_vec())
    }
    fn fax(&self, data: &[u8], spec: FaxRows, budget: &mut Budget<'_>) -> Option<(Vec<u8>, usize)> {
        if spec.columns != 16
            || spec.rows != 4
            || spec.scheme != -1
            || spec.aligned
            || spec.skip_end
            || data != [0x26, 0xa2, 0xff, 0xe0, 2, 0, 0x20]
            || !budget.charge(256, 64)
        {
            return None;
        }
        Some((self.0.to_vec(), data.len()))
    }
}

const MINIMAL: &[u8] = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>";

fn dictionary(data: &[u8]) -> Dict<'_> {
    let Some(Object::Dictionary(dict)) = Lexer::new(data, true).next() else { panic!("fixture dictionary") };
    dict
}

fn bench(n: usize, packed: bool) {
    let mut file = File::open(MINIMAL).expect("fixture");
    file.budget = Budget::new(PAGE_WORK, &|| false);
    let filter = if packed { "/Filter/RunLengthDecode" } else { "" };
    let header = format!("<</Width {n}/Height {n}/ColorSpace/DeviceRGB{filter}>>");
    let dict = dictionary(header.as_bytes());
    let count = n * n * 3;
    let data: Vec<_> = if packed {
        (0..count / 128).flat_map(|i| [129, i as u8]).collect()
    } else {
        (0..count).map(|i| i as u8).collect()
    };
    let start = Instant::now();
    let plate = Plate::read(Bytes::new(&data), &dict, &Dict::default(), &mut file, false).expect("RGB");
    let pic = plate.picture(2, 2, None, None, true, &mut file.budget).expect("picture");
    let elapsed = start.elapsed().as_nanos();
    let sum: usize = pic.pixels().iter().map(|&v| usize::from(v)).sum();
    println!("{sum} {} {} {elapsed}", file.budget.left(), file.budget.data());
}

fn run<'a>(
    [mode, across, down]: [u8; 3],
    dict: &Dict<'a>,
    bytes: Bytes<'a>,
    file: &mut File<'a>,
    out: &mut Vec<u8>,
) -> Option<()> {
    let (x, y) = (across as usize, down as usize);
    if mode == 0 {
        let result = file.decode(bytes, dict)?;
        out.extend((if result.image.is_none() { 1u32 } else { 2 }).to_le_bytes());
        out.extend_from_slice(&result.bytes);
        return Some(());
    }
    let plate = Plate::read(bytes, dict, &Dict::default(), file, false)?;
    if mode == 2 {
        let mask = plate.veil(x, y, &mut file.budget)?;
        for n in [3, mask.width(), mask.height()] {
            out.extend((n as u32).to_le_bytes())
        }
        for v in mask.values() {
            out.extend(v.to_le_bytes())
        }
        return Some(());
    }
    let mut mask = None;
    let mut matte = None;
    if mode == 3 {
        let gray = dictionary(b"<</Width 3/Height 2/ColorSpace/DeviceGray>>");
        mask = Plate::read(Bytes::new(&[0, 1, 65, 127, 254, 255]), &gray, &Dict::default(), file, false)
            .and_then(|m| m.veil(1, 1, &mut file.budget));
        if let Some(mask) = &mut mask {
            mask.turn()
        }
        matte = Some([12., 84., 210., 255.])
    }
    let pic = plate.picture(x, y, mask.as_ref(), matte, plate.is_smooth(), &mut file.budget)?;
    for n in [4, pic.width(), pic.height(), usize::from(pic.has_alpha())] {
        out.extend((n as u32).to_le_bytes())
    }
    for (u, v) in [(0., 0.), (0.25, 0.75), (0.6, 0.3), (1., 1.)] {
        for channel in pic.color(u, v) {
            out.extend(channel.to_le_bytes())
        }
    }
    out.extend_from_slice(pic.pixels());
    Some(())
}

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args().collect();
    if args.len() == 3 {
        bench(args[1].parse().expect("side"), args[2] == "1");
        return Ok(());
    }
    let data = fs::read(&args[1])?;
    let mut rest = &data[..];
    let mut output = BufWriter::new(fs::File::create(&args[2])?);
    let mut out = Vec::new();
    while !rest.is_empty() {
        let (header, tail) = rest.split_first_chunk::<15>().ok_or(io::ErrorKind::UnexpectedEof)?;
        let (flags, sizes) = header.split_first_chunk::<3>().ok_or(io::ErrorKind::UnexpectedEof)?;
        let mut slices = [&[][..]; 3];
        rest = tail;
        for (slot, &size) in slices.iter_mut().zip(sizes.as_chunks::<4>().0) {
            (*slot, rest) =
                rest.split_at_checked(u32::from_le_bytes(size) as usize).ok_or(io::ErrorKind::UnexpectedEof)?;
        }
        let service = Expanded(slices[2]);
        let mut file = File::with_options(MINIMAL, &|| false, &service).expect("fixture");
        file.budget = Budget::new(PAGE_WORK, &|| false);
        out.clear();
        run(*flags, &dictionary(slices[0]), Bytes::new(slices[1]), &mut file, &mut out);
        out.extend((file.budget.left() as u32).to_le_bytes());
        out.extend((file.budget.data() as u32).to_le_bytes());
        output.write_all(&(out.len() as u32).to_le_bytes())?;
        output.write_all(&out)?;
    }
    output.flush()
}
