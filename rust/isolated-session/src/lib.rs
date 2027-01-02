#![forbid(unsafe_code)]

use std::collections::{BTreeSet, VecDeque};
use telegram_isolated_frame::{FrameError, Header, Kind, MAXIMUM_PAYLOAD_BYTES, milliseconds};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Priority {
    User,
    Background,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FailureCode {
    MalformedInput = 1,
    UnsupportedInput,
    ResourceLimit,
    Cancelled,
    InternalError,
}

impl FailureCode {
    fn from_raw(value: u32) -> Option<Self> {
        Some(match value {
            1 => Self::MalformedInput,
            2 => Self::UnsupportedInput,
            3 => Self::ResourceLimit,
            4 => Self::Cancelled,
            5 => Self::InternalError,
            _ => return None,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ServiceError {
    Unavailable,
    UnsupportedOperation,
    InvalidRequest,
    Overloaded,
    Cancelled,
    DeadlineExceeded,
    TimeLimitExceeded,
    ConnectionLost,
    Crashed,
    ProtocolViolation(u32),
    InvalidReply,
    Rejected(FailureCode),
}

#[derive(Clone, Copy, Debug)]
pub struct Operation {
    pub id: u32,
    pub maximum_reply_bytes: usize,
    pub time_limit: f64,
    pub lane: Option<u32>,
    pub reports_progress: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct Limits {
    pub maximum_requests: usize,
    pub maximum_bytes: usize,
    pub request_lifetime: f64,
    pub startup_time: f64,
    pub cancellation_grace: f64,
    pub relaunch_delay: f64,
    pub maximum_relaunch_delay: f64,
    pub maximum_failed_starts: usize,
    pub failed_start_delay: f64,
    pub maximum_losses_per_minute: Option<usize>,
    pub idle_time: f64,
    pub user_requests_ahead_of_background: usize,
    pub refuses_paused_requests: bool,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            maximum_requests: 128,
            maximum_bytes: 64 << 20,
            request_lifetime: 30.0,
            startup_time: 30.0,
            cancellation_grace: 0.25,
            relaunch_delay: 0.25,
            maximum_relaunch_delay: 2.0,
            maximum_failed_starts: 5,
            failed_start_delay: 60.0,
            maximum_losses_per_minute: None,
            idle_time: 90.0,
            user_requests_ahead_of_background: 8,
            refuses_paused_requests: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Effect {
    Launch(u64),
    Send(Header, u64),
    Terminate(u64),
    Progress(u64, u32),
    Message,
    Complete(u64, Result<(), ServiceError>),
    Lost(u64),
    DropPosts(usize),
}

enum Phase {
    Stopped,
    Starting { deadline: f64 },
    Ready,
}

struct Pending {
    id: u64,
    operation: Operation,
    bytes: usize,
    deadline: f64,
    priority: Priority,
    can_requeue: bool,
}

struct Running {
    frame_id: u64,
    request: Pending,
    execution_deadline: f64,
    grace_deadline: Option<f64>,
}

impl Running {
    fn is_draining(&self) -> bool {
        self.grace_deadline.is_some()
    }

    fn is_waiting(&self) -> bool {
        self.execution_deadline == f64::INFINITY
    }

    fn earliest_deadline(&self) -> f64 {
        min(self.execution_deadline, self.grace_deadline.unwrap_or(self.request.deadline))
    }
}

fn min(left: f64, right: f64) -> f64 {
    if right < left { right } else { left }
}

const USER_SHARE: usize = 4;
pub const CONCURRENT_REQUEST_CEILING: usize = 16;

pub struct Session {
    limits: Limits,
    concurrency: usize,
    waiting: usize,
    maximum_message_bytes: Option<usize>,
    posts: Vec<usize>,
    phase: Phase,
    running: Vec<Running>,
    user_streak: usize,
    queue: VecDeque<Pending>,
    effects: Vec<Effect>,
    last_id: u64,
    last_frame_id: u64,
    failures: u32,
    failed_starts: usize,
    next_launch: f64,
    recent_losses: VecDeque<f64>,
    idle_deadline: f64,
    leases: BTreeSet<u64>,
    generation: u64,
}

impl Session {
    pub fn new(limits: Limits, concurrency: usize, waiting: usize, maximum_message_bytes: Option<usize>) -> Self {
        let concurrency = concurrency.clamp(1, CONCURRENT_REQUEST_CEILING);
        let waiting = waiting.min(CONCURRENT_REQUEST_CEILING - concurrency);
        Self {
            limits,
            concurrency,
            waiting,
            maximum_message_bytes: maximum_message_bytes.map(|bytes| bytes.min(MAXIMUM_PAYLOAD_BYTES)),
            posts: Vec::new(),
            phase: Phase::Stopped,
            running: Vec::new(),
            user_streak: 0,
            queue: VecDeque::new(),
            effects: Vec::new(),
            last_id: 0,
            last_frame_id: 0,
            failures: 0,
            failed_starts: 0,
            next_launch: 0.0,
            recent_losses: VecDeque::new(),
            idle_deadline: f64::INFINITY,
            leases: BTreeSet::new(),
            generation: 0,
        }
    }

    pub fn generation(&self) -> u64 {
        self.generation
    }

    pub fn is_ready(&self) -> bool {
        matches!(self.phase, Phase::Ready)
    }

    pub fn usage(&self) -> (usize, usize) {
        self.queue.iter().chain(
            self.running.iter().filter(|work| !work.is_draining()).map(|work| &work.request)
        ).fold((0, 0), |(count, bytes), request| (count + 1, bytes + request.bytes))
    }

    pub fn next_wake(&self) -> Option<f64> {
        let mut next = None;
        let mut include = |time| next = Some(next.map_or(time, |old| min(old, time)));
        for request in &self.queue {
            include(request.deadline);
        }
        match self.phase {
            Phase::Stopped if self.has_work() => include(self.next_launch),
            Phase::Starting { deadline } => include(deadline),
            Phase::Ready if self.idle_deadline.is_finite() => include(self.idle_deadline),
            _ => {}
        }
        let is_shared = self.is_serving();
        for work in &self.running {
            include(work.execution_deadline);
            match work.grace_deadline {
                Some(grace) if !is_shared => include(grace),
                Some(_) => {},
                None => include(work.request.deadline),
            }
        }
        next
    }

    pub fn effects(&self) -> usize {
        self.effects.len()
    }

    pub fn drain_effects(&mut self) -> impl Iterator<Item = Effect> + '_ {
        self.effects.drain(..)
    }

    pub fn refuse(&mut self, error: ServiceError) -> u64 {
        self.last_id += 1;
        self.complete(self.last_id, Err(error));
        self.last_id
    }

    pub fn submit(&mut self, operation: Operation, bytes: usize, timeout: f64, priority: Priority, now: f64) -> u64 {
        self.expire(now);
        let id = if timeout <= 0.0 || timeout.is_nan() {
            self.refuse(ServiceError::DeadlineExceeded)
        } else if operation.id == 0 || bytes > MAXIMUM_PAYLOAD_BYTES {
            self.refuse(ServiceError::InvalidRequest)
        } else {
            let (used_count, used_bytes) = self.usage();
            let keeps_user_share = priority == Priority::Background && used_count > 0;
            let share = |cap| if keeps_user_share { cap - cap / USER_SHARE } else { cap };
            let requests = share(self.limits.maximum_requests);
            let available = share(self.limits.maximum_bytes).checked_sub(used_bytes);
            if used_count >= requests || available.is_none_or(|available| bytes > available) {
                self.refuse(ServiceError::Overloaded)
            } else {
                self.last_id += 1;
                self.queue.push_back(Pending {
                    id: self.last_id,
                    operation,
                    bytes,
                    deadline: now + min(timeout, self.limits.request_lifetime),
                    priority,
                    can_requeue: true,
                });
                self.last_id
            }
        };
        self.pump(now);
        id
    }

    pub fn post(&mut self, bytes: Option<usize>, lease: u64, now: f64) -> bool {
        self.expire(now);
        let mut is_kept = false;
        if self.leases.contains(&lease)
            && let Some(limit) = self.maximum_message_bytes
            && let Some(bytes) = bytes.filter(|&bytes| bytes <= limit)
        {
            let posted = self.posts.iter().sum::<usize>();
            if bytes > self.limits.maximum_bytes - posted {
                self.lose(ServiceError::Overloaded, Some(&[]), self.generation, now);
            } else {
                self.posts.push(bytes);
                is_kept = true;
            }
        }
        self.pump(now);
        is_kept
    }

    pub fn refuse_message(&mut self, now: f64) {
        self.lose(ServiceError::InvalidReply, Some(&[]), self.generation, now);
        self.pump(now);
    }

    pub fn cancel(&mut self, id: u64, only_waiting: bool, now: f64) {
        self.expire(now);
        if let Some(index) = self.queue.iter().position(|request| request.id == id) {
            self.queue.remove(index);
            self.complete(id, Err(ServiceError::Cancelled));
        } else if let Some(index) = self.running.iter().position(|work| work.request.id == id && !work.is_draining()) {
            if only_waiting {
                self.running[index].request.can_requeue = false;
            } else {
                self.abandon(index, ServiceError::Cancelled, now);
            }
        }
        self.pump(now);
    }

    pub fn lease(&mut self, now: f64) -> u64 {
        self.expire(now);
        self.last_id += 1;
        self.leases.insert(self.last_id);
        self.idle_deadline = f64::INFINITY;
        self.last_id
    }

    pub fn release(&mut self, lease: u64, now: f64) {
        self.expire(now);
        self.leases.remove(&lease);
        self.pump(now);
    }

    pub fn give_up(&mut self, lease: u64, now: f64) {
        self.expire(now);
        if self.is_ready() && self.leases.contains(&lease) {
            self.lose(ServiceError::TimeLimitExceeded, Some(&[]), self.generation, now);
        }
        self.pump(now);
    }

    pub fn end_if_idle(&mut self, now: f64) {
        self.expire(now);
        if self.queue.is_empty() && self.running.is_empty() && self.leases.is_empty() {
            self.stop();
        }
        self.pump(now);
    }

    pub fn tick(&mut self, now: f64) {
        self.expire(now);
        self.pump(now);
    }

    pub fn admit(&self, header: &Header) -> Result<(), FrameError> {
        let is_starting = matches!(self.phase, Phase::Starting { .. });
        if !self.is_live(header.generation) {
            return Err(FrameError::UnexpectedFrame);
        }
        if header.kind == Kind::Ready && is_starting {
            return Ok(());
        }
        if header.kind == Kind::Message && !is_starting && let Some(limit) = self.maximum_message_bytes {
            return admit_length(header.payload_bytes, limit);
        }
        let Some(work) = self.running.iter().find(|work| work.frame_id == header.request_id) else {
            return Err(FrameError::UnexpectedFrame);
        };
        let operation = work.request.operation;
        if header.operation != operation.id
            || !(matches!(header.kind, Kind::Reply | Kind::Failure) || header.kind == Kind::Progress && operation.reports_progress) {
            return Err(FrameError::UnexpectedFrame);
        }
        admit_length(header.payload_bytes, operation.maximum_reply_bytes)
    }

    pub fn arrive(&mut self, kind: Kind, frame_id: u64, detail: u32, now: f64) -> Option<u64> {
        let index = self.running.iter().position(|work| work.frame_id == frame_id);
        match (kind, index) {
            (Kind::Ready, _) => {
                self.phase = Phase::Ready;
                self.failed_starts = 0;
            }
            (Kind::Message, _) => {
                self.failures = 0;
                self.effects.push(Effect::Message);
            }
            (Kind::Progress, index) => {
                let work = &self.running[index.filter(|&index| !self.running[index].is_draining())?];
                self.effects.push(Effect::Progress(work.request.id, detail));
            }
            (_, Some(index)) => {
                if self.running[index].is_draining() {
                    self.running.remove(index);
                } else if let Some(code) = FailureCode::from_raw(detail) {
                    self.finish(index, Err(ServiceError::Rejected(code)));
                } else {
                    return Some(self.running[index].request.id);
                }
            }
            (_, None) => {}
        }
        self.pump(now);
        None
    }

    pub fn violate(&mut self, violation: u32, now: f64) {
        self.lose(ServiceError::ProtocolViolation(violation), None, self.generation, now);
        self.pump(now);
    }

    pub fn settle(&mut self, generation: u64, frame_id: u64, is_valid: bool, now: f64) -> bool {
        self.expire(now);
        let mut is_answered = false;
        if self.is_live(generation) && let Some(index) = self.running.iter().position(|work| work.frame_id == frame_id) {
            if !is_valid {
                self.lose(ServiceError::InvalidReply, Some(&[frame_id]), generation, now);
            } else if self.running[index].is_draining() {
                self.running.remove(index);
            } else {
                self.finish(index, Ok(()));
                is_answered = true;
            }
        }
        self.pump(now);
        is_answered
    }

    pub fn disconnect(&mut self, generation: u64, culprits: &[u64], now: f64) {
        self.expire(now);
        if self.is_live(generation) && matches!(self.phase, Phase::Starting { .. }) {
            self.failed_starts += 1;
        }
        self.lose(ServiceError::Crashed, Some(culprits), generation, now);
        self.pump(now);
    }

    pub fn invalidate(&mut self) {
        let mut indices = [0; CONCURRENT_REQUEST_CEILING];
        let count = self.active_indices(&mut indices);
        for &index in &indices[..count] {
            self.complete(self.running[index].request.id, Err(ServiceError::Unavailable));
        }
        self.fail_queue();
        self.drop_posts();
        self.stop();
    }

    fn active_indices(&self, indices: &mut [usize; CONCURRENT_REQUEST_CEILING]) -> usize {
        let mut count = 0;
        for (index, work) in self.running.iter().enumerate() {
            if !work.is_draining() {
                indices[count] = index;
                count += 1;
            }
        }
        indices[..count].sort_unstable_by_key(|&index| self.running[index].request.id);
        count
    }

    fn cannot_start(&self) -> bool {
        self.failed_starts >= self.limits.maximum_failed_starts
    }

    fn is_serving(&self) -> bool {
        self.running.iter().any(|work| !work.is_draining())
    }

    fn has_work(&self) -> bool {
        !self.queue.is_empty() || !self.posts.is_empty()
    }

    pub fn is_live(&self, generation: u64) -> bool {
        !matches!(self.phase, Phase::Stopped) && generation == self.generation
    }

    fn complete(&mut self, id: u64, result: Result<(), ServiceError>) {
        self.effects.push(Effect::Complete(id, result));
    }

    fn finish(&mut self, index: usize, result: Result<(), ServiceError>) {
        let work = self.running.remove(index);
        self.failures = 0;
        self.complete(work.request.id, result);
    }

    fn fail_queue(&mut self) {
        self.effects.extend(self.queue.drain(..).map(|request| Effect::Complete(request.id, Err(ServiceError::Unavailable))));
    }

    fn drop_posts(&mut self) {
        if !self.posts.is_empty() {
            self.effects.push(Effect::DropPosts(self.posts.len()));
            self.posts.clear();
        }
    }

    fn abandon(&mut self, index: usize, error: ServiceError, now: f64) {
        let work = &mut self.running[index];
        work.grace_deadline = Some(now + self.limits.cancellation_grace);
        let (id, frame_id, operation) = (work.request.id, work.frame_id, work.request.operation.id);
        self.complete(id, Err(error));
        self.send(Kind::Cancel, frame_id, operation, 0, 0, 0);
    }

    fn lose(&mut self, error: ServiceError, culprits: Option<&[u64]>, generation: u64, now: f64) {
        if !self.is_live(generation) {
            return;
        }
        self.running.sort_unstable_by_key(|work| work.request.id);
        let mut returned = Vec::new();
        for work in self.running.drain(..).filter(|work| !work.is_draining()) {
            let is_culprit = culprits.is_some_and(|ids| ids.contains(&work.frame_id));
            if work.is_waiting() && work.request.can_requeue && !is_culprit {
                let mut request = work.request;
                request.can_requeue = false;
                returned.push(request);
            } else {
                let failure = if culprits.is_none() || is_culprit { error } else { ServiceError::ConnectionLost };
                self.effects.push(Effect::Complete(work.request.id, Err(failure)));
            }
        }
        if matches!(self.phase, Phase::Starting { .. }) {
            self.fail_queue();
        }
        for request in returned.into_iter().rev() {
            self.queue.push_front(request);
        }
        self.drop_posts();
        self.delay_launch(now);
        self.stop();
    }

    fn delay_launch(&mut self, now: f64) {
        self.failures = (self.failures + 1).min(16);
        let delay = if self.failures == 1 { 0.0 } else { self.limits.relaunch_delay * f64::from(1u32 << (self.failures - 2)) };
        self.next_launch = now + if self.cannot_start() { self.limits.failed_start_delay } else { min(delay, self.limits.maximum_relaunch_delay) };
        if let Some(limit) = self.limits.maximum_losses_per_minute {
            self.recent_losses.retain(|&when| when > now - 60.0);
            self.recent_losses.push_back(now);
            if self.recent_losses.len() >= limit {
                let earliest = self.recent_losses[0] + 60.0;
                if self.next_launch < earliest {
                    self.next_launch = earliest;
                }
            }
        }
    }

    fn stop(&mut self) {
        self.effects.extend(std::mem::take(&mut self.leases).into_iter().map(Effect::Lost));
        if matches!(self.phase, Phase::Stopped) {
            return;
        }
        self.phase = Phase::Stopped;
        self.running.clear();
        self.idle_deadline = f64::INFINITY;
        self.effects.push(Effect::Terminate(self.generation));
    }

    fn refuse_queue_before(&mut self, deadline: f64, error: ServiceError) {
        self.queue.retain(|request| {
            if request.deadline <= deadline {
                self.effects.push(Effect::Complete(request.id, Err(error)));
                false
            } else {
                true
            }
        });
    }

    fn expire(&mut self, now: f64) {
        self.refuse_queue_before(now, ServiceError::DeadlineExceeded);
        if let Phase::Starting { deadline } = self.phase && deadline <= now {
            self.lose(ServiceError::Unavailable, None, self.generation, now);
        }
        if self.idle_deadline <= now {
            self.stop();
        }
        if !self.running.iter().any(|work| work.earliest_deadline() <= now) {
            return;
        }
        let mut indices = [0; CONCURRENT_REQUEST_CEILING];
        let count = self.active_indices(&mut indices);
        for &index in &indices[..count] {
            let work = &self.running[index];
            if work.request.deadline <= now && work.execution_deadline > now {
                self.abandon(index, ServiceError::DeadlineExceeded, now);
            }
        }
        let mut overdue = [0; CONCURRENT_REQUEST_CEILING];
        let mut count = 0;
        for work in &self.running {
            if work.execution_deadline <= now {
                overdue[count] = work.frame_id;
                count += 1;
            }
        }
        if count != 0 && self.is_serving() {
            self.lose(ServiceError::TimeLimitExceeded, Some(&overdue[..count]), self.generation, now);
        }
        if !self.is_serving() && self.running.iter().any(|work| work.is_draining() && work.earliest_deadline() <= now) {
            self.stop();
        }
    }

    fn pump(&mut self, now: f64) {
        if !self.has_work() {
            self.start_clocks(now);
            if self.is_ready() && self.running.is_empty() && self.leases.is_empty() && self.idle_deadline == f64::INFINITY {
                self.idle_deadline = now + self.limits.idle_time;
            }
            return;
        }
        self.idle_deadline = f64::INFINITY;
        match self.phase {
            Phase::Starting { .. } => {}
            Phase::Stopped if self.next_launch <= now => {
                self.generation += 1;
                self.phase = Phase::Starting { deadline: now + self.limits.startup_time };
                self.effects.push(Effect::Launch(self.generation));
                self.send(Kind::Start, 0, 0, 0, 0, 0);
            }
            Phase::Stopped => {
                if self.limits.refuses_paused_requests || self.cannot_start() {
                    let latest = if self.next_launch - now > self.limits.startup_time { f64::INFINITY } else { self.next_launch };
                    self.refuse_queue_before(latest, ServiceError::Unavailable);
                }
            }
            Phase::Ready => {
                for bytes in std::mem::take(&mut self.posts) {
                    self.send(Kind::Message, 0, 0, 0, bytes, 0);
                }
                self.start_clocks(now);
                while let Some(request) = self.take_next(now) {
                    self.last_frame_id += 1;
                    let operation = request.operation;
                    let allowed = min(operation.time_limit, request.deadline - now);
                    self.send(Kind::Request, self.last_frame_id, operation.id, milliseconds(allowed), request.bytes, request.id);
                    self.running.push(Running {
                        frame_id: self.last_frame_id,
                        request,
                        execution_deadline: f64::INFINITY,
                        grace_deadline: None,
                    });
                    self.start_clocks(now);
                }
            }
        }
    }

    fn start_clocks(&mut self, now: f64) {
        for work in self.running.iter_mut().take(self.concurrency) {
            if work.is_waiting() {
                work.execution_deadline = now + work.request.operation.time_limit;
            }
        }
    }

    fn take_next(&mut self, now: f64) -> Option<Pending> {
        if self.running.iter().any(|work| work.grace_deadline.unwrap_or(f64::INFINITY) <= now) {
            return None;
        }
        let is_free = |request: &Pending| request.operation.lane.is_none_or(|lane| {
            self.running.iter().all(|work| work.request.operation.lane != Some(lane))
        });
        if self.running.len() >= self.concurrency {
            if self.running.len() < self.concurrency + self.waiting && self.queue.iter().all(|request| request.priority == Priority::User) {
                let index = self.queue.iter().position(is_free)?;
                return self.queue.remove(index);
            }
            return None;
        }
        let background_slots = self.concurrency.saturating_sub(1).max(1);
        let background_count = self.running.iter().filter(|work| work.request.priority == Priority::Background).count();
        let user = self.queue.iter().position(|request| request.priority == Priority::User && is_free(request));
        let background = if background_count < background_slots {
            self.queue.iter().position(|request| request.priority == Priority::Background && is_free(request))
        } else {
            None
        };
        let is_background_turn = user.is_none() || background.is_some() && self.user_streak >= self.limits.user_requests_ahead_of_background;
        let index = if is_background_turn { background } else { user }?;
        self.user_streak = if is_background_turn || background.is_none() { 0 } else { self.user_streak + 1 };
        self.queue.remove(index)
    }

    fn send(&mut self, kind: Kind, request_id: u64, operation: u32, detail: u32, payload_bytes: usize, id: u64) {
        let header = Header { kind, generation: self.generation, request_id, operation, detail, payload_bytes };
        self.effects.push(Effect::Send(header, id));
    }
}

fn admit_length(length: usize, limit: usize) -> Result<(), FrameError> {
    if length <= limit { Ok(()) } else { Err(FrameError::ExcessLength) }
}
