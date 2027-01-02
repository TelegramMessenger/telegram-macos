use loom_mini_app_rules::{json, reply, rules};

fn payload(text: &str) -> Option<json::Json> {
    json::object(text.as_bytes())
}

#[test]
fn a_number_is_not_a_truth_value_and_a_truth_value_is_not_a_number() {
    let answer = |text| rules::verify_age(payload(text).as_ref(), 18, true);
    assert_eq!(answer(r#"{"passed":true,"age":18}"#), Some(true));
    assert_eq!(answer(r#"{"passed":1,"age":18}"#), None);
    assert_eq!(answer(r#"{"passed":true,"age":true}"#), None);
}

#[test]
fn a_result_is_written_back_with_its_keys_in_order() {
    let event = reply::custom_method_invoked("7", r#"{"b":1.50,"a10":[true,null,],"a9":"x/y"}"#);
    assert_eq!(event.data, r#"{"req_id":"7","result":{"a9":"x\/y","a10":[true,null],"b":1.5}}"#);
}

#[test]
fn deep_nesting_ends_at_the_limit() {
    let nested = |depth: usize| "[".repeat(depth) + &"]".repeat(depth);
    assert!(json::parse(nested(512).as_bytes()).is_some());
    assert!(json::parse(nested(513).as_bytes()).is_none());
}

#[test]
fn photo_downloads_use_the_photo_notice() {
    for name in ["photo.avif", "Фото.AviF", "صورة.AVIF", "photo.JFIF", "photo.jpe", "drawing.BmP", "art.JXL", "anim.apng", "a.jif", "a.jfi", "a.pjpeg", "a.PJP"] {
        let url = "https://example.com/photo";
        let data = payload(&format!(r#"{{"url":"{url}","file_name":"{name}"}}"#));
        assert_eq!(
            rules::download_request(data.as_ref()),
            Some(rules::Download::File { url, file_name: name.to_owned(), kind: rules::DownloadKind::Photo })
        );
    }
    for name in ["photo.avif.zip", "photo.jfif.zip", "notjpe", "drawing.bmp.txt", "art.jxl.zip", "notapng"] {
        assert_eq!(rules::download_kind(name), rules::DownloadKind::File);
    }
}

#[test]
fn a_long_file_name_keeps_its_extension() {
    let name = rules::sanitize_download_file_name(&format!("{}.jpg", "a".repeat(400))).unwrap();
    assert_eq!(name.len(), 255);
    assert_eq!(rules::download_kind(&name), rules::DownloadKind::Photo);
}

#[test]
fn video_downloads_use_the_video_notice() {
    for name in ["clip.mp4", "clip.MOV", "a.3gp", "a.3G2", "a.qt", "a.mpg", "a.MPEG", "a.avi"] {
        let url = "https://example.com/video";
        let data = payload(&format!(r#"{{"url":"{url}","file_name":"{name}"}}"#));
        assert_eq!(
            rules::download_request(data.as_ref()),
            Some(rules::Download::File { url, file_name: name.to_owned(), kind: rules::DownloadKind::Video })
        );
    }
    for name in ["clip.mp4.zip", "a.3gp.txt", "notmpg", "a.mpegx"] {
        assert_eq!(rules::download_kind(name), rules::DownloadKind::File);
    }
}
