use crate::line::Lines;
use crate::matrix::Matrix;
use crate::memory::Error;
use crate::number::{next_path_item, next_value, number, starts_number};
use crate::pen::Pen;
use crate::scan::{byte, is_digit, is_separator, skip};

const KAPPA: f32 = 0.552_284_8;

impl Lines {
    pub fn trace<const IS_STRICT: bool>(&mut self, data: &[u8], matrix: &Matrix) -> Result<(), Error> {
        let mut pen = Pen::default();
        let mut index = 0;
        loop {
            index += usize::from(is_separator(byte(data, index)));
            if IS_STRICT && pen.expects_flag() {
                index = skip(data, index, is_separator);
                let flag = byte(data, index);
                if is_digit(flag) {
                    pen.take(if flag == b'0' { 0.0 } else { 1.0 }, self)?;
                    index += 1;
                    continue;
                }
            }
            if starts_number(byte(data, index)) {
                let (value, end) = next_value(data, index);
                index = end;
                pen.take(value as f32, self)?;
                continue;
            }
            index = skip(data, index, is_separator);
            let Some(&command) = data.get(index) else {
                break;
            };
            if starts_number(command) {
                continue;
            }
            index += 1;
            if command | 32 == b'e' {
                pen.take(0.0, self)?;
                continue;
            }
            let is_dot = IS_STRICT && !pen.has_closed() && self.holds_one_point();
            pen.start::<IS_STRICT>(command);
            match command | 32 {
                b'm' => {
                    self.end_path(matrix, false)?;
                }
                b'z' => {
                    if let Some(first) = self.first() {
                        pen.jump(first);
                        if is_dot {
                            self.line_to(first.0, first.1)?;
                        }
                    }
                    self.end_path(matrix, true)?;
                    let (x, y) = pen.place();
                    self.move_to(x, y)?;
                }
                _ => {}
            }
        }
        self.end_path(matrix, false)
    }

    pub fn rect(&mut self, [x, y, w, h]: [f32; 4], [mut rx, mut ry]: [f32; 2], matrix: &Matrix) -> Result<(), Error> {
        if rx < 0.0 && ry > 0.0 {
            rx = ry;
        }
        if ry < 0.0 && rx > 0.0 {
            ry = rx;
        }
        if rx < 0.0 {
            rx = 0.0;
        }
        if ry < 0.0 {
            ry = 0.0;
        }
        if rx > w / 2.0 {
            rx = w / 2.0;
        }
        if ry > h / 2.0 {
            ry = h / 2.0;
        }
        if w == 0.0 || h == 0.0 {
            return Ok(());
        }
        if rx < 0.00001 || ry < 0.0001 {
            self.move_to(x, y)?;
            self.line_to(x + w, y)?;
            self.line_to(x + w, y + h)?;
            self.line_to(x, y + h)?;
        } else {
            let k = 1.0 - KAPPA;
            let (kx, ky) = (rx * k, ry * k);
            self.move_to(x + rx, y)?;
            self.line_to(x + w - rx, y)?;
            self.curve_to([x + w - kx, y, x + w, y + ky, x + w, y + ry])?;
            self.line_to(x + w, y + h - ry)?;
            self.curve_to([x + w, y + h - ky, x + w - kx, y + h, x + w - rx, y + h])?;
            self.line_to(x + rx, y + h)?;
            self.curve_to([x + kx, y + h, x, y + h - ky, x, y + h - ry])?;
            self.line_to(x, y + ry)?;
            self.curve_to([x, y + ky, x + kx, y, x + rx, y])?;
        }
        self.end_path(matrix, true)
    }

    pub fn oval(&mut self, [x, y]: [f32; 2], [rx, ry]: [f32; 2], matrix: &Matrix) -> Result<(), Error> {
        if !(rx > 0.0 && ry > 0.0) {
            return Ok(());
        }
        let (kx, ky) = (rx * KAPPA, ry * KAPPA);
        self.move_to(x + rx, y)?;
        self.curve_to([x + rx, y + ky, x + kx, y + ry, x, y + ry])?;
        self.curve_to([x - kx, y + ry, x - rx, y + ky, x - rx, y])?;
        self.curve_to([x - rx, y - ky, x - kx, y - ry, x, y - ry])?;
        self.curve_to([x + kx, y - ry, x + rx, y - ky, x + rx, y])?;
        self.end_path(matrix, true)
    }

    pub fn line(&mut self, from: [f32; 2], to: [f32; 2], matrix: &Matrix) -> Result<(), Error> {
        self.move_to(from[0], from[1])?;
        self.line_to(to[0], to[1])?;
        self.end_path(matrix, false)
    }

    pub fn corners(&mut self, text: &[u8]) -> Result<(), Error> {
        let mut index = 0;
        let mut x = None;
        while index < text.len() {
            let number = number(next_path_item(text, &mut index)) as f32;
            let Some(first) = x.take() else {
                x = Some(number);
                continue;
            };
            if self.first().is_none() {
                self.move_to(first, number)?;
            } else {
                self.line_to(first, number)?;
            }
        }
        Ok(())
    }
}
