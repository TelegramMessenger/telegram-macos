#![forbid(unsafe_code)]

use std::{
    cell::Cell,
    env, fs,
    io::{self, BufWriter, Write},
    time::Instant,
};
use telegram_pdf::{
    File,
    budget::Budget,
    font::{Font, FontSource, Fonts, Style},
};

struct Source<'a>(&'a [u8], Cell<Option<Style>>);

impl FontSource for Source<'_> {
    fn replacements(&self, style: Style) -> Vec<&[u8]> {
        self.1.set(Some(style));
        vec![self.0]
    }
    fn decode(&self, id: u32, bytes: &[u8]) -> Option<String> {
        if id == 0x8000_0632 && bytes.is_ascii() { String::from_utf8(bytes.to_vec()).ok() } else { None }
    }
}

#[derive(Default)]
struct Reply(Vec<u8>);
impl Reply {
    fn int(&mut self, n: i64) {
        self.0.extend_from_slice(&n.to_le_bytes());
    }
    fn real(&mut self, x: f64) {
        self.0.extend_from_slice(&x.to_le_bytes());
    }
    fn text(&mut self, s: Option<&str>) {
        self.int(s.map_or(-1, |text| text.len() as i64));
        if let Some(s) = s {
            self.0.extend_from_slice(s.as_bytes());
        }
    }
}

fn run(pdf: &[u8], codes: &[u8], limits: [usize; 3], source: &Source<'_>, bench: bool, reply: &mut Reply) {
    let [work, stop, held] = limits;
    let polls = Cell::new(0);
    let cancelled = || {
        polls.set(polls.get() + 1);
        polls.get() == stop
    };
    let Some(mut file) = File::open(pdf) else { return };
    file.budget = Budget::new(work, &cancelled);
    let _lock = file.budget.hold(held);
    let mut total = 0i64;
    let start = Instant::now();
    for i in 0..file.pages.len() {
        let resources = file.pages[i].resources.clone();
        let Some(dict) = file.dictionary(resources.get("Font")) else { continue };
        for (_, object) in dict.pairs() {
            let Some(info) = file.dictionary(Some(object)) else { continue };
            source.1.set(None);
            let face = Font::read(&info, &mut file, &mut Fonts::new(source));
            reply.int(source.1.get().map_or(-1, |s| s.family as i64 + 4 * i64::from(s.bold) + 8 * i64::from(s.italic)));
            let Some(mut face) = face else {
                reply.int(-1);
                continue;
            };
            reply.int(if face.is_painted { 2 } else { i64::from(face.is_vertical) });
            for x in face.matrix.0 {
                reply.real(x);
            }
            let mut at = 0;
            while let Some(letter) = face.letter(codes, &mut at, &mut file.budget) {
                if bench {
                    let outline = face.outline(letter.code, &mut file.budget);
                    total = total
                        .wrapping_add(outline.get(0).map_or(0, |p| p.len() as i64))
                        .wrapping_add(letter.code)
                        .wrapping_add(letter.advance.to_bits() as i64);
                    continue;
                }
                reply.int(at as i64);
                reply.int(letter.code);
                reply.int(i64::from(letter.is_space));
                reply.real(letter.advance);
                reply.real(letter.origin[0]);
                reply.real(letter.origin[1]);
                reply.text(letter.text.as_deref());
                let _ = face.outline(letter.code, &mut file.budget);
                reply.int(face.procedure(letter.code, &mut file).map_or(-1, |s| s.reference.number as i64));
                let outline = face.outline(letter.code, &mut file.budget);
                reply.int(outline.len() as i64);
                for contour in outline.iter() {
                    reply.int(contour.len() as i64);
                    for &[x, y] in contour {
                        reply.real(x);
                        reply.real(y);
                    }
                }
            }
        }
    }
    if bench {
        println!("{} {} {}", total, file.budget.left(), start.elapsed().as_nanos());
    }
    reply.int(file.budget.left() as i64);
    reply.int(file.budget.data() as i64);
    reply.int(polls.get() as i64);
}

fn size(input: &mut &[u8]) -> io::Result<usize> {
    input
        .split_off(..4)
        .and_then(|b| b.try_into().ok())
        .map(|n| u32::from_le_bytes(n) as usize)
        .ok_or(io::ErrorKind::UnexpectedEof.into())
}
fn read<'a>(input: &mut &'a [u8]) -> io::Result<&'a [u8]> {
    let n = size(input)?;
    input.split_off(..n).ok_or(io::ErrorKind::UnexpectedEof.into())
}
fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1);
    let bytes = fs::read(args.next().ok_or(io::ErrorKind::InvalidInput)?)?;
    let mut out = args.next().map(fs::File::create).transpose()?.map(BufWriter::new);
    let mut input = &bytes[..];
    let source = Source(read(&mut input)?, Cell::new(None));
    let mut reply = Reply::default();
    while !input.is_empty() {
        let limits = [size(&mut input)?, size(&mut input)?, size(&mut input)?];
        let pdf = read(&mut input)?;
        let codes = read(&mut input)?;
        reply.0.clear();
        run(pdf, codes, limits, &source, out.is_none(), &mut reply);
        if let Some(output) = out.as_mut() {
            output.write_all(&(reply.0.len() as u32).to_le_bytes())?;
            output.write_all(&reply.0)?;
        }
    }
    if let Some(mut output) = out {
        output.flush()?;
    }
    Ok(())
}
