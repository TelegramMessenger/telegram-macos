use telegram_plugin_rules::updates::{folder, release_asset, repository};

loom_bridge::border! {
    fill telegram_plugin_update_source = source;
    fill telegram_plugin_release_asset = asset;
}

fn parts<'a>(length: u64, input: &'a [u8], output: &mut [u8]) -> Option<(&'a str, &'a str)> {
    if !output.is_empty() {
        return None;
    }
    std::str::from_utf8(input)
        .ok()?
        .split_at_checked(usize::try_from(length).ok()?)
}

fn source(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((repo, path)) = parts(length, input, output) else {
        return false;
    };
    if repo.is_empty() {
        repository(path).is_some()
    } else {
        repository(repo).is_some() && folder(path)
    }
}

fn asset(length: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((repo, url)) = parts(length, input, output) else {
        return false;
    };
    if repo.is_empty() {
        return release_asset(url, None);
    }
    repository(repo).is_some_and(|expected| release_asset(url, Some(&expected)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_folder_and_empty_folder_differ() {
        let repo = b"https://github.com/example/plugins";
        let length = repo.len() as u64;
        assert!(source(0, repo, &mut []));
        assert!(!source(length, repo, &mut []));
        assert!(source(
            length,
            b"https://github.com/example/pluginsnested/feed",
            &mut []
        ));
        assert!(!source(
            length,
            b"https://github.com/example/plugins../feed",
            &mut []
        ));
    }

    #[test]
    fn only_a_feed_override_omits_the_repository() {
        let url = "https://github.com/Example/Plugins/releases/download/v1/test.loomplugin";
        let matches = |repo: &str| {
            asset(
                repo.len() as u64,
                format!("{repo}{url}").as_bytes(),
                &mut [],
            )
        };
        assert!(matches(""));
        assert!(matches("https://github.com/example/plugins"));
        assert!(!matches("https://github.com/another/plugins"));
        assert!(!matches("invalid"));
        assert!(!asset(u64::MAX, url.as_bytes(), &mut []));
        assert!(!asset(1, "é".as_bytes(), &mut []));
        assert!(!asset(0, &[255], &mut []));
    }
}
