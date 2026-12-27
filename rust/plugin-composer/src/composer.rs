use crate::{Frame, Prefix, Problem, Slot};

const MAX_LENGTH: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Peer {
    pub title: u64,
    pub can_send: bool,
    pub unread: bool,
}

#[derive(Clone, Copy, Default)]
pub struct Access {
    pub active: bool,
    pub runtime: bool,
    pub allowed: bool,
    pub background: bool,
    pub frontmost: bool,
    pub visible_peer: bool,
    pub live_window: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    SaveDraft(u64),
    RestoreDraft(Option<u64>),
    ClearDrafts,
    StopObserving,
    Observe(u64),
    Focus,
    MarkRead(u64),
    TransferText { embedded: bool },
    Refresh,
    VisibilityChanged,
    Close,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Prompt {
    Loading,
    CommandsOnly(Prefix),
    Message,
    ReadOnly,
    ReadOnlyCommands(Prefix),
    MessageOrCommand(Prefix),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Denial {
    PermissionDenied,
    ConfirmationUnavailable,
    Covered,
    CheckRecipient,
    RateLimited,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Submission<'a> {
    Refused,
    TooLong,
    Denied(Denial),
    HiddenPeer { target: u64, commands: Vec<Command> },
    Command(&'a str),
    Send { target: u64, text: &'a str, typed: &'a str },
}

#[derive(Debug, PartialEq, Eq)]
pub enum Completion {
    RestoreText,
    Notify(u64),
    None,
}

pub struct Composer {
    target: Option<u64>,
    peer: Option<Peer>,
    slot: Option<Slot>,
    frame: Frame,
    problem: Option<Problem>,
    label_shown: f64,
    stable_since: f64,
    plugin_text_at: f64,
    last_read: f64,
    pending_focus: f64,
    focus_when_ready: bool,
    send_times: Vec<f64>,
    sending: Option<u64>,
}

impl Default for Composer {
    fn default() -> Self {
        Self {
            target: None,
            peer: None,
            slot: None,
            frame: Frame::default(),
            problem: None,
            label_shown: f64::INFINITY,
            stable_since: f64::NEG_INFINITY,
            plugin_text_at: f64::NEG_INFINITY,
            last_read: f64::NEG_INFINITY,
            pending_focus: f64::NEG_INFINITY,
            focus_when_ready: false,
            send_times: vec![],
            sending: None,
        }
    }
}

impl Composer {
    pub fn target(&self) -> Option<u64> {
        self.target
    }
    pub fn peer(&self) -> Option<Peer> {
        self.peer
    }
    pub fn slot(&self) -> Option<&Slot> {
        self.slot.as_ref()
    }
    pub fn prefix(&self) -> Option<Prefix> {
        self.slot?.prefix
    }
    pub fn shown(&self) -> bool {
        self.target.is_some() && self.slot.is_none()
    }
    pub fn shows_embedded(&self) -> bool {
        self.slot.is_some()
            && self.problem != Some(Problem::Hidden)
            && (self.target.is_some() || self.prefix().is_some())
    }
    pub fn read_only(&self) -> bool {
        self.target.is_some() && self.peer.is_some_and(|p| !p.can_send)
    }
    pub fn owns_line(&self) -> bool {
        self.prefix().is_some() && (self.target.is_none() || self.read_only())
    }
    pub fn prompt(&self) -> Prompt {
        match self.prefix() {
            Some(prefix) if self.target.is_none() => Prompt::CommandsOnly(prefix),
            Some(prefix) if self.read_only() => Prompt::ReadOnlyCommands(prefix),
            Some(prefix) => Prompt::MessageOrCommand(prefix),
            None if self.peer.is_none() => Prompt::Loading,
            None if self.read_only() => Prompt::ReadOnly,
            None => Prompt::Message,
        }
    }

    pub fn is_command(&self, text: &str) -> bool {
        self.prefix().is_some_and(|prefix| prefix.strip(text).is_some_and(|rest| prefix.strip(rest).is_none()))
    }

    fn accepts(&self, text: &str) -> bool {
        text.is_empty() || self.is_command(text) || self.owns_line()
    }

    pub fn forward_edit(&self, text: &str) -> bool {
        self.prefix().is_some() && self.accepts(text)
    }
    pub fn forward_key(&self, key: &str, current: &str) -> bool {
        matches!(key, "up" | "down" | "tab") && self.forward_edit(current)
    }

    pub fn set_command_text(&mut self, text: &str, current: &str, now: f64) -> bool {
        if self.slot.is_none()
            || !self.accepts(text)
            || too_long(text)
            || text.contains(['\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}'])
            || !self.accepts(current)
        {
            return false;
        }
        self.plugin_text_at = now;
        true
    }

    pub fn focus_for_typing(&self) -> bool {
        (self.shown() || self.shows_embedded()) && self.problem.is_none() && (!self.read_only() || self.owns_line())
    }

    fn focus(&mut self, now: f64, commands: &mut Vec<Command>) {
        if self.slot.is_some()
            && (self.problem.is_some() || (!self.peer.is_some_and(|p| p.can_send) && !self.owns_line()))
        {
            self.pending_focus = now + 1.;
        } else {
            self.pending_focus = f64::NEG_INFINITY;
            commands.push(Command::Focus);
        }
    }

    pub fn set_target(&mut self, next: Option<u64>, focus: bool, now: f64) -> Vec<Command> {
        let mut commands = Vec::new();
        if self.target == next {
            if focus && next.is_some() {
                self.focus(now, &mut commands)
            }
            return commands;
        }
        if let Some(old) = self.target {
            commands.extend([Command::SaveDraft(old), Command::StopObserving]);
        }
        self.target = next;
        self.peer = None;
        self.label_shown = f64::INFINITY;
        self.last_read = f64::NEG_INFINITY;
        self.focus_when_ready = focus;
        commands.extend([Command::RestoreDraft(next), Command::Refresh, Command::VisibilityChanged]);
        commands.extend(next.map(Command::Observe));
        commands
    }

    pub fn peer_changed(&mut self, id: u64, info: Option<Peer>, access: &Access, now: f64) -> Vec<Command> {
        if self.target != Some(id) {
            return vec![];
        }
        let mut commands = vec![Command::Refresh];
        let old = std::mem::replace(&mut self.peer, info);
        let Some(info) = info else {
            self.label_shown = f64::INFINITY;
            return commands;
        };
        if old.map(|p| p.title) != Some(info.title) {
            self.label_shown = now
        }
        if self.focus_when_ready && (info.can_send || self.owns_line()) {
            self.focus_when_ready = false;
            self.focus(now, &mut commands);
        }
        commands.extend(self.mark_read(access, now));
        commands
    }

    pub fn update_slot(
        &mut self,
        next: Option<Slot>,
        frame: Frame,
        problem: Option<Problem>,
        colors_changed: bool,
        now: f64,
    ) -> Vec<Command> {
        let changed = next != self.slot || problem != self.problem || frame.moved(self.frame);
        let mut commands = Vec::new();
        if changed || colors_changed {
            let switch = self.slot.is_some() != next.is_some();
            self.slot = next;
            self.frame = frame;
            self.problem = problem;
            if changed {
                self.stable_since = now
            }
            if switch {
                commands.push(Command::TransferText { embedded: next.is_some() })
            }
            commands.push(Command::Refresh);
            if switch {
                commands.push(Command::VisibilityChanged)
            }
        }
        if self.pending_focus >= now {
            self.focus(now, &mut commands)
        }
        commands
    }

    pub fn revalidate(&mut self, access: &Access, now: f64) -> Vec<Command> {
        if self.target.is_none() || (access.active && access.allowed && access.visible_peer) {
            return vec![];
        }
        let mut commands = vec![Command::ClearDrafts];
        commands.extend(self.set_target(None, false, now));
        commands
    }

    pub fn close(&mut self) -> [Command; 3] {
        self.target = None;
        [Command::ClearDrafts, Command::StopObserving, Command::Close]
    }

    pub fn mark_read(&mut self, access: &Access, now: f64) -> Option<Command> {
        let id = self.target?;
        if self.peer?.unread
            && (self.shown() || self.shows_embedded())
            && (self.slot.is_none() || self.problem.is_none())
            && access.active
            && access.runtime
            && access.allowed
            && access.visible_peer
            && access.live_window
            && access.frontmost
            && now - self.last_read >= 1.
        {
            self.last_read = now;
            return Some(Command::MarkRead(id));
        }
        None
    }

    pub fn submit<'a>(
        &mut self,
        entered: &'a str,
        access: Option<&Access>,
        now: f64,
        resync: impl FnOnce(&mut Self),
    ) -> Submission<'a> {
        use Denial::*;
        use Submission::*;
        let mut typed = entered;
        if let Some(prefix) = self.prefix() {
            let rest = prefix.strip(entered);
            if let Some(escaped) = rest.filter(|r| prefix.strip(r).is_some()) {
                typed = escaped;
            } else if rest.is_some() || self.owns_line() {
                return if access.is_some_and(|a| a.active && a.runtime) && self.problem.is_none() && !too_long(typed) {
                    Command(typed)
                } else {
                    Refused
                };
            }
        }
        let (Some(a), Some(target)) = (access, self.target) else { return Refused };
        if !a.active || !a.runtime || !a.allowed {
            return Denied(PermissionDenied);
        }
        if a.background || !a.frontmost {
            return Denied(ConfirmationUnavailable);
        }
        if !a.visible_peer {
            return HiddenPeer { target, commands: self.set_target(None, false, now) };
        }
        if self.slot.is_some() {
            resync(self);
            if self.problem.is_some() {
                return Denied(Covered);
            }
        }
        let mut presented = self.label_shown;
        if self.slot.is_some() {
            for time in [self.stable_since, self.plugin_text_at] {
                if time >= presented {
                    presented = time
                }
            }
        }
        let Some(peer) = self.peer.filter(|_| now - presented >= 0.3) else { return Denied(CheckRecipient) };
        let text = typed.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
        if text.is_empty() {
            return Refused;
        }
        if too_long(text) {
            return TooLong;
        }
        if !peer.can_send {
            return Denied(PermissionDenied);
        }
        if self.sending.is_some() {
            return Refused;
        }
        self.send_times.retain(|t| {
            let elapsed = now - t;
            elapsed < 10. || elapsed.is_nan()
        });
        if self.send_times.len() >= 10 || self.send_times.last().is_some_and(|t| now - t < 0.3) {
            return Denied(RateLimited);
        }
        self.send_times.push(now);
        self.sending = Some(target);
        Send { target, text, typed }
    }

    pub fn completed(&mut self, sent: bool, empty: bool, active: bool) -> Completion {
        let Some(target) = self.sending.take() else { return Completion::None };
        if !sent && self.target == Some(target) && empty {
            Completion::RestoreText
        } else if sent && active {
            Completion::Notify(target)
        } else {
            Completion::None
        }
    }
}

fn too_long(text: &str) -> bool {
    text.len() > MAX_LENGTH && text.encode_utf16().nth(MAX_LENGTH).is_some()
}
