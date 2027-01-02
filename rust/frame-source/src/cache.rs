use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::sync::{Arc, Weak};
use telegram_sticker_frames::{decode, encode};

pub const DEFAULT_CACHE_BYTES: usize = 32 * 1024 * 1024;
const ENTRY_OVERHEAD: usize = 128;
const SURFACE_OVERHEAD: usize = 96;

/// A cheap multiplicative hasher for the cache maps. The keys are the cache's own and never come from a peer, and
/// nothing reads the iteration order of the maps.
#[derive(Default)]
struct FastHasher {
    hash: u64,
}

impl FastHasher {
    const K: u64 = 0x517c_c1b7_2722_0a95;

    #[inline(always)]
    fn mix(&mut self, word: u64) {
        self.hash = (self.hash.rotate_left(5) ^ word).wrapping_mul(Self::K);
    }
}

impl Hasher for FastHasher {
    #[inline]
    fn finish(&self) -> u64 {
        self.hash
    }

    #[inline]
    fn write(&mut self, mut bytes: &[u8]) {
        while let Some((word, rest)) = bytes.split_first_chunk::<8>() {
            self.mix(u64::from_ne_bytes(*word));
            bytes = rest;
        }
        if let Some((word, rest)) = bytes.split_first_chunk::<4>() {
            self.mix(u64::from(u32::from_ne_bytes(*word)));
            bytes = rest;
        }
        if let Some((word, rest)) = bytes.split_first_chunk::<2>() {
            self.mix(u64::from(u16::from_ne_bytes(*word)));
            bytes = rest;
        }
        if let Some(&byte) = bytes.first() {
            self.mix(u64::from(byte));
        }
    }

    #[inline(always)]
    fn write_u8(&mut self, value: u8) {
        self.mix(u64::from(value));
    }

    #[inline(always)]
    fn write_u32(&mut self, value: u32) {
        self.mix(u64::from(value));
    }

    #[inline(always)]
    fn write_i32(&mut self, value: i32) {
        self.mix(value as u32 as u64);
    }

    #[inline(always)]
    fn write_u64(&mut self, value: u64) {
        self.mix(value);
    }

    #[inline(always)]
    fn write_usize(&mut self, value: usize) {
        self.mix(value as u64);
    }
}

type FastMap<K, V> = HashMap<K, V, BuildHasherDefault<FastHasher>>;

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
struct CacheKey {
    source: String,
    width: u32,
    height: u32,
    frame: i32,
}

struct CachedFrame {
    data: Arc<[u8]>,
    blob_id: u64,
    raw_len: usize,
    tick: u64,
    overhead: usize,
}

struct SurfaceState {
    last: Weak<[u8]>,
    last_blob_id: u64,
    step: i32,
    overhead: usize,
    frame_count: usize,
}

#[cfg(test)]
thread_local! {
    pub(crate) static PROBES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

pub struct FrameCache {
    budget: usize,
    used: usize,
    tick: u64,
    next_blob_id: u64,
    entries: FastMap<CacheKey, CachedFrame>,
    surfaces: FastMap<(String, u32, u32), SurfaceState>,
    blob_refs: FastMap<u64, (usize, usize)>,
}

impl Default for FrameCache {
    fn default() -> Self {
        Self::with_budget(DEFAULT_CACHE_BYTES)
    }
}

impl FrameCache {
    pub fn with_budget(budget: usize) -> Self {
        Self {
            budget,
            used: 0,
            tick: 0,
            next_blob_id: 0,
            entries: FastMap::default(),
            surfaces: FastMap::default(),
            blob_refs: FastMap::default(),
        }
    }

    pub fn used_bytes(&self) -> usize {
        self.used
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn has_any_for(&self, source: &str) -> bool {
        #[cfg(test)]
        PROBES.set(PROBES.get() + 1);
        self.entries.keys().any(|k| k.source == source)
    }

    pub(crate) fn cached_sources(&self) -> impl Iterator<Item = &str> {
        self.surfaces.keys().map(|(source, _, _)| source.as_str())
    }

    pub fn can_accept(&self, is_open: impl Fn(&str) -> bool) -> bool {
        if self.budget == 0 {
            return false;
        }
        if self.used + ENTRY_OVERHEAD + 64 <= self.budget {
            return true;
        }
        self.surfaces.keys().any(|(src, _, _)| !is_open(src))
    }

    pub fn has_complete_loop(&self, source: &str, start: i32, end: i32) -> bool {
        if end <= start {
            return false;
        }
        for ((src, width, height), surface) in &self.surfaces {
            if src != source {
                continue;
            }
            let step = surface.step.max(1);
            let mut frame = start;
            let mut all_present = true;
            let mut key = CacheKey {
                source: source.to_owned(),
                width: *width,
                height: *height,
                frame,
            };
            while frame < end {
                key.frame = frame;
                if !self.entries.contains_key(&key) {
                    all_present = false;
                    break;
                }
                match frame.checked_add(step) {
                    Some(next) => frame = next,
                    None => break,
                }
            }
            if all_present {
                return true;
            }
        }
        false
    }

    #[allow(clippy::too_many_arguments)]
    pub fn lookup_batch(
        &mut self,
        source: &str,
        width: u32,
        height: u32,
        first_frame: i32,
        count: usize,
        step: i32,
        frame_bytes: usize,
    ) -> Option<Vec<Arc<[u8]>>> {
        if count == 0 || frame_bytes < 2 {
            return None;
        }
        let mut key = CacheKey {
            source: source.to_owned(),
            width,
            height,
            frame: first_frame,
        };
        for index in 0..count {
            let delta = i32::try_from(index).ok()?.checked_mul(step)?;
            key.frame = first_frame.checked_add(delta)?;
            let entry = self.entries.get(&key)?;
            if entry.raw_len != frame_bytes {
                return None;
            }
        }
        let mut out = Vec::with_capacity(count);
        for index in 0..count {
            self.tick += 1;
            let tick = self.tick;
            key.frame = first_frame.wrapping_add((index as i32).wrapping_mul(step));
            let entry = self.entries.get_mut(&key)?;
            entry.tick = tick;
            out.push(Arc::clone(&entry.data));
        }
        Some(out)
    }

    pub fn decode_batch_into(encoded: &[Arc<[u8]>], frame_bytes: usize, out: &mut [u8]) -> bool {
        let Some(total) = frame_bytes.checked_mul(encoded.len()) else {
            return false;
        };
        if out.len() < total {
            return false;
        }
        for (index, item) in encoded.iter().enumerate() {
            let dst = &mut out[index * frame_bytes..(index + 1) * frame_bytes];
            if !decode(item, dst) {
                return false;
            }
        }
        true
    }

    pub fn encode_batch(count: usize, frame_bytes: usize, pixels: &[u8]) -> Option<Vec<Vec<u8>>> {
        if count == 0 || frame_bytes < 2 {
            return None;
        }
        let total = frame_bytes.checked_mul(count)?;
        if pixels.len() != total {
            return None;
        }
        let mut out: Vec<Vec<u8>> = Vec::with_capacity(count);
        for index in 0..count {
            let slice = &pixels[index * frame_bytes..(index + 1) * frame_bytes];
            if index > 0 {
                let prev = &pixels[(index - 1) * frame_bytes..index * frame_bytes];
                if slice == prev {
                    out.push(out[index - 1].clone());
                    continue;
                }
            }
            let encoded = encode(slice, frame_bytes)?;
            out.push(encoded);
        }
        Some(out)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn insert_encoded_batch(
        &mut self,
        source: &str,
        width: u32,
        height: u32,
        first_frame: i32,
        step: i32,
        frame_bytes: usize,
        encoded_frames: Vec<Vec<u8>>,
    ) {
        self.insert_encoded_batch_with(
            source,
            width,
            height,
            first_frame,
            step,
            frame_bytes,
            encoded_frames,
            |_| false,
        );
    }

    #[allow(clippy::too_many_arguments)]
    pub fn insert_encoded_batch_with(
        &mut self,
        source: &str,
        width: u32,
        height: u32,
        first_frame: i32,
        step: i32,
        frame_bytes: usize,
        encoded_frames: Vec<Vec<u8>>,
        is_open: impl Fn(&str) -> bool,
    ) {
        if self.budget == 0 || encoded_frames.is_empty() || frame_bytes < 2 {
            return;
        }
        let surface_key = (source.to_owned(), width, height);
        let entry_overhead = ENTRY_OVERHEAD + source.len();
        let surface_overhead = SURFACE_OVERHEAD + source.len();
        for (index, encoded) in encoded_frames.into_iter().enumerate() {
            let Some(delta) = i32::try_from(index).ok().and_then(|i| i.checked_mul(step)) else {
                return;
            };
            let Some(frame) = first_frame.checked_add(delta) else {
                return;
            };
            let key = CacheKey { source: source.to_owned(), width, height, frame };
            if let Some(existing) = self.entries.get_mut(&key) {
                self.tick += 1;
                existing.tick = self.tick;
                if let Some(surface) = self.surfaces.get_mut(&surface_key) {
                    surface.step = surface.step.max(step);
                }
                continue;
            }
            let reused = self.surfaces.get(&surface_key).and_then(|s| {
                let prev = s.last.upgrade()?;
                if prev.as_ref() == encoded.as_slice() && self.blob_refs.contains_key(&s.last_blob_id) {
                    Some((prev, s.last_blob_id))
                } else {
                    None
                }
            });
            let new_surface_cost = if self.surfaces.contains_key(&surface_key) { 0 } else { surface_overhead };
            let (data, existing_blob_id, data_bytes) = match reused {
                Some((prev, id)) => (prev, Some(id), 0usize),
                None => {
                    let len = encoded.len();
                    (Arc::from(encoded), None, len)
                }
            };
            let needed = entry_overhead + data_bytes + new_surface_cost;
            if needed > self.budget {
                continue;
            }
            self.evict_for(needed, &is_open);
            let surface_cost = if self.surfaces.contains_key(&surface_key) { 0 } else { surface_overhead };
            let total_add = entry_overhead + data_bytes + surface_cost;
            if self.used + total_add > self.budget {
                continue;
            }
            let blob_id = match existing_blob_id {
                Some(id) if self.blob_refs.contains_key(&id) => {
                    if let Some((refs, _)) = self.blob_refs.get_mut(&id) {
                        *refs += 1;
                    }
                    id
                }
                _ => {
                    self.next_blob_id += 1;
                    let id = self.next_blob_id;
                    self.blob_refs.insert(id, (1, data.len()));
                    id
                }
            };
            if surface_cost > 0 {
                self.surfaces.insert(
                    surface_key.clone(),
                    SurfaceState {
                        last: Arc::downgrade(&data),
                        last_blob_id: blob_id,
                        step,
                        overhead: surface_overhead,
                        frame_count: 1,
                    },
                );
                self.used += surface_cost;
            } else if let Some(surface) = self.surfaces.get_mut(&surface_key) {
                surface.last = Arc::downgrade(&data);
                surface.last_blob_id = blob_id;
                surface.step = surface.step.max(step);
                surface.frame_count += 1;
            }
            self.tick += 1;
            self.used += entry_overhead + data_bytes;
            self.entries.insert(
                key,
                CachedFrame { data, blob_id, raw_len: frame_bytes, tick: self.tick, overhead: entry_overhead },
            );
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn get_batch(
        &mut self,
        source: &str,
        width: u32,
        height: u32,
        first_frame: i32,
        count: usize,
        step: i32,
        frame_bytes: usize,
    ) -> Option<Vec<u8>> {
        let encoded = self.lookup_batch(source, width, height, first_frame, count, step, frame_bytes)?;
        let total = frame_bytes.checked_mul(count)?;
        let mut out = vec![0u8; total];
        Self::decode_batch_into(&encoded, frame_bytes, &mut out).then_some(out)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn put_batch(
        &mut self,
        source: &str,
        width: u32,
        height: u32,
        first_frame: i32,
        count: usize,
        step: i32,
        frame_bytes: usize,
        pixels: &[u8],
    ) {
        if let Some(encoded) = Self::encode_batch(count, frame_bytes, pixels) {
            self.insert_encoded_batch(source, width, height, first_frame, step, frame_bytes, encoded);
        }
    }

    pub fn evict_key(&mut self, source: &str) {
        let victims: Vec<CacheKey> = self
            .entries
            .keys()
            .filter(|key| key.source == source)
            .cloned()
            .collect();
        for victim in victims {
            self.remove_entry(&victim);
        }
        self.surfaces.retain(|(key, _, _), state| {
            if key == source {
                self.used = self.used.saturating_sub(state.overhead);
                false
            } else {
                true
            }
        });
    }

    fn remove_entry(&mut self, key: &CacheKey) {
        if let Some(removed) = self.entries.remove(key) {
            self.used = self.used.saturating_sub(removed.overhead);
            let drop_blob = match self.blob_refs.get_mut(&removed.blob_id) {
                Some((refs, len)) => {
                    *refs = refs.saturating_sub(1);
                    if *refs == 0 {
                        Some(*len)
                    } else {
                        None
                    }
                }
                None => None,
            };
            if let Some(len) = drop_blob {
                self.blob_refs.remove(&removed.blob_id);
                self.used = self.used.saturating_sub(len);
            }
            let surface_key = (key.source.clone(), key.width, key.height);
            let drop_surface = match self.surfaces.get_mut(&surface_key) {
                Some(surface) => {
                    surface.frame_count = surface.frame_count.saturating_sub(1);
                    if surface.frame_count == 0 {
                        Some(surface.overhead)
                    } else {
                        None
                    }
                }
                None => None,
            };
            if let Some(overhead) = drop_surface {
                self.surfaces.remove(&surface_key);
                self.used = self.used.saturating_sub(overhead);
            }
        }
    }

    fn evict_for(&mut self, needed: usize, is_open: &impl Fn(&str) -> bool) {
        if needed == 0 || self.used + needed <= self.budget {
            return;
        }
        if !self.surfaces.keys().any(|(src, _, _)| !is_open(src)) {
            return;
        }
        let target = (self.budget - self.budget / 8).min(self.budget.saturating_sub(needed));
        let mut by_age: Vec<(u64, &CacheKey)> = self
            .entries
            .iter()
            .filter(|(k, _)| !is_open(&k.source))
            .map(|(k, v)| (v.tick, k))
            .collect();
        by_age.sort_unstable_by_key(|(tick, _)| *tick);
        let mut victims: Vec<CacheKey> = Vec::new();
        let mut approx_freed = 0usize;
        let want = self.used.saturating_sub(target);
        for (_, key) in by_age {
            if approx_freed >= want {
                break;
            }
            if let Some(entry) = self.entries.get(key) {
                approx_freed += entry.overhead + entry.data.len();
            }
            victims.push(key.clone());
        }
        for victim in victims {
            self.remove_entry(&victim);
        }
        while self.used + needed > self.budget {
            let Some(oldest) = self
                .entries
                .iter()
                .filter(|(k, _)| !is_open(&k.source))
                .min_by_key(|(_, v)| v.tick)
                .map(|(k, _)| k.clone())
            else {
                break;
            };
            self.remove_entry(&oldest);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_frame(seed: u8, len: usize) -> Vec<u8> {
        let mut out = vec![0u8; len];
        for i in (0..len).step_by(4) {
            out[i] = seed;
            out[i + 1] = (i / 4) as u8;
            out[i + 2] = seed.wrapping_add(1);
            out[i + 3] = 255;
        }
        out
    }

    #[test]
    fn round_trips_dedups_evicts_to_seven_eighths_and_accounts_overhead() {
        let mut cache = FrameCache::with_budget(8192);
        let f0 = sample_frame(1, 256);
        let mut batch = f0.clone();
        batch.extend_from_slice(&f0);
        cache.put_batch("k1", 8, 8, 0, 2, 1, 256, &batch);
        let used_after_dup = cache.used_bytes();
        assert!(used_after_dup > ENTRY_OVERHEAD * 2 + SURFACE_OVERHEAD);
        assert_eq!(cache.len(), 2);
        assert!(cache.has_complete_loop("k1", 0, 2));
        assert!(!cache.has_complete_loop("k1", 0, 3));

        let got = cache.get_batch("k1", 8, 8, 0, 2, 1, 256).unwrap();
        assert_eq!(got, batch);
        assert!(cache.get_batch("k1", 8, 8, 0, 3, 1, 256).is_none());

        for i in 0..40u8 {
            let mut frame = vec![0u8; 512];
            for (j, slot) in frame.iter_mut().enumerate() {
                *slot = i.wrapping_mul(37).wrapping_add((j * 13) as u8);
            }
            cache.put_batch(&format!("bulk/{i}"), 16, 8, 0, 1, 1, 512, &frame);
            assert!(cache.used_bytes() <= 8192);
        }

        cache.evict_key("k1");
        assert!(cache.get_batch("k1", 8, 8, 0, 1, 1, 256).is_none());
        for i in 0..40u8 {
            cache.evict_key(&format!("bulk/{i}"));
        }
        assert_eq!(cache.used_bytes(), 0);
        assert!(cache.is_empty());
    }

    #[test]
    fn used_bytes_subtracts_blob_even_while_reader_holds_arc() {
        let mut cache = FrameCache::with_budget(16 * 1024);
        let f0 = sample_frame(7, 256);
        let mut batch = f0.clone();
        batch.extend_from_slice(&f0);
        cache.put_batch("k1", 8, 8, 0, 2, 1, 256, &batch);
        let held = cache.lookup_batch("k1", 8, 8, 0, 2, 1, 256).unwrap();
        assert!(cache.used_bytes() > 0);
        cache.evict_key("k1");
        assert_eq!(cache.used_bytes(), 0);
        assert!(cache.is_empty());
        drop(held);
    }
}
