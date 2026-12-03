//! Compare two captures of the same flow (two app builds, or the app before and after a change).
//!
//! Calls are grouped into endpoints (method, host and path with ids folded, GraphQL operations kept
//! apart). Each endpoint is compared by what the server does, not by the data that happened to flow:
//! which statuses came back, which fields the JSON has and their types, what the app sent, how many
//! calls, how long and how big. Values are never compared, so different accounts or timestamps do not
//! show up as differences.

use std::collections::{BTreeMap, BTreeSet};

use serde::Serialize;
use serde_json::Value;

use crate::{Transaction, TransactionState};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Severity {
    /// Worth knowing (a new field, a fix).
    Info,
    /// Probably worth a look (slower, bigger, called more, no longer called).
    Warning,
    /// Likely to break the app or the user (failing, a field gone, a type changed).
    Breaking,
}

#[derive(Debug, Clone, Serialize)]
pub struct Finding {
    pub severity: Severity,
    /// "status", "response_fields", "response_types", "request", "content_type", "calls",
    /// "timing", "size", "added", "removed".
    pub kind: String,
    pub message: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct Stats {
    pub calls: u32,
    /// Status → how many calls (`failed` for calls with no response).
    pub statuses: BTreeMap<String, u32>,
    pub errors: u32,
    pub p50_ms: u64,
    pub avg_response_bytes: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Change {
    Added,
    Removed,
    Changed,
    Same,
}

#[derive(Debug, Clone, Serialize)]
pub struct EndpointDiff {
    pub key: String,
    pub method: String,
    pub host: String,
    /// Path with ids folded (`/users/{id}`), plus the GraphQL operation when there is one.
    pub path: String,
    pub change: Change,
    pub a: Option<Stats>,
    pub b: Option<Stats>,
    pub findings: Vec<Finding>,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Summary {
    pub endpoints_a: usize,
    pub endpoints_b: usize,
    pub added: usize,
    pub removed: usize,
    pub changed: usize,
    pub same: usize,
    /// Endpoints whose worst finding is `breaking` / `warning`.
    pub breaking: usize,
    pub warnings: usize,
}

#[derive(Debug, Clone, Serialize)]
pub struct Comparison {
    pub a_label: String,
    pub b_label: String,
    pub a_calls: usize,
    pub b_calls: usize,
    pub summary: Summary,
    /// Worst first.
    pub endpoints: Vec<EndpointDiff>,
}

#[derive(Debug, Clone, Default)]
pub struct Options {
    /// Match endpoints by path only, so two builds that talk to different servers
    /// (staging and production) can still be compared.
    pub ignore_host: bool,
}

// ---------- endpoints ----------

fn is_id(s: &str) -> bool {
    if s.is_empty() {
        return false;
    }
    if s.chars().all(|c| c.is_ascii_digit()) {
        return true;
    }
    let b = s.as_bytes();
    if s.len() == 36
        && [8, 13, 18, 23].iter().all(|&i| b[i] == b'-')
        && s.chars()
            .enumerate()
            .all(|(i, c)| [8, 13, 18, 23].contains(&i) || c.is_ascii_hexdigit())
    {
        return true;
    }
    if s.len() >= 8
        && s.chars().all(|c| c.is_ascii_hexdigit())
        && s.chars().any(|c| c.is_ascii_digit())
    {
        return true;
    }
    if let Some((l, r)) = s.split_once('_') {
        return (1..=4).contains(&l.len())
            && l.chars().all(|c| c.is_ascii_alphabetic())
            && r.len() >= 3
            && r.chars().all(|c| c.is_ascii_alphanumeric())
            && s.chars().any(|c| c.is_ascii_digit());
    }
    false
}

/// `/users/8231/orders/ab12cd34ef?x=1` → `/users/{id}/orders/{id}`.
pub fn fold_path(raw: &str) -> String {
    let path = raw.split('?').next().unwrap_or(raw);
    path.split('/')
        .map(|s| if is_id(s) { "{id}" } else { s })
        .collect::<Vec<_>>()
        .join("/")
}

fn graphql_ops(t: &Transaction) -> Option<String> {
    if t.method != "POST" {
        return None;
    }
    let body = t.request_body_preview.as_deref()?;
    if !body.contains("\"query\"") {
        return None;
    }
    let v: Value = serde_json::from_str(body).ok()?;
    let items: Vec<&Value> = match &v {
        Value::Array(a) => a.iter().collect(),
        o => vec![o],
    };
    let names: Vec<String> = items
        .into_iter()
        .filter_map(|o| {
            let q = o.get("query")?.as_str()?;
            let name = o
                .get("operationName")
                .and_then(Value::as_str)
                .filter(|n| !n.is_empty())
                .map(str::to_string)
                .or_else(|| {
                    let t = q.trim_start();
                    let rest = ["query", "mutation", "subscription"]
                        .iter()
                        .find_map(|k| t.strip_prefix(k))?;
                    let name: String = rest
                        .trim_start()
                        .chars()
                        .take_while(|c| c.is_alphanumeric() || *c == '_')
                        .collect();
                    (!name.is_empty()).then_some(name)
                });
            Some(name.unwrap_or_else(|| "anonymous".into()))
        })
        .collect();
    (!names.is_empty()).then(|| names.join(" + "))
}

fn endpoint(t: &Transaction, opts: &Options) -> (String, String) {
    let mut path = fold_path(&t.path);
    if let Some(op) = graphql_ops(t) {
        path = format!("{path} · {op}");
    }
    let host = if opts.ignore_host { "" } else { &t.host };
    (format!("{} {host}{path}", t.method), path)
}

// ---------- shapes ----------

#[derive(Default)]
struct PathInfo {
    /// In how many calls the path appeared.
    count: u32,
    types: BTreeSet<&'static str>,
}

#[derive(Default)]
struct Shape {
    /// Calls whose body parsed as JSON.
    bodies: u32,
    paths: BTreeMap<String, PathInfo>,
}

fn walk(v: &Value, path: &str, depth: usize, out: &mut BTreeMap<String, BTreeSet<&'static str>>) {
    if out.len() > 500 || depth > 8 {
        return;
    }
    let ty = match v {
        Value::Null => "null",
        Value::Bool(_) => "boolean",
        Value::Number(_) => "number",
        Value::String(_) => "string",
        Value::Array(_) => "array",
        Value::Object(_) => "object",
    };
    if !path.is_empty() {
        out.entry(path.to_string()).or_default().insert(ty);
    }
    match v {
        Value::Object(m) => {
            for (k, x) in m {
                let p = if path.is_empty() {
                    k.clone()
                } else {
                    format!("{path}.{k}")
                };
                walk(x, &p, depth + 1, out);
            }
        }
        Value::Array(a) => {
            for x in a.iter().take(20) {
                walk(x, &format!("{path}[]"), depth + 1, out);
            }
        }
        _ => {}
    }
}

impl Shape {
    fn add_body(&mut self, text: Option<&str>) {
        let Some(text) = text else { return };
        let Ok(v) = serde_json::from_str::<Value>(text) else {
            return;
        };
        if !matches!(v, Value::Object(_) | Value::Array(_)) {
            return;
        }
        let mut one = BTreeMap::new();
        walk(&v, "", 0, &mut one);
        self.bodies += 1;
        for (p, types) in one {
            let e = self.paths.entry(p).or_default();
            e.count += 1;
            e.types.extend(types);
        }
    }
}

fn query_names(path: &str) -> BTreeSet<String> {
    path.split_once('?')
        .map(|(_, q)| {
            q.split('&')
                .filter_map(|kv| kv.split('=').next())
                .filter(|k| !k.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

// ---------- one endpoint ----------

struct Group<'a> {
    method: String,
    host: String,
    path: String,
    calls: Vec<&'a Transaction>,
}

struct Profile {
    stats: Stats,
    response: Shape,
    request: Shape,
    query: BTreeMap<String, u32>,
    content_types: BTreeSet<String>,
}

fn is_error(t: &Transaction) -> bool {
    t.state == TransactionState::Failed || t.status.is_some_and(|s| s >= 400)
}

fn content_type(t: &Transaction) -> Option<String> {
    t.response_headers
        .iter()
        .find(|h| h.name.eq_ignore_ascii_case("content-type"))
        .map(|h| {
            h.value
                .split(';')
                .next()
                .unwrap_or("")
                .trim()
                .to_ascii_lowercase()
        })
        .filter(|c| !c.is_empty())
}

fn profile(g: &Group) -> Profile {
    let mut statuses: BTreeMap<String, u32> = BTreeMap::new();
    let mut durations = Vec::new();
    let mut bytes = 0u64;
    let mut errors = 0;
    let mut response = Shape::default();
    let mut request = Shape::default();
    let mut query: BTreeMap<String, u32> = BTreeMap::new();
    let mut content_types = BTreeSet::new();
    for t in &g.calls {
        let key = match (t.status, t.state) {
            (Some(s), _) => s.to_string(),
            (None, _) => "failed".into(),
        };
        *statuses.entry(key).or_default() += 1;
        if is_error(t) {
            errors += 1;
        }
        durations.push(t.duration_ms);
        bytes += t.response_body_size;
        response.add_body(t.response_body_preview.as_deref());
        request.add_body(t.request_body_preview.as_deref());
        for q in query_names(&t.path) {
            *query.entry(q).or_default() += 1;
        }
        if let Some(c) = content_type(t) {
            content_types.insert(c);
        }
    }
    durations.sort_unstable();
    let n = g.calls.len().max(1) as u64;
    Profile {
        stats: Stats {
            calls: g.calls.len() as u32,
            statuses,
            errors,
            p50_ms: durations
                .get(durations.len().saturating_sub(1) / 2)
                .copied()
                .unwrap_or(0),
            avg_response_bytes: bytes / n,
        },
        response,
        request,
        query,
        content_types,
    }
}

fn fmt_ms(ms: u64) -> String {
    if ms >= 1000 {
        format!("{:.1} s", ms as f64 / 1000.0)
    } else {
        format!("{ms} ms")
    }
}

fn fmt_bytes(b: u64) -> String {
    if b >= 1024 * 1024 {
        format!("{:.1} MB", b as f64 / 1048576.0)
    } else if b >= 1024 {
        format!("{:.1} KB", b as f64 / 1024.0)
    } else {
        format!("{b} B")
    }
}

fn list(items: &[String]) -> String {
    let shown: Vec<&str> = items.iter().take(6).map(String::as_str).collect();
    let more = items.len().saturating_sub(shown.len());
    if more > 0 {
        format!("{} and {more} more", shown.join(", "))
    } else {
        shown.join(", ")
    }
}

fn statuses_text(s: &BTreeMap<String, u32>) -> String {
    s.iter()
        .map(|(k, n)| {
            if *n > 1 {
                format!("{k} ×{n}")
            } else {
                k.clone()
            }
        })
        .collect::<Vec<_>>()
        .join(", ")
}

fn error_statuses(g: &Group) -> BTreeMap<String, u32> {
    let mut m = BTreeMap::new();
    for t in g.calls.iter().filter(|t| is_error(t)) {
        let k = t
            .status
            .map(|s| s.to_string())
            .unwrap_or_else(|| "failed".into());
        *m.entry(k).or_default() += 1;
    }
    m
}

/// Fields in one shape but not the other, and types that changed, as findings.
fn compare_shapes(
    label: &str,
    kind: &str,
    a: &Shape,
    b: &Shape,
    lost: Severity,
    changed: Severity,
    out: &mut Vec<Finding>,
) {
    if a.bodies == 0 || b.bodies == 0 {
        return;
    }
    let common = |s: &Shape, p: &PathInfo| p.count * 2 >= s.bodies;
    let lost_paths: Vec<String> = a
        .paths
        .iter()
        .filter(|(p, i)| common(a, i) && !b.paths.contains_key(*p))
        .map(|(p, _)| p.clone())
        .collect();
    let gained: Vec<String> = b
        .paths
        .iter()
        .filter(|(p, i)| common(b, i) && !a.paths.contains_key(*p))
        .map(|(p, _)| p.clone())
        .collect();
    let mut retyped = Vec::new();
    let mut nullable = Vec::new();
    for (p, ia) in &a.paths {
        let Some(ib) = b.paths.get(p) else { continue };
        let new: Vec<&&str> = ib.types.difference(&ia.types).collect();
        if new.is_empty() {
            continue;
        }
        if new.len() == 1 && *new[0] == "null" {
            nullable.push(p.clone());
        } else {
            let from = ia.types.iter().copied().collect::<Vec<_>>().join("|");
            let to = ib.types.iter().copied().collect::<Vec<_>>().join("|");
            retyped.push(format!("{p} ({from} → {to})"));
        }
    }
    if !lost_paths.is_empty() {
        out.push(Finding {
            severity: lost,
            kind: format!("{kind}_fields"),
            message: format!("{label} no longer has: {}", list(&lost_paths)),
        });
    }
    if !retyped.is_empty() {
        out.push(Finding {
            severity: changed,
            kind: format!("{kind}_types"),
            message: format!("{label} types changed: {}", list(&retyped)),
        });
    }
    if !gained.is_empty() {
        out.push(Finding {
            severity: Severity::Info,
            kind: format!("{kind}_fields"),
            message: format!("{label} now also has: {}", list(&gained)),
        });
    }
    if !nullable.is_empty() {
        out.push(Finding {
            severity: Severity::Info,
            kind: format!("{kind}_types"),
            message: format!("{label} can now be null: {}", list(&nullable)),
        });
    }
}

fn compare_endpoint(ga: &Group, pa: &Profile, gb: &Group, pb: &Profile) -> Vec<Finding> {
    let mut f = Vec::new();
    let (a, b) = (&pa.stats, &pb.stats);

    // Status.
    if b.errors > 0 && a.errors == 0 {
        f.push(Finding {
            severity: Severity::Breaking,
            kind: "status".into(),
            message: format!(
                "Now failing: {} ({} of {} calls); before: {}",
                statuses_text(&error_statuses(gb)),
                b.errors,
                b.calls,
                statuses_text(&a.statuses)
            ),
        });
    } else if a.errors > 0 && b.errors == 0 {
        f.push(Finding {
            severity: Severity::Info,
            kind: "status".into(),
            message: format!(
                "No longer failing: was {}; now {}",
                statuses_text(&error_statuses(ga)),
                statuses_text(&b.statuses)
            ),
        });
    } else if a.errors > 0 && b.errors > 0 {
        let (ra, rb) = (
            a.errors as f64 / a.calls as f64,
            b.errors as f64 / b.calls as f64,
        );
        if rb > ra + 0.2 {
            f.push(Finding {
                severity: Severity::Warning,
                kind: "status".into(),
                message: format!(
                    "More failures: {:.0}% of calls → {:.0}% ({})",
                    ra * 100.0,
                    rb * 100.0,
                    statuses_text(&error_statuses(gb))
                ),
            });
        }
    } else {
        let sa: BTreeSet<&String> = a.statuses.keys().collect();
        let sb: BTreeSet<&String> = b.statuses.keys().collect();
        if sa != sb {
            f.push(Finding {
                severity: Severity::Info,
                kind: "status".into(),
                message: format!(
                    "Status changed: {} → {}",
                    statuses_text(&a.statuses),
                    statuses_text(&b.statuses)
                ),
            });
        }
    }

    // Response type, then fields.
    if !pa.content_types.is_empty()
        && !pb.content_types.is_empty()
        && pa.content_types != pb.content_types
    {
        f.push(Finding {
            severity: Severity::Breaking,
            kind: "content_type".into(),
            message: format!(
                "Response type changed: {} → {}",
                pa.content_types
                    .iter()
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(", "),
                pb.content_types
                    .iter()
                    .cloned()
                    .collect::<Vec<_>>()
                    .join(", ")
            ),
        });
    }
    compare_shapes(
        "Response",
        "response",
        &pa.response,
        &pb.response,
        Severity::Breaking,
        Severity::Breaking,
        &mut f,
    );

    // What the app sends.
    compare_shapes(
        "Request body",
        "request",
        &pa.request,
        &pb.request,
        Severity::Warning,
        Severity::Warning,
        &mut f,
    );
    let q_lost: Vec<String> = pa
        .query
        .keys()
        .filter(|k| !pb.query.contains_key(*k))
        .cloned()
        .collect();
    let q_new: Vec<String> = pb
        .query
        .keys()
        .filter(|k| !pa.query.contains_key(*k))
        .cloned()
        .collect();
    if !q_lost.is_empty() {
        f.push(Finding {
            severity: Severity::Warning,
            kind: "request".into(),
            message: format!("Query parameters no longer sent: {}", list(&q_lost)),
        });
    }
    if !q_new.is_empty() {
        f.push(Finding {
            severity: Severity::Info,
            kind: "request".into(),
            message: format!("New query parameters: {}", list(&q_new)),
        });
    }

    // How often, how fast, how big.
    let (ca, cb) = (a.calls as i64, b.calls as i64);
    if (ca - cb).abs() >= 2 && (cb >= 2 * ca || ca >= 2 * cb) {
        f.push(Finding {
            severity: Severity::Warning,
            kind: "calls".into(),
            message: format!("Called {cb} times, was {ca}"),
        });
    }
    if b.p50_ms * 10 > a.p50_ms * 13 && b.p50_ms >= a.p50_ms + 100 {
        f.push(Finding {
            severity: Severity::Warning,
            kind: "timing".into(),
            message: format!(
                "Slower: typical {} → {}",
                fmt_ms(a.p50_ms),
                fmt_ms(b.p50_ms)
            ),
        });
    } else if a.p50_ms * 10 > b.p50_ms * 13 && a.p50_ms >= b.p50_ms + 100 {
        f.push(Finding {
            severity: Severity::Info,
            kind: "timing".into(),
            message: format!(
                "Faster: typical {} → {}",
                fmt_ms(a.p50_ms),
                fmt_ms(b.p50_ms)
            ),
        });
    }
    let (sa, sb) = (a.avg_response_bytes, b.avg_response_bytes);
    if sb * 10 > sa * 13 && sb >= sa + 2048 {
        f.push(Finding {
            severity: Severity::Warning,
            kind: "size".into(),
            message: format!("Bigger response: {} → {}", fmt_bytes(sa), fmt_bytes(sb)),
        });
    } else if sa * 10 > sb * 13 && sa >= sb + 2048 {
        f.push(Finding {
            severity: Severity::Info,
            kind: "size".into(),
            message: format!("Smaller response: {} → {}", fmt_bytes(sa), fmt_bytes(sb)),
        });
    }
    f
}

// ---------- the whole comparison ----------

fn group<'a>(calls: &'a [Transaction], opts: &Options) -> BTreeMap<String, Group<'a>> {
    let mut map: BTreeMap<String, Group> = BTreeMap::new();
    for t in calls {
        if matches!(
            t.state,
            TransactionState::Tunneled | TransactionState::InProgress
        ) {
            continue;
        }
        let (key, path) = endpoint(t, opts);
        map.entry(key)
            .or_insert_with(|| Group {
                method: t.method.clone(),
                host: t.host.clone(),
                path,
                calls: Vec::new(),
            })
            .calls
            .push(t);
    }
    map
}

pub fn compare(
    a: &[Transaction],
    b: &[Transaction],
    a_label: &str,
    b_label: &str,
    opts: &Options,
) -> Comparison {
    let (ga, gb) = (group(a, opts), group(b, opts));
    let keys: BTreeSet<&String> = ga.keys().chain(gb.keys()).collect();
    let mut endpoints = Vec::new();
    for key in keys {
        let (xa, xb) = (ga.get(key), gb.get(key));
        let (pa, pb) = (xa.map(profile), xb.map(profile));
        let g = xb.or(xa).expect("a key comes from one of the groups");
        let (change, findings) = match (xa, xb, &pa, &pb) {
            (Some(xa), Some(xb), Some(pa), Some(pb)) => {
                let findings = compare_endpoint(xa, pa, xb, pb);
                (
                    if findings.is_empty() {
                        Change::Same
                    } else {
                        Change::Changed
                    },
                    findings,
                )
            }
            (None, Some(xb), _, Some(pb)) => {
                let mut f = vec![Finding {
                    severity: Severity::Info,
                    kind: "added".into(),
                    message: format!("New endpoint, {} call(s)", pb.stats.calls),
                }];
                if pb.stats.errors > 0 {
                    f.push(Finding {
                        severity: Severity::Breaking,
                        kind: "status".into(),
                        message: format!(
                            "New endpoint is failing: {} ({} of {} calls)",
                            statuses_text(&error_statuses(xb)),
                            pb.stats.errors,
                            pb.stats.calls
                        ),
                    });
                }
                (Change::Added, f)
            }
            (Some(_), None, Some(pa), _) => (
                Change::Removed,
                vec![Finding {
                    severity: Severity::Warning,
                    kind: "removed".into(),
                    message: format!(
                        "Not called in the new capture (was {} call(s))",
                        pa.stats.calls
                    ),
                }],
            ),
            _ => continue,
        };
        endpoints.push(EndpointDiff {
            key: key.clone(),
            method: g.method.clone(),
            host: g.host.clone(),
            path: g.path.clone(),
            change,
            a: pa.map(|p| p.stats),
            b: pb.map(|p| p.stats),
            findings,
        });
    }
    let worst = |e: &EndpointDiff| e.findings.iter().map(|f| f.severity).max();
    endpoints.sort_by(|x, y| {
        worst(y)
            .cmp(&worst(x))
            .then((x.change as u8).cmp(&(y.change as u8)))
            .then(x.key.cmp(&y.key))
    });
    let mut s = Summary {
        endpoints_a: ga.len(),
        endpoints_b: gb.len(),
        ..Default::default()
    };
    for e in &endpoints {
        match e.change {
            Change::Added => s.added += 1,
            Change::Removed => s.removed += 1,
            Change::Changed => s.changed += 1,
            Change::Same => s.same += 1,
        }
        match worst(e) {
            Some(Severity::Breaking) => s.breaking += 1,
            Some(Severity::Warning) => s.warnings += 1,
            _ => {}
        }
    }
    Comparison {
        a_label: a_label.into(),
        b_label: b_label.into(),
        a_calls: a.len(),
        b_calls: b.len(),
        summary: s,
        endpoints,
    }
}

impl Comparison {
    /// A readable report (the CLI prints it; agents get it from the MCP tool).
    pub fn to_text(&self, show_same: bool) -> String {
        let s = &self.summary;
        let mut out = format!(
            "{} → {}\n{} calls in {} endpoints → {} calls in {} endpoints\n\
             {} breaking · {} warnings · {} new · {} gone · {} unchanged\n",
            self.a_label,
            self.b_label,
            self.a_calls,
            s.endpoints_a,
            self.b_calls,
            s.endpoints_b,
            s.breaking,
            s.warnings,
            s.added,
            s.removed,
            s.same
        );
        for e in &self.endpoints {
            if e.change == Change::Same && !show_same {
                continue;
            }
            let tag = match e.findings.iter().map(|f| f.severity).max() {
                Some(Severity::Breaking) => "BREAKING",
                Some(Severity::Warning) => "warning ",
                Some(Severity::Info) => "info    ",
                None => "same    ",
            };
            out.push_str(&format!("\n[{tag}] {}\n", e.key));
            for f in &e.findings {
                let mark = match f.severity {
                    Severity::Breaking => "✗",
                    Severity::Warning => "!",
                    Severity::Info => "·",
                };
                out.push_str(&format!("   {mark} {}\n", f.message));
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Header;

    fn tx(method: &str, host: &str, path: &str, status: u16, body: &str) -> Transaction {
        Transaction {
            id: 1,
            started_at_ms: 0,
            duration_ms: 100,
            method: method.into(),
            scheme: "https".into(),
            host: host.into(),
            port: 443,
            path: path.into(),
            status: Some(status),
            state: if status >= 500 {
                TransactionState::Failed
            } else {
                TransactionState::Complete
            },
            error: None,
            decrypted: true,
            http_version: "HTTP/2".into(),
            upstream_http_version: None,
            request_headers: vec![],
            response_headers: vec![Header {
                name: "Content-Type".into(),
                value: "application/json".into(),
            }],
            request_body_size: 0,
            response_body_size: body.len() as u64,
            request_body_preview: None,
            response_body_preview: Some(body.into()),
            response_image: None,
            client_addr: "127.0.0.1:1".into(),
            websocket_messages: vec![],
            client_process: None,
            app_name: None,
            app_id: None,
            client_device: None,
            applied_rules: vec![],
        }
    }

    fn run(a: Vec<Transaction>, b: Vec<Transaction>) -> Comparison {
        compare(&a, &b, "A", "B", &Options::default())
    }

    fn msgs(c: &Comparison, key_part: &str) -> Vec<String> {
        c.endpoints
            .iter()
            .find(|e| e.key.contains(key_part))
            .unwrap()
            .findings
            .iter()
            .map(|f| f.message.clone())
            .collect()
    }

    #[test]
    fn the_same_calls_with_different_values_are_the_same() {
        let a = vec![tx(
            "GET",
            "api.acme.com",
            "/v2/users/101",
            200,
            r#"{"id":101,"name":"Ann"}"#,
        )];
        let b = vec![tx(
            "GET",
            "api.acme.com",
            "/v2/users/202",
            200,
            r#"{"id":202,"name":"Bob"}"#,
        )];
        let c = run(a, b);
        assert_eq!(c.summary.same, 1);
        assert_eq!(c.summary.breaking + c.summary.warnings, 0);
        assert_eq!(c.endpoints[0].path, "/v2/users/{id}");
    }

    #[test]
    fn a_lost_field_and_a_changed_type_are_breaking_and_a_new_field_is_not() {
        let a = vec![tx(
            "GET",
            "api.acme.com",
            "/v2/cart",
            200,
            r#"{"total":10,"currency":"USD","items":[{"sku":"a","price":3}]}"#,
        )];
        let b = vec![tx(
            "GET",
            "api.acme.com",
            "/v2/cart",
            200,
            r#"{"total":"10","items":[{"sku":"a","price":3,"discount":1}],"coupon":null}"#,
        )];
        let c = run(a, b);
        assert_eq!(c.summary.breaking, 1);
        let m = msgs(&c, "/v2/cart").join("\n");
        assert!(m.contains("no longer has: currency"), "{m}");
        assert!(m.contains("total (number → string)"), "{m}");
        assert!(
            m.contains("now also has") && m.contains("items[].discount"),
            "{m}"
        );
    }

    #[test]
    fn a_null_in_a_field_is_only_information() {
        let a = vec![tx("GET", "h", "/x", 200, r#"{"a":1}"#)];
        let b = vec![tx("GET", "h", "/x", 200, r#"{"a":null}"#)];
        let c = run(a, b);
        assert_eq!(c.summary.breaking, 0, "{:?}", msgs(&c, "/x"));
        assert!(msgs(&c, "/x")[0].contains("can now be null"));
    }

    #[test]
    fn a_call_that_starts_failing_is_breaking() {
        let a = vec![
            tx("POST", "h", "/pay", 200, "{}"),
            tx("POST", "h", "/pay", 200, "{}"),
        ];
        let b = vec![
            tx("POST", "h", "/pay", 200, "{}"),
            tx("POST", "h", "/pay", 503, "{}"),
        ];
        let c = run(a, b);
        assert_eq!(c.summary.breaking, 1);
        assert!(msgs(&c, "/pay")[0].starts_with("Now failing: 503"));
    }

    #[test]
    fn a_fixed_call_is_information() {
        let c = run(
            vec![tx("GET", "h", "/x", 500, "{}")],
            vec![tx("GET", "h", "/x", 200, "{}")],
        );
        assert_eq!(c.summary.breaking, 0);
        assert!(msgs(&c, "/x")[0].starts_with("No longer failing"));
    }

    #[test]
    fn new_and_dropped_endpoints_are_listed() {
        let c = run(
            vec![
                tx("GET", "h", "/old", 200, "{}"),
                tx("GET", "h", "/same", 200, "{}"),
            ],
            vec![
                tx("GET", "h", "/new", 200, "{}"),
                tx("GET", "h", "/same", 200, "{}"),
            ],
        );
        assert_eq!(
            (c.summary.added, c.summary.removed, c.summary.same),
            (1, 1, 1)
        );
        assert!(msgs(&c, "/old")[0].starts_with("Not called"));
        assert!(msgs(&c, "/new")[0].starts_with("New endpoint"));
    }

    #[test]
    fn a_new_endpoint_that_fails_is_breaking() {
        let c = run(vec![], vec![tx("GET", "h", "/new", 500, "{}")]);
        assert_eq!(c.summary.breaking, 1);
    }

    #[test]
    fn slower_bigger_and_chattier_are_warnings() {
        let mut slow = tx("GET", "h", "/x", 200, &"x".repeat(5000));
        slow.duration_ms = 900;
        let fast = tx("GET", "h", "/x", 200, "{}");
        let c = run(vec![fast.clone()], vec![slow]);
        let m = msgs(&c, "/x").join("\n");
        assert!(m.contains("Slower") && m.contains("Bigger response"), "{m}");
        assert_eq!(c.summary.warnings, 1);

        let c = run(
            vec![fast.clone()],
            vec![fast.clone(), fast.clone(), fast.clone()],
        );
        assert!(msgs(&c, "/x")[0].contains("Called 3 times, was 1"));
    }

    #[test]
    fn small_timing_differences_are_ignored() {
        let mut b = tx("GET", "h", "/x", 200, "{}");
        b.duration_ms = 130;
        let c = run(vec![tx("GET", "h", "/x", 200, "{}")], vec![b]);
        assert_eq!(c.summary.same, 1);
    }

    #[test]
    fn staging_and_production_match_when_the_host_is_ignored() {
        let a = vec![tx("GET", "staging.acme.com", "/v2/cart", 200, r#"{"a":1}"#)];
        let b = vec![tx("GET", "api.acme.com", "/v2/cart", 200, r#"{"a":1}"#)];
        assert_eq!(
            compare(&a, &b, "a", "b", &Options::default()).summary.added,
            1
        );
        let c = compare(&a, &b, "a", "b", &Options { ignore_host: true });
        assert_eq!(
            (c.summary.same, c.summary.added, c.summary.removed),
            (1, 0, 0)
        );
    }

    #[test]
    fn graphql_operations_are_separate_endpoints() {
        let mut one = tx("POST", "h", "/graphql", 200, r#"{"data":{}}"#);
        one.request_body_preview =
            Some(r#"{"operationName":"GetCart","query":"query GetCart { cart { id } }"}"#.into());
        let mut two = one.clone();
        two.request_body_preview = Some(r#"{"query":"mutation AddItem { add }"}"#.into());
        let c = run(vec![one.clone()], vec![one, two]);
        assert_eq!(c.summary.endpoints_b, 2);
        assert!(c.endpoints.iter().any(|e| e.path.ends_with("· AddItem")));
    }

    #[test]
    fn tunnels_are_left_out() {
        let mut t = tx("CONNECT", "h", "", 200, "");
        t.state = TransactionState::Tunneled;
        let c = run(vec![t], vec![]);
        assert_eq!(c.summary.endpoints_a, 0);
    }

    #[test]
    fn the_report_reads_well() {
        let c = run(
            vec![tx("GET", "h", "/x", 200, r#"{"a":1,"b":2}"#)],
            vec![tx("GET", "h", "/x", 200, r#"{"a":1}"#)],
        );
        let text = c.to_text(false);
        assert!(
            text.contains("[BREAKING] GET h/x") && text.contains("✗ Response no longer has: b"),
            "{text}"
        );
    }
}
