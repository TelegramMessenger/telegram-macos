use telegram_wallet_rules::{Refusal, approval::InputGate, hashes, recovery, send::*};

pub fn answer(line: &str) -> Result<String, Refusal> {
    let (kind, input) = line.split_once('|').unwrap();
    let (value, text) = input.split_once('|').unwrap();
    let n: u64 = value.parse().unwrap();
    let flag = |bit: u32| n & (1u64 << bit) != 0;
    let text = text.replace("\\r", "\r").replace("\\n", "\n");
    match kind {
        "words" => Ok(recovery::words(&text)?.join("/")),
        "slug" => Ok(collectible_slug(&text)?.unwrap_or_default()),
        "id" => Ok(hashes::message_hash(&text)?.unwrap_or_default().into()),
        "hash" => Ok(hashes::normalized(&text)?.unwrap_or_default()),
        "gate" => {
            let delay = f64::from_bits(n);
            let mut gate = InputGate::default();
            gate.appear(-0.0, delay);
            Ok(format!("{} {}", gate.accepts_input_after.to_bits(), gate.allows(1.0)))
        }
        "send" => {
            let (amount, balance) = text.split_once('|').unwrap();
            let (balance, comment) = balance.split_once('|').unwrap();
            let draft = Draft {
                amount: amount.parse().unwrap(),
                balance: flag(0).then(|| balance.parse().unwrap()),
                transfer_link: flag(1),
                public_comment: flag(2),
                peer_mode: flag(3),
                loading: flag(4),
                resolving: flag(5),
                resolving_signing_access: flag(6),
                sending: flag(7),
                self_transfer: flag(8),
                sender: flag(9).then_some(("own", "key")),
                recipient: flag(10).then_some(if flag(11) { "" } else { "other" }),
                comment: Some(comment),
            };
            let description = match draft.fee_request().map(|r| r.comment) {
                None => "-".into(),
                Some(Comment::None) => "n".into(),
                Some(Comment::Encrypted) => "e".into(),
                Some(Comment::PlainText(len)) => len.to_string(),
            };
            Ok(format!(
                "{} {} {} {} {} {}",
                draft.can_send(),
                draft.send_all(|_| flag(12)),
                draft.can_open_chat(),
                draft.recipient_loading(),
                draft.linked_peer(Some(("other", 3))).is_some(),
                description
            ))
        }
        _ => unreachable!(),
    }
}
