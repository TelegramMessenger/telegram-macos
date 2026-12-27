use crate::source::SkinWeights;

fn merge(joint: u16, weight: f32, pairs: &mut Vec<(u16, f32)>) {
    if !weight.is_finite() || weight <= 0.0 {
        return;
    }
    for pair in pairs.iter_mut() {
        if pair.0 == joint {
            pair.1 += weight;
            return;
        }
    }
    pairs.push((joint, weight));
}

fn strongest(pairs: &mut Vec<(u16, f32)>) -> ([u16; 4], [f32; 4]) {
    if pairs.len() > 4 {
        pairs.sort_by(|left, right| right.1.partial_cmp(&left.1).unwrap_or(std::cmp::Ordering::Equal));
        pairs.truncate(4);
    }
    let mut indices = [0u16; 4];
    let mut weights = [0f32; 4];
    let mut sum = 0f32;
    for (slot, pair) in pairs.iter().enumerate() {
        indices[slot] = pair.0;
        weights[slot] = pair.1;
        sum += pair.1;
    }
    if !(sum.is_finite() && sum > 1e-6) {
        return ([0; 4], [1.0, 0.0, 0.0, 0.0]);
    }
    (
        [indices[0], indices[1], indices[2], indices[3]],
        [weights[0] / sum, weights[1] / sum, weights[2] / sum, weights[3] / sum],
    )
}

pub fn packed(
    vertex_count: usize,
    components: usize,
    mut influence: impl FnMut(usize, usize) -> Option<(u16, f32)>,
) -> SkinWeights {
    let mut result = SkinWeights { indices: vec![0; vertex_count * 4], weights: vec![0.0; vertex_count * 4] };
    let mut pairs: Vec<(u16, f32)> = Vec::with_capacity(components);
    for vertex in 0..vertex_count {
        pairs.clear();
        for component in 0..components {
            if let Some((joint, weight)) = influence(vertex, component) {
                merge(joint, weight, &mut pairs);
            }
        }
        let (indices, weights) = strongest(&mut pairs);
        result.indices[vertex * 4..vertex * 4 + 4].copy_from_slice(&indices);
        result.weights[vertex * 4..vertex * 4 + 4].copy_from_slice(&weights);
    }
    result
}
