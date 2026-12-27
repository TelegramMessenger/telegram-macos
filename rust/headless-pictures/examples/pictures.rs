#[path = "../tests/scene/mod.rs"]
mod scene;

use std::io::{BufRead, Write, stdin, stdout};
use std::time::Instant;

use scene::{Answer, Dice, answer, read};

struct Scenes {
    dice: Dice,
    line: String,
}

impl Scenes {
    fn between(&mut self, low: f64, high: f64) -> f64 {
        low + (high - low) * self.dice.below(1 << 30) as f64 / f64::from(1 << 30)
    }

    fn pick<T: Copy>(&mut self, values: &[T]) -> T {
        values[self.dice.below(values.len() as u64) as usize]
    }

    fn word(&mut self, word: &str, values: &[f64]) {
        self.line.push_str(word);
        self.line.push(' ');
        for value in values {
            self.line.push_str(&format!("{:x} ", value.to_bits()));
        }
    }

    fn numbers(&mut self, values: &[u64]) {
        for value in values {
            self.line.push_str(&format!("{value} "));
        }
    }

    fn value(&mut self, low: f64, high: f64) -> f64 {
        match self.dice.below(60) {
            0 => self.pick(&[f64::NAN, f64::INFINITY, -f64::INFINITY, f64::MAX, -1e300, 1e18, 1e-300, -0.0]),
            1..12 => self.pick(&[0.0, 1.0, low, high, (low + high) / 2.0]),
            12..24 => self.between(low, high).round(),
            _ => self.between(low, high),
        }
    }

    fn values<const N: usize>(&mut self, low: f64, high: f64) -> [f64; N] {
        [(); N].map(|()| self.value(low, high))
    }

    fn color(&mut self) {
        let space = self.space();
        self.numbers(&[space]);
        let values = self.values::<4>(0.0, 1.0);
        self.word("", &values);
    }

    fn space(&mut self) -> u64 {
        self.pick(&[0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 2])
    }

    fn leaf(&mut self) {
        match self.dice.below(12) {
            0 => {
                self.word("color", &[]);
                self.color();
            }
            1 | 2 => {
                let word = self.pick(&["linear", "radial"]);
                self.word(word, &[]);
                self.color();
                self.color();
                let values = self.values::<4>(0.0, 50.0);
                self.word("", &values);
            }
            3 => {
                let values = self.values::<5>(0.0, 40.0);
                self.word("rounded", &values);
                self.color();
            }
            _ => {
                let longest = self.pick(&[3, 20, 40, 80, 150]);
                let (width, height) = (1 + self.dice.below(longest), 1 + self.dice.below(longest));
                let (space, style, seed) = (self.space(), self.dice.below(6), self.dice.below(1 << 30));
                let count = width * height * 4;
                let count = if self.dice.below(200) == 0 { self.pick(&[0, count - 1, count + 4]) } else { count };
                self.word("image", &[]);
                self.numbers(&[width, height, space, style, seed, count]);
            }
        }
    }

    fn change(&mut self, budget: &mut u64) {
        match self.dice.below(30) {
            0..4 => {
                let (sx, sy) = (self.pick(&[1.0, 1.0, 0.5, 0.3, 2.0, -1.0, 0.95]), self.value(0.05, 3.0));
                let (x, y) = (self.value(-20.0, 20.0), self.value(-20.0, 20.0));
                let (sy, y) = if self.dice.below(2) == 0 { (sx, y.round()) } else { (sy, y) };
                let turned = self.dice.below(4) == 0;
                let parts = if turned { [0.0, sx, -sy, 0.0, x.round(), y] } else { [sx, 0.0, 0.0, sy, x.round(), y] };
                self.word("move", &parts);
            }
            4 => {
                let values = self.values::<6>(-2.0, 2.0);
                self.word("move", &values);
            }
            5 | 6 => {
                let angle = self.between(0.0, 6.3);
                let scale = self.pick(&[1.0, 0.4, 0.7, 2.5]);
                let (sin, cos) = (angle.sin() * scale, angle.cos() * scale);
                self.word("move", &[cos, sin, -sin, cos, 10.0, 5.0]);
            }
            7 | 8 => {
                let (x, y) = (self.between(-9.0, 9.0).round(), self.between(-9.0, 9.0).round());
                self.word("move", &[1.0, 0.0, 0.0, 1.0, x, y]);
            }
            9..12 => {
                let values = self.values::<2>(1.0, 90.0).map(|side| if side > 200.0 { side } else { side.round() });
                self.word("resize", &values);
            }
            12..15 => {
                let mut values = self.values::<4>(-10.0, 50.0);
                if self.dice.below(3) > 0 {
                    values = values.map(f64::round);
                }
                self.word("crop", &values);
            }
            15 => {
                let sigma = self.pick(&[0.4, 1.0, 2.5, 7.0, 20.0, 45.0, 70.0, 130.0]);
                self.word("blur", &[sigma]);
            }
            16 => self.word("encode", &[]),
            17 | 18 => self.word("decode", &[]),
            19 => {
                let values = self.values::<2>(-1.0, 1.0);
                self.word("grain", &values);
            }
            20 => {
                let values = self.values::<2>(1700.0, 20000.0);
                self.word("warmth", &values);
            }
            21 => {
                let values = self.values::<2>(-0.2, 1.1);
                self.word("shade", &values);
            }
            22 => {
                let count = self.pick(&[5, 5, 5, 3, 7, 0]);
                self.word("tones", &[]);
                self.numbers(&[count]);
                for _ in 0..count {
                    let value = self.value(0.0, 1.0);
                    self.word("", &[value]);
                }
            }
            23 => {
                let values = self.values::<4>(-1.0, 1.0);
                self.word("polynomial", &values);
            }
            24 => {
                let values = self.values::<3>(-0.5, 1.8);
                self.word("controls", &values);
            }
            25 => {
                let (size, seed) = (self.pick(&[2, 3, 9, 1]), self.dice.below(1 << 30));
                let damage = self.pick(&[0, 0, 0, 1, 1, 2, 3]);
                self.word("cube", &[]);
                self.numbers(&[size, seed, damage]);
            }
            26 => {
                let (values, colors) = (self.values::<10>(-1.0, 1.0), self.values::<6>(0.0, 1.0));
                self.word("adjust", &values);
                self.word("", &colors);
            }
            27 => self.word("enhance", &[]),
            _ => {
                self.word("copy", &[]);
                self.change(budget);
                self.join(budget);
            }
        }
    }

    fn join(&mut self, budget: &mut u64) {
        match self.dice.below(8) {
            0..3 => self.word("over", &[]),
            3 => {
                let amount = self.value(0.0, 1.0);
                self.word("dissolve", &[amount]);
            }
            4 => self.word("maximum", &[]),
            _ => {
                self.picture(budget);
                self.word("mask", &[]);
                let by_alpha = self.dice.below(2);
                self.numbers(&[by_alpha]);
            }
        }
    }

    fn picture(&mut self, budget: &mut u64) {
        self.leaf();
        while *budget > 0 {
            *budget -= 1;
            match self.dice.below(6) {
                0 => {
                    self.picture(budget);
                    self.join(budget);
                }
                1 => return,
                _ => self.change(budget),
            }
        }
    }

    fn scene(&mut self) -> String {
        self.line.clear();
        match self.dice.below(40) {
            0 => {
                let count = self.pick(&[0, 4, 400, 404, 401, 70_000, 65_536]);
                let (style, seed) = (self.dice.below(6), self.dice.below(1 << 30));
                let (from, to) = (self.space(), self.space());
                self.word("convert", &[]);
                self.numbers(&[count, style, seed, from, to]);
            }
            1 => {
                self.word("srgb", &[]);
                self.color();
            }
            _ => {
                let mut budget = self.pick(&[0, 1, 2, 4, 6, 10]);
                self.picture(&mut budget);
                self.word("render", &[]);
                let (space, linear, is_whole) = (self.space(), self.dice.below(2), self.dice.below(3) / 2);
                self.numbers(&[space, linear, is_whole]);
                if is_whole == 0 {
                    let (x, y) = (self.value(-20.0, 30.0), self.value(-20.0, 30.0));
                    let [width, height] = self.values(1.0, 110.0);
                    self.word("", &[x, y, width, height]);
                }
            }
        }
        std::mem::take(&mut self.line)
    }
}

fn main() -> Answer<()> {
    let words: Vec<String> = std::env::args().skip(1).collect();
    let mut output = stdout().lock();
    match words.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["scenes", seed, count] => {
            let mut scenes = Scenes { dice: Dice::new(seed.parse()?), line: String::new() };
            for _ in 0..count.parse()? {
                writeln!(output, "{}", scenes.scene())?;
            }
        }
        ["draw"] => {
            for line in stdin().lock().lines() {
                writeln!(output, "{}", answer(&line?)?.0)?;
            }
        }
        ["pixels"] => {
            for line in stdin().lock().lines() {
                if let Some(image) = answer(&line?)?.1 {
                    output.write_all(&image.pixels)?;
                }
            }
        }
        ["speed", rounds] => {
            for line in stdin().lock().lines() {
                let Some(task) = read(&line?)?.1 else { continue };
                let mut times = Vec::new();
                for _ in 0..rounds.parse()? {
                    let start = Instant::now();
                    let image = task.renderer.image(&task.picture, task.area);
                    times.push(start.elapsed().as_secs_f64() * 1000.0);
                    image.ok_or("nothing is drawn")?;
                }
                times.sort_by(f64::total_cmp);
                let last = times.len() - 1;
                writeln!(output, "{:.1} / {:.1} / {:.1}", times[0], times[last / 2], times[last])?;
            }
        }
        _ => return Err("scenes <seed> <count>, draw, pixels or speed <rounds>".into()),
    }
    Ok(())
}
