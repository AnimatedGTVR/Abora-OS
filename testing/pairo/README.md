# Pairo — Abora Testing

Pairo is an experimental, read-only Linux diagnostic CLI. It runs fixed checks
locally, without requiring sudo, and exports only status descriptions rather than
raw logs, usernames, configuration contents, device identifiers or command output.

## Build and test

```sh
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
cargo build --release --locked
```

On an x86_64 system with Nix flakes, the preview is also available directly
from the repository root with `nix run .#pairo -- scan quick` or
`nix run .#pairo -- web developer`. This is opt-in; Pairo is not installed
by default yet.

## Local diagnostics

```sh
./target/release/pairo scan quick
./target/release/pairo scan developer --json
./target/release/pairo export developer pairo-report.json
```

Modes: quick (basic health and disk space), full (additional system, package,
filesystem and device checks), developer (also checks local Nix flake presence
and syntax where appropriate). Different distributions receive different checks.
Nix flake parsing does not evaluate inputs or build a system. Protected files,
unavailable commands and unsupported checks are explicitly marked unknown or
skipped. A clean report is not proof that the entire system is healthy.

Scan exit codes: 0 = no reported warnings (unknown/skipped may remain),
1 = at least one warning, 2 = CLI or operational error. Export creates a new
0600 file and never overwrites an existing report.

## Local browser pairing

```sh
./target/release/pairo web developer
```

1. Open the private URL printed in the terminal **on the same computer**.
2. Enter the six-digit code displayed in the browser into the Pairo terminal.
3. Review the scan's findings in the terminal, then type `SHARE` to approve
   displaying them in the browser. Enter anything else to cancel.
4. The browser refreshes to display the real report and its JSON. Press Enter
   in the terminal when finished.

The viewer binds to a randomly allocated IPv4 loopback port, uses a random
256-bit URL capability and a separate client token, and expires five minutes
after the initial session opens. Reports are held in process memory and are not
uploaded. No browser request can start a scan, choose a command, modify files,
or trigger repairs. Do not share the private URL. Closing the terminal or
ending the session stops the listener; the report may remain visible in an
already-open browser tab until that tab is closed.

This is a local preview, **not** a public pairing service. The public
aboraos.org pager requires a separate authenticated HTTPS backend, deployment
review and explicit consent design. Do not expose the loopback viewer through
a reverse proxy, port forward, or tunnel.

## Release gate

Before promoting Pairo from preview, verify the local browser workflow and all
scan modes on an installed Abora system and a non-NixOS system, check the Nix
package build and installer delivery paths, and review security and privacy
boundaries. Package/driver content integrity and full Nix evaluation remain
unverified by Pairo.
