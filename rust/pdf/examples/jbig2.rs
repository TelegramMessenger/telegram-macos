use std::{
    cell::Cell,
    env, fs,
    io::{self, Write},
    time::Instant,
};
use telegram_pdf::{budget::Budget, jbig2};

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

fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1);
    let data = fs::read(args.next().expect("input file"))?;
    let is_bench = args.next().is_some();
    let mut input = Input(&data);
    let stdout = io::stdout();
    let mut output = io::BufWriter::new(stdout.lock());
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
        let start = Instant::now();
        let result = jbig2::decode(bytes, shared, width, height, &mut budget);
        let elapsed = start.elapsed().as_nanos();
        if is_bench {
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
    output.flush()
}
