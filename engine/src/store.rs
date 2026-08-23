use std::{
    fs,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
};

use serde::Serialize;
use sha2::{Digest, Sha256};

use crate::protocol::EngineError;

pub(crate) const READ_ONLY_MARKER: &str = ".itsy-calendar-read-only";
pub(crate) const LOCAL_MARKER: &str = ".itsy-calendar-local";
pub(crate) const URL_MARKER: &str = ".itsy-calendar-url";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum CalendarSource {
    External,
    Local,
    Url,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
#[allow(clippy::struct_field_names)] // `calendarId` is fixed by the protocol.
pub struct Calendar {
    pub calendar_id: String,
    pub path: PathBuf,
    pub name: String,
    pub writable: bool,
    pub color: String,
    pub source: CalendarSource,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Diagnostic {
    pub code: &'static str,
    pub message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<PathBuf>,
}

pub fn opaque_id(namespace: &str, value: impl AsRef<[u8]>) -> String {
    let mut hash = Sha256::new();
    hash.update(namespace.as_bytes());
    hash.update([0]);
    hash.update(value);
    format!("{:x}", hash.finalize())
}

pub fn discover(roots: &[String]) -> Result<(Vec<Calendar>, Vec<Diagnostic>), EngineError> {
    let mut calendars = Vec::new();
    let mut diagnostics = Vec::new();
    for root in roots {
        let supplied = Path::new(root);
        if !supplied.is_absolute() {
            return Err(EngineError::invalid(format!(
                "store root must be absolute: {root}"
            )));
        }
        let canonical = match fs::canonicalize(supplied) {
            Ok(path) if path.is_dir() => path,
            Ok(_) => {
                diagnostics.push(Diagnostic {
                    code: "invalid_store_root",
                    message: "store root is not a directory".into(),
                    path: Some(supplied.into()),
                });
                continue;
            }
            Err(error) => {
                diagnostics.push(Diagnostic {
                    code: "unreadable_store_root",
                    message: error.to_string(),
                    path: Some(supplied.into()),
                });
                continue;
            }
        };
        let entries = match fs::read_dir(&canonical) {
            Ok(entries) => entries,
            Err(error) => {
                diagnostics.push(Diagnostic {
                    code: "unreadable_store_root",
                    message: error.to_string(),
                    path: Some(canonical),
                });
                continue;
            }
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(resolved) = fs::canonicalize(&path) else {
                continue;
            };
            if !resolved.starts_with(&canonical) || !resolved.is_dir() {
                continue;
            }
            let fallback = resolved
                .file_name()
                .and_then(|v| v.to_str())
                .unwrap_or("Calendar");
            let name =
                read_metadata(&resolved.join("displayname")).unwrap_or_else(|| fallback.into());
            let color = read_metadata(&resolved.join("color"))
                .filter(|v| valid_color(v))
                .unwrap_or_else(|| fallback_color(&resolved));
            let writable = !resolved.join(READ_ONLY_MARKER).exists()
                && fs::metadata(&resolved).is_ok_and(|m| m.permissions().mode() & 0o222 != 0);
            let source = if resolved.join(URL_MARKER).is_file() {
                CalendarSource::Url
            } else if resolved.join(LOCAL_MARKER).is_file() {
                CalendarSource::Local
            } else {
                CalendarSource::External
            };
            calendars.push(Calendar {
                calendar_id: opaque_id("calendar", resolved.as_os_str().as_encoded_bytes()),
                path: resolved,
                name,
                writable,
                color,
                source,
            });
        }
    }
    calendars.sort_by(|a, b| a.path.cmp(&b.path));
    calendars.dedup_by(|a, b| a.path == b.path);
    Ok((calendars, diagnostics))
}

fn read_metadata(path: &Path) -> Option<String> {
    fs::read_to_string(path)
        .ok()
        .map(|v| v.trim().to_owned())
        .filter(|v| !v.is_empty())
}

fn valid_color(value: &str) -> bool {
    value.len() == 7 && value.starts_with('#') && value[1..].bytes().all(|b| b.is_ascii_hexdigit())
}

fn fallback_color(path: &Path) -> String {
    const COLORS: [&str; 8] = [
        "#7aa2f7", "#9ece6a", "#e0af68", "#bb9af7", "#7dcfff", "#f7768e", "#73daca", "#ff9e64",
    ];
    let digest = Sha256::digest(path.as_os_str().as_encoded_bytes());
    COLORS[usize::from(digest[0]) % COLORS.len()].into()
}

pub fn item_files(calendar: &Calendar) -> Vec<PathBuf> {
    let mut files: Vec<_> = fs::read_dir(&calendar.path)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "ics"))
        .filter_map(|path| {
            let resolved = fs::canonicalize(path).ok()?;
            resolved.starts_with(&calendar.path).then_some(resolved)
        })
        .collect();
    files.sort();
    files
}

pub fn resolve_item(calendar: &Calendar, item_id: &str) -> Option<PathBuf> {
    item_files(calendar)
        .into_iter()
        .find(|path| opaque_id("item", path.as_os_str().as_encoded_bytes()) == item_id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn rejects_relative_roots() {
        assert_eq!(
            discover(&["relative".into()]).unwrap_err().code,
            "invalid_request"
        );
    }

    #[test]
    fn ignores_calendar_symlink_escaping_root() {
        use std::os::unix::fs::symlink;
        let root = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        fs::write(outside.path().join("event.ics"), "x").unwrap();
        symlink(outside.path(), root.path().join("escape")).unwrap();
        let (calendars, _) = discover(&[root.path().to_string_lossy().into()]).unwrap();
        assert!(calendars.is_empty());
    }

    #[test]
    fn read_only_marker_overrides_directory_permissions() {
        let root = tempfile::tempdir().unwrap();
        let calendar = root.path().join("work");
        fs::create_dir(&calendar).unwrap();
        fs::write(calendar.join(READ_ONLY_MARKER), "").unwrap();

        let (calendars, _) = discover(&[root.path().to_string_lossy().into()]).unwrap();

        assert_eq!(calendars.len(), 1);
        assert!(!calendars[0].writable);
    }
}
