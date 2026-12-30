use telegram_message_search::{Answer, Node, thread};

fn answer(id: &'static str, reply_to: Option<&'static str>, timestamp: i64) -> Answer<'static> {
    Answer { id, reply_to, timestamp }
}

#[test]
fn answers_stand_by_date_within_the_limits() {
    let messages =
        [answer("1", None, 0), answer("3", Some("1"), 5), answer("2", Some("1"), 5), answer("4", Some("2"), 9)];
    let tree = thread(&messages, "1", 1, 100).unwrap();
    assert_eq!(tree.nodes[0], Node { message: 0, parent: None, depth: 0, replies: 2, children: vec![2, 1] });
    assert_eq!((tree.nodes.len(), tree.depth, tree.truncated), (3, 1, true));
    assert_eq!(thread(&messages, "1", 4, 2).unwrap().nodes.len(), 2);
    assert_eq!(thread(&messages, "9", 4, 100).unwrap().root, None);
    assert_eq!(thread(&messages, "é", 4, 100), None);
}

#[test]
fn every_limit_of_a_thread_holds() {
    let ids: Vec<String> = (0..300).map(|index| index.to_string()).collect();
    let chain: Vec<Answer<'_>> = (0..300)
        .map(|index| Answer { id: &ids[index], reply_to: (index > 0).then(|| ids[index - 1].as_str()), timestamp: 0 })
        .collect();
    assert_eq!(thread(&chain, "0", 9, 100).unwrap().nodes.len(), 9);
    assert_eq!(thread(&chain, "0", 0, 100).unwrap().nodes.len(), 2);
    let flat: Vec<Answer<'_>> =
        (0..300).map(|index| Answer { id: &ids[index], reply_to: (index > 0).then_some("0"), timestamp: 0 }).collect();
    assert_eq!(thread(&flat, "0", 4, 1000).unwrap().nodes.len(), 200);
    let alone = thread(&flat, "0", 4, -3).unwrap();
    assert_eq!((alone.nodes.len(), alone.nodes[0].replies, alone.truncated), (1, 299, true));
}

#[test]
fn a_message_given_twice_or_answering_itself() {
    let messages =
        [answer("1", Some("1"), 0), answer("2", Some("1"), 3), answer("2", Some("1"), 1), answer("1", None, 7)];
    let tree = thread(&messages, "1", 4, 100).unwrap();
    assert_eq!(tree.root, Some(3));
    assert_eq!(tree.nodes[0], Node { message: 3, parent: None, depth: 0, replies: 2, children: vec![2, 1] });
    assert_eq!((tree.nodes.len(), tree.depth, tree.truncated), (3, 1, false));
}

#[test]
fn only_reached_branches_admit_children_in_stable_order() {
    let messages = [
        answer("root", None, 0),
        answer("b", Some("root"), 2),
        answer("a", Some("root"), 2),
        answer("a", Some("root"), 2),
        answer("c", Some("a"), 1),
        answer("x", Some("absent"), 5),
        answer("y", Some("absent"), -1),
        answer("root", Some("c"), 7),
    ];
    let tree = thread(&messages, "root", 1, 200).unwrap();
    assert_eq!(tree.root, Some(7));
    assert_eq!(tree.nodes[0], Node { message: 7, parent: None, depth: 0, replies: 3, children: vec![2, 3, 1] });
    assert_eq!(tree.nodes.iter().map(|n| n.message).collect::<Vec<_>>(), vec![7, 2, 3, 1]);
    assert_eq!(tree.nodes[1].replies, 1);
    assert_eq!(tree.nodes[2].replies, 1);
    assert!(tree.truncated);
    let capped = thread(&messages, "root", 8, 2).unwrap();
    assert_eq!(capped.nodes[0].children, vec![2]);
    assert_eq!(capped.nodes[0].replies, 3);
    assert!(capped.truncated);
}
