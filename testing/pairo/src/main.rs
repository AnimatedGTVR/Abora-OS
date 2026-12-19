use std::{process::ExitCode, env, fs};

fn check(name: &str, path: &str) -> bool {
    match fs::metadata(path) {
        Ok(_) => { println!("PASS | {name}"); true }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            println!("WARN | {name} | missing"); false
        }
        Err(_) => { println!("UNKNOWN | {name} | inaccessible"); false }
    }
}

fn scan(mode: &str) -> ExitCode {
    println!("Pairo 0.1.0 | {mode} | local read-only checks");
    let mut ok = true;
    for (name, path) in [
        ("Nix store", "/nix/store"),
        ("Active system generation", "/run/current-system"),
        ("OS metadata", "/etc/os-release"),
        ("Kernel metadata", "/proc/sys/kernel/osrelease"),
        ("Systemd runtime", "/run/systemd/system"),
    ] { ok &= check(name, path); }
    if mode != "quick" {
        for (name, path) in [
            ("Nix database", "/nix/var/nix/db/db.sqlite"),
            ("System profile", "/nix/var/nix/profiles/system"),
            ("Hardware configuration", "/etc/nixos/hardware-configuration.nix"),
            ("System configuration", "/etc/nixos/configuration.nix"),
        ] { ok &= check(name, path); }
    }
    if mode == "developer" {
        for (name, path) in [
            ("Local flake", "/etc/nixos/flake.nix"),
            ("Local flake lock", "/etc/nixos/flake.lock"),
        ] { ok &= check(name, path); }
        println!("UNKNOWN | Flake evaluation | not implemented");
    }
    println!("NOTE | Presence checks do not establish integrity; alternative configuration paths may be valid.");
    println!("UNKNOWN | Driver, package and service integrity | not implemented");
    if ok { ExitCode::SUCCESS } else { ExitCode::from(1) }
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["scan", mode] if matches!(*mode, "quick" | "full" | "developer") => scan(mode),
        ["connect", _] | ["disconnect"] => {
            eprintln!("Pairing transport is not implemented in this preview.");
            ExitCode::from(2)
        }
        ["--help"] | [] => {
            println!("Pairo preview\nUsage: pairo scan <quick|full|developer>\nPairing is not available yet.");
            ExitCode::SUCCESS
        }
        _ => { eprintln!("Invalid arguments; see pairo --help"); ExitCode::from(2) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn existing_path_passes() { assert!(check("root", "/")); }
    #[test]
    fn missing_path_warns() { assert!(!check("missing", "/proc/self/pairo-nonexistent")); }
}
