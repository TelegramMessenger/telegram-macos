#[derive(Default)]
pub struct Once {
    finished: bool,
}

impl Once {
    pub fn take(&mut self) -> bool {
        !std::mem::replace(&mut self.finished, true)
    }

    pub fn dismiss(&mut self) -> &'static [Action] {
        if self.take() { &[Action::Close] } else { &[] }
    }

    pub fn reject_and_close(&mut self) -> &'static [Action] {
        if self.take() { &[Action::Cancel, Action::Close] } else { &[Action::Close] }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Action {
    StartProcessing,
    Approve,
    Finish,
    Close,
    Connected,
    StopProcessing,
    Failure,
    Cancel,
}

pub fn begin(processing: bool) -> &'static [Action] {
    if processing { &[] } else { &[Action::StartProcessing, Action::Approve] }
}

pub enum Outcome {
    Success,
    Cancelled,
    Failed,
}

pub fn complete(outcome: Outcome, requires_authorization: bool) -> &'static [Action] {
    use Action::*;
    match outcome {
        Outcome::Success if requires_authorization => &[Finish, Close],
        Outcome::Success => &[Finish, Close, Connected],
        Outcome::Cancelled => &[StopProcessing],
        Outcome::Failed => &[StopProcessing, Failure],
    }
}

#[derive(Default)]
pub struct InputGate {
    pub accepts_input_after: f64,
}

impl InputGate {
    pub fn appear(&mut self, now: f64, delay: f64) {
        self.accepts_input_after = now + if delay >= 0.0 { delay } else { 0.0 };
    }

    pub fn allows(&self, now: f64) -> bool {
        now >= self.accepts_input_after
    }
}
