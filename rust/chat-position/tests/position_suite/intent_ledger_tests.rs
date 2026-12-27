use telegram_chat_position::*;

#[test]
fn testSingleIntentsRespectConsumptionAndMintingAcrossBatches() {
    let mut ledger = IntentLedger::new();
    let first = Intent::new(ledger.mint_intent(), IntentKind::GoDown);
    assert_eq!(ledger.admit(&[first]), vec![first]);
    assert_eq!(ledger.admit(&[first]), vec![]);
    let third = Intent::new(IntentId(3), IntentKind::Reselect);
    let fifth = Intent::new(IntentId(5), IntentKind::ToOldest { animated: true });
    assert_eq!(ledger.admit(&[fifth, first, third, fifth]), vec![third, fifth]);
    assert_eq!(ledger.admit(&[third]), vec![]);
    assert_eq!(ledger.admit(&[]), vec![]);
    let ninth = Intent::new(
        IntentId(9),
        IntentKind::Jump(Jump::new(JumpTarget::Loaded(RowKey(42)), JumpPlacement::Center, None, false, None, true)),
    );
    assert_eq!(ledger.admit(&[ninth]), vec![ninth]);
    assert_eq!(ledger.admit(&[fifth, ninth]), vec![]);
    assert_eq!(ledger.mint_intent(), IntentId(10));
}
