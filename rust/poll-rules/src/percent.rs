use std::cmp::Reverse;

pub fn nice_percent_i64(votes: &[i64], total: i64) -> Vec<i64> {
    let mut result = vec![0; votes.len()];
    if total <= 0 {
        return result;
    }
    let total = i128::from(total);
    let mut left = 100i128;
    let mut items = Vec::with_capacity(votes.len());
    for (&vote, percent) in votes.iter().zip(&mut result) {
        let scaled = i128::from(vote) * 100;
        let q = (scaled / total) as i64;
        let r = scaled % total;
        *percent = q;
        left -= i128::from(q);
        items.push((Reverse(r), q, items.len()));
    }
    if left > 0 && left <= votes.len() as i128 {
        items.sort_unstable();
        for tied in items.chunk_by(|a, b| (a.0, a.1) == (b.0, b.1)) {
            if tied[0].0 == Reverse(0) {
                break;
            }
            let equal = tied.len() as i128;
            if equal <= left {
                left -= equal;
                for &(_, _, place) in tied {
                    result[place] += 1;
                }
            }
        }
    }
    result
}

pub fn nice_percent(votes: &[i32], total: i32) -> Vec<i64> {
    let wide: Vec<i64> = votes.iter().map(|&v| i64::from(v)).collect();
    nice_percent_i64(&wide, i64::from(total))
}
