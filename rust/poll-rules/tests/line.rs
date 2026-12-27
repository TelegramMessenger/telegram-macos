use telegram_poll_rules::{Mark, Poll, Rules, Tap, Vote, Voter, nice_percent};

fn list(word: &str) -> Vec<&str> {
    if word == "-" { Vec::new() } else { word.split(',').collect() }
}

fn number(word: &str) -> Option<i32> {
    word.parse().ok()
}

fn ids(list: &[&[u8]]) -> String {
    list.iter().map(|id| String::from_utf8_lossy(id)).collect::<Vec<_>>().join("+")
}

fn tap(tap: Tap) -> String {
    match tap {
        Tap::None => "n".into(),
        Tap::Pick(list) => format!("p{}", ids(&list)),
        Tap::Send(list) => format!("s{}", ids(&list)),
        Tap::Wait => "w".into(),
        Tap::Results(id) => format!("r{}", id.map_or("-".into(), |id| ids(&[id]))),
    }
}

pub fn answer(line: &str, repeat: u32) -> String {
    let words: Vec<&str> = line.split(' ').collect();
    if words[0] == "percent" {
        let votes: Vec<i32> = list(words[2]).into_iter().filter_map(number).collect();
        let percents = nice_percent(&votes, number(words[1]).unwrap_or(0));
        return percents.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
    }
    let flag: Vec<bool> = words[0].bytes().map(|byte| byte == b'1').collect();
    let options: Vec<&[u8]> = list(words[5]).into_iter().map(str::as_bytes).collect();
    let voters: Vec<Voter> = list(words[6])
        .into_iter()
        .map(|voter| {
            let part: Vec<&str> = voter.split(':').collect();
            Voter { id: part[0].as_bytes(), count: number(part[1]), selected: part[2] == "1", correct: part[3] == "1" }
        })
        .collect();
    let picked: Vec<&[u8]> = list(words[7]).into_iter().map(str::as_bytes).collect();
    let poll = Poll {
        id: words[1].parse().unwrap_or(0),
        options: &options,
        voters: &voters,
        total_voters: number(words[2]),
        deadline_timeout: number(words[3]),
        is_quiz: flag[0],
        is_multiple: flag[1],
        is_closed: flag[2],
        is_public: flag[3],
        hides_results_until_close: flag[4],
        shuffles_answers: flag[5],
        takes_open_answers: flag[6],
        is_from_the_cloud: flag[7],
    };
    let vote = Vote { picked: &picked, is_sending: flag[8], is_pending: flag[9], is_bot_quiz: flag[10] };
    if repeat > 0 {
        let start = std::time::Instant::now();
        for _ in 0..repeat {
            std::hint::black_box(Rules::new(std::hint::black_box(&poll), &vote).answers);
        }
        return format!("{:.2} us", start.elapsed().as_secs_f64() * 1e6 / f64::from(repeat));
    }
    let rules = Rules::new(&poll, &vote);
    let answers: Vec<String> = rules
        .answers
        .iter()
        .map(|answer| {
            format!(
                "{}:{}:{}:{}:{}:{}:{}:{}:{}",
                ids(&[options[answer.option]]),
                answer.percent.map_or("-".into(), |percent| percent.to_string()),
                answer.share.map_or("-".into(), |share| share.to_bits().to_string()),
                answer.vote_count,
                u8::from(answer.is_selected),
                answer.is_correct.map_or("-".into(), |correct| u8::from(correct).to_string()),
                u8::from(answer.is_picked),
                match answer.mark() {
                    None => "-",
                    Some(Mark::Chosen) => "chosen",
                    Some(Mark::Correct) => "correct",
                    Some(Mark::Incorrect) => "incorrect",
                },
                answer.voter.map_or("-".into(), |voter| voter.to_string()),
            )
        })
        .collect();
    let limit = words[9].parse().unwrap_or(0);
    format!(
        "{} {} {} {} {} {} {} {} {} {} {}",
        answers.join(","),
        u8::from(rules.is_voted),
        u8::from(rules.hides_results()),
        u8::from(rules.has_selected()),
        u8::from(rules.shows_solution()),
        u8::from(rules.shows_time_left()),
        rules.closes(number(words[4]).unwrap_or(0)).map_or("-".into(), |date| date.to_string()),
        u8::from(rules.takes_options(limit)),
        u8::from(rules.is_button_enabled()),
        tap(rules.button()),
        tap(rules.tap(words[8].as_bytes())),
    )
}
