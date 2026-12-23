use safer_ffi::prelude::*;

#[cfg(target_os = "linux")]
mod system {
    use std::time::Duration;
    use x11rb::{connection::Connection, protocol::screensaver::ConnectionExt};
    use zbus::blocking::connection::Builder;

    pub fn screensaver() -> Option<u64> {
        let (connection, screen) = x11rb::connect(None).ok()?;
        let root = connection.setup().roots.get(screen)?.root;
        let reply = connection.screensaver_query_info(root).ok()?.reply().ok()?;
        Some(u64::from(reply.ms_since_user_input))
    }

    pub fn mutter() -> Option<u64> {
        let bus = Builder::session().ok()?.method_timeout(Duration::from_secs(2)).build().ok()?;
        let reply = bus.call_method(Some("org.gnome.Mutter.IdleMonitor"), "/org/gnome/Mutter/IdleMonitor/Core", Some("org.gnome.Mutter.IdleMonitor"), "GetIdletime", &()).ok()?;
        reply.body().deserialize().ok()
    }
}

#[cfg(not(target_os = "linux"))]
mod system {
    pub fn screensaver() -> Option<u64> {
        None
    }

    pub fn mutter() -> Option<u64> {
        None
    }
}

fn answer(milliseconds: Option<u64>) -> i64 {
    milliseconds.and_then(|value| i64::try_from(value).ok()).unwrap_or(-1)
}

#[ffi_export]
pub fn client_idle_screensaver() -> i64 {
    answer(system::screensaver())
}

#[ffi_export]
pub fn client_idle_mutter() -> i64 {
    answer(system::mutter())
}
