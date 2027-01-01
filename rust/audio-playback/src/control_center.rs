use crate::playback::{PlaybackStatus, swift_max, swift_min};
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq)]
pub struct NowPlaying {
    pub title: String,
    pub artist: Option<String>,
    pub kind: u8,
    pub state: u8,
    pub duration: f64,
    pub elapsed: f64,
    pub rate: f64,
    pub track_identity: Option<String>,
    pub has_artwork: bool,
}

impl NowPlaying {
    #[allow(clippy::too_many_arguments)]
    pub fn clamped(
        title: String,
        artist: Option<String>,
        kind: u8,
        state: u8,
        duration: f64,
        elapsed: f64,
        rate: f64,
        track_identity: Option<String>,
        has_artwork: bool,
    ) -> Self {
        let duration = if duration.is_finite() { swift_max(0.0, duration) } else { 0.0 };
        let elapsed = if elapsed.is_finite() { swift_min(duration, swift_max(0.0, elapsed)) } else { 0.0 };
        let rate = if rate.is_finite() { swift_max(0.0, rate) } else { 0.0 };
        Self { title, artist, kind, state, duration, elapsed, rate, track_identity, has_artwork }
    }

    pub fn advanced(&self, dt: f64) -> Self {
        Self::clamped(
            self.title.clone(),
            self.artist.clone(),
            self.kind,
            self.state,
            self.duration,
            self.elapsed + swift_max(0.0, dt) * self.rate,
            self.rate,
            self.track_identity.clone(),
            self.has_artwork,
        )
    }

    pub fn differs_only_in_position(&self, other: &Self) -> bool {
        self.track_identity == other.track_identity
            && self.title == other.title
            && self.artist == other.artist
            && self.kind == other.kind
            && self.state == other.state
            && self.duration == other.duration
            && self.rate == other.rate
    }
}

#[derive(Clone, Debug)]
struct Published {
    item: NowPlaying,
    at: f64,
}

struct Owner {
    generation: u64,
    available: Option<u8>,
    published: Option<Published>,
    audio_account: Option<i64>,
    track_identity: Option<u64>,
    artwork_id: Option<String>,
    artwork_token: u64,
    publish_count: u64,
    controls_count: u64,
    observing: bool,
}

impl Owner {
    fn new() -> Self {
        Self {
            generation: 1,
            available: None,
            published: None,
            audio_account: None,
            track_identity: None,
            artwork_id: None,
            artwork_token: 0,
            publish_count: 0,
            controls_count: 0,
            observing: false,
        }
    }

    fn detach(&mut self) {
        self.generation = self.generation.wrapping_add(1).max(1);
        self.available = None;
        self.published = None;
        self.audio_account = None;
        self.track_identity = None;
        self.artwork_id = None;
        self.artwork_token = self.artwork_token.wrapping_add(1);
        self.observing = false;
    }
}

pub struct LockOutcome {
    pub changed: bool,
    pub active_owner: u64,
    pub advance_by: f64,
    pub item: Option<NowPlaying>,
}

pub struct ActivateOutcome {
    pub detached_owner: u64,
    pub detached_generation: u64,
    pub start_observing: bool,
    pub generation: u64,
}

pub struct PublishOutcome {
    pub reset_artwork: bool,
    pub fetch_artwork: bool,
    pub artwork_token: u64,
    pub track_identity: u64,
    pub wrote: bool,
    pub emit_platform: bool,
    pub preserve_artwork: bool,
    pub publish_count: u64,
    pub advance_by: f64,
    pub item: Option<NowPlaying>,
}

pub struct ControlsOutcome {
    pub changed: bool,
    pub bits: u8,
    pub controls_count: u64,
}

pub struct ReleaseOutcome {
    pub generation: u64,
    pub clear_platform: bool,
    pub restore_owner: u64,
}

pub struct ControlCenter {
    is_locked: bool,
    active: Option<u64>,
    persistent: Option<u64>,
    next_owner: u64,
    next_identity: u64,
    owners: HashMap<u64, Owner>,
}

impl Default for ControlCenter {
    fn default() -> Self {
        Self::new()
    }
}

impl ControlCenter {
    pub fn new() -> Self {
        Self {
            is_locked: false,
            active: None,
            persistent: None,
            next_owner: 1,
            next_identity: 1,
            owners: HashMap::new(),
        }
    }

    pub fn is_locked(&self) -> bool {
        self.is_locked
    }

    pub fn active_owner(&self) -> u64 {
        self.active.unwrap_or(0)
    }

    pub fn allocate_owner(&mut self) -> (u64, u64) {
        let id = self.next_owner;
        self.next_owner = self.next_owner.wrapping_add(1).max(1);
        let owner = Owner::new();
        let generation = owner.generation;
        self.owners.insert(id, owner);
        (id, generation)
    }

    pub fn set_locked(&mut self, locked: bool, now: f64) -> LockOutcome {
        if self.is_locked == locked {
            return LockOutcome { changed: false, active_owner: 0, advance_by: 0.0, item: None };
        }
        self.is_locked = locked;
        if locked {
            return LockOutcome { changed: true, active_owner: 0, advance_by: 0.0, item: None };
        }
        let Some(active_id) = self.active else {
            return LockOutcome { changed: true, active_owner: 0, advance_by: 0.0, item: None };
        };
        let Some(pub_item) = self.owners.get(&active_id).and_then(|owner| owner.published.as_ref()) else {
            return LockOutcome { changed: true, active_owner: active_id, advance_by: 0.0, item: None };
        };
        let advance_by = swift_max(0.0, now - pub_item.at);
        LockOutcome {
            changed: true,
            active_owner: active_id,
            advance_by,
            item: Some(pub_item.item.advanced(advance_by)),
        }
    }

    pub fn activate(&mut self, id: u64, persistent: bool) -> Option<ActivateOutcome> {
        if !self.owners.contains_key(&id) {
            return None;
        }
        if persistent {
            self.persistent = Some(id);
        }
        let mut detached_owner = 0;
        let mut detached_generation = 0;
        if self.active != Some(id) {
            if let Some(prev_id) = self.active
                && let Some(prev) = self.owners.get_mut(&prev_id)
            {
                prev.detach();
                detached_owner = prev_id;
                detached_generation = prev.generation;
            }
            self.active = Some(id);
        }
        let owner = self.owners.get_mut(&id)?;
        let start_observing = !owner.observing;
        owner.observing = true;
        Some(ActivateOutcome {
            detached_owner,
            detached_generation,
            start_observing,
            generation: owner.generation,
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn publish_item(
        &mut self,
        id: u64,
        mut item: NowPlaying,
        now: f64,
        clear_previous: bool,
        reset_artwork: bool,
        fetch_artwork: bool,
        track_identity: u64,
    ) -> PublishOutcome {
        let locked = self.is_locked;
        let Some(owner) = self.owners.get_mut(&id) else {
            return self.empty_publish(id);
        };
        if clear_previous {
            owner.published = None;
        }
        let mut preserve_artwork = false;
        if let Some(last) = &owner.published {
            let threshold = if item.rate == 0.0 { 0.01 } else { 0.75 };
            if item.differs_only_in_position(&last.item)
                && (item.elapsed - last.item.advanced(now - last.at).elapsed).abs() < threshold
            {
                return PublishOutcome {
                    reset_artwork,
                    fetch_artwork,
                    artwork_token: owner.artwork_token,
                    track_identity,
                    wrote: false,
                    emit_platform: false,
                    preserve_artwork: false,
                    publish_count: owner.publish_count,
                    advance_by: 0.0,
                    item: None,
                };
            }
            item.has_artwork = last.item.has_artwork;
            preserve_artwork = true;
        }
        owner.published = Some(Published { item: item.clone(), at: now });
        owner.publish_count += 1;
        PublishOutcome {
            reset_artwork,
            fetch_artwork,
            artwork_token: owner.artwork_token,
            track_identity,
            wrote: true,
            emit_platform: !locked,
            preserve_artwork,
            publish_count: owner.publish_count,
            advance_by: 0.0,
            item: Some(item),
        }
    }

    pub fn setup_raw(
        &mut self,
        id: u64,
        now: f64,
        artwork_changed: bool,
        item: NowPlaying,
    ) -> PublishOutcome {
        if self.active != Some(id) {
            return self.empty_publish(id);
        }
        self.publish_item(id, item, now, artwork_changed, false, false, 0)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn setup_video(
        &mut self,
        id: u64,
        now: f64,
        title: String,
        playback_status: PlaybackStatus,
        duration: f64,
        timestamp: f64,
        base_rate: f64,
    ) -> PublishOutcome {
        if self.active != Some(id) {
            return self.empty_publish(id);
        }
        let state = if playback_status.is_play_requested() { 0 } else { 1 };
        let rate = if playback_status == PlaybackStatus::Playing { base_rate } else { 0.0 };
        let item = NowPlaying::clamped(title, None, 1, state, duration, timestamp, rate, None, false);
        self.publish_item(id, item, now, false, false, false, 0)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn setup_song(
        &mut self,
        id: u64,
        now: f64,
        account_id: i64,
        same_entry: bool,
        cover_id: Option<String>,
        song_state_kind: u8,
        position: f64,
        duration: f64,
        base_rate: f64,
        title: String,
        artist: String,
    ) -> PublishOutcome {
        if self.active != Some(id) {
            return self.empty_publish(id);
        }
        let (track_identity, reset_artwork, fetch_artwork) = {
            let Some(owner) = self.owners.get_mut(&id) else {
                return self.empty_publish(id);
            };
            let track_changed = !same_entry || owner.audio_account != Some(account_id);
            if track_changed {
                let identity = self.next_identity;
                self.next_identity = self.next_identity.wrapping_add(1).max(1);
                owner.audio_account = Some(account_id);
                owner.track_identity = Some(identity);
            }
            let changed = track_changed || owner.artwork_id != cover_id;
            let has_cover = cover_id.is_some();
            if changed {
                owner.artwork_token = owner.artwork_token.wrapping_add(1);
                owner.artwork_id = cover_id;
                owner.published = None;
            }
            (owner.track_identity.unwrap_or(0), changed, changed && has_cover)
        };
        let (state, rate) = match song_state_kind {
            1 => (0, base_rate),
            2 => (1, 0.0),
            3 => (2, 0.0),
            _ => (1, 0.0),
        };
        let item = NowPlaying::clamped(
            title,
            Some(artist),
            0,
            state,
            duration,
            position,
            rate,
            Some(track_identity.to_string()),
            false,
        );
        self.publish_item(id, item, now, false, reset_artwork, fetch_artwork, track_identity)
    }

    pub fn attach_artwork(&mut self, id: u64, artwork_token: u64, now: f64) -> PublishOutcome {
        if self.active != Some(id) {
            return self.empty_publish(id);
        }
        let locked = self.is_locked;
        let Some(owner) = self.owners.get_mut(&id) else {
            return self.empty_publish(id);
        };
        if owner.artwork_token != artwork_token {
            return PublishOutcome {
                reset_artwork: false,
                fetch_artwork: false,
                artwork_token: owner.artwork_token,
                track_identity: owner.track_identity.unwrap_or(0),
                wrote: false,
                emit_platform: false,
                preserve_artwork: false,
                publish_count: owner.publish_count,
                advance_by: 0.0,
                item: None,
            };
        }
        let Some(last) = &owner.published else {
            return PublishOutcome {
                reset_artwork: false,
                fetch_artwork: false,
                artwork_token: owner.artwork_token,
                track_identity: owner.track_identity.unwrap_or(0),
                wrote: false,
                emit_platform: false,
                preserve_artwork: false,
                publish_count: owner.publish_count,
                advance_by: 0.0,
                item: None,
            };
        };
        let advance_by = swift_max(0.0, now - last.at);
        let mut item = last.item.advanced(advance_by);
        item.has_artwork = true;
        owner.published = Some(Published { item: item.clone(), at: now });
        owner.publish_count += 1;
        PublishOutcome {
            reset_artwork: false,
            fetch_artwork: false,
            artwork_token: owner.artwork_token,
            track_identity: owner.track_identity.unwrap_or(0),
            wrote: true,
            emit_platform: !locked,
            preserve_artwork: false,
            publish_count: owner.publish_count,
            advance_by,
            item: Some(item),
        }
    }

    fn empty_publish(&self, id: u64) -> PublishOutcome {
        let count = self.owners.get(&id).map_or(0, |o| o.publish_count);
        PublishOutcome {
            reset_artwork: false,
            fetch_artwork: false,
            artwork_token: 0,
            track_identity: 0,
            wrote: false,
            emit_platform: false,
            preserve_artwork: false,
            publish_count: count,
            advance_by: 0.0,
            item: None,
        }
    }

    pub fn update_controls(&mut self, id: u64, next: bool, prev: bool, seek: bool) -> ControlsOutcome {
        if self.active != Some(id) {
            let count = self.owners.get(&id).map_or(0, |o| o.controls_count);
            return ControlsOutcome { changed: false, bits: 0, controls_count: count };
        }
        let Some(owner) = self.owners.get_mut(&id) else {
            return ControlsOutcome { changed: false, bits: 0, controls_count: 0 };
        };
        let bits = u8::from(next) | (u8::from(prev) << 1) | (u8::from(seek) << 2);
        if owner.available == Some(bits) {
            return ControlsOutcome { changed: false, bits, controls_count: owner.controls_count };
        }
        owner.available = Some(bits);
        owner.controls_count += 1;
        ControlsOutcome { changed: true, bits, controls_count: owner.controls_count }
    }

    pub fn admit_command(
        &self,
        id: u64,
        generation: u64,
        is_main_thread: bool,
        is_seek: bool,
        seek_pos: f64,
    ) -> bool {
        if is_main_thread {
            let Some(owner) = self.owners.get(&id) else {
                return false;
            };
            if self.is_locked || self.active != Some(id) || owner.generation != generation {
                return false;
            }
        }
        if is_seek && !seek_pos.is_finite() {
            return false;
        }
        true
    }

    pub fn can_perform(&self, id: u64, generation: u64, check_lock: bool) -> bool {
        if check_lock && self.is_locked {
            return false;
        }
        let Some(owner) = self.owners.get(&id) else {
            return false;
        };
        self.active == Some(id) && owner.generation == generation
    }

    pub fn clear_or_release(&mut self, id: u64, detach_self: bool, remove: bool) -> ReleaseOutcome {
        let mut generation = 0;
        if detach_self && let Some(owner) = self.owners.get_mut(&id) {
            owner.detach();
            generation = owner.generation;
        }
        if remove {
            self.owners.remove(&id);
        }
        if self.persistent == Some(id) {
            self.persistent = None;
        }
        if self.active != Some(id) {
            return ReleaseOutcome { generation, clear_platform: false, restore_owner: 0 };
        }
        self.active = None;
        ReleaseOutcome {
            generation,
            clear_platform: true,
            restore_owner: self.persistent.unwrap_or(0),
        }
    }
}
