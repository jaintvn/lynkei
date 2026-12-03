//! Reading a saved capture: a `.lynkei` session file (what *Share Session* writes) or a HAR file.

use serde::Deserialize;
use serde_json::Value;

use crate::{Header, Transaction, TransactionState};

#[derive(Deserialize)]
struct SessionDoc {
    #[serde(default)]
    name: String,
    calls: Vec<Call>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Hdr {
    name: String,
    value: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Call {
    #[serde(default)]
    started_at_ms: u64,
    #[serde(default)]
    duration_ms: u64,
    method: String,
    #[serde(default)]
    scheme: String,
    host: String,
    #[serde(default)]
    port: u16,
    path: String,
    status: Option<u16>,
    #[serde(default)]
    state: String,
    error: Option<String>,
    #[serde(default)]
    decrypted: bool,
    #[serde(default)]
    http_version: String,
    upstream_http_version: Option<String>,
    #[serde(default)]
    request_headers: Vec<Hdr>,
    #[serde(default)]
    response_headers: Vec<Hdr>,
    #[serde(default)]
    request_body_size: u64,
    #[serde(default)]
    response_body_size: u64,
    request_body_preview: Option<String>,
    response_body_preview: Option<String>,
    #[serde(default)]
    client_addr: String,
    client_process: Option<String>,
    app_name: Option<String>,
    app_id: Option<String>,
    client_device: Option<String>,
    #[serde(default)]
    applied_rules: Vec<String>,
}

fn state(s: &str) -> TransactionState {
    match s {
        "failed" | "inProgress" => TransactionState::Failed,
        "tunneled" => TransactionState::Tunneled,
        _ => TransactionState::Complete,
    }
}

/// A capture and a name for it (the session's name, or `None` for a HAR file).
pub struct Capture {
    pub name: Option<String>,
    pub calls: Vec<Transaction>,
}

/// Calls as `lynkei search --json` prints them: one JSON object per line (or a JSON array).
fn load_calls(text: &str) -> Option<Vec<Transaction>> {
    let calls: Vec<Transaction> = match serde_json::from_str::<Value>(text) {
        Ok(Value::Array(a)) => a
            .into_iter()
            .map(serde_json::from_value)
            .collect::<Result<_, _>>()
            .ok()?,
        Ok(_) => return None,
        Err(_) => text
            .lines()
            .map(str::trim)
            .filter(|l| l.starts_with('{'))
            .map(serde_json::from_str)
            .collect::<Result<_, _>>()
            .ok()?,
    };
    (!calls.is_empty()).then_some(calls)
}

/// Reads a `.lynkei` session, a HAR file, or `lynkei search --json` output. Calls are numbered
/// from 1 (except for the last kind, which keeps its own ids).
pub fn load(text: &str) -> Result<Capture, String> {
    if let Some(calls) = load_calls(text) {
        return Ok(Capture { name: None, calls });
    }
    let doc: Value = serde_json::from_str(text).map_err(|e| format!("not valid JSON: {e}"))?;
    if doc.get("format").and_then(Value::as_str) == Some("lynkei-session") {
        let s: SessionDoc =
            serde_json::from_value(doc).map_err(|e| format!("not a Lynkei session: {e}"))?;
        let hdrs = |v: Vec<Hdr>| -> Vec<Header> {
            v.into_iter()
                .map(|h| Header {
                    name: h.name,
                    value: h.value,
                })
                .collect()
        };
        let calls = s
            .calls
            .into_iter()
            .enumerate()
            .map(|(i, c)| Transaction {
                id: i as u64 + 1,
                started_at_ms: c.started_at_ms,
                duration_ms: c.duration_ms,
                method: c.method,
                scheme: c.scheme,
                host: c.host,
                port: c.port,
                path: c.path,
                status: c.status,
                state: state(&c.state),
                error: c.error,
                decrypted: c.decrypted,
                http_version: c.http_version,
                upstream_http_version: c.upstream_http_version,
                request_headers: hdrs(c.request_headers),
                response_headers: hdrs(c.response_headers),
                request_body_size: c.request_body_size,
                response_body_size: c.response_body_size,
                request_body_preview: c.request_body_preview,
                response_body_preview: c.response_body_preview,
                response_image: None,
                client_addr: c.client_addr,
                websocket_messages: vec![],
                client_process: c.client_process,
                app_name: c.app_name,
                app_id: c.app_id,
                client_device: c.client_device,
                applied_rules: c.applied_rules,
            })
            .collect();
        return Ok(Capture {
            name: Some(s.name).filter(|n| !n.is_empty()),
            calls,
        });
    }
    if doc.pointer("/log/entries").is_some() {
        return Ok(Capture {
            name: None,
            calls: crate::har::import(text, 1)?,
        });
    }
    Err("not a Lynkei session (.lynkei), a HAR file or `lynkei search --json` output".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_session_file() {
        let text = r#"{"format":"lynkei-session","version":1,"name":"checkout v2","createdAtMs":1,"lynkeiVersion":"0.4.1","secretsHidden":true,
            "calls":[{"id":9,"startedAtMs":100,"durationMs":42,"method":"GET","url":"https://api.acme.com/v2/cart","scheme":"https","host":"api.acme.com","port":443,
            "path":"/v2/cart?x=1","status":200,"state":"complete","decrypted":true,"httpVersion":"HTTP/2","requestHeaders":[],"responseHeaders":[{"name":"Content-Type","value":"application/json"}],
            "requestBodySize":0,"responseBodySize":11,"responseBodyPreview":"{\"ok\":true}","clientAddr":"127.0.0.1:1","websocketMessages":[],"appliedRules":[]}],
            "scenarios":[]}"#;
        let c = load(text).unwrap();
        assert_eq!(c.name.as_deref(), Some("checkout v2"));
        assert_eq!(c.calls.len(), 1);
        assert_eq!(c.calls[0].host, "api.acme.com");
        assert_eq!(c.calls[0].response_headers[0].name, "Content-Type");
        assert_eq!(c.calls[0].state, TransactionState::Complete);
    }

    #[test]
    fn reads_search_output_as_lines_or_an_array() {
        let line = r#"{"id":3,"started_at_ms":5,"duration_ms":7,"method":"GET","scheme":"https","host":"api.acme.com","port":443,"path":"/v2/x","status":200,"state":"Complete","error":null,"decrypted":true,"http_version":"HTTP/2","upstream_http_version":null,"request_headers":[],"response_headers":[],"request_body_size":0,"response_body_size":0,"request_body_preview":null,"response_body_preview":null,"client_addr":"127.0.0.1:1"}"#;
        let lines = format!("{line}\n{line}\n");
        assert_eq!(load(&lines).unwrap().calls.len(), 2);
        assert_eq!(load(&format!("[{line}]")).unwrap().calls.len(), 1);
    }

    #[test]
    fn rejects_other_files() {
        assert!(load("{}").is_err());
        assert!(load("nope").is_err());
    }
}
