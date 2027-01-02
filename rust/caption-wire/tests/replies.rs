use telegram_caption_wire::{Reply, Request};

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
