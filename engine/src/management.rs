use std::{
    ffi::OsStr,
    fs::{self, OpenOptions},
    io::Write,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::Command,
};

use serde_json::json;
use uuid::Uuid;

use crate::{
    ics,
    protocol::{EngineError, ManageAction},
    store::{self, Calendar, Diagnostic, LOCAL_MARKER, READ_ONLY_MARKER, URL_MARKER},
};

const DEFAULT_CALENDAR_DIR: &str = "personal";
const DEFAULT_CALENDAR_NAME: &str = "Personal";
const MAX_NAME_CHARS: usize = 80;
const MAX_URL_CHARS: usize = 4096;
const MAX_FEED_BYTES: &str = "20971520";

pub fn handle(root: &str, action: ManageAction) -> Result<serde_json::Value, EngineError> {
    let root = ensure_root(root)?;
    match action {
        ManageAction::EnsureDefault => {
            let calendar = ensure_default(&root)?;
            Ok(json!({ "calendar": calendar }))
        }
        ManageAction::CreateCalendar { name } => {
            let calendar = create_local(&root, &name)?;
            Ok(json!({ "calendar": calendar }))
        }
        ManageAction::AddSubscription { name, url } => {
            let calendar = add_subscription(&root, &name, &url, OsStr::new("curl"))?;
            Ok(json!({ "calendar": calendar }))
        }
        ManageAction::SyncSubscriptions => sync_subscriptions(&root, OsStr::new("curl")),
    }
}

fn ensure_root(value: &str) -> Result<PathBuf, EngineError> {
    let supplied = Path::new(value);
    if !supplied.is_absolute() {
        return Err(EngineError::invalid("managed store root must be absolute"));
    }
    fs::create_dir_all(supplied).map_err(io_error)?;
    let canonical = fs::canonicalize(supplied).map_err(io_error)?;
    if !canonical.is_dir() {
        return Err(EngineError::invalid(
            "managed store root must be a directory",
        ));
    }
    fs::set_permissions(&canonical, fs::Permissions::from_mode(0o700)).map_err(io_error)?;
    Ok(canonical)
}

fn ensure_default(root: &Path) -> Result<Calendar, EngineError> {
    let path = root.join(DEFAULT_CALENDAR_DIR);
    if path.exists() && (!path.is_dir() || path.is_symlink()) {
        return Err(EngineError::new(
            "calendar_path_conflict",
            "Personal calendar path is occupied by something other than a directory",
            false,
        ));
    }
    fs::create_dir_all(&path).map_err(io_error)?;
    fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).map_err(io_error)?;
    write_metadata_if_missing(&path.join("displayname"), DEFAULT_CALENDAR_NAME)?;
    write_metadata_if_missing(&path.join(LOCAL_MARKER), "")?;
    calendar_at(root, &path)
}

fn create_local(root: &Path, requested_name: &str) -> Result<Calendar, EngineError> {
    let name = validate_name(requested_name)?;
    ensure_unique_name(root, &name)?;
    let path = root.join(format!("local-{}", Uuid::new_v4()));
    create_local_dir(&path, &name)?;
    calendar_at(root, &path)
}

fn add_subscription(
    root: &Path,
    requested_name: &str,
    requested_url: &str,
    curl: &OsStr,
) -> Result<Calendar, EngineError> {
    let name = validate_name(requested_name)?;
    let url = normalize_url(requested_url)?;
    ensure_unique_name(root, &name)?;

    let suffix = Uuid::new_v4();
    let temporary = root.join(format!(".itsy-calendar-{suffix}.tmp"));
    let target = root.join(format!("url-{suffix}"));
    fs::create_dir(&temporary).map_err(io_error)?;
    fs::set_permissions(&temporary, fs::Permissions::from_mode(0o700)).map_err(io_error)?;
    let result = (|| {
        let feed = temporary.join("feed.ics");
        download_feed(curl, &url, &feed)?;
        write_metadata(&temporary.join("displayname"), &name)?;
        write_metadata(&temporary.join(READ_ONLY_MARKER), "")?;
        write_metadata(&temporary.join(URL_MARKER), &url)?;
        fs::rename(&temporary, &target).map_err(io_error)?;
        fs::File::open(root)
            .and_then(|file| file.sync_all())
            .map_err(io_error)
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(&temporary);
    }
    result?;
    calendar_at(root, &target)
}

fn sync_subscriptions(root: &Path, curl: &OsStr) -> Result<serde_json::Value, EngineError> {
    let mut synced = 0;
    let mut diagnostics = Vec::new();
    let entries = fs::read_dir(root).map_err(io_error)?;
    for entry in entries.flatten() {
        let supplied = entry.path();
        let Ok(path) = fs::canonicalize(&supplied) else {
            continue;
        };
        if !path.starts_with(root) || !path.is_dir() || !path.join(URL_MARKER).is_file() {
            continue;
        }
        let name = fs::read_to_string(path.join("displayname"))
            .ok()
            .map(|value| value.trim().to_owned())
            .filter(|value| !value.is_empty())
            .unwrap_or_else(|| "URL calendar".into());
        let result = fs::read_to_string(path.join(URL_MARKER))
            .map_err(io_error)
            .and_then(|value| normalize_url(&value))
            .and_then(|url| {
                let temporary = path.join(format!(".feed-{}.tmp", Uuid::new_v4()));
                let result = download_feed(curl, &url, &temporary).and_then(|()| {
                    fs::rename(&temporary, path.join("feed.ics")).map_err(io_error)?;
                    fs::File::open(&path)
                        .and_then(|file| file.sync_all())
                        .map_err(io_error)
                });
                if result.is_err() {
                    let _ = fs::remove_file(&temporary);
                }
                result
            });
        match result {
            Ok(()) => synced += 1,
            Err(error) => diagnostics.push(Diagnostic {
                code: "subscription_sync_failed",
                message: format!("Could not refresh {name}: {}", error.message),
                path: Some(path),
            }),
        }
    }
    Ok(json!({ "synced": synced, "diagnostics": diagnostics }))
}

fn create_local_dir(path: &Path, name: &str) -> Result<(), EngineError> {
    fs::create_dir(path).map_err(io_error)?;
    let result = (|| {
        fs::set_permissions(path, fs::Permissions::from_mode(0o700)).map_err(io_error)?;
        write_metadata(&path.join("displayname"), name)?;
        write_metadata(&path.join(LOCAL_MARKER), "")?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(path);
    }
    result
}

fn validate_name(value: &str) -> Result<String, EngineError> {
    let name = value.trim();
    let count = name.chars().count();
    if count == 0 || count > MAX_NAME_CHARS || name.chars().any(char::is_control) {
        return Err(EngineError::invalid(
            "calendar name must contain 1 to 80 visible characters",
        ));
    }
    Ok(name.into())
}

fn ensure_unique_name(root: &Path, name: &str) -> Result<(), EngineError> {
    let root_string = root.to_string_lossy().into_owned();
    let (calendars, _) = store::discover(&[root_string])?;
    if calendars
        .iter()
        .any(|calendar| calendar.name.eq_ignore_ascii_case(name))
    {
        return Err(EngineError::new(
            "calendar_name_conflict",
            format!("A calendar named {name} already exists"),
            false,
        ));
    }
    Ok(())
}

fn normalize_url(value: &str) -> Result<String, EngineError> {
    let trimmed = value.trim();
    if trimmed.len() > MAX_URL_CHARS || trimmed.chars().any(char::is_whitespace) {
        return Err(EngineError::invalid(
            "calendar URL must be a valid HTTPS or webcal URL",
        ));
    }
    let url = if let Some(rest) = trimmed.strip_prefix("webcal://") {
        format!("https://{rest}")
    } else {
        trimmed.to_owned()
    };
    if !url.starts_with("https://") || url.len() <= "https://".len() {
        return Err(EngineError::invalid(
            "calendar URL must be a valid HTTPS or webcal URL",
        ));
    }
    Ok(url)
}

fn download_feed(curl: &OsStr, url: &str, target: &Path) -> Result<(), EngineError> {
    let output = Command::new(curl)
        .args([
            "--fail",
            "--silent",
            "--show-error",
            "--location",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-time",
            "30",
            "--max-filesize",
            MAX_FEED_BYTES,
            "--user-agent",
            "Itsy-Calendar/0.2",
            "--output",
        ])
        .arg(target)
        .arg("--")
        .arg(url)
        .output()
        .map_err(|_| {
            EngineError::new(
                "subscription_downloader_unavailable",
                "curl is required to add and refresh URL calendars",
                false,
            )
        })?;
    if !output.status.success() {
        return Err(EngineError::new(
            "subscription_download_failed",
            "download failed; check the URL and network connection",
            true,
        ));
    }
    fs::set_permissions(target, fs::Permissions::from_mode(0o600)).map_err(io_error)?;
    let source = fs::read_to_string(target).map_err(|_| {
        EngineError::new(
            "invalid_subscription",
            "downloaded calendar is not UTF-8 iCalendar data",
            false,
        )
    })?;
    ics::parse(&source).map_err(|_| {
        EngineError::new(
            "invalid_subscription",
            "downloaded content is not a supported iCalendar feed",
            false,
        )
    })?;
    fs::File::open(target)
        .and_then(|file| file.sync_all())
        .map_err(io_error)
}

fn calendar_at(root: &Path, requested: &Path) -> Result<Calendar, EngineError> {
    let target = fs::canonicalize(requested).map_err(io_error)?;
    let root_string = root.to_string_lossy().into_owned();
    let (calendars, _) = store::discover(&[root_string])?;
    calendars
        .into_iter()
        .find(|calendar| calendar.path == target)
        .ok_or_else(|| {
            EngineError::new(
                "calendar_not_found",
                "managed calendar was not discovered after creation",
                false,
            )
        })
}

fn write_metadata_if_missing(path: &Path, value: &str) -> Result<(), EngineError> {
    if path.exists() {
        return Ok(());
    }
    write_metadata(path, value)
}

fn write_metadata(path: &Path, value: &str) -> Result<(), EngineError> {
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)
        .map_err(io_error)?;
    file.write_all(value.as_bytes()).map_err(io_error)?;
    file.write_all(b"\n").map_err(io_error)?;
    file.sync_all().map_err(io_error)?;
    fs::set_permissions(path, fs::Permissions::from_mode(0o600)).map_err(io_error)
}

#[allow(clippy::needless_pass_by_value)]
fn io_error(error: std::io::Error) -> EngineError {
    EngineError::new(
        "io_error",
        error.to_string(),
        matches!(
            error.kind(),
            std::io::ErrorKind::Interrupted
                | std::io::ErrorKind::WouldBlock
                | std::io::ErrorKind::TimedOut
        ),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_calendar_is_idempotent_and_writable() {
        let root = tempfile::tempdir().unwrap();
        let first = ensure_default(root.path()).unwrap();
        let second = ensure_default(root.path()).unwrap();
        assert_eq!(first.calendar_id, second.calendar_id);
        assert_eq!(first.name, DEFAULT_CALENDAR_NAME);
        assert!(first.writable);
        assert!(first.path.join(LOCAL_MARKER).is_file());
    }

    #[test]
    fn local_calendars_require_unique_visible_names() {
        let root = tempfile::tempdir().unwrap();
        let calendar = create_local(root.path(), "Projects").unwrap();
        assert_eq!(calendar.name, "Projects");
        assert!(calendar.writable);
        assert_eq!(
            create_local(root.path(), "projects").unwrap_err().code,
            "calendar_name_conflict"
        );
        assert_eq!(
            create_local(root.path(), "\n").unwrap_err().code,
            "invalid_request"
        );
    }

    #[test]
    fn webcal_urls_are_normalized_and_insecure_urls_are_rejected() {
        assert_eq!(
            normalize_url("webcal://example.com/feed.ics").unwrap(),
            "https://example.com/feed.ics"
        );
        assert!(normalize_url("http://example.com/feed.ics").is_err());
        assert!(normalize_url("https://example.com/feed.ics\nsecret").is_err());
    }

    #[test]
    fn subscriptions_download_and_refresh_atomically() {
        let root = tempfile::tempdir().unwrap();
        let source = root.path().join("source.ics");
        fs::write(&source, include_str!("../fixtures/time-kinds.ics")).unwrap();
        let curl = root.path().join("fake-curl");
        fs::write(
            &curl,
            format!(
                "#!/usr/bin/env bash\nset -eu\ntarget=''\nwhile [ \"$#\" -gt 0 ]; do\n  if [ \"$1\" = --output ]; then target=$2; shift 2; else shift; fi\ndone\ncp -- {:?} \"$target\"\n",
                source.to_string_lossy()
            ),
        )
        .unwrap();
        fs::set_permissions(&curl, fs::Permissions::from_mode(0o700)).unwrap();

        let calendar = add_subscription(
            root.path(),
            "Holidays",
            "https://example.com/feed.ics",
            curl.as_os_str(),
        )
        .unwrap();
        assert!(!calendar.writable);
        assert_eq!(calendar.source, crate::store::CalendarSource::Url);
        assert!(calendar.path.join("feed.ics").is_file());

        fs::write(
            &source,
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:updated@example\nDTSTART:20260823T090000Z\nDTEND:20260823T100000Z\nSUMMARY:Updated\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let result = sync_subscriptions(root.path(), curl.as_os_str()).unwrap();
        assert_eq!(result["synced"], 1);
        assert!(result["diagnostics"].as_array().unwrap().is_empty());
        assert!(
            fs::read_to_string(calendar.path.join("feed.ics"))
                .unwrap()
                .contains("Updated")
        );
    }
}
