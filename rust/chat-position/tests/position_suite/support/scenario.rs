use std::collections::BTreeMap;
use std::ops::Range;

use telegram_chat_position::*;

use super::world::World;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SimInput {
    Wheel(isize),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RowRef {
    R(usize),
    Key(i64),
    Newest,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum OpeningSpec {
    Newest,
    Unread(usize),
    Saved(usize, f64),
    Focus(usize, Option<FocusRect>),
    AnchorOnly(usize),
    Oldest,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct JumpSpec {
    pub placement: JumpPlacement,
    pub rect: Option<FocusRect>,
    pub animated: bool,
    pub highlight: Option<HighlightKind>,
    pub skips_when_fully_visible: bool,
}

impl Default for JumpSpec {
    fn default() -> Self {
        Self {
            placement: JumpPlacement::Center,
            rect: None,
            animated: true,
            highlight: Some(HighlightKind::Message),
            skips_when_fully_visible: true,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InsertSpec {
    Before(RowRef),
    After(RowRef),
}

pub fn reference_index(point: InsertPoint, range: Range<usize>, mut index_of: impl FnMut(RowKey) -> Option<usize>) -> usize {
    match point {
        InsertPoint::Start => range.start,
        InsertPoint::End => range.end,
        InsertPoint::Index(i) => {
            let v = (range.start as isize).saturating_add(i);
            v.max(range.start as isize).min(range.end as isize) as usize
        }
        InsertPoint::After(key) => index_of(key).map(|i| i + 1).unwrap_or(range.end),
        InsertPoint::Before(key) => index_of(key).unwrap_or(range.start),
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum LocationSpec {
    End,
    Start,
    At(f64),
    Whole,
}

#[derive(Clone, Debug, PartialEq)]
pub enum RowSelection {
    All,
    Rows(Vec<RowRef>),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ScenarioStart {
    Open(OpeningSpec),
    Reading(usize, f64),
    Pinned,
    Held(usize, JumpPlacement),
}

#[derive(Clone, Debug, PartialEq)]
pub enum ScenarioEvent {
    Insert { count: usize, height_pt: f64, at: InsertSpec },
    Incoming { height_pt: f64 },
    Delete(Vec<RowRef>),
    Grow { target: RowRef, by_pt: f64, at: LocationSpec, by_user: bool },
    SetHeight { target: RowRef, pt: f64, at: LocationSpec },
    Rename { target: RowRef, to_key: i64 },
    Regroup { members: Vec<RowRef>, into_key: i64, height_pt: f64 },
    Move { target: RowRef, to: InsertSpec },
    ReplaceWindow(Range<usize>),
    Reflow { rows: RowSelection, factor: f64 },
    Jump(RowRef, JumpSpec),
    JumpUnloaded(isize, JumpSpec),
    GoDown,
    ToNewest,
    ToOldest,
    Reselect,
    Hide,
    Show,
    ReSetLocation,
    KeepInPlace(RowRef),
    PromptHold(RowRef, f64),
    Input(SimInput),
    Insets { top_pt: Option<f64>, bottom_pt: Option<f64>, curve: Option<MotionCurve> },
    Viewport(f64),
    Scale(i64),
}

#[derive(Clone, Debug)]
pub struct Scenario {
    pub name: String,
    pub world: World,
    pub start: ScenarioStart,
    pub events: BTreeMap<usize, Vec<ScenarioEvent>>,
    pub frames: usize,
    pub coalesces_per_frame: bool,
}

impl Scenario {
    pub fn new(name: impl Into<String>, start: ScenarioStart, frames: usize) -> Self {
        Self {
            name: name.into(),
            world: World::w300(None, None),
            start,
            events: BTreeMap::new(),
            frames,
            coalesces_per_frame: true,
        }
    }

    pub fn with_world(mut self, world: World) -> Self {
        self.world = world;
        self
    }

    pub fn at(mut self, frame: usize, event: ScenarioEvent) -> Self {
        self.events.entry(frame).or_default().push(event);
        self.frames = self.frames.max(frame + 1);
        self
    }

    pub fn at_many(mut self, frame: usize, events: Vec<ScenarioEvent>) -> Self {
        self.events.entry(frame).or_default().extend(events);
        self.frames = self.frames.max(frame + 1);
        self
    }

    pub fn run_frames(mut self, frames: usize) -> Self {
        self.frames = frames;
        self
    }
}
