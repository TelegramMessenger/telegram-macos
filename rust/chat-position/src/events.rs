use crate::configuration::MotionPolicy;
use crate::input::UserInputKind;
use crate::intent::IntentId;
use crate::timers::TimerRequest;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PageDirection {
    Older = 0,
    Newer = 1,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum PositionEvent {
    InputBegan(UserInputKind),
    InputStep { kind: UserInputKind, settle_after: f64 },
    InputEnded(UserInputKind),
    Frame,
    NavigationMotionEnded(IntentId),
    Timer(TimerRequest),
    Visibility(bool),
    PageFailed(PageDirection),
    MotionPolicy(MotionPolicy),
}
