pub fn follow<Id: PartialEq>(
    mut current: Id,
    mut changed: impl FnMut() -> bool,
    mut default: impl FnMut() -> Id,
    mut tell: impl FnMut(),
) {
    while changed() {
        let next = default();
        if next != current {
            current = next;
            tell();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_same_default_is_told_once() {
        let mut next = [Some("a"), Some("b"), Some("b"), None, None].into_iter();
        let mut changes = 5;
        let mut told = 0;
        follow(
            Some("a"),
            || {
                changes -= 1;
                changes >= 0
            },
            || next.next().unwrap(),
            || told += 1,
        );
        assert_eq!(told, 2);
    }
}
