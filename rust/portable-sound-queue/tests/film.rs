use portable_sound_queue::film::{Command, Effect, Player, Status};

fn number(text: &str) -> f64 {
    text.parse().unwrap()
}

fn commands(name: &str) -> Vec<Command> {
    let words: Vec<_> = name.split(' ').collect();
    match words[..] {
        ["load"] => vec![Command::Unload, Command::Load],
        ["clear"] => vec![Command::Pause, Command::Unload],
        ["play"] => vec![Command::Play],
        ["pause"] => vec![Command::Pause],
        ["ready", duration] => vec![Command::Ready { duration: number(duration) }],
        ["ended"] => vec![Command::Ended],
        ["failed"] => vec![Command::Failed],
        ["due"] => vec![Command::Due],
        ["end", at] => vec![Command::End { at: number(at) }],
        ["seek", to, id] => vec![Command::Seek { to: number(to), id: id.parse().unwrap() }],
        ["sought", done] => vec![Command::Sought { done: done == "1" }],
        ["volume", volume] => vec![Command::Volume(number(volume) as f32)],
        ["muted", muted] => vec![Command::Muted(muted == "1")],
        ["mix", mix] => vec![Command::Mix(number(mix) as f32)],
        ["loop", start, end] => vec![
            Command::Muted(true),
            Command::Unload,
            Command::Load,
            Command::Loop { start: number(start), end: number(end) },
        ],
        _ => panic!("{name}"),
    }
}

fn current(player: &Player, time: f64) -> f64 {
    player.pinned().unwrap_or(time).min(player.duration().unwrap_or(f64::INFINITY))
}

fn replay(wanted: &str) {
    let mut count = 0;
    let mut player = Player::default();
    let (mut scene, mut is_loaded, mut is_loop) = ("", false, false);
    for (index, line) in include_str!("film.tsv").lines().enumerate() {
        if let Some(name) = line.strip_prefix("scene ") {
            (player, scene, is_loaded, is_loop) = (Player::default(), name, false, false);
            count += usize::from(name.starts_with(wanted));
            continue;
        }
        if !scene.starts_with(wanted) { continue; }
        let fields: Vec<_> = line.split('\t').collect();
        let [name, time, now, later, playing, seconds] = fields[..] else { panic!("{line}") };
        if name == "load" || name.starts_with("loop") { (is_loaded, is_loop) = (true, name != "load"); }
        let time = if name == "load" || name.starts_with("loop") { 0.0 } else { number(time) };
        let mut events = [Vec::new(), Vec::new()];
        for command in commands(name) {
            let effects = player.step(command, time).to_vec();
            for effect in effects {
                let (group, event) = match effect {
                    Effect::Play => (0, "P".into()),
                    Effect::Pause => (0, "S".into()),
                    Effect::Move { to } => (0, format!("M{to:?}")),
                    Effect::Wake { after } => (0, format!("W{after:?}")),
                    Effect::Cancel => (0, "C".into()),
                    Effect::Volume(level) => (0, format!("V{:?}", f64::from(level))),
                    Effect::End => (0, "E".into()),
                    Effect::Tick if is_loop => continue,
                    Effect::Tick => (0, format!("T{:?}", current(&player, time))),
                    Effect::Answer { id: 0, .. } | Effect::Refuse { id: 0 } => continue,
                    Effect::Answer { id, done } => (0, format!("D{id}{}", if done { "+" } else { "-" })),
                    Effect::Refuse { id } => (1, format!("D{id}-")),
                    Effect::Report(Status::Paused) => (1, "p".into()),
                    Effect::Report(Status::Playing) => (1, "r".into()),
                    Effect::Report(Status::Waiting) => (1, "w".into()),
                };
                events[group].push(event);
            }
        }
        if name == "clear" { is_loaded = false; }
        let answer = events.map(|events| events.join(" "));
        let now = now.split(' ').filter(|event| !is_loop || !event.starts_with('T')).collect::<Vec<_>>().join(" ");
        let state = (player.is_playing(), if is_loaded { current(&player, time) } else { 0.0 });
        assert_eq!((answer, state), ([now, later.into()], (playing == "1", number(seconds))), "{scene}, line {}: {name}", index + 1);
    }
    assert!(count > 0, "{wanted}");
}

#[test]
fn a_film_that_opens_late_starts_at_the_wanted_time() { replay("opening"); }

#[test]
fn a_film_plays_to_its_end_and_says_so_once() { replay("play to the end"); }

#[test]
fn a_newer_seek_replaces_the_one_that_waits() { replay("seek during a seek"); }

#[test]
fn only_the_newest_of_nine_seeks_reaches_the_film() { replay("nine seeks at rest"); }

#[test]
fn a_seek_past_either_end_stops_at_the_edge() { replay("seek past the end"); }

#[test]
fn an_end_that_comes_during_a_seek_is_forgotten() { replay("an end that comes during a seek"); }

#[test]
fn a_range_ends_exactly_at_its_end() { replay("a range"); }

#[test]
fn a_loop_returns_to_the_start_of_its_range() { replay("a loop of a range"); }

#[test]
fn a_loop_without_a_range_plays_the_whole_film() { replay("a loop of the whole film"); }

#[test]
fn a_loop_of_an_unusable_range_plays_the_whole_film() { replay("a loop of a range without"); }

#[test]
fn the_sound_is_made_of_the_volume_the_mix_and_mute() { replay("sound"); }

#[test]
fn closing_during_a_seek_answers_both_seeks() { replay("closing during a seek"); }

#[test]
fn a_film_that_failed_does_not_start_again() { replay("a failure"); }

#[test]
fn mixed_commands_are_answered_as_the_swift_player_did() { replay("random"); }
