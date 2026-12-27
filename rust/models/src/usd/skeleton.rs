use super::stage::Stage;
use super::symbols::Sym;
use super::value::{NumberView, Value};
use crate::Error;
use crate::limits::Limits;
use crate::math::{self, IDENTITY, Mat4};
use crate::names;
use crate::payload::{Clip, Joint, Track};
use std::collections::{HashMap, HashSet};

const MAX_DEPTH: usize = super::layer::MAX_DEPTH;

pub struct Skeleton {
    pub joint_paths: Vec<Sym>,
    pub joints: Vec<Joint>,
    indices: HashMap<Sym, usize>,
}

struct Channel<'a> {
    times: Vec<f64>,
    values: Vec<NumberView<'a>>,
    width: usize,
}

impl Channel<'_> {
    fn element(&self, index: usize, joint: usize) -> Option<Vec<f32>> {
        let start = joint * self.width;
        let row = &self.values[index];
        if start + self.width > row.len() {
            return None;
        }
        Some((start..start + self.width).map(|at| row.get_f32(at)).collect())
    }

    fn sample(&self, time: f64, joint: usize) -> Option<Vec<f32>> {
        if self.values.is_empty() {
            return None;
        }
        let mut high = self.values.len() - 1;
        let mut low = 0;
        while low < high {
            let middle = (low + high) / 2;
            if self.times[middle] < time {
                low = middle + 1;
            } else {
                high = middle;
            }
        }
        let next = self.element(low, joint)?;
        if low == 0 || self.times[low] <= time {
            return Some(next);
        }
        let Some(previous) = self.element(low - 1, joint) else { return Some(next) };
        let span = self.times[low] - self.times[low - 1];
        let amount = if span > 0.0 { ((time - self.times[low - 1]) / span) as f32 } else { 0.0 };
        if self.width != 4 {
            return Some(previous.iter().zip(&next).map(|(from, to)| from + (to - from) * amount).collect());
        }
        let from = [previous[1], previous[2], previous[3], previous[0]];
        let mut to = [next[1], next[2], next[3], next[0]];
        if from[0] * to[0] + from[1] * to[1] + from[2] * to[2] + from[3] * to[3] < 0.0 {
            to = [-to[0], -to[1], -to[2], -to[3]];
        }
        let result = math::slerp(from, to, amount);
        Some(vec![result[3], result[0], result[1], result[2]])
    }
}

fn usable(matrix: &Mat4) -> bool {
    math::determinant4(matrix).abs() > 1e-6
}

pub fn read(stage: &Stage, node: u32, world: &Mat4, limits: &Limits) -> Result<Option<Skeleton>, Error> {
    let known = &stage.symbols.known;
    let paths = stage.value(node, known.joints).map(Value::names).unwrap_or_default();
    if paths.is_empty() {
        return Ok(None);
    }
    if paths.len() > limits.max_joints {
        return Err(Error::TooComplex);
    }
    let mut indices: HashMap<Sym, usize> = HashMap::new();
    for (index, path) in paths.iter().enumerate() {
        indices.entry(*path).or_insert(index);
    }
    let matrices = |name: Sym| -> Vec<Mat4> {
        let Some(values) = stage.value(node, name).and_then(Value::number_values) else { return Vec::new() };
        if values.len() != paths.len() * 16 {
            return Vec::new();
        }
        (0..paths.len())
            .map(|index| {
                let mut matrix = [0.0; 16];
                for (slot, entry) in matrix.iter_mut().enumerate() {
                    *entry = values.get_f32(index * 16 + slot);
                }
                matrix
            })
            .collect()
    };
    let bind = matrices(known.bind_transforms);
    let rest = matrices(known.rest_transforms);
    let mut joints = Vec::with_capacity(paths.len());
    for (index, path) in paths.iter().enumerate() {
        let text = stage.text(*path);
        let mut parent: i32 = -1;
        let mut prefix = text;
        let mut steps = 0;
        while let Some(slash) = prefix.rfind('/') {
            if steps >= MAX_DEPTH {
                break;
            }
            prefix = &prefix[..slash];
            steps += 1;
            if let Some(found) = stage.symbols.find(prefix).and_then(|symbol| indices.get(&symbol)) {
                parent = *found as i32;
                break;
            }
        }
        let own = if bind.is_empty() { IDENTITY } else { math::mul_mat4(world, &bind[index]) };
        let local = if !rest.is_empty() {
            if parent < 0 { math::mul_mat4(world, &rest[index]) } else { rest[index] }
        } else if parent >= 0 && !bind.is_empty() {
            let above = math::mul_mat4(world, &bind[parent as usize]);
            math::mul_mat4(&if usable(&above) { math::inverse4(&above) } else { IDENTITY }, &own)
        } else {
            own
        };
        let (translation, rotation, scale) = math::decompose(&local);
        joints.push(Joint {
            name: names::sanitize(text, &format!("joint_{index}"), limits.max_name_bytes),
            parent,
            translation,
            rotation,
            scale,
            inverse_bind: if usable(&own) { math::inverse4(&own) } else { IDENTITY },
        });
    }
    Ok(Some(Skeleton { joint_paths: paths.to_vec(), joints, indices }))
}

impl Skeleton {
    pub fn joint(&self, path: Sym) -> Option<usize> {
        self.indices.get(&path).copied()
    }

    pub fn clip(
        &self,
        stage: &Stage,
        node: u32,
        world: &Mat4,
        limits: &Limits,
        keyframes: &mut usize,
        used: &mut HashSet<String>,
    ) -> Result<Option<Clip>, Error> {
        let known = &stage.symbols.known;
        let paths = stage.value(node, known.joints).map(Value::names).unwrap_or_default();
        if paths.is_empty() || paths.len() > limits.max_joints {
            return Ok(None);
        }
        let channel = |name: Sym, width: usize| -> Result<Channel<'_>, Error> {
            let mut channel = Channel { times: Vec::new(), values: Vec::new(), width };
            let Some(attribute) = stage.attribute(node, name) else { return Ok(channel) };
            if attribute.samples.len() > limits.max_keyframes_per_track {
                return Err(Error::TooComplex);
            }
            for sample in attribute.samples {
                if let Some(values) = sample.1.number_values()
                    && values.len() == paths.len() * width
                {
                    channel.times.push(sample.0);
                    channel.values.push(values);
                }
            }
            if channel.values.is_empty()
                && let Some(values) = attribute.value.and_then(|value| value.number_values())
                && values.len() == paths.len() * width
            {
                channel.times = vec![0.0];
                channel.values = vec![values];
            }
            Ok(channel)
        };
        let translations = channel(known.translations, 3)?;
        let rotations = channel(known.rotations, 4)?;
        let scales = channel(known.scales, 3)?;
        let channels = [&translations, &rotations, &scales];
        let animated = channels.iter().any(|channel| channel.times.len() > 1);
        let mut times: Vec<f64> = channels
            .iter()
            .filter(|channel| !animated || channel.times.len() > 1)
            .flat_map(|channel| channel.times.iter().copied())
            .collect();
        times.sort_by(|left, right| left.partial_cmp(right).unwrap_or(std::cmp::Ordering::Equal));
        times.dedup();
        let (Some(&first), Some(&last)) = (times.first(), times.last()) else { return Ok(None) };
        if times.len() > limits.max_keyframes_per_track {
            return Err(Error::TooComplex);
        }
        let metadata = |key: Sym| stage.metadata(key).and_then(|value| value.double());
        let mut rate =
            metadata(known.time_codes_per_second).or_else(|| metadata(known.frames_per_second)).unwrap_or(24.0);
        if !(rate > 0.0 && rate.is_finite()) {
            rate = 24.0;
        }
        let duration = swift_min(limits.max_animation_duration, ((last - first) / rate) as f32);
        let shifted: Vec<f32> =
            times.iter().map(|&time| swift_min(duration, swift_max(0.0, ((time - first) / rate) as f32))).collect();
        let mut seen: HashSet<usize> = HashSet::new();
        let mut tracks: Vec<Track> = Vec::new();
        for (local, path) in paths.iter().enumerate() {
            let Some(index) = self.joint(*path) else { continue };
            if !seen.insert(index) {
                continue;
            }
            *keyframes += times.len();
            if *keyframes > limits.max_total_keyframes {
                return Err(Error::TooComplex);
            }
            let joint = &self.joints[index];
            let root = if joint.parent < 0 { *world } else { IDENTITY };
            let moved = math::decompose(&root);
            let mut track = Track {
                joint: index as u32,
                times: shifted.clone(),
                translations: Vec::new(),
                rotations: Vec::new(),
                scales: Vec::new(),
            };
            for &time in &times {
                if !translations.values.is_empty() {
                    let value = translations.sample(time, local).unwrap_or_else(|| vec![0.0; 3]);
                    let point = math::mul_vec4(&root, [value[0], value[1], value[2], 1.0]);
                    let xyz = [point[0], point[1], point[2]];
                    track.translations.extend(if math::is_finite(xyz) { xyz } else { joint.translation });
                }
                if !rotations.values.is_empty() {
                    let mut value = joint.rotation;
                    if let Some(sample) = rotations.sample(time, local) {
                        value = math::real_first_quaternion(sample[0], sample[1], sample[2], sample[3]);
                        if joint.parent < 0 {
                            value = math::quaternion(math::quaternion_multiply(moved.1, value));
                        }
                    }
                    track.rotations.extend(value);
                }
                if !scales.values.is_empty() {
                    let value = scales.sample(time, local).unwrap_or_else(|| vec![1.0; 3]);
                    let factor = if joint.parent < 0 { moved.2 } else { [1.0; 3] };
                    let safe = [value[0] * factor[0], value[1] * factor[1], value[2] * factor[2]];
                    track.scales.extend(if math::is_finite(safe) { safe } else { joint.scale });
                }
            }
            tracks.push(track);
        }
        if tracks.is_empty() {
            return Ok(None);
        }
        tracks.sort_by_key(|track| track.joint);
        let name = names::unique(stage.text(stage.nodes[node as usize].name), used, limits.max_name_bytes)?;
        Ok(Some(Clip { name, duration, tracks }))
    }
}

fn swift_min(left: f32, right: f32) -> f32 {
    if right < left { right } else { left }
}

fn swift_max(left: f32, right: f32) -> f32 {
    if right >= left { right } else { left }
}
