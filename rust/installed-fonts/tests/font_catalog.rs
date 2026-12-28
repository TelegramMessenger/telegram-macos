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
    let catalog = Catalog::new(&faces).unwrap();
    assert_eq!(catalog.named("DesktopSans-Regular"), Some(0));
    assert_eq!(catalog.file(None, &["Desktop Sans"], Style::default()), Some(1));
}
