# Abora Testing Pairo

Pairo is a proposed Rust-based, opt-in system diagnostics tool. The public pager.html interface generates a cryptographically random, short-lived pairing code. The local Pairo client requires explicit approval before a session starts. Pairing requires an authenticated transport, rate limiting, expiration and single-use codes; a code alone is not authorization to run commands.

## Diagnostic scope

- Installed Abora version, channel and generation health.
- Nix flake metadata, lock consistency and evaluation failures (no lock writes).
- Missing required packages, files and executables.
- Failed systemd units, storage capacity and hardware/driver compatibility.
- ANIX, ABT and recovery health, with bounded read-only checks.

## Privacy and safety

Run as an ordinary user. No arbitrary remote shell, privilege escalation, automatic repair, persistent background access or raw log upload. Use fixed diagnostic operations with timeouts and output limits. Redact usernames, hostnames, paths, credentials and identifiers before showing an export preview. Users approve any transfer and can disconnect at any time. Report inaccessible checks as unknown, not passed. Do not claim exhaustive bug detection.

## Release gates

Implement and test the Rust client, pairing transport and website interface before advertising Pairo as available. CaliDE integration and gaming kernel changes require separate build and boot validation. Backport only independently reviewed fixes and their tests; do not merge the entire development branch.
