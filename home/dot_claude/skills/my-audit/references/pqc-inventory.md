# Post-quantum crypto inventory

Read-only inventory of where the repository depends on RSA, elliptic-curve cryptography (ECDSA, Ed25519, ECDH, X25519), or Diffie-Hellman, with a replacement plan.

## Constraints

- Read files only. Change no code, config, or keys; create no branch or PR; connect to no external service or production environment. For a team repository, also run no cloud or infrastructure CLI (for example `gcloud`, `terraform`).
- Never write the contents of private keys, tokens, passwords, or personal notes. Record only the path and the kind.
- Write 該当なし for a category with no hits. Mark anything inferred as 推測.

## Scope

Search code, config, dependencies including lock files, key files, and certificate files. Include infrastructure definitions when present: KMS keys, certificates, load balancer SSL policies, and service account keys.

## Columns (one item per row)

| Column | Content |
|---|---|
| ファイル:行 | Location |
| 守っているもの | What the crypto protects |
| 代わりの方式 | Key exchange → ML-KEM; signatures → ML-DSA; long-lived signatures such as firmware or root certificates → SLH-DSA as a candidate |
| 今すぐ置き換え / 対応待ち | Whether it can be replaced now or waits on a library or provider |
| 強度 | Current strength: RSA key length or curve name; for PQC, the parameter set such as ML-KEM-512/768/1024 |
| 差し替えやすさ | 設定1行 / コード変更が要る / ライブラリが固定 |

## Order

Put first what must stay secret longest, because traffic recorded now can be decrypted later. Encryption and key exchange come before signatures.

## Extra marks

- SHA-1 and MD5: legacy cleanup. Raise priority for password storage or other security use; state it when the use is non-security, such as a cache key.
- AES-128: migrate to AES-256.

## Outside the repository

List dependencies the code reveals but the repository does not control: CDN TLS, KMS, identity providers, SSH destinations, managed cloud services. For each, name the service and what must be checked there.

## Recommendations to assume

- Choose the highest strength the use allows.
- Do not rely on lattice schemes alone; combine them with a classical scheme (hybrid).
- Design so the algorithm can be swapped later (crypto agility).

Check the current official guidance and vendor documentation before naming a product setting or version; cite the URL.

## Output

One HTML report with a count summary, the table, the extra marks, and the outside-the-repository list. When the client offers an artifact tool, write it to `.ccv/artifacts/pqc-audit.html` and register it. Follow the HTML rules in SKILL.md step 4: fluid full width without `max-width` on `body` or `main`, no sideways scrolling at 390 px, and no options or questions in the HTML. The final reply gives the counts, the top five items, and the report link.

## Fixing selected items later

When the user asks to fix items from the inventory, follow step 5 of `SKILL.md`. Verify each change where it runs: for example, print `openssl version` inside a rebuilt image, recompute hashes when switching MD5 to SHA-256, and confirm a hybrid key exchange such as X25519MLKEM768 in the service's logs only when the user has approved a deploy.
