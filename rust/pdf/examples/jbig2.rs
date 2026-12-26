use std::{
    cell::Cell,
    env, fs,
    io::{self, Write},
    time::Instant,
};
use telegram_pdf::{
    budget::Budget,
    jbig2::{self, Fax},
};

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take(&mut self, n: usize) -> &'a [u8] {
        let (data, rest) = self.0.split_at(n);
        self.0 = rest;
        data
    }
    fn number(&mut self) -> usize {
        self.take(4).iter().fold(0, |v, &b| (v << 8) | usize::from(b))
    }
    fn buffer(&mut self) -> &'a [u8] {
        let size = self.number();
        self.take(size)
    }
}

impl Fax for Input<'_> {
    fn compared(
        &mut self,
        input: &[u8],
        width: usize,
        height: usize,
        budget: &mut Budget<'_>,
    ) -> Option<(Vec<u8>, usize)> {
        let hash = input.iter().fold(0u64, |v, &b| v.wrapping_mul(257).wrapping_add(u64::from(b)));
        assert_eq!(self.take(8), hash.to_be_bytes());
        assert_eq!(self.number(), width);
        assert_eq!(self.number(), height);
        let polls = self.number();
        for _ in 0..polls {
            budget.spend(width);
        }
        let used = self.number();
        Some((self.buffer().to_vec(), used))
    }
}

fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1);
    let data = fs::read(args.next().expect("input file"))?;
    let replay = args.next().map(fs::read).transpose()?;
    let mut input = Input(&data);
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());
    let mut traces = Input(replay.as_deref().unwrap_or_default());
    while !input.0.is_empty() {
        let width = input.number();
        let height = input.number();
        let work = input.number();
        let stop = input.number();
        let shared = input.buffer();
        let bytes = input.buffer();
        let polls = Cell::new(0);
        let cancelled = || {
            polls.set(polls.get() + 1);
            polls.get() == stop
        };
        let mut budget = Budget::new(work, &cancelled);
        let mut fax = Input(if replay.is_some() { traces.buffer() } else { &[] });
        let start = Instant::now();
        let result = jbig2::decode(bytes, shared, width, height, &mut budget, &mut fax);
        let elapsed = start.elapsed().as_nanos();
        assert!(fax.0.is_empty());
        if replay.is_none() {
            let image = result.expect("benchmark image");
            writeln!(
                output,
                "{elapsed} {} {} {}",
                image.len(),
                image.iter().copied().map(u64::from).sum::<u64>(),
                budget.left()
            )?;
        } else {
            write!(output, "{} {} {} ", polls.get(), budget.left(), budget.data())?;
            match result {
                None => writeln!(output, "-")?,
                Some(bytes) if bytes.is_empty() => writeln!(output, "_")?,
                Some(bytes) => {
                    for b in bytes {
                        write!(output, "{b:02x}")?;
                    }
                    writeln!(output)?;
                }
            }
        }
    }
    assert!(traces.0.is_empty());
    output.flush()
}
