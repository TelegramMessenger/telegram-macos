use telegram_caption_wire::{
    Event, MAXIMUM_LANGUAGE_BYTES, MAXIMUM_LANGUAGES, Refusal, Reply, Request, Word, encode_samples,
};

#[test]
fn a_reply_to_another_request_or_with_an_unknown_code_is_rejected() {
    let append = Request::Append { stream: 1, sequence: 4, samples: 0.5f32.to_le_bytes().to_vec() };
    assert_eq!(Reply::decode(&Reply::Accepted.encode().unwrap(), &append), None);
    let unnamed = Reply::Languages(vec![String::new()]).encode().unwrap();
    assert_eq!(Reply::decode(&unnamed, &Request::FinishLoad), None);
    assert_eq!(Reply::decode(&[4, 99], &append), None);
}

#[test]
fn a_long_failure_is_cut_between_characters() {
    let data = Reply::LoadFailed("й".repeat(600)).encode().unwrap();
    assert_eq!(Reply::decode(&data, &Request::FinishLoad), Some(Reply::LoadFailed("й".repeat(512))));
}

#[test]
fn replies_must_answer_their_request() {
    let half = encode_samples(&[0.5]);
    let word = Word { text: "Привіт".into(), start: 0.25, end: 0.5, join: true };
    let append = Request::Append { stream: 1, sequence: 4, samples: half.clone() };
    let transcript = Reply::Transcript { stream: 1, sequence: 4, events: vec![Event::Commit(vec![word])] };
    let pairs = [
        (Reply::Accepted, Request::Open { stream: 1, languages: "en".into() }),
        (Reply::Accepted, Request::Release),
        (Reply::Languages(vec!["en".into(), "ru".into()]), Request::FinishLoad),
        (transcript.clone(), append.clone()),
        (transcript.clone(), Request::Finish { stream: 1, sequence: 4 }),
        (Reply::LoadFailed("немає".into()), Request::FinishLoad),
        (Reply::Refused(Refusal::OutOfOrder), append),
    ];
    for (reply, request) in pairs {
        let data = reply.encode().unwrap();
        assert_eq!(Reply::decode(&data, &request), Some(reply));
        for count in 0..data.len() {
            assert_eq!(Reply::decode(&data[..count], &request), None);
        }
        let mut extended = data;
        extended.push(0);
        assert_eq!(Reply::decode(&extended, &request), None);
    }
    let data = transcript.encode().unwrap();
    for request in [
        Request::Append { stream: 2, sequence: 4, samples: half.clone() },
        Request::Append { stream: 1, sequence: 5, samples: half },
        Request::Finish { stream: 1, sequence: 3 },
        Request::Close { stream: 1 },
        Request::FinishLoad,
    ] {
        assert_eq!(Reply::decode(&data, &request), None, "{request:?}");
    }
}

#[test]
fn language_reply_limits_are_inclusive() {
    for reply in [
        Reply::Languages(vec!["en".into(); MAXIMUM_LANGUAGES]),
        Reply::Languages(vec!["e".repeat(MAXIMUM_LANGUAGE_BYTES)]),
    ] {
        let data = reply.encode().unwrap();
        assert_eq!(Reply::decode(&data, &Request::FinishLoad), Some(reply));
    }
    for reply in [
        Reply::Languages(vec!["en".into(); MAXIMUM_LANGUAGES + 1]),
        Reply::Languages(vec!["e".repeat(MAXIMUM_LANGUAGE_BYTES + 1)]),
    ] {
        let data = reply.encode().unwrap();
        assert_eq!(Reply::decode(&data, &Request::FinishLoad), None);
    }
}
