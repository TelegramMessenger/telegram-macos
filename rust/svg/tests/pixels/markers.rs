use super::support::{image, letters, rows_of};

const MARKER: &str = r#"markerWidth="2" markerHeight="1""#;
const RED: &str = r#"<rect width="9" height="9" fill="red"/>"#;

fn check_with<const ROWS: usize>(body: &str, rows: [&str; ROWS], marker: &str, content: &str) {
    let units = if marker.contains("Units") { "" } else { r#"markerUnits="userSpaceOnUse""# };
    let file = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 6 4" fill="none"><marker id="m" {units} {marker}>{content}</marker>{body}</svg>"#
    );
    let drawn = image(file).unwrap_or_else(|| panic!("no image of {body} {marker}"));
    let drawn: Vec<_> = rows_of(&drawn).iter().map(|row| letters(row)).collect();
    assert_eq!(drawn, rows, "{body} {marker}");
}

fn check_in<const ROWS: usize>(body: &str, rows: [&str; ROWS], marker: &str) {
    check_with(body, rows, marker, RED);
}

fn check<const ROWS: usize>(body: &str, rows: [&str; ROWS]) {
    check_in(body, rows, MARKER);
}

#[test]
fn markers_are_at_the_corners_of_a_line() {
    check(r#"<path d="M0 0h2v1h2v1" marker-start="url(#m)"/>"#, ["RR....", "......", "......", "......"]);
    check(r#"<path d="M0 0h2v1h2v1" marker-end="url(#m)"/>"#, ["......", "......", "....RR", "......"]);
    check(r#"<polyline points="0,0 2,1 0,2 4,3" marker-mid="url(#m)"/>"#, ["......", "..RR..", "RR....", "......"]);
    check(
        r#"<g style="marker:url(#m)"><line x1="1" y1="1" x2="4" y2="3"/><rect y="2" width="1" height="1"/></g>"#,
        ["......", ".RR...", "......", "....RR"],
    );
    check(
        r#"<polygon points="0,0 2,1 0,2" marker-mid="url(#m)"/><polygon points="4,0 4,3" marker-end="url(#m)"/>"#,
        ["....RR", "..RR..", "RR....", "......"],
    );
    check(
        r#"<path d="M0 0L2 1M4 0L4 3" marker-mid="url(#m)"/><path d="M0 2a1 1 0 0 1 2 0a1 1 0 0 0 2 1" marker-mid="url(#m)"/>"#,
        ["....RR", "..RR..", "..RR..", "......"],
    );
    check(
        r#"<path d="M0 0h2" marker="url(#m)"/><path d="M0 2h2" marker-end="url(#m)"/>"#,
        ["......", "......", "..RR..", "......"],
    );
    check(
        r##"<path d="M0 0h2v1" marker-end="url(#x)" marker-start="none"/><path d="M0 1h2" visibility="hidden" marker-end="url(#m)"/><clipPath id="c"><path d="M0 0h1v1h-1z" marker-end="url(#m)"/></clipPath><rect width="6" height="4" fill="#00f" clip-path="url(#c)"/>"##,
        ["B.....", "......", "......", "......"],
    );
}

#[test]
fn markers_follow_the_direction() {
    check_in(
        r#"<path d="M2 0v2" marker-start="url(#m)" marker-end="url(#m)"/>"#,
        [".R....", ".R....", ".R....", ".R...."],
        r#"markerWidth="2" markerHeight="1" orient="auto""#,
    );
    check_in(
        r#"<path d="M0 4L2 2L4 4" marker-mid="url(#m)"/>"#,
        ["......", "......", "..RR..", "......"],
        r#"markerWidth="2" markerHeight="1" orient="auto""#,
    );
    check_in(
        r#"<path d="M2 2h2" style="marker:url(#m)"/>"#,
        ["......", "RR....", "....RR", "......"],
        r#"markerWidth="2" markerHeight="1" orient="auto-start-reverse""#,
    );
    check_in(
        r#"<path d="M2 2h2" marker-end="url(#m)"/>"#,
        ["......", "..RR..", "......", "......"],
        r#"markerWidth="2" markerHeight="1" orient=".5turn""#,
    );
    check_in(
        r#"<path d="M4 2h-2z" marker-start="url(#m)"/>"#,
        ["......", "......", "...R..", "...R.."],
        r#"markerWidth="2" markerHeight="1" orient="100grad""#,
    );
    check_in(
        r#"<path d="M2 1h2v2h-2z" marker-end="url(#m)" transform="rotate(45 2 1)"/>"#,
        ["..RR..", "......", "......", "......"],
        r#"markerWidth="2" markerHeight="1" refY="1" orient="auto""#,
    );
    check_in(
        r#"<path d="M2 1c0 0 0 0 2 0c0 0 0 1 0 1z" marker-start="url(#m)"/>"#,
        ["......", "..RR..", "......", "......"],
        r#"markerWidth="2" markerHeight="1""#,
    );
}

#[test]
fn the_frame_of_a_marker() {
    let line = r#"<path d="M2 2h2" stroke-width="2" marker-end="url(#m)"/>"#;
    check_in(
        line,
        ["......", "......", "....RR", "....RR"],
        r#"markerWidth="1" markerHeight="1" markerUnits="strokeWidth""#,
    );
    check_with(
        line,
        ["......", "...RR.", "...RR.", "......"],
        r#"markerWidth="2" markerHeight="2" viewBox="0 0 10 10" refX="5" refY="5""#,
        r#"<rect width="10" height="10" fill="red"/>"#,
    );
    check_with(
        line,
        ["......", "...RR.", "...RR.", "......"],
        r#"markerWidth="2" markerHeight="2" viewBox="-5 -5 10 10" refX="center" refY="center""#,
        r#"<rect x="-9" y="-9" width="90" height="90" fill="red"/>"#,
    );
    check_in(
        line,
        ["......", "..RR..", "..RR..", "......"],
        r#"markerWidth="2" markerHeight="2" refX="right" refY="50%""#,
    );
    check_in(
        line,
        ["....RR", "....RR", "....RR", "....RR"],
        r#"markerWidth="1" markerHeight="1" overflow="visible" refY="2""#,
    );
    check_in(line, ["......"; 4], r#"markerWidth="0" markerHeight="1""#);
    check_in(
        line,
        ["......", "......", "....RR", "....RR"],
        r#"markerWidth="2" markerHeight="2" display="none" transform="scale(9)""#,
    );
    check(
        r#"<path d="M0 0h2" stroke-width="0" marker-end="url(#m)" opacity=".5"/>"#,
        ["..rr..", "......", "......", "......"],
    );
    check_with(
        r#"<path d="M0 0h2" fill="blue" stroke="lime" stroke-width=".01" stroke-opacity="0" marker-start="url(#m)"/>"#,
        ["GB....", "......", "......", "......"],
        MARKER,
        r#"<path d="M0 0h1v1h-1z" fill="context-stroke"/><path d="M1 0h1v1h-1z" fill="context-fill"/>"#,
    );
    check_with(
        r#"<g fill="blue"><path d="M0 0h2" marker-end="url(#m)"/></g>"#,
        ["..KK..", "......", "......", "......"],
        r##"markerWidth="2" markerHeight="1" fill="#000""##,
        r#"<path d="M0 0h9v9h-9z"/>"#,
    );
}

#[test]
fn a_marker_inside_of_itself_is_left_out() {
    let content = r##"<path d="M0 0h9v9h-9z" fill="red" style="marker:url(#m)"/><use href="#u"/><path id="u" d="M0 0h1v1" style="marker:url(#m)"/>"##;
    let body = r#"<path d="M0 0h2v2" style="marker:url(#m)"/>"#;
    check_with(body, ["RRRR..", "......", "..RR..", "......"], MARKER, content);
}
