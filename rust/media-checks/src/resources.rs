use crate::limits::admits;
use std::sync::{Condvar, Mutex};
use std::time::{Duration, Instant};

const EMPTY_SLOT: u32 = u32::MAX;
const TOMBSTONE_SLOT: u32 = u32::MAX - 1;

#[derive(Clone, Copy, Debug)]
pub struct StreamBudgetCore {
    maximum: i64,
    reserved_for_audio: i64,
    count: i64,
    audio_count: i64,
}

impl StreamBudgetCore {
    pub const fn new(maximum: i64, reserved_for_audio: i64) -> Self {
        Self { maximum, reserved_for_audio, count: 0, audio_count: 0 }
    }

    pub fn reserve(&mut self, audio: bool) -> bool {
        if !admits(audio, self.count, self.audio_count, self.maximum, self.reserved_for_audio) {
            return false;
        }
        let Some(next_count) = self.count.checked_add(1) else {
            return false;
        };
        let next_audio = if audio {
            let Some(next) = self.audio_count.checked_add(1) else {
                return false;
            };
            next
        } else {
            self.audio_count
        };
        self.count = next_count;
        self.audio_count = next_audio;
        true
    }

    pub fn release(&mut self, audio: bool) {
        self.count = self.count.saturating_sub(1);
        if audio {
            self.audio_count = self.audio_count.saturating_sub(1);
        }
    }
}

pub struct StreamBudget {
    inner: Mutex<StreamBudgetCore>,
}

impl StreamBudget {
    pub const fn new(maximum: i64, reserved_for_audio: i64) -> Self {
        Self { inner: Mutex::new(StreamBudgetCore::new(maximum, reserved_for_audio)) }
    }

    pub fn reserve(&self, audio: bool) -> bool {
        match self.inner.lock() {
            Ok(mut guard) => guard.reserve(audio),
            Err(poisoned) => poisoned.into_inner().reserve(audio),
        }
    }

    pub fn release(&self, audio: bool) {
        match self.inner.lock() {
            Ok(mut guard) => guard.release(audio),
            Err(poisoned) => poisoned.into_inner().release(audio),
        }
    }
}

#[derive(Clone, Copy, Debug)]
struct SurfaceNode {
    surface: u32,
    bytes: i64,
    leases: i64,
    next: u32,
}

#[derive(Clone, Copy, Debug)]
struct OwnerSlot {
    owner: u128,
    working: i64,
    has_working: bool,
    headroom: i64,
    has_headroom: bool,
    output: i64,
    pending_working: i64,
    pending_surface: i64,
    has_pending_surface: bool,
    surface_head: u32,
    surface_count: i64,
    surface_bytes: i64,
    active: bool,
}

impl OwnerSlot {
    const fn new(owner: u128) -> Self {
        Self {
            owner,
            working: 0,
            has_working: false,
            headroom: 0,
            has_headroom: false,
            output: 0,
            pending_working: 0,
            pending_surface: 0,
            has_pending_surface: false,
            surface_head: EMPTY_SLOT,
            surface_count: 0,
            surface_bytes: 0,
            active: true,
        }
    }

    const fn is_empty(&self) -> bool {
        !self.has_working
            && !self.has_headroom
            && self.output == 0
            && self.pending_working == 0
            && !self.has_pending_surface
            && self.surface_count == 0
    }
}

fn hash_owner(owner: u128) -> usize {
    let mut x = (owner as u64) ^ ((owner >> 64) as u64).rotate_left(31);
    x ^= x >> 30;
    x = x.wrapping_mul(0xbf58_476d_1ce4_e5b9);
    x ^= x >> 27;
    x = x.wrapping_mul(0x94d0_49bb_1331_11eb);
    x ^= x >> 31;
    x as usize
}

#[derive(Clone, Debug)]
pub struct SurfaceBudgetCore {
    maximum_bytes: i64,
    maximum_resident_bytes: i64,
    maximum_surface_bytes: i64,
    maximum_surfaces_per_owner: i64,
    owners: Vec<OwnerSlot>,
    owner_free: Vec<u32>,
    owner_table: Vec<u32>,
    owner_live: usize,
    owner_occupied: usize,
    surfaces: Vec<SurfaceNode>,
    surface_free: Vec<u32>,
    pending_bytes: i64,
    bytes: i64,
    resident_overhead: i64,
}

impl SurfaceBudgetCore {
    pub fn new(
        maximum_bytes: i64,
        maximum_surface_bytes: i64,
        maximum_surfaces_per_owner: i64,
        maximum_resident_bytes: i64,
        initial_resident_bytes: i64,
    ) -> Self {
        Self {
            maximum_bytes: maximum_bytes.max(0),
            maximum_resident_bytes: maximum_resident_bytes.max(0),
            maximum_surface_bytes: maximum_surface_bytes.max(0),
            maximum_surfaces_per_owner: maximum_surfaces_per_owner.max(0),
            owners: Vec::new(),
            owner_free: Vec::new(),
            owner_table: Vec::new(),
            owner_live: 0,
            owner_occupied: 0,
            surfaces: Vec::new(),
            surface_free: Vec::new(),
            pending_bytes: 0,
            bytes: 0,
            resident_overhead: initial_resident_bytes.max(0),
        }
    }

    pub const fn reserved_bytes(&self) -> i64 {
        self.bytes
    }

    fn find_owner(&self, owner: u128) -> Option<usize> {
        let len = self.owner_table.len();
        if len == 0 {
            return None;
        }
        let mask = len - 1;
        let mut index = hash_owner(owner) & mask;
        for _ in 0..len {
            let entry = self.owner_table[index];
            if entry == EMPTY_SLOT {
                return None;
            }
            if entry != TOMBSTONE_SLOT {
                let slot = entry as usize;
                if self.owners[slot].owner == owner {
                    return Some(slot);
                }
            }
            index = (index + 1) & mask;
        }
        None
    }

    fn rebuild_owner_table(&mut self, new_cap: usize) {
        let cap = new_cap.max(16).next_power_of_two();
        self.owner_table.clear();
        self.owner_table.resize(cap, EMPTY_SLOT);
        let mask = cap - 1;
        self.owner_occupied = 0;
        for (slot_idx, slot) in self.owners.iter().enumerate() {
            if !slot.active {
                continue;
            }
            let mut pos = hash_owner(slot.owner) & mask;
            while self.owner_table[pos] != EMPTY_SLOT {
                pos = (pos + 1) & mask;
            }
            self.owner_table[pos] = slot_idx as u32;
            self.owner_occupied += 1;
        }
    }

    fn ensure_owner(&mut self, owner: u128) -> usize {
        if let Some(slot) = self.find_owner(owner) {
            return slot;
        }
        if self.owner_table.is_empty() || (self.owner_occupied + 1) * 4 >= self.owner_table.len() * 3 {
            let next_cap = if (self.owner_live + 1) * 4 >= self.owner_table.len() * 3 {
                (self.owner_table.len() * 2).max(16)
            } else {
                self.owner_table.len().max(16)
            };
            self.rebuild_owner_table(next_cap);
        }
        let slot_idx = if let Some(reused) = self.owner_free.pop() {
            let idx = reused as usize;
            self.owners[idx] = OwnerSlot::new(owner);
            idx
        } else {
            let idx = self.owners.len();
            self.owners.push(OwnerSlot::new(owner));
            idx
        };
        let mask = self.owner_table.len() - 1;
        let mut pos = hash_owner(owner) & mask;
        let mut first_tombstone = None;
        loop {
            let entry = self.owner_table[pos];
            if entry == EMPTY_SLOT {
                if let Some(tomb) = first_tombstone {
                    self.owner_table[tomb] = slot_idx as u32;
                } else {
                    self.owner_table[pos] = slot_idx as u32;
                    self.owner_occupied += 1;
                }
                self.owner_live += 1;
                return slot_idx;
            }
            if entry == TOMBSTONE_SLOT && first_tombstone.is_none() {
                first_tombstone = Some(pos);
            }
            pos = (pos + 1) & mask;
        }
    }

    fn maybe_reclaim_owner(&mut self, slot_idx: usize) {
        if !self.owners[slot_idx].is_empty() {
            return;
        }
        let owner = self.owners[slot_idx].owner;
        let len = self.owner_table.len();
        if len > 0 {
            let mask = len - 1;
            let mut pos = hash_owner(owner) & mask;
            for _ in 0..len {
                let entry = self.owner_table[pos];
                if entry == EMPTY_SLOT {
                    break;
                }
                if entry == slot_idx as u32 {
                    self.owner_table[pos] = TOMBSTONE_SLOT;
                    self.owner_live = self.owner_live.saturating_sub(1);
                    break;
                }
                pos = (pos + 1) & mask;
            }
        }
        self.owners[slot_idx].active = false;
        self.owner_free.push(slot_idx as u32);
    }

    fn alloc_surface(&mut self, node: SurfaceNode) -> u32 {
        if let Some(reused) = self.surface_free.pop() {
            self.surfaces[reused as usize] = node;
            reused
        } else {
            let idx = self.surfaces.len() as u32;
            self.surfaces.push(node);
            idx
        }
    }

    fn fits_resident_memory(&mut self, additional_bytes: i128, resident_bytes: i64) -> bool {
        let resident = resident_bytes.max(0);
        self.resident_overhead = self.resident_overhead.min(resident);
        let available = (i128::from(self.maximum_resident_bytes) - i128::from(self.resident_overhead)).max(0);
        let resident_available = (i128::from(self.maximum_resident_bytes) - i128::from(resident)).max(0);
        let total_room = (available - i128::from(self.bytes)).max(0);
        let pending_room = (resident_available - i128::from(self.pending_bytes)).max(0);
        additional_bytes <= total_room && additional_bytes <= pending_room
    }

    fn output_charge_of(&self, slot: Option<usize>, output: Option<i64>, headroom: Option<i64>) -> (i128, i128) {
        let cur_output = match output {
            Some(v) => i128::from(v),
            None => slot.map_or(0, |s| i128::from(self.owners[s].output)),
        };
        let cur_headroom = match headroom {
            Some(v) => i128::from(v),
            None => slot.map_or(0, |s| i128::from(self.owners[s].headroom)),
        };
        let charged = cur_output.max(cur_headroom);
        let unused = (cur_headroom - cur_output).max(0);
        (charged, unused)
    }

    fn bounded(value: i128) -> Option<i64> {
        (value >= 0).then(|| i64::try_from(value).ok()).flatten()
    }

    fn update_output(&mut self, slot: usize, output: Option<i64>, headroom: Option<i64>) -> bool {
        let (prev_charged, prev_unused) = self.output_charge_of(Some(slot), None, None);
        let (next_charged, next_unused) = self.output_charge_of(Some(slot), output, headroom);
        if let Some(o) = output {
            self.owners[slot].output = if o > 0 { o } else { 0 };
        }
        if let Some(h) = headroom {
            if h > 0 {
                self.owners[slot].has_headroom = true;
                self.owners[slot].headroom = h;
            } else {
                self.owners[slot].has_headroom = false;
                self.owners[slot].headroom = 0;
            }
        }
        self.bytes = (i128::from(self.bytes) + next_charged - prev_charged).clamp(0, i128::from(i64::MAX)) as i64;
        self.pending_bytes =
            (i128::from(self.pending_bytes) + next_unused - prev_unused).clamp(0, i128::from(i64::MAX)) as i64;
        next_charged < prev_charged
    }

    fn apply_working(
        &mut self,
        owner: u128,
        previous: i64,
        bytes: i64,
        output_headroom: Option<i64>,
        resident_bytes: impl FnOnce() -> i64,
    ) -> (bool, bool) {
        let existing = self.find_owner(owner);
        let delta_work = i128::from(bytes) - i128::from(previous);
        let (prev_charged, prev_unused) = self.output_charge_of(existing, None, None);
        let (next_charged, next_unused) = match output_headroom {
            Some(oh) => self.output_charge_of(existing, None, Some(oh)),
            None => (prev_charged, prev_unused),
        };
        let growth = delta_work + (next_charged - prev_charged);
        let room = i128::from(self.maximum_bytes) - i128::from(self.bytes);
        let pending = existing.map_or(0, |s| self.owners[s].pending_working);
        let updated_128 = i128::from(bytes).min(i128::from(pending) + delta_work.max(0));
        let next_bytes_128 = i128::from(self.bytes) + growth;
        let next_pending_128 =
            i128::from(self.pending_bytes) + (updated_128 - i128::from(pending)) + (next_unused - prev_unused);
        let (Some(updated), Some(next_bytes), Some(next_pending)) =
            (Self::bounded(updated_128), Self::bounded(next_bytes_128), Self::bounded(next_pending_128))
        else {
            return (false, false);
        };
        if growth > room || !self.fits_resident_memory(growth.max(0), resident_bytes()) {
            return (false, false);
        }
        let slot = match existing {
            Some(s) => s,
            None => self.ensure_owner(owner),
        };
        self.owners[slot].pending_working = updated;
        self.owners[slot].working = bytes;
        self.owners[slot].has_working = true;
        if let Some(oh) = output_headroom {
            if oh > 0 {
                self.owners[slot].has_headroom = true;
                self.owners[slot].headroom = oh;
            } else {
                self.owners[slot].has_headroom = false;
                self.owners[slot].headroom = 0;
            }
        }
        self.bytes = next_bytes;
        self.pending_bytes = next_pending;
        let notify = growth < 0 || next_charged < prev_charged;
        (true, notify)
    }

    pub fn reserve_working(
        &mut self,
        owner: u128,
        bytes: i64,
        output_headroom: i64,
        resident_bytes: impl FnOnce() -> i64,
    ) -> bool {
        if bytes <= 0 || output_headroom < 0 {
            return false;
        }
        if let Some(slot) = self.find_owner(owner) {
            if self.owners[slot].has_working {
                return false;
            }
        }
        self.apply_working(owner, 0, bytes, Some(output_headroom), resident_bytes).0
    }

    pub fn resize_working(
        &mut self,
        owner: u128,
        bytes: i64,
        output_headroom: Option<i64>,
        resident_bytes: impl FnOnce() -> i64,
    ) -> (bool, bool) {
        if bytes <= 0 || output_headroom.is_some_and(|h| h < 0) {
            return (false, false);
        }
        let Some(slot) = self.find_owner(owner) else {
            return (false, false);
        };
        if !self.owners[slot].has_working {
            return (false, false);
        }
        let previous = self.owners[slot].working;
        self.apply_working(owner, previous, bytes, output_headroom, resident_bytes)
    }

    pub fn try_working(&mut self, owner: u128, bytes: i64, resident_bytes: impl FnOnce() -> i64) -> (bool, bool) {
        if bytes <= 0 || bytes > self.maximum_bytes {
            return (false, false);
        }
        let previous =
            self.find_owner(owner).filter(|&s| self.owners[s].has_working).map_or(0, |s| self.owners[s].working);
        self.apply_working(owner, previous, bytes, None, resident_bytes)
    }

    pub fn materialize_working(&mut self, owner: u128) -> bool {
        let Some(slot) = self.find_owner(owner) else {
            return true;
        };
        let pending = self.owners[slot].pending_working;
        if pending != 0 {
            self.owners[slot].pending_working = 0;
            self.pending_bytes -= pending;
        }
        self.maybe_reclaim_owner(slot);
        true
    }

    pub fn release_working(&mut self, owner: u128) -> bool {
        let Some(slot) = self.find_owner(owner) else {
            return false;
        };
        let mut notify = false;
        if self.owners[slot].has_headroom {
            if self.update_output(slot, None, Some(0)) {
                notify = true;
            }
        }
        if !self.owners[slot].has_working {
            self.maybe_reclaim_owner(slot);
            return notify;
        }
        let working = self.owners[slot].working;
        self.owners[slot].working = 0;
        self.owners[slot].has_working = false;
        self.bytes -= working;
        let pending = self.owners[slot].pending_working;
        self.owners[slot].pending_working = 0;
        self.pending_bytes -= pending;
        self.maybe_reclaim_owner(slot);
        true
    }

    pub fn reserve_allocation(&mut self, owner: u128, bytes: i64, resident_bytes: impl FnOnce() -> i64) -> bool {
        if bytes <= 0 || bytes > self.maximum_surface_bytes {
            return false;
        }
        let existing = self.find_owner(owner);
        if existing.is_some_and(|s| self.owners[s].has_pending_surface) {
            return false;
        }
        let current = existing.map_or(0, |s| self.owners[s].output);
        let Some(next_output) = current.checked_add(bytes) else {
            return false;
        };
        let (prev_charged, prev_unused) = self.output_charge_of(existing, None, None);
        let (next_charged, next_unused) = self.output_charge_of(existing, Some(next_output), None);
        let growth = next_charged - prev_charged;
        let room = i128::from(self.maximum_bytes) - i128::from(self.bytes);
        let (Some(next_bytes), Some(next_pending)) = (
            Self::bounded(i128::from(self.bytes) + growth),
            Self::bounded(i128::from(self.pending_bytes) + i128::from(bytes) + (next_unused - prev_unused)),
        ) else {
            return false;
        };
        if growth > room || !self.fits_resident_memory(growth, resident_bytes()) {
            return false;
        }
        let slot = match existing {
            Some(s) => s,
            None => self.ensure_owner(owner),
        };
        self.owners[slot].pending_surface = bytes;
        self.owners[slot].has_pending_surface = true;
        self.owners[slot].output = next_output;
        self.bytes = next_bytes;
        self.pending_bytes = next_pending;
        true
    }

    fn remove_allocation(&mut self, owner: u128) -> (Option<i64>, bool) {
        let Some(slot) = self.find_owner(owner) else {
            return (None, false);
        };
        if !self.owners[slot].has_pending_surface {
            return (None, false);
        }
        let bytes = self.owners[slot].pending_surface;
        self.owners[slot].pending_surface = 0;
        self.owners[slot].has_pending_surface = false;
        let current = self.owners[slot].output;
        let next_output = current.saturating_sub(bytes);
        let (prev_charged, prev_unused) = self.output_charge_of(Some(slot), None, None);
        let (next_charged, next_unused) = self.output_charge_of(Some(slot), Some(next_output), None);
        self.owners[slot].output = next_output;
        self.bytes = (i128::from(self.bytes) + next_charged - prev_charged).clamp(0, i128::from(i64::MAX)) as i64;
        self.pending_bytes = (i128::from(self.pending_bytes) - i128::from(bytes) + next_unused - prev_unused)
            .clamp(0, i128::from(i64::MAX)) as i64;
        self.maybe_reclaim_owner(slot);
        (Some(bytes), true)
    }

    pub fn release_allocation(&mut self, owner: u128) -> bool {
        self.remove_allocation(owner).1
    }

    pub fn reserve(
        &mut self,
        owner: u128,
        surface: u32,
        bytes: i64,
        resident_bytes: impl FnOnce() -> i64,
    ) -> (bool, bool) {
        if surface == 0 || bytes <= 0 || bytes > self.maximum_surface_bytes {
            return (false, false);
        }
        let (allocation, notify) = self.remove_allocation(owner);
        if let Some(allocated) = allocation {
            if bytes > allocated {
                return (false, notify);
            }
        }
        let existing = self.find_owner(owner);
        if let Some(slot) = existing {
            let mut cur = self.owners[slot].surface_head;
            while cur != EMPTY_SLOT {
                let node = &mut self.surfaces[cur as usize];
                if node.surface == surface {
                    if node.bytes != bytes {
                        return (false, notify);
                    }
                    let Some(next_leases) = node.leases.checked_add(1) else {
                        return (false, notify);
                    };
                    node.leases = next_leases;
                    return (true, notify);
                }
                cur = node.next;
            }
        }
        let current = existing.map_or(0, |s| self.owners[s].output);
        let Some(next_output) = current.checked_add(bytes) else {
            return (false, notify);
        };
        let (prev_charged, prev_unused) = self.output_charge_of(existing, None, None);
        let (next_charged, next_unused) = self.output_charge_of(existing, Some(next_output), None);
        let growth = next_charged - prev_charged;
        let surface_count = existing.map_or(0, |s| self.owners[s].surface_count);
        let surface_bytes = existing.map_or(0, |s| self.owners[s].surface_bytes);
        let room = i128::from(self.maximum_bytes) - i128::from(self.bytes);
        let (Some(next_surface_count), Some(next_surface_bytes), Some(next_bytes), Some(next_pending)) = (
            surface_count.checked_add(1),
            surface_bytes.checked_add(bytes),
            Self::bounded(i128::from(self.bytes) + growth),
            Self::bounded(i128::from(self.pending_bytes) + (next_unused - prev_unused)),
        ) else {
            return (false, notify);
        };
        if surface_count >= self.maximum_surfaces_per_owner
            || growth > room
            || (allocation.is_none() && !self.fits_resident_memory(growth, resident_bytes()))
        {
            return (false, notify);
        }
        let slot = match existing {
            Some(s) => s,
            None => self.ensure_owner(owner),
        };
        let head = self.owners[slot].surface_head;
        let node_idx = self.alloc_surface(SurfaceNode { surface, bytes, leases: 1, next: head });
        self.owners[slot].surface_head = node_idx;
        self.owners[slot].surface_count = next_surface_count;
        self.owners[slot].surface_bytes = next_surface_bytes;
        self.owners[slot].output = next_output;
        self.bytes = next_bytes;
        self.pending_bytes = next_pending;
        (true, notify)
    }

    pub fn release_surface(&mut self, owner: u128, surface: u32) -> bool {
        let Some(slot) = self.find_owner(owner) else {
            return false;
        };
        let mut prev = EMPTY_SLOT;
        let mut cur = self.owners[slot].surface_head;
        while cur != EMPTY_SLOT {
            let idx = cur as usize;
            if self.surfaces[idx].surface == surface {
                if self.surfaces[idx].leases > 1 {
                    self.surfaces[idx].leases -= 1;
                    return false;
                }
                let removed_bytes = self.surfaces[idx].bytes;
                let next = self.surfaces[idx].next;
                if prev == EMPTY_SLOT {
                    self.owners[slot].surface_head = next;
                } else {
                    self.surfaces[prev as usize].next = next;
                }
                self.surface_free.push(cur);
                self.owners[slot].surface_count -= 1;
                self.owners[slot].surface_bytes -= removed_bytes;
                let current = self.owners[slot].output;
                self.update_output(slot, Some(current - removed_bytes), None);
                self.maybe_reclaim_owner(slot);
                return true;
            }
            prev = cur;
            cur = self.surfaces[idx].next;
        }
        false
    }

    pub fn release_owner(&mut self, owner: u128) -> bool {
        let (_, mut notify) = self.remove_allocation(owner);
        let Some(slot) = self.find_owner(owner) else {
            return notify;
        };
        if self.owners[slot].surface_count == 0 {
            self.maybe_reclaim_owner(slot);
            return notify;
        }
        let mut cur = self.owners[slot].surface_head;
        while cur != EMPTY_SLOT {
            let next = self.surfaces[cur as usize].next;
            self.surface_free.push(cur);
            cur = next;
        }
        let total = self.owners[slot].surface_bytes;
        self.owners[slot].surface_head = EMPTY_SLOT;
        self.owners[slot].surface_count = 0;
        self.owners[slot].surface_bytes = 0;
        let current = self.owners[slot].output;
        self.update_output(slot, Some(current - total), None);
        self.maybe_reclaim_owner(slot);
        notify = true;
        notify
    }
}

pub struct SurfaceBudget {
    inner: Mutex<SurfaceBudgetCore>,
    cond: Condvar,
    resident_bytes: Box<dyn Fn() -> i64 + Send + Sync>,
}

impl SurfaceBudget {
    pub fn new(
        maximum_bytes: i64,
        maximum_surface_bytes: i64,
        maximum_surfaces_per_owner: i64,
        maximum_resident_bytes: i64,
        resident_bytes: impl Fn() -> i64 + Send + Sync + 'static,
    ) -> Self {
        let initial = resident_bytes();
        Self {
            inner: Mutex::new(SurfaceBudgetCore::new(
                maximum_bytes,
                maximum_surface_bytes,
                maximum_surfaces_per_owner,
                maximum_resident_bytes,
                initial,
            )),
            cond: Condvar::new(),
            resident_bytes: Box::new(resident_bytes),
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, SurfaceBudgetCore> {
        match self.inner.lock() {
            Ok(guard) => guard,
            Err(poisoned) => poisoned.into_inner(),
        }
    }

    pub fn reserved_bytes(&self) -> i64 {
        self.lock().reserved_bytes()
    }

    pub fn reserve_working(&self, owner: u128, bytes: i64, output_headroom: i64) -> bool {
        let mut guard = self.lock();
        guard.reserve_working(owner, bytes, output_headroom, || (self.resident_bytes)())
    }

    pub fn resize_working(&self, owner: u128, bytes: i64, output_headroom: Option<i64>) -> bool {
        let mut guard = self.lock();
        let (ok, notify) = guard.resize_working(owner, bytes, output_headroom, || (self.resident_bytes)());
        if notify {
            self.cond.notify_all();
        }
        ok
    }

    pub fn wait_for_working(&self, owner: u128, bytes: i64, mut cancelled: impl FnMut() -> bool) -> bool {
        let mut guard = self.lock();
        if bytes <= 0 || bytes > guard.maximum_bytes {
            return false;
        }
        let deadline = Instant::now() + Duration::from_millis(50);
        while !cancelled() {
            let (ok, notify) = guard.try_working(owner, bytes, || (self.resident_bytes)());
            if notify {
                self.cond.notify_all();
            }
            if ok {
                return true;
            }
            let now = Instant::now();
            if now >= deadline {
                return false;
            }
            let wait_for = (deadline - now).min(Duration::from_millis(5));
            guard = match self.cond.wait_timeout(guard, wait_for) {
                Ok((g, _)) => g,
                Err(poisoned) => poisoned.into_inner().0,
            };
        }
        false
    }

    pub fn materialize_working(&self, owner: u128) {
        let mut guard = self.lock();
        if guard.materialize_working(owner) {
            self.cond.notify_all();
        }
    }

    pub fn release_working(&self, owner: u128) {
        let mut guard = self.lock();
        if guard.release_working(owner) {
            self.cond.notify_all();
        }
    }

    pub fn reserve_allocation(&self, owner: u128, bytes: i64) -> bool {
        let mut guard = self.lock();
        guard.reserve_allocation(owner, bytes, || (self.resident_bytes)())
    }

    pub fn release_allocation(&self, owner: u128) {
        let mut guard = self.lock();
        if guard.release_allocation(owner) {
            self.cond.notify_all();
        }
    }

    pub fn reserve(&self, owner: u128, surface: u32, bytes: i64) -> bool {
        let mut guard = self.lock();
        let (ok, notify) = guard.reserve(owner, surface, bytes, || (self.resident_bytes)());
        if notify {
            self.cond.notify_all();
        }
        ok
    }

    pub fn release_surface(&self, owner: u128, surface: u32) {
        let mut guard = self.lock();
        if guard.release_surface(owner, surface) {
            self.cond.notify_all();
        }
    }

    pub fn release_owner(&self, owner: u128) {
        let mut guard = self.lock();
        if guard.release_owner(owner) {
            self.cond.notify_all();
        }
    }
}
