use telegram_models::Limits;
use telegram_models::preview::*;

const PAGE: u64 = PAGE_BYTES;

fn request(trust: u32, format: &[u8], count: u32) -> Vec<u8> {
    [&trust.to_be_bytes()[..], &(format.len() as u32).to_be_bytes(), format, &count.to_be_bytes()].concat()
}

fn header(offset: u64, count: u64, part: u64) -> Vec<u8> {
    [offset, count, part].iter().flat_map(|value| (*value as u32).to_be_bytes()).collect()
}

#[test]
fn a_request_names_a_known_trust_a_format_of_that_trust_and_a_size_within_it() {
    for (trust, formats, size, reply) in [
        (1, &["gltf", "glb", "usdz", "usd", "usda", "usdc", "obj", "stl", "ply"][..], 64 << 20, 128 << 20),
        (2, &["usdz", "obj", "glb", "gltf"][..], 4 << 20, 16 << 20),
    ] {
        for format in formats {
            let good = request(trust, format.as_bytes(), size);
            assert_eq!(check_request(&good), Some(reply), "{trust} {format}");
            assert_eq!(check_request(&request(trust, format.as_bytes(), 1)), Some(reply));
            assert_eq!(check_request(&request(trust, format.as_bytes(), size + 1)), None);
            assert_eq!(check_request(&request(trust, format.as_bytes(), 0)), None);
            assert_eq!(check_request(&[&good[..], &[0]].concat()), None);
            for cut in 0..good.len() {
                assert_eq!(check_request(&good[..cut]), None, "{cut}");
            }
        }
    }
    for (trust, format) in [
        (0, "obj"),
        (0, "gltf"),
        (3, "obj"),
        (2, "stl"),
        (2, "ply"),
        (2, "usd"),
        (1, "fbx"),
        (1, "exe"),
        (1, "OBJ"),
        (1, ""),
        (1, "gltfx"),
    ] {
        assert_eq!(check_request(&request(trust, format.as_bytes(), 1)), None, "{trust} {format}");
    }
    assert_eq!(Limits::STANDARD.max_file_size, 64 << 20);
    assert_eq!(Limits::PLUGIN.max_file_size, 4 << 20);
}

#[test]
fn only_the_next_page_of_the_declared_size_is_accepted() {
    let count = 2 * PAGE + 5;
    let check = |offset, count, part, size, received, total| {
        check_page(&header(offset, count, part), size, received, total, 2 * PAGE + 5)
    };
    assert_eq!(check(0, count, PAGE, PAGE, 0, None), Some(count));
    assert_eq!(check(PAGE, count, PAGE, PAGE, PAGE, Some(count)), Some(count));
    assert_eq!(check(2 * PAGE, count, 5, 5, 2 * PAGE, Some(count)), Some(count));
    assert_eq!(check(PAGE, count, PAGE, PAGE, 0, Some(count)), None, "missing page");
    assert_eq!(check(0, count, PAGE, PAGE, PAGE, Some(count)), None, "repeated page");
    assert_eq!(check(0, count, PAGE - 1, PAGE - 1, 0, None), None, "short page");
    assert_eq!(check(0, count, PAGE, PAGE - 1, 0, None), None, "cut page");
    assert_eq!(check(0, count, PAGE, PAGE + 1, 0, None), None, "one byte more");
    assert_eq!(check(2 * PAGE, count, 6, 6, 2 * PAGE, Some(count)), None, "longer than the rest");
    assert_eq!(check(PAGE, count + 1, PAGE, PAGE, PAGE, Some(count)), None, "changed total");
    assert_eq!(check(0, count + 1, PAGE, PAGE, 0, None), None, "past the maximum");
    assert_eq!(check(0, 0, 0, 0, 0, None), None, "empty");
    assert_eq!(check(count, count, 0, 0, count, Some(count)), None, "past the end");
    assert_eq!(check_page(&header(0, 1, 1)[..11], 1, 0, None, 1), None);
    assert_eq!(check_page(&[&header(0, 1, 1)[..], &[0]].concat(), 1, 0, None, 1), None);
    assert_eq!(check_page(&header(0, 1, 1), 1, 0, None, 1), Some(1));
}

#[test]
fn two_pages_are_on_the_way_and_one_while_the_total_is_unknown() {
    let page = |offset, done, total| next_page(offset, done, total);
    let full = PAGE as u32;
    assert_eq!(page(0, 0, None), Some((full, true)));
    assert_eq!(page(PAGE, 0, None), Some((full, false)));
    let total = Some(3 * PAGE + 7);
    assert_eq!(page(0, 0, total), Some((full, true)));
    assert_eq!(page(PAGE, 0, total), Some((full, true)));
    assert_eq!(page(2 * PAGE, 0, total), Some((full, false)));
    assert_eq!(page(2 * PAGE, PAGE, total), Some((full, true)));
    assert_eq!(page(3 * PAGE, PAGE, total), Some((7, false)));
    assert_eq!(page(3 * PAGE, 2 * PAGE, total), Some((7, true)));
    assert_eq!(page(3 * PAGE + 7, 3 * PAGE + 7, total), None);
    assert_eq!(page(4 * PAGE, 3 * PAGE + 7, total), None);
    assert_eq!(page(0, 0, Some(0)), None);
    assert_eq!(page(0, 0, Some(1)), Some((1, true)));
}

#[test]
fn eight_imports_and_256_mib_are_reserved_once_and_given_back_once() {
    let mut admission = Admission::new(8, 256 << 20);
    let tickets: Vec<u64> = (0..8).map(|_| admission.take().unwrap()).collect();
    assert_eq!(admission.take(), None);
    assert!(!admission.reserve(tickets[0], 0));
    assert!(!admission.reserve(tickets[0], (128 << 20) + 1));
    assert!(admission.reserve(tickets[0], 128 << 20));
    assert!(!admission.reserve(tickets[0], 1), "reserved twice");
    assert!(admission.reserve(tickets[1], 128 << 20));
    assert!(!admission.reserve(tickets[2], 1), "past the shared budget");
    admission.finish(tickets[0]);
    admission.finish(tickets[0]);
    assert!(!admission.reserve(tickets[0], 1), "reserved after giving back");
    assert!(admission.reserve(tickets[2], 128 << 20));
    assert!(!admission.reserve(tickets[3], 1), "given back twice");
    assert!(admission.take().is_some());
    assert_eq!(admission.take(), None);
}

#[test]
fn threads_never_pass_the_limits() {
    let admission = std::sync::Mutex::new(Admission::new(8, 40));
    std::thread::scope(|scope| {
        for _ in 0..16 {
            scope.spawn(|| {
                for _ in 0..2000 {
                    let Some(ticket) = admission.lock().unwrap().take() else { continue };
                    let reserved = admission.lock().unwrap().reserve(ticket, 10);
                    std::thread::yield_now();
                    assert!(!reserved || !admission.lock().unwrap().reserve(ticket, 10));
                    admission.lock().unwrap().finish(ticket);
                }
            });
        }
    });
    let mut admission = admission.into_inner().unwrap();
    let tickets: Vec<u64> = (0..8).map(|_| admission.take().unwrap()).collect();
    assert_eq!(admission.take(), None);
    assert!(admission.reserve(tickets[0], 40));
}

#[test]
fn eight_failures_within_a_minute_stop_connections() {
    let mut client = Admission::new(8, 256 << 20);
    for at in 0..8 {
        assert!(client.allows_connection(f64::from(at)));
        let failures = client.record_failure(f64::from(at));
        assert_eq!(failures[at as usize].to_le_bytes(), f64::from(at).to_le_bytes());
    }
    assert!(!client.allows_connection(59.99));
    assert!(client.allows_connection(60.0));
    assert_eq!(client.record_failure(60.0).len(), 8);
    assert!(!client.allows_connection(60.0));
    assert!(client.allows_connection(61.0));
    let failures = client.record_failure(60.5);
    assert_eq!(failures.len(), 8);
    assert_eq!(failures[7], 60.5);
    assert!(!client.allows_connection(-100.0), "time going backwards keeps every failure");
    assert_eq!(client.record_failure(500.0), [500.0]);
    let mut together = Admission::new(8, 256 << 20);
    for _ in 0..8 {
        together.record_failure(100.0);
    }
    assert!(!together.allows_connection(100.0));
    assert!(together.allows_connection(161.0));
    assert!(client.allows_connection(100.0));
}

#[test]
fn a_hostile_reply_or_a_lost_helper_after_the_whole_file_blames_it() {
    for (failure, before, after) in [
        (Failure::HostileReply, true, true),
        (Failure::Timeout, false, true),
        (Failure::Crash, false, true),
        (Failure::Other, false, false),
    ] {
        assert_eq!(blames_file(failure, false), before, "{failure:?}");
        assert_eq!(blames_file(failure, true), after, "{failure:?}");
    }
}

#[test]
fn file_format_checks_extension_and_mime() {
    assert_eq!(file_format(b"usdz", b"application/octet-stream"), Some("usdz"));
    assert_eq!(file_format(b"stl", b""), Some("stl"));
    assert_eq!(file_format(b"", b"model/vnd.usdz+zip"), Some("usdz"));
    assert_eq!(file_format(b"", b"model/obj"), Some("obj"));
    assert_eq!(file_format(b"jpg", b"model/obj"), None);
    assert_eq!(file_format(b"glb", b"model/gltf-binary"), None);
    assert_eq!(file_format(b"glb", b""), None);
    for ext in ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply"] {
        assert_eq!(file_format(ext.as_bytes(), b""), Some(ext), "{ext}");
    }
    for format in ["glb", "gltf", "usdz", "obj"] {
        assert!(format_limits(1, format.as_bytes()).is_some(), "{format}");
    }
    for format in ["glb", "gltf"] {
        assert!(format_limits(2, format.as_bytes()).is_some(), "{format}");
    }
}
