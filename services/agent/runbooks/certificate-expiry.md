# TLS certificate expiring

## Symptoms
Alert `cert_expiry` fires 14 days before a certificate expires. After expiry, clients fail with TLS handshake errors.

## Renew
1. Find the certificate in Key Vault and check its issuer policy.
2. For managed certificates, trigger renewal from the Key Vault certificate page.
3. For imported certificates, request a new one from the issuing CA and import it as a new version.

## Roll out
1. Services that reference the Key Vault secret without a version pick up the new certificate on restart.
2. Restart one replica first and confirm the new expiry date with `openssl s_client -connect host:443`.

## Escalate
Raise sev2 if expiry is less than 48 hours away; sev1 if it has already expired.
