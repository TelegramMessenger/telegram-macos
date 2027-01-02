mod calculator;
mod plan;
#[cfg(test)]
mod tests;

use crate::{
    Bytes, File, Object,
    budget::{Budget, Hold, whole},
};
use calculator::Program;
use plan::Plan;
pub(crate) use plan::{LANES, Lanes};

pub(crate) const OUTPUTS: usize = 32;
const MOST_NODES: usize = 1 << 13;
const MOST_AXES: usize = 6;

pub struct Function<'a> {
    kind: Kind<'a>,
    domain: Box<[f64]>,
    range: Box<[f64]>,
    outputs: usize,
    _hold: Hold,
}

enum Kind<'a> {
    Samples(Samples<'a>),
    Power { first: Box<[f64]>, last: Box<[f64]>, exponent: f64 },
    Parts { parts: Vec<Function<'a>>, bounds: Vec<f64>, encode: Box<[f64]> },
    Program(Program),
    List(Vec<Function<'a>>),
    Identity,
}

pub(crate) struct Row {
    plan: Plan,
    values: Vec<Lanes>,
    steps: [u32; LANES],
}

struct Samples<'a> {
    bytes: Bytes<'a>,
    bits: usize,
    sizes: Vec<usize>,
    encode: Box<[f64]>,
    decode: Box<[f64]>,
}

pub(crate) fn truncated(value: f32) -> u8 {
    const WHOLE: f32 = 8_388_608.;
    let value = if value > 0. { value } else { 0. };
    let value = if value < 255. { value } else { 255. };
    let nearest = value + WHOLE;
    (nearest.to_bits() - u32::from(nearest - WHOLE > value)) as u8
}

pub(crate) fn bounded(value: f64, low: f64, high: f64) -> f64 {
    let upper = if value < high { value } else { high };
    if low <= upper { upper } else { low }
}

fn interpolate(value: f64, low: f64, high: f64, endpoints: &[f64]) -> f64 {
    let share = if high > low { (value - low) / (high - low) } else { 0.0 };
    endpoints[0] + share * (endpoints[1] - endpoints[0])
}

pub fn bits(bytes: &[u8], start: usize, count: usize) -> u32 {
    if count == 0 || count > 32 {
        return 0;
    }
    let Some(tail) = bytes.get(start / 8..) else { return 0 };
    let word = if let Some(block) = tail.first_chunk::<8>() {
        u64::from_be_bytes(*block)
    } else {
        let mut block = [0; 8];
        block[..tail.len()].copy_from_slice(tail);
        u64::from_be_bytes(block)
    };
    ((word << (start % 8)) >> (64 - count)) as u32
}

impl<'a> Function<'a> {
    pub fn outputs(&self) -> usize {
        self.outputs
    }

    pub fn read(object: Option<&Object<'a>>, file: &mut File<'a>) -> Option<Self> {
        let mut nodes = MOST_NODES;
        Self::parse(object, file, 0, &mut nodes)
    }

    fn parse(object: Option<&Object<'a>>, file: &mut File<'a>, depth: usize, nodes: &mut usize) -> Option<Self> {
        *nodes = nodes.saturating_sub(1);
        if depth >= 8 || *nodes == 0 || !file.budget.spend(256) {
            return None;
        }
        let mut domain = Vec::new();
        let mut range = Vec::new();
        let (kind, outputs, memory) = if let Some(list) = file.array(object) {
            let functions: Vec<_> =
                list.iter().take(OUTPUTS).filter_map(|item| Self::parse(Some(item), file, depth + 1, nodes)).collect();
            if functions.len() != list.len() || functions.is_empty() {
                return None;
            }
            (Kind::List(functions), list.len(), 0)
        } else if file.name(object).as_deref() == Some(b"Identity") {
            (Kind::Identity, 1, 0)
        } else {
            let values = file.dictionary(object)?;
            domain = file.numbers(values.get("Domain"))?;
            if domain.len() < 2 {
                return None;
            }
            range = file.numbers(values.get("Range")).unwrap_or_default();
            let outputs = range.len() / 2;
            if outputs > OUTPUTS {
                return None;
            }
            match file.integer(values.get("FunctionType"))? {
                0 => {
                    let stream = file.stream(object)?;
                    let bytes = file.data(&stream)?;
                    let bits = file.integer(values.get("BitsPerSample"))? as usize;
                    if !matches!(bits, 1 | 2 | 4 | 8 | 12 | 16 | 24 | 32) {
                        return None;
                    }
                    let sizes: Vec<_> = file
                        .numbers(values.get("Size"))?
                        .iter()
                        .filter_map(|&x| whole(x, 1, 65536).map(|n| n as usize))
                        .collect();
                    if sizes.len() != domain.len() / 2 || sizes.len() > MOST_AXES || outputs == 0 {
                        return None;
                    }
                    let memory = bytes.len();
                    let available = memory.checked_mul(8)?;
                    sizes
                        .iter()
                        .try_fold(outputs * bits, |n, &size| n.checked_mul(size).filter(|&v| v <= available))?;
                    let mut encode = file
                        .numbers(values.get("Encode"))
                        .filter(|v| v.len() >= sizes.len() * 2)
                        .unwrap_or_else(|| sizes.iter().flat_map(|&size| [0.0, (size - 1) as f64]).collect());
                    let mut decode = file
                        .numbers(values.get("Decode"))
                        .filter(|v| v.len() >= range.len())
                        .unwrap_or_else(|| range.clone());
                    encode.truncate(sizes.len() * 2);
                    decode.truncate(range.len());
                    let samples = Samples {
                        bytes,
                        bits,
                        sizes,
                        encode: encode.into_boxed_slice(),
                        decode: decode.into_boxed_slice(),
                    };
                    (Kind::Samples(samples), outputs, memory)
                }
                2 => {
                    let mut first = file.numbers(values.get("C0")).unwrap_or_else(|| vec![0.0]);
                    let mut last = file.numbers(values.get("C1")).unwrap_or_else(|| vec![1.0]);
                    let count = first.len().min(last.len());
                    if !(1..=OUTPUTS).contains(&count) {
                        return None;
                    }
                    let exponent = file.number(values.get("N")).unwrap_or(1.0);
                    first.truncate(count);
                    last.truncate(count);
                    let first = first.into_boxed_slice();
                    let last = last.into_boxed_slice();
                    (Kind::Power { first, last, exponent }, count, 0)
                }
                3 => {
                    let parts: Vec<_> = file
                        .array(values.get("Functions"))?
                        .iter()
                        .take(4096)
                        .filter_map(|item| Self::parse(Some(item), file, depth + 1, nodes))
                        .collect();
                    let count = parts.first()?.outputs;
                    let bounds = file.numbers(values.get("Bounds"))?;
                    let mut encode = file.numbers(values.get("Encode"))?;
                    if bounds.len() != parts.len() - 1 || encode.len() < parts.len() * 2 {
                        return None;
                    }
                    encode.truncate(parts.len() * 2);
                    let memory = parts.len() * 32;
                    (Kind::Parts { parts, bounds, encode: encode.into_boxed_slice() }, count, memory)
                }
                4 => {
                    let stream = file.stream(object)?;
                    let bytes = file.data(&stream)?;
                    if outputs == 0 {
                        return None;
                    }
                    let (program, count) = Program::read(&bytes)?;
                    *nodes = nodes.saturating_sub(count / 64);
                    (Kind::Program(program), outputs, count * 24)
                }
                _ => return None,
            }
        };
        domain.truncate(64);
        Some(Self {
            kind,
            domain: domain.into_boxed_slice(),
            range: range.into_boxed_slice(),
            outputs,
            _hold: file.budget.hold(memory + 512)?,
        })
    }

    pub fn evaluate<'b>(&self, input: &'b [f64], output: &'b mut [f64; OUTPUTS], budget: &mut Budget<'_>) -> &'b [f64] {
        let mut count = self.outputs;
        if !budget.spend(16 + self.outputs * 8) {
            output[..count].fill(0.0);
            return &output[..count];
        }
        match &self.kind {
            Kind::Identity => return input,
            Kind::List(list) => {
                let mut temp = [0.0; OUTPUTS];
                for (value, function) in output.iter_mut().zip(list) {
                    *value = function.evaluate(input, &mut temp, budget).first().copied().unwrap_or(0.0);
                }
                return &output[..count];
            }
            Kind::Power { first, last, exponent } => {
                let x = self.first(input);
                let power = if *exponent == 1.0 { x } else { x.powf(*exponent) };
                for ((value, &start), &end) in output.iter_mut().zip(first).zip(last) {
                    *value = start + power * (end - start);
                }
            }
            Kind::Parts { parts, bounds, encode } => {
                budget.spend(bounds.len());
                let x = self.first(input);
                let index = bounds.iter().position(|&bound| x < bound).unwrap_or(bounds.len());
                let low = if index == 0 { self.domain[0] } else { bounds[index - 1] };
                let high = bounds.get(index).copied().unwrap_or(self.domain[1]);
                let mapped = [interpolate(x, low, high, &encode[2 * index..])];
                let mut temp = [0.0; OUTPUTS];
                let values = parts[index].evaluate(&mapped, &mut temp, budget);
                count = values.len();
                output[..count].copy_from_slice(values);
            }
            Kind::Samples(samples) => {
                budget.charge((self.outputs + samples.sizes.len()) * 16, 1 << samples.sizes.len());
                let evaluate = if samples.sizes.len() <= 2 {
                    Samples::evaluate::<4>
                } else {
                    Samples::evaluate::<{ 1 << MOST_AXES }>
                };
                evaluate(samples, input, &self.domain, &mut output[..count]);
            }
            Kind::Program(program) => program.evaluate(input, &self.domain, &mut output[..count], budget),
        }
        self.finish(&mut output[..count])
    }

    fn finish<'b>(&self, result: &'b mut [f64]) -> &'b [f64] {
        for (value, pair) in result.iter_mut().zip(self.range.as_chunks::<2>().0) {
            *value = bounded(*value, pair[0], pair[1]);
        }
        for value in result.iter_mut() {
            if !value.is_finite() {
                *value = 0.0;
            }
        }
        result
    }

    pub(crate) fn row(&self, inputs: usize) -> Option<Row> {
        let Kind::Program(program) = &self.kind else { return None };
        Some(Row {
            plan: Plan::new(program, inputs, self.outputs)?,
            values: vec![[0.; LANES]; self.outputs],
            steps: [0; LANES],
        })
    }

    pub(crate) fn prepare(&self, row: &mut Row, inputs: &[Lanes]) {
        row.steps = row.plan.run(inputs, &self.domain, &mut row.values);
    }

    pub(crate) fn take<'b>(
        &self,
        row: &Row,
        lane: usize,
        output: &'b mut [f64; OUTPUTS],
        budget: &mut Budget<'_>,
    ) -> &'b [f64] {
        let output = &mut output[..self.outputs];
        if !budget.spend(16 + self.outputs * 8) {
            output.fill(0.0);
            return output;
        }
        for (value, lanes) in output.iter_mut().zip(&row.values) {
            *value = lanes[lane];
        }
        budget.charge(row.steps[lane] as usize, 32);
        self.finish(output)
    }

    fn first(&self, input: &[f64]) -> f64 {
        input.first().map_or(0.0, |&x| bounded(x, self.domain[0], self.domain[1]))
    }
}

impl Samples<'_> {
    fn evaluate<const N: usize>(&self, input: &[f64], domain: &[f64], result: &mut [f64]) {
        let mut corners = [(0, 1.0); N];
        let mut stride = result.len() * self.bits;
        let mut base = 0;
        for (i, &size) in self.sizes.iter().enumerate() {
            let low = domain[2 * i];
            let high = domain[2 * i + 1];
            let value = input.get(i).map_or(0.0, |&x| bounded(x, low, high));
            let place = interpolate(value, low, high, &self.encode[i * 2..]);
            let inside = if place.is_finite() { place.clamp(0.0, (size - 1) as f64) } else { 0.0 };
            let floor = (inside as usize).min(size.saturating_sub(2));
            let share = inside - floor as f64;
            base += floor * stride;
            let (lower, upper) = corners.split_at_mut(1 << i);
            for ((offset, weight), next) in lower.iter_mut().zip(upper) {
                *next = (*offset + if size > 1 { stride } else { 0 }, *weight * share);
                *weight *= 1.0 - share;
            }
            stride *= size;
        }
        result.fill(0.0);
        for &(place, weight) in &corners[..1 << self.sizes.len()] {
            if weight > 0.0 {
                let mut offset = base + place;
                if self.bits == 8 {
                    let bytes = self.bytes.get(offset / 8..).unwrap_or_default();
                    for (sum, &byte) in result.iter_mut().zip(bytes) {
                        *sum += weight * f64::from(byte);
                    }
                    continue;
                }
                for sum in result.iter_mut() {
                    *sum += weight * f64::from(bits(&self.bytes, offset, self.bits));
                    offset += self.bits;
                }
            }
        }
        let highest = ((1_u64 << self.bits) - 1) as f64;
        for (sum, pair) in result.iter_mut().zip(self.decode.as_chunks::<2>().0) {
            *sum = pair[0] + *sum / highest * (pair[1] - pair[0]);
        }
    }
}
