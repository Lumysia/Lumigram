use serde::Serialize;

/// Stable error codes the Swift side switches on. `detail` is for logs and the "why" in the message menu; it never
/// holds message text or key material.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Code {
    BadRequest,
    TooLarge,
    Malformed,
    NotEncrypted,
    NotForUs,
    IntegrityFailure,
    NotText,
    WrongPassphrase,
    NotASecretKey,
    MultipleKeys,
    NoEncryptionKey,
    NoSigningKey,
    Expired,
    Revoked,
    /// A key whose self-signatures use MD5, SHA-1 or RIPEMD-160 only.
    WeakHash,
    /// An export passphrase shorter than [`crate::ops::MIN_EXPORT_PASSPHRASE`].
    WeakPassphrase,
    Unsupported,
    Internal,
}

#[derive(Debug, Clone, Serialize)]
pub struct Failure {
    pub code: Code,
    pub detail: String,
}

impl Failure {
    pub fn new(code: Code, detail: impl Into<String>) -> Self {
        Failure { code, detail: detail.into() }
    }

    pub fn malformed(e: impl std::fmt::Display) -> Self {
        Failure::new(Code::Malformed, e.to_string())
    }

    pub fn internal(e: impl std::fmt::Display) -> Self {
        Failure::new(Code::Internal, e.to_string())
    }
}

pub type Result<T> = std::result::Result<T, Failure>;
