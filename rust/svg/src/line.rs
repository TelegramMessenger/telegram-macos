use crate::matrix::Matrix;
use crate::memory::{Error, Memory};
use std::ops::Range;

const BYTES_OF_A_PATH: usize = 40;
const BYTES_OF_A_POINT: usize = 8;
const FEWEST_POINTS: usize = 8;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Path {
    pub points: Range<usize>,
    pub is_closed: bool,
}

pub struct Lines {
    pub memory: Memory,
    pub points: Vec<f32>,
    pub paths: Vec<Path>,
    start: usize,
    room: usize,
}

impl Lines {
    pub fn new(memory: Memory) -> Self {
        Self { memory, points: Vec::new(), paths: Vec::new(), start: 0, room: 0 }
    }

    pub fn restart(&mut self, memory: Memory) {
        self.points.clear();
        self.paths.clear();
        (self.memory, self.start, self.room) = (memory, 0, 0);
    }

    pub fn first(&self) -> Option<(f32, f32)> {
        match self.points[self.start..] {
            [x, y, ..] => Some((x, y)),
            _ => None,
        }
    }

    fn last(&self) -> Option<(f32, f32)> {
        match self.points[self.start..] {
            [.., x, y] => Some((x, y)),
            _ => None,
        }
    }

    fn add<const COUNT: usize>(&mut self, values: [f32; COUNT]) -> Result<(), Error> {
        let needed = (self.points.len() - self.start + COUNT) / 2;
        while needed > self.room {
            let room = FEWEST_POINTS.max(self.room * 2);
            self.memory.take(room * BYTES_OF_A_POINT)?;
            self.room = room;
        }
        self.points.extend_from_slice(&values);
        Ok(())
    }

    pub fn move_to(&mut self, x: f32, y: f32) -> Result<(), Error> {
        if self.points.len() == self.start {
            return self.add([x, y]);
        }
        let last = self.points.len() - 2;
        self.points[last..].copy_from_slice(&[x, y]);
        Ok(())
    }

    pub fn line_to(&mut self, x: f32, y: f32) -> Result<(), Error> {
        let Some((from_x, from_y)) = self.last() else {
            return Ok(());
        };
        let (dx, dy) = (x - from_x, y - from_y);
        self.add([from_x + dx / 3.0, from_y + dy / 3.0, x - dx / 3.0, y - dy / 3.0, x, y])
    }

    pub fn curve_to(&mut self, curve: [f32; 6]) -> Result<(), Error> {
        self.add(curve)
    }

    pub fn reset(&mut self) {
        self.points.truncate(self.start);
    }

    pub fn end_path(&mut self, matrix: &Matrix, is_closed: bool) -> Result<(), Error> {
        let points = &mut self.points[self.start..];
        let count = points.len();
        if count < 8 || !(count / 2 - 1).is_multiple_of(3) {
            self.reset();
            return Ok(());
        }
        self.memory.take(BYTES_OF_A_PATH)?;
        self.memory.take(count * 4)?;
        for point in points.as_chunks_mut::<2>().0 {
            (point[0], point[1]) = matrix.point(point[0], point[1]);
        }
        let end = self.points.len();
        self.paths.push(Path { points: self.start..end, is_closed });
        self.start = end;
        Ok(())
    }
}
