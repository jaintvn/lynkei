//! Comparing two captures (two app builds), for the Mac app's Compare screen.

use lynkei_model::diff::{Options, compare};

use crate::{FfiTransaction, LynkeiError};
use lynkei_proxy::Transaction;

/// Reads a `.lynkei` session or a HAR file into calls, so the app can compare them.
#[uniffi::export]
pub fn load_capture_file(path: String) -> Result<Vec<FfiTransaction>, LynkeiError> {
    let text = std::fs::read_to_string(&path).map_err(|e| LynkeiError::Failed {
        reason: format!("reading {path}: {e}"),
    })?;
    let capture =
        lynkei_model::capture::load(&text).map_err(|reason| LynkeiError::Failed { reason })?;
    Ok(capture
        .calls
        .into_iter()
        .map(FfiTransaction::from)
        .collect())
}

/// Compares two captures and returns the report as JSON (see `lynkei_model::diff::Comparison`).
#[uniffi::export]
pub fn compare_captures(
    a: Vec<FfiTransaction>,
    b: Vec<FfiTransaction>,
    a_label: String,
    b_label: String,
    ignore_host: bool,
) -> String {
    let to_tx =
        |v: &[FfiTransaction]| -> Vec<Transaction> { v.iter().map(Transaction::from).collect() };
    let c = compare(
        &to_tx(&a),
        &to_tx(&b),
        &a_label,
        &b_label,
        &Options { ignore_host },
    );
    serde_json::to_string(&c).unwrap_or_else(|_| "{}".into())
}
