#![forbid(unsafe_code)]

mod percent;

pub use percent::{nice_percent, nice_percent_i64};
use std::collections::{HashMap, HashSet};

pub struct Voter<'a> {
    pub id: &'a [u8],
    pub selected: bool,
    pub count: Option<i32>,
    pub correct: bool,
}

pub struct Poll<'a> {
    pub id: i64,
    pub options: &'a [&'a [u8]],
    pub voters: &'a [Voter<'a>],
    pub total_voters: Option<i32>,
    pub deadline_timeout: Option<i32>,
    pub is_quiz: bool,
    pub is_multiple: bool,
    pub is_closed: bool,
    pub is_public: bool,
    pub hides_results_until_close: bool,
    pub shuffles_answers: bool,
    pub takes_open_answers: bool,
    pub is_from_the_cloud: bool,
}

#[derive(Default)]
pub struct Vote<'a> {
    pub picked: &'a [&'a [u8]],
    pub is_sending: bool,
    pub is_pending: bool,
    pub is_bot_quiz: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mark {
    Chosen,
    Correct,
    Incorrect,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Answer {
    pub option: usize,
    pub voter: Option<usize>,
    pub percent: Option<i64>,
    pub share: Option<f32>,
    pub vote_count: i32,
    pub is_selected: bool,
    pub is_correct: Option<bool>,
    pub is_picked: bool,
}

impl Answer {
    pub fn mark(&self) -> Option<Mark> {
        match self.is_correct {
            Some(true) => Some(Mark::Correct),
            _ if !self.is_selected => None,
            Some(false) => Some(Mark::Incorrect),
            None => Some(Mark::Chosen),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Tap<'a> {
    None,
    Pick(Vec<&'a [u8]>),
    Send(Vec<&'a [u8]>),
    Wait,
    Results(Option<&'a [u8]>),
}

pub struct Rules<'a> {
    poll: &'a Poll<'a>,
    vote: &'a Vote<'a>,
    pub answers: Vec<Answer>,
    pub is_voted: bool,
}

impl<'a> Rules<'a> {
    pub fn new(poll: &'a Poll<'a>, vote: &'a Vote<'a>) -> Self {
        const LINEAR_LIMIT: usize = 10;

        let is_voted = poll.voters.iter().any(|voter| voter.selected);
        let hidden = poll.hides_results_until_close && !poll.is_closed;
        let show_results = !hidden && (is_voted || poll.is_closed) && poll.total_voters.is_some();
        let show_empty = !hidden && (poll.is_closed || is_voted && poll.total_voters.unwrap_or(0) != 0);
        let need_voters = show_results || is_voted && (hidden || poll.voters.iter().all(|voter| voter.count.is_none()));
        let voter_index = (need_voters && poll.voters.len() > LINEAR_LIMIT).then(|| {
            let mut index = HashMap::with_capacity(poll.voters.len());
            for (place, voter) in poll.voters.iter().enumerate() {
                index.entry(voter.id).or_insert(place);
            }
            index
        });
        let picked = (vote.picked.len() > LINEAR_LIMIT).then(|| vote.picked.iter().copied().collect::<HashSet<_>>());
        let mut answers: Vec<_> = ordered(poll)
            .into_iter()
            .map(|option| {
                let id = poll.options[option];
                let place = if !need_voters {
                    None
                } else if let Some(index) = &voter_index {
                    index.get(id).copied()
                } else {
                    poll.voters.iter().position(|voter| voter.id == id)
                };
                let voter = place.map(|index| &poll.voters[index]);
                let shown = voter.filter(|_| show_results);
                Answer {
                    option,
                    voter: place.filter(|_| show_results),
                    percent: show_empty.then_some(0),
                    share: show_empty.then_some(0.0),
                    vote_count: shown.and_then(|voter| voter.count).unwrap_or(0),
                    is_selected: voter.is_some_and(|voter| voter.selected),
                    is_correct: shown.filter(|_| poll.is_quiz).map(|voter| voter.correct),
                    is_picked: picked.as_ref().map_or_else(|| vote.picked.contains(&id), |ids| ids.contains(id)),
                }
            })
            .collect();
        if show_results {
            let votes: Vec<_> = answers.iter().map(|answer| answer.vote_count).collect();
            let percents = nice_percent(&votes, poll.total_voters.unwrap_or(0));
            let largest = percents.iter().copied().max().unwrap_or(0);
            for (answer, percent) in answers.iter_mut().zip(percents) {
                if answer.voter.is_some() {
                    answer.percent = Some(percent);
                    answer.share = Some(if largest == 0 { 0.0 } else { percent as f32 / largest as f32 });
                }
            }
        }
        Self { poll, vote, answers, is_voted }
    }

    pub fn total(&self) -> i32 {
        self.poll.total_voters.unwrap_or(0)
    }

    pub fn hides_results(&self) -> bool {
        self.poll.hides_results_until_close && !self.poll.is_closed
    }

    pub fn has_selected(&self) -> bool {
        self.answers.iter().any(|answer| answer.is_selected)
    }

    pub fn shows_solution(&self) -> bool {
        self.has_selected() || self.poll.is_closed
    }

    pub fn shows_time_left(&self) -> bool {
        let poll = self.poll;
        poll.deadline_timeout.is_some() && !poll.is_closed && (poll.hides_results_until_close || !self.has_selected())
    }

    pub fn closes(&self, sent: i32) -> Option<i32> {
        self.poll.deadline_timeout.map(|timeout| sent.saturating_add(timeout))
    }

    pub fn takes_options(&self, limit: usize) -> bool {
        let poll = self.poll;
        poll.takes_open_answers && !poll.is_closed && poll.is_from_the_cloud && poll.options.len() < limit
    }

    fn takes_vote(&self, selected: bool) -> bool {
        !self.vote.is_pending && !self.poll.is_closed && !self.vote.is_sending && !selected
    }

    fn enables_button(&self, selected: bool, allow_pick: bool) -> bool {
        !self.vote.is_pending
            && (self.poll.is_closed
                || !self.poll.is_multiple
                || selected
                || allow_pick && self.answers.iter().any(|answer| answer.is_picked))
    }

    pub fn is_button_enabled(&self) -> bool {
        self.enables_button(self.has_selected(), true)
    }

    fn shows_voters(&self) -> bool {
        !self.vote.is_bot_quiz && self.total() > 0
    }

    fn shows_option_voters(&self, selected: bool) -> bool {
        (selected || self.poll.is_closed) && self.poll.is_public && !self.vote.is_pending
            && !self.vote.is_sending && self.shows_voters()
    }

    pub fn interaction_flags(&self) -> u8 {
        let selected = self.has_selected();
        let enabled = self.enables_button(selected, !self.vote.is_sending);
        let voting = self.takes_vote(selected);
        let wait = self.hides_results() && selected;
        u8::from(self.is_voted)
            | (u8::from(selected) << 1)
            | (u8::from(enabled) << 2)
            | (u8::from(enabled && voting) << 3)
            | (u8::from(enabled && !voting && self.shows_voters()) << 4)
            | (u8::from(voting) << 5)
            | (u8::from(wait) << 6)
            | (u8::from(!wait && self.shows_option_voters(selected)) << 7)
    }

    pub fn button(&self) -> Tap<'a> {
        if self.takes_vote(self.has_selected()) {
            Tap::Send(self.vote.picked.to_vec())
        } else if self.shows_voters() {
            Tap::Results(None)
        } else {
            Tap::None
        }
    }

    pub fn tap(&self, id: &'a [u8]) -> Tap<'a> {
        if !self.poll.options.contains(&id) {
            return Tap::None;
        }
        let selected = self.has_selected();
        if self.takes_vote(selected) {
            let mut picked = self.vote.picked.to_vec();
            if picked.contains(&id) {
                picked.retain(|&other| other != id);
            } else {
                picked.push(id);
            }
            return if self.poll.is_multiple { Tap::Pick(picked) } else { Tap::Send(picked) };
        }
        if self.hides_results() && selected {
            Tap::Wait
        } else if self.shows_option_voters(selected) {
            Tap::Results(Some(id))
        } else {
            Tap::None
        }
    }
}

fn ordered(poll: &Poll) -> Vec<usize> {
    let mut order: Vec<usize> = (0..poll.options.len()).collect();
    if !poll.shuffles_answers {
        return order;
    }
    let mut state = poll.id as u64;
    let mut next = move || {
        state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut mixed = state;
        mixed = (mixed ^ (mixed >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        mixed = (mixed ^ (mixed >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        mixed ^ (mixed >> 31)
    };
    let mut below = |bound: u64| {
        let mut product = u128::from(next()) * u128::from(bound);
        if (product as u64) < bound {
            let least = bound.wrapping_neg() % bound;
            while (product as u64) < least {
                product = u128::from(next()) * u128::from(bound);
            }
        }
        (product >> 64) as usize
    };
    for current in 0..order.len().saturating_sub(1) {
        let other = current + below((order.len() - current) as u64);
        order.swap(current, other);
    }
    order
}
