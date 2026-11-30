//! Which parts of a certificate may be used, and when.
//!
//! rPGP parses and verifies single signatures but leaves the policy to the caller: which self-signature counts,
//! whether a key is expired or revoked, which subkey encrypts. A signature that fails to verify is ignored rather
//! than rejecting the whole certificate, because certificates from other tools often carry third-party or stale
//! signatures.

use pgp::{
    composed::{SignedKeyDetails, SignedPublicKey, SignedPublicSubKey},
    crypto::public_key::PublicKeyAlgorithm,
    packet::{Signature, SignatureType},
    types::{Fingerprint, KeyDetails, KeyId, SignedUser, Tag, Timestamp},
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Component {
    Primary,
    Subkey(usize),
}

#[derive(Debug, Clone)]
pub struct KeyRef {
    pub component: Component,
    pub fingerprint: Fingerprint,
    pub key_id: KeyId,
    pub created: u32,
    pub expires: Option<u32>,
}

impl KeyRef {
    pub fn usable_at(&self, time: u32) -> bool {
        self.created <= time.saturating_add(CLOCK_SKEW) && self.expires.is_none_or(|end| time < end)
    }
}

/// Signatures made a little "in the future" by a device whose clock runs ahead are still accepted.
const CLOCK_SKEW: u32 = 600;

#[derive(Debug, Clone)]
pub struct CertView {
    pub fingerprint: Fingerprint,
    pub created: u32,
    pub expires: Option<u32>,
    pub revoked: bool,
    pub user_ids: Vec<String>,
    pub encryption: Vec<KeyRef>,
    pub signing: Vec<KeyRef>,
    /// Indices of the users and subkeys kept by [`minimize`], with the self-signature each keeps.
    kept_users: Vec<(usize, Signature)>,
    kept_direct: Option<Signature>,
    kept_subkeys: Vec<(usize, Signature)>,
}

impl CertView {
    pub fn is_valid_at(&self, time: u32) -> bool {
        !self.revoked && self.created <= time.saturating_add(CLOCK_SKEW) && self.expires.is_none_or(|end| time < end)
    }

    /// The newest encryption key usable at `time`.
    pub fn encryption_key(&self, time: u32) -> Option<&KeyRef> {
        if !self.is_valid_at(time) {
            return None;
        }
        self.encryption.iter().filter(|k| k.usable_at(time)).max_by_key(|k| k.created)
    }

    /// Every signing key that was usable at `time`.
    pub fn signing_keys_at(&self, time: u32) -> Vec<&KeyRef> {
        if !self.is_valid_at(time) {
            return Vec::new();
        }
        self.signing.iter().filter(|k| k.usable_at(time)).collect()
    }

    pub fn signing_key(&self, time: u32) -> Option<&KeyRef> {
        self.signing_keys_at(time).into_iter().max_by_key(|k| k.created)
    }
}

fn created(sig: &Signature) -> u32 {
    sig.created().map(Timestamp::as_secs).unwrap_or(0)
}

fn newest<'s>(sigs: impl Iterator<Item = &'s Signature>) -> Option<&'s Signature> {
    sigs.max_by_key(|s| created(s))
}

fn expiry(created: u32, sig: &Signature) -> Option<u32> {
    match sig.key_expiration_time() {
        Some(d) if d.as_secs() > 0 => Some(created.saturating_add(d.as_secs())),
        _ => None,
    }
}

fn is_certification(typ: Option<SignatureType>) -> bool {
    matches!(
        typ,
        Some(
            SignatureType::CertGeneric
                | SignatureType::CertPersona
                | SignatureType::CertCasual
                | SignatureType::CertPositive
        )
    )
}

struct Flags {
    sign: bool,
    encrypt: bool,
}

/// Key flags of a self-signature; a signature without them gets what the algorithm can do (as GnuPG does).
fn flags(sig: &Signature, algorithm: PublicKeyAlgorithm) -> Flags {
    let f = sig.key_flags();
    let any = f.certify() || f.sign() || f.encrypt_comms() || f.encrypt_storage() || f.authentication();
    if any {
        Flags { sign: f.sign(), encrypt: f.encrypt_comms() || f.encrypt_storage() }
    } else {
        Flags { sign: algorithm.can_sign(), encrypt: algorithm.can_encrypt() }
    }
}

fn valid_user_sigs<'s>(cert: &SignedPublicKey, user: &'s SignedUser) -> Vec<&'s Signature> {
    user.signatures
        .iter()
        .filter(|s| {
            (is_certification(s.typ()) || s.typ() == Some(SignatureType::CertRevocation))
                && s.verify_certification(&cert.primary_key, Tag::UserId, &user.id).is_ok()
        })
        .collect()
}

pub fn evaluate(cert: &SignedPublicKey) -> CertView {
    let primary = &cert.primary_key;
    let primary_created = primary.created_at().as_secs();

    let revoked = cert
        .details
        .revocation_signatures
        .iter()
        .any(|s| s.typ() == Some(SignatureType::KeyRevocation) && s.verify_key(primary).is_ok());

    let kept_direct = newest(
        cert.details
            .direct_signatures
            .iter()
            .filter(|s| s.typ() == Some(SignatureType::Key) && s.verify_key(primary).is_ok()),
    )
    .cloned();

    let mut kept_users = Vec::new();
    let mut user_ids = Vec::new();
    let mut primary_user_sig: Option<Signature> = None;
    for (index, user) in cert.details.users.iter().enumerate() {
        let sigs = valid_user_sigs(cert, user);
        let Some(latest) = newest(sigs.into_iter()) else { continue };
        if !is_certification(latest.typ()) {
            continue; // the newest valid statement about this user ID revokes it
        }
        let is_primary = latest.is_primary();
        user_ids.push(String::from_utf8_lossy(user.id.id()).into_owned());
        match &primary_user_sig {
            Some(current) if current.is_primary() && !is_primary => {}
            Some(current) if current.is_primary() == is_primary && created(current) >= created(latest) => {}
            _ => primary_user_sig = Some(latest.clone()),
        }
        kept_users.push((index, latest.clone()));
    }

    // RFC 9580 5.2.3.10: the primary key's properties come from the direct-key signature, else the primary user ID.
    let binding = kept_direct.clone().or(primary_user_sig);
    let has_binding = binding.is_some();
    let expires = binding.as_ref().and_then(|s| expiry(primary_created, s));
    let mut encryption = Vec::new();
    let mut signing = Vec::new();
    if let Some(sig) = &binding {
        let f = flags(sig, primary.algorithm());
        let key = KeyRef {
            component: Component::Primary,
            fingerprint: primary.fingerprint(),
            key_id: primary.legacy_key_id(),
            created: primary_created,
            expires,
        };
        if f.encrypt && primary.algorithm().can_encrypt() {
            encryption.push(key.clone());
        }
        if f.sign && primary.algorithm().can_sign() {
            signing.push(key);
        }
    }

    let mut kept_subkeys = Vec::new();
    if has_binding {
        for (index, sub) in cert.public_subkeys.iter().enumerate() {
            if let Some((key_ref, sig, f)) = evaluate_subkey(cert, index, sub) {
                if f.encrypt && sub.key.algorithm().can_encrypt() {
                    encryption.push(key_ref.clone());
                }
                if f.sign && sub.key.algorithm().can_sign() && has_back_signature(cert, sub, &sig) {
                    signing.push(key_ref);
                }
                kept_subkeys.push((index, sig));
            }
        }
    }

    CertView {
        fingerprint: primary.fingerprint(),
        created: primary_created,
        expires,
        revoked: revoked || !has_binding,
        user_ids,
        encryption,
        signing,
        kept_users,
        kept_direct,
        kept_subkeys,
    }
}

fn evaluate_subkey(
    cert: &SignedPublicKey,
    index: usize,
    sub: &SignedPublicSubKey,
) -> Option<(KeyRef, Signature, Flags)> {
    let valid = |typ: SignatureType| {
        sub.signatures
            .iter()
            .filter(move |s| s.typ() == Some(typ) && s.verify_subkey_binding(&cert.primary_key, &sub.key).is_ok())
    };
    if valid(SignatureType::SubkeyRevocation).next().is_some() {
        return None;
    }
    let binding = newest(valid(SignatureType::SubkeyBinding))?;
    let created = sub.key.created_at().as_secs();
    let key_ref = KeyRef {
        component: Component::Subkey(index),
        fingerprint: sub.key.fingerprint(),
        key_id: sub.key.legacy_key_id(),
        created,
        expires: expiry(created, binding),
    };
    let f = flags(binding, sub.key.algorithm());
    Some((key_ref, binding.clone(), f))
}

/// A signing subkey must prove it agrees to the binding (RFC 9580 5.2.1, "primary key binding").
fn has_back_signature(cert: &SignedPublicKey, sub: &SignedPublicSubKey, binding: &Signature) -> bool {
    binding.embedded_signature().is_some_and(|back| {
        back.typ() == Some(SignatureType::KeyBinding)
            && back.verify_primary_key_binding(&sub.key, &cert.primary_key).is_ok()
    })
}

/// The certificate with only what [`evaluate`] uses: valid user IDs, live subkeys, one self-signature each.
/// This is what we share, so a key message stays small however many signatures the key collected elsewhere.
pub fn minimize(cert: &SignedPublicKey, view: &CertView) -> SignedPublicKey {
    let users = view
        .kept_users
        .iter()
        .map(|(i, sig)| SignedUser::new(cert.details.users[*i].id.clone(), vec![sig.clone()]))
        .collect();
    let details = SignedKeyDetails::new(Vec::new(), view.kept_direct.iter().cloned().collect(), users, Vec::new());
    let subkeys = view
        .kept_subkeys
        .iter()
        .map(|(i, sig)| SignedPublicSubKey::new(cert.public_subkeys[*i].key.clone(), vec![sig.clone()]))
        .collect();
    SignedPublicKey::new(cert.primary_key.clone(), details, subkeys)
}
