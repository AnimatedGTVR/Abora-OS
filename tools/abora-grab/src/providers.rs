//! The package sources grab knows: Nix (or Lix, its fork), Flatpak and Snap.

use std::path::Path;

use crate::grab::normalize;
use crate::runner::Runner;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Nix,
    Flatpak,
    Snap,
}

impl Kind {
    pub const ALL: [Kind; 3] = [Kind::Nix, Kind::Flatpak, Kind::Snap];

    pub fn parse(name: &str) -> Option<Kind> {
        match name {
            "nix" | "lix" | "nixpkgs" => Some(Kind::Nix),
            "flatpak" | "flathub" => Some(Kind::Flatpak),
            "snap" => Some(Kind::Snap),
            _ => None,
        }
    }

    pub fn program(self) -> &'static str {
        match self {
            Kind::Nix => "nix",
            Kind::Flatpak => "flatpak",
            Kind::Snap => "snap",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Candidate {
    pub id: String,
    pub name: String,
    pub summary: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Scope {
    User,
    System,
}

pub struct Settings {
    pub scope: Scope,
    /// The system flake whose pinned nixpkgs installs should use.
    pub config_dir: String,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            scope: Scope::User,
            config_dir: std::env::var("ANIX_SYSTEM_CONFIG").unwrap_or_else(|_| "/etc/nixos".into()),
        }
    }
}

const NIX_FLAGS: [&str; 2] = ["--extra-experimental-features", "nix-command flakes"];

/// Shows "lix" when the nix command is really Lix.
pub fn nix_flavor(runner: &mut dyn Runner) -> &'static str {
    match runner.capture(&["nix", "--version"]) {
        Ok(v) if v.to_lowercase().contains("lix") => "lix",
        _ => "nix",
    }
}

fn nixpkgs_args(settings: &Settings) -> Vec<String> {
    if Path::new(&settings.config_dir).join("flake.lock").is_file() {
        vec!["--inputs-from".into(), settings.config_dir.clone()]
    } else {
        Vec::new()
    }
}

fn argv(parts: &[String]) -> Vec<&str> {
    parts.iter().map(String::as_str).collect()
}

/// The exact command that installs `id` from `kind`.
pub fn install_command(
    kind: Kind,
    id: &str,
    runner: &mut dyn Runner,
    settings: &Settings,
) -> Vec<String> {
    let mut cmd: Vec<String> = Vec::new();
    match kind {
        Kind::Nix => {
            // Newer Nix renamed `profile install` to `profile add`.
            let mut probe = vec!["nix"];
            probe.extend(NIX_FLAGS);
            probe.extend(["profile", "add", "--help"]);
            let verb = if runner.capture(&probe).is_ok() {
                "add"
            } else {
                "install"
            };
            cmd.push("nix".into());
            cmd.extend(NIX_FLAGS.map(String::from));
            cmd.extend(["profile".into(), verb.into()]);
            cmd.extend(nixpkgs_args(settings));
            cmd.push(format!("nixpkgs#{id}"));
        }
        Kind::Flatpak => {
            cmd.extend(
                [
                    "flatpak",
                    "install",
                    "--noninteractive",
                    scope_flag(settings),
                    "flathub",
                    id,
                ]
                .map(String::from),
            );
        }
        Kind::Snap => cmd.extend(["snap", "install", id].map(String::from)),
    }
    cmd
}

/// Commands that must succeed before `install_command`. A per-user Flatpak install needs Flathub in the
/// user's own installation: Abora only sets it up system-wide, so without this the install fails with
/// "No remote refs found for 'flathub'".
pub fn prepare_commands(
    kind: Kind,
    settings: &Settings,
    runner: &mut dyn Runner,
) -> Vec<Vec<String>> {
    match kind {
        // Only when this scope has no Flathub yet: `remote-add --if-not-exists` still fetches the
        // .flatpakrepo URL first (failing offline even with a working mirror) and can reset an existing
        // remote's filter.
        Kind::Flatpak if has_flathub(settings, runner) => Vec::new(),
        Kind::Flatpak => vec![[
            "flatpak",
            "remote-add",
            scope_flag(settings),
            "--if-not-exists",
            "flathub",
            FLATHUB_REPO,
        ]
        .map(String::from)
        .to_vec()],
        Kind::Nix | Kind::Snap => Vec::new(),
    }
}

const FLATHUB_REPO: &str = "https://dl.flathub.org/repo/flathub.flatpakrepo";

fn has_flathub(settings: &Settings, runner: &mut dyn Runner) -> bool {
    runner
        .capture(&["flatpak", "remotes", scope_flag(settings), "--columns=name"])
        .is_ok_and(|out| out.lines().any(|name| name.trim() == "flathub"))
}

pub fn remove_command(kind: Kind, id: &str, settings: &Settings) -> Vec<String> {
    match kind {
        Kind::Nix => {
            let mut cmd = vec!["nix".to_string()];
            cmd.extend(NIX_FLAGS.map(String::from));
            cmd.extend(["profile", "remove", id].map(String::from));
            cmd
        }
        Kind::Flatpak => [
            "flatpak",
            "uninstall",
            "--noninteractive",
            scope_flag(settings),
            id,
        ]
        .map(String::from)
        .to_vec(),
        Kind::Snap => ["snap", "remove", id].map(String::from).to_vec(),
    }
}

fn scope_flag(settings: &Settings) -> &'static str {
    match settings.scope {
        Scope::User => "--user",
        Scope::System => "--system",
    }
}

pub fn search(
    kind: Kind,
    query: &str,
    runner: &mut dyn Runner,
    settings: &Settings,
) -> Result<Vec<Candidate>, String> {
    match kind {
        Kind::Nix => {
            let mut cmd: Vec<String> = vec!["nix".into()];
            cmd.extend(NIX_FLAGS.map(String::from));
            cmd.push("search".into());
            cmd.extend(nixpkgs_args(settings));
            cmd.extend(["--json".into(), "nixpkgs".into(), query.into()]);
            match runner.capture(&argv(&cmd)) {
                Ok(out) => Ok(parse_nix_search(&out)),
                // `nix search` exits non-zero when nothing matches.
                Err(e) if e.contains("no results") => Ok(Vec::new()),
                Err(e) => Err(e),
            }
        }
        Kind::Flatpak => {
            let out = runner.capture(&[
                "flatpak",
                "search",
                "--columns=application,name,description",
                query,
            ])?;
            Ok(parse_flatpak_search(&out))
        }
        Kind::Snap => match runner.capture(&["snap", "find", query]) {
            Ok(out) => Ok(parse_snap_find(&out)),
            Err(e) if e.contains("No matching snaps") => Ok(Vec::new()),
            Err(e) => Err(e),
        },
    }
}

/// Every app this provider has installed, as (id, display name). Flatpak looks only in the chosen
/// scope (user or system): a user-only app isn't installed for `--system`.
pub fn installed_all(
    kind: Kind,
    settings: &Settings,
    runner: &mut dyn Runner,
) -> Vec<(String, String)> {
    match kind {
        Kind::Nix => {
            let mut cmd = vec!["nix"];
            cmd.extend(NIX_FLAGS);
            cmd.extend(["profile", "list", "--json"]);
            let Ok(out) = runner.capture(&cmd) else {
                return Vec::new();
            };
            let Ok(json) = serde_json::from_str::<serde_json::Value>(&out) else {
                return Vec::new();
            };
            json.get("elements")
                .and_then(|e| e.as_object())
                .map(|e| e.keys().map(|k| (k.clone(), k.clone())).collect())
                .unwrap_or_default()
        }
        Kind::Flatpak => runner
            .capture(&[
                "flatpak",
                "list",
                "--app",
                scope_flag(settings),
                "--columns=application,name",
            ])
            .map(|out| {
                out.lines()
                    .filter_map(|line| {
                        let mut cols = line.split('\t');
                        let id = cols.next()?.trim();
                        let name = cols.next().unwrap_or("").trim();
                        (!id.is_empty()).then(|| {
                            (
                                id.to_string(),
                                if name.is_empty() { id } else { name }.to_string(),
                            )
                        })
                    })
                    .collect()
            })
            .unwrap_or_default(),
        Kind::Snap => runner
            .capture(&["snap", "list"])
            .map(|out| {
                out.lines()
                    .skip(1)
                    .filter_map(|l| l.split_whitespace().next())
                    .map(|n| (n.to_string(), n.to_string()))
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// The installed id matching `query`, if this provider has it (in the chosen Flatpak scope, so
/// removing targets the right one).
pub fn installed(
    kind: Kind,
    query: &str,
    settings: &Settings,
    runner: &mut dyn Runner,
) -> Option<String> {
    let q = normalize(query);
    installed_all(kind, settings, runner)
        .into_iter()
        .find(|(id, name)| normalize(id) == q || normalize(name) == q)
        .map(|(id, _)| id)
}

pub fn parse_nix_search(json: &str) -> Vec<Candidate> {
    let Ok(serde_json::Value::Object(map)) = serde_json::from_str(json) else {
        return Vec::new();
    };
    let mut found: Vec<Candidate> = map
        .iter()
        .map(|(attr, info)| {
            // "legacyPackages.x86_64-linux.firefox" -> "firefox"
            let id = attr.splitn(3, '.').nth(2).unwrap_or(attr).to_string();
            let field = |k: &str| {
                info.get(k)
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string()
            };
            Candidate {
                name: field("pname"),
                summary: field("description"),
                id,
            }
        })
        .collect();
    found.sort_by(|a, b| a.id.cmp(&b.id));
    found
}

pub fn parse_flatpak_search(out: &str) -> Vec<Candidate> {
    out.lines()
        .filter(|l| l.contains('\t'))
        .filter_map(|line| {
            let cols: Vec<&str> = line.split('\t').map(str::trim).collect();
            let id = cols.first()?.to_string();
            // The header row, when flatpak prints one.
            if id.eq_ignore_ascii_case("application id") || !id.contains('.') {
                return None;
            }
            Some(Candidate {
                id,
                name: cols.get(1).unwrap_or(&"").to_string(),
                summary: cols.get(2).unwrap_or(&"").to_string(),
            })
        })
        .collect()
}

/// `snap find` prints aligned columns: Name Version Publisher Notes Summary.
pub fn parse_snap_find(out: &str) -> Vec<Candidate> {
    out.lines()
        .skip_while(|l| !l.starts_with("Name"))
        .skip(1)
        .filter_map(|line| {
            let cols: Vec<&str> = line
                .split("  ")
                .map(str::trim)
                .filter(|c| !c.is_empty())
                .collect();
            let id = cols.first()?.to_string();
            Some(Candidate {
                name: id.clone(),
                summary: cols.last().unwrap_or(&"").to_string(),
                id,
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nix_search_json_gives_attribute_names() {
        let out = r#"{"legacyPackages.x86_64-linux.htop":{"pname":"htop","version":"3.4.1","description":"An interactive process viewer"},
                     "legacyPackages.x86_64-linux.btop":{"pname":"btop","version":"1.4","description":"A monitor of resources"}}"#;
        let found = parse_nix_search(out);
        assert_eq!(
            found.iter().map(|c| c.id.as_str()).collect::<Vec<_>>(),
            ["btop", "htop"]
        );
        assert_eq!(found[1].summary, "An interactive process viewer");
        assert!(parse_nix_search("not json").is_empty());
    }

    #[test]
    fn flatpak_search_skips_the_header() {
        let out = "Application ID\tName\tDescription\n\
                   app.zen_browser.zen\tZen Browser\tExperience tranquillity while browsing the web\n\
                   org.mozilla.firefox\tFirefox\tFast, Private & Safe Web Browser\n";
        let found = parse_flatpak_search(out);
        assert_eq!(found.len(), 2);
        assert_eq!(found[0].id, "app.zen_browser.zen");
        assert_eq!(found[0].name, "Zen Browser");
        assert!(parse_flatpak_search("No matches found\n").is_empty());
    }

    #[test]
    fn snap_find_reads_aligned_columns() {
        let out = "Name      Version  Publisher   Notes  Summary\n\
                   firefox   131.0    mozilla**   -      Mozilla Firefox web browser\n\
                   firefox-x 1.0      someone     -      Unofficial build\n";
        let found = parse_snap_find(out);
        assert_eq!(found[0].id, "firefox");
        assert_eq!(found[0].summary, "Mozilla Firefox web browser");
        assert_eq!(found.len(), 2);
    }

    #[test]
    fn provider_names_include_lix_and_flathub() {
        assert_eq!(Kind::parse("lix"), Some(Kind::Nix));
        assert_eq!(Kind::parse("flathub"), Some(Kind::Flatpak));
        assert_eq!(Kind::parse("apt"), None);
    }
}
