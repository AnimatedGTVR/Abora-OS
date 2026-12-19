mod broker;
mod pairing;
mod token;
mod web;

use std::{env, fs, process::{Command, ExitCode, Stdio}, thread, time::{Duration, Instant}};

#[derive(Clone, Copy)]
struct Finding { component: &'static str, status: &'static str, description: &'static str }

fn presence(component: &'static str, path: &str) -> Finding {
    let (status, description) = match fs::metadata(path) {
        Ok(_) => ("pass", "Expected path exists; contents not verified."),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => ("warning", "Expected path missing; alternative layouts may be valid."),
        Err(_) => ("unknown", "Path inaccessible."),
    };
    Finding { component, status, description }
}

// Fixed commands only; discard raw output to avoid exporting private data.
fn probe(component: &'static str, program: &str, args: &[&str]) -> Finding {
    let mut child = match Command::new(program).args(args).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() {
        Ok(c) => c,
        Err(_) => return Finding { component, status: "unknown", description: "Command unavailable." },
    };
    let start = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(s)) => return if s.success() {
                Finding { component, status: "pass", description: "Diagnostic command succeeded." }
            } else {
                Finding { component, status: "warning", description: "Diagnostic command returned nonzero; investigate locally." }
            },
            Ok(None) if start.elapsed() < Duration::from_secs(10) => thread::sleep(Duration::from_millis(50)),
            _ => { let _ = child.kill(); let _ = child.wait(); return Finding { component, status: "unknown", description: "Diagnostic timed out or could not complete." }; }
        }
    }
}

fn distro_id(text: &str) -> &str {
    text.lines().find_map(|line| line.strip_prefix("ID=")).map(|id| id.trim_matches('"')).unwrap_or("unknown")
}

fn applicable(findings: &mut [Finding], nixos: bool, abora: bool) {
    for f in findings {
        let nix_only = matches!(f.component, "Active system generation" | "System profile" | "Hardware configuration" | "System configuration" | "Local flake" | "Local flake lock" | "Flake syntax" | "Flake evaluation");
        if (nix_only && !nixos && !abora) || (f.component == "ANIX executable" && !abora) {
            f.status = "skipped";
            f.description = "Not applicable to detected distribution.";
        }
    }
}

fn package_result(success: bool, stderr: &str) -> Finding {
    let denied = stderr.lines().any(|l| l.contains("Permission denied"));
    let other = stderr.lines().any(|l| !l.trim().is_empty() && !l.contains("Permission denied"));
    let (status, description) = if denied && !other {
        ("unknown", "Protected package files could not be inspected without additional permissions.")
    } else if !success || other {
        ("warning", "Package file check reported an issue; inspect pacman -Qk locally.")
    } else {
        ("pass", "Package file presence check succeeded; contents not verified.")
    };
    Finding { component: "Installed package file presence", status, description }
}

fn package_presence() -> Finding {
    use std::io::Read;
    let unknown = Finding { component: "Installed package file presence", status: "unknown", description: "Package check unavailable, incomplete or timed out." };
    let mut child = match Command::new("pacman").arg("-Qk").env("LC_ALL", "C")
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped()).spawn() {
        Ok(c) => c, Err(_) => return unknown,
    };
    let Some(stderr) = child.stderr.take() else { let _ = child.kill(); let _ = child.wait(); return unknown; };
    let reader = thread::spawn(move || {
        let mut data = Vec::new();
        stderr.take(262145).read_to_end(&mut data).map(|_| data)
    });
    let start = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                return match reader.join() {
                    Ok(Ok(data)) if data.len() <= 262144 => package_result(status.success(), &String::from_utf8_lossy(&data)),
                    _ => unknown,
                };
            }
            Ok(None) if start.elapsed() < Duration::from_secs(30) => thread::sleep(Duration::from_millis(50)),
            _ => { let _ = child.kill(); let _ = child.wait(); return unknown; }
        }
    }
}

// Capture bounded output for checks whose exit status alone is insufficient.
// Output is interpreted locally and never included in a diagnostic report.
fn capture_stdout(program: &str, args: &[&str]) -> Option<String> {
    use std::io::Read;
    use std::sync::mpsc;
    let mut child = Command::new(program).args(args).env("LC_ALL", "C")
        .stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    let Some(stdout) = child.stdout.take() else {
        let _ = child.kill();
        let _ = child.wait();
        return None;
    };
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let mut data = Vec::new();
        let result = stdout.take(65537).read_to_end(&mut data).ok()
            .filter(|_| data.len() <= 65536)
            .and_then(|_| String::from_utf8(data).ok());
        let _ = tx.send(result);
    });
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => {
                return rx.recv_timeout(deadline.saturating_duration_since(Instant::now())).ok().flatten();
            }
            Ok(Some(_)) => return None,
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(50)),
            _ => { let _ = child.kill(); let _ = child.wait(); return None; }
        }
    }
}

fn failed_unit_result(output: Option<&str>) -> Finding {
    let (status, description) = match output {
        Some(text) if text.trim().is_empty() => ("pass", "No failed systemd units were listed."),
        Some(_) => ("warning", "Systemd lists one or more failed units; inspect systemctl --failed locally."),
        None => ("unknown", "Failed systemd units could not be queried."),
    };
    Finding { component: "Systemd failed units", status, description }
}

fn failed_services() -> Finding {
    if !std::path::Path::new("/run/systemd/system").is_dir() {
        return Finding { component: "Systemd failed units", status: "skipped", description: "Systemd runtime is not detected." };
    }
    let output = capture_stdout("systemctl", &["list-units", "--state=failed", "--no-pager", "--no-legend", "--plain"]);
    failed_unit_result(output.as_deref())
}

fn disk_usage_result(output: Option<&str>) -> Finding {
    // POSIX df -P output: filesystem, blocks, used, available, capacity, mount.
    let percent = output.and_then(|text| text.lines().nth(1))
        .and_then(|line| line.split_whitespace().nth(4))
        .and_then(|value| value.strip_suffix('%'))
        .and_then(|value| value.parse::<u32>().ok());
    let (status, description) = match percent {
        Some(p) if p >= 95 => ("warning", "Root filesystem is at least 95 percent used; investigate free space locally."),
        Some(p) if p >= 85 => ("warning", "Root filesystem is at least 85 percent used."),
        Some(_) => ("pass", "Root filesystem is below the disk usage warning threshold."),
        None => ("unknown", "Root filesystem usage could not be determined."),
    };
    Finding { component: "Root filesystem capacity", status, description }
}

fn root_disk_usage() -> Finding {
    let output = capture_stdout("df", &["-Pk", "/"]);
    disk_usage_result(output.as_deref())
}

fn flake_syntax() -> Finding {
    if !std::path::Path::new("/etc/nixos/flake.nix").is_file() {
        return Finding { component: "Flake syntax", status: "unknown", description: "Standard flake file is missing or inaccessible; no parse performed." };
    }
    // Parse only, without resolving inputs, evaluating configurations, or building.
    let result = probe("Flake syntax", "nix-instantiate", &["--parse", "/etc/nixos/flake.nix"]);
    let description = match result.status {
        "pass" => "Local flake parsed successfully; inputs and evaluation are not verified.",
        "warning" => "Local flake parse returned nonzero; inspect nix-instantiate --parse locally.",
        _ => "Local flake syntax could not be verified.",
    };
    Finding { description, ..result }
}

fn path_executable(name: &str) -> bool {
    use std::os::unix::fs::PermissionsExt;
    env::var_os("PATH").is_some_and(|paths| env::split_paths(&paths).any(|p| {
        fs::metadata(p.join(name)).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
    }))
}

fn executable_finding(component: &'static str, name: &str) -> Finding {
    if path_executable(name) {
        Finding { component, status: "pass", description: "Executable found on PATH; behavior not verified." }
    } else {
        Finding { component, status: "unknown", description: "Executable not found on PATH or inaccessible." }
    }
}

fn scan(mode: &str) -> Vec<Finding> {
    let os = fs::read_to_string("/etc/os-release").unwrap_or_default();
    let id = distro_id(&os);
    let abora = id == "abora" || id == "aboraos" || os.lines().any(|l| l.starts_with("NAME=") && l.to_ascii_lowercase().contains("abora"));
    let nixos = id == "nixos";
    let abora = abora || (nixos && std::path::Path::new("/etc/abora").is_dir());

    let mut results = vec![
        presence("Nix store", "/nix/store"),
        presence("Active system generation", "/run/current-system"),
        presence("OS metadata", "/etc/os-release"),
        presence("Kernel metadata", "/proc/sys/kernel/osrelease"),
        presence("Systemd runtime", "/run/systemd/system"),
        probe("Nix executable", "nix", &["--version"]),
        if std::path::Path::new("/run/systemd/system").is_dir() {
            probe("Systemd health", "systemctl", &["is-system-running"])
        } else {
            Finding { component: "Systemd health", status: "skipped", description: "Systemd runtime is not detected." }
        },
        root_disk_usage(),
    ];
    if mode != "quick" {
        results.extend([
            presence("Nix database", "/nix/var/nix/db/db.sqlite"),
            presence("System profile", "/nix/var/nix/profiles/system"),
            presence("Hardware configuration", "/etc/nixos/hardware-configuration.nix"),
            presence("System configuration", "/etc/nixos/configuration.nix"),
            executable_finding("ANIX executable", "anix"),
            presence("PCI device inventory", "/sys/bus/pci/devices"),
            presence("Graphics device inventory", "/sys/class/drm"),
        ]);
    }
    if mode == "developer" {
        results.extend([
            presence("Local flake", "/etc/nixos/flake.nix"),
            presence("Local flake lock", "/etc/nixos/flake.lock"),
            if nixos || abora { flake_syntax() } else {
                Finding { component: "Flake syntax", status: "unknown", description: "NixOS distribution not established; no parse performed." }
            },
            Finding { component: "Flake evaluation", status: "unknown", description: "Full evaluation is not performed by this read-only scan." },
        ]);
    }
    results.push(Finding { component: "Package and driver integrity", status: "unknown", description: "Full package and driver content integrity has not been verified." });
    if id != "unknown" {
        applicable(&mut results, nixos, abora);
        if !nixos && !abora && fs::metadata("/nix/store").is_err() {
            for f in &mut results {
                if matches!(f.component, "Nix store" | "Nix database" | "Nix executable") {
                    f.status = "skipped";
                    f.description = "Nix is not required on this distribution.";
                }
            }
        }
    }
    if mode != "quick" && matches!(id, "arch" | "cachyos" | "endeavouros") {
        results.push(probe("Pacman database consistency", "pacman", &["-Dk"]));
    }
    if mode != "quick" {
        results.extend([
            failed_services(),
            probe("Mounted filesystem table readability", "findmnt", &["--kernel", "--noheadings"]),
            presence("Memory information", "/proc/meminfo"),
            presence("Kernel module inventory", "/proc/modules"),
        ]);
        if matches!(id, "arch" | "cachyos" | "endeavouros") {
            results.push(package_presence());
        }
        if nixos || abora {
            results.extend([
                probe("Nix store query", "nix-store", &["--query", "--references", "/run/current-system"]),
                probe("Active system closure query", "nix-store", &["--query", "--requisites", "/run/current-system"]),
                presence("Booted system generation", "/run/booted-system"),
                presence("Nix daemon socket", "/nix/var/nix/daemon-socket/socket"),
                executable_finding("Abora command", "abora"),
            ]);
            if !abora {
                if let Some(f) = results.last_mut() {
                    f.status = "skipped";
                    f.description = "Not applicable to detected distribution.";
                }
            }
        }
    }
    results
}

// Escape fields even though the current scanner emits only fixed descriptions.
fn json_string(value: &str) -> String {
    let mut result = String::from("\"");
    for ch in value.chars() {
        match ch {
            '"' => result.push_str("\\\""),
            '\\' => result.push_str("\\\\"),
            '\n' => result.push_str("\\n"),
            '\r' => result.push_str("\\r"),
            '\t' => result.push_str("\\t"),
            c if c.is_control() && (c as u32) < 0x20 => {
                result.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => result.push(c),
        }
    }
    result.push('"');
    result
}

fn json(mode: &str, findings: &[Finding]) -> String {
    let rows = findings.iter().map(|f| format!(
        r#"{{"component":{},"status":{},"description":{}}}"#,
        json_string(f.component), json_string(f.status), json_string(f.description)
    )).collect::<Vec<_>>().join(",");
    format!(r#"{{"product":"Pairo","schema":1,"mode":{},"simulated":false,"findings":[{}]}}"#, json_string(mode), rows)
}

fn export_report(mode: &str, path: &str) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    let report = json(mode, &scan(mode));
    let mut file = fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    file.write_all(report.as_bytes())?;
    file.write_all(b"\n")?;
    file.sync_all()
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let a: Vec<&str> = args.iter().map(String::as_str).collect();
    match a.as_slice() {
        ["scan", mode] | ["scan", mode, "--json"] if matches!(*mode, "quick" | "full" | "developer") => {
            let findings = scan(mode);
            if a.len() == 3 { println!("{}", json(mode, &findings)); }
            else { for f in &findings { println!("{} | {} | {}", f.status, f.component, f.description); } }
            if findings.iter().any(|f| f.status == "warning") { ExitCode::from(1) } else { ExitCode::SUCCESS }
        }
        ["export", mode, path] if matches!(*mode, "quick" | "full" | "developer") => {
            match export_report(mode, path) {
                Ok(()) => { println!("Local diagnostic report saved. Review before sharing."); ExitCode::SUCCESS }
                Err(e) => { eprintln!("Could not export report: {e}"); ExitCode::from(2) }
            }
        }
        ["web", mode] if matches!(*mode, "quick" | "full" | "developer") => {
            match web::run(mode) {
                Ok(()) => ExitCode::SUCCESS,
                Err(e) => { eprintln!("Local browser session failed: {e}"); ExitCode::from(2) }
            }
        }
        ["--help"] | [] => { println!("Pairo preview\nUsage: pairo scan <quick|full|developer> [--json]\nUsage: pairo export <quick|full|developer> <new-file>\nUsage: pairo web <quick|full|developer>\nExit 1 means warnings; unknown checks are not passes. Browser sessions are local only."); ExitCode::SUCCESS }
        _ => { eprintln!("Unsupported command; see pairo --help"); ExitCode::from(2) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn failed_units_classified_by_content() {
        assert_eq!(failed_unit_result(Some("")).status, "pass");
        assert_eq!(failed_unit_result(Some("example.service loaded failed failed")).status, "warning");
        assert_eq!(failed_unit_result(None).status, "unknown");
    }
    #[test] fn disk_capacity_classification() {
        assert_eq!(disk_usage_result(Some("header\n/dev/sda 100 10 90 10% /")).status, "pass");
        assert_eq!(disk_usage_result(Some("header\n/dev/sda 100 95 5 95% /")).status, "warning");
        assert_eq!(disk_usage_result(Some("invalid")).status, "unknown");
    }
    #[test] fn missing_executable_unknown() {
        assert_eq!(executable_finding("test", "pairo-nonexistent-93f02").status, "unknown");
    }
    #[test] fn distro_parsing() { assert_eq!(distro_id("NAME=Test\nID=\"cachyos\""), "cachyos"); }
    #[test] fn skips_nixos_on_arch() {
        let mut f = [presence("Local flake", "/proc/self/pairo-nonexistent")];
        applicable(&mut f, false, false);
        assert_eq!(f[0].status, "skipped");
    }
    #[test] fn unavailable_command_is_unknown() {
        assert_eq!(probe("missing", "/proc/self/pairo-nonexistent", &[]).status, "unknown");
    }
    #[test] fn nonzero_command_warns() {
        assert_eq!(probe("false", "false", &[]).status, "warning");
    }
    #[test] fn permission_only_is_unknown() {
        assert_eq!(package_result(false, "warning: file (Permission denied)").status, "unknown");
    }
    #[test] fn mixed_package_errors_warn() {
        assert_eq!(package_result(false, "warning: file (Permission denied)\nwarning: missing file").status, "warning");
    }
    #[test] fn package_success_passes() {
        assert_eq!(package_result(true, "").status, "pass");
    }
    #[test] fn existing_path() { assert_eq!(presence("root", "/").status, "pass"); }
    #[test] fn missing_path() { assert_eq!(presence("missing", "/proc/self/pairo-nonexistent").status, "warning"); }
    #[test] fn report_marks_real_scan() { assert!(json("quick", &[]).contains(r#""simulated":false"#)); }
}
