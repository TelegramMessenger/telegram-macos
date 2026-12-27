use super::{
    bounded,
    calculator::{Binary, Program, Step, Unary, whole},
};
use std::array::from_fn;

pub(crate) const LANES: usize = 16;
const MOST_CELLS: usize = 1 << 10;
const MOST_DEPTH: usize = 128;
const MOST_STEPS: u32 = 1 << 13;

pub(crate) type Lanes = [f64; LANES];
type Cell = u16;

enum Move {
    One(&'static dyn Unary, Cell, Cell),
    Two(&'static dyn Binary, [Cell; 2], Cell),
    Choice(Box<Choice>),
}

struct Choice {
    test: Cell,
    arms: [Arm; 2],
    joins: Vec<([Cell; 2], Cell)>,
}

#[derive(Default)]
struct Arm {
    moves: Vec<Move>,
    steps: u32,
}

pub(super) struct Plan {
    cells: Vec<Lanes>,
    arm: Arm,
    results: Vec<Cell>,
}

#[derive(Clone, Copy)]
struct Value {
    cell: Cell,
    known: Option<f64>,
}

#[derive(Clone, Default)]
struct Stack {
    values: Vec<Value>,
    uneven: bool,
}

impl Stack {
    fn has(&self, count: usize) -> Option<bool> {
        let enough = count <= self.values.len();
        (enough || !self.uneven).then_some(enough)
    }

    fn pop(&mut self) -> Option<Value> {
        self.values.pop()
    }

    fn count(&mut self) -> Option<i32> {
        Some(whole(self.pop()?.known?))
    }

    fn push(&mut self, value: Value) {
        self.values.push(value);
    }
}

struct Planner {
    cells: Vec<Lanes>,
    steps: u32,
}

impl Planner {
    fn cell(&mut self) -> Option<Cell> {
        (self.cells.len() < MOST_CELLS).then(|| {
            self.cells.push([0.; LANES]);
            (self.cells.len() - 1) as Cell
        })
    }

    fn count(&mut self, arm: &mut Arm, values: usize) {
        arm.steps += values as u32 / 8;
        self.steps += values as u32 / 8;
    }

    fn constant(&mut self, value: f64) -> Option<Value> {
        let cell = self.cell()?;
        self.cells[usize::from(cell)] = [value; LANES];
        Some(Value { cell, known: Some(value) })
    }

    fn arm(&mut self, program: &Program, stack: &mut Stack, arm: &mut Arm) -> Option<()> {
        for step in &program.0 {
            self.count(arm, 8);
            if stack.values.len() >= MOST_DEPTH || self.steps >= MOST_STEPS {
                return None;
            }
            match step {
                Step::Push(value) => stack.push(self.constant(*value)?),
                Step::Pop => {
                    if stack.has(1)? {
                        stack.pop();
                    }
                }
                Step::Dup => {
                    if stack.has(1)? {
                        stack.values.extend_from_within(stack.values.len() - 1..);
                    }
                }
                Step::Exch => {
                    if stack.has(2)? {
                        let count = stack.values.len();
                        stack.values.swap(count - 2, count - 1);
                    }
                }
                Step::Copy => {
                    let count = stack.count()?.max(0) as usize;
                    if count > MOST_DEPTH {
                        return None;
                    }
                    self.count(arm, count);
                    if stack.has(count)? {
                        stack.values.extend_from_within(stack.values.len() - count..);
                    }
                }
                Step::Index => {
                    let index = stack.count()? as usize;
                    if stack.has(index.saturating_add(1))? {
                        stack.push(stack.values[stack.values.len() - 1 - index]);
                    }
                }
                Step::Roll => {
                    let turn = stack.count()?;
                    let count = stack.count()? as usize;
                    if stack.has(count)? && count != 0 {
                        self.count(arm, count);
                        let start = stack.values.len() - count;
                        stack.values[start..].rotate_right(turn.rem_euclid(count as i32) as usize);
                    }
                }
                Step::Unary(step) => {
                    let value = stack.pop()?;
                    stack.push(if let Some(known) = value.known {
                        self.constant(step.one(known))?
                    } else {
                        let cell = self.cell()?;
                        arm.moves.push(Move::One(*step, value.cell, cell));
                        Value { cell, known: None }
                    });
                }
                Step::Binary(step) => {
                    let right = stack.pop()?;
                    let left = stack.pop()?;
                    stack.push(if let (Some(left), Some(right)) = (left.known, right.known) {
                        self.constant(step.one(left, right))?
                    } else {
                        let cell = self.cell()?;
                        arm.moves.push(Move::Two(*step, [left.cell, right.cell], cell));
                        Value { cell, known: None }
                    });
                }
                Step::Branch(branch) => self.branch(branch, stack, arm)?,
            }
        }
        Some(())
    }

    fn branch(&mut self, branch: &(Program, Option<Program>), stack: &mut Stack, arm: &mut Arm) -> Option<()> {
        let test = stack.pop()?;
        let (yes, no) = (Some(&branch.0), branch.1.as_ref());
        if let Some(known) = test.known {
            return if let Some(program) = if known != 0. { yes } else { no } {
                self.arm(program, stack, arm)
            } else {
                Some(())
            };
        }
        let mut other = stack.clone();
        let mut arms = [Arm::default(), Arm::default()];
        self.arm(yes?, stack, &mut arms[0])?;
        if let Some(program) = no {
            self.arm(program, &mut other, &mut arms[1])?;
        }
        let count = stack.values.len().min(other.values.len());
        stack.uneven |= other.uneven || stack.values.len() != other.values.len();
        stack.values.drain(..stack.values.len() - count);
        other.values.drain(..other.values.len() - count);
        let mut joins = Vec::new();
        for (value, other) in stack.values.iter_mut().zip(other.values) {
            if value.cell != other.cell {
                let cell = self.cell()?;
                joins.push(([value.cell, other.cell], cell));
                *value = Value { cell, known: None };
            }
        }
        arm.moves.push(Move::Choice(Box::new(Choice { test: test.cell, arms, joins })));
        Some(())
    }
}

fn run(arm: &Arm, cells: &mut [Lanes], active: &[bool; LANES], steps: &mut [u32; LANES]) {
    for (steps, &active) in steps.iter_mut().zip(active) {
        *steps += if active { arm.steps } else { 0 };
    }
    for step in &arm.moves {
        match step {
            &Move::One(step, from, to) => {
                let value = cells[usize::from(from)];
                step.lanes(&value, &mut cells[usize::from(to)]);
            }
            &Move::Two(step, [left, right], to) => {
                let (left, right) = (cells[usize::from(left)], cells[usize::from(right)]);
                step.lanes(&left, &right, &mut cells[usize::from(to)]);
            }
            Move::Choice(choice) => {
                let Choice { test, arms, joins } = &**choice;
                let yes = cells[usize::from(*test)].map(|value| value != 0.);
                for (arm, side) in arms.iter().zip([true, false]) {
                    let active = from_fn(|i| active[i] && yes[i] == side);
                    if active.contains(&true) {
                        run(arm, cells, &active, steps);
                    }
                }
                for &([left, right], to) in joins {
                    let (left, right) = (cells[usize::from(left)], cells[usize::from(right)]);
                    cells[usize::from(to)] = from_fn(|i| if yes[i] { left[i] } else { right[i] });
                }
            }
        }
    }
}

impl Plan {
    pub(super) fn new(program: &Program, inputs: usize, outputs: usize) -> Option<Self> {
        let mut planner = Planner { cells: Vec::new(), steps: 0 };
        let mut stack = Stack::default();
        for _ in 0..inputs {
            stack.push(Value { cell: planner.cell()?, known: None });
        }
        let mut arm = Arm::default();
        planner.arm(program, &mut stack, &mut arm)?;
        let results =
            if stack.has(outputs)? { &stack.values[stack.values.len() - outputs..] } else { &stack.values[..] };
        let results = results.iter().map(|value| value.cell).collect();
        Some(Self { cells: planner.cells, arm, results })
    }

    pub(super) fn run(&mut self, inputs: &[Lanes], domain: &[f64], outputs: &mut [Lanes]) -> [u32; LANES] {
        for (i, (cell, input)) in self.cells.iter_mut().zip(inputs).enumerate() {
            *cell = *input;
            if let Some(&[low, high]) = domain.as_chunks::<2>().0.get(i) {
                *cell = input.map(|value| bounded(value, low, high));
            }
        }
        let mut steps = [0; LANES];
        run(&self.arm, &mut self.cells, &[true; LANES], &mut steps);
        for (output, &cell) in outputs.iter_mut().zip(&self.results) {
            *output = self.cells[usize::from(cell)];
        }
        steps
    }
}
