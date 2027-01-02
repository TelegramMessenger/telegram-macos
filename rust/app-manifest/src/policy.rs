use crate::Manifest;
use loom_asset_values::{self as codec, Limits, Value as StoreValue};
use loom_strings::{equal, order};
use telegram_script_arguments::{Parameter, Value, check, message_id, peer_id};

pub const OPEN_CHAT_FUNCTION: &str = "plugin.openChat";
pub const MAX_SUBSCRIPTIONS: usize = 16;
pub const MAX_PENDING_CALLS: usize = 8;
pub const MAX_ARGUMENTS: usize = 8;
pub const MAX_EMIT_BYTES: usize = 2 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RequestKind {
    Read,
    Write,
    OpenChat,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DenyReason {
    UnknownFunction,
    PermissionDenied,
    InvalidArguments,
    ReadsUseSubscribe,
}

impl DenyReason {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::UnknownFunction => "unknownFunction",
            Self::PermissionDenied => "permissionDenied",
            Self::InvalidArguments => "invalidArguments",
            Self::ReadsUseSubscribe => "readsUseSubscribe",
        }
    }

    pub fn code(self) -> u8 {
        match self {
            Self::UnknownFunction => 2,
            Self::PermissionDenied => 3,
            Self::InvalidArguments => 4,
            Self::ReadsUseSubscribe => 5,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    Allow(RequestKind),
    Deny(DenyReason),
}

pub struct ReadTarget<'a> {
    pub permission: &'a str,
    pub parameters: &'a [Parameter],
}

pub enum CallTarget<'a> {
    Write { accepted_permissions: &'a [&'a str] },
    Read,
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Policy {
    grants: Vec<String>,
}

pub fn filter_grants(lists: &[&[&str]], allowed: &[&str]) -> Vec<String> {
    let Some((&first, rest)) = lists.split_first() else {
        return Vec::new();
    };
    let mut filtered: Vec<&str> = Vec::new();
    for &item in first {
        if !allowed.iter().any(|candidate| equal(item, candidate)) {
            continue;
        }
        if !rest.iter().all(|list| list.iter().any(|candidate| equal(item, candidate))) {
            continue;
        }
        if let Err(index) = filtered.binary_search_by(|existing| order(existing, item)) {
            filtered.insert(index, item);
        }
    }
    filtered.into_iter().map(str::to_owned).collect()
}

pub fn valid_open_chat_arguments(arguments: &[Value<'_>]) -> bool {
    let Some(Value::Text(peer)) = arguments.first() else {
        return false;
    };
    if peer_id(peer).is_none() {
        return false;
    }
    match arguments.len() {
        1 => true,
        2 => match &arguments[1] {
            Value::Null => true,
            Value::Text(message) => message_id(message).is_some(),
            _ => false,
        },
        _ => false,
    }
}

pub(crate) fn convert_store_value<'a>(value: StoreValue<'a>, depth: usize) -> Value<'a> {
    match value {
        StoreValue::Null => Value::Null,
        StoreValue::Bool(flag) => Value::Bool(flag),
        StoreValue::Int(number) => Value::Int(number),
        StoreValue::String(text) => Value::Text(text),
        StoreValue::List(items) if depth < 4 => {
            Value::List(items.map(|(_, item)| convert_store_value(item, depth + 1)).collect())
        }
        StoreValue::List(_) | StoreValue::Double(_) | StoreValue::Record(_) => Value::Other,
    }
}

fn with_store_arguments<R>(encoded: &[u8], expected_count: Option<usize>, run: impl FnOnce(Option<&[Value<'_>]>) -> R) -> R {
    if encoded.is_empty() {
        return run(None);
    }
    let Some(payload) = codec::store(encoded, false, Limits::STORE_REGISTRY) else {
        return run(None);
    };
    let Some(decoded) = codec::decode(&payload, Limits::STORE_REGISTRY) else {
        return run(None);
    };
    let StoreValue::List(items) = decoded.root() else {
        return run(None);
    };
    let values: Vec<Value<'_>> = items.map(|(_, item)| convert_store_value(item, 0)).collect();
    if expected_count.is_some_and(|count| values.len() != count) {
        return run(None);
    }
    run(Some(&values))
}

impl Policy {
    pub fn new(grants: &[&str], allowed: &[&str]) -> Self {
        Self { grants: filter_grants(&[grants], allowed) }
    }

    pub fn for_manifest(manifest: &Manifest, approved: &[&str], allowed: &[&str]) -> Self {
        let requested: Vec<&str> = manifest.permissions.iter().map(String::as_str).collect();
        Self { grants: filter_grants(&[&requested, approved], allowed) }
    }

    pub fn from_grants(grants: &[&str]) -> Self {
        let mut sorted: Vec<&str> = Vec::new();
        for &grant in grants {
            if let Err(index) = sorted.binary_search_by(|existing| order(existing, grant)) {
                sorted.insert(index, grant);
            }
        }
        Self { grants: sorted.into_iter().map(str::to_owned).collect() }
    }

    pub fn grants(&self) -> &[String] {
        &self.grants
    }

    pub fn has_grant(&self, permission: &str) -> bool {
        self.grants.binary_search_by(|grant| order(grant, permission)).is_ok()
    }

    pub fn subscribe(&self, target: Option<ReadTarget<'_>>, arguments: Option<&[Value<'_>]>) -> Decision {
        let Some(target) = target else {
            return Decision::Deny(DenyReason::UnknownFunction);
        };
        if !self.has_grant(target.permission) {
            return Decision::Deny(DenyReason::PermissionDenied);
        }
        let Some(arguments) = arguments else {
            return Decision::Deny(DenyReason::InvalidArguments);
        };
        if arguments.len() > MAX_ARGUMENTS || !check(target.parameters, arguments) {
            return Decision::Deny(DenyReason::InvalidArguments);
        }
        Decision::Allow(RequestKind::Read)
    }

    pub fn subscribe_store(
        &self,
        target: Option<ReadTarget<'_>>,
        arg_count: usize,
        encoded_arguments: &[u8],
    ) -> Decision {
        with_store_arguments(encoded_arguments, Some(arg_count), |arguments| self.subscribe(target, arguments))
    }

    pub fn call(
        &self,
        name: &str,
        target: CallTarget<'_>,
        arg_count: usize,
        arguments: Option<&[Value<'_>]>,
    ) -> Decision {
        if arg_count > MAX_ARGUMENTS {
            return Decision::Deny(DenyReason::InvalidArguments);
        }
        if name == OPEN_CHAT_FUNCTION {
            if !self.has_grant("chats.read") && !self.has_grant("messages.read") {
                return Decision::Deny(DenyReason::PermissionDenied);
            }
            let Some(arguments) = arguments else {
                return Decision::Deny(DenyReason::InvalidArguments);
            };
            if !valid_open_chat_arguments(arguments) {
                return Decision::Deny(DenyReason::InvalidArguments);
            }
            return Decision::Allow(RequestKind::OpenChat);
        }
        match target {
            CallTarget::Write { accepted_permissions } => {
                if accepted_permissions.iter().any(|permission| self.has_grant(permission)) {
                    Decision::Allow(RequestKind::Write)
                } else {
                    Decision::Deny(DenyReason::PermissionDenied)
                }
            }
            CallTarget::Read => Decision::Deny(DenyReason::ReadsUseSubscribe),
            CallTarget::Unknown => Decision::Deny(DenyReason::UnknownFunction),
        }
    }

    pub fn call_store(
        &self,
        name: &str,
        target: CallTarget<'_>,
        arg_count: usize,
        encoded_arguments: &[u8],
    ) -> Decision {
        with_store_arguments(encoded_arguments, Some(arg_count), |arguments| {
            self.call(name, target, arg_count, arguments)
        })
    }
}
