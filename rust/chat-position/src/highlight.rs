use crate::decision::{Decision, HighlightCommand, HighlightStart, NavigationEnd, NavigationEndReason};
use crate::intent::{HighlightKind, HighlightRequest, IntentId};
use crate::rows::RowKey;
use crate::timers::{TimerKind, TimerRequest};
use crate::units::{PositionTime, Px};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum HighlightPhase {
    Pending,
    Running,
    Fading,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct HighlightRecord {
    pub(crate) id: IntentId,
    pub(crate) key: RowKey,
    pub(crate) request: HighlightRequest,
    pub(crate) phase: HighlightPhase,
}

#[derive(Clone, Debug)]
pub(crate) struct HighlightMachine {
    pub(crate) live: Option<HighlightRecord>,
    pub(crate) fading: Vec<HighlightRecord>,
    pub(crate) waiting_for_visibility: bool,
    pub(crate) duration: f64,
    pub(crate) supersede_fade: f64,
}

impl Default for HighlightMachine {
    fn default() -> Self {
        Self { live: None, fading: Vec::new(), waiting_for_visibility: false, duration: 1.0, supersede_fade: 0.15 }
    }
}

impl HighlightMachine {
    pub(crate) fn request(
        &mut self,
        request: HighlightRequest,
        id: IntentId,
        key: RowKey,
        now: PositionTime,
        out: &mut Decision,
    ) {
        self.supersede_live(now, out);
        self.live = Some(HighlightRecord { id, key, request, phase: HighlightPhase::Pending });
        self.waiting_for_visibility = false;
    }

    pub(crate) fn retarget(&mut self, id: IntentId, key: RowKey, kind: Option<HighlightKind>) {
        let Some(mut record) = self.live else { return };
        if record.id != id || record.phase != HighlightPhase::Pending {
            return;
        }
        record.key = key;
        if let Some(kind) = kind {
            if kind != record.request.kind {
                record.request = HighlightRequest::new(kind, record.request.payload);
            }
        }
        self.live = Some(record);
    }

    pub(crate) fn drop_pending(&mut self, id: IntentId) {
        let Some(record) = self.live else { return };
        if record.id != id || record.phase != HighlightPhase::Pending {
            return;
        }
        self.live = None;
        self.waiting_for_visibility = false;
    }

    pub(crate) fn start_now(&mut self, id: IntentId, now: PositionTime, visible: bool, out: &mut Decision) {
        let Some(mut record) = self.live else { return };
        if record.id != id || record.phase != HighlightPhase::Pending {
            return;
        }
        if !visible {
            self.waiting_for_visibility = true;
            return;
        }
        self.waiting_for_visibility = false;
        self.clear_fading(record.key, out);
        record.phase = HighlightPhase::Running;
        self.live = Some(record);
        out.highlights.push(HighlightCommand::Start(HighlightStart {
            key: record.key,
            id: record.id,
            started_at: now,
            request: record.request,
            duration: self.duration,
        }));
        out.timers.push(TimerRequest::new(TimerKind::HighlightEnd(record.id), now.adding(self.duration)));
    }

    pub(crate) fn became_visible(&mut self, now: PositionTime, out: &mut Decision) {
        if !self.waiting_for_visibility {
            return;
        }
        let Some(record) = self.live else { return };
        self.start_now(record.id, now, true, out);
    }

    pub(crate) fn navigation_ended(
        &mut self,
        end: NavigationEnd,
        target_visible_px: Px,
        threshold_px: Px,
        now: PositionTime,
        visible: bool,
        out: &mut Decision,
    ) {
        let Some(record) = self.live else { return };
        if record.id != end.id || record.phase != HighlightPhase::Pending {
            return;
        }
        match end.reason {
            NavigationEndReason::Landed | NavigationEndReason::NoMotion => {
                self.start_now(end.id, now, visible, out);
            }
            NavigationEndReason::UserInput if !end.landed && target_visible_px >= threshold_px => {
                self.start_now(end.id, now, visible, out);
            }
            _ => {
                self.live = None;
                self.waiting_for_visibility = false;
            }
        }
    }

    pub(crate) fn renamed(&mut self, key: RowKey, new_key: RowKey, out: &mut Decision) {
        if let Some(mut record) = self.live {
            if record.key == key {
                record.key = new_key;
                self.live = Some(record);
                if record.phase == HighlightPhase::Running {
                    out.highlights.push(HighlightCommand::Moved { from: key, to: new_key, id: record.id });
                }
            }
        }
        for record in &mut self.fading {
            if record.key == key {
                record.key = new_key;
                out.highlights.push(HighlightCommand::Moved { from: key, to: new_key, id: record.id });
            }
        }
    }

    pub(crate) fn deleted(&mut self, key: RowKey, out: &mut Decision) {
        if let Some(record) = self.live {
            if record.key == key {
                if record.phase == HighlightPhase::Running {
                    out.highlights.push(HighlightCommand::Clear { key, id: record.id });
                    out.cancelled_timers.push(TimerKind::HighlightEnd(record.id));
                }
                self.live = None;
                self.waiting_for_visibility = false;
            }
        }
        self.clear_fading(key, out);
    }

    fn clear_fading(&mut self, key: RowKey, out: &mut Decision) {
        for index in (0..self.fading.len()).rev() {
            if self.fading[index].key == key {
                let old = self.fading.remove(index);
                out.highlights.push(HighlightCommand::Clear { key, id: old.id });
                out.cancelled_timers.push(TimerKind::HighlightFadeEnd(old.id));
            }
        }
    }

    pub(crate) fn timer_fired(&mut self, kind: TimerKind, out: &mut Decision) {
        match kind {
            TimerKind::HighlightEnd(id) => {
                let Some(record) = self.live else { return };
                if record.id != id || record.phase != HighlightPhase::Running {
                    return;
                }
                out.highlights.push(HighlightCommand::Clear { key: record.key, id });
                self.live = None;
            }
            TimerKind::HighlightFadeEnd(id) => {
                let Some(index) = self.fading.iter().position(|r| r.id == id) else { return };
                let removed = self.fading.remove(index);
                out.highlights.push(HighlightCommand::Clear { key: removed.key, id });
            }
            TimerKind::ShowProgress(_) | TimerKind::InputIdle(_) => {}
        }
    }

    fn supersede_live(&mut self, now: PositionTime, out: &mut Decision) {
        let Some(mut record) = self.live.take() else { return };
        self.waiting_for_visibility = false;
        if record.phase != HighlightPhase::Running {
            return;
        }
        record.phase = HighlightPhase::Fading;
        self.fading.push(record);
        out.cancelled_timers.push(TimerKind::HighlightEnd(record.id));
        out.highlights.push(HighlightCommand::FadeOut {
            key: record.key,
            id: record.id,
            from: now,
            duration: self.supersede_fade,
        });
        out.timers.push(TimerRequest::new(TimerKind::HighlightFadeEnd(record.id), now.adding(self.supersede_fade)));
        while self.fading.len() > 2 {
            let oldest = self.fading.remove(0);
            out.highlights.push(HighlightCommand::Clear { key: oldest.key, id: oldest.id });
            out.cancelled_timers.push(TimerKind::HighlightFadeEnd(oldest.id));
        }
    }
}
