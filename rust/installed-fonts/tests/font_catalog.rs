#![forbid(unsafe_code)]

use telegram_installed_fonts::{Catalog, Face, Style};

#[test]
fn aliases_and_outline_availability_survive_index_growth() {
    let face = |has_outlines| Face {
        families: &["Desktop Sans", "Desktop Sans"],
        styles: &["Regular"],
        post_script: &["DesktopSans-Regular"],
        true_type: true,
        has_outlines,
    };
    let faces = [face(false), face(true)];
    let catalog = Catalog::new(&faces);
    assert_eq!(catalog.named("DesktopSans-Regular"), Some(0));
    assert_eq!(catalog.file(None, &["Desktop Sans"], Style::default()), Some(1));
}

#[test]
fn bold_italic_text_stays_bold_in_a_family_without_bold_italic() {
    let styles = [["Book"], ["Oblique"], ["SemiBold"], ["Bold"], ["Bold Oblique"]];
    let faces = styles.each_ref().map(|styles| Face {
        families: &["Sans"],
        styles,
        post_script: &[],
        true_type: true,
        has_outlines: true,
    });
    let choose =
        |count: usize, bold, italic| Catalog::new(&faces[..count]).file(None, &["Sans"], Style { bold, italic });
    assert_eq!([choose(2, true, true), choose(4, true, true), choose(5, true, true)], [Some(0), Some(3), Some(4)]);
    assert_eq!([choose(4, false, true), choose(4, true, false), choose(1, false, true)], [Some(1), Some(3), Some(0)]);
}
