use crate::{Refusal, trim};
use telegram_characters::is_same;

#[derive(Clone, Copy, Debug, Default)]
pub struct Draft<'a> {
    pub amount: i64,
    pub transfer_link: bool,
    pub balance: Option<i64>,
    pub comment: Option<&'a str>,
    pub public_comment: bool,
    pub peer_mode: bool,
    pub loading: bool,
    pub resolving: bool,
    pub resolving_signing_access: bool,
    pub sending: bool,
    pub sender: Option<(&'a str, &'a str)>,
    pub recipient: Option<&'a str>,
    pub self_transfer: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Comment {
    None,
    PlainText(usize),
    Encrypted,
}

#[derive(Clone, Copy, Debug)]
pub struct Request<'a> {
    pub wallet: &'a str,
    pub public_key: &'a str,
    pub address: &'a str,
    pub comment: Comment,
}

impl PartialEq for Request<'_> {
    fn eq(&self, other: &Self) -> bool {
        self.comment == other.comment
            && is_same(self.wallet, other.wallet)
            && is_same(self.public_key, other.public_key)
            && is_same(self.address, other.address)
    }
}

pub struct Estimate<'a, E> {
    pub request: Request<'a>,
    pub fee: Option<i64>,
    pub error: Option<E>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Readiness<E> {
    Changed,
    Estimating,
    Ready(i64),
    Failed(E),
}

impl<'a> Draft<'a> {
    pub fn linked_peer<T>(&self, linked: Option<(&str, T)>) -> Option<T> {
        let (address, peer) = linked?;
        (!self.peer_mode && !self.resolving && is_same(self.recipient?, address)).then_some(peer)
    }

    pub fn can_open_chat(&self) -> bool {
        !self.sending && !self.resolving_signing_access
    }

    pub fn recipient_loading(&self) -> bool {
        self.peer_mode && self.recipient.is_none() && self.resolving
    }

    pub fn restore_retry(&mut self) {
        self.resolving_signing_access = false;
    }

    pub fn can_send(&self) -> bool {
        self.amount > 0
            && self.can_open_chat()
            && !self.loading
            && self.balance.is_some_and(|balance| self.amount <= balance)
            && self.recipient.is_some()
    }

    pub fn fees_covered(&self, amount: i64, quota: impl FnOnce(i64) -> bool) -> bool {
        !self.self_transfer && quota(amount)
    }

    pub fn send_all(&self, quota: impl FnOnce(i64) -> bool) -> bool {
        !self.transfer_link
            && self.amount > 0
            && Some(self.amount) == self.balance
            && !self.fees_covered(self.amount, quota)
    }

    pub fn fee_request(&self) -> Option<Request<'a>> {
        let (wallet, public_key) = self.sender?;
        let address = self.recipient.filter(|s| !s.is_empty())?;
        let comment = match transaction_comment(self.comment) {
            None => Comment::None,
            Some(_) if self.peer_mode && !self.public_comment => Comment::Encrypted,
            Some(text) => Comment::PlainText(text.len()),
        };
        Some(Request { wallet, public_key, address, comment })
    }

    pub fn readiness<E: Copy>(
        &self,
        request: Request<'_>,
        estimate: Option<&Estimate<'_, E>>,
        unknown: E,
    ) -> Readiness<E> {
        if self.fee_request() != Some(request) {
            return Readiness::Changed;
        }
        let Some(estimate) = estimate.filter(|e| e.request == request) else {
            return Readiness::Estimating;
        };
        match estimate.fee {
            Some(fee) => Readiness::Ready(fee),
            None => Readiness::Failed(estimate.error.unwrap_or(unknown)),
        }
    }

    pub fn initial_fee<E>(&self, estimate: Option<&Estimate<'_, E>>) -> Option<i64> {
        let estimate = estimate?;
        (self.fee_request()? == estimate.request).then_some(estimate.fee).flatten()
    }
}

pub fn transaction_comment(value: Option<&str>) -> Option<&str> {
    value.map(trim).filter(|text| !text.is_empty())
}

pub fn collectible_slug(name: &str) -> Result<Option<String>, Refusal> {
    if !name.is_ascii() {
        return Err(Refusal::CharacterBoundary);
    }
    let Some((title, number)) = name.rsplit_once('#') else { return Ok(None) };
    let title: String = title.chars().filter(char::is_ascii_alphanumeric).collect();
    let number = trim(number);
    Ok((!title.is_empty() && !number.is_empty() && number.bytes().all(|b| b.is_ascii_digit()))
        .then(|| format!("{title}-{number}")))
}
