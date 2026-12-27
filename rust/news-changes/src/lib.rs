#![forbid(unsafe_code)]

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum Identity {
    Post { peer: i64, namespace: i32, id: i32 },
    Album { peer: i64, key: i64 },
    Interests,
    Loading,
    Empty,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Row {
    pub identity: Identity,
    pub feedback: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Changes {
    pub deleted: Vec<usize>,
    pub inserted: Vec<usize>,
    pub retained: Vec<(usize, usize)>,
    pub save_visible: bool,
}

#[derive(Default)]
struct Positions {
    last: [Option<usize>; 2],
    shared: bool,
}

pub fn changes(left: &[Row], right: &[Row], preserves_prepends: bool) -> Changes {
    let mut index = HashMap::<Identity, Positions>::with_capacity(left.len());
    for (i, row) in left.iter().enumerate() {
        index.entry(row.identity).or_default().last[row.feedback as usize] = Some(i);
    }

    let mut shared = Vec::new();
    let mut matches: Vec<(usize, usize, Option<usize>)> = Vec::new();
    let mut tails: Vec<usize> = Vec::new();
    for (j, row) in right.iter().enumerate() {
        let Some(positions) = index.get_mut(&row.identity) else {
            continue;
        };
        if preserves_prepends {
            positions.shared = true;
            shared.push(j);
        }
        let Some(i) = positions.last[row.feedback as usize] else {
            continue;
        };
        let k = tails.partition_point(|&p| matches[p].0 < i);
        let previous = k.checked_sub(1).map(|p| tails[p]);
        if k == tails.len() {
            tails.push(matches.len());
        } else {
            tails[k] = matches.len();
        }
        matches.push((i, j, previous));
    }
    let save_visible = preserves_prepends
        && (shared.first().is_some_and(|&j| j > 0)
            || shared.into_iter().map(|j| right[j].identity).ne(left
                .iter()
                .map(|row| row.identity)
                .filter(|id| index[id].shared)));

    let mut retained = Vec::with_capacity(tails.len());
    let mut cursor = tails.last().copied();
    while let Some(p) = cursor {
        let (i, j, previous) = matches[p];
        retained.push((i, j));
        cursor = previous;
    }
    retained.reverse();

    let mut deleted = Vec::with_capacity(left.len() - retained.len());
    let mut inserted = Vec::with_capacity(right.len() - retained.len());
    let (mut old, mut new) = (0, 0);
    for &(i, j) in &retained {
        deleted.extend(old..i);
        inserted.extend(new..j);
        old = i + 1;
        new = j + 1;
    }
    deleted.extend(old..left.len());
    inserted.extend(new..right.len());
    Changes {
        deleted,
        inserted,
        retained,
        save_visible,
    }
}
