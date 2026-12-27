use super::plan::{LANES, Lanes};
use crate::{Lexer, Object, budget::Budget};
use std::f64::consts::PI;

const TOKENS: usize = 1 << 16;
const STEPS: i32 = 1 << 14;
const STACK_LIMIT: usize = 256;
const MAX_COPY: usize = 128;

pub(super) struct Program(pub(super) Box<[Step]>);

pub(super) trait Unary: Sync {
    fn one(&self, value: f64) -> f64;
    fn lanes(&self, values: &Lanes, output: &mut Lanes);
}

impl<F: Fn(f64) -> f64 + Sync> Unary for F {
    fn one(&self, value: f64) -> f64 {
        self(value)
    }
    fn lanes(&self, values: &Lanes, output: &mut Lanes) {
        *output = values.map(self);
    }
}

pub(super) trait Binary: Sync {
    fn one(&self, left: f64, right: f64) -> f64;
    fn lanes(&self, left: &Lanes, right: &Lanes, output: &mut Lanes);
}

impl<F: Fn(f64, f64) -> f64 + Sync> Binary for F {
    fn one(&self, left: f64, right: f64) -> f64 {
        self(left, right)
    }
    fn lanes(&self, left: &Lanes, right: &Lanes, output: &mut Lanes) {
        for i in 0..LANES {
            output[i] = self(left[i], right[i]);
        }
    }
}

pub(super) enum Step {
    Push(f64),
    Pop,
    Dup,
    Exch,
    Copy,
    Index,
    Roll,
    Unary(&'static dyn Unary),
    Binary(&'static dyn Binary),
    Branch(Box<(Program, Option<Program>)>),
}

pub(super) fn whole(x: f64) -> i32 {
    if x.is_finite() { x as i32 } else { 0 }
}

fn ratio(x: f64, y: f64) -> f64 {
    if y == 0.0 { 0.0 } else { x / y }
}

impl Step {
    fn operator(word: &str) -> Option<Self> {
        use Step::*;
        Some(match word {
            "pop" => Pop,
            "dup" => Dup,
            "exch" => Exch,
            "copy" => Copy,
            "index" => Index,
            "roll" => Roll,
            "abs" => Unary(&f64::abs),
            "neg" => Unary(&|x: f64| -x),
            "ceiling" => Unary(&f64::ceil),
            "floor" => Unary(&f64::floor),
            "round" => Unary(&|x: f64| (x + 0.5).floor()),
            "truncate" | "cvi" => Unary(&f64::trunc),
            "sqrt" => Unary(&|x: f64| if x >= 0.0 { x.sqrt() } else { 0.0 }),
            "sin" => Unary(&|x: f64| (x * PI / 180.0).sin()),
            "cos" => Unary(&|x: f64| (x * PI / 180.0).cos()),
            "ln" => Unary(&f64::ln),
            "log" => Unary(&f64::log10),
            "cvr" => Unary(&|x: f64| x),
            "not" => Unary(&|x: f64| {
                if x == 0.0 {
                    1.0
                } else if x == 1.0 {
                    0.0
                } else {
                    -x - 1.0
                }
            }),
            "add" => Binary(&|x: f64, y: f64| x + y),
            "sub" => Binary(&|x: f64, y: f64| x - y),
            "mul" => Binary(&|x: f64, y: f64| x * y),
            "div" => Binary(&ratio),
            "idiv" => Binary(&|x: f64, y: f64| ratio(x, y).trunc()),
            "mod" => Binary(&|x: f64, y: f64| if y == 0.0 { 0.0 } else { x % y }),
            "exp" => Binary(&f64::powf),
            "atan" => Binary(&|x: f64, y: f64| {
                let angle = x.atan2(y) * 180.0 / PI;
                if angle < 0.0 { angle + 360.0 } else { angle }
            }),
            "eq" => Binary(&|x: f64, y: f64| f64::from(x == y)),
            "ne" => Binary(&|x: f64, y: f64| f64::from(x != y)),
            "gt" => Binary(&|x: f64, y: f64| f64::from(x > y)),
            "ge" => Binary(&|x: f64, y: f64| f64::from(x >= y)),
            "lt" => Binary(&|x: f64, y: f64| f64::from(x < y)),
            "le" => Binary(&|x: f64, y: f64| f64::from(x <= y)),
            "and" => Binary(&|x: f64, y: f64| f64::from(whole(x) & whole(y))),
            "or" => Binary(&|x: f64, y: f64| f64::from(whole(x) | whole(y))),
            "xor" => Binary(&|x: f64, y: f64| f64::from(whole(x) ^ whole(y))),
            "bitshift" => Binary(&|x: f64, y: f64| {
                let shift = whole(y).clamp(-31, 31);
                f64::from(if shift >= 0 { whole(x) << shift } else { whole(x) >> -shift })
            }),
            _ => return None,
        })
    }
}

impl Program {
    pub(super) fn read(bytes: &[u8]) -> Option<(Self, usize)> {
        let mut lexer = Lexer::new(bytes, false);
        if lexer.next()?.word()? != "{" {
            return None;
        }
        let mut room = TOKENS;
        let program = Self::block(&mut lexer, 0, &mut room)?;
        Some((program, TOKENS - room))
    }

    fn block(lexer: &mut Lexer<'_>, depth: usize, room: &mut usize) -> Option<Self> {
        if depth >= 32 {
            return None;
        }
        let mut steps = Vec::new();
        let mut blocks = Vec::new();
        while let Some(token) = lexer.next() {
            *room = room.checked_sub(1)?;
            steps.push(match token {
                Object::Number(x) => Step::Push(x),
                Object::Bool(flag) => Step::Push(f64::from(flag)),
                Object::Word(word) => match word.text() {
                    "{" => {
                        blocks.push(Self::block(lexer, depth + 1, room)?);
                        continue;
                    }
                    "}" => return Some(Self(steps.into_boxed_slice())),
                    "if" => Step::Branch(Box::new((blocks.pop()?, None))),
                    "ifelse" => {
                        let other = blocks.pop()?;
                        Step::Branch(Box::new((blocks.pop()?, Some(other))))
                    }
                    word => Step::operator(word)?,
                },
                _ => return None,
            });
        }
        None
    }

    pub(super) fn evaluate(&self, input: &[f64], domain: &[f64], output: &mut [f64], budget: &mut Budget<'_>) {
        let mut stack = Stack { data: [0.0; STACK_LIMIT + MAX_COPY], len: input.len(), room: STEPS };
        let values = if input.len() >= STACK_LIMIT {
            if !self.0.is_empty() {
                stack.room -= 1;
            }
            input
        } else {
            stack.data[..input.len()].copy_from_slice(input);
            for (value, pair) in stack.data[..input.len()].iter_mut().zip(domain.as_chunks::<2>().0) {
                *value = super::bounded(*value, pair[0], pair[1]);
            }
            stack.run(self);
            &stack.data[..stack.len]
        };
        budget.charge((STEPS - stack.room) as usize, 32);
        let count = values.len().min(output.len());
        output[..count].copy_from_slice(&values[values.len() - count..]);
        output[count..].fill(0.0);
    }
}

struct Stack {
    data: [f64; STACK_LIMIT + MAX_COPY],
    len: usize,
    room: i32,
}

impl Stack {
    fn pop(&mut self) -> Option<f64> {
        self.len = self.len.checked_sub(1)?;
        Some(self.data[self.len])
    }

    fn push(&mut self, value: f64) {
        self.data[self.len] = value;
        self.len += 1;
    }

    fn run(&mut self, program: &Program) -> Option<()> {
        for op in &program.0 {
            self.room -= 1;
            if self.room <= 0 || self.len >= STACK_LIMIT {
                return None;
            }
            match op {
                Step::Push(x) => self.push(*x),
                Step::Pop => {
                    self.pop();
                }
                Step::Dup => {
                    if self.len != 0 {
                        self.push(self.data[self.len - 1]);
                    }
                }
                Step::Exch => {
                    if self.len >= 2 {
                        self.data.swap(self.len - 2, self.len - 1);
                    }
                }
                Step::Copy => {
                    let n = whole(self.pop().unwrap_or(0.0)).max(0) as usize;
                    self.room -= (n.min(MAX_COPY) / 8) as i32;
                    if n <= MAX_COPY && n <= self.len {
                        self.data.copy_within(self.len - n..self.len, self.len);
                        self.len += n;
                    }
                }
                Step::Index => {
                    let index = whole(self.pop().unwrap_or(0.0)) as usize;
                    if index < self.len {
                        self.push(self.data[self.len - 1 - index]);
                    }
                }
                Step::Roll => {
                    let turn = whole(self.pop().unwrap_or(0.0));
                    let n = whole(self.pop().unwrap_or(0.0)) as usize;
                    if n != 0 && n <= self.len {
                        self.room -= (n / 8) as i32;
                        self.data[self.len - n..self.len].rotate_right(turn.rem_euclid(n as i32) as usize);
                    }
                }
                Step::Branch(branch) => {
                    if self.pop()? != 0.0 {
                        self.run(&branch.0);
                    } else if let Some(other) = &branch.1 {
                        self.run(other);
                    }
                }
                Step::Unary(op) => {
                    let value = self.pop()?;
                    self.push(op.one(value));
                }
                Step::Binary(op) => {
                    let right = self.pop()?;
                    let left = self.pop()?;
                    self.push(op.one(left, right));
                }
            }
        }
        Some(())
    }
}
