//! Which Android app is behind a call.
//!
//! Calls from a phone or emulator reach Lynkei through the `adb reverse` tunnel, so the Mac only
//! sees `adb`. The device itself knows better: each app's connection to its own `127.0.0.1:<proxy>`
//! shows up in `/proc/net/tcp` with the owning Linux user id, and the user id maps to a package.
//! Each new tunnelled connection is matched, in the order they were accepted, with the oldest
//! device-side connection that has not been matched yet.

use std::collections::{HashMap, HashSet};
use std::sync::Mutex;

use lynkei_model::app::{AppIdentity, AppResolver};

use crate::DeviceManager;

/// One established connection to the proxy as the device sees it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Socket {
    pub inode: u64,
    pub uid: u32,
}

/// Per device: sockets already matched to a connection, and the uid → package map.
#[derive(Default)]
pub(crate) struct Attribution {
    claimed: HashMap<String, HashSet<u64>>,
    packages: HashMap<String, HashMap<u32, Vec<String>>>,
}

pub(crate) type SharedAttribution = Mutex<Attribution>;

const LOOPBACK: [&str; 3] = [
    "0100007F",
    "0000000000000000FFFF00000100007F",
    "00000000000000000000000001000000",
];

/// Connections from this device to its own `127.0.0.1:<port>` in `/proc/net/tcp` and `tcp6` text
/// (ESTABLISHED only; the other end of the tunnel, listening on the port, is left out).
pub(crate) fn parse_sockets(text: &str, port: u16) -> Vec<Socket> {
    let want = format!("{port:04X}");
    let mut out = Vec::new();
    for line in text.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        // sl local rem st tx:rx tr:tm retrnsmt uid timeout inode
        if cols.len() < 10 || !cols[0].ends_with(':') || cols[3] != "01" {
            continue;
        }
        let Some((local_addr, local_port)) = cols[1].rsplit_once(':') else {
            continue;
        };
        let _ = local_addr;
        let Some((rem_addr, rem_port)) = cols[2].rsplit_once(':') else {
            continue;
        };
        if rem_port != want || local_port == want || !LOOPBACK.contains(&rem_addr) {
            continue;
        }
        if let (Ok(uid), Ok(inode)) = (cols[7].parse::<u32>(), cols[9].parse::<u64>()) {
            out.push(Socket { inode, uid });
        }
    }
    out
}

/// `package:com.acme.shop uid:10205` lines → uid → packages.
pub(crate) fn parse_packages(text: &str) -> HashMap<u32, Vec<String>> {
    let mut map: HashMap<u32, Vec<String>> = HashMap::new();
    for line in text.lines() {
        let Some(rest) = line.trim().strip_prefix("package:") else {
            continue;
        };
        let mut parts = rest.split_whitespace();
        let (Some(pkg), Some(uid)) = (parts.next(), parts.find_map(|p| p.strip_prefix("uid:")))
        else {
            continue;
        };
        if let Ok(uid) = uid.parse::<u32>() {
            map.entry(uid).or_default().push(pkg.to_string());
        }
    }
    map
}

impl DeviceManager {
    /// Android devices that are connected with their proxy on, with the port each uses.
    fn android_with_proxy(&self) -> Vec<(String, u16)> {
        let paused = self.paused.lock().unwrap();
        self.connected
            .lock()
            .unwrap()
            .iter()
            .filter(|(id, _)| !crate::is_simulator_id(id) && !paused.contains(*id))
            .map(|(id, (port, _, _))| (id.clone(), *port))
            .collect()
    }

    fn device_sockets(&self, serial: &str, port: u16) -> Option<Vec<Socket>> {
        let o = self
            .adb(
                serial,
                &["shell", "cat /proc/net/tcp /proc/net/tcp6 2>/dev/null"],
            )
            .ok()
            .filter(|o| o.ok)?;
        Some(parse_sockets(&o.stdout, port))
    }

    /// Marks the connections the device already has to the proxy as seen, so that a connection
    /// from before this run is never mistaken for a new one.
    pub(crate) fn seed_attribution(&self, serial: &str, port: u16) {
        let Some(sockets) = self.device_sockets(serial, port) else {
            return;
        };
        let mut st = self.attribution.lock().unwrap();
        st.claimed.insert(
            serial.to_string(),
            sockets.iter().map(|s| s.inode).collect(),
        );
    }

    fn package_for(&self, serial: &str, uid: u32) -> Option<String> {
        {
            let st = self.attribution.lock().unwrap();
            if let Some(p) = st.packages.get(serial).and_then(|m| m.get(&uid)) {
                return p.first().cloned();
            }
        }
        // Not known yet (an app installed since): list the packages again.
        let o = self
            .adb(serial, &["shell", "pm list packages -U"])
            .ok()
            .filter(|o| o.ok)?;
        let map = parse_packages(&o.stdout);
        let found = map.get(&uid).and_then(|p| p.first().cloned());
        self.attribution
            .lock()
            .unwrap()
            .packages
            .insert(serial.to_string(), map);
        found
    }
}

impl AppResolver for DeviceManager {
    fn identify(&self, _client_port: u16) -> Option<AppIdentity> {
        // Serialised: one connection at a time, in accept order (the caller guarantees the order).
        let devices = self.android_with_proxy();
        if devices.is_empty() {
            return None;
        }
        // The oldest unmatched connection on each device that has one.
        let mut candidates: Vec<(String, Socket)> = Vec::new();
        for (serial, port) in &devices {
            let Some(sockets) = self.device_sockets(serial, *port) else {
                continue;
            };
            let mut st = self.attribution.lock().unwrap();
            let live: HashSet<u64> = sockets.iter().map(|s| s.inode).collect();
            let claimed = st.claimed.entry(serial.clone()).or_default();
            claimed.retain(|i| live.contains(i));
            if let Some(oldest) = sockets
                .into_iter()
                .filter(|s| !claimed.contains(&s.inode))
                .min_by_key(|s| s.inode)
            {
                candidates.push((serial.clone(), oldest));
            }
        }
        // Two devices both have a new connection: there is no telling which one this is.
        let [(serial, socket)] = candidates.as_slice() else {
            return None;
        };
        self.attribution
            .lock()
            .unwrap()
            .claimed
            .entry(serial.clone())
            .or_default()
            .insert(socket.inode);
        Some(AppIdentity {
            name: None,
            id: self.package_for(serial, socket.uid),
            device: Some(serial.clone()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TCP6: &str = "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n\
   0: 0000000000000000FFFF00000100007F:C31E 0000000000000000FFFF00000100007F:22B8 01 00000000:00000000 00:00000000 00000000 10205        0 9209 2 0000000000000000 24 4 28\n\
   1: 0000000000000000FFFF00000100007F:22B8 0000000000000000FFFF00000100007F:C31E 01 00000000:00000000 00:00000000 00000000  2000        0 9210 2 0000000000000000 24 4 28\n\
   2: 00000000000000000000000001000000:D001 00000000000000000000000001000000:22B8 01 00000000:00000000 00:00000000 00000000 10300        0 9300 2 0000000000000000 24 4 28\n\
   3: 0000000000000000FFFF00000F02000A:C31F 0000000000000000FFFF0000BC04FA8E:01BB 01 00000000:00000000 00:00000000 00000000 10205        0 9400 2 0000000000000000 24 4 28\n\
   4: 00000000000000000000000000000000:22B8 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000  2000        0 9500 1 0000000000000000 100 0 0\n";

    #[test]
    fn finds_only_the_apps_own_side_of_the_tunnel() {
        let s = parse_sockets(TCP6, 8888);
        assert_eq!(
            s,
            vec![
                Socket {
                    inode: 9209,
                    uid: 10205
                },
                Socket {
                    inode: 9300,
                    uid: 10300
                }
            ],
            "the adbd side (local port 8888), the listener, and other servers are left out"
        );
    }

    #[test]
    fn plain_ipv4_sockets_are_read_too() {
        let text = "  sl  local_address rem_address   st\n   0: 0100007F:D5F2 0100007F:22B8 01 00000000:00000000 00:00000000 00000000 10111 0 7000 1 0\n";
        assert_eq!(
            parse_sockets(text, 8888),
            vec![Socket {
                inode: 7000,
                uid: 10111
            }]
        );
        assert!(parse_sockets(text, 9999).is_empty());
    }

    #[test]
    fn package_list_maps_uids() {
        let m = parse_packages(
            "package:com.acme.shop uid:10205\npackage:com.android.chrome uid:10120\npackage:com.shared.a uid:1000\npackage:com.shared.b uid:1000\n",
        );
        assert_eq!(m[&10205], vec!["com.acme.shop"]);
        assert_eq!(m[&1000].len(), 2);
    }
}
