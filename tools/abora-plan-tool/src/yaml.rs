//! ANIX YAML (experimental, unstable): the same plan as ANIX Native, written as YAML.
//! Bugs are fixed in future patches or v5.0, not right away; anix.sh tells users so.
//!
//! ```yaml
//! set:
//!   hostname: everest
//!   kernel: cachyos
//! enable: [bluetooth, gaming.steam]
//! disable:
//!   - openssh
//! packages:
//!   add: [firefox, git]
//!   remove: [vim]
//! ```
//!
//! Only a small, strict subset of YAML is read: mappings, lists of plain values and single-line
//! scalars. Anchors, aliases, tags, multi-line scalars, flow mappings and multiple documents are
//! refused rather than half-understood, and no YAML library is pulled in for it.

use serde_json::{json, Value};

use crate::native::plan_json;

#[derive(Debug, PartialEq)]
enum Node {
    Scalar(String),
    List(Vec<String>),
    Map(Vec<(String, Node)>),
}

struct Line<'a> {
    no: usize,
    indent: usize,
    text: &'a str,
}

fn lines(content: &str) -> Result<Vec<Line<'_>>, String> {
    let mut out = Vec::new();
    let mut seen_document_start = false;
    for (index, raw) in content.split('\n').enumerate() {
        let no = index + 1;
        let raw = raw.trim_end_matches('\r');
        let trimmed = raw.trim_start();
        let leading = &raw[..raw.len() - trimmed.len()];
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if leading.contains('\t') {
            return Err(format!("{no}: indent with spaces, not tabs"));
        }
        let text = trimmed.trim_end();
        if text == "---" && out.is_empty() && !seen_document_start {
            seen_document_start = true;
            continue;
        }
        if text == "---" || text == "..." {
            return Err(format!("{no}: only one YAML document is supported"));
        }
        out.push(Line {
            no,
            indent: leading.len(),
            text,
        });
    }
    Ok(out)
}

/// Splits `key: rest` (or `key:`) when the line starts with a plain key.
fn split_key(text: &str) -> Option<(&str, &str)> {
    let end = text
        .find(|c: char| !(c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-')))
        .unwrap_or(text.len());
    let (key, rest) = text.split_at(end);
    let rest = rest.strip_prefix(':')?;
    if key.is_empty() || !(rest.is_empty() || rest.starts_with(' ')) {
        return None;
    }
    Some((key, rest.trim()))
}

fn only_comment_after(rest: &str, no: usize) -> Result<(), String> {
    let rest = rest.trim();
    if rest.is_empty() || rest.starts_with('#') {
        Ok(())
    } else {
        Err(format!("{no}: unexpected text after a quoted value"))
    }
}

/// Reads one scalar from the start of `s`; returns it and the unread rest.
fn quoted(s: &str, no: usize) -> Result<(String, &str), String> {
    let quote = s.chars().next().unwrap_or('"');
    let body = &s[1..];
    let mut out = String::new();
    let mut chars = body.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        if quote == '"' && c == '\\' {
            match chars.next() {
                Some((_, '"')) => out.push('"'),
                Some((_, '\\')) => out.push('\\'),
                _ => {
                    return Err(format!(
                        "{no}: only \\\" and \\\\ escapes are supported in quoted values"
                    ))
                }
            }
        } else if c == quote {
            if quote == '\'' && matches!(chars.peek(), Some((_, '\''))) {
                chars.next();
                out.push('\'');
                continue;
            }
            return Ok((out, &body[i + 1..]));
        } else {
            out.push(c);
        }
    }
    Err(format!("{no}: unterminated quoted value"))
}

fn scalar(s: &str, no: usize) -> Result<String, String> {
    let s = s.trim();
    if s.starts_with('"') || s.starts_with('\'') {
        let (value, rest) = quoted(s, no)?;
        only_comment_after(rest, no)?;
        return Ok(value);
    }
    let plain = match s.find(" #") {
        Some(i) => s[..i].trim_end(),
        None => s,
    };
    let Some(first) = plain.chars().next() else {
        return Err(format!("{no}: missing value"));
    };
    if "&*!|>{}[]%@`,?".contains(first) {
        return Err(format!(
            "{no}: '{first}' is not supported here (ANIX YAML has no anchors, tags, multi-line or flow-mapping values); quote the value if it is text"
        ));
    }
    if plain.contains(": ") || plain.ends_with(':') {
        return Err(format!(
            "{no}: a value can't contain ': ' — quote it, or nest it on the next lines"
        ));
    }
    Ok(plain.to_string())
}

/// `[a, "b c", d]` -> list of plain or quoted items.
fn flow_list(s: &str, no: usize) -> Result<Vec<String>, String> {
    let mut items = Vec::new();
    let mut rest = s.trim().strip_prefix('[').unwrap_or(s).trim_start();
    if let Some(after) = rest.strip_prefix(']') {
        only_comment_after(after, no)?;
        return Ok(items);
    }
    loop {
        let (item, after) = if rest.starts_with('"') || rest.starts_with('\'') {
            quoted(rest, no)?
        } else {
            let end = rest
                .find([',', ']'])
                .ok_or_else(|| format!("{no}: list is missing its closing ']'"))?;
            (scalar(&rest[..end], no)?, &rest[end..])
        };
        items.push(item);
        let after = after.trim_start();
        if let Some(next) = after.strip_prefix(',') {
            rest = next.trim_start();
        } else if let Some(end) = after.strip_prefix(']') {
            only_comment_after(end, no)?;
            return Ok(items);
        } else {
            return Err(format!("{no}: expected ',' or ']' in list"));
        }
    }
}

fn value(s: &str, no: usize) -> Result<Node, String> {
    if s.starts_with('[') {
        flow_list(s, no).map(Node::List)
    } else {
        scalar(s, no).map(Node::Scalar)
    }
}

fn is_list_item(text: &str) -> bool {
    text == "-" || text.starts_with("- ")
}

fn block(ls: &[Line], pos: &mut usize, indent: usize) -> Result<Node, String> {
    if is_list_item(ls[*pos].text) {
        let mut items = Vec::new();
        while *pos < ls.len() && ls[*pos].indent == indent && is_list_item(ls[*pos].text) {
            let line = &ls[*pos];
            let item = line.text[1..].trim();
            let quoted_item = item.starts_with('"') || item.starts_with('\'');
            if item.is_empty() || item.starts_with('[') || is_list_item(item) {
                return Err(format!("{}: list items must be single values", line.no));
            }
            if !quoted_item && split_key(item).is_some() {
                return Err(format!(
                    "{}: list items must be single values, not 'key: value'",
                    line.no
                ));
            }
            items.push(scalar(item, line.no)?);
            *pos += 1;
        }
        if *pos < ls.len() && ls[*pos].indent > indent {
            return Err(format!("{}: unexpected indentation", ls[*pos].no));
        }
        return Ok(Node::List(items));
    }

    let mut entries: Vec<(String, Node)> = Vec::new();
    while *pos < ls.len() && ls[*pos].indent == indent {
        let line = &ls[*pos];
        if is_list_item(line.text) {
            return Err(format!(
                "{}: expected 'key: value', found a list item",
                line.no
            ));
        }
        let (key, rest) =
            split_key(line.text).ok_or_else(|| format!("{}: expected 'key: value'", line.no))?;
        if entries.iter().any(|(k, _)| k == key) {
            return Err(format!("{}: '{key}' appears twice", line.no));
        }
        *pos += 1;
        let node = if rest.is_empty() || rest.starts_with('#') {
            match ls.get(*pos) {
                Some(next) if next.indent > indent => block(ls, pos, next.indent)?,
                // A list may sit at the same indent as its key.
                Some(next) if next.indent == indent && is_list_item(next.text) => {
                    block(ls, pos, indent)?
                }
                _ => return Err(format!("{}: '{key}' has no value", line.no)),
            }
        } else {
            value(rest, line.no)?
        };
        entries.push((key.to_string(), node));
    }
    if *pos < ls.len() && ls[*pos].indent > indent {
        return Err(format!("{}: unexpected indentation", ls[*pos].no));
    }
    Ok(Node::Map(entries))
}

fn list_of(node: Node, what: &str) -> Result<Vec<String>, String> {
    match node {
        Node::List(items) => Ok(items),
        Node::Scalar(item) => Ok(vec![item]),
        Node::Map(_) => Err(format!("'{what}' must be a list")),
    }
}

/// Returns the Plan JSON, or `<line>: <error>` / a section error for the first problem.
pub fn build(content: &str, version: &str) -> Result<String, String> {
    let ls = lines(content)?;
    let mut operations: Vec<Value> = Vec::new();
    if let Some(first) = ls.first() {
        if first.indent != 0 {
            return Err(format!("{}: the first line must not be indented", first.no));
        }
        let mut pos = 0;
        let root = block(&ls, &mut pos, 0)?;
        if let Some(extra) = ls.get(pos) {
            return Err(format!("{}: unexpected indentation", extra.no));
        }
        let Node::Map(sections) = root else {
            return Err("the file must be sections like 'set:', 'enable:' and 'packages:'".into());
        };
        for (name, node) in sections {
            match name.as_str() {
                "set" => {
                    let Node::Map(entries) = node else {
                        return Err("'set' must hold 'key: value' lines".into());
                    };
                    for (key, v) in entries {
                        let Node::Scalar(v) = v else {
                            return Err(format!("set.{key} must be a single value"));
                        };
                        operations.push(json!({ "op": "set", "key": key, "value": v }));
                    }
                }
                "enable" | "disable" => {
                    for feature in list_of(node, &name)? {
                        operations.push(json!({ "op": name, "feature": feature }));
                    }
                }
                "packages" => {
                    let Node::Map(entries) = node else {
                        return Err("'packages' must hold 'add:' and/or 'remove:' lists".into());
                    };
                    for (action, v) in entries {
                        let op = match action.as_str() {
                            "add" => "package.add",
                            "remove" => "package.remove",
                            _ => return Err(format!("packages.{action}: use 'add' or 'remove'")),
                        };
                        for package in list_of(v, &format!("packages.{action}"))? {
                            operations.push(json!({ "op": op, "name": package }));
                        }
                    }
                }
                _ => {
                    return Err(format!(
                        "unknown section '{name}' (use set, enable, disable or packages)"
                    ))
                }
            }
        }
    }
    Ok(plan_json("yaml", version, operations))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ops(content: &str) -> Vec<Value> {
        let plan: Value = serde_json::from_str(&build(content, "1").unwrap()).unwrap();
        assert_eq!(plan["planVersion"], 1);
        assert_eq!(plan["language"], "yaml");
        plan["operations"].as_array().unwrap().clone()
    }

    #[test]
    fn builds_every_section_in_file_order() {
        let ops = ops(
            "# my machine\n---\nset:\n  hostname: everest\n  kernel: cachyos # gaming\nenable: [bluetooth, gaming.steam]\ndisable:\n  - openssh\npackages:\n  add: [firefox, git]\n  remove:\n  - vim\n",
        );
        assert_eq!(
            ops,
            vec![
                json!({"op":"set","key":"hostname","value":"everest"}),
                json!({"op":"set","key":"kernel","value":"cachyos"}),
                json!({"op":"enable","feature":"bluetooth"}),
                json!({"op":"enable","feature":"gaming.steam"}),
                json!({"op":"disable","feature":"openssh"}),
                json!({"op":"package.add","name":"firefox"}),
                json!({"op":"package.add","name":"git"}),
                json!({"op":"package.remove","name":"vim"}),
            ]
        );
    }

    #[test]
    fn quoted_values_keep_spaces_and_hashes() {
        let set = ops(
            "set:\n  gc.dates: \"Sun 03:00:00\"\n  timezone: 'Europe/Paris' # tz\n  keyboard.xkb: us\nenable: bluetooth\n",
        );
        assert_eq!(set[0]["value"], "Sun 03:00:00");
        assert_eq!(set[1]["value"], "Europe/Paris");
        assert_eq!(set[3], json!({"op":"enable","feature":"bluetooth"}));
        assert_eq!(
            ops("set:\n  hostname: \"a#b\"\n")[0]["value"],
            "a#b",
            "a hash inside quotes is not a comment"
        );
    }

    #[test]
    fn empty_file_is_an_empty_plan() {
        assert!(ops("# nothing\n\n").is_empty());
        assert!(ops("enable: []\n").is_empty());
    }

    #[test]
    fn refuses_yaml_features_it_does_not_read() {
        for (input, needle) in [
            ("set:\n  hostname: &h box\n", "not supported"),
            ("set:\n  hostname: *h\n", "not supported"),
            ("set:\n  hostname: !!str box\n", "not supported"),
            ("set:\n  hostname: |\n    box\n", "not supported"),
            ("set: {hostname: box}\n", "not supported"),
            (
                "set:\n  hostname: a\n---\nset:\n  hostname: b\n",
                "one YAML document",
            ),
            ("set:\n\thostname: box\n", "tabs"),
            (
                "set:\n  hostname: box\n  hostname: other\n",
                "appears twice",
            ),
            ("set:\n  hostname: \"box\n", "unterminated"),
            ("set:\n  hostname: \"a\\nb\"\n", "escapes"),
            ("set:\n  hostname: a: b\n", "quote it"),
        ] {
            let err = build(input, "1").unwrap_err();
            assert!(err.contains(needle), "{input:?} -> {err}");
        }
    }

    #[test]
    fn reports_line_numbers_and_shape_errors() {
        assert!(build("set:\n  hostname: box\n    extra: x\n", "1")
            .unwrap_err()
            .starts_with("3:"));
        assert!(build("hostname: box\n", "1")
            .unwrap_err()
            .contains("unknown section 'hostname'"));
        assert!(build("set: box\n", "1")
            .unwrap_err()
            .contains("'set' must hold"));
        assert!(build("set:\n  hostname: [a, b]\n", "1")
            .unwrap_err()
            .contains("set.hostname must be a single value"));
        assert!(build("packages:\n  install: [git]\n", "1")
            .unwrap_err()
            .contains("use 'add' or 'remove'"));
        assert!(build("enable:\n  - gaming: true\n", "1")
            .unwrap_err()
            .contains("not 'key: value'"));
        assert!(build("enable:\n", "1")
            .unwrap_err()
            .contains("has no value"));
        assert!(build("  set:\n", "1").unwrap_err().contains("indented"));
    }

    #[test]
    fn crlf_files_work() {
        let ops = ops("set:\r\n  hostname: box\r\nenable:\r\n  - bluetooth\r\n");
        assert_eq!(ops.len(), 2);
        assert_eq!(ops[0]["value"], "box");
    }
}
