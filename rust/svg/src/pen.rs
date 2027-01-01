use crate::line::Lines;
use crate::matrix::{Matrix, sine_and_cosine};
use crate::memory::Error;
use std::f32::consts::PI;

const TINY: f32 = 1e-6;

#[derive(Default)]
pub struct Pen {
    x: f32,
    y: f32,
    control: (f32, f32),
    command: u8,
    needed: usize,
    values: [f32; 10],
    count: usize,
}

impl Pen {
    pub fn start<const IS_STRICT: bool>(&mut self, command: u8) {
        if IS_STRICT && family(command) != family(self.command) {
            self.control = (self.x, self.y);
        }
        self.command = command;
        self.needed = match command | 32 {
            b'h' | b'v' => 1,
            b'm' | b'l' | b't' => 2,
            b'q' | b's' => 4,
            b'c' => 6,
            b'a' => 7,
            _ => 0,
        };
        if matches!(command | 32, b'm' | b'z') {
            self.count = 0;
        }
    }

    pub fn expects_flag(&self) -> bool {
        self.command | 32 == b'a' && matches!(self.count, 3 | 4)
    }

    pub fn has_closed(&self) -> bool {
        self.command | 32 == b'z'
    }

    pub fn place(&self) -> (f32, f32) {
        (self.x, self.y)
    }

    pub fn jump(&mut self, point: (f32, f32)) {
        (self.x, self.y) = point;
        self.control = point;
    }

    fn point(&self, index: usize) -> (f32, f32) {
        let (x, y) = (self.values[index], self.values[index + 1]);
        if self.command & 32 != 0 { (self.x + x, self.y + y) } else { (x, y) }
    }

    #[inline(always)]
    pub fn take(&mut self, value: f32, lines: &mut Lines) -> Result<(), Error> {
        if let Some(free) = self.values.get_mut(self.count) {
            *free = value;
            self.count += 1;
        }
        if self.count < self.needed {
            return Ok(());
        }
        if !lines.records_joints {
            return self.draw(lines);
        }
        let before = lines.points.len();
        self.draw(lines)?;
        if lines.points.len() > before {
            lines.note_joint()?;
        }
        Ok(())
    }

    fn draw(&mut self, lines: &mut Lines) -> Result<(), Error> {
        let count = std::mem::take(&mut self.count);
        let is_relative = self.command & 32 != 0;
        match self.command | 32 {
            b'm' => {
                self.jump(self.point(0));
                self.command = b'L' | self.command & 32;
                return lines.move_to(self.x, self.y);
            }
            b'l' => self.jump(self.point(0)),
            b'h' => {
                let x = self.values[0];
                self.jump((if is_relative { self.x + x } else { x }, self.y));
            }
            b'v' => {
                let y = self.values[0];
                self.jump((self.x, if is_relative { self.y + y } else { y }));
            }
            b'c' => return self.curve(self.point(0), self.point(2), self.point(4), lines),
            b's' => return self.curve(self.mirrored(), self.point(0), self.point(2), lines),
            b'q' => return self.quadratic(self.point(0), self.point(2), lines),
            b't' => return self.quadratic(self.mirrored(), self.point(0), lines),
            b'a' => return self.arc(self.point(5), lines),
            _ => {
                if count >= 2 {
                    self.jump((self.values[count - 2], self.values[count - 1]));
                }
                return Ok(());
            }
        }
        lines.line_to(self.x, self.y)
    }

    fn mirrored(&self) -> (f32, f32) {
        (2.0 * self.x - self.control.0, 2.0 * self.y - self.control.1)
    }

    fn curve(
        &mut self,
        first: (f32, f32),
        second: (f32, f32),
        end: (f32, f32),
        lines: &mut Lines,
    ) -> Result<(), Error> {
        self.control = second;
        (self.x, self.y) = end;
        lines.curve_to([first.0, first.1, second.0, second.1, end.0, end.1])
    }

    fn quadratic(&mut self, control: (f32, f32), end: (f32, f32), lines: &mut Lines) -> Result<(), Error> {
        const PART: f32 = 2.0 / 3.0;
        let first = (self.x + PART * (control.0 - self.x), self.y + PART * (control.1 - self.y));
        let second = (end.0 + PART * (control.0 - end.0), end.1 + PART * (control.1 - end.1));
        self.curve(first, second, end, lines)?;
        self.control = control;
        Ok(())
    }

    fn arc(&mut self, end: (f32, f32), lines: &mut Lines) -> Result<(), Error> {
        let start = self.place();
        let [rx, ry, turn, large, clockwise, ..] = self.values;
        let (mut rx, mut ry) = (rx.abs(), ry.abs());
        let is_large = f64::from(large).abs() > 1e-6;
        let is_clockwise = f64::from(clockwise).abs() > 1e-6;
        self.jump(end);
        let (dx, dy) = (start.0 - end.0, start.1 - end.1);
        if (dx * dx + dy * dy).sqrt() < TINY || rx < TINY || ry < TINY {
            return lines.line_to(end.0, end.1);
        }
        let (sine, cosine) = sine_and_cosine(turn / 180.0 * PI);
        let px = cosine * dx / 2.0 + sine * dy / 2.0;
        let py = -sine * dx / 2.0 + cosine * dy / 2.0;
        let reach = (px * px) / (rx * rx) + (py * py) / (ry * ry);
        if reach > 1.0 {
            rx *= reach.sqrt();
            ry *= reach.sqrt();
        }
        let below = (rx * rx) * (py * py) + (ry * ry) * (px * px);
        let mut top = (rx * rx) * (ry * ry) - (rx * rx) * (py * py) - (ry * ry) * (px * px);
        if top < 0.0 {
            top = 0.0;
        }
        let mut side = if below > 0.0 { (top / below).sqrt() } else { 0.0 };
        if is_large == is_clockwise {
            side = -side;
        }
        let cx = side * rx * py / ry;
        let cy = side * -ry * px / rx;
        let middle = Matrix::new(
            cosine,
            sine,
            -sine,
            cosine,
            (start.0 + end.0) / 2.0 + cosine * cx - sine * cy,
            (start.1 + end.1) / 2.0 + sine * cx + cosine * cy,
        );
        let (ux, uy) = ((px - cx) / rx, (py - cy) / ry);
        let from = angle(1.0, 0.0, ux, uy);
        let mut sweep = angle(ux, uy, (-px - cx) / rx, (-py - cy) / ry);
        if !is_clockwise && sweep > 0.0 {
            sweep -= 2.0 * PI;
        } else if is_clockwise && sweep < 0.0 {
            sweep += 2.0 * PI;
        }
        if !sweep.is_finite() {
            return Ok(());
        }
        let parts = (sweep.abs() / (PI * 0.5) + 1.0) as u8;
        let half = (sweep / f32::from(parts)) / 2.0;
        let (sine, cosine) = sine_and_cosine(half);
        let length = (4.0 / 3.0 * (1.0 - cosine) / sine).abs();
        let handle = if sweep < 0.0 { -length } else { length };
        let mut last = ((0.0, 0.0), (0.0, 0.0));
        for part in 0..=parts {
            let angle = from + sweep * (f32::from(part) / f32::from(parts));
            let (dy, dx) = sine_and_cosine(angle);
            let point = middle.point(dx * rx, dy * ry);
            let lead = middle.vector(-dy * rx * handle, dx * ry * handle);
            if part > 0 {
                lines.curve_to([
                    last.0.0 + last.1.0,
                    last.0.1 + last.1.1,
                    point.0 - lead.0,
                    point.1 - lead.1,
                    point.0,
                    point.1,
                ])?;
            }
            last = (point, lead);
        }
        Ok(())
    }
}

fn family(command: u8) -> u8 {
    match command | 32 {
        b'c' | b's' => 1,
        b'q' | b't' => 2,
        _ => 0,
    }
}

fn angle(ux: f32, uy: f32, vx: f32, vy: f32) -> f32 {
    let ratio = (ux * vx + uy * vy) / ((ux * ux + uy * uy).sqrt() * (vx * vx + vy * vy).sqrt());
    if ratio >= 1.0 {
        return (ux * vy - uy * vx).atan2(ux * vx + uy * vy);
    }
    (if ux * vy < uy * vx { -1.0 } else { 1.0 }) * ratio.clamp(-1.0, 1.0).acos()
}
