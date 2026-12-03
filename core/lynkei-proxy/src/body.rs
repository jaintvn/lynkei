//! Header hygiene and human-readable body previews.

use std::io::Read;

use http::header::{self, HeaderMap, HeaderName};

const HOP_BY_HOP: &[&str] = &[
    "connection",
    "proxy-connection",
    "keep-alive",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
];

/// Removes hop-by-hop headers (RFC 9110 §7.6.1), including any listed in `Connection`.
pub fn strip_hop_by_hop(headers: &mut HeaderMap) {
    let listed: Vec<HeaderName> = headers
        .get_all(header::CONNECTION)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(','))
        .filter_map(|name| HeaderName::from_bytes(name.trim().as_bytes()).ok())
        .collect();
    for name in listed {
        headers.remove(name);
    }
    // `te: trailers` is the one TE value allowed end to end (HTTP/2, gRPC depends on it).
    let keep_te = headers
        .get(header::TE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.trim().eq_ignore_ascii_case("trailers"));
    for name in HOP_BY_HOP {
        headers.remove(*name);
    }
    if keep_te {
        headers.insert(header::TE, http::HeaderValue::from_static("trailers"));
    }
}

/// Returns a UTF-8 preview of a textual body, decompressing gzip/deflate. `None` for binary bodies.
pub fn body_preview(headers: &HeaderMap, body: &[u8], max_bytes: usize) -> Option<String> {
    if body.is_empty() {
        return None;
    }
    let content_type = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    let lower_type = content_type.to_ascii_lowercase();
    if lower_type.contains("grpc") || lower_type.contains("protobuf") {
        // Binary, but readable once decoded: shown as JSON keyed by field number.
        let raw = decode_body(headers, body, max_bytes)?;
        if lower_type.contains("grpc-web-text") {
            return None;
        }
        let text = if lower_type.contains("grpc") {
            let grpc_enc = headers
                .get("grpc-encoding")
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_ascii_lowercase();
            crate::protobuf::decode_grpc(&raw, |f| {
                if grpc_enc.contains("gzip") {
                    inflate(flate2::read::GzDecoder::new(f), max_bytes)
                } else {
                    None
                }
            })?
        } else {
            crate::protobuf::decode_message(&raw)?
        };
        let mut text = text;
        if text.len() > max_bytes {
            text.truncate(text.floor_char_boundary(max_bytes));
            text.push_str("\n…[truncated]");
        }
        return Some(text);
    }
    if !content_type.is_empty() && !is_textual(content_type) {
        return None;
    }
    let encoding = headers
        .get(header::CONTENT_ENCODING)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    let decoded: Vec<u8> = match decode_encoding(&encoding, body, max_bytes) {
        Some(d) => d,
        None if is_known_encoding(&encoding) => return None,
        None => {
            return Some(format!(
                "[{encoding}-encoded body, {} bytes — Lynkei cannot decode this encoding]",
                body.len()
            ));
        }
    };
    if content_type.is_empty() && std::str::from_utf8(&decoded[..decoded.len().min(512)]).is_err() {
        return None;
    }
    let mut text = String::from_utf8_lossy(&decoded[..decoded.len().min(max_bytes)]).into_owned();
    if decoded.len() > max_bytes {
        text.push_str("\n…[truncated]");
    }
    Some(text)
}

/// Largest image body (after decompression) kept for the preview.
pub const MAX_IMAGE_BYTES: usize = 3 * 1024 * 1024;

/// The bytes of an image response, base64 encoded, when the body is an image Lynkei can show.
/// `None` for everything else, and for a body that was only partly captured.
pub fn image_of(headers: &HeaderMap, body: &[u8], complete: bool) -> Option<String> {
    use base64::Engine;
    if !complete || body.is_empty() {
        return None;
    }
    let content_type = headers
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_ascii_lowercase();
    if content_type.contains("svg") {
        return None; // text: shown from the body preview
    }
    let raw = decode_body(headers, body, MAX_IMAGE_BYTES + 1)?;
    if raw.len() > MAX_IMAGE_BYTES {
        return None;
    }
    let by_type = content_type.starts_with("image/");
    let by_bytes = sniff_image(&raw);
    if !(by_bytes || by_type) {
        return None;
    }
    Some(base64::engine::general_purpose::STANDARD.encode(raw))
}

/// Recognises the common image formats by their first bytes.
fn sniff_image(b: &[u8]) -> bool {
    b.starts_with(&[0x89, b'P', b'N', b'G'])
        || b.starts_with(&[0xFF, 0xD8, 0xFF])
        || b.starts_with(b"GIF8")
        || (b.len() > 12 && &b[0..4] == b"RIFF" && &b[8..12] == b"WEBP")
        || b.starts_with(b"BM")
        || b.starts_with(&[0, 0, 1, 0])
        || b.starts_with(b"II*\0")
        || b.starts_with(b"MM\0*")
        || (b.len() > 12 && &b[4..8] == b"ftyp" && (&b[8..12] == b"heic" || &b[8..12] == b"avif" || &b[8..12] == b"mif1"))
}

/// The body with any gzip, deflate, Brotli or zstd content-encoding removed. `None` for encodings Lynkei cannot decode.
pub fn decode_body(headers: &HeaderMap, body: &[u8], max_bytes: usize) -> Option<Vec<u8>> {
    let encoding = headers
        .get(header::CONTENT_ENCODING)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    decode_encoding(&encoding, body, max_bytes)
}

fn is_known_encoding(encoding: &str) -> bool {
    matches!(encoding, "" | "identity" | "gzip" | "x-gzip" | "deflate" | "br" | "zstd")
}

/// Decodes one content-encoding (gzip, deflate, Brotli, zstd). `None` when the encoding is unknown
/// or nothing could be decoded.
fn decode_encoding(encoding: &str, body: &[u8], max_bytes: usize) -> Option<Vec<u8>> {
    match encoding {
        "" | "identity" => Some(body.to_vec()),
        "gzip" | "x-gzip" => inflate(flate2::read::GzDecoder::new(body), max_bytes),
        "deflate" => inflate(flate2::read::ZlibDecoder::new(body), max_bytes)
            .or_else(|| inflate(flate2::read::DeflateDecoder::new(body), max_bytes)),
        "br" => inflate(brotli::Decompressor::new(body, 4096), max_bytes),
        "zstd" => {
            let dec = ruzstd::decoding::StreamingDecoder::new(body).ok()?;
            inflate(dec, max_bytes)
        }
        _ => None,
    }
}

/// Decompresses up to `max_bytes`. Keeps whatever decoded before an error, because streamed bodies
/// are captured only up to a limit and the compressed tail may be missing.
fn inflate(mut r: impl Read, max_bytes: usize) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let _ = r.by_ref().take(max_bytes as u64 + 1).read_to_end(&mut out);
    (!out.is_empty()).then_some(out)
}

fn is_textual(ct: &str) -> bool {
    let ct = ct.to_ascii_lowercase();
    ct.starts_with("text/")
        || [
            "json",
            "xml",
            "javascript",
            "x-www-form-urlencoded",
            "graphql",
            "yaml",
            "csv",
        ]
        .iter()
        .any(|k| ct.contains(k))
}

#[cfg(test)]
mod tests {
    use super::*;
    use http::HeaderValue;
    use std::io::Write;

    #[test]
    fn strips_hop_by_hop_and_connection_listed() {
        let mut h = HeaderMap::new();
        h.insert(
            "connection",
            HeaderValue::from_static("keep-alive, x-secret"),
        );
        h.insert("x-secret", HeaderValue::from_static("1"));
        h.insert("transfer-encoding", HeaderValue::from_static("chunked"));
        h.insert("content-type", HeaderValue::from_static("application/json"));
        strip_hop_by_hop(&mut h);
        assert_eq!(h.len(), 1);
        assert!(h.contains_key("content-type"));
    }

    #[test]
    fn keeps_te_trailers_for_grpc() {
        let mut h = HeaderMap::new();
        h.insert("te", HeaderValue::from_static("trailers"));
        strip_hop_by_hop(&mut h);
        assert_eq!(h.get("te").unwrap(), "trailers");
        let mut g = HeaderMap::new();
        g.insert("te", HeaderValue::from_static("gzip"));
        strip_hop_by_hop(&mut g);
        assert!(g.get("te").is_none());
    }

    #[test]
    fn previews_gzip_json_and_skips_images() {
        let mut enc = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
        enc.write_all(br#"{"ok":true}"#).unwrap();
        let gz = enc.finish().unwrap();
        let mut h = HeaderMap::new();
        h.insert(
            "content-type",
            HeaderValue::from_static("application/json; charset=utf-8"),
        );
        h.insert("content-encoding", HeaderValue::from_static("gzip"));
        assert_eq!(
            body_preview(&h, &gz, 1024).as_deref(),
            Some(r#"{"ok":true}"#)
        );

        let mut img = HeaderMap::new();
        img.insert("content-type", HeaderValue::from_static("image/webp"));
        assert_eq!(body_preview(&img, b"RIFF....", 1024), None);
    }

    fn json_headers(enc: &'static str) -> HeaderMap {
        let mut h = HeaderMap::new();
        h.insert("content-type", HeaderValue::from_static("application/json"));
        h.insert("content-encoding", HeaderValue::from_static(enc));
        h
    }

    #[test]
    fn previews_brotli_json() {
        let json = br#"{"items":[1,2,3],"ok":true}"#;
        let mut out = Vec::new();
        {
            let mut w = brotli::CompressorWriter::new(&mut out, 4096, 5, 22);
            w.write_all(json).unwrap();
        }
        let h = json_headers("br");
        assert_eq!(
            body_preview(&h, &out, 1024).as_deref(),
            Some(std::str::from_utf8(json).unwrap())
        );
        assert_eq!(decode_body(&h, &out, 1024).as_deref(), Some(&json[..]));
    }

    #[test]
    fn previews_zstd_json() {
        let json = br#"{"items":[1,2,3],"ok":true}"#;
        let z = ruzstd::encoding::compress_to_vec(&json[..], ruzstd::encoding::CompressionLevel::Fastest);
        let h = json_headers("zstd");
        assert_eq!(
            body_preview(&h, &z, 1024).as_deref(),
            Some(std::str::from_utf8(json).unwrap())
        );
        assert_eq!(decode_body(&h, &z, 1024).as_deref(), Some(&json[..]));
    }

    #[test]
    fn unknown_encoding_gets_a_note() {
        let h = json_headers("compress");
        let p = body_preview(&h, b"abc", 1024).unwrap();
        assert!(p.contains("compress-encoded body"));
    }

    #[test]
    fn keeps_png_and_skips_text_and_partial_bodies() {
        let png = [0x89, b'P', b'N', b'G', 13, 10, 26, 10, 0, 0, 0, 0];
        let mut h = HeaderMap::new();
        h.insert("content-type", HeaderValue::from_static("image/png"));
        let b64 = image_of(&h, &png, true).unwrap();
        assert_eq!(b64, "iVBORw0KGgoAAAAA");
        assert!(image_of(&h, &png, false).is_none(), "a truncated image cannot be drawn");

        let mut json = HeaderMap::new();
        json.insert("content-type", HeaderValue::from_static("application/json"));
        assert!(image_of(&json, br#"{"a":1}"#, true).is_none());

        // wrong or missing content type, right bytes
        let mut bin = HeaderMap::new();
        bin.insert("content-type", HeaderValue::from_static("application/octet-stream"));
        assert!(image_of(&bin, &png, true).is_some());

        // SVG is text, shown through the body preview
        let mut svg = HeaderMap::new();
        svg.insert("content-type", HeaderValue::from_static("image/svg+xml"));
        assert!(image_of(&svg, b"<svg/>", true).is_none());
    }

    #[test]
    fn gzip_compressed_image_is_unpacked() {
        let png = [0x89, b'P', b'N', b'G', 1, 2, 3, 4, 5, 6, 7, 8];
        let mut enc = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
        enc.write_all(&png).unwrap();
        let gz = enc.finish().unwrap();
        let mut h = HeaderMap::new();
        h.insert("content-type", HeaderValue::from_static("image/png"));
        h.insert("content-encoding", HeaderValue::from_static("gzip"));
        use base64::Engine;
        assert_eq!(image_of(&h, &gz, true).unwrap(), base64::engine::general_purpose::STANDARD.encode(png));
    }

    #[test]
    fn truncates_long_bodies() {
        let mut h = HeaderMap::new();
        h.insert("content-type", HeaderValue::from_static("text/plain"));
        let p = body_preview(&h, &[b'a'; 100], 10).unwrap();
        assert!(p.starts_with("aaaaaaaaaa") && p.ends_with("[truncated]"));
    }
}
