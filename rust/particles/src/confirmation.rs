use crate::grains::{Column, NOTHING, Puff, RETURNING, RISING, Scratch};

pub const STATES: usize = FIRST_COLUMN + COLUMNS;
pub const SPRITES: usize = RISING_SPRITES + COLUMNS * RETURNING;

const PUFFS: usize = 120;
const COLUMNS: usize = 120;
const FIRST_COLUMN: usize = 2 + PUFFS;
const RISING_SPRITES: usize = PUFFS * RISING;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Input {
    pub size: [f64; 2],
    pub progress: f64,
    pub steps: i64,
    pub delta: f64,
    pub reduced_motion: bool,
    pub emitting: bool,
}

#[derive(Clone, Debug)]
pub struct Confirmation {
    states: Box<[[f32; 4]]>,
    time: f32,
    cursor: usize,
    edge: f64,
    height: f32,
    puffs: Vec<Puff>,
    columns: Vec<Column>,
    sprites: Vec<[f32; 8]>,
}

impl Default for Confirmation {
    fn default() -> Self {
        Self::new()
    }
}

impl Confirmation {
    pub fn new() -> Self {
        Self {
            states: vec![[0.0, -100.0, 0.0, 0.0]; STATES].into_boxed_slice(),
            time: 0.0,
            cursor: 0,
            edge: 0.0,
            height: 0.0,
            puffs: vec![Puff::new(); PUFFS],
            columns: vec![Column::new(); COLUMNS],
            sprites: vec![NOTHING; SPRITES],
        }
    }

    pub fn states(&self) -> &[[f32; 4]] {
        &self.states
    }

    pub fn sprites(&self) -> &[[f32; 8]] {
        &self.sprites
    }

    pub fn advance(&mut self, input: &Input) {
        let ([width, height], progress) = (input.size, input.progress);
        let delta = if input.delta > 0.05 { 0.05 } else { input.delta };
        self.time += (delta * input.steps as f64) as f32;
        let edge = if progress > 0.0 { 23.0 + (width - 46.0) * progress } else { 0.0 };
        self.move_edge(edge, width, height as f32);
        let is_emitting = input.emitting && !input.reduced_motion && progress > 0.0 && progress < 1.0;
        self.emit([edge as f32, self.time, progress as f32], is_emitting);
        self.states[0] = [edge as f32, self.time, progress as f32, f32::from(u8::from(input.reduced_motion))];
        self.draw(width as f32, input.reduced_motion);
    }

    fn move_edge(&mut self, edge: f64, width: f64, height: f32) {
        let is_resized = height.to_bits() != self.height.to_bits();
        for (index, (column, state)) in self.columns.iter_mut().zip(&mut self.states[FIRST_COLUMN..]).enumerate() {
            let x = width * (index as f64 + 0.5) / 120.0;
            if x < edge {
                *state = [0.0; 4];
            } else if x < self.edge && x >= edge {
                *state = [self.time, 1.0, 0.0, 0.0];
                column.start(index, RISING_SPRITES, self.time);
                column.wait(index, height);
            } else if is_resized && state[1] > 0.0 {
                column.wait(index, height);
            }
        }
        (self.edge, self.height) = (edge, height);
    }

    fn emit(&mut self, state: [f32; 3], is_emitting: bool) {
        let index = self.cursor;
        let [edge, time, progress] = state;
        self.states[1 + index] = [edge, time, progress, f32::from(u8::from(is_emitting))];
        self.sprites[index * RISING..][..RISING].fill(NOTHING);
        self.puffs[index].clear();
        if is_emitting {
            self.puffs[index].start(index, state);
        }
        self.cursor = (index + 1) % PUFFS;
    }

    fn draw(&mut self, width: f32, is_reduced: bool) {
        let (time, height, mut scratch) = (self.time, self.height, Scratch::new());
        let (rising, returning) = self.sprites.split_at_mut(RISING_SPRITES);
        let rising = rising.as_chunks_mut().0.iter_mut().zip(&self.states[1..]);
        for (puff, (sprites, [_, birth, progress, _])) in self.puffs.iter_mut().zip(rising) {
            if is_reduced {
                puff.hide(sprites);
            } else {
                puff.draw(sprites, &mut scratch, time - birth, [*progress, height]);
            }
        }
        let returning = returning.as_chunks_mut().0.iter_mut().zip(&self.states[FIRST_COLUMN..]);
        for (index, (column, (sprites, [birth, strength, ..]))) in self.columns.iter_mut().zip(returning).enumerate() {
            if is_reduced || *strength <= 0.0 {
                column.hide(sprites);
            } else {
                let center = (index as f32 + 0.5) * width / 120.0;
                column.draw(sprites, &mut scratch, time - birth, [center, width, height]);
            }
        }
    }
}
