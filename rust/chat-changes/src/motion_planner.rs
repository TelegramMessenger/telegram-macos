use std::collections::{HashMap, HashSet};
use std::hash::Hash;

use crate::event::{HistoryChangeEvent, HistoryChangeLocation, HistoryChanges};
use crate::row::{HistoryChangeViewport, HistoryRowDirection};

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryMotionStyle {
    None = 0,
    Follow = 1,
    SlideFromBelow = 2,
    RiseFromComposer = 3,
    FadeIn = 4,
    Collapse = 5,
    ResizeInPlace = 6,
    Crossfade = 7,
    Counter = 8,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct HistoryMotionPolicy<ID> {
    pub event: HistoryChangeEvent<ID>,
    pub style: HistoryMotionStyle,
}

impl<ID> HistoryMotionPolicy<ID> {
    #[inline]
    pub const fn new(event: HistoryChangeEvent<ID>, style: HistoryMotionStyle) -> Self {
        Self { event, style }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum HistoryEnter {
    Slide(f64),
    Rise(f64),
    Fade,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryMotionSuppression {
    None = 0,
    Opening = 1,
    Hidden = 2,
    ReducedMotion = 3,
    Reflow = 4,
    Navigation = 5,
}

pub struct HistoryMotionContext<FVis, FH> {
    pub suppression: HistoryMotionSuppression,
    pub engine_follows: bool,
    pub animates_changes: bool,
    pub composer_gap: f64,
    pub visible_after: FVis,
    pub height: FH,
}

impl<FVis, FH> HistoryMotionContext<FVis, FH> {
    #[inline]
    pub const fn new(
        suppression: HistoryMotionSuppression,
        engine_follows: bool,
        animates_changes: bool,
        composer_gap: f64,
        visible_after: FVis,
        height: FH,
    ) -> Self {
        Self { suppression, engine_follows, animates_changes, composer_gap, visible_after, height }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HistoryMotionPlan<ID: Hash + Eq> {
    pub slides: bool,
    pub resizes: bool,
    pub follows: bool,
    pub enter: HashMap<ID, HistoryEnter>,
    pub exit: HashSet<ID>,
    pub reshaped: HashSet<ID>,
    pub hidden_arrivals: Vec<ID>,
    pub policies: Vec<HistoryMotionPolicy<ID>>,
}

impl<ID: Hash + Eq> Default for HistoryMotionPlan<ID> {
    fn default() -> Self {
        Self::new()
    }
}

impl<ID: Hash + Eq> HistoryMotionPlan<ID> {
    #[inline]
    pub fn new() -> Self {
        Self {
            slides: false,
            resizes: false,
            follows: false,
            enter: HashMap::new(),
            exit: HashSet::new(),
            reshaped: HashSet::new(),
            hidden_arrivals: Vec::new(),
            policies: Vec::new(),
        }
    }
}

pub struct HistoryMotionPlanner;

impl HistoryMotionPlanner {
    pub fn plan<ID, FVis, FH>(
        changes: &HistoryChanges<ID>,
        viewport: &HistoryChangeViewport<ID>,
        context: &HistoryMotionContext<FVis, FH>,
    ) -> HistoryMotionPlan<ID>
    where
        ID: Hash + Eq + Clone,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        Self::build::<true, _, _, _>(changes, viewport, context)
    }

    pub fn presentation<ID, FVis, FH>(
        changes: &HistoryChanges<ID>,
        viewport: &HistoryChangeViewport<ID>,
        context: &HistoryMotionContext<FVis, FH>,
        ghosts: &HashSet<ID>,
        maximum_travel: f64,
        animated_replacement: bool,
    ) -> HistoryMotionPlan<ID>
    where
        ID: Hash + Eq + Clone,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        if context.suppression != HistoryMotionSuppression::None {
            return HistoryMotionPlan::new();
        }
        let mut plan = Self::build::<false, _, _, _>(changes, viewport, context);
        plan.resizes &= animated_replacement;
        plan.exit.retain(|id| ghosts.contains(id));
        for enter in plan.enter.values_mut() {
            if let HistoryEnter::Slide(distance) | HistoryEnter::Rise(distance) = enter {
                if maximum_travel < *distance {
                    *distance = maximum_travel;
                }
            }
        }
        plan
    }

    fn build<const DETAILS: bool, ID, FVis, FH>(
        changes: &HistoryChanges<ID>,
        viewport: &HistoryChangeViewport<ID>,
        context: &HistoryMotionContext<FVis, FH>,
    ) -> HistoryMotionPlan<ID>
    where
        ID: Hash + Eq + Clone,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        let mut plan = HistoryMotionPlan::new();
        if DETAILS {
            plan.policies.reserve(changes.events.len());
        }
        for event in &changes.events {
            let style = Self::style(event, viewport, context);
            if DETAILS {
                plan.policies.push(HistoryMotionPolicy::new(event.clone(), style));
            }
            Self::apply::<DETAILS, _, _, _>(style, event, &mut plan, context, &changes.events);
        }
        plan
    }

    fn style<ID, FVis, FH>(
        event: &HistoryChangeEvent<ID>,
        viewport: &HistoryChangeViewport<ID>,
        context: &HistoryMotionContext<FVis, FH>,
    ) -> HistoryMotionStyle
    where
        ID: Hash + Eq,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        if context.suppression != HistoryMotionSuppression::None {
            if context.suppression == HistoryMotionSuppression::Navigation {
                if let HistoryChangeEvent::AppendedAtBottom(ids, _) = event {
                    if !ids.iter().any(|id| (context.visible_after)(id)) {
                        return HistoryMotionStyle::Counter;
                    }
                }
            }
            return HistoryMotionStyle::None;
        }
        match event {
            HistoryChangeEvent::AppendedAtBottom(ids, direction) => {
                Self::arrival_style(ids, *direction == HistoryRowDirection::Outgoing, viewport, context)
            }
            HistoryChangeEvent::OwnSendStarted(ids) => Self::arrival_style(ids, true, viewport, context),
            HistoryChangeEvent::OwnSendCompleted(_)
            | HistoryChangeEvent::OwnSendFailed(_)
            | HistoryChangeEvent::AttributesChanged(_, _)
            | HistoryChangeEvent::InsertedAbove(_)
            | HistoryChangeEvent::InsertedBelow(_)
            | HistoryChangeEvent::WindowReplaced { .. } => HistoryMotionStyle::None,
            _ if !context.animates_changes => HistoryMotionStyle::None,
            HistoryChangeEvent::Inserted(ids, location) => {
                if *location == HistoryChangeLocation::Visible || ids.iter().any(|id| (context.visible_after)(id)) {
                    HistoryMotionStyle::FadeIn
                } else {
                    HistoryMotionStyle::None
                }
            }
            HistoryChangeEvent::Deleted(_, location) => {
                if *location == HistoryChangeLocation::Visible {
                    HistoryMotionStyle::Collapse
                } else {
                    HistoryMotionStyle::None
                }
            }
            HistoryChangeEvent::Edited(id, location) | HistoryChangeEvent::Resized(id, location) => {
                if *location == HistoryChangeLocation::Visible || (context.visible_after)(id) {
                    HistoryMotionStyle::ResizeInPlace
                } else {
                    HistoryMotionStyle::None
                }
            }
            HistoryChangeEvent::Regrouped { removed, inserted, location } => {
                if removed.is_empty() && inserted.len() == 1 && *location == HistoryChangeLocation::Visible {
                    return HistoryMotionStyle::ResizeInPlace;
                }
                if *location == HistoryChangeLocation::Visible || inserted.iter().any(|id| (context.visible_after)(id))
                {
                    HistoryMotionStyle::Crossfade
                } else {
                    HistoryMotionStyle::None
                }
            }
            HistoryChangeEvent::Replaced { new, location, .. } => {
                if *location == HistoryChangeLocation::Visible || (context.visible_after)(new) {
                    HistoryMotionStyle::Crossfade
                } else {
                    HistoryMotionStyle::None
                }
            }
            HistoryChangeEvent::DateHeaderChanged { removed, inserted } => {
                let shown = inserted.iter().any(|id| (context.visible_after)(id))
                    || removed.iter().any(|id| viewport.visible.contains(id));
                if shown { HistoryMotionStyle::FadeIn } else { HistoryMotionStyle::None }
            }
            HistoryChangeEvent::Moved(ids) => {
                if ids.iter().any(|id| (context.visible_after)(id))
                    || ids.iter().any(|id| viewport.visible.contains(id))
                {
                    HistoryMotionStyle::ResizeInPlace
                } else {
                    HistoryMotionStyle::None
                }
            }
        }
    }

    fn arrival_style<ID, FVis, FH>(
        ids: &[ID],
        outgoing: bool,
        viewport: &HistoryChangeViewport<ID>,
        context: &HistoryMotionContext<FVis, FH>,
    ) -> HistoryMotionStyle
    where
        ID: Hash + Eq,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        if context.engine_follows {
            return HistoryMotionStyle::Follow;
        }
        let shown = ids.iter().any(|id| (context.visible_after)(id));
        if !shown {
            return HistoryMotionStyle::Counter;
        }
        if !viewport.following {
            return HistoryMotionStyle::FadeIn;
        }
        if outgoing { HistoryMotionStyle::RiseFromComposer } else { HistoryMotionStyle::SlideFromBelow }
    }

    fn apply<const DETAILS: bool, ID, FVis, FH>(
        style: HistoryMotionStyle,
        event: &HistoryChangeEvent<ID>,
        plan: &mut HistoryMotionPlan<ID>,
        context: &HistoryMotionContext<FVis, FH>,
        events: &[HistoryChangeEvent<ID>],
    ) where
        ID: Hash + Eq + Clone,
        FVis: Fn(&ID) -> bool,
        FH: Fn(&ID) -> f64,
    {
        match style {
            HistoryMotionStyle::None => return,
            HistoryMotionStyle::Counter => {
                if DETAILS {
                    plan.hidden_arrivals.extend(Self::ids(event));
                }
                return;
            }
            HistoryMotionStyle::Follow => {
                plan.follows = true;
                for id in Self::ids(event) {
                    plan.enter.insert(id, HistoryEnter::Fade);
                }
            }
            HistoryMotionStyle::SlideFromBelow | HistoryMotionStyle::RiseFromComposer => {
                let ids = Self::ids(event);
                let distance = ids.iter().fold(0.0_f64, |acc, id| acc + (context.height)(id));
                let enter = if style == HistoryMotionStyle::RiseFromComposer {
                    HistoryEnter::Rise(distance + context.composer_gap)
                } else {
                    HistoryEnter::Slide(distance)
                };
                for id in ids {
                    plan.enter.insert(id, enter);
                }
            }
            HistoryMotionStyle::FadeIn => {
                if let HistoryChangeEvent::DateHeaderChanged { removed, .. } = event {
                    plan.exit.extend(removed.iter().cloned());
                }
                for id in Self::ids(event) {
                    if (context.visible_after)(&id) {
                        plan.enter.entry(id).or_insert(HistoryEnter::Fade);
                    }
                }
            }
            HistoryMotionStyle::Collapse => {
                plan.exit.extend(Self::ids(event));
            }
            HistoryMotionStyle::ResizeInPlace if !DETAILS => plan.resizes = true,
            HistoryMotionStyle::ResizeInPlace => {
                if !plan.resizes && plan.policies.len() < events.len() {
                    let following_resizes = events[plan.policies.len()..]
                        .iter()
                        .take_while(|next| {
                            matches!(
                                next,
                                HistoryChangeEvent::Edited(_, HistoryChangeLocation::Visible)
                                    | HistoryChangeEvent::Resized(_, HistoryChangeLocation::Visible)
                            )
                        })
                        .count();
                    if following_resizes > 0 {
                        plan.reshaped.reserve(1 + following_resizes);
                    }
                }
                plan.resizes = true;
                match event {
                    HistoryChangeEvent::Edited(id, _) | HistoryChangeEvent::Resized(id, _) => {
                        plan.reshaped.insert(id.clone());
                    }
                    _ => {
                        plan.reshaped.extend(Self::ids(event));
                    }
                }
            }
            HistoryMotionStyle::Crossfade => {
                plan.resizes = true;
                if let HistoryChangeEvent::Replaced { old, new, .. } = event {
                    plan.exit.insert(old.clone());
                    plan.enter.insert(new.clone(), HistoryEnter::Fade);
                } else if let HistoryChangeEvent::Regrouped { removed, inserted, .. } = event {
                    plan.exit.extend(removed.iter().cloned());
                    for id in inserted {
                        if (context.visible_after)(id) {
                            plan.enter.insert(id.clone(), HistoryEnter::Fade);
                        }
                    }
                }
            }
        }
        plan.slides = true;
    }

    pub fn ids<ID: Clone>(event: &HistoryChangeEvent<ID>) -> Vec<ID> {
        match event {
            HistoryChangeEvent::AppendedAtBottom(ids, _)
            | HistoryChangeEvent::OwnSendStarted(ids)
            | HistoryChangeEvent::OwnSendCompleted(ids)
            | HistoryChangeEvent::OwnSendFailed(ids)
            | HistoryChangeEvent::InsertedAbove(ids)
            | HistoryChangeEvent::InsertedBelow(ids)
            | HistoryChangeEvent::Inserted(ids, _)
            | HistoryChangeEvent::Deleted(ids, _)
            | HistoryChangeEvent::Moved(ids) => ids.clone(),
            HistoryChangeEvent::Edited(id, _)
            | HistoryChangeEvent::Resized(id, _)
            | HistoryChangeEvent::AttributesChanged(id, _) => vec![id.clone()],
            HistoryChangeEvent::Regrouped { removed, inserted, .. }
            | HistoryChangeEvent::DateHeaderChanged { removed, inserted } => {
                let mut out = Vec::with_capacity(removed.len() + inserted.len());
                out.extend(removed.iter().cloned());
                out.extend(inserted.iter().cloned());
                out
            }
            HistoryChangeEvent::Replaced { old, new, .. } => vec![old.clone(), new.clone()],
            HistoryChangeEvent::WindowReplaced { .. } => Vec::new(),
        }
    }
}
