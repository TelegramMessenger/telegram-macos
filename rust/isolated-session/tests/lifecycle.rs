use std::sync::{Arc, Weak};
use telegram_isolated_frame::{Frame, Header, Kind};
use telegram_isolated_session::{Limits, Operation, Priority, ServiceError};

#[allow(dead_code)]
mod framed;
use framed::{AttachmentCounts, Attachments, Effect, Message, MessageLimits, Session};

const ECHO: Operation = Operation { id: 1, maximum_reply_bytes: 4096, time_limit: 2.0, lane: None, reports_progress: false };

#[derive(Clone)]
struct FileOwner(Arc<()>);

impl Attachments for FileOwner {
    fn counts(&self) -> AttachmentCounts {
        assert!(Arc::strong_count(&self.0) > 0);
        AttachmentCounts { files: 1, surfaces: 0 }
    }
}

fn file_owner() -> (Weak<()>, FileOwner) {
    let owner = Arc::new(());
    (Arc::downgrade(&owner), FileOwner(owner))
}

fn wire(kind: Kind, generation: u64, request_id: u64, payload: &[u8]) -> Vec<u8> {
    let operation = if request_id != 0 { ECHO.id } else { 0 };
    Frame::<()>::new(Header { kind, generation, request_id, operation, detail: 0, payload_bytes: payload.len() }, payload.to_vec()).encoded().unwrap()
}

fn ready<A: Attachments + Clone>(session: &mut Session<A>, generation: u64, now: f64) {
    session.receive(wire(Kind::Ready, generation, 0, &[]), None, generation, now);
    assert!(session.next_candidate(generation, now).is_none());
    assert!(session.scheduler().is_ready());
}

fn pending<A: Attachments + Clone>(session: &mut Session<A>, timeout: f64, now: f64, attachments: Option<A>) -> u64 {
    session.submit(ECHO, Message::new(vec![b'a'], attachments), timeout, Priority::User, now)
}

#[test]
fn opaque_attachments_live_for_wire_and_candidate_owners_only() {
    let mut session = Session::new(Limits::default(), 1, 0, None);
    let (request, request_owner) = file_owner();
    let (reply, reply_owner) = file_owner();
    let id = pending(&mut session, f64::INFINITY, 0.0, Some(request_owner));
    ready(&mut session, 1, 0.0);
    let outgoing = session.take_effects();
    let Some(Effect::Send(message, 1)) = outgoing.last() else { panic!("missing request") };
    assert_eq!(message.counts(), AttachmentCounts { files: 1, surfaces: 0 });
    assert!(request.upgrade().is_some());
    session.receive(wire(Kind::Reply, 1, 1, b"a"), Some(reply_owner), 1, 0.0);
    let candidate = session.next_candidate(1, 0.0).unwrap();
    assert_eq!(candidate.operation.id, ECHO.id);
    assert_eq!(candidate.request.counts().files, 1);
    assert_eq!(candidate.reply.counts().files, 1);
    assert!(reply.upgrade().is_some());
    session.settle(candidate, true, 0.0);
    assert!(request.upgrade().is_some());
    drop(outgoing);
    assert!(request.upgrade().is_none());
    let completion = session.take_effects();
    assert!(matches!(completion.as_slice(), [Effect::Complete(done, Ok(message))]
        if *done == id && message.counts().files == 1));
    assert!(reply.upgrade().is_some());
    drop(completion);
    assert!(reply.upgrade().is_none());
}

#[test]
fn old_candidate_does_not_settle_current_generation() {
    let mut session = Session::<()>::new(Limits::default(), 1, 0, None);
    let first = pending(&mut session, 30.0, 0.0, None);
    ready(&mut session, 1, 0.0);
    session.receive(wire(Kind::Reply, 1, 1, b"a"), None, 1, 0.0);
    let candidate = session.next_candidate(1, 0.0).unwrap();
    session.take_effects();
    let second = pending(&mut session, 30.0, 0.5, None);
    session.scheduler().disconnect(1, &[1], 0.5);
    assert!(matches!(session.take_effects().first(), Some(Effect::Complete(done, Err(ServiceError::Crashed))) if *done == first));
    ready(&mut session, 2, 0.5);
    session.take_effects();
    session.settle(candidate, false, 0.5);
    assert!(session.take_effects().is_empty());
    assert_eq!(session.scheduler().usage(), (1, 1));
    session.receive(wire(Kind::Reply, 2, 2, b"a"), None, 2, 0.5);
    let answer = session.next_candidate(2, 0.5).unwrap();
    session.settle(answer, true, 0.5);
    assert!(matches!(session.take_effects().as_slice(), [Effect::Complete(done, Ok(_))] if *done == second));
}

#[test]
fn validated_reply_does_not_resurrect_request_cancelled_during_host_validation() {
    let mut session = Session::<()>::new(Limits::default(), 1, 0, None);
    let id = pending(&mut session, 30.0, 0.0, None);
    ready(&mut session, 1, 0.0);
    session.take_effects();
    session.receive(wire(Kind::Reply, 1, 1, b"a"), None, 1, 0.0);
    let candidate = session.next_candidate(1, 0.0).unwrap();
    session.scheduler().cancel(id, false, 0.01);
    let after_cancel = session.take_effects();
    assert!(matches!(after_cancel.as_slice(), [Effect::Complete(done, Err(ServiceError::Cancelled)), Effect::Send(_, 1)] if *done == id));
    session.settle(candidate, true, 0.02);
    assert!(session.take_effects().is_empty());
    assert_eq!(session.scheduler().usage(), (0, 0));
    assert!(session.scheduler().is_ready());
}

#[test]
fn paused_requests_obey_failed_start_and_loss_budgets() {
    let limits = Limits { maximum_failed_starts: 10, maximum_losses_per_minute: Some(2), startup_time: 2.0, ..Limits::default() };
    let mut session = Session::<()>::new(limits, 1, 0, None);
    pending(&mut session, 30.0, 0.0, None);
    session.scheduler().disconnect(1, &[], 0.5);
    pending(&mut session, 30.0, 1.0, None);
    session.scheduler().disconnect(2, &[], 1.5);
    session.take_effects();
    pending(&mut session, 200.0, 2.0, None);
    assert_eq!(session.scheduler().generation(), 2);
    assert_eq!(session.scheduler().next_wake(), Some(32.0));
    session.scheduler().tick(32.0);
    assert!(matches!(session.take_effects().as_slice(), [Effect::Complete(_, Err(ServiceError::DeadlineExceeded))]));
    pending(&mut session, 30.0, 60.49, None);
    assert!(session.take_effects().is_empty());
    session.scheduler().tick(60.5);
    assert_eq!(session.scheduler().generation(), 3);
    assert!(matches!(session.take_effects().as_slice(), [Effect::Launch(3), Effect::Send(_, 3)]));
}

#[test]
fn zero_or_nan_timeout_refuses_without_launch() {
    let mut session = Session::<()>::new(Limits::default(), 1, 0, None);
    for (index, time) in [f64::NAN, 0.0, f64::NEG_INFINITY].into_iter().enumerate() {
        let id = pending(&mut session, time, 0.0, None);
        assert_eq!(id, index as u64 + 1);
        assert!(matches!(session.take_effects().as_slice(), [Effect::Complete(done, Err(ServiceError::DeadlineExceeded))] if *done == id));
        assert_eq!(session.scheduler().generation(), 0);
    }
}

#[test]
fn actual_helper_concurrency_ceiling_is_preserved() {
    let mut session = Session::<()>::new(Limits::default(), usize::MAX, usize::MAX, None);
    for _ in 0..32 { pending(&mut session, 30.0, 0.0, None); }
    ready(&mut session, 1, 0.0);
    assert_eq!(session.take_effects().iter().filter(|effect| matches!(effect, Effect::Send(_, 1))).count(), 17);
    assert_eq!(session.scheduler().usage(), (32, 32));
    let mut session = Session::<()>::new(Limits::default(), 0, usize::MAX, None);
    for _ in 0..32 { pending(&mut session, 30.0, 0.0, None); }
    ready(&mut session, 1, 0.0);
    assert_eq!(session.take_effects().iter().filter(|effect| matches!(effect, Effect::Send(_, 1))).count(), 17);
}

#[test]
fn malformed_direct_ingress_cannot_encode_outside_protocol_limit() {
    let limits = Limits { maximum_bytes: usize::MAX, ..Limits::default() };
    let mut session = Session::<()>::new(limits, 1, 0, Some(MessageLimits { maximum_bytes: usize::MAX, surfaces: 0 }));
    let invalid = Operation { id: 0, ..ECHO };
    let id = session.submit(invalid, Message::new(vec![b'a'], None), 10.0, Priority::User, 0.0);
    assert!(matches!(session.take_effects().as_slice(), [Effect::Complete(done, Err(ServiceError::InvalidRequest))] if *done == id));
    let too_large = telegram_isolated_frame::MAXIMUM_PAYLOAD_BYTES + 1;
    let message = Message::new(vec![0; too_large], None);
    let id = session.submit(ECHO, message.clone(), 10.0, Priority::User, 0.0);
    assert!(matches!(session.take_effects().as_slice(), [Effect::Complete(done, Err(ServiceError::InvalidRequest))] if *done == id));
    let lease = session.scheduler().lease(0.0);
    session.post(message, lease, 0.0);
    assert!(session.take_effects().is_empty());
    assert_eq!(session.scheduler().generation(), 0);
}

#[test]
fn settlement_releases_the_request_by_id_and_preserves_an_undrained_send() {
    for drain_send in [true, false] {
        let mut session = Session::new(Limits::default(), 1, 0, None);
        let lease = session.scheduler().lease(0.0);
        let (owner, file) = file_owner();
        let id = pending(&mut session, 30.0, 0.0, Some(file));
        assert_ne!(id, 1);
        ready(&mut session, 1, 0.0);
        if drain_send {
            drop(session.take_effects());
        }
        session.receive(wire(Kind::Reply, 1, 1, b"a"), None, 1, 0.0);
        let answer = session.next_candidate(1, 0.0).unwrap();
        session.settle(answer, true, 0.0);
        assert_eq!(owner.upgrade().is_none(), drain_send);
        let effects = session.take_effects();
        assert!(matches!(effects.last(), Some(Effect::Complete(done, Ok(_))) if *done == id));
        if !drain_send {
            assert!(effects.iter().any(|effect| matches!(effect, Effect::Send(message, 1) if message.counts().files == 1)));
        }
        drop(effects);
        assert!(owner.upgrade().is_none());
        session.scheduler().release(lease, 0.0);
    }
}
