//! Which app made a call: a readable name, and its bundle id or Android package.
//!
//! The name comes from the best source available (the app bundle on this Mac or simulator, then the
//! app's User-Agent); the id from the bundle, the Android package behind the connection, or the
//! `X-Requested-With` header Android WebViews send. When only the id is known, show the id; never
//! stand in the device name for an app.

use crate::Header;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AppIdentity {
    /// "Acme Shop".
    pub name: Option<String>,
    /// "com.acme.shop" (iOS bundle id or Android package).
    pub id: Option<String>,
    /// The adb serial of the Android device the connection came from, when it could be told.
    pub device: Option<String>,
}

impl AppIdentity {
    pub fn is_empty(&self) -> bool {
        self.name.is_none() && self.id.is_none()
    }
}

/// Finds the app behind a connection that arrived through a tunnel (`adb reverse`, an emulator),
/// where the Mac only sees the tunnel. Implemented by the device manager.
pub trait AppResolver: Send + Sync {
    /// Called once per new tunnelled connection, in the order the connections were accepted.
    /// `client_port` is the connection's port on this Mac. May block (it runs `adb`).
    fn identify(&self, client_port: u16) -> Option<AppIdentity>;
}

/// "com.acme.shop", "dev.lynkei.mac": reverse-DNS, at least two parts.
pub fn looks_like_package(s: &str) -> bool {
    let mut parts = 0;
    for p in s.split('.') {
        let mut c = p.chars();
        match c.next() {
            Some(f) if f.is_ascii_alphabetic() => {}
            _ => return false,
        }
        if !c.all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-') {
            return false;
        }
        parts += 1;
    }
    parts >= 2 && s.chars().next().is_some_and(|c| c.is_ascii_lowercase())
}

const GENERIC_AGENTS: &[&str] = &[
    "okhttp",
    "dalvik",
    "cfnetwork",
    "mozilla",
    "java",
    "go-http-client",
    "python-requests",
    "curl",
    "apache-httpclient",
    "urlsession",
    "alamofire",
    "node",
    "axios",
    "dart",
    "libcurl",
    "undici",
    "got",
    "ktor-client",
    "reactnative",
    "expo",
];

fn header<'a>(headers: &'a [Header], name: &str) -> Option<&'a str> {
    headers
        .iter()
        .find(|h| h.name.eq_ignore_ascii_case(name))
        .map(|h| h.value.trim())
        .filter(|v| !v.is_empty())
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%'
            && i + 2 < b.len()
            && let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16)
        {
            out.push(v);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).unwrap_or_else(|_| s.to_string())
}

/// What a browser's User-Agent says about the browser itself.
fn browser(ua: &str) -> Option<&'static str> {
    if ua.contains("; wv)") {
        return None; // an Android WebView inside some other app
    }
    for (marker, name) in [
        ("CriOS/", "Chrome"),
        ("FxiOS/", "Firefox"),
        ("EdgiOS/", "Edge"),
        ("EdgA/", "Edge"),
        ("Edg/", "Edge"),
        ("SamsungBrowser/", "Samsung Internet"),
        ("OPR/", "Opera"),
        ("Firefox/", "Firefox"),
        ("Chrome/", "Chrome"),
    ] {
        if ua.contains(marker) {
            return Some(name);
        }
    }
    // Safari proper has both `Version/` and `Safari/`; an app's WKWebView has neither.
    (ua.contains("Version/") && ua.contains("Safari/")).then_some("Safari")
}

/// What the request itself says about the app: `X-Requested-With` (an Android WebView sends its
/// app's package), or the first product in the User-Agent (`AcmeShop/3.4.1 CFNetwork/…`).
pub fn from_headers(headers: &[Header]) -> AppIdentity {
    let mut app = AppIdentity::default();
    if let Some(v) = header(headers, "x-requested-with")
        && looks_like_package(v)
    {
        app.id = Some(v.to_string());
    }
    let Some(ua) = header(headers, "user-agent") else {
        return app;
    };
    let token = ua
        .split(['/', ' '])
        .next()
        .map(percent_decode)
        .unwrap_or_default();
    if token.eq_ignore_ascii_case("mozilla") {
        app.name = browser(ua).map(str::to_string);
    } else if looks_like_package(&token) {
        app.id.get_or_insert(token);
    } else if !token.is_empty()
        && !GENERIC_AGENTS.contains(&token.to_lowercase().as_str())
        && token.chars().next().is_some_and(|c| c.is_alphanumeric())
    {
        app.name = Some(token);
    }
    app
}

/// Merges every source, best first. `bundle` is the app bundle on this Mac or simulator;
/// `resolved` is the package found behind a tunnel; `process` is the program that opened the
/// connection (only a real app when `forwarded` is false).
pub fn combine(
    bundle: Option<&AppIdentity>,
    resolved: Option<&AppIdentity>,
    headers: &[Header],
    process: Option<&str>,
    forwarded: bool,
) -> AppIdentity {
    let from_request = from_headers(headers);
    let process = process
        .filter(|_| !forwarded)
        .filter(|p| !p.is_empty())
        .map(str::to_string);
    let (process_name, process_id) = match process {
        Some(p) if looks_like_package(&p) => (None, Some(p)),
        other => (other, None),
    };
    AppIdentity {
        name: bundle
            .and_then(|b| b.name.clone())
            .or(from_request.name)
            .or(process_name),
        id: bundle
            .and_then(|b| b.id.clone())
            .or_else(|| resolved.and_then(|r| r.id.clone()))
            .or(from_request.id)
            .or(process_id),
        device: resolved.and_then(|r| r.device.clone()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn h(name: &str, value: &str) -> Vec<Header> {
        vec![Header {
            name: name.into(),
            value: value.into(),
        }]
    }

    #[test]
    fn package_shapes() {
        assert!(looks_like_package("com.acme.shop"));
        assert!(looks_like_package("dev.lynkei.mac"));
        assert!(!looks_like_package("AcmeShop"));
        assert!(!looks_like_package("Acme.Shop"));
        assert!(!looks_like_package("1.2.3"));
        assert!(!looks_like_package("api.example.com/x"));
    }

    #[test]
    fn user_agent_names_an_ios_app_and_decodes_it() {
        let a = from_headers(&h(
            "User-Agent",
            "Acme%20Shop/3.4.1 CFNetwork/1494 Darwin/23.4",
        ));
        assert_eq!(a.name.as_deref(), Some("Acme Shop"));
        assert_eq!(a.id, None);
    }

    #[test]
    fn http_libraries_are_not_apps() {
        for ua in [
            "okhttp/4.12.0",
            "Dalvik/2.1.0 (Linux; U; Android 15)",
            "curl/8.4",
        ] {
            assert!(from_headers(&h("User-Agent", ua)).is_empty(), "{ua}");
        }
    }

    #[test]
    fn a_webview_names_its_app_by_package() {
        let mut headers = h(
            "User-Agent",
            "Mozilla/5.0 (Linux; Android 15; Pixel 9 Build/AP3A; wv) AppleWebKit/537.36 Version/4.0 Chrome/130 Mobile Safari/537.36",
        );
        headers.extend(h("X-Requested-With", "com.acme.shop"));
        let a = from_headers(&headers);
        assert_eq!(a.id.as_deref(), Some("com.acme.shop"));
        assert_eq!(a.name, None, "a WebView is not a browser");
    }

    #[test]
    fn browsers_are_named_from_their_user_agent() {
        let chrome = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36";
        assert_eq!(
            from_headers(&h("User-Agent", chrome)).name.as_deref(),
            Some("Chrome")
        );
        let safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1";
        assert_eq!(
            from_headers(&h("User-Agent", safari)).name.as_deref(),
            Some("Safari")
        );
        let wk = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148";
        assert!(
            from_headers(&h("User-Agent", wk)).is_empty(),
            "an app's own web view"
        );
    }

    #[test]
    fn a_package_in_the_user_agent_is_the_id() {
        let a = from_headers(&h("User-Agent", "com.acme.shop/3.4 (Android 15)"));
        assert_eq!(a.id.as_deref(), Some("com.acme.shop"));
        assert_eq!(a.name, None);
    }

    #[test]
    fn the_bundle_wins_then_the_request_then_the_process() {
        let bundle = AppIdentity {
            name: Some("Acme Shop".into()),
            id: Some("com.acme.shop".into()),
            ..Default::default()
        };
        let ua = h("User-Agent", "AcmeShopDebug/1 CFNetwork/1");
        let c = combine(Some(&bundle), None, &ua, Some("AcmeShop"), false);
        assert_eq!(c.name.as_deref(), Some("Acme Shop"));
        assert_eq!(c.id.as_deref(), Some("com.acme.shop"));
        let c = combine(None, None, &ua, Some("AcmeShop"), false);
        assert_eq!(c.name.as_deref(), Some("AcmeShopDebug"));
        let c = combine(None, None, &[], Some("AcmeShop"), false);
        assert_eq!(c.name.as_deref(), Some("AcmeShop"));
    }

    #[test]
    fn a_tunnel_is_never_the_app() {
        let c = combine(None, None, &[], Some("adb"), true);
        assert!(c.is_empty(), "adb is not the app");
        let pkg = AppIdentity {
            name: None,
            id: Some("com.acme.shop".into()),
            ..Default::default()
        };
        let c = combine(
            None,
            Some(&pkg),
            &h("User-Agent", "okhttp/4.12"),
            Some("adb"),
            true,
        );
        assert_eq!(c.id.as_deref(), Some("com.acme.shop"));
        assert_eq!(
            c.name, None,
            "only the package is known, so only it is shown"
        );
    }

    #[test]
    fn a_process_named_like_a_package_is_an_id() {
        let c = combine(None, None, &[], Some("com.apple.WebKit.Networking"), false);
        assert_eq!(c.id.as_deref(), Some("com.apple.WebKit.Networking"));
        assert_eq!(c.name, None);
    }
}
