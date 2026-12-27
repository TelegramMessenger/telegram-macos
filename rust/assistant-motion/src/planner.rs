use std::ops::Range;

pub const EXIT_RATE: f64 = 1.5;
const INTRO: i64 = 60;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Style {
    Blue,
    Clear,
    Yellow,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pose {
    Rest,
    Chat,
    Laptop,
    Detective,
}

impl Pose {
    pub fn clip(self, style: Style) -> Clip {
        let scene = match self {
            Pose::Rest | Pose::Chat => Scene::Chat,
            Pose::Laptop => Scene::Laptop,
            Pose::Detective => Scene::Detective,
        };
        Clip { style, scene }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scene {
    Chat,
    Laptop,
    Detective,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Clip {
    pub style: Style,
    pub scene: Scene,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Run {
    pub clip: Clip,
    pub range: Range<i64>,
    pub rate: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Program {
    pub runs: Vec<Run>,
    pub loop_runs: Vec<Run>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Position {
    pub clip: Clip,
    pub index: i64,
}

#[derive(Clone, Copy)]
enum Segment {
    Base,
    IntroForward,
    LoopForward,
    LoopBackward,
    Outro,
    IntroBackward,
}

struct Layout {
    loop_length: i64,
    intro_forward: Range<i64>,
    loop_forward: Range<i64>,
    loop_backward: Range<i64>,
    outro: Range<i64>,
    intro_backward: Range<i64>,
}

impl Layout {
    fn of(clip: Clip) -> Self {
        let (loop_length, outro_length) = if clip.scene == Scene::Chat { (120, 87) } else { (180, 68) };
        let intro_forward = 1..1 + INTRO;
        let loop_forward = intro_forward.end..intro_forward.end + loop_length;
        let loop_backward = loop_forward.end..loop_forward.end + loop_length - 2;
        let outro = loop_backward.end..loop_backward.end + outro_length;
        let intro_backward = outro.end..outro.end + INTRO;
        Self { loop_length, intro_forward, loop_forward, loop_backward, outro, intro_backward }
    }

    fn locate(&self, index: i64) -> (Segment, i64) {
        let segments = [
            (Segment::IntroForward, &self.intro_forward),
            (Segment::LoopForward, &self.loop_forward),
            (Segment::LoopBackward, &self.loop_backward),
            (Segment::Outro, &self.outro),
            (Segment::IntroBackward, &self.intro_backward),
        ];
        for (segment, range) in segments {
            if range.contains(&index) {
                return (segment, index - range.start);
            }
        }
        (Segment::Base, 0)
    }
}

pub fn frame_count(clip: Clip) -> i64 {
    Layout::of(clip).intro_backward.end
}

pub fn sample(clip: Clip, index: i64) -> i64 {
    let layout = Layout::of(clip);
    let n = layout.loop_length;
    match layout.locate(index) {
        (Segment::Base, _) => 0,
        (Segment::IntroForward, offset) => 28 + offset,
        (Segment::LoopForward, offset) => 88 + offset,
        (Segment::LoopBackward, offset) => 88 + n - 2 - offset,
        (Segment::Outro, offset) => 88 + n + offset,
        (Segment::IntroBackward, offset) => 87 - offset,
    }
}

fn push(runs: &mut Vec<Run>, clip: Clip, range: &Range<i64>, offset: i64, rate: f64) {
    let start = range.start + offset;
    if start < range.end {
        runs.push(Run { clip, range: start..range.end, rate });
    }
}

pub fn loop_runs(clip: Clip) -> Vec<Run> {
    let layout = Layout::of(clip);
    let mut runs = Vec::with_capacity(2);
    push(&mut runs, clip, &layout.loop_forward, 0, 1.0);
    push(&mut runs, clip, &layout.loop_backward, 0, 1.0);
    runs
}

fn frames(runs: &[Run]) -> i64 {
    runs.iter().map(|run| run.range.end - run.range.start).sum()
}

pub fn exit(position: Position, rate: f64) -> Vec<Run> {
    let clip = position.clip;
    let layout = Layout::of(clip);
    let n = layout.loop_length;
    let mut runs = Vec::with_capacity(3);
    let (segment, offset) = layout.locate(position.index);
    match segment {
        Segment::Base => {}
        Segment::IntroForward => push(&mut runs, clip, &layout.intro_backward, INTRO - offset, rate),
        Segment::IntroBackward => push(&mut runs, clip, &layout.intro_backward, offset + 1, rate),
        Segment::Outro => push(&mut runs, clip, &layout.outro, offset + 1, rate),
        Segment::LoopForward | Segment::LoopBackward => {
            let advancing = matches!(segment, Segment::LoopForward);
            let index = if advancing { offset } else { n - 2 - offset };
            push(&mut runs, clip, &layout.loop_forward, index + 1, rate);
            push(&mut runs, clip, &layout.outro, 0, rate);
            if index < n - 1 {
                let next_reverse = if advancing { n - 1 - offset } else { offset + 1 };
                let mut backward = Vec::with_capacity(3);
                push(&mut backward, clip, &layout.loop_backward, next_reverse, rate);
                push(&mut backward, clip, &layout.intro_backward, 0, rate);
                let difference = frames(&runs) - frames(&backward);
                if !(difference < 0 || (difference == 0 && advancing)) {
                    return backward;
                }
            }
        }
    }
    runs
}

pub fn program(position: Option<Position>, style: Style, pose: Pose) -> Program {
    let target = pose.clip(style);
    let layout = Layout::of(target);
    let loops = pose != Pose::Rest;
    let finished = |runs| Program { runs, loop_runs: if loops { loop_runs(target) } else { Vec::new() } };
    let mut runs = Vec::with_capacity(3);
    let Some(position) = position else {
        push(&mut runs, target, &(0..1), 0, 1.0);
        if loops {
            push(&mut runs, target, &layout.intro_forward, 0, 1.0);
        }
        return finished(runs);
    };
    if position.clip == target && loops {
        let (segment, offset) = layout.locate(position.index);
        match segment {
            Segment::Base => push(&mut runs, target, &layout.intro_forward, 0, 1.0),
            Segment::IntroForward => push(&mut runs, target, &layout.intro_forward, offset + 1, 1.0),
            Segment::IntroBackward => push(&mut runs, target, &layout.intro_forward, INTRO - offset, 1.0),
            Segment::LoopForward => {
                push(&mut runs, target, &layout.loop_forward, offset + 1, 1.0);
                push(&mut runs, target, &layout.loop_backward, 0, 1.0);
            }
            Segment::LoopBackward => push(&mut runs, target, &layout.loop_backward, offset + 1, 1.0),
            Segment::Outro => {
                push(&mut runs, target, &layout.outro, offset + 1, 1.0);
                push(&mut runs, target, &layout.intro_forward, 0, 1.0);
            }
        }
        return finished(runs);
    }
    let mut runs = exit(position, EXIT_RATE);
    if loops {
        push(&mut runs, target, &layout.intro_forward, 0, 1.0);
    } else if position.clip != target {
        push(&mut runs, target, &(0..1), 0, 1.0);
    }
    finished(runs)
}
