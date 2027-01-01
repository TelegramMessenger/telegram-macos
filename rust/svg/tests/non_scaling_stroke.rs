use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<bool> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40' viewBox='0 0 10 10'>{body}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    let image = picture.image(2.0).expect("an image");
    (0..image.height).map(|row| image.pixels[(row * image.width + image.width / 2) * 4 + 3] > 127).collect()
}

fn rows(body: &str) -> Vec<usize> {
    painted(body).into_iter().enumerate().filter_map(|(row, is_painted)| is_painted.then_some(row)).collect()
}

#[test]
fn a_non_scaling_stroke_keeps_its_width_in_the_units_of_the_picture() {
    let hairline = "<path d='M0 5H10' stroke='red' stroke-width='1' vector-effect='non-scaling-stroke'/>";
    assert_eq!(rows(hairline), [39, 40]);
    let styled = "<path d='M0 5H10' style='stroke:red;stroke-width:1px;vector-effect:non-scaling-stroke'/>";
    assert_eq!(rows(styled), [39, 40]);
    let turned = "<g transform='scale(3 1)'><path d='M0 5H10' stroke='red' vector-effect='non-scaling-stroke'/></g>";
    assert_eq!(rows(turned), [39, 40]);
    assert_eq!(rows("<path d='M0 5H10' stroke='red'/>"), (36..44).collect::<Vec<_>>());
}

fn painted_rows(body: &str) -> Vec<usize> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='100' height='100' viewBox='0 0 1000 1000'>{body}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    let image = picture.image(2.0).expect("an image");
    (0..image.height).filter(|row| image.pixels[(row * image.width + image.width / 2) * 4 + 3] > 127).collect()
}

#[test]
fn a_clip_a_mask_and_a_filter_do_not_cut_a_non_scaling_stroke() {
    let line = "<path d='M100 500H900' stroke='red' stroke-width='20' vector-effect='non-scaling-stroke'/>";
    let all = "x='0' y='0' width='1000' height='1000'";
    let plain = painted_rows(line);
    assert_eq!(plain, (80..120).collect::<Vec<_>>());
    let clip = format!("<clipPath id='c'><rect {all}/></clipPath><g clip-path='url(#c)'>{line}</g>");
    assert_eq!(painted_rows(&clip), plain);
    let mask = format!("<mask id='m' maskUnits='userSpaceOnUse' {all}><rect {all} fill='white'/></mask><g mask='url(#m)'>{line}</g>");
    assert_eq!(painted_rows(&mask), plain);
    let filter = format!("<filter id='f' filterUnits='userSpaceOnUse' {all}><feOffset/></filter><g filter='url(#f)'>{line}</g>");
    assert_eq!(painted_rows(&filter), plain);
}

#[test]
fn a_flattened_element_has_no_non_scaling_stroke() {
    let flat = "<g transform='translate(5 5) scale(0 1)'><path d='M0 0V3' stroke='red' stroke-width='9' vector-effect='non-scaling-stroke'/></g>";
    assert_eq!(rows(flat), Vec::<usize>::new());
}
