//! Which parts of a certificate may be used, and when.
//!
//! rPGP parses and verifies single signatures but leaves the policy to the caller: which self-signature counts,
//! whether a key is expired or revoked, which subkey encrypts. A signature that fails to verify is ignored rather
//! than rejecting the whole certificate, because certificates from other tools often carry third-party or stale
//! signatures. So is a self-signature over a weak hash (MD5, SHA-1, RIPEMD-160), except a revocation: being told a
//! key is revoked is never a risk.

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
    /// A post-quantum hybrid encryption key (RFC 9980 ML-KEM + X25519/X448).
    pub pq: bool,
}

pub fn is_pq(algorithm: PublicKeyAlgorithm) -> bool {
    matches!(algorithm, PublicKeyAlgorithm::MlKem768X25519 | PublicKeyAlgorithm::MlKem1024X448)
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
    /// A valid binding (direct-key or user ID self-signature) gives the primary key its properties.
    pub bound: bool,
    /// Some self-signature was valid but ignored for its weak hash, which may be why parts are missing.
    pub weak_signatures: bool,
    /// Valid user IDs, the primary one first.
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

    fn newest_encryption_key(&self, time: u32, pq: bool) -> Option<&KeyRef> {
        if !self.is_valid_at(time) {
            return None;
        }
        self.encryption.iter().filter(|k| k.pq == pq && k.usable_at(time)).max_by_key(|k| k.created)
    }

    /// The newest classic encryption key usable at `time`, else the newest post-quantum one.
    pub fn encryption_key(&self, time: u32) -> Option<&KeyRef> {
        self.newest_encryption_key(time, false).or_else(|| self.newest_encryption_key(time, true))
    }

    /// The newest post-quantum encryption key usable at `time`.
    pub fn pq_encryption_key(&self, time: u32) -> Option<&KeyRef> {
        self.newest_encryption_key(time, true)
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

    pub fn primary_user_id(&self) -> Option<&str> {
        self.user_ids.first().map(String::as_str)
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

/// A self-signature that counts: revocations whatever their hash, everything else only over a strong one.
/// `weak` notes one that verified but was ignored for its hash.
/// (EdDSA keys already fail to verify over a short hash; that counts as weak too.)
fn counts(sig: &Signature, verified: bool, revocation: bool, weak: &mut bool) -> bool {
    let strong = crate::ops::strong_hash(sig.hash_alg());
    if !strong && !revocation {
        *weak = true;
    }
    verified && (strong || revocation)
}

fn valid_user_sigs<'s>(cert: &SignedPublicKey, user: &'s SignedUser, weak: &mut bool) -> Vec<&'s Signature> {
    user.signatures
        .iter()
        .filter(|s| {
            let revocation = s.typ() == Some(SignatureType::CertRevocation);
            (is_certification(s.typ()) || revocation)
                && counts(s, s.verify_certification(&cert.primary_key, Tag::UserId, &user.id).is_ok(), revocation, weak)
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

    let mut weak = false;
    let kept_direct =
        newest(cert.details.direct_signatures.iter().filter(|s| {
            s.typ() == Some(SignatureType::Key) && counts(s, s.verify_key(primary).is_ok(), false, &mut weak)
        }))
        .cloned();

    let mut kept_users: Vec<(usize, Signature)> = Vec::new();
    let mut primary_user: Option<usize> = None;
    for (index, user) in cert.details.users.iter().enumerate() {
        let sigs = valid_user_sigs(cert, user, &mut weak);
        let Some(latest) = newest(sigs.into_iter()) else { continue };
        if !is_certification(latest.typ()) {
            continue; // the newest valid statement about this user ID revokes it
        }
        let is_primary = latest.is_primary();
        let better = match primary_user.map(|i| &kept_users[i].1) {
            Some(current) if current.is_primary() && !is_primary => false,
            Some(current) if current.is_primary() == is_primary && created(current) >= created(latest) => false,
            _ => true,
        };
        if better {
            primary_user = Some(kept_users.len());
        }
        kept_users.push((index, latest.clone()));
    }
    // Only the primary user ID is kept and shared: a key message shouldn't hand out every name and address on a
    // key imported from elsewhere. It can't go without one: GnuPG refuses keys without a user ID, and without a
    // direct-key signature the primary key's properties come from it.
    let primary_user_sig = primary_user.map(|i| kept_users[i].1.clone());
    let user_ids: Vec<String> = primary_user
        .into_iter()
        .chain((0..kept_users.len()).filter(|i| Some(*i) != primary_user))
        .map(|i| String::from_utf8_lossy(cert.details.users[kept_users[i].0].id.id()).into_owned())
        .collect();
    let kept_users: Vec<(usize, Signature)> = primary_user.map(|i| kept_users[i].clone()).into_iter().collect();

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
            pq: is_pq(primary.algorithm()),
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
            if let Some((key_ref, sig, f)) = evaluate_subkey(cert, index, sub, &mut weak) {
                if f.encrypt && sub.key.algorithm().can_encrypt() {
                    encryption.push(key_ref.clone());
                }
                if f.sign && sub.key.algorithm().can_sign() && has_back_signature(cert, sub, &sig, &mut weak) {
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
        revoked,
        bound: has_binding,
        weak_signatures: weak,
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
    weak: &mut bool,
) -> Option<(KeyRef, Signature, Flags)> {
    let verifies = |s: &Signature| s.verify_subkey_binding(&cert.primary_key, &sub.key).is_ok();
    if sub.signatures.iter().any(|s| s.typ() == Some(SignatureType::SubkeyRevocation) && verifies(s)) {
        return None;
    }
    let binding = newest(
        sub.signatures
            .iter()
            .filter(|s| s.typ() == Some(SignatureType::SubkeyBinding) && counts(s, verifies(s), false, weak)),
    )?;
    let created = sub.key.created_at().as_secs();
    let key_ref = KeyRef {
        component: Component::Subkey(index),
        fingerprint: sub.key.fingerprint(),
        key_id: sub.key.legacy_key_id(),
        created,
        expires: expiry(created, binding),
        pq: is_pq(sub.key.algorithm()),
    };
    let f = flags(binding, sub.key.algorithm());
    Some((key_ref, binding.clone(), f))
}

/// A signing subkey must prove it agrees to the binding (RFC 9580 5.2.1, "primary key binding").
fn has_back_signature(cert: &SignedPublicKey, sub: &SignedPublicSubKey, binding: &Signature, weak: &mut bool) -> bool {
    binding.embedded_signature().is_some_and(|back| {
        back.typ() == Some(SignatureType::KeyBinding)
            && counts(back, back.verify_primary_key_binding(&sub.key, &cert.primary_key).is_ok(), false, weak)
    })
}

/// The certificate with only what [`evaluate`] uses: the primary user ID, live subkeys, one self-signature each.
/// This is what we share, so a key message stays small however many signatures the key collected elsewhere.
pub fn minimize(cert: &SignedPublicKey, view: &CertView) -> SignedPublicKey {
    let users = view
        .kept_users
        .iter()
        .map(|(i, sig)| SignedUser::new(cert.details.users[*i].id.clone(), vec![sig.clone()]))
        .collect();
    let details = SignedKeyDetails::new(Vec::new(), view.kept_direct.iter().cloned().collect(), users, Vec::new());
    let mut subkeys: Vec<SignedPublicSubKey> = view
        .kept_subkeys
        .iter()
        .map(|(i, sig)| SignedPublicSubKey::new(cert.public_subkeys[*i].key.clone(), vec![sig.clone()]))
        .collect();
    // A revoked subkey stays, with its binding and revocation: without them an older copy of the key, merged in
    // later, would bring the subkey back as if it had never been revoked.
    for sub in &cert.public_subkeys {
        let verifies = |s: &Signature| s.verify_subkey_binding(&cert.primary_key, &sub.key).is_ok();
        let revocations: Vec<Signature> = sub
            .signatures
            .iter()
            .filter(|s| s.typ() == Some(SignatureType::SubkeyRevocation) && verifies(s))
            .cloned()
            .collect();
        if revocations.is_empty() {
            continue;
        }
        let binding =
            newest(sub.signatures.iter().filter(|s| s.typ() == Some(SignatureType::SubkeyBinding) && verifies(s)));
        subkeys
            .push(SignedPublicSubKey::new(sub.key.clone(), binding.into_iter().cloned().chain(revocations).collect()));
    }
    SignedPublicKey::new(cert.primary_key.clone(), details, subkeys)
}
