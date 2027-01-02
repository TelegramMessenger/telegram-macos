use super::*;
use language::{Call, input, list, record};
use loom_compiler::language::Fields;
use std::collections::BTreeSet;

const GROUP: [&str; 13] = [
    "changeInfo",
    "deleteMessages",
    "banUsers",
    "inviteUsers",
    "pinMessages",
    "manageCalls",
    "anonymous",
    "addAdmins",
    "postStories",
    "editStories",
    "deleteStories",
    "manageRanks",
    "manageWelcomeMessages",
];
const BROADCAST: [&str; 13] = [
    "changeInfo",
    "postMessages",
    "editMessages",
    "deleteMessages",
    "manageCalls",
    "inviteUsers",
    "addAdmins",
    "postStories",
    "editStories",
    "deleteStories",
    "manageDirect",
    "banUsers",
    "manageWelcomeMessages",
];
const CHANGES: Option<&[&str]> = Some(&["changeInfo"]);

fn info(kind: &str, mine: Option<&[&str]>, bot: bool, guard: bool) -> Value {
    let mask = match kind {
        "broadcast" => list(BROADCAST),
        "forum" => list(GROUP.into_iter().chain(["manageTopics"])),
        _ => list(GROUP),
    };
    record([
        ("ready", true.into()),
        ("kind", kind.into()),
        ("creator", mine.is_none().into()),
        ("canAddAdmins", mine.is_some().into()),
        ("mine", mine.map(|a| list(a.iter().copied())).unwrap_or(Value::Null)),
        ("mask", mask),
        ("groupMask", list(GROUP)),
        ("inviteRestricted", false.into()),
        ("title", "Lab News".into()),
        ("guardBot", false.into()),
        (
            "admin",
            record([
                ("id", "77".into()),
                ("title", "Alex".into()),
                ("bot", bot.into()),
                ("guardBot", guard.into()),
                ("deleted", false.into()),
                ("me", false.into()),
            ]),
        ),
    ])
}

fn creator(kind: &str) -> Value {
    info(kind, None, false, false)
}

fn open(data: Value, rights: Option<&[&str]>, editable: bool, rank: Option<&str>) -> Page {
    let s = screen("FeatureScreensUI", "channel.admin");
    assert_eq!(s.document.meta.get("presentation"), Some(&"modal".into()));
    assert_eq!(s.document.meta.get("analytics"), Some(&"peer_info.admins.rights".into()));
    let calls = bindings(
        &s,
        &[
            "channelAdmin.info",
            "peers.get",
            "ui.unsaved",
            "channelAdmin.twoStep",
            "channelAdmin.upgradeForTransfer",
            "channelAdmin.update",
            "channelAdmin.addMember",
            "channelAdmin.joinRequests",
            "channelAdmin.addGroupAdmin",
            "channelAdmin.removeGroupAdmin",
            "channelAdmin.upgrade",
            "channelAdmin.checkTransfer",
            "channelAdmin.transfer",
            "ui.open",
            "ui.ask",
            "ui.confirm",
            "ui.choose",
            "ui.info",
            "ui.toast",
            "ui.done",
            "ui.success",
            "time.sleep",
        ],
    );
    let member = record([
        ("kind", if rights.is_some() { "member" } else { "none" }.into()),
        ("admin", rights.is_some().into()),
        ("rights", rights.map(|r| list(r.iter().copied())).unwrap_or(Value::Null)),
        ("editable", editable.into()),
    ]);
    let initial = rank.map(Value::from).unwrap_or(Value::Null);
    let state = [
        ("peerId", "10".into()),
        ("adminId", "77".into()),
        ("participant", member),
        ("rank", initial.clone()),
        ("initialRank", initial),
        ("rankText", rank.unwrap_or("").into()),
    ];
    let mut p = Page::open(&s.document, Trust::App, &state, &calls, Default::default());
    let (slot, generation, _) = subscription(&p, "channelAdmin.info");
    let (empty, first, args) = subscription(&p, "peers.get");
    assert_eq!(args, [Value::list(vec![])]);
    if data == Value::Null {
        p.session.step(&[Event::Source { slot: empty, generation: first, value: input(&Value::list(vec![])) }]).unwrap();
        assert_eq!(p.value("loaded"), false.into());
    }
    let data = if data == Value::Null { creator("broadcast") } else { data };
    p.session.step(&[Event::Source { slot, generation, value: input(&data) }]).unwrap();
    let (slot, generation, args) = subscription(&p, "peers.get");
    assert_eq!(args, [list(["77"])]);
    let admins = list([record([
        ("id", "77".into()),
        ("avatar", "peer:77".into()),
        ("title", "Alex".into()),
        ("status", "online".into()),
        ("statusColor", "accent".into()),
    ])]);
    p.session.step(&[Event::Source { slot, generation, value: input(&admins) }]).unwrap();
    p
}

fn request(p: &Page, name: &str) -> Call {
    let mut calls = p.calls();
    calls.retain(|c| c.name != "time.sleep");
    assert_eq!(calls.len(), 1, "expected {name}");
    let c = calls.remove(0);
    assert_eq!(c.name, name);
    c
}

fn action(p: &Page, name: &str) -> Vec<Value> {
    let calls: Vec<_> = p.performed().into_iter().filter(|a| a.0 == name).collect();
    assert_eq!(calls.len(), 1, "expected {name}, saw {:?}", p.performed());
    calls.into_iter().next().unwrap().1
}

fn button(title: &str, loading: bool) -> Value {
    record([("title", title.into()), ("enabled", true.into()), ("loading", loading.into())])
}

fn flags(actual: &Value, want: &[&str]) {
    assert_eq!(
        actual.as_list().unwrap().iter().map(|v| v.as_str().unwrap()).collect::<BTreeSet<_>>(),
        want.iter().copied().collect()
    );
}

#[test]
fn broadcast_creator_edits_rights_and_saves() {
    let mut p = open(creator("broadcast"), Some(&["changeInfo", "postMessages", "inviteUsers"]), true, None);
    assert_eq!(p.value("button"), button("Modal.Save", false));
    for id in [
        "admin",
        "changeInfo",
        "messages",
        "stories",
        "manageDirect",
        "inviteUsers",
        "manageCalls",
        "manageWelcomeMessages",
        "addAdmins",
        "dismiss",
    ] {
        assert!(p.find(id).is_some(), "{id}");
    }
    for id in ["rank", "banUsers", "transfer", "sub.postMessages"] {
        assert!(p.find(id).is_none(), "{id}");
    }
    p.tap("messages");
    assert!(p.find("sub.postMessages").is_some());
    p.tap("sub.editMessages");
    flags(&p.value("edits"), &["changeInfo", "postMessages", "inviteUsers", "editMessages"]);
    p.tap("messages.switch");
    flags(&p.value("edits"), &["changeInfo", "postMessages", "inviteUsers", "editMessages", "deleteMessages"]);
    p.tap("messages.switch");
    flags(&p.value("edits"), &["changeInfo", "inviteUsers"]);
    p.tap("changeInfo");
    flags(&p.value("edits"), &["inviteUsers"]);
    p.handle("primary", &[]);
    let save = request(&p, "channelAdmin.update");
    assert_eq!(save.arguments[2..], [list(["inviteUsers"]), Value::Null, false.into()]);
    assert!(p.find("changeInfo").is_some());
    p.handle("primary", &[]);
    assert!(p.calls().is_empty());
    p.answer(&save, Err("userBlocked".into()));
    assert_eq!(action(&p, "ui.info")[0], "Channel.ErrorAddBlocked".into());
    assert_eq!(p.value("updating"), false.into());
    p.handle("primary", &[]);
    p.reply(&request(&p, "channelAdmin.update"), Value::Null);
    action(&p, "ui.done");
}

#[test]
fn empty_peer_query_waits_for_admin_info() {
    let p = open(Value::Null, CHANGES, true, None);
    assert_eq!(p.value("loaded"), true.into());
}

#[test]
fn all_rights_transfer_and_dismiss() {
    let mut p = open(creator("broadcast"), Some(&BROADCAST), true, None);
    p.tap("transfer");
    assert_eq!(
        action(&p, "ui.confirm")[..2],
        ["transferConfirmed".into(), "Channel.Admin.TransferOwnership.Confirm.Channel.Title".into()]
    );
    p.handle("transferConfirmed", &[]);
    p.answer(&request(&p, "channelAdmin.checkTransfer"), Err("cancelled".into()));
    assert!(p.performed().is_empty());
    p.handle("transferConfirmed", &[]);
    p.answer(&request(&p, "channelAdmin.checkTransfer"), Err("requestPassword".into()));
    let transfer = action(&p, "channelAdmin.transfer");
    assert_eq!(transfer[2], "transferred".into());
    assert_eq!(transfer[5].string("limitExceeded"), Some("Login.FloodWait"));
    assert_eq!(transfer[5].string("adminsTooMuch"), Some("Channel.TransferOwner.ErrorAdminsTooMuch"));
    p.handle("transferred", &[]);
    assert_eq!(action(&p, "ui.success"), [2.into()]);
    action(&p, "ui.done");
    p.handle("transferChecked", &["twoStepAuthMissing".into()]);
    assert_eq!(
        action(&p, "ui.choose"),
        [
            "transferChoice".into(),
            "Channel.TransferOwner.Error.Text".into(),
            "Channel.TransferOwner.Error.Enable2FA".into(),
            "Channel.TransferOwner.Error.Title".into()
        ]
    );
    p.handle("transferChecked", &["adminsTooMuch".into()]);
    assert_eq!(action(&p, "ui.choose")[2], "".into());
    p.handle("transferChoice", &[1.into()]);
    action(&p, "ui.done");
    action(&p, "channelAdmin.twoStep");
    p.tap("dismiss");
    p.reply(&request(&p, "ui.ask"), record([("ok", true.into())]));
    let update = request(&p, "channelAdmin.update");
    assert_eq!(update.arguments[2], Value::Null);
    p.reply(&update, Value::Null);
    action(&p, "ui.done");
}

#[test]
fn save_waits_for_reply_and_recovers_after_errors() {
    let mut p = open(creator("group"), CHANGES, true, None);
    p.tap("banUsers");
    p.handle("primary", &[]);
    let save = request(&p, "channelAdmin.upgrade");
    assert_eq!(p.value("button"), button("Modal.Save", true));
    p.handle("primary", &[]);
    assert!(p.calls().is_empty() && p.performed().is_empty());
    p.handle("open", &["transfer".into()]);
    assert!(p.calls().is_empty() && p.performed().is_empty());
    p.tap("dismiss");
    assert!(p.calls().is_empty() && p.performed().is_empty());
    p.answer(&save, Err("convert.generic".into()));
    assert_eq!(p.value("button"), button("Modal.Save", false));
    assert_eq!(action(&p, "ui.info")[0], "UnknownError".into());
    p.handle("primary", &[]);
    p.answer(&request(&p, "channelAdmin.upgrade"), Err("notMember".into()));
    assert_eq!(action(&p, "ui.info")[0], "MemberTagActions.NotMember".into());
    p.handle("primary", &[]);
    assert_eq!(p.value("button").field("loading"), &Value::from(true));
    p.reply(&request(&p, "channelAdmin.upgrade"), Value::Null);
    action(&p, "ui.done");
    assert_eq!(p.value("button").field("loading"), &Value::from(true));
}

#[test]
fn read_only_supergroup_and_forum_rank_editing() {
    let mut p = open(info("supergroup", Some(&["changeInfo", "addAdmins"]), false, false), CHANGES, false, Some("Boss"));
    assert_eq!(p.value("button"), button("Modal.OK", false));
    assert!(p.find("rank").is_none() && p.find("dismiss").is_none());
    assert_eq!(p.property(p.find("rank-shown").unwrap(), PropKey::Text), Some("Boss".into()));
    for id in [
        "changeInfo",
        "deleteMessages",
        "banUsers",
        "inviteUsers",
        "pinMessages",
        "stories",
        "manageCalls",
        "manageWelcomeMessages",
        "anonymous",
        "addAdmins",
    ] {
        assert!(p.find(id).is_some(), "{id}");
    }
    for id in ["banUsers", "stories.switch"] {
        p.tap(id);
        assert_eq!(action(&p, "ui.toast")[0], "Channel.Admin.CantEdit".into());
    }
    assert_eq!(p.value("edits"), Value::Null);
    for (input, text, rank) in [("Chief 🙂", "Chief ", "Chief"), (" Chief 🙂 Mod ", " Chief  Mod ", "Chief  Mod")] {
        let mut p = open(creator("forum"), CHANGES, true, Some("Boss"));
        assert!(p.find("manageTopics").is_some() && p.find("stories").is_some());
        type_text(&mut p, "rank", input);
        assert_eq!(p.value("rankText"), text.into());
        assert_eq!(p.value("rank"), rank.into());
        assert_eq!(p.property(p.find("rank").unwrap(), PropKey::Binding), Some(text.into()));
        p.handle("primary", &[]);
        assert_eq!(request(&p, "channelAdmin.update").arguments[2..], [list(["changeInfo"]), rank.into(), false.into()]);
    }
}

#[test]
fn new_admin_added_first_unless_bot() {
    let mut p = open(creator("supergroup"), None, true, None);
    p.handle("primary", &[]);
    p.reply(&request(&p, "channelAdmin.addMember"), Value::Null);
    let expected: Vec<_> = GROUP.into_iter().filter(|v| !["addAdmins", "anonymous"].contains(v)).collect();
    flags(&request(&p, "channelAdmin.update").arguments[2], &expected);
    let mut p = open(creator("supergroup"), None, true, None);
    p.handle("primary", &[]);
    p.answer(&request(&p, "channelAdmin.addMember"), Err("restricted".into()));
    assert!(p.calls().is_empty());
    action(&p, "ui.done");
    let mut p = open(info("broadcast", Some(&["changeInfo", "postMessages", "addAdmins"]), true, false), None, true, None);
    assert!(p.find("changeInfo").is_some() && p.find("messages").is_some() && p.find("stories").is_none());
    p.handle("primary", &[]);
    flags(&request(&p, "channelAdmin.update").arguments[2], &["changeInfo", "postMessages"]);
}

#[test]
fn basic_group_saves_with_or_without_upgrade_and_removes_member() {
    let mut p = open(creator("group"), None, true, None);
    assert!(p.find("rank").is_some() && p.find("pinMessages").is_some());
    assert!(p.find("stories").is_none() && p.find("transfer").is_none());
    for (tap, call, error) in [
        ("", "channelAdmin.addGroupAdmin", "failed"),
        ("anonymous", "channelAdmin.upgrade", "failed"),
        ("anonymous", "channelAdmin.addGroupAdmin", "failed"),
        ("banUsers", "channelAdmin.upgrade", "convert.generic"),
    ] {
        if !tap.is_empty() {
            p.tap(tap);
        }
        p.handle("primary", &[]);
        let save = request(&p, call);
        if tap == "anonymous" && call == "channelAdmin.upgrade" {
            assert!(save.arguments[2].as_list().unwrap().contains(&"anonymous".into()));
        }
        p.answer(&save, Err(error.into()));
        assert_eq!(action(&p, "ui.info")[0], "UnknownError".into());
    }
    p.handle("primary", &[]);
    p.answer(&request(&p, "channelAdmin.upgrade"), Err("convert.tooManyChannels".into()));
    assert_eq!(action(&p, "ui.open")[0], "channel.inactive".into());
    assert!(p.find("dismiss").is_none());
    let mut p = open(creator("group"), CHANGES, true, None);
    p.tap("dismiss");
    p.reply(&request(&p, "ui.ask"), record([("ok", true.into())]));
    request(&p, "channelAdmin.removeGroupAdmin");
}

#[test]
fn guard_bot_join_requests() {
    let mut p = open(info("supergroup", None, true, true), CHANGES, true, None);
    p.tap("joinRequests");
    let confirm = action(&p, "ui.confirm");
    assert_eq!(confirm[0], "approveMembers".into());
    assert_eq!(confirm[2], "Channel.Admin.ApproveMembersInfo".into());
    p.handle("approveMembers", &[]);
    let approve = request(&p, "channelAdmin.joinRequests");
    assert_eq!(approve.arguments[2..], [true.into()]);
    p.reply(&approve, Value::Null);
    p.tap("joinRequests");
    let disable = request(&p, "channelAdmin.joinRequests");
    assert_eq!(disable.arguments[2..], [false.into()]);
    p.reply(&disable, Value::Null);
    p.tap("joinRequests");
    p.handle("approveMembers", &[]);
    p.reply(&request(&p, "channelAdmin.joinRequests"), Value::Null);
    p.handle("primary", &[]);
    assert_eq!(request(&p, "channelAdmin.joinRequests").arguments[2..], [true.into()]);
    assert!(open(info("broadcast", None, true, true), CHANGES, true, None).find("joinRequests").is_none());
}

#[test]
fn requested_right_labels_for_groups_channels_and_bots() {
    let screen = screen("FeatureScreensUI", "channel.admin.message");
    let mut page = Page::open(&screen.document, Trust::App, &[], &[], Default::default());
    let mut label = |rights: &[&str], group: bool, bot: bool| {
        let request = record([
            ("rights", list(rights.iter().copied())),
            ("group", group.into()),
            ("restricted", false.into()),
            ("bot", bot.into()),
        ]);
        page.handle("describe", &[request]);
        page.value("message").text()
    };
    assert_eq!(label(&["inviteUsers"], true, false), "Channel.EditAdmin.PermissionInviteViaLink");
    assert_eq!(label(&[], true, false), "");
    assert_eq!(label(&["inviteUsers"], false, false), "Channel.EditAdmin.PermissionInviteSubscribers");
    assert_eq!(label(&["changeInfo"], true, false), "Group.EditAdmin.Permission.ChangeInfo");
    assert_eq!(label(&["changeInfo"], false, false), "Channel.EditAdmin.Permission.ChangeInfo");
    for group in [true, false] {
        assert_eq!(label(&["manageWelcomeMessages"], group, false), "Channel.EditAdmin.Permission.ManageWelcomeMessages");
        assert_eq!(label(&["manageWelcomeMessages"], group, true), "Channel.EditAdmin.Permission.SendWelcomeMessages");
    }
}

#[test]
fn group_transfer_stays_busy_until_upgrade_and_cancels_on_close() {
    let mut p = open(creator("group"), Some(&GROUP), true, None);
    p.tap("addAdmins");
    p.tap("transfer");
    assert_eq!(action(&p, "ui.confirm")[0], "transferConfirmed".into());
    p.handle("transferConfirmed", &[]);
    let check = request(&p, "channelAdmin.checkTransfer");
    let row = p.find("transfer").unwrap();
    assert_eq!(p.value("busy"), "transfer".into());
    assert_eq!(p.property(row, PropKey::Busy), Some(true.into()));
    assert_eq!(p.property(row, PropKey::Disabled).unwrap_or(false.into()), false.into());
    for event in ["transfer", "transferConfirmed", "primary", "dismiss"] {
        match event {
            "transfer" | "dismiss" => p.tap(event),
            _ => p.handle(event, &[]),
        }
        assert!(p.calls().is_empty() && p.performed().is_empty());
        assert!(p.session.awaiting(check.request, check.branch));
    }
    p.answer(&check, Err("requestPassword".into()));
    assert_eq!(p.performed(), [("channelAdmin.upgradeForTransfer".into(), vec!["10".into(), "transferUpgraded".into()])]);
    assert_eq!(p.value("busy"), "transfer".into());
    assert_eq!(p.property(p.find("transfer").unwrap(), PropKey::Busy), Some(true.into()));
    p.handle("transferUpgraded", &["".into()]);
    assert_eq!(p.value("busy"), "".into());
    assert_eq!(p.property(p.find("transfer").unwrap(), PropKey::Busy), Some(false.into()));
    assert_eq!(action(&p, "channelAdmin.transfer")[2], "transferred".into());

    p.handle("transferConfirmed", &[]);
    p.answer(&request(&p, "channelAdmin.checkTransfer"), Err("adminsTooMuch".into()));
    assert_eq!(p.value("busy"), "".into());
    assert_eq!(action(&p, "ui.choose")[1], "Group.TransferOwner.ErrorAdminsTooMuch".into());
    p.handle("transferConfirmed", &[]);
    p.answer(&request(&p, "channelAdmin.checkTransfer"), Err("requestPassword".into()));
    assert_eq!(p.value("busy"), "transfer".into());
    p.handle("transferUpgraded", &["convert.generic".into()]);
    assert_eq!(p.value("busy"), "".into());
    assert_eq!(action(&p, "ui.info")[0], "UnknownError".into());

    p.handle("transferConfirmed", &[]);
    let last = request(&p, "channelAdmin.checkTransfer");
    assert!(p.session.awaiting(last.request, last.branch));
    p.session.cancel_awaits();
    assert!(!p.session.awaiting(last.request, last.branch));
    p.answer(&last, Err("requestPassword".into()));
    assert!(p.calls().is_empty() && p.performed().is_empty());
}
