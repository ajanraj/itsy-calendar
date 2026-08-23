use std::{
    collections::{BTreeMap, HashMap, HashSet},
    fs::{self, OpenOptions},
    io::Write,
    path::Path,
};

use chrono::{DateTime, Utc};
use serde::Serialize;
use serde_json::json;
use uuid::Uuid;

use crate::{
    ics::{self, Event, EventTime},
    protocol::{DeleteScope, EngineError, Mutation, PROTOCOL, Request},
    store::{self, Calendar, Diagnostic},
};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
#[allow(clippy::struct_excessive_bools)] // The booleans are the versioned wire contract.
struct Capabilities {
    create: bool,
    delete: bool,
    delete_occurrence: bool,
    delete_future: bool,
    detached_overrides: bool,
    vtimezone: bool,
    manage_calendars: bool,
    url_subscriptions: bool,
}

impl Capabilities {
    fn actual() -> Self {
        Self {
            create: true,
            delete: true,
            delete_occurrence: true,
            delete_future: true,
            detached_overrides: true,
            vtimezone: true,
            manage_calendars: true,
            url_subscriptions: true,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Occurrence {
    calendar_id: String,
    item_id: String,
    uid: String,
    recurrence_id: Option<String>,
    title: String,
    start: crate::protocol::CalendarValue,
    end: crate::protocol::CalendarValue,
    location: String,
    url: Option<String>,
    notes: String,
    status: String,
    attendees: Vec<ics::Attendee>,
    organizer: Option<ics::Attendee>,
    recurrence: Option<serde_json::Value>,
    alarms: Vec<ics::Alarm>,
    source_writable: bool,
}

pub fn handle(request: Request) -> Result<serde_json::Value, EngineError> {
    if request.protocol() != PROTOCOL {
        return Err(EngineError::new(
            "unsupported_protocol",
            format!("protocol {} is not supported", request.protocol()),
            false,
        ));
    }
    match request {
        Request::Doctor { store_roots, .. } => doctor(&store_roots),
        Request::Snapshot {
            store_roots,
            calendar_ids,
            range,
            ..
        } => {
            let start = parse_instant(&range.start, "range.start")?;
            let end = parse_instant(&range.end, "range.end")?;
            if end <= start {
                return Err(EngineError::invalid("range.end must be after range.start"));
            }
            snapshot(&store_roots, calendar_ids.as_deref(), start, end)
        }
        Request::Apply {
            store_roots,
            mutation,
            ..
        } => apply(&store_roots, mutation),
        Request::Manage {
            store_root, action, ..
        } => crate::management::handle(&store_root, action),
    }
}

fn parse_instant(value: &str, field: &str) -> Result<DateTime<Utc>, EngineError> {
    DateTime::parse_from_rfc3339(value)
        .map(|value| value.with_timezone(&Utc))
        .map_err(|error| {
            EngineError::invalid(format!("{field} must be an RFC 3339 instant: {error}"))
        })
}

fn doctor(roots: &[String]) -> Result<serde_json::Value, EngineError> {
    let local_timezone = local_timezone()?;
    let (calendars, diagnostics) = store::discover(roots)?;
    Ok(json!({
        "engineVersion": env!("CARGO_PKG_VERSION"),
        "localTimezone": local_timezone,
        "capabilities": Capabilities::actual(),
        "calendars": calendars,
        "diagnostics": diagnostics,
    }))
}

fn snapshot(
    roots: &[String],
    requested: Option<&[String]>,
    start: DateTime<Utc>,
    end: DateTime<Utc>,
) -> Result<serde_json::Value, EngineError> {
    let local_timezone = local_timezone()?;
    let (calendars, mut diagnostics) = store::discover(roots)?;
    let requested: Option<HashSet<&str>> =
        requested.map(|ids| ids.iter().map(String::as_str).collect());
    if let Some(ids) = &requested {
        let known: HashSet<_> = calendars
            .iter()
            .map(|calendar| calendar.calendar_id.as_str())
            .collect();
        if let Some(unknown) = ids.iter().find(|id| !known.contains(**id)) {
            return Err(EngineError::new(
                "calendar_not_found",
                format!("unknown calendarId: {unknown}"),
                false,
            ));
        }
    }
    let selected: Vec<_> = calendars
        .iter()
        .filter(|calendar| {
            requested
                .as_ref()
                .is_none_or(|ids| ids.contains(calendar.calendar_id.as_str()))
        })
        .collect();
    let mut occurrences = Vec::new();
    for calendar in selected {
        for path in store::item_files(calendar) {
            let source = match fs::read_to_string(&path) {
                Ok(source) => source,
                Err(error) => {
                    diagnostics.push(Diagnostic {
                        code: "unreadable_calendar_item",
                        message: error.to_string(),
                        path: Some(path),
                    });
                    continue;
                }
            };
            let item = match ics::parse(&source) {
                Ok(item) => item,
                Err(error) => {
                    diagnostics.push(ics::diagnostics_for(error, path));
                    continue;
                }
            };
            let item_id = store::opaque_id("item", path.as_os_str().as_encoded_bytes());
            let mut groups: BTreeMap<&str, Vec<Event>> = BTreeMap::new();
            for event in &item.events {
                groups.entry(&event.uid).or_default().push(event.clone());
            }
            for (uid, events) in groups {
                let grouped_item_id = if events.len() == item.events.len() {
                    item_id.clone()
                } else {
                    let mut identity = path.as_os_str().as_encoded_bytes().to_vec();
                    identity.push(0);
                    identity.extend_from_slice(uid.as_bytes());
                    store::opaque_id("item-event", identity)
                };
                if let Err(error) = expand_item(
                    calendar,
                    &grouped_item_id,
                    &events,
                    start,
                    end,
                    &mut occurrences,
                ) {
                    diagnostics.push(ics::diagnostics_for(error, path.clone()));
                }
            }
        }
    }
    occurrences.sort_by(|a, b| {
        occurrence_instant(a)
            .cmp(&occurrence_instant(b))
            .then_with(|| a.item_id.cmp(&b.item_id))
    });
    Ok(
        json!({ "localTimezone": local_timezone, "calendars": calendars, "occurrences": occurrences, "diagnostics": diagnostics }),
    )
}

fn local_timezone() -> Result<String, EngineError> {
    ics::system_timezone_id()
        .map_err(|message| EngineError::new("local_timezone_unavailable", message, false))
}

fn occurrence_instant(occurrence: &Occurrence) -> String {
    match &occurrence.start {
        crate::protocol::CalendarValue::Date { value }
        | crate::protocol::CalendarValue::DateTime { value, .. } => value.clone(),
    }
}

fn expand_item(
    calendar: &Calendar,
    item_id: &str,
    events: &[Event],
    range_start: DateTime<Utc>,
    range_end: DateTime<Utc>,
    output: &mut Vec<Occurrence>,
) -> Result<(), String> {
    let mut masters: Vec<&Event> = events
        .iter()
        .filter(|event| event.recurrence_id.is_none())
        .collect();
    if masters.is_empty() && !events.is_empty() {
        return expand_detached_item(calendar, item_id, events, range_start, range_end, output);
    }
    if masters.len() != 1 {
        return Err("Calendar Item must contain exactly one master VEVENT".into());
    }
    let master = masters.pop().expect("one master");
    if events.iter().any(|event| event.uid != master.uid) {
        return Err("Calendar Item contains multiple UIDs".into());
    }
    let overrides: HashMap<_, _> = events
        .iter()
        .filter_map(|event| {
            event
                .recurrence_id
                .as_ref()
                .map(|id| (id.instant().timestamp(), event))
        })
        .collect();
    let starts = ics::recurrence_starts(master, range_start, range_end)?;
    let recurring = master.rrule.is_some() || !master.rdates.is_empty();
    for generated_start in starts {
        let key = generated_start.instant().timestamp();
        let (event, occurrence_start, occurrence_end) =
            if let Some(override_event) = overrides.get(&key) {
                (
                    *override_event,
                    override_event.start.clone(),
                    override_event.end.clone(),
                )
            } else {
                (
                    master,
                    generated_start.clone(),
                    ics::shifted_end(master, &generated_start),
                )
            };
        if occurrence_start.instant() < range_end && occurrence_end.instant() > range_start {
            output.push(to_occurrence(
                calendar,
                item_id,
                event,
                &occurrence_start,
                &occurrence_end,
                recurring.then(|| generated_start.recurrence_wire()),
            ));
        }
    }
    // A detached override can move into the range from a generated occurrence outside it.
    for override_event in overrides.values() {
        if !output.iter().any(|occurrence| {
            occurrence.item_id == item_id
                && occurrence.recurrence_id.as_deref()
                    == Some(
                        &override_event
                            .recurrence_id
                            .as_ref()
                            .expect("override key")
                            .recurrence_wire(),
                    )
        }) && override_event.start.instant() < range_end
            && override_event.end.instant() > range_start
        {
            output.push(to_occurrence(
                calendar,
                item_id,
                override_event,
                &override_event.start,
                &override_event.end,
                Some(
                    override_event
                        .recurrence_id
                        .as_ref()
                        .expect("override key")
                        .recurrence_wire(),
                ),
            ));
        }
    }
    Ok(())
}

fn expand_detached_item(
    calendar: &Calendar,
    item_id: &str,
    events: &[Event],
    range_start: DateTime<Utc>,
    range_end: DateTime<Utc>,
    output: &mut Vec<Occurrence>,
) -> Result<(), String> {
    let uid = &events[0].uid;
    if events.iter().any(|event| &event.uid != uid) {
        return Err("Calendar Item contains multiple UIDs".into());
    }
    for event in events {
        if event.start.instant() < range_end && event.end.instant() > range_start {
            output.push(to_occurrence(
                calendar,
                item_id,
                event,
                &event.start,
                &event.end,
                Some(
                    event
                        .recurrence_id
                        .as_ref()
                        .expect("detached-only item")
                        .recurrence_wire(),
                ),
            ));
        }
    }
    Ok(())
}

fn to_occurrence(
    calendar: &Calendar,
    item_id: &str,
    event: &Event,
    start: &EventTime,
    end: &EventTime,
    recurrence_id: Option<String>,
) -> Occurrence {
    Occurrence {
        calendar_id: calendar.calendar_id.clone(),
        item_id: item_id.into(),
        uid: event.uid.clone(),
        recurrence_id,
        title: event.title.clone(),
        start: start.wire(),
        end: end.wire(),
        location: event.location.clone(),
        url: event.url.clone(),
        notes: event.notes.clone(),
        status: event.status.clone(),
        attendees: event.attendees.clone(),
        organizer: event.organizer.clone(),
        recurrence: event.rrule.as_ref().map(|rule| json!({ "rule": rule })),
        alarms: event.alarms.clone(),
        source_writable: calendar.writable,
    }
}

fn apply(roots: &[String], mutation: Mutation) -> Result<serde_json::Value, EngineError> {
    let (calendars, _) = store::discover(roots)?;
    match mutation {
        Mutation::Create { calendar_id, event } => {
            let calendar = find_calendar(&calendars, &calendar_id)?;
            ensure_writable(calendar)?;
            let uid = format!("{}@itsy-calendar.local", Uuid::new_v4());
            let contents = ics::create_ics(&uid, &event)
                .map_err(|e| EngineError::invalid(format!("invalid event: {e}")))?;
            ics::parse(&contents)
                .map_err(|e| EngineError::new("write_validation_failed", e, false))?;
            let path = calendar.path.join(format!("{}.ics", Uuid::new_v4()));
            atomic_write_new(&path, contents.as_bytes())?;
            let canonical = fs::canonicalize(&path).map_err(io_error)?;
            Ok(
                json!({ "mutation": "create", "calendarId": calendar_id, "itemId": store::opaque_id("item", canonical.as_os_str().as_encoded_bytes()), "uid": uid }),
            )
        }
        Mutation::Delete {
            calendar_id,
            item_id,
            uid,
            recurrence_id,
            scope,
        } => {
            let calendar = find_calendar(&calendars, &calendar_id)?;
            ensure_writable(calendar)?;
            let path = store::resolve_item(calendar, &item_id).ok_or_else(|| {
                EngineError::new("item_not_found", "Calendar Item was not found", false)
            })?;
            let source = fs::read_to_string(&path).map_err(io_error)?;
            let parsed = ics::parse(&source)
                .map_err(|e| EngineError::new("malformed_calendar_item", e, false))?;
            if parsed.events.iter().any(|event| event.uid != uid) {
                return Err(EngineError::new(
                    "item_mismatch",
                    "uid does not match Calendar Item",
                    false,
                ));
            }
            let master = parsed
                .events
                .iter()
                .find(|event| event.recurrence_id.is_none())
                .ok_or_else(|| {
                    EngineError::new("malformed_calendar_item", "master VEVENT not found", false)
                })?;
            if master.rrule.is_none() && master.rdates.is_empty() {
                if recurrence_id.is_some() || !matches!(scope, DeleteScope::Occurrence) {
                    return Err(EngineError::invalid(
                        "non-recurring delete requires occurrence scope and null recurrenceId",
                    ));
                }
                fs::remove_file(&path).map_err(io_error)?;
            } else {
                let recurrence_id = recurrence_id.as_deref().ok_or_else(|| {
                    EngineError::invalid("recurring delete requires recurrenceId")
                })?;
                let updated = match scope {
                    DeleteScope::Occurrence => ics::delete_occurrence(&source, &uid, recurrence_id),
                    DeleteScope::Future => ics::truncate_future(&source, &uid, recurrence_id),
                }
                .map_err(|e| EngineError::new("unsafe_recurrence_mutation", e, false))?;
                ics::parse(&updated)
                    .map_err(|e| EngineError::new("write_validation_failed", e, false))?;
                atomic_replace(&path, updated.as_bytes())?;
            }
            Ok(
                json!({ "mutation": "delete", "calendarId": calendar_id, "itemId": item_id, "uid": uid }),
            )
        }
    }
}

fn find_calendar<'a>(calendars: &'a [Calendar], id: &str) -> Result<&'a Calendar, EngineError> {
    calendars
        .iter()
        .find(|calendar| calendar.calendar_id == id)
        .ok_or_else(|| {
            EngineError::new(
                "calendar_not_found",
                format!("unknown calendarId: {id}"),
                false,
            )
        })
}

fn ensure_writable(calendar: &Calendar) -> Result<(), EngineError> {
    if calendar.writable {
        Ok(())
    } else {
        Err(EngineError::new(
            "calendar_read_only",
            "calendar is not writable",
            false,
        ))
    }
}

fn atomic_write_new(path: &Path, bytes: &[u8]) -> Result<(), EngineError> {
    atomic_write(path, bytes, true)
}

fn atomic_replace(path: &Path, bytes: &[u8]) -> Result<(), EngineError> {
    atomic_write(path, bytes, false)
}

fn atomic_write(path: &Path, bytes: &[u8], new: bool) -> Result<(), EngineError> {
    let parent = path
        .parent()
        .ok_or_else(|| EngineError::new("write_failed", "target has no parent directory", false))?;
    let temporary = parent.join(format!(".itsy-calendar-{}.tmp", Uuid::new_v4()));
    let result = (|| -> std::io::Result<()> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        if new && path.exists() {
            return Err(std::io::Error::new(
                std::io::ErrorKind::AlreadyExists,
                "target exists",
            ));
        }
        fs::rename(&temporary, path)?;
        fs::File::open(parent)?.sync_all()?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result.map_err(io_error)
}

#[allow(clippy::needless_pass_by_value)] // Required by Result::map_err's signature.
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
    use crate::protocol::{CalendarValue, CreateEvent, CreateRecurrence, Frequency};
    use std::os::unix::fs::PermissionsExt;

    fn calendar_store() -> (tempfile::TempDir, String, Calendar) {
        let root = tempfile::tempdir().unwrap();
        let calendar_path = root.path().join("personal");
        fs::create_dir(&calendar_path).unwrap();
        fs::write(calendar_path.join("displayname"), "Personal\n").unwrap();
        let root_string = root.path().to_string_lossy().into_owned();
        let (calendars, _) = store::discover(std::slice::from_ref(&root_string)).unwrap();
        (root, root_string, calendars[0].clone())
    }

    #[test]
    fn malformed_item_is_isolated_from_valid_snapshot() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("valid.ics"),
            include_str!("../fixtures/time-kinds.ics"),
        )
        .unwrap();
        fs::write(
            calendar.path.join("broken.ics"),
            "BEGIN:VCALENDAR\nBROKEN\n",
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-21T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(data["occurrences"].as_array().unwrap().len(), 1);
        assert_eq!(data["diagnostics"].as_array().unwrap().len(), 1);
        assert_eq!(data["occurrences"][0]["start"]["kind"], "date");
    }

    #[test]
    fn subscription_feed_with_multiple_uids_produces_distinct_items() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("feed.ics"),
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:first@example\nDTSTART:20260818T090000Z\nDTEND:20260818T100000Z\nSUMMARY:First\nEND:VEVENT\nBEGIN:VEVENT\nUID:second@example\nDTSTART:20260819T090000Z\nDTEND:20260819T100000Z\nSUMMARY:Second\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-20T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let occurrences = data["occurrences"].as_array().unwrap();
        assert_eq!(occurrences.len(), 2);
        assert_ne!(occurrences[0]["itemId"], occurrences[1]["itemId"]);
        assert!(data["diagnostics"].as_array().unwrap().is_empty());
    }

    #[test]
    fn excluded_and_detached_occurrences_are_correct() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("series.ics"),
            include_str!("../fixtures/recurrence-overrides.ics"),
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-01T00:00:00Z".parse().unwrap(),
            "2026-09-01T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let occurrences = data["occurrences"].as_array().unwrap();
        assert_eq!(occurrences.len(), 3);
        assert!(
            occurrences
                .iter()
                .any(|event| event["title"] == "Moved planning"
                    && event["start"]["value"] == "2026-08-18T11:00:00+01:00")
        );
        assert!(
            !occurrences
                .iter()
                .any(|event| event["recurrenceId"] == "2026-08-11T09:00:00+01:00")
        );
    }

    #[test]
    fn detached_override_applies_to_rdate_occurrence() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("rdate.ics"),
            include_str!("../fixtures/rdate.ics"),
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-01T00:00:00Z".parse().unwrap(),
            "2026-09-01T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let occurrences = data["occurrences"].as_array().unwrap();
        assert_eq!(occurrences.len(), 2);
        assert!(
            occurrences
                .iter()
                .any(|event| event["title"] == "Moved RDATE"
                    && event["recurrenceId"] == "2026-08-20T14:00:00+01:00")
        );
    }

    #[test]
    fn detached_only_item_snapshots_as_standalone_occurrence() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("detached-only.ics"),
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:detached-only@example\nRECURRENCE-ID:20260818T090000Z\nDTSTART:20260818T100000Z\nDTEND:20260818T110000Z\nSUMMARY:Moved occurrence\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-19T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(data["occurrences"].as_array().unwrap().len(), 1);
        assert_eq!(
            data["occurrences"][0]["recurrenceId"],
            "2026-08-18T09:00:00Z"
        );
        assert!(data["diagnostics"].as_array().unwrap().is_empty());
    }

    #[test]
    fn start_remains_first_occurrence_when_until_precedes_it() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("expired-rule.ics"),
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:expired-rule@example\nDTSTART:20260818T090000Z\nDTEND:20260818T100000Z\nRRULE:FREQ=WEEKLY;UNTIL=20260817T090000Z\nSUMMARY:Last occurrence\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-19T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(data["occurrences"].as_array().unwrap().len(), 1);
        assert!(data["diagnostics"].as_array().unwrap().is_empty());
    }

    #[test]
    fn deleting_rdate_occurrence_adds_exdate_without_removing_item() {
        let (_guard, root, calendar) = calendar_store();
        let path = calendar.path.join("rdate-only.ics");
        fs::write(
            &path,
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:rdate-only\nDTSTART;VALUE=DATE:20260818\nDTEND;VALUE=DATE:20260819\nRDATE;VALUE=DATE:20260820\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let canonical = fs::canonicalize(&path).unwrap();
        let item_id = store::opaque_id("item", canonical.as_os_str().as_encoded_bytes());
        apply(
            &[root],
            Mutation::Delete {
                calendar_id: calendar.calendar_id,
                item_id,
                uid: "rdate-only".into(),
                recurrence_id: Some("2026-08-20".into()),
                scope: DeleteScope::Occurrence,
            },
        )
        .unwrap();
        let output = fs::read_to_string(path).unwrap();
        assert!(output.contains("RDATE;VALUE=DATE:20260820"));
        assert!(output.contains("EXDATE;VALUE=DATE:20260820"));
    }

    #[test]
    fn create_then_delete_non_recurring_item() {
        let (_guard, root, calendar) = calendar_store();
        let event = CreateEvent {
            title: " Planning ".into(),
            start: CalendarValue::DateTime {
                value: "2026-08-18T09:00:00+01:00".into(),
                tzid: Some("Europe/London".into()),
            },
            end: CalendarValue::DateTime {
                value: "2026-08-18T10:00:00+01:00".into(),
                tzid: Some("Europe/London".into()),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: None,
            alarm_minutes_before: None,
        };
        let receipt = apply(
            std::slice::from_ref(&root),
            Mutation::Create {
                calendar_id: calendar.calendar_id.clone(),
                event,
            },
        )
        .unwrap();
        let path = store::resolve_item(&calendar, receipt["itemId"].as_str().unwrap()).unwrap();
        assert!(
            fs::read_to_string(&path)
                .unwrap()
                .contains("SUMMARY:Planning")
        );
        apply(
            &[root],
            Mutation::Delete {
                calendar_id: calendar.calendar_id,
                item_id: receipt["itemId"].as_str().unwrap().into(),
                uid: receipt["uid"].as_str().unwrap().into(),
                recurrence_id: None,
                scope: DeleteScope::Occurrence,
            },
        )
        .unwrap();
        assert!(!path.exists());
    }

    #[test]
    fn floating_create_snapshot_roundtrip_ignores_input_offset() {
        let (_guard, root, calendar) = calendar_store();
        let event = CreateEvent {
            title: "Floating".into(),
            start: CalendarValue::DateTime {
                value: "2026-08-18T09:00:00+05:30".into(),
                tzid: None,
            },
            end: CalendarValue::DateTime {
                value: "2026-08-18T10:00:00+05:30".into(),
                tzid: None,
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: None,
            alarm_minutes_before: None,
        };
        apply(
            std::slice::from_ref(&root),
            Mutation::Create {
                calendar_id: calendar.calendar_id,
                event,
            },
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-17T00:00:00Z".parse().unwrap(),
            "2026-08-20T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(
            data["occurrences"][0]["start"]["value"],
            "2026-08-18T09:00:00"
        );
        assert!(data["occurrences"][0]["start"]["tzid"].is_null());
        assert!(data["localTimezone"].as_str().is_some());
    }

    #[test]
    fn all_day_create_with_until_snapshots_inclusive_occurrences() {
        let (_guard, root, calendar) = calendar_store();
        let event = CreateEvent {
            title: "Daily".into(),
            start: CalendarValue::Date {
                value: "2026-08-18".into(),
            },
            end: CalendarValue::Date {
                value: "2026-08-19".into(),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: Some(CreateRecurrence {
                frequency: Frequency::Daily,
                interval: 1,
                until: Some("2026-08-20".into()),
            }),
            alarm_minutes_before: None,
        };
        apply(
            std::slice::from_ref(&root),
            Mutation::Create {
                calendar_id: calendar.calendar_id,
                event,
            },
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-21T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let starts: Vec<_> = data["occurrences"]
            .as_array()
            .unwrap()
            .iter()
            .map(|occurrence| occurrence["start"]["value"].as_str().unwrap())
            .collect();
        assert_eq!(starts, ["2026-08-18", "2026-08-19", "2026-08-20"]);
        assert!(data["diagnostics"].as_array().unwrap().is_empty());
    }

    #[test]
    fn recurring_create_preserves_selected_dst_overlap_fold() {
        let (_guard, root, calendar) = calendar_store();
        let event = CreateEvent {
            title: "Overlap".into(),
            start: CalendarValue::DateTime {
                value: "2026-10-25T01:30:00+00:00".into(),
                tzid: Some("Europe/London".into()),
            },
            end: CalendarValue::DateTime {
                value: "2026-10-25T02:30:00+00:00".into(),
                tzid: Some("Europe/London".into()),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: Some(CreateRecurrence {
                frequency: Frequency::Daily,
                interval: 1,
                until: Some("2026-10-27T23:59:00+00:00".into()),
            }),
            alarm_minutes_before: None,
        };
        apply(
            std::slice::from_ref(&root),
            Mutation::Create {
                calendar_id: calendar.calendar_id,
                event,
            },
        )
        .unwrap();
        let data = snapshot(
            &[root],
            None,
            "2026-10-25T00:00:00Z".parse().unwrap(),
            "2026-10-28T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let starts: Vec<_> = data["occurrences"]
            .as_array()
            .unwrap()
            .iter()
            .map(|occurrence| occurrence["start"]["value"].as_str().unwrap())
            .collect();
        assert_eq!(
            starts,
            [
                "2026-10-25T01:30:00Z",
                "2026-10-26T01:30:00Z",
                "2026-10-27T01:30:00Z",
            ]
        );
        assert!(data["diagnostics"].as_array().unwrap().is_empty());
    }

    #[test]
    fn utc_snapshot_create_roundtrip_preserves_utc() {
        let (_guard, root, calendar) = calendar_store();
        fs::write(
            calendar.path.join("utc.ics"),
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:utc-source\nDTSTART:20260818T090000Z\nDTEND:20260818T100000Z\nSUMMARY:UTC\nEND:VEVENT\nEND:VCALENDAR\n",
        )
        .unwrap();
        let data = snapshot(
            std::slice::from_ref(&root),
            None,
            "2026-08-18T00:00:00Z".parse().unwrap(),
            "2026-08-19T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(data["occurrences"][0]["start"]["tzid"], "UTC");
        let event = CreateEvent {
            title: "UTC copy".into(),
            start: serde_json::from_value(data["occurrences"][0]["start"].clone()).unwrap(),
            end: serde_json::from_value(data["occurrences"][0]["end"].clone()).unwrap(),
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: None,
            alarm_minutes_before: None,
        };
        let receipt = apply(
            &[root],
            Mutation::Create {
                calendar_id: calendar.calendar_id.clone(),
                event,
            },
        )
        .unwrap();
        let created = store::resolve_item(&calendar, receipt["itemId"].as_str().unwrap()).unwrap();
        let source = fs::read_to_string(created).unwrap();
        assert!(source.contains("DTSTART:20260818T090000Z\r\n"));
        assert!(!source.contains("TZID=UTC"));
    }

    #[test]
    fn recurring_mutations_preserve_unknown_data() {
        let (_guard, root, calendar) = calendar_store();
        let path = calendar.path.join("unknown.ics");
        fs::write(&path, include_str!("../fixtures/unknown.ics")).unwrap();
        let canonical = fs::canonicalize(&path).unwrap();
        let item_id = store::opaque_id("item", canonical.as_os_str().as_encoded_bytes());
        apply(
            std::slice::from_ref(&root),
            Mutation::Delete {
                calendar_id: calendar.calendar_id.clone(),
                item_id: item_id.clone(),
                uid: "unknown@example".into(),
                recurrence_id: Some("2026-08-25T09:00:00+01:00".into()),
                scope: DeleteScope::Occurrence,
            },
        )
        .unwrap();
        let after_occurrence = fs::read_to_string(&path).unwrap();
        assert!(after_occurrence.contains("X-ITSY-UNKNOWN:keep-me"));
        assert!(after_occurrence.contains("BEGIN:VJOURNAL"));
        apply(
            &[root],
            Mutation::Delete {
                calendar_id: calendar.calendar_id,
                item_id,
                uid: "unknown@example".into(),
                recurrence_id: Some("2026-09-08T09:00:00+01:00".into()),
                scope: DeleteScope::Future,
            },
        )
        .unwrap();
        let after_future = fs::read_to_string(path).unwrap();
        assert!(after_future.contains("UNTIL=20260908T075959Z"));
        assert!(after_future.contains("X-ITSY-UNKNOWN:keep-me"));
    }

    #[test]
    fn deleting_detached_occurrence_removes_override_and_excludes_master() {
        let (_guard, root, calendar) = calendar_store();
        let path = calendar.path.join("series.ics");
        fs::write(&path, include_str!("../fixtures/recurrence-overrides.ics")).unwrap();
        let canonical = fs::canonicalize(&path).unwrap();
        let item_id = store::opaque_id("item", canonical.as_os_str().as_encoded_bytes());
        apply(
            &[root],
            Mutation::Delete {
                calendar_id: calendar.calendar_id,
                item_id,
                uid: "series@example".into(),
                recurrence_id: Some("2026-08-18T09:00:00+01:00".into()),
                scope: DeleteScope::Occurrence,
            },
        )
        .unwrap();
        let output = fs::read_to_string(path).unwrap();
        assert!(!output.contains("RECURRENCE-ID"));
        assert!(output.contains("EXDATE;TZID=Europe/London:20260818T090000"));
        assert!(output.contains("EXDATE;TZID=Europe/London:20260811T090000"));
    }

    #[test]
    fn read_only_calendar_rejects_create_without_temp_debris() {
        let (_guard, root, calendar) = calendar_store();
        fs::set_permissions(&calendar.path, fs::Permissions::from_mode(0o555)).unwrap();
        let (rediscovered, _) = store::discover(std::slice::from_ref(&root)).unwrap();
        assert!(!rediscovered[0].writable);
        let event = CreateEvent {
            title: "Blocked".into(),
            start: CalendarValue::Date {
                value: "2026-08-18".into(),
            },
            end: CalendarValue::Date {
                value: "2026-08-19".into(),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: None,
            alarm_minutes_before: None,
        };
        let error = apply(
            &[root],
            Mutation::Create {
                calendar_id: calendar.calendar_id,
                event,
            },
        )
        .unwrap_err();
        assert_eq!(error.code, "calendar_read_only");
        let names: Vec<_> = fs::read_dir(calendar.path)
            .unwrap()
            .flatten()
            .map(|entry| entry.file_name())
            .collect();
        assert_eq!(names, [std::ffi::OsString::from("displayname")]);
    }
}
