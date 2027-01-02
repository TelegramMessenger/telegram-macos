use telegram_animation_catalog::{DownloadQueue, Next};

fn names(items: &[&str]) -> Vec<String> {
    items.iter().map(|name| (*name).into()).collect()
}

#[test]
fn an_animation_somebody_waits_for_goes_first() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["a", "b", "c"]), false);
    queue.request(names(&["c", "a", "c"]), true);
    assert_eq!(queue.pending(), ["c", "a", "b"]);
    queue.request(names(&["d"]), true);
    assert_eq!(queue.pending(), ["d", "c", "a", "b"]);
    assert_eq!(queue.next_index(0.0), Some(0));
}

#[test]
fn repeated_prefetch_adds_only_missing() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["b"]), true);
    queue.request(names(&["a", "b", "c", "a"]), false);
    queue.request(names(&["a", "b", "c"]), false);
    assert_eq!(queue.pending(), ["b", "a", "c"]);
}

#[test]
fn started_download_leaves_queue_failed_one_comes_back_last() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["a", "b"]), false);
    assert_eq!(queue.next(0.0, 0.0, true), Next::Start("a".into()));
    assert_eq!(queue.pending(), ["b"]);
    queue.fail(names(&["a"]), 100.0);
    assert_eq!(queue.pending(), ["b", "a"]);
    queue.fail(names(&["b"]), 100.0);
    assert_eq!(queue.pending(), ["b", "a"]);
}

#[test]
fn pause_doubles_to_ten_minutes() {
    let mut queue = DownloadQueue::default();
    let mut now = 1000.0;
    for pause in [15.0, 30.0, 60.0, 120.0, 240.0, 480.0, 600.0, 600.0] {
        queue.fail(names(&["a"]), now);
        assert_eq!(queue.retry_delay(now), Some(pause));
        assert_eq!(queue.next_index(now + pause - 0.5), None);
        assert_eq!(queue.next_index(now + pause), Some(0));
        now += pause;
    }
}

#[test]
fn failed_animation_does_not_hold_back_others() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["a", "b"]), false);
    queue.fail(names(&["a"]), 0.0);
    assert_eq!(queue.next_index(1.0), Some(1));
    assert_eq!(queue.next_index(15.0), Some(0));
}

#[test]
fn retry_waits_for_earliest_pause_at_least_one_second() {
    let mut queue = DownloadQueue::default();
    assert_eq!(queue.retry_delay(0.0), None);
    queue.request(names(&["c"]), false);
    assert_eq!(queue.retry_delay(0.0), None);
    queue.fail(names(&["a"]), 0.0);
    queue.fail(names(&["b"]), 10.0);
    assert_eq!(queue.retry_delay(10.0), Some(5.0));
    assert_eq!(queue.retry_delay(14.5), Some(1.0));
    assert_eq!(queue.retry_delay(100.0), Some(1.0));
}

#[test]
fn success_and_new_connection_end_pauses() {
    let mut queue = DownloadQueue::default();
    queue.fail(names(&["a"]), 0.0);
    queue.fail(names(&["a"]), 0.0);
    queue.succeed("a");
    queue.fail(names(&["a"]), 0.0);
    assert_eq!(queue.retry_delay(0.0), Some(15.0));
    queue.forget_failures();
    assert_eq!(queue.next_index(0.0), Some(0));
    assert_eq!(queue.retry_delay(0.0), None);
}

#[test]
fn animations_that_arrived_are_taken_out_in_order() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["a", "b", "c", "d"]), false);
    let ready: Vec<_> = queue
        .pending()
        .iter()
        .filter(|name| ["d", "b"].contains(&name.as_str()))
        .cloned()
        .collect();
    assert_eq!(ready, ["b", "d"]);
    queue.remove_ready(&ready);
    assert_eq!(queue.pending(), ["a", "c"]);
    queue.remove_ready(&[]);
    assert_eq!(queue.pending(), ["a", "c"]);
}

#[test]
fn canonical_keys_keep_original_order_and_urgent_spelling_and_share_failures() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["é", "b", "e\u{301}"]), false);
    assert_eq!(queue.pending(), ["é", "b"]);
    queue.fail(names(&["e\u{301}"]), 0.0);
    queue.request(names(&["e\u{301}"]), true);
    assert_eq!(queue.pending(), ["e\u{301}", "b"]);
    assert_eq!(queue.next_index(1.0), Some(1));
    queue.succeed("é");
    assert_eq!(queue.next_index(1.0), Some(0));
    queue.remove_ready(&names(&["é"]));
    assert_eq!(queue.pending(), ["b"]);
}

#[test]
fn channel_resolution_and_cache_removal_do_not_start_downloads() {
    let mut queue = DownloadQueue::default();
    queue.request(names(&["a", "b", "c"]), false);
    assert_eq!(queue.next(0.0, 0.0, false), Next::Ready);
    assert_eq!(queue.pending(), ["a", "b", "c"]);
    queue.fail_pending(10.0);
    queue.remove_ready(&names(&["b"]));
    assert_eq!(queue.next(20.0, 21.0, true), Next::Retry(4.0));
    assert_eq!(queue.pending(), ["a", "c"]);
    assert_eq!(queue.next(25.0, 25.0, true), Next::Start("a".into()));
    queue.fail(names(&["a"]), 30.0);
    assert_eq!(queue.pending(), ["c", "a"]);
    assert_eq!(queue.next(30.0, 30.0, true), Next::Start("c".into()));
    assert_eq!(queue.next(30.0, 59.5, true), Next::Retry(1.0));
}
