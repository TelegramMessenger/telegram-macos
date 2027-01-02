use super::budget::Budget;
use super::film::{Film, PixelBox, level, tone};
use super::noise::Noise;
use super::pixels::Color;
use super::tint::Tint;
use super::words::Blend;
use path_raster::Point;

pub(super) const GRAPHIC: usize = 0;
pub(super) const ALPHA: usize = 1;
pub(super) const FIRST_STEP: usize = 2;

#[derive(Clone, Copy)]
pub(super) enum Joint {
    Over,
    In,
    Out,
    Atop,
    Xor,
    Lighter,
}

impl Joint {
    pub fn of(word: &[u8]) -> Self {
        match word {
            b"in" => Self::In,
            b"out" => Self::Out,
            b"atop" => Self::Atop,
            b"xor" => Self::Xor,
            b"lighter" => Self::Lighter,
            _ => Self::Over,
        }
    }
}

pub(super) enum Transfer {
    Identity,
    Table(Vec<f64>, bool),
    Linear(f64, f64),
    Gamma(f64, f64, f64),
}

impl Transfer {
    fn table(&self) -> [f32; 256] {
        std::array::from_fn(|index| {
            let input = index as f64 / 255.0;
            let value = match self {
                Self::Table(values, false) if !values.is_empty() => {
                    let last = values.len() - 1;
                    let place = input * last as f64;
                    let index = (place as usize).min(last);
                    let next = (index + 1).min(last);
                    values[index] + (values[next] - values[index]) * (place - index as f64)
                }
                Self::Table(values, true) if !values.is_empty() => {
                    values[((input * values.len() as f64) as usize).min(values.len() - 1)]
                }
                Self::Linear(slope, intercept) => slope * input + intercept,
                Self::Gamma(amplitude, exponent, offset) => amplitude * input.powf(*exponent) + offset,
                _ => input,
            };
            if value.is_finite() { value.clamp(0.0, 1.0) as f32 } else { 0.0 }
        })
    }
}

pub(super) enum Operation {
    Merge,
    Tile(PixelBox),
    Move(Point),
    Flood(Tint),
    Tint(Tint),
    Blur { size: f64, axis: usize },
    Spread { size: Point, wider: bool },
    Join(Joint),
    Sum(Color),
    Blend(Blend),
    Colors([Color; 5]),
    Levels(Box<[Transfer; 4]>),
    Noise(Noise),
}

pub(super) struct Effect {
    pub operation: Operation,
    pub sources: Vec<usize>,
    pub area: PixelBox,
    pub linear: bool,
}

impl Effect {
    pub fn reach(&self) -> Option<Point> {
        match self.operation {
            Operation::Tile(_) => None,
            Operation::Move(offset) => Some(offset.map(|side| side.abs() + 1.0)),
            Operation::Spread { size, .. } => Some(size.map(|side| side + 1.0)),
            Operation::Blur { size, axis } => {
                let mut reach = [0.0; 2];
                reach[axis] = size * 3.0 + 2.0;
                Some(reach)
            }
            _ => Some([0.0; 2]),
        }
    }

    pub fn fills(&self) -> bool {
        match &self.operation {
            Operation::Tile(_) | Operation::Flood(_) | Operation::Levels(_) | Operation::Noise(_) => true,
            Operation::Sum(parts) => parts[3] > 0.0,
            Operation::Colors(parts) => parts[4][3] > 0.0,
            _ => false,
        }
    }

    pub fn develop(steps: &[Self], first: Film, budget: &mut Budget) -> Option<Film> {
        let mut last_use = vec![0; steps.len() + FIRST_STEP];
        for (index, step) in steps.iter().enumerate() {
            for &source in &step.sources {
                last_use[source] = index;
            }
        }
        let alpha = if steps.iter().any(|step| step.sources.contains(&ALPHA)) {
            Some(first.mapped(first.area, first.linear, budget, 2, |light| [0.0, 0.0, 0.0, light[3]])?)
        } else {
            None
        };
        let mut films = vec![Some(first), alpha];
        for (index, step) in steps.iter().enumerate() {
            if !budget.allows(16 + step.sources.len() * 16) {
                return None;
            }
            let mut inputs = Vec::with_capacity(step.sources.len());
            for &source in &step.sources {
                let film = films[source].as_ref()?.converted(step.linear, budget)?;
                films[source] = Some(film.clone());
                inputs.push(film);
            }
            for &source in &step.sources {
                if last_use[source] == index {
                    films[source] = None;
                }
            }
            films.push(Some(step.draw(&inputs, budget)?));
        }
        let last = if steps.is_empty() { GRAPHIC } else { films.len() - 1 };
        films.get(last)?.as_ref()?.converted(false, budget)
    }

    fn draw(&self, inputs: &[Film], budget: &mut Budget) -> Option<Film> {
        let area = self.area;
        match &self.operation {
            Operation::Merge => {
                let (first, others) =
                    inputs.split_first().map_or((None, &[][..]), |(first, others)| (Some(first), others));
                let mut below = if let Some(first) = first {
                    first.mapped(area, first.linear, budget, 2, |color| color)?
                } else {
                    Film::new(PixelBox::EMPTY, self.linear, budget, 2, |_| {})?
                };
                for film in others {
                    let area = below.area.union(film.area.clamped(area));
                    below = film.joined(&below, area, budget, over)?;
                }
                Some(below)
            }
            Operation::Tile(tile) => inputs[0].tiled(*tile, area, budget),
            Operation::Move(offset) => inputs[0].moved(*offset, area, budget),
            Operation::Blur { size, axis } => inputs[0].blurred(*size, area.axis(*axis), budget),
            Operation::Spread { size, wider } => inputs[0].spread(*size, *wider, area, budget),
            Operation::Tint(tint) => {
                let color = self.light(*tint);
                inputs[0].mapped(area, self.linear, budget, 2, |light| color.map(|value| value * light[3]))
            }
            Operation::Flood(tint) => {
                let area = if tint[3] > 0.0 { area } else { PixelBox::EMPTY };
                let pixel = level(self.light(*tint));
                Film::new(area, self.linear, budget, 1, |pixels| pixels.fill(pixel))
            }
            Operation::Join(joint) => self.join(inputs, *joint, budget),
            Operation::Sum(k) => {
                let [first, second, ..] = inputs else { return None };
                let area = if k[3] > 0.0 { area } else { first.area.union(second.area).clamped(area) };
                first.joined(second, area, budget, |a, b| {
                    [0, 1, 2, 3].map(|i| {
                        let part = a[i] * b[i] * k[0] + a[i] * k[1];
                        part + b[i] * k[2] + k[3]
                    })
                })
            }
            Operation::Blend(blend) => {
                let [first, second, ..] = inputs else { return None };
                first.joined(second, first.area.union(second.area).clamped(area), budget, |top, back| {
                    if *blend == Blend::Normal || top[3] <= 0.0 || back[3] <= 0.0 {
                        return over(top, back);
                    }
                    let mut both =
                        blend.mode().mix(back.map(|value| value / back[3]), top.map(|value| value / top[3]), true);
                    both[3] = 1.0;
                    [0, 1, 2, 3]
                        .map(|i| top[i] * (1.0 - back[3]) + back[i] * (1.0 - top[3]) + both[i] * (top[3] * back[3]))
                })
            }
            Operation::Colors(parts) => inputs[0].changed(area, self.fills(), budget, |light| {
                let color = straight(light);
                let result = [0, 1, 2, 3].map(|i| {
                    let first = parts[0][i] * color[0] + parts[1][i] * color[1];
                    let second = parts[2][i] * color[2] + parts[3][i] * light[3];
                    first + second + parts[4][i]
                });
                solid(result)
            }),
            Operation::Levels(transfer) => {
                if !budget.allows(256) {
                    return None;
                }
                let mut tables = [[0.0; 256]; 4];
                for (table, channel) in tables.iter_mut().zip(transfer.iter()) {
                    *table = channel.table();
                }
                inputs[0].changed(area, tables[3][0] > 0.0, budget, |light| {
                    let mut color = straight(light);
                    color[3] = light[3];
                    let indices = color.map(|value| (value * 255.0 + 0.5) as u8);
                    solid([0, 1, 2, 3].map(|i| tables[i][indices[i] as usize]))
                })
            }
            Operation::Noise(noise) => {
                if !budget.allows(256) {
                    return None;
                }
                let grid = noise.grid();
                Film::new(area, self.linear, budget, noise.cost(), |pixels| {
                    for (row, y) in pixels.chunks_exact_mut(area.size()[0].max(1)).zip(area.axis(1)) {
                        let down: Vec<_> = noise.places(1, y).collect();
                        for (pixel, x) in row.iter_mut().zip(area.axis(0)) {
                            *pixel = level(noise.color(&grid, x, &down));
                        }
                    }
                })
            }
        }
    }

    fn light(&self, tint: Tint) -> Color {
        let [b, g, r, alpha] = tint;
        let color = [b, g, r, 1.0];
        let color = if self.linear { tone(true, color) } else { color };
        color.map(|value| value * alpha)
    }

    fn join(&self, inputs: &[Film], joint: Joint, budget: &mut Budget) -> Option<Film> {
        let [first, second, ..] = inputs else { return None };
        let bounds = match joint {
            Joint::In => first.area.clamped(second.area),
            Joint::Out => first.area,
            Joint::Atop => second.area,
            _ => first.area.union(second.area),
        };
        first.joined(second, bounds.clamped(self.area), budget, |a, b| {
            [0, 1, 2, 3].map(|i| match joint {
                Joint::Over => a[i] + b[i] * (1.0 - a[3]),
                Joint::In => a[i] * b[3],
                Joint::Out => a[i] * (1.0 - b[3]),
                Joint::Atop => a[i] * b[3] + b[i] * (1.0 - a[3]),
                Joint::Xor => a[i] * (1.0 - b[3]) + b[i] * (1.0 - a[3]),
                Joint::Lighter => a[i] + b[i],
            })
        })
    }
}

fn over(top: Color, back: Color) -> Color {
    [0, 1, 2, 3].map(|i| top[i] + back[i] * (1.0 - top[3]))
}

fn straight(light: Color) -> Color {
    if light[3] > 0.0 { light.map(|value| value / light[3]) } else { [0.0; 4] }
}

fn solid(color: Color) -> Color {
    let color = color.map(|value| if value > 1.0 { 1.0 } else { value });
    [color[0] * color[3], color[1] * color[3], color[2] * color[3], color[3]]
}
