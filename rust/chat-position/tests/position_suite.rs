#![forbid(unsafe_code)]
#![allow(non_snake_case)]

mod position_suite {
    pub mod support;
    mod change_location_tests;
    mod first_row_tests;
    mod highlight_and_stack_tests;
    mod input_and_lock_tests;
    mod intent_ledger_tests;
    mod jump_tests;
    mod keep_position_tests;
    mod lines_pages_motion_tests;
    mod opening_tests;
    mod pin_follow_tests;
    mod placement_tests;
    mod position_cost_tests;
    mod position_fuzz_tests;
    mod position_regression_tests;
    mod prompt_hold_tests;
    mod row_geometry_tests;
    mod units_tests;
}
