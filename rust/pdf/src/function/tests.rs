use super::*;
use crate::Lexer;
use std::cell::Cell;

const RANGE: &str = "/Range[-9 9 -9 9 -9 9]";

fn read(object: String) -> Function<'static> {
    let body = format!("%PDF-1.7\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n5 0 obj{object}endobj\n");
    let mut file = File::open(Box::leak(body.into_boxed_str()).as_bytes()).expect("file");
    let place = Lexer::new(b"[5 0 R]", true).next().expect("reference");
    let Object::Array(items) = place else { panic!("array") };
    Function::read(items.first(), &mut file).expect("function")
}

fn program(body: &str) -> Function<'static> {
    let length = body.len();
    read(format!("<</FunctionType 4/Domain[-2 2 0 1]{RANGE}/Length {length}>>stream\n{body}\nendstream "))
}

fn inputs() -> [Lanes; 2] {
    let mut first = std::array::from_fn(|i| i as f64 * 0.375 - 2.5);
    first[15] = f64::NAN;
    [first, std::array::from_fn(|i| (i * 7 % 16) as f64 * 0.0625)]
}

fn compare(body: &str, planned: bool) {
    let function = program(body);
    let row = function.row(2);
    assert_eq!(row.is_some(), planned, "{body}");
    let Some(mut row) = row else { return };
    let inputs = inputs();
    for work in [1 << 20, 600, 100, 39] {
        let polls = [Cell::new(0), Cell::new(0)];
        let stops = [0, 1].map(|i: usize| {
            let polls = &polls;
            move || {
                polls[i].set(polls[i].get() + 1);
                polls[i].get() > 9
            }
        });
        let [mut one, mut many] = [0, 1].map(|i| Budget::new(work, &stops[i]));
        function.prepare(&mut row, &inputs);
        for (lane, (&x, &y)) in inputs[0].iter().zip(&inputs[1]).enumerate() {
            let mut outputs = [[0.; OUTPUTS]; 2];
            let [left, right] = &mut outputs;
            let input = [x, y];
            let left = function.evaluate(&input, left, &mut one);
            let right = function.take(&row, lane, right, &mut many);
            let bits = |values: &[f64]| values.iter().map(|value| value.to_bits()).collect::<Vec<_>>();
            assert_eq!(bits(left), bits(right), "{body} {lane}");
            assert_eq!(one.left(), many.left(), "{body} {lane}");
        }
        assert_eq!(polls[0], polls[1], "{body}");
    }
}

#[test]
fn a_row_gives_the_colors_and_the_work_of_single_calls() {
    for body in [
        "{}",
        "{ 0 }",
        "{ 2 copy add 3 1 roll mul }",
        "{ 360 mul sin 2 div exch 360 mul cos 2 div add dup neg 1 index abs }",
        "{ 3 copy 9 index -1 index 2 0 roll 0 0 roll 1 }",
        "{ sqrt exch ln 1 index log exch 3 -4 roll 2 1 roll }",
        "{ 2 copy atan 3 1 roll 2 copy div 3 1 roll 0 div }",
        "{ 10 mul cvi exch 10 mul cvi 2 copy and 3 1 roll 2 copy xor 3 1 roll bitshift }",
        "{ 3 mod exch 2 idiv 2 copy exp 3 -1 roll round not }",
        "{ 2 3 add 4 mul 1 exch sub 3 1 roll }",
    ] {
        compare(body, true);
    }
}

#[test]
fn each_lane_takes_its_own_branch() {
    for body in [
        "{ 2 copy gt { 0 exch } { exch 1 } ifelse }",
        "{ dup .5 gt { pop 1 } if 0 }",
        "{ dup .5 gt { 1 index 0 lt { neg } { 2 mul dup } ifelse exch } if 0 0 }",
        "{ true { 1 } { pop pop pop } ifelse }",
        "{ 1 index 0 lt { .1 .2 .3 .4 } { .5 .6 .7 } ifelse }",
        "{ 1 index 0 lt { 20 1 roll 20 1 roll } if 1 }",
    ] {
        compare(body, true);
    }
}

#[test]
fn programs_without_a_fixed_stack_are_run_one_by_one() {
    for body in [
        "{ cvi index }",
        "{ 10 mul cvi copy }",
        "{ 1 roll }",
        "{ pop pop add }",
        "{ 1 index 0 lt { pop } if 3 1 roll 2 index }",
    ] {
        compare(body, false);
    }
    compare(&format!("{{ {} }}", "1 ".repeat(130)), false);
    compare(&format!("{{ {} }}", "1 pop ".repeat(1100)), false);
    let turns = "120 1 roll ".repeat(470);
    compare(&format!("{{ {} {turns} }}", "dup ".repeat(120)), false);
}

#[test]
fn bytes_of_a_table_with_two_inputs_are_mixed() {
    let whole = read(
        "<</FunctionType 0/Domain[0 1 0 1]/Range[0 255 0 255]/Size[2 2]/BitsPerSample 8/Length 8>>stream\nAaBbCcDd\nendstream ".into(),
    );
    let mut budget = Budget::new(1 << 20, &|| false);
    let mut output = [0.; OUTPUTS];
    assert_eq!(whole.evaluate(&[0.5, 0.5], &mut output, &mut budget), [66.5, 98.5]);
    assert_eq!(whole.evaluate(&[1., 0.], &mut output, &mut budget), [66., 98.]);
}
