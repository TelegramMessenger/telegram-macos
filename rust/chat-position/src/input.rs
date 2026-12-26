#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum UserInputKind {
    Trackpad = 0,
    Momentum = 1,
    Wheel = 2,
    Keyboard = 3,
    Scroller = 4,
    Accessibility = 5,
    SelectionAutoscroll = 6,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum InputPhase {
    Idle,
    Tracking(UserInputKind),
}
