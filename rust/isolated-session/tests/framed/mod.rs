use std::collections::{HashMap, VecDeque};
use std::sync::Arc;
use telegram_isolated_frame::{Decoder, FrameError, Kind, Refusal, encoded_head};
use telegram_isolated_session::{self as scheduler, Limits, Operation, Priority, ServiceError};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct AttachmentCounts {
    pub files: usize,
    pub surfaces: usize,
}

pub trait Attachments {
    fn counts(&self) -> AttachmentCounts;
}

impl Attachments for () {
    fn counts(&self) -> AttachmentCounts {
        AttachmentCounts::default()
    }
}

pub struct Message<A>(Arc<(Vec<u8>, Option<A>)>);

impl<A> Clone for Message<A> {
    fn clone(&self) -> Self {
        Self(Arc::clone(&self.0))
    }
}

impl<A: Attachments> Message<A> {
    pub fn new(bytes: Vec<u8>, attachments: Option<A>) -> Self {
        Self(Arc::new((bytes, attachments.filter(|value| value.counts() != AttachmentCounts::default()))))
    }

    pub fn bytes(&self) -> &[u8] {
        &self.0.0
    }

    pub fn counts(&self) -> AttachmentCounts {
        self.0.1.as_ref().map_or_else(AttachmentCounts::default, Attachments::counts)
    }
}

#[derive(Clone, Copy)]
pub struct MessageLimits {
    pub maximum_bytes: usize,
    pub surfaces: usize,
}

impl MessageLimits {
    fn accepts<A: Attachments>(&self, message: &Message<A>, surfaces: usize) -> bool {
        let counts = message.counts();
        !message.bytes().is_empty()
            && message.bytes().len() <= self.maximum_bytes
            && counts.files == 0
            && counts.surfaces <= surfaces
    }
}

pub enum Effect<A> {
    Launch(u64),
    Send(Message<A>, u64),
    Terminate(u64),
    Progress(u64, f64),
    Message(Message<A>),
    Complete(u64, Result<Message<A>, ServiceError>),
    Lost(u64),
}

pub struct Candidate<A> {
    generation: u64,
    frame_id: u64,
    request_id: u64,
    pub operation: Operation,
    pub request: Message<A>,
    pub reply: Message<A>,
}

pub struct Session<A> {
    scheduler: scheduler::Session,
    messages: Option<MessageLimits>,
    requests: HashMap<u64, (Operation, Message<A>)>,
    posts: VecDeque<Message<A>>,
    arrived: VecDeque<Message<A>>,
    decoder: Decoder<A>,
    decoding: u64,
    violations: Vec<FrameError>,
}

impl<A: Attachments + Clone> Session<A> {
    pub fn new(limits: Limits, concurrency: usize, waiting: usize, messages: Option<MessageLimits>) -> Self {
        Self {
            scheduler: scheduler::Session::new(limits, concurrency, waiting, messages.map(|limits| limits.maximum_bytes)),
            messages,
            requests: HashMap::new(),
            posts: VecDeque::new(),
            arrived: VecDeque::new(),
            decoder: Decoder::new(),
            decoding: 0,
            violations: Vec::new(),
        }
    }

    pub fn scheduler(&mut self) -> &mut scheduler::Session {
        &mut self.scheduler
    }

    pub fn violation(&self, index: u32) -> FrameError {
        self.violations[index as usize]
    }

    pub fn submit(&mut self, operation: Operation, message: Message<A>, timeout: f64, priority: Priority, now: f64) -> u64 {
        let id = self.scheduler.submit(operation, message.bytes().len(), timeout, priority, now);
        self.requests.insert(id, (operation, message));
        id
    }

    pub fn post(&mut self, message: Message<A>, lease: u64, now: f64) {
        let is_accepted = self.messages.is_some_and(|limits| limits.accepts(&message, 0));
        if self.scheduler.post(is_accepted.then(|| message.bytes().len()), lease, now) {
            self.posts.push_back(message);
        }
    }

    pub fn receive(&mut self, bytes: Vec<u8>, attachments: Option<A>, generation: u64, now: f64) {
        self.scheduler.tick(now);
        if self.scheduler.is_live(generation) {
            if self.decoding != generation {
                self.decoder = Decoder::new();
                self.decoding = generation;
            }
            self.decoder.append_message(bytes, attachments.filter(|value| value.counts() != AttachmentCounts::default()));
        }
    }

    pub fn next_candidate(&mut self, generation: u64, now: f64) -> Option<Candidate<A>> {
        while self.scheduler.is_live(generation) && self.decoding == generation {
            let frame = match self.decoder.next_frame(|header| self.scheduler.admit(header)) {
                Ok(None) => return None,
                Ok(Some(frame)) => frame,
                Err(Refusal::Frame(error) | Refusal::NotAdmitted(error)) => {
                    self.violate(error, now);
                    continue;
                }
            };
            let header = frame.header;
            let message = Message::new(frame.payload, frame.attachments);
            if header.kind == Kind::Message && !self.messages.is_some_and(|limits| limits.accepts(&message, limits.surfaces)) {
                self.violate(FrameError::UnexpectedFrame, now);
                continue;
            }
            if let Some(id) = self.scheduler.arrive(header.kind, header.request_id, header.detail, now) {
                let (operation, request) = self.requests[&id].clone();
                return Some(Candidate { generation, frame_id: header.request_id, request_id: id, operation, request, reply: message });
            }
            if header.kind == Kind::Message {
                self.arrived.push_back(message);
            }
        }
        None
    }

    fn violate(&mut self, error: FrameError, now: f64) {
        self.violations.push(error);
        self.scheduler.violate(self.violations.len() as u32 - 1, now);
    }

    pub fn settle(&mut self, candidate: Candidate<A>, is_valid: bool, now: f64) {
        let may_have_pending_send = self.scheduler.effects() != 0;
        if self.scheduler.settle(candidate.generation, candidate.frame_id, is_valid, now) {
            if !may_have_pending_send {
                self.requests.remove(&candidate.request_id);
            }
            self.arrived.push_back(candidate.reply);
        }
    }

    pub fn take_effects(&mut self) -> Vec<Effect<A>> {
        let effects = self.scheduler.drain_effects().collect::<Vec<_>>();
        effects.into_iter().filter_map(|effect| self.effect(effect)).collect()
    }

    fn effect(&mut self, effect: scheduler::Effect) -> Option<Effect<A>> {
        Some(match effect {
            scheduler::Effect::Launch(generation) => Effect::Launch(generation),
            scheduler::Effect::Send(header, id) => {
                let message = match header.kind {
                    Kind::Request => Some(self.requests[&id].1.clone()),
                    Kind::Message => self.posts.pop_front(),
                    _ => None,
                };
                let payload = message.as_ref().map_or(&[][..], Message::bytes);
                assert_eq!(payload.len(), header.payload_bytes);
                let bytes = [&encoded_head(&header, payload.len()).unwrap(), payload].concat();
                Effect::Send(Message::new(bytes, message.and_then(|message| message.0.1.clone())), header.generation)
            }
            scheduler::Effect::Terminate(generation) => Effect::Terminate(generation),
            scheduler::Effect::Progress(id, detail) => Effect::Progress(id, f64::from(detail) / 1_000_000.0),
            scheduler::Effect::Message => Effect::Message(self.arrived.pop_front().unwrap()),
            scheduler::Effect::Complete(id, result) => {
                self.requests.remove(&id);
                Effect::Complete(id, result.map(|()| self.arrived.pop_front().unwrap()))
            }
            scheduler::Effect::Lost(lease) => Effect::Lost(lease),
            scheduler::Effect::DropPosts(count) => {
                self.posts.drain(..count);
                return None;
            }
        })
    }
}
