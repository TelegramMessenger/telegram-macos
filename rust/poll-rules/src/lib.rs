#![forbid(unsafe_code)]

mod percent;

pub use percent::nice_percent;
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
        let mut voters = HashMap::with_capacity(poll.voters.len());
        for (place, voter) in poll.voters.iter().enumerate() {
            voters.entry(voter.id).or_insert(place);
        }
        let picked: HashSet<&[u8]> = vote.picked.iter().copied().collect();
        let order = ordered(poll);
        let found: Vec<Option<usize>> = order.iter().map(|&option| voters.get(poll.options[option]).copied()).collect();
        let votes: Vec<i32> =
            found.iter().map(|place| place.and_then(|place| poll.voters[place].count).unwrap_or(0)).collect();
        let percents = nice_percent(&votes, poll.total_voters.unwrap_or(0));
        let largest = percents.iter().copied().max().unwrap_or(0);
        let is_voted = poll.voters.iter().any(|voter| voter.selected);
        let hidden = poll.hides_results_until_close && !poll.is_closed;
        let answers = order.into_iter().zip(found).zip(percents).map(|((option, place), percent)| {
            let voter = place.map(|place| &poll.voters[place]);
            let is_picked = picked.contains(poll.options[option]);
            let shown = voter.filter(|_| !hidden && (is_voted || poll.is_closed) && poll.total_voters.is_some());
            let Some(voter) = shown else {
                let is_empty = !hidden && (poll.is_closed || is_voted && poll.total_voters.unwrap_or(0) != 0);
                return Answer {
                    option,
                    voter: None,
                    percent: is_empty.then_some(0),
                    share: is_empty.then_some(0.0),
                    vote_count: 0,
                    is_selected: hidden && voter.is_some_and(|voter| voter.selected),
                    is_correct: None,
                    is_picked,
                };
            };
            Answer {
                option,
                voter: place,
                percent: Some(percent),
                share: Some(if largest == 0 { 0.0 } else { percent as f32 / largest as f32 }),
                vote_count: voter.count.unwrap_or(0),
                is_selected: voter.selected,
                is_correct: poll.is_quiz.then_some(voter.correct),
                is_picked,
            }
        });
        Self { poll, vote, answers: answers.collect(), is_voted }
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

    fn takes_vote(&self) -> bool {
        !self.vote.is_pending && !self.poll.is_closed && !self.vote.is_sending && !self.has_selected()
    }

    pub fn is_button_enabled(&self) -> bool {
        !self.vote.is_pending
            && (!self.poll.is_multiple || self.has_selected() || self.answers.iter().any(|answer| answer.is_picked))
    }

    pub fn button(&self) -> Tap<'a> {
        if self.takes_vote() { Tap::Send(self.vote.picked.to_vec()) } else { self.shows_voters(None) }
    }

    pub fn tap(&self, id: &'a [u8]) -> Tap<'a> {
        if !self.poll.options.contains(&id) {
            return Tap::None;
        }
        if self.takes_vote() {
            let mut picked = self.vote.picked.to_vec();
            if picked.contains(&id) {
                picked.retain(|&other| other != id);
            } else {
                picked.push(id);
            }
            return if self.poll.is_multiple { Tap::Pick(picked) } else { Tap::Send(picked) };
        }
        if self.hides_results() && self.has_selected() {
            return Tap::Wait;
        }
        let may_look = self.has_selected() || self.poll.is_closed;
        if may_look && self.poll.is_public && !self.vote.is_pending && !self.vote.is_sending {
            self.shows_voters(Some(id))
        } else {
            Tap::None
        }
    }

    fn shows_voters(&self, id: Option<&'a [u8]>) -> Tap<'a> {
        if !self.vote.is_bot_quiz && self.total() > 0 { Tap::Results(id) } else { Tap::None }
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
