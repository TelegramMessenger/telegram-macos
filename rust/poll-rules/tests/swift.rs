mod line;

#[test]
fn results_appear_with_the_vote_or_the_end() {
    use telegram_poll_rules::{Poll, Rules, Vote, Voter};

    let options: &[&[u8]] = &[&[0], &[1], &[2]];
    let answers = |counts: &[i32], chosen: Option<usize>, is_closed, total_voters| {
        let voters: Vec<_> = counts
            .iter()
            .enumerate()
            .map(|(i, &count)| Voter {
                id: options[i],
                selected: chosen == Some(i),
                count: Some(count),
                correct: false,
            })
            .collect();
        let poll = Poll {
            id: 1,
            options: &options[..counts.len()],
            voters: &voters,
            total_voters,
            deadline_timeout: None,
            is_quiz: false,
            is_multiple: false,
            is_closed,
            is_public: false,
            hides_results_until_close: false,
            shuffles_answers: false,
            takes_open_answers: false,
            is_from_the_cloud: true,
        };
        Rules::new(&poll, &Vote::default()).answers
    };
    let counts = [3, 6, 2];
    let open = answers(&counts, None, false, Some(11));
    assert_eq!(open.iter().map(|a| a.percent).collect::<Vec<_>>(), [None; 3]);
    assert_eq!(open.iter().map(|a| a.share).collect::<Vec<_>>(), [None; 3]);
    for result in [answers(&counts, Some(1), false, Some(11)), answers(&counts, None, true, Some(11))] {
        assert_eq!(result.iter().map(|a| a.percent).collect::<Vec<_>>(), [27, 55, 18].map(Some));
        assert_eq!(result.iter().map(|a| a.share).collect::<Vec<_>>(), [27.0 / 55.0, 1.0, 18.0 / 55.0].map(Some));
        assert_eq!(result.iter().map(|a| a.vote_count).collect::<Vec<_>>(), counts);
    }
    let empty = answers(&[0, 0], None, true, Some(0));
    assert_eq!(empty.iter().map(|a| a.share).collect::<Vec<_>>(), [Some(0.0); 2]);
    let missing = answers(&counts, None, true, None);
    assert_eq!(missing.iter().map(|a| a.percent).collect::<Vec<_>>(), [Some(0); 3]);
}

#[test]
fn shuffled_options_keep_their_order_and_votes() {
    use telegram_poll_rules::{Poll, Rules, Vote, Voter};

    let options: &[&[u8]] = &[&[0], &[1], &[2], &[3], &[4], &[5], &[6], &[7]];
    let order = |id, voted| {
        let voters: Vec<_> = options
            .iter()
            .map(|&id| Voter { id, selected: voted && id == [0], count: Some(i32::from(id[0]) + 1), correct: false })
            .collect();
        let poll = Poll {
            id,
            options,
            voters: &voters,
            total_voters: Some(36),
            deadline_timeout: None,
            is_quiz: false,
            is_multiple: false,
            is_closed: false,
            is_public: false,
            hides_results_until_close: false,
            shuffles_answers: true,
            takes_open_answers: false,
            is_from_the_cloud: true,
        };
        let answers = Rules::new(&poll, &Vote::default()).answers;
        if voted {
            for answer in &answers {
                assert_eq!(answer.vote_count, i32::from(options[answer.option][0]) + 1);
            }
        }
        let order: Vec<_> = answers.iter().map(|answer| options[answer.option]).collect();
        let mut sorted = order.clone();
        sorted.sort_unstable();
        assert_eq!(sorted, options);
        order
    };
    let orders = [1, 2, 3, 4].map(|id| order(id, true));
    assert_eq!(orders[0], order(1, false));
    assert!(orders[1..].iter().any(|other| other != &orders[0]));
}

#[test]
fn a_closed_multiple_choice_poll_allows_viewing_votes_without_a_pick() {
    use telegram_poll_rules::{Poll, Rules, Tap, Vote};

    let mut poll = Poll {
        id: 9,
        options: &[b"a", b"b"],
        voters: &[],
        total_voters: Some(2),
        deadline_timeout: None,
        is_quiz: false,
        is_multiple: true,
        is_closed: false,
        is_public: true,
        hides_results_until_close: false,
        shuffles_answers: false,
        takes_open_answers: false,
        is_from_the_cloud: true,
    };
    let vote = Vote::default();
    assert!(!Rules::new(&poll, &vote).is_button_enabled());
    assert_eq!(Rules::new(&poll, &vote).interaction_flags(), 32);
    let picked = Vote { picked: &[b"a"], ..Vote::default() };
    assert_eq!(Rules::new(&poll, &picked).interaction_flags(), 4 | 8 | 32);
    assert_eq!(Rules::new(&poll, &Vote { is_sending: true, ..picked }).interaction_flags(), 0);
    assert_eq!(Rules::new(&poll, &Vote { is_pending: true, ..picked }).interaction_flags(), 0);
    poll.is_closed = true;
    let rules = Rules::new(&poll, &vote);
    assert!(rules.is_button_enabled());
    assert_eq!(rules.button(), Tap::Results(None));
    assert_eq!(rules.interaction_flags(), 4 | 16 | 128);
    assert_eq!(Rules::new(&poll, &Vote { is_bot_quiz: true, ..vote }).interaction_flags(), 4);
    assert!(!Rules::new(&poll, &Vote { is_pending: true, ..vote }).is_button_enabled());
    poll.is_closed = false;
    poll.hides_results_until_close = true;
    poll.voters = &[telegram_poll_rules::Voter { id: b"a", selected: true, count: Some(1), correct: false }];
    assert_eq!(Rules::new(&poll, &vote).interaction_flags(), 1 | 2 | 4 | 16 | 64);
    assert_eq!(Rules::new(&poll, &Vote { is_pending: true, ..vote }).interaction_flags(), 1 | 2 | 64);
}

#[test]
fn selection_only_quiz_updates_keep_the_confirmed_answer() {
    use telegram_poll_rules::{Mark, Poll, Rules, Tap, Vote, Voter};

    let voters = [Voter { id: &[2], selected: true, count: None, correct: false }];
    let mut poll = Poll {
        id: 9,
        options: &[&[0], &[1], &[2]],
        voters: &voters,
        total_voters: None,
        deadline_timeout: None,
        is_quiz: true,
        is_multiple: true,
        is_closed: false,
        is_public: false,
        hides_results_until_close: false,
        shuffles_answers: false,
        takes_open_answers: false,
        is_from_the_cloud: true,
    };
    let vote = Vote::default();
    for hidden in [true, false, false] {
        poll.hides_results_until_close = hidden;
        let rules = Rules::new(&poll, &vote);
        assert!(rules.is_voted);
        assert_eq!(rules.answers[2].mark(), Some(Mark::Chosen));
        assert_eq!(rules.answers[0].mark(), None);
        assert_eq!(rules.answers[2].percent, None);
        assert_eq!(rules.answers[2].voter, None);
        assert_eq!(rules.tap(&[0]), if hidden { Tap::Wait } else { Tap::None });
    }
    poll.voters = &[];
    assert_eq!(Rules::new(&poll, &vote).tap(&[0]), Tap::Pick(vec![&[0]]));
}

#[test]
fn every_recorded_answer_of_swift() {
    let recorded = include_str!("swift.txt");
    for case in recorded.lines() {
        let (request, expected) = case.split_once('\t').unwrap_or((case, ""));
        assert_eq!(line::answer(request, 0), expected, "{request}");
    }
    assert!(recorded.lines().count() > 100);
}

#[test]
fn the_first_voter_and_pending_picks_survive_hidden_results() {
    for count in [3, 10, 11, 32] {
        let voters = format!("a:2:0:1,b:6:1:0{}", ",a:5:1:0".repeat(count - 2));
        let picked = vec!["c"; count].join(",");
        let card = |flags| line::answer(&format!("{flags} 7 8 - 0 a,b,c {voters} {picked} c 10"), 0);
        assert_eq!(
            card("10001001000"),
            "a:-:-:0:0:-:0:-:-,b:-:-:0:1:-:0:chosen:-,c:-:-:0:0:-:1:-:- 1 1 1 1 0 - 0 1 r- w"
        );
        assert_eq!(
            card("10101001000"),
            "a:25:1051372203:2:0:1:0:correct:0,b:75:1065353216:6:1:0:0:incorrect:1,c:0:0:0:0:-:1:-:- 1 0 1 1 0 - 0 1 r- n"
        );
    }
}
