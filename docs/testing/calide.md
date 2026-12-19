# CaliDE native preview

This experimental desktop uses upstream CaliDE and Sookie main snapshots as recorded in
`nix/pkgs/calide/pins.json`, with immutable source hashes in `sources.json`.
A separate GNOME 51-era nixpkgs pin supplies the compositor libraries without
changing Abora's own package set or replacing Mutter. New upstream commits are
deliberately not fetched at login; refresh the pins, Cargo.lock and source
hashes together, then rebuild and test.

On a Nix-enabled x86_64 development system:

```sh
nix --extra-experimental-features "nix-command flakes" build .#calide
```

The package targets the shell, Sookie-linked compositor, settings app, services and
Wayland session entry. The draft installer profile is CaliDE (preview), with
automatic login disabled so a compositor failure does not force a login loop.
Do not select the preview on an important installation before a disposable VM
has passed login, input, graphics, session exit, and rollback testing.

CaliDE is not an official replacement for GNOME yet.
