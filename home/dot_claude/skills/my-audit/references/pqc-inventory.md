# Post-quantum cryptography inventory

Read code, config, dependencies and lockfiles, keys and certificates, and infrastructure definitions
for use of RSA, elliptic curves, and Diffie-Hellman. Include KMS keys, certificates, TLS policies, and
service account keys. Keep the inventory read-only. No code, config, or key changes, branches, PRs,
external connections, production access, or team cloud and infrastructure commands. Record only the
path and kind of private keys, tokens, passwords, and personal notes.

For each item, record file and line, what it protects, the replacement and its parameter set, current
key length or curve, whether the provider or library supports the change, and the integration work
involved. Label inferences 推測 and empty categories 該当なし.

Prioritize the longest confidentiality lifetimes and put encryption and key exchange ahead of
signatures. Check current official and vendor guidance before naming versions or product settings.
Evaluate ML-KEM for key exchange, ML-DSA for signatures, and SLH-DSA for long-lived signatures.
Choose appropriate strength for the use, prefer a hybrid classical and post-quantum exchange
where supported, and keep the algorithm replaceable. Flag SHA-1 and MD5 for legacy cleanup,
prioritized by security use, and AES-128 for migration to AES-256.

List external dependencies from the code and what the operator should verify, such as CDN TLS, KMS,
identity providers, SSH destinations, or managed services. Use the audit report delivery with
.ccv/artifacts/pqc-audit.html, giving counts, the highest-priority five items, and the report link.

For requested fixes, follow the review follow-up workflow. Verify each change where it runs, such as
openssl version in the rebuilt image or recomputed hashes after a migration. Check negotiated
key exchange in service logs only with the required deployment authorization.
