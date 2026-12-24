# Vendored SSH stack

DreamCompute vendors Citadel 0.12.0 and Joannis/swift-nio-ssh 0.3.4 so the iOS client can talk to modern Ubuntu OpenSSH.

## Patches

- RSA user authentication signs with `rsa-sha2-256` (RFC 8332). The key blob stays `ssh-rsa`.
- NIOSSH advertises `publicKeyAuthAlgorithmName` separately from the key blob prefix.
- NIOSSH accepts keyboard-interactive authentication (`keyboard-interactive`, INFO_REQUEST 60, INFO_RESPONSE 61).
- Citadel login timeout is 30 seconds.
- NIOSSH and Citadel send `keepalive@openssh.com` global requests so idle SSH sessions stay alive.
