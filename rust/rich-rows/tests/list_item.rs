//! One test for each pair of neighbouring blocks inside a list item. Quotes, code, tables, formulas
//! and dividers all reach Rust as `Other`.

use telegram_rich_rows::{Block, item_spacing};

macro_rules! pairs {
    ($($name:ident: $upper:expr, $lower:expr => $gap:expr;)*) => {
        $(
            #[test]
            fn $name() {
                assert_eq!(item_spacing($upper, $lower), $gap);
            }
        )*
    };
}

const PARAGRAPH: Option<Block> = Some(Block::Paragraph);
const HEADING: Option<Block> = Some(Block::Heading);
const LIST: Option<Block> = Some(Block::List);
const BUTTONS: Option<Block> = Some(Block::ButtonRow);
const OTHER: Option<Block> = Some(Block::Other);
const PICTURE: Option<Block> = Some(Block::Media { credit: false });
const CREDITED_PICTURE: Option<Block> = Some(Block::Media { credit: true });
const MAP: Option<Block> = Some(Block::Map { credit: false });
const UNSUPPORTED: Option<Block> = Some(Block::Unsupported);

pairs! {
    paragraph_then_paragraph: PARAGRAPH, PARAGRAPH => 8.0;
    paragraph_then_quote: PARAGRAPH, OTHER => 8.0;
    quote_then_paragraph: OTHER, PARAGRAPH => 8.0;
    paragraph_then_code: PARAGRAPH, OTHER => 8.0;
    code_then_paragraph: OTHER, PARAGRAPH => 8.0;
    paragraph_then_nested_list: PARAGRAPH, LIST => 8.0;
    nested_list_then_paragraph: LIST, PARAGRAPH => 8.0;
    paragraph_then_table: PARAGRAPH, OTHER => 8.0;
    paragraph_then_formula: PARAGRAPH, OTHER => 8.0;
    paragraph_then_picture: PARAGRAPH, PICTURE => 8.0;
    paragraph_then_divider: PARAGRAPH, OTHER => 8.0;
    paragraph_then_heading: PARAGRAPH, HEADING => 12.0;
    heading_then_paragraph: HEADING, PARAGRAPH => 12.0;
    paragraph_then_button_row: PARAGRAPH, BUTTONS => 8.0;
    button_row_then_button_row: BUTTONS, BUTTONS => 8.0;
    picture_then_map_stack: PICTURE, MAP => 1.0;
    credit_adds_to_the_block_above_it: CREDITED_PICTURE, PARAGRAPH => 10.0;
    credit_adds_nothing_to_the_block_below_it: PARAGRAPH, CREDITED_PICTURE => 8.0;
    unsupported_keeps_its_own_gap: PARAGRAPH, UNSUPPORTED => 4.0;
    first_block_starts_at_the_top: None, HEADING => 0.0;
    after_the_last_block_nothing: HEADING, None => 0.0;
}
