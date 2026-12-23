//! Which program on this Mac opened a connection to Lynkei ("client process", like Charles).
//!
//! Connections from this Mac — browsers, desktop apps, iOS Simulator apps — arrive from
//! `127.0.0.1:<ephemeral port>`. `lsof` lists the sockets on Lynkei's port together with their owning
//! programs, so the client port maps to a name. One listing resolves every open connection, and
//! lookups are batched, so a busy browser costs one `lsof` per burst rather than one per connection.

use std::collections::HashMap;

use lynkei_model::app::AppIdentity;

/// Parses `lsof -nP +c0 -iTCP:<port> -sTCP:ESTABLISHED -Fcn` output into client port → program.
/// Only the client side of each connection counts (`127.0.0.1:<client>-><lynkei port>`).
pub fn parse_lsof(output: &str, lynkei_port: u16) -> HashMap<u16, String> {
    parse_lsof_pids(output, lynkei_port)
        .into_iter()
        .map(|(port, (name, _))| (port, name))
        .collect()
}

/// Like [`parse_lsof`], with the process id too (`-Fpcn` output).
pub fn parse_lsof_pids(output: &str, lynkei_port: u16) -> HashMap<u16, (String, u32)> {
    let mut out = HashMap::new();
    let mut command: Option<String> = None;
    let mut pid: u32 = 0;
    for line in output.lines() {
        let Some(rest) = line.get(1..) else { continue };
        match line.as_bytes().first() {
            Some(b'p') => {
                command = None; // a new process begins
                pid = rest.parse().unwrap_or(0);
            }
            Some(b'c') => command = Some(tidy_name(rest)),
            Some(b'n') => {
                // "127.0.0.1:53946->127.0.0.1:8888" (client side) or the reverse (Lynkei's side).
                let Some((local, remote)) = rest.split_once("->") else {
                    continue;
                };
                let remote_port = remote
                    .rsplit(':')
                    .next()
                    .and_then(|p| p.parse::<u16>().ok());
                let local_port = local.rsplit(':').next().and_then(|p| p.parse::<u16>().ok());
                if let (Some(cmd), Some(lp), Some(rp)) = (&command, local_port, remote_port)
                    && rp == lynkei_port
                    && lp != lynkei_port
                {
                    out.insert(lp, (cmd.clone(), pid));
                }
            }
            _ => {}
        }
    }
    out
}

/// "Google Chrome Helper (Renderer)" → "Google Chrome"; "com.apple.WebKit.Networking" stays.
fn tidy_name(raw: &str) -> String {
    let name = raw.split(" Helper").next().unwrap_or(raw).trim();
    name.replace("\\x20", " ")
}

/// A program that opened a connection to Lynkei, and the app it belongs to when it is one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcEntry {
    pub name: String,
    /// Display name and bundle id of the app bundle the program runs from (a Mac app, or an iOS
    /// Simulator app), when it runs from one.
    pub bundle: Option<AppIdentity>,
    /// UDID of the iOS Simulator the program runs in, when it runs in one.
    pub device: Option<String>,
}

/// Programs that only relay a phone's connections (`adb reverse`, emulators, SSH tunnels): the app
/// behind such a connection is not the program.
pub fn is_forwarder(name: &str) -> bool {
    let n = name.to_lowercase();
    matches!(n.as_str(), "adb" | "emulator" | "ssh" | "socat") || n.starts_with("qemu")
}

/// Runs `lsof` once and returns every client port → program currently connected to `lynkei_port`.
#[cfg(target_os = "macos")]
pub fn snapshot(lynkei_port: u16) -> HashMap<u16, ProcEntry> {
    let out = std::process::Command::new("/usr/sbin/lsof")
        .args([
            "-nP",
            "+c0",
            &format!("-iTCP:{lynkei_port}"),
            "-sTCP:ESTABLISHED",
            "-Fpcn",
        ])
        .stdin(std::process::Stdio::null())
        .output();
    let Ok(o) = out else {
        return HashMap::new();
    };
    parse_lsof_pids(&String::from_utf8_lossy(&o.stdout), lynkei_port)
        .into_iter()
        .map(|(port, (name, pid))| {
            let (bundle, device) = if is_forwarder(&name) {
                (None, None)
            } else {
                process_details(pid)
            };
            (
                port,
                ProcEntry {
                    name,
                    bundle,
                    device,
                },
            )
        })
        .collect()
}

#[cfg(not(target_os = "macos"))]
pub fn snapshot(_lynkei_port: u16) -> HashMap<u16, ProcEntry> {
    HashMap::new()
}

/// The `.app` a program runs from: the outermost one on its path, so a browser's helper process
/// belongs to the browser, and an iOS Simulator app to its own bundle.
pub fn outer_app_bundle(exe: &str) -> Option<&str> {
    let end = exe.find(".app/").map(|i| i + ".app".len())?;
    Some(&exe[..end])
}

/// Name and bundle id from an `Info.plist` converted to JSON.
pub fn identity_from_plist(json: &str, bundle_dir: &str) -> Option<AppIdentity> {
    let v: serde_json::Value = serde_json::from_str(json).ok()?;
    let text = |k: &str| {
        v.get(k)
            .and_then(|x| x.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
    };
    let fallback = std::path::Path::new(bundle_dir)
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned());
    let name = text("CFBundleDisplayName")
        .or_else(|| text("CFBundleName"))
        .or(fallback);
    let id = text("CFBundleIdentifier");
    (name.is_some() || id.is_some()).then_some(AppIdentity {
        name,
        id,
        device: None,
    })
}

/// The simulator UDID in a `ps -E` line: `… SIMULATOR_UDID=6507CF9D-A8F8-4285-96CF-53780AE0EB92 …`.
pub fn sim_udid_in(env_line: &str) -> Option<String> {
    let rest = env_line.split("SIMULATOR_UDID=").nth(1)?;
    let udid: String = rest.chars().take(36).collect();
    (udid.len() == 36 && udid.chars().filter(|c| *c == '-').count() == 4).then_some(udid)
}

/// What a program is: the app bundle it runs from, and the simulator it runs in. Read once per
/// program and kept for a minute (process ids get reused).
#[cfg(target_os = "macos")]
fn process_details(pid: u32) -> (Option<AppIdentity>, Option<String>) {
    use std::sync::{Mutex, OnceLock};
    use std::time::{Duration, Instant};
    type Details = (Option<AppIdentity>, Option<String>);
    static CACHE: OnceLock<Mutex<HashMap<u32, (Instant, Details)>>> = OnceLock::new();
    if pid == 0 {
        return (None, None);
    }
    let cache = CACHE.get_or_init(Default::default);
    if let Some((at, hit)) = cache.lock().unwrap().get(&pid)
        && at.elapsed() < Duration::from_secs(60)
    {
        return hit.clone();
    }
    let details = (bundle_of_pid(pid), sim_udid_of_pid(pid));
    let mut map = cache.lock().unwrap();
    if map.len() > 4096 {
        map.clear();
    }
    map.insert(pid, (Instant::now(), details.clone()));
    details
}

#[cfg(target_os = "macos")]
fn sim_udid_of_pid(pid: u32) -> Option<String> {
    let out = std::process::Command::new("/bin/ps")
        .args(["-E", "-ww", "-p", &pid.to_string(), "-o", "command="])
        .stdin(std::process::Stdio::null())
        .output()
        .ok()?;
    sim_udid_in(&String::from_utf8_lossy(&out.stdout))
}

#[cfg(target_os = "macos")]
fn bundle_of_pid(pid: u32) -> Option<AppIdentity> {
    use std::sync::{Mutex, OnceLock};
    static CACHE: OnceLock<Mutex<HashMap<String, Option<AppIdentity>>>> = OnceLock::new();
    let ps = std::process::Command::new("/bin/ps")
        .args(["-p", &pid.to_string(), "-o", "comm="])
        .stdin(std::process::Stdio::null())
        .output()
        .ok()?;
    let exe = String::from_utf8_lossy(&ps.stdout).trim().to_string();
    let bundle = outer_app_bundle(&exe)?.to_string();
    let cache = CACHE.get_or_init(Default::default);
    if let Some(hit) = cache.lock().unwrap().get(&bundle) {
        return hit.clone();
    }
    let identity = ["Contents/Info.plist", "Info.plist"]
        .iter()
        .map(|rel| format!("{bundle}/{rel}"))
        .find(|p| std::path::Path::new(p).is_file())
        .and_then(|plist| {
            let o = std::process::Command::new("/usr/bin/plutil")
                .args(["-convert", "json", "-o", "-", &plist])
                .stdin(std::process::Stdio::null())
                .output()
                .ok()?;
            identity_from_plist(&String::from_utf8_lossy(&o.stdout), &bundle)
        });
    cache.lock().unwrap().insert(bundle, identity.clone());
    identity
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = "p501\ncGoogle Chrome Helper\nn127.0.0.1:53946->127.0.0.1:8888\nn127.0.0.1:53947->127.0.0.1:8888\n\
                          p502\ncAcmeShop\nn127.0.0.1:60001->127.0.0.1:8888\n\
                          p9\ncLynkei\nn127.0.0.1:8888->127.0.0.1:53946\nn127.0.0.1:8888->127.0.0.1:60001\nn*:8888\n\
                          p77\ncSimulator Helper\nn[::1]:61000->[::1]:8888\n";

    #[test]
    fn maps_client_ports_to_programs_and_ignores_relays_own_side() {
        let m = parse_lsof(SAMPLE, 8888);
        assert_eq!(
            m.get(&53946).map(String::as_str),
            Some("Google Chrome"),
            "Helper suffix is tidied"
        );
        assert_eq!(m.get(&53947).map(String::as_str), Some("Google Chrome"));
        assert_eq!(m.get(&60001).map(String::as_str), Some("AcmeShop"));
        assert_eq!(
            m.get(&61000).map(String::as_str),
            Some("Simulator"),
            "IPv6 loopback works too"
        );
        assert!(
            !m.values().any(|v| v == "Lynkei"),
            "Lynkei's own sockets are not clients"
        );
        assert_eq!(m.len(), 4);
    }

    #[test]
    fn other_lynkei_ports_are_not_mixed_in() {
        assert!(parse_lsof(SAMPLE, 9999).is_empty());
        assert!(parse_lsof("", 8888).is_empty());
    }

    #[test]
    fn process_ids_come_along() {
        let m = parse_lsof_pids("p501\ncAcmeShop\nn127.0.0.1:60001->127.0.0.1:8888\n", 8888);
        assert_eq!(m[&60001], ("AcmeShop".to_string(), 501));
    }

    #[test]
    fn tunnels_are_not_apps() {
        for n in ["adb", "qemu-system-aarch64-headless", "ssh", "emulator"] {
            assert!(is_forwarder(n), "{n}");
        }
        assert!(!is_forwarder("Google Chrome") && !is_forwarder("AcmeShop"));
    }

    #[test]
    fn the_outermost_app_bundle_is_the_app() {
        assert_eq!(
            outer_app_bundle(
                "/Applications/Google Chrome.app/Contents/Frameworks/G.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
            ),
            Some("/Applications/Google Chrome.app")
        );
        assert_eq!(
            outer_app_bundle(
                "/Users/x/Library/Developer/CoreSimulator/Devices/ABC/data/Containers/Bundle/Application/UUID/AcmeShop.app/AcmeShop"
            ),
            Some(
                "/Users/x/Library/Developer/CoreSimulator/Devices/ABC/data/Containers/Bundle/Application/UUID/AcmeShop.app"
            )
        );
        assert_eq!(outer_app_bundle("/usr/sbin/mDNSResponder"), None);
    }

    #[test]
    fn the_plist_gives_name_and_id() {
        let json = r#"{"CFBundleName":"AcmeShop","CFBundleDisplayName":"Acme Shop","CFBundleIdentifier":"com.acme.shop"}"#;
        let a = identity_from_plist(json, "/x/AcmeShop.app").unwrap();
        assert_eq!(a.name.as_deref(), Some("Acme Shop"));
        assert_eq!(a.id.as_deref(), Some("com.acme.shop"));
        let a = identity_from_plist(
            r#"{"CFBundleIdentifier":"com.acme.shop"}"#,
            "/x/AcmeShop.app",
        )
        .unwrap();
        assert_eq!(
            a.name.as_deref(),
            Some("AcmeShop"),
            "falls back to the bundle's file name"
        );
    }

    /// Reads a real app's bundle: Finder is always running on a Mac with a desktop.
    #[cfg(target_os = "macos")]
    #[test]
    fn a_running_mac_app_gives_its_name_and_bundle_id() {
        let out = std::process::Command::new("/usr/bin/pgrep")
            .args(["-x", "Finder"])
            .output()
            .unwrap();
        let Some(pid) = String::from_utf8_lossy(&out.stdout)
            .lines()
            .next()
            .and_then(|l| l.trim().parse::<u32>().ok())
        else {
            return; // no desktop session (CI)
        };
        let app = bundle_of_pid(pid).expect("Finder runs from Finder.app");
        assert_eq!(app.name.as_deref(), Some("Finder"));
        assert_eq!(app.id.as_deref(), Some("com.apple.finder"));
    }

    #[test]
    fn the_simulator_is_named_by_its_udid() {
        let line = "/Library/x/launchd_sim LANG=en_US.UTF-8 SIMULATOR_UDID=6507CF9D-A8F8-4285-96CF-53780AE0EB92 HOME=/Users/x";
        assert_eq!(
            sim_udid_in(line).as_deref(),
            Some("6507CF9D-A8F8-4285-96CF-53780AE0EB92")
        );
        assert_eq!(
            sim_udid_in("/Applications/Safari.app/Contents/MacOS/Safari HOME=/Users/x"),
            None
        );
        assert_eq!(sim_udid_in("SIMULATOR_UDID=short"), None);
    }
}
