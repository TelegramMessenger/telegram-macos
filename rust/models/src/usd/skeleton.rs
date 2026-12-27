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

struct Channel<'a, const WIDTH: usize> {
    times: Vec<f64>,
    values: Vec<NumberView<'a>>,
}

struct Moment {
    row: usize,
    amount: Option<f32>,
}

impl<const WIDTH: usize> Channel<'_, WIDTH> {
    fn moments(&self, times: &[f64]) -> Vec<Moment> {
        if self.values.is_empty() {
            return Vec::new();
        }
        let moment = |&time: &f64| {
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
            if low == 0 || self.times[low] <= time {
                return Moment { row: low, amount: None };
            }
            let span = self.times[low] - self.times[low - 1];
            let amount = if span > 0.0 { ((time - self.times[low - 1]) / span) as f32 } else { 0.0 };
            Moment { row: low, amount: Some(amount) }
        };
        times.iter().map(moment).collect()
    }

    fn sample(
        &self,
        moment: &Moment,
        joint: usize,
        mix: impl Fn([f32; WIDTH], [f32; WIDTH], f32) -> [f32; WIDTH],
    ) -> [f32; WIDTH] {
        let next = self.values[moment.row].part(joint * WIDTH);
        match moment.amount {
            Some(amount) => mix(self.values[moment.row - 1].part(joint * WIDTH), next, amount),
            None => next,
        }
    }
}

fn mixed(from: [f32; 3], to: [f32; 3], amount: f32) -> [f32; 3] {
    std::array::from_fn(|axis| from[axis] + (to[axis] - from[axis]) * amount)
}

fn turned(previous: [f32; 4], next: [f32; 4], amount: f32) -> [f32; 4] {
    let from = [previous[1], previous[2], previous[3], previous[0]];
    let mut to = [next[1], next[2], next[3], next[0]];
    if from[0] * to[0] + from[1] * to[1] + from[2] * to[2] + from[3] * to[3] < 0.0 {
        to = to.map(|part| -part);
    }
    let [x, y, z, w] = math::slerp(from, to, amount);
    [w, x, y, z]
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
        let translations = channel::<3>(stage, node, known.translations, paths.len(), limits)?;
        let rotations = channel::<4>(stage, node, known.rotations, paths.len(), limits)?;
        let scales = channel::<3>(stage, node, known.scales, paths.len(), limits)?;
        let channels = [&translations.times, &rotations.times, &scales.times];
        let animated = channels.iter().any(|times| times.len() > 1);
        let mut times: Vec<f64> = channels
            .iter()
            .filter(|times| !animated || times.len() > 1)
            .flat_map(|times| times.iter().copied())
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
        let moved_at = translations.moments(&times);
        let turned_at = rotations.moments(&times);
        let scaled_at = scales.moments(&times);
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
                translations: Vec::with_capacity(moved_at.len() * 3),
                rotations: Vec::with_capacity(turned_at.len() * 4),
                scales: Vec::with_capacity(scaled_at.len() * 3),
            };
            for moment in &moved_at {
                let [x, y, z] = translations.sample(moment, local, mixed);
                let point = math::mul_vec4(&root, [x, y, z, 1.0]);
                let xyz = [point[0], point[1], point[2]];
                track.translations.extend(if math::is_finite(xyz) { xyz } else { joint.translation });
            }
            for moment in &turned_at {
                let [w, x, y, z] = rotations.sample(moment, local, turned);
                let mut value = math::real_first_quaternion(w, x, y, z);
                if joint.parent < 0 {
                    value = math::quaternion(math::quaternion_multiply(moved.1, value));
                }
                track.rotations.extend(value);
            }
            let factor = if joint.parent < 0 { moved.2 } else { [1.0; 3] };
            for moment in &scaled_at {
                let value = scales.sample(moment, local, mixed);
                let safe = [value[0] * factor[0], value[1] * factor[1], value[2] * factor[2]];
                track.scales.extend(if math::is_finite(safe) { safe } else { joint.scale });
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

fn channel<'a, const WIDTH: usize>(
    stage: &'a Stage,
    node: u32,
    name: Sym,
    joints: usize,
    limits: &Limits,
) -> Result<Channel<'a, WIDTH>, Error> {
    let mut channel = Channel { times: Vec::new(), values: Vec::new() };
    let Some(attribute) = stage.attribute(node, name) else { return Ok(channel) };
    if attribute.samples.len() > limits.max_keyframes_per_track {
        return Err(Error::TooComplex);
    }
    for sample in attribute.samples {
        if let Some(values) = sample.1.number_values()
            && values.len() == joints * WIDTH
        {
            channel.times.push(sample.0);
            channel.values.push(values);
        }
    }
    if channel.values.is_empty()
        && let Some(values) = attribute.value.and_then(|value| value.number_values())
        && values.len() == joints * WIDTH
    {
        channel.times = vec![0.0];
        channel.values = vec![values];
    }
    Ok(channel)
}

fn swift_min(left: f32, right: f32) -> f32 {
    if right < left { right } else { left }
}

fn swift_max(left: f32, right: f32) -> f32 {
    if right >= left { right } else { left }
}
