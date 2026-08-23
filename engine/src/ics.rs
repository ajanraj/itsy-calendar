use std::{collections::HashMap, fmt::Write as _, str::FromStr};

use calcard::{Entry, Parser};
use chrono::{
    DateTime, Datelike, Duration, FixedOffset, LocalResult, NaiveDate, NaiveDateTime, Offset,
    TimeZone, Utc,
};
use chrono_tz::Tz;
use rrule::RRuleSet;
use serde::Serialize;

use crate::{
    protocol::{CalendarValue, CreateEvent},
    store::Diagnostic,
};

#[derive(Debug, Clone)]
pub struct ParsedItem {
    pub events: Vec<Event>,
}

#[derive(Debug, Clone)]
pub struct Event {
    pub uid: String,
    pub recurrence_id: Option<EventTime>,
    pub title: String,
    pub start: EventTime,
    pub end: EventTime,
    pub location: String,
    pub url: Option<String>,
    pub notes: String,
    pub status: String,
    pub rrule: Option<String>,
    pub rdates: Vec<EventTime>,
    pub exdates: Vec<EventTime>,
    pub attendees: Vec<Attendee>,
    pub organizer: Option<Attendee>,
    pub alarms: Vec<Alarm>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Attendee {
    pub name: Option<String>,
    pub email: String,
    pub status: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Alarm {
    pub minutes_before: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EventTime {
    Date(NaiveDate),
    DateTime {
        local: NaiveDateTime,
        tzid: Option<String>,
        zone: Zone,
        instant: DateTime<Utc>,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Zone {
    Iana(Tz),
    Custom(CustomZone),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CustomZone {
    observances: Vec<Observance>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Observance {
    start: NaiveDateTime,
    offset_from: i32,
    offset_to: i32,
    rrule: Option<String>,
    rdates: Vec<NaiveDateTime>,
}

impl EventTime {
    pub fn instant(&self) -> DateTime<Utc> {
        match self {
            Self::Date(date) => local_timezone()
                .from_local_datetime(&date.and_hms_opt(0, 0, 0).expect("valid midnight"))
                .earliest()
                .unwrap_or_else(|| {
                    Tz::UTC.from_utc_datetime(&date.and_hms_opt(0, 0, 0).expect("valid midnight"))
                })
                .with_timezone(&Utc),
            Self::DateTime { instant, .. } => *instant,
        }
    }

    pub fn wire(&self) -> CalendarValue {
        match self {
            Self::Date(date) => CalendarValue::Date {
                value: date.format("%Y-%m-%d").to_string(),
            },
            Self::DateTime {
                local,
                tzid,
                zone,
                instant,
            } => {
                let value = match tzid.as_deref() {
                    None => local.format("%Y-%m-%dT%H:%M:%S").to_string(),
                    Some("UTC") => instant.to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
                    Some(_) => match zone {
                        Zone::Iana(tz) => instant
                            .with_timezone(tz)
                            .to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
                        Zone::Custom(custom) => custom.format_instant(*instant),
                    },
                };
                CalendarValue::DateTime {
                    value,
                    tzid: tzid.clone(),
                }
            }
        }
    }

    pub fn recurrence_wire(&self) -> String {
        match self.wire() {
            CalendarValue::Date { value } | CalendarValue::DateTime { value, .. } => value,
        }
    }

    fn recurrence_key(&self) -> i64 {
        self.instant().timestamp()
    }
}

pub fn parse(input: &str) -> Result<ParsedItem, String> {
    parse_with_local_timezone(input, local_timezone())
}

pub fn validate_feed(input: &str) -> Result<(), String> {
    parse_calendar(input, local_timezone(), false).map(|_| ())
}

fn parse_with_local_timezone(input: &str, default_timezone: Tz) -> Result<ParsedItem, String> {
    parse_calendar(input, default_timezone, true)
}

fn parse_calendar(
    input: &str,
    default_timezone: Tz,
    require_event: bool,
) -> Result<ParsedItem, String> {
    // Normalize line endings for the structural parser without changing the mutation source.
    // calcard 0.3.9 full-document strict mode rejects valid input at `BEGIN`, so required
    // VEVENT fields and value types are validated explicitly below.
    let canonical = input.replace("\r\n", "\n").replace('\n', "\r\n");
    match Parser::new(&canonical).entry() {
        Entry::ICalendar(_) => {}
        other => return Err(format!("invalid iCalendar document: {other:?}")),
    }
    let lines = unfold(input)?;
    let custom_zones = parse_custom_zones(&lines)?;
    if !lines
        .iter()
        .any(|line| line.eq_ignore_ascii_case("BEGIN:VCALENDAR"))
        || !lines
            .iter()
            .any(|line| line.eq_ignore_ascii_case("END:VCALENDAR"))
    {
        return Err("expected one VCALENDAR component".into());
    }
    let mut events = Vec::new();
    let mut start = None;
    let mut depth = 0_u32;
    for (index, line) in lines.iter().enumerate() {
        if line.eq_ignore_ascii_case("BEGIN:VEVENT") {
            if depth == 0 {
                start = Some(index + 1);
            }
            depth += 1;
        } else if line.eq_ignore_ascii_case("END:VEVENT") {
            if depth == 0 {
                return Err("unexpected END:VEVENT".into());
            }
            depth -= 1;
            if depth == 0 {
                events.push(parse_event(
                    &lines[start.take().expect("event start")..index],
                    &custom_zones,
                    default_timezone,
                )?);
            }
        }
    }
    if depth != 0 {
        return Err("unterminated VEVENT".into());
    }
    if require_event && events.is_empty() {
        return Err("Calendar Item contains no VEVENT".into());
    }
    Ok(ParsedItem { events })
}

fn unfold(input: &str) -> Result<Vec<String>, String> {
    if input.contains('\0') {
        return Err("NUL byte in Calendar Item".into());
    }
    let mut result: Vec<String> = Vec::new();
    for raw in input.replace("\r\n", "\n").split('\n') {
        if raw.starts_with([' ', '\t']) {
            let Some(previous) = result.last_mut() else {
                return Err("orphan folded line".into());
            };
            previous.push_str(&raw[1..]);
        } else if !raw.is_empty() {
            result.push(raw.trim_end_matches('\r').to_owned());
        }
    }
    Ok(result)
}

fn parse_event(
    lines: &[String],
    custom_zones: &HashMap<String, CustomZone>,
    default_timezone: Tz,
) -> Result<Event, String> {
    let uid = text_property(lines, "UID").ok_or("VEVENT missing UID")?;
    let start_line = property(lines, "DTSTART").ok_or("VEVENT missing DTSTART")?;
    let start = parse_time(start_line, custom_zones, default_timezone)?;
    let end = if let Some(line) = property(lines, "DTEND") {
        parse_time(line, custom_zones, default_timezone)?
    } else if matches!(start, EventTime::Date(_)) {
        match &start {
            EventTime::Date(date) => EventTime::Date(*date + Duration::days(1)),
            EventTime::DateTime { .. } => unreachable!(),
        }
    } else {
        return Err("timed VEVENT missing DTEND".into());
    };
    if end.instant() <= start.instant() {
        return Err("VEVENT end must be after start".into());
    }
    let recurrence_id = property(lines, "RECURRENCE-ID")
        .map(|line| parse_time(line, custom_zones, default_timezone))
        .transpose()?;
    let rules: Vec<_> = properties(lines, "RRULE").collect();
    if rules.len() > 1 {
        return Err("multiple RRULE properties are not supported safely".into());
    }
    if property(lines, "EXRULE").is_some() {
        return Err("deprecated EXRULE is not supported safely".into());
    }
    let rrule = rules
        .first()
        .and_then(|line| property_value(line))
        .map(str::to_owned);
    let rdates = properties(lines, "RDATE")
        .flat_map(split_property_values)
        .map(|line| parse_time(&line, custom_zones, default_timezone))
        .collect::<Result<Vec<_>, _>>()?;
    if recurrence_id.is_some() && rrule.is_some() {
        return Err("override must not contain RRULE".into());
    }
    let exdates = properties(lines, "EXDATE")
        .flat_map(split_property_values)
        .map(|line| parse_time(&line, custom_zones, default_timezone))
        .collect::<Result<Vec<_>, _>>()?;
    if rdates
        .iter()
        .chain(&exdates)
        .any(|date| matches!(date, EventTime::Date(_)) != matches!(start, EventTime::Date(_)))
    {
        return Err("RDATE/EXDATE value type must match DTSTART".into());
    }
    let attendees = properties(lines, "ATTENDEE").map(parse_person).collect();
    let organizer = property(lines, "ORGANIZER").map(parse_person);
    let alarms = parse_alarms(lines);
    Ok(Event {
        uid,
        recurrence_id,
        title: text_property(lines, "SUMMARY").unwrap_or_default(),
        start,
        end,
        location: text_property(lines, "LOCATION").unwrap_or_default(),
        url: text_property(lines, "URL"),
        notes: text_property(lines, "DESCRIPTION").unwrap_or_default(),
        status: text_property(lines, "STATUS")
            .unwrap_or_else(|| "CONFIRMED".into())
            .to_ascii_lowercase(),
        rrule,
        rdates,
        exdates,
        attendees,
        organizer,
        alarms,
    })
}

fn property<'a>(lines: &'a [String], name: &str) -> Option<&'a str> {
    lines
        .iter()
        .map(String::as_str)
        .find(|line| property_name(line).eq_ignore_ascii_case(name))
}

fn properties<'a>(lines: &'a [String], name: &'a str) -> impl Iterator<Item = &'a str> {
    lines
        .iter()
        .map(String::as_str)
        .filter(move |line| property_name(line).eq_ignore_ascii_case(name))
}

fn property_name(line: &str) -> &str {
    line.split([';', ':']).next().unwrap_or("")
}

fn property_value(line: &str) -> Option<&str> {
    line.split_once(':').map(|(_, value)| value)
}

fn text_property(lines: &[String], name: &str) -> Option<String> {
    property(lines, name)
        .and_then(property_value)
        .map(unescape_text)
}

fn unescape_text(value: &str) -> String {
    value
        .replace("\\n", "\n")
        .replace("\\N", "\n")
        .replace("\\,", ",")
        .replace("\\;", ";")
        .replace("\\\\", "\\")
}

fn split_property_values(line: &str) -> Vec<String> {
    let Some((head, values)) = line.split_once(':') else {
        return vec![line.into()];
    };
    values
        .split(',')
        .map(|value| format!("{head}:{value}"))
        .collect()
}

fn parameter(line: &str, wanted: &str) -> Option<String> {
    let head = line.split_once(':')?.0;
    head.split(';').skip(1).find_map(|part| {
        let (name, value) = part.split_once('=')?;
        name.eq_ignore_ascii_case(wanted)
            .then(|| value.trim_matches('"').to_owned())
    })
}

fn parse_time(
    line: &str,
    custom_zones: &HashMap<String, CustomZone>,
    default_timezone: Tz,
) -> Result<EventTime, String> {
    let value = property_value(line).ok_or("date property missing value")?;
    let is_date = parameter(line, "VALUE").is_some_and(|v| v.eq_ignore_ascii_case("DATE"))
        || (value.len() == 8 && !value.contains('T'));
    if is_date {
        return NaiveDate::parse_from_str(value, "%Y%m%d")
            .map(EventTime::Date)
            .map_err(|e| format!("invalid date {value}: {e}"));
    }
    let (local, zone, utc) = if let Some(raw) = value.strip_suffix('Z') {
        let local = NaiveDateTime::parse_from_str(raw, "%Y%m%dT%H%M%S")
            .map_err(|e| format!("invalid UTC date-time: {e}"))?;
        (local, Zone::Iana(Tz::UTC), Utc.from_utc_datetime(&local))
    } else {
        let local = NaiveDateTime::parse_from_str(value, "%Y%m%dT%H%M%S")
            .map_err(|e| format!("invalid date-time {value}: {e}"))?;
        let tzid = parameter(line, "TZID");
        let zone = match tzid.as_deref() {
            Some(name) => Tz::from_str(name)
                .map(Zone::Iana)
                .ok()
                .or_else(|| custom_zones.get(name).cloned().map(Zone::Custom))
                .ok_or_else(|| format!("unsupported TZID: {name}"))?,
            None => Zone::Iana(default_timezone),
        };
        let preferred_offset = parameter(line, "X-ITSY-UTC-OFFSET")
            .map(|value| {
                value
                    .parse::<i32>()
                    .map_err(|_| "invalid X-ITSY-UTC-OFFSET".to_owned())
            })
            .transpose()?;
        let utc = resolve_local_selected(&zone, local, preferred_offset)?;
        (local, zone, utc)
    };
    Ok(EventTime::DateTime {
        local,
        tzid: if value.ends_with('Z') {
            Some("UTC".into())
        } else {
            parameter(line, "TZID")
        },
        zone,
        instant: utc,
    })
}

fn resolve_local(zone: &Zone, local: NaiveDateTime) -> Result<DateTime<Utc>, String> {
    resolve_local_selected(zone, local, None)
}

fn resolve_local_selected(
    zone: &Zone,
    local: NaiveDateTime,
    preferred_offset: Option<i32>,
) -> Result<DateTime<Utc>, String> {
    match zone {
        Zone::Iana(tz) => match tz.from_local_datetime(&local) {
            LocalResult::Single(value) => Ok(value.with_timezone(&Utc)),
            LocalResult::Ambiguous(first, second) => preferred_offset
                .and_then(|offset| {
                    [first, second]
                        .into_iter()
                        .find(|candidate| candidate.offset().fix().local_minus_utc() == offset)
                })
                .map(|value| value.with_timezone(&Utc))
                .ok_or_else(|| format!("local date-time is ambiguous in {tz}")),
            LocalResult::None => Err(format!("local date-time does not exist in {tz}")),
        },
        Zone::Custom(custom) => custom.resolve_local(local),
    }
}

pub fn system_timezone_id() -> Result<String, String> {
    if let Ok(value) = std::env::var("TZ")
        && let Some(name) = iana_timezone_from_env(&value)
    {
        return Ok(name.to_owned());
    }

    let name = iana_time_zone::get_timezone()
        .map_err(|error| format!("could not detect system IANA timezone: {error}"))?;
    Tz::from_str(&name)
        .map_err(|_| format!("detected system timezone is not an IANA identifier: {name}"))?;
    Ok(name)
}

fn iana_timezone_from_env(value: &str) -> Option<&str> {
    let name = value.strip_prefix(':').unwrap_or(value);
    Tz::from_str(name).is_ok().then_some(name)
}

fn local_timezone() -> Tz {
    system_timezone_id()
        .ok()
        .and_then(|name| Tz::from_str(&name).ok())
        .unwrap_or(Tz::UTC)
}

fn parse_custom_zones(lines: &[String]) -> Result<HashMap<String, CustomZone>, String> {
    let mut zones = HashMap::new();
    let mut tzid: Option<String> = None;
    let mut observances = Vec::new();
    let mut observation: Option<Vec<String>> = None;
    let mut in_timezone = false;
    for line in lines {
        if line.eq_ignore_ascii_case("BEGIN:VTIMEZONE") {
            in_timezone = true;
            tzid = None;
            observances.clear();
        } else if line.eq_ignore_ascii_case("BEGIN:STANDARD")
            || line.eq_ignore_ascii_case("BEGIN:DAYLIGHT")
        {
            observation = Some(Vec::new());
        } else if line.eq_ignore_ascii_case("END:STANDARD")
            || line.eq_ignore_ascii_case("END:DAYLIGHT")
        {
            let body = observation
                .take()
                .ok_or("unexpected VTIMEZONE observance end")?;
            observances.push(parse_observance(&body)?);
        } else if line.eq_ignore_ascii_case("END:VTIMEZONE") {
            let name = tzid.take().ok_or("VTIMEZONE missing TZID")?;
            if observances.is_empty() {
                return Err(format!("VTIMEZONE {name} has no STANDARD or DAYLIGHT"));
            }
            zones.insert(
                name,
                CustomZone {
                    observances: std::mem::take(&mut observances),
                },
            );
            in_timezone = false;
        } else if let Some(body) = &mut observation {
            body.push(line.clone());
        } else if in_timezone && property_name(line).eq_ignore_ascii_case("TZID") {
            tzid = property_value(line).map(str::to_owned);
        }
    }
    if observation.is_some() || in_timezone {
        return Err("unterminated VTIMEZONE".into());
    }
    Ok(zones)
}

fn parse_observance(lines: &[String]) -> Result<Observance, String> {
    let start = property(lines, "DTSTART")
        .and_then(property_value)
        .ok_or("VTIMEZONE observance missing DTSTART")?;
    let start = NaiveDateTime::parse_from_str(start.trim_end_matches('Z'), "%Y%m%dT%H%M%S")
        .map_err(|error| format!("invalid VTIMEZONE DTSTART: {error}"))?;
    let offset_from = property(lines, "TZOFFSETFROM")
        .and_then(property_value)
        .and_then(parse_offset)
        .ok_or("invalid or missing TZOFFSETFROM")?;
    let offset_to = property(lines, "TZOFFSETTO")
        .and_then(property_value)
        .and_then(parse_offset)
        .ok_or("invalid or missing TZOFFSETTO")?;
    let rdates = properties(lines, "RDATE")
        .flat_map(|line| property_value(line).unwrap_or_default().split(','))
        .map(|value| {
            NaiveDateTime::parse_from_str(value.trim_end_matches('Z'), "%Y%m%dT%H%M%S")
                .map_err(|error| format!("invalid VTIMEZONE RDATE: {error}"))
        })
        .collect::<Result<Vec<_>, _>>()?;
    Ok(Observance {
        start,
        offset_from,
        offset_to,
        rrule: text_property(lines, "RRULE"),
        rdates,
    })
}

fn parse_offset(value: &str) -> Option<i32> {
    let (sign, digits) = match value.as_bytes().first()? {
        b'+' => (1, &value[1..]),
        b'-' => (-1, &value[1..]),
        _ => return None,
    };
    if digits.len() != 4 && digits.len() != 6 {
        return None;
    }
    let hours: i32 = digits[0..2].parse().ok()?;
    let minutes: i32 = digits[2..4].parse().ok()?;
    let seconds: i32 = if digits.len() == 6 {
        digits[4..6].parse().ok()?
    } else {
        0
    };
    (hours <= 23 && minutes <= 59 && seconds <= 59)
        .then_some(sign * (hours * 3600 + minutes * 60 + seconds))
}

#[derive(Clone, Copy)]
struct Transition {
    utc: DateTime<Utc>,
    from: i32,
    to: i32,
}

impl CustomZone {
    fn transitions(&self, year: i32) -> Result<Vec<Transition>, String> {
        let window_start = Utc
            .with_ymd_and_hms(year - 3, 1, 1, 0, 0, 0)
            .single()
            .ok_or("custom timezone year is out of range")?;
        let window_end = Utc
            .with_ymd_and_hms(year + 3, 1, 1, 0, 0, 0)
            .single()
            .ok_or("custom timezone year is out of range")?;
        let mut transitions = Vec::new();
        for observation in &self.observances {
            let mut locals = observation.rdates.clone();
            if let Some(rule) = &observation.rrule {
                let source = format!(
                    "DTSTART:{}Z\nRRULE:{rule}",
                    observation.start.format("%Y%m%dT%H%M%S")
                );
                let set: RRuleSet = source
                    .parse()
                    .map_err(|error| format!("invalid VTIMEZONE RRULE: {error}"))?;
                let after = rrule::Tz::UTC.from_utc_datetime(&window_start.naive_utc());
                let before = rrule::Tz::UTC.from_utc_datetime(&window_end.naive_utc());
                let result = set.after(after).before(before).all(10_000);
                if result.dates.len() >= 10_000 {
                    return Err("VTIMEZONE transition limit exceeded".into());
                }
                locals.extend(result.dates.into_iter().map(|date| date.naive_utc()));
            } else {
                locals.push(observation.start);
            }
            for local in locals {
                transitions.push(Transition {
                    utc: Utc.from_utc_datetime(
                        &(local - Duration::seconds(i64::from(observation.offset_from))),
                    ),
                    from: observation.offset_from,
                    to: observation.offset_to,
                });
            }
        }
        transitions.sort_by_key(|transition| transition.utc);
        if transitions.is_empty() {
            return Err("VTIMEZONE has no transitions near requested date".into());
        }
        Ok(transitions)
    }

    fn offset_at(&self, instant: DateTime<Utc>) -> Result<i32, String> {
        let transitions = self.transitions(instant.year())?;
        let first = transitions.first().expect("non-empty transitions");
        Ok(transitions
            .iter()
            .take_while(|transition| transition.utc <= instant)
            .last()
            .map_or(first.from, |transition| transition.to))
    }

    fn resolve_local(&self, local: NaiveDateTime) -> Result<DateTime<Utc>, String> {
        let transitions = self.transitions(local.year())?;
        let offsets: std::collections::HashSet<i32> = transitions
            .iter()
            .flat_map(|transition| [transition.from, transition.to])
            .collect();
        let candidates: Vec<_> = offsets
            .into_iter()
            .map(|offset| Utc.from_utc_datetime(&(local - Duration::seconds(i64::from(offset)))))
            .filter(|candidate| {
                self.offset_at(*candidate).is_ok_and(|offset| {
                    candidate.naive_utc() + Duration::seconds(i64::from(offset)) == local
                })
            })
            .collect();
        match candidates.as_slice() {
            [instant] => Ok(*instant),
            [] => Err("local date-time does not exist in custom VTIMEZONE".into()),
            _ => Err("local date-time is ambiguous in custom VTIMEZONE".into()),
        }
    }

    fn format_instant(&self, instant: DateTime<Utc>) -> String {
        self.offset_at(instant)
            .ok()
            .and_then(FixedOffset::east_opt)
            .map_or_else(
                || instant.to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
                |offset| {
                    instant
                        .with_timezone(&offset)
                        .to_rfc3339_opts(chrono::SecondsFormat::Secs, true)
                },
            )
    }

    fn local_at(&self, instant: DateTime<Utc>) -> Result<NaiveDateTime, String> {
        self.offset_at(instant)
            .map(|offset| instant.naive_utc() + Duration::seconds(i64::from(offset)))
    }
}

fn parse_person(line: &str) -> Attendee {
    let email = property_value(line)
        .unwrap_or_default()
        .strip_prefix("mailto:")
        .or_else(|| {
            property_value(line)
                .unwrap_or_default()
                .strip_prefix("MAILTO:")
        })
        .unwrap_or_default()
        .to_owned();
    Attendee {
        name: parameter(line, "CN"),
        email,
        status: parameter(line, "PARTSTAT").map(|v| v.to_ascii_lowercase()),
    }
}

fn parse_alarms(lines: &[String]) -> Vec<Alarm> {
    let mut inside = false;
    let mut alarms = Vec::new();
    for line in lines {
        if line.eq_ignore_ascii_case("BEGIN:VALARM") {
            inside = true;
        } else if line.eq_ignore_ascii_case("END:VALARM") {
            inside = false;
        } else if inside
            && property_name(line).eq_ignore_ascii_case("TRIGGER")
            && let Some(minutes) = property_value(line).and_then(parse_negative_minutes)
        {
            alarms.push(Alarm {
                minutes_before: minutes,
            });
        }
    }
    alarms
}

fn parse_negative_minutes(value: &str) -> Option<i64> {
    let value = value.strip_prefix("-PT")?;
    if let Some(minutes) = value.strip_suffix('M') {
        minutes.parse().ok()
    } else if let Some(hours) = value.strip_suffix('H') {
        hours.parse::<i64>().ok().map(|h| h * 60)
    } else {
        None
    }
}

pub fn recurrence_starts(
    event: &Event,
    range_start: DateTime<Utc>,
    range_end: DateTime<Utc>,
) -> Result<Vec<EventTime>, String> {
    let mut starts = vec![event.start.clone()];
    if let Some(rule) = &event.rrule {
        let normalized_rule = if matches!(event.start, EventTime::Date(_)) {
            normalize_date_rule(rule)
        } else {
            rule.clone()
        };
        match recurrence_set(&event.start, &normalized_rule) {
            Ok(set) => {
                let after = rrule::Tz::UTC
                    .from_utc_datetime(&(range_start - Duration::days(400)).naive_utc());
                let before = rrule::Tz::UTC.from_utc_datetime(&range_end.naive_utc());
                let dates = set.after(after).before(before).all(20_000).dates;
                if dates.len() >= 20_000 {
                    return Err("recurrence exceeds safe expansion limit".into());
                }
                for date in dates {
                    // The explicit start above owns the selected overlap fold. The
                    // generator uses the earlier fold as its counting placeholder.
                    if named_start_wall_matches(&event.start, &date) {
                        continue;
                    }
                    let instant = if matches!(event.start, EventTime::DateTime { tzid: None, .. }) {
                        Utc.from_utc_datetime(&date.naive_local())
                    } else {
                        date.with_timezone(&Utc)
                    };
                    starts.push(occurrence_time(&event.start, instant)?);
                }
            }
            // RFC 5545 defines DTSTART as the first recurrence instance. Google can
            // retain an older UNTIL after moving that start beyond the series bound.
            Err(_) if recurrence_until_precedes_start(&normalized_rule, &event.start) => {}
            Err(error) => return Err(error),
        }
    }
    starts.extend(event.rdates.iter().cloned());
    let excluded: std::collections::HashSet<_> = event
        .exdates
        .iter()
        .map(EventTime::recurrence_key)
        .collect();
    starts.retain(|start| !excluded.contains(&start.recurrence_key()));
    starts.sort_by_key(EventTime::recurrence_key);
    starts.dedup_by_key(|start| start.recurrence_key());
    Ok(starts)
}

fn recurrence_until_precedes_start(rule: &str, start: &EventTime) -> bool {
    let Some(until) = rule.split(';').find_map(|part| {
        let (name, value) = part.split_once('=')?;
        name.eq_ignore_ascii_case("UNTIL").then_some(value)
    }) else {
        return false;
    };
    match start {
        EventTime::Date(start_date) => NaiveDate::parse_from_str(until, "%Y%m%d")
            .is_ok_and(|until_date| until_date < *start_date),
        EventTime::DateTime { instant, .. } if until.ends_with('Z') => {
            NaiveDateTime::parse_from_str(until.trim_end_matches('Z'), "%Y%m%dT%H%M%S")
                .is_ok_and(|until_time| Utc.from_utc_datetime(&until_time) < *instant)
        }
        EventTime::DateTime { local, .. } => NaiveDateTime::parse_from_str(until, "%Y%m%dT%H%M%S")
            .is_ok_and(|until_time| until_time < *local),
    }
}

fn recurrence_set(start: &EventTime, rule: &str) -> Result<RRuleSet, String> {
    if let EventTime::DateTime {
        tzid: Some(id),
        zone: Zone::Iana(timezone),
        instant,
        local,
        ..
    } = start
        && id != "UTC"
    {
        // Parsing a textual DTSTART rejects an overlap because it cannot carry
        // the selected fold. Build from the resolved instant so rrule keeps
        // that choice and still advances later occurrences in the named zone.
        let recurrence_timezone: rrule::Tz = (*timezone).into();
        let selected_start = recurrence_timezone.from_utc_datetime(&instant.naive_utc());
        let validated = rule
            .parse::<rrule::RRule<rrule::Unvalidated>>()
            .map_err(|error| format!("invalid recurrence: {error}"))?
            .validate(selected_start)
            .map_err(|error| format!("invalid recurrence: {error}"))?;
        let generator_instant = match timezone.from_local_datetime(local) {
            LocalResult::Ambiguous(first, second) => {
                first.with_timezone(&Utc).min(second.with_timezone(&Utc))
            }
            _ => *instant,
        };
        let generator_start = recurrence_timezone.from_utc_datetime(&generator_instant.naive_utc());
        return Ok(RRuleSet::new(generator_start).rrule(validated));
    }

    let set_text = format!("{}\nRRULE:{rule}", rrule_dtstart(start));
    set_text
        .parse()
        .map_err(|error| format!("invalid recurrence: {error}"))
}

fn named_start_wall_matches(start: &EventTime, candidate: &DateTime<rrule::Tz>) -> bool {
    matches!(
        start,
        EventTime::DateTime {
            tzid: Some(id),
            zone: Zone::Iana(_),
            local,
            ..
        } if id != "UTC" && candidate.naive_local() == *local
    )
}

fn normalize_date_rule(rule: &str) -> String {
    rule.split(';')
        .map(|part| {
            part.strip_prefix("UNTIL=").map_or_else(
                || part.to_owned(),
                |until| {
                    if until.len() == 8 && until.bytes().all(|byte| byte.is_ascii_digit()) {
                        format!("UNTIL={until}T000000Z")
                    } else {
                        part.to_owned()
                    }
                },
            )
        })
        .collect::<Vec<_>>()
        .join(";")
}

fn rrule_dtstart(value: &EventTime) -> String {
    match value {
        EventTime::Date(date) => format!("DTSTART:{}T000000Z", date.format("%Y%m%d")),
        EventTime::DateTime {
            local,
            tzid: Some(_),
            zone: Zone::Custom(_),
            ..
        } => format!("DTSTART:{}Z", local.format("%Y%m%dT%H%M%S")),
        EventTime::DateTime {
            local,
            tzid: Some(id),
            ..
        } if id != "UTC" => format!("DTSTART;TZID={id}:{}", local.format("%Y%m%dT%H%M%S")),
        EventTime::DateTime {
            local, tzid: None, ..
        } => format!("DTSTART:{}", local.format("%Y%m%dT%H%M%S")),
        EventTime::DateTime { instant, .. } => {
            format!("DTSTART:{}", instant.format("%Y%m%dT%H%M%SZ"))
        }
    }
}

fn occurrence_time(template: &EventTime, instant: DateTime<Utc>) -> Result<EventTime, String> {
    Ok(match template {
        EventTime::Date(_) => EventTime::Date(instant.date_naive()),
        EventTime::DateTime {
            tzid: None, zone, ..
        } => {
            let local = instant.naive_utc();
            EventTime::DateTime {
                local,
                tzid: None,
                zone: zone.clone(),
                instant: resolve_local(zone, local)?,
            }
        }
        EventTime::DateTime {
            tzid: Some(id),
            zone: Zone::Custom(custom),
            ..
        } => {
            let local = instant.naive_utc();
            EventTime::DateTime {
                local,
                tzid: Some(id.clone()),
                zone: Zone::Custom(custom.clone()),
                instant: custom.resolve_local(local)?,
            }
        }
        EventTime::DateTime {
            tzid: Some(id),
            zone: Zone::Iana(tz),
            ..
        } => EventTime::DateTime {
            local: instant.with_timezone(tz).naive_local(),
            tzid: Some(id.clone()),
            zone: Zone::Iana(*tz),
            instant,
        },
    })
}

pub fn shifted_end(event: &Event, start: &EventTime) -> EventTime {
    match (start, &event.end) {
        (EventTime::Date(date), EventTime::Date(original_end)) => {
            let EventTime::Date(original_start) = &event.start else {
                unreachable!("validated matching date kinds")
            };
            EventTime::Date(*date + Duration::days((*original_end - *original_start).num_days()))
        }
        _ => display_time(
            &event.end,
            start.instant() + (event.end.instant() - event.start.instant()),
        )
        .expect("validated event timezone"),
    }
}

fn display_time(template: &EventTime, instant: DateTime<Utc>) -> Result<EventTime, String> {
    match template {
        EventTime::Date(_) => Ok(EventTime::Date(instant.date_naive())),
        EventTime::DateTime { tzid, zone, .. } => {
            let local = match zone {
                Zone::Iana(tz) => instant.with_timezone(tz).naive_local(),
                Zone::Custom(custom) => custom.local_at(instant)?,
            };
            Ok(EventTime::DateTime {
                local,
                tzid: tzid.clone(),
                zone: zone.clone(),
                instant,
            })
        }
    }
}

pub fn diagnostics_for(error: String, path: std::path::PathBuf) -> Diagnostic {
    Diagnostic {
        code: "malformed_calendar_item",
        message: error,
        path: Some(path),
    }
}

pub fn create_ics(uid: &str, event: &CreateEvent) -> Result<String, String> {
    let title = event.title.trim();
    if title.is_empty() {
        return Err("event title must not be empty".into());
    }
    validate_create_times(&event.start, &event.end)?;
    let mut lines = vec![
        "BEGIN:VCALENDAR".into(),
        "VERSION:2.0".into(),
        "PRODID:-//Itsy Calendar//Calendar Engine 0.1//EN".into(),
        "CALSCALE:GREGORIAN".into(),
        "BEGIN:VEVENT".into(),
        format!("UID:{uid}"),
        format!("DTSTAMP:{}", Utc::now().format("%Y%m%dT%H%M%SZ")),
        format!("DTSTART{}", create_time(&event.start)?),
        format!("DTEND{}", create_time(&event.end)?),
        format!("SUMMARY:{}", escape_text(title)),
    ];
    if !event.location.trim().is_empty() {
        lines.push(format!("LOCATION:{}", escape_text(event.location.trim())));
    }
    if let Some(url) = event
        .url
        .as_deref()
        .map(str::trim)
        .filter(|v| !v.is_empty())
    {
        lines.push(format!("URL:{url}"));
    }
    if !event.notes.trim().is_empty() {
        lines.push(format!("DESCRIPTION:{}", escape_text(event.notes.trim())));
    }
    if let Some(recurrence) = &event.recurrence {
        if recurrence.interval == 0 {
            return Err("recurrence interval must be at least 1".into());
        }
        let mut rule = format!(
            "FREQ={};INTERVAL={}",
            recurrence.frequency.as_ical(),
            recurrence.interval
        );
        if let Some(until) = &recurrence.until {
            let formatted = match &event.start {
                CalendarValue::Date { .. } => NaiveDate::parse_from_str(until, "%Y-%m-%d")
                    .map_err(|error| format!("invalid recurrence until date: {error}"))?
                    .format("%Y%m%d")
                    .to_string(),
                CalendarValue::DateTime { tzid: None, .. } => DateTime::parse_from_rfc3339(until)
                    .map_err(|error| format!("invalid recurrence until: {error}"))?
                    .naive_local()
                    .format("%Y%m%dT%H%M%S")
                    .to_string(),
                CalendarValue::DateTime { .. } => DateTime::parse_from_rfc3339(until)
                    .map_err(|error| format!("invalid recurrence until: {error}"))?
                    .with_timezone(&Utc)
                    .format("%Y%m%dT%H%M%SZ")
                    .to_string(),
            };
            write!(rule, ";UNTIL={formatted}").expect("writing to String");
        }
        lines.push(format!("RRULE:{rule}"));
    }
    if let Some(minutes) = event.alarm_minutes_before {
        lines.extend([
            "BEGIN:VALARM".into(),
            "ACTION:DISPLAY".into(),
            format!("TRIGGER:-PT{minutes}M"),
            format!("DESCRIPTION:{}", escape_text(title)),
            "END:VALARM".into(),
        ]);
    }
    lines.extend(["END:VEVENT".into(), "END:VCALENDAR".into()]);
    Ok(lines.join("\r\n") + "\r\n")
}

fn create_time(value: &CalendarValue) -> Result<String, String> {
    match value {
        CalendarValue::Date { value } => {
            let date = NaiveDate::parse_from_str(value, "%Y-%m-%d")
                .map_err(|e| format!("invalid date: {e}"))?;
            Ok(format!(";VALUE=DATE:{}", date.format("%Y%m%d")))
        }
        CalendarValue::DateTime { value, tzid } => {
            let parsed = DateTime::parse_from_rfc3339(value)
                .map_err(|e| format!("date-time must be RFC 3339: {e}"))?;
            if tzid.as_deref() == Some("UTC") {
                Ok(format!(
                    ":{}",
                    parsed.with_timezone(&Utc).format("%Y%m%dT%H%M%SZ")
                ))
            } else if let Some(id) = tzid {
                let timezone = Tz::from_str(id).map_err(|_| format!("unsupported TZID: {id}"))?;
                let selector = overlap_selector(
                    timezone,
                    parsed.naive_local(),
                    parsed.offset().local_minus_utc(),
                );
                Ok(format!(
                    ";TZID={id}{selector}:{}",
                    parsed.naive_local().format("%Y%m%dT%H%M%S")
                ))
            } else {
                Ok(format!(":{}", parsed.naive_local().format("%Y%m%dT%H%M%S")))
            }
        }
    }
}

fn overlap_selector(timezone: Tz, local: NaiveDateTime, offset: i32) -> String {
    if matches!(
        timezone.from_local_datetime(&local),
        LocalResult::Ambiguous(_, _)
    ) {
        format!(";X-ITSY-UTC-OFFSET={offset}")
    } else {
        String::new()
    }
}

fn validate_create_times(start: &CalendarValue, end: &CalendarValue) -> Result<(), String> {
    match (start, end) {
        (CalendarValue::Date { value: a }, CalendarValue::Date { value: b }) => {
            let a = NaiveDate::parse_from_str(a, "%Y-%m-%d").map_err(|e| e.to_string())?;
            let b = NaiveDate::parse_from_str(b, "%Y-%m-%d").map_err(|e| e.to_string())?;
            if b <= a {
                return Err("event end must be after start".into());
            }
        }
        (
            CalendarValue::DateTime {
                value: a,
                tzid: start_tzid,
            },
            CalendarValue::DateTime {
                value: b,
                tzid: end_tzid,
            },
        ) => {
            if start_tzid != end_tzid {
                return Err("event start and end TZIDs must match".into());
            }
            let a = DateTime::parse_from_rfc3339(a).map_err(|e| e.to_string())?;
            let b = DateTime::parse_from_rfc3339(b).map_err(|e| e.to_string())?;
            if let Some(tzid) = start_tzid {
                validate_named_time(&a, tzid)?;
                validate_named_time(&b, tzid)?;
            }
            let ordered = if start_tzid.is_none() {
                b.naive_local() > a.naive_local()
            } else {
                b > a
            };
            if !ordered {
                return Err("event end must be after start".into());
            }
        }
        _ => return Err("event start and end kinds must match".into()),
    }
    Ok(())
}

fn validate_named_time(value: &DateTime<chrono::FixedOffset>, tzid: &str) -> Result<(), String> {
    let timezone = Tz::from_str(tzid).map_err(|_| format!("unsupported TZID: {tzid}"))?;
    let supplied_instant = value.with_timezone(&Utc);
    let valid = match timezone.from_local_datetime(&value.naive_local()) {
        LocalResult::Single(candidate) => candidate.with_timezone(&Utc) == supplied_instant,
        LocalResult::Ambiguous(first, second) => {
            first.with_timezone(&Utc) == supplied_instant
                || second.with_timezone(&Utc) == supplied_instant
        }
        LocalResult::None => {
            return Err(format!(
                "date-time {} does not exist in {tzid}",
                value.naive_local()
            ));
        }
    };
    if valid {
        Ok(())
    } else {
        Err(format!(
            "date-time offset is inconsistent with TZID {tzid}: {value}"
        ))
    }
}

fn escape_text(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace(';', "\\;")
        .replace(',', "\\,")
        .replace('\n', "\\n")
}

pub fn add_exdate(input: &str, uid: &str, recurrence_id: &str) -> Result<String, String> {
    let item = parse(input)?;
    let master = item
        .events
        .iter()
        .find(|event| event.uid == uid && event.recurrence_id.is_none())
        .ok_or("recurring master not found")?;
    if master.rrule.is_none() && master.rdates.is_empty() {
        return Err("item is not recurring".into());
    }
    let recurrence = parse_wire_recurrence(recurrence_id, &master.start)?;
    let property = format_exdate(&recurrence, &master.start)?;
    insert_in_master(input, uid, &format!("EXDATE{property}"))
}

pub fn truncate_future(input: &str, uid: &str, recurrence_id: &str) -> Result<String, String> {
    let item = parse(input)?;
    let master = item
        .events
        .iter()
        .find(|event| event.uid == uid && event.recurrence_id.is_none())
        .ok_or("recurring master not found")?;
    let rule = master.rrule.as_deref().ok_or("item is not recurring")?;
    if !master.rdates.is_empty() {
        return Err("this-and-future is unsafe for series containing RDATE".into());
    }
    if rule.split(';').any(|part| part.starts_with("COUNT=")) {
        return Err("this-and-future is unsafe for COUNT recurrences".into());
    }
    if item.events.iter().any(|event| {
        event.uid == uid
            && event.recurrence_id.as_ref().is_some_and(|id| {
                id.instant()
                    >= parse_wire_recurrence(recurrence_id, &master.start)
                        .map_or(DateTime::<Utc>::MAX_UTC, |v| v.instant())
            })
    }) {
        return Err("this-and-future is unsafe when later detached overrides exist".into());
    }
    let recurrence = parse_wire_recurrence(recurrence_id, &master.start)?;
    let until = match recurrence {
        EventTime::Date(date) => {
            format!("UNTIL={}", (date - Duration::days(1)).format("%Y%m%d"))
        }
        EventTime::DateTime { instant, .. } => format!(
            "UNTIL={}",
            (instant - Duration::seconds(1)).format("%Y%m%dT%H%M%SZ")
        ),
    };
    let mut parts: Vec<String> = rule
        .split(';')
        .filter(|part| !part.starts_with("UNTIL="))
        .map(str::to_owned)
        .collect();
    parts.push(until);
    let new_rule = parts.join(";");
    replace_master_property(input, uid, "RRULE", &format!("RRULE:{new_rule}"))
}

pub fn delete_occurrence(input: &str, uid: &str, recurrence_id: &str) -> Result<String, String> {
    let item = parse(input)?;
    let master = item
        .events
        .iter()
        .find(|event| event.uid == uid && event.recurrence_id.is_none())
        .ok_or("recurring master not found")?;
    let wanted = parse_wire_recurrence(recurrence_id, &master.start)?.recurrence_key();
    let without_override = remove_matching_override(input, uid, wanted)?;
    add_exdate(&without_override, uid, recurrence_id)
}

fn remove_matching_override(input: &str, uid: &str, wanted: i64) -> Result<String, String> {
    let upper = input.to_ascii_uppercase();
    let custom_zones = parse_custom_zones(&unfold(input)?)?;
    let mut cursor = 0;
    while let Some(relative) = upper[cursor..].find("BEGIN:VEVENT") {
        let begin = cursor + relative;
        let end = upper[begin..]
            .find("END:VEVENT")
            .map(|v| begin + v + "END:VEVENT".len())
            .ok_or("unterminated VEVENT")?;
        let component = &input[begin..end];
        let lines = unfold(component)?;
        if text_property(&lines, "UID").as_deref() == Some(uid)
            && property(&lines, "RECURRENCE-ID")
                .and_then(|line| parse_time(line, &custom_zones, local_timezone()).ok())
                .is_some_and(|value| value.recurrence_key() == wanted)
        {
            let mut after = end;
            if input[after..].starts_with("\r\n") {
                after += 2;
            } else if input[after..].starts_with('\n') {
                after += 1;
            }
            return Ok(format!("{}{}", &input[..begin], &input[after..]));
        }
        cursor = end;
    }
    Ok(input.to_owned())
}

fn parse_wire_recurrence(value: &str, template: &EventTime) -> Result<EventTime, String> {
    match template {
        EventTime::Date(_) => NaiveDate::parse_from_str(value, "%Y-%m-%d")
            .map(EventTime::Date)
            .map_err(|e| e.to_string()),
        EventTime::DateTime { tzid, .. } => {
            let parsed = DateTime::parse_from_rfc3339(value)
                .map_err(|e| format!("recurrenceId must be RFC 3339: {e}"))?;
            display_time(template, parsed.with_timezone(&Utc)).map(|mut result| {
                if let EventTime::DateTime { tzid: id, .. } = &mut result {
                    id.clone_from(tzid);
                }
                result
            })
        }
    }
}

fn format_exdate(value: &EventTime, template: &EventTime) -> Result<String, String> {
    match (value, template) {
        (EventTime::Date(date), EventTime::Date(_)) => {
            Ok(format!(";VALUE=DATE:{}", date.format("%Y%m%d")))
        }
        (
            EventTime::DateTime { local, .. },
            EventTime::DateTime {
                tzid: Some(id),
                zone: Zone::Custom(_),
                ..
            },
        ) => Ok(format!(";TZID={id}:{}", local.format("%Y%m%dT%H%M%S"))),
        (EventTime::DateTime { instant, .. }, EventTime::DateTime { tzid: Some(id), .. })
            if id != "UTC" =>
        {
            let tz = Tz::from_str(id).map_err(|_| format!("unsupported TZID: {id}"))?;
            let zoned = instant.with_timezone(&tz);
            let selector = overlap_selector(
                tz,
                zoned.naive_local(),
                zoned.offset().fix().local_minus_utc(),
            );
            Ok(format!(
                ";TZID={id}{selector}:{}",
                zoned.format("%Y%m%dT%H%M%S")
            ))
        }
        (EventTime::DateTime { instant, .. }, _) => {
            Ok(format!(":{}", instant.format("%Y%m%dT%H%M%SZ")))
        }
        _ => Err("recurrenceId kind does not match DTSTART".into()),
    }
}

fn insert_in_master(input: &str, uid: &str, line: &str) -> Result<String, String> {
    edit_master(input, uid, |component| {
        let position = component.rfind("END:VEVENT").ok_or("unterminated VEVENT")?;
        Ok(format!(
            "{}{}\r\n{}",
            &component[..position],
            line,
            &component[position..]
        ))
    })
}

fn replace_master_property(
    input: &str,
    uid: &str,
    name: &str,
    replacement: &str,
) -> Result<String, String> {
    edit_master(input, uid, |component| {
        let normalized = component.replace("\r\n", "\n");
        let mut found = false;
        let lines: Vec<_> = normalized
            .lines()
            .map(|line| {
                if !found && property_name(line).eq_ignore_ascii_case(name) {
                    found = true;
                    replacement.to_owned()
                } else {
                    line.to_owned()
                }
            })
            .collect();
        if !found {
            return Err(format!("master missing {name}"));
        }
        Ok(lines.join("\r\n") + "\r\n")
    })
}

fn edit_master(
    input: &str,
    uid: &str,
    edit: impl FnOnce(&str) -> Result<String, String>,
) -> Result<String, String> {
    let upper = input.to_ascii_uppercase();
    let mut cursor = 0;
    while let Some(relative) = upper[cursor..].find("BEGIN:VEVENT") {
        let begin = cursor + relative;
        let end = upper[begin..]
            .find("END:VEVENT")
            .map(|v| begin + v + "END:VEVENT".len())
            .ok_or("unterminated VEVENT")?;
        let component = &input[begin..end];
        let lines = unfold(component)?;
        if text_property(&lines, "UID").as_deref() == Some(uid)
            && property(&lines, "RECURRENCE-ID").is_none()
        {
            return Ok(format!(
                "{}{}{}",
                &input[..begin],
                edit(component)?,
                &input[end..]
            ));
        }
        cursor = end;
    }
    Err("recurring master not found".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{CreateRecurrence, Frequency};

    #[test]
    fn timezone_environment_accepts_only_iana_names() {
        assert_eq!(
            iana_timezone_from_env("Europe/London"),
            Some("Europe/London")
        );
        assert_eq!(
            iana_timezone_from_env(":Asia/Kolkata"),
            Some("Asia/Kolkata")
        );
        assert_eq!(iana_timezone_from_env("GMT0BST,M3.5.0/1,M10.5.0"), None);
    }

    #[test]
    fn named_timezone_crosses_dst() {
        let item = parse(include_str!("../fixtures/dst.ics")).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-03-20T00:00:00Z".parse().unwrap(),
            "2026-04-11T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let hours: Vec<_> = starts.iter().map(|v| v.instant().hour()).collect();
        assert_eq!(hours, [9, 9, 8, 8]);
    }

    #[test]
    fn custom_vtimezone_crosses_dst() {
        let item = parse(include_str!("../fixtures/custom-vtimezone.ics")).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-03-20T00:00:00Z".parse().unwrap(),
            "2026-04-11T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let hours: Vec<_> = starts.iter().map(|value| value.instant().hour()).collect();
        assert_eq!(hours, [9, 9, 8, 8]);
        assert_eq!(
            starts[2].wire(),
            CalendarValue::DateTime {
                value: "2026-04-03T09:00:00+01:00".into(),
                tzid: Some("X-ITSY-LONDON".into())
            }
        );
    }

    #[test]
    fn fixed_custom_vtimezone_remains_effective_after_initial_transition() {
        let source = "BEGIN:VCALENDAR\nBEGIN:VTIMEZONE\nTZID:X-FIXED\nBEGIN:STANDARD\nDTSTART:19700101T000000\nTZOFFSETFROM:+0530\nTZOFFSETTO:+0530\nEND:STANDARD\nEND:VTIMEZONE\nBEGIN:VEVENT\nUID:fixed\nDTSTART;TZID=X-FIXED:20260818T090000\nDTEND;TZID=X-FIXED:20260818T100000\nEND:VEVENT\nEND:VCALENDAR\n";
        let item = parse(source).unwrap();
        assert_eq!(
            item.events[0].start.instant().to_rfc3339(),
            "2026-08-18T03:30:00+00:00"
        );
    }

    #[test]
    fn nonexistent_custom_wall_time_is_rejected() {
        let error = parse(include_str!("../fixtures/custom-vtimezone-gap.ics")).unwrap_err();
        assert!(error.contains("does not exist"), "{error}");
    }

    #[test]
    fn ambiguous_custom_wall_time_is_rejected() {
        let source = include_str!("../fixtures/custom-vtimezone-gap.ics")
            .replace("20260329T013000", "20261025T013000")
            .replace("20260329T023000", "20261025T023000");
        let error = parse(&source).unwrap_err();
        assert!(error.contains("ambiguous"), "{error}");
    }

    use chrono::Timelike;

    #[test]
    fn malformed_event_is_rejected() {
        assert!(parse("BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n").is_err());
    }

    #[test]
    fn empty_calendar_is_a_valid_feed_but_not_a_calendar_item() {
        let source = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n";
        assert!(validate_feed(source).is_ok());
        assert!(parse(source).is_err());
    }

    #[test]
    fn utc_and_floating_values_keep_their_kind() {
        let utc = parse("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:utc\nDTSTART:20260818T090000Z\nDTEND:20260818T100000Z\nEND:VEVENT\nEND:VCALENDAR\n").unwrap();
        assert_eq!(
            utc.events[0].start.wire(),
            CalendarValue::DateTime {
                value: "2026-08-18T09:00:00Z".into(),
                tzid: Some("UTC".into())
            }
        );
        let floating = parse("BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:floating\nDTSTART:20260818T090000\nDTEND:20260818T100000\nEND:VEVENT\nEND:VCALENDAR\n").unwrap();
        assert_eq!(
            floating.events[0].start.wire(),
            CalendarValue::DateTime {
                value: "2026-08-18T09:00:00".into(),
                tzid: None
            }
        );
    }

    #[test]
    fn created_floating_recurrence_keeps_wall_clock_across_dst() {
        let event = CreateEvent {
            title: "Floating".into(),
            start: CalendarValue::DateTime {
                value: "2026-03-20T09:00:00+05:30".into(),
                tzid: None,
            },
            end: CalendarValue::DateTime {
                value: "2026-03-20T10:00:00+05:30".into(),
                tzid: None,
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: Some(CreateRecurrence {
                frequency: Frequency::Weekly,
                interval: 1,
                until: Some("2026-04-10T09:00:00+01:00".into()),
            }),
            alarm_minutes_before: None,
        };
        let source = create_ics("floating", &event).unwrap();
        assert!(source.contains("DTSTART:20260320T090000\r\n"));
        assert!(!source.contains("DTSTART:20260320T033000Z"));
        let item = parse_with_local_timezone(&source, Tz::Europe__London).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-03-20T00:00:00Z".parse().unwrap(),
            "2026-04-11T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let starts: Vec<_> = starts.into_iter().take(4).collect();
        assert_eq!(
            starts
                .iter()
                .map(EventTime::recurrence_wire)
                .collect::<Vec<_>>(),
            [
                "2026-03-20T09:00:00",
                "2026-03-27T09:00:00",
                "2026-04-03T09:00:00",
                "2026-04-10T09:00:00",
            ]
        );
        assert_eq!(
            starts
                .iter()
                .map(|value| value.instant().hour())
                .collect::<Vec<_>>(),
            [9, 9, 8, 8]
        );
    }

    #[test]
    fn created_utc_recurrence_uses_z_for_start_and_until() {
        let event = CreateEvent {
            title: "UTC".into(),
            start: CalendarValue::DateTime {
                value: "2026-08-18T09:00:00Z".into(),
                tzid: Some("UTC".into()),
            },
            end: CalendarValue::DateTime {
                value: "2026-08-18T10:00:00Z".into(),
                tzid: Some("UTC".into()),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: Some(CreateRecurrence {
                frequency: Frequency::Daily,
                interval: 1,
                until: Some("2026-08-20T09:00:00Z".into()),
            }),
            alarm_minutes_before: None,
        };
        let source = create_ics("utc", &event).unwrap();
        assert!(source.contains("DTSTART:20260818T090000Z\r\n"));
        assert!(source.contains("RRULE:FREQ=DAILY;INTERVAL=1;UNTIL=20260820T090000Z"));
        assert!(!source.contains("TZID=UTC"));
    }

    fn named_event(start: &str, end: &str) -> CreateEvent {
        CreateEvent {
            title: "London".into(),
            start: CalendarValue::DateTime {
                value: start.into(),
                tzid: Some("Europe/London".into()),
            },
            end: CalendarValue::DateTime {
                value: end.into(),
                tzid: Some("Europe/London".into()),
            },
            location: String::new(),
            url: None,
            notes: String::new(),
            recurrence: None,
            alarm_minutes_before: None,
        }
    }

    #[test]
    fn named_timezone_create_accepts_matching_winter_and_dst_offsets() {
        let winter = create_ics(
            "winter",
            &named_event("2026-01-15T09:00:00+00:00", "2026-01-15T10:00:00+00:00"),
        )
        .unwrap();
        assert!(winter.contains("DTSTART;TZID=Europe/London:20260115T090000"));
        let summer = create_ics(
            "summer",
            &named_event("2026-07-15T09:00:00+01:00", "2026-07-15T10:00:00+01:00"),
        )
        .unwrap();
        assert!(summer.contains("DTSTART;TZID=Europe/London:20260715T090000"));
    }

    #[test]
    fn named_timezone_create_rejects_gap_and_inconsistent_offset() {
        let gap = create_ics(
            "gap",
            &named_event("2026-03-29T01:30:00+00:00", "2026-03-29T03:30:00+01:00"),
        )
        .unwrap_err();
        assert!(gap.contains("does not exist"), "{gap}");
        let mismatch = create_ics(
            "mismatch",
            &named_event("2026-07-15T09:00:00+00:00", "2026-07-15T10:00:00+00:00"),
        )
        .unwrap_err();
        assert!(mismatch.contains("inconsistent"), "{mismatch}");
    }

    #[test]
    fn named_timezone_create_preserves_either_valid_ambiguous_offset() {
        for (offset, expected_utc) in [("+01:00", 0), ("+00:00", 1)] {
            let source = create_ics(
                "ambiguous",
                &named_event(
                    &format!("2026-10-25T01:30:00{offset}"),
                    "2026-10-25T02:30:00+00:00",
                ),
            )
            .unwrap();
            assert!(source.contains("DTSTART;TZID=Europe/London;X-ITSY-UTC-OFFSET="));
            let parsed = parse(&source).unwrap();
            assert_eq!(parsed.events[0].start.instant().hour(), expected_utc);
            assert_eq!(
                parsed.events[0].start.wire(),
                CalendarValue::DateTime {
                    value: if offset == "+00:00" {
                        "2026-10-25T01:30:00Z".into()
                    } else {
                        format!("2026-10-25T01:30:00{offset}")
                    },
                    tzid: Some("Europe/London".into()),
                }
            );
        }
    }

    #[test]
    fn named_timezone_overlap_recurrence_preserves_fold_and_count() {
        for (offset, first_utc_hour) in [(3600, 0), (0, 1)] {
            let source = format!(
                "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:overlap-{offset}\nDTSTART;TZID=Europe/London;X-ITSY-UTC-OFFSET={offset}:20261025T013000\nDTEND;TZID=Europe/London:20261025T023000\nRRULE:FREQ=DAILY;COUNT=3\nEND:VEVENT\nEND:VCALENDAR\n"
            );
            let item = parse(&source).unwrap();
            let starts = recurrence_starts(
                &item.events[0],
                "2026-10-25T00:00:00Z".parse().unwrap(),
                "2026-10-28T00:00:00Z".parse().unwrap(),
            )
            .unwrap();
            assert_eq!(starts.len(), 3);
            assert_eq!(starts[0].instant().hour(), first_utc_hour);
            assert_eq!(
                starts
                    .iter()
                    .map(|start| match start {
                        EventTime::DateTime { local, .. } => local.to_string(),
                        EventTime::Date(_) => unreachable!(),
                    })
                    .collect::<Vec<_>>(),
                [
                    "2026-10-25 01:30:00",
                    "2026-10-26 01:30:00",
                    "2026-10-27 01:30:00",
                ]
            );
        }
    }

    #[test]
    fn deleting_selected_overlap_occurrence_preserves_exdate_fold() {
        let source = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:overlap-delete\nDTSTART;TZID=Europe/London;X-ITSY-UTC-OFFSET=0:20261025T013000\nDTEND;TZID=Europe/London:20261025T023000\nRRULE:FREQ=DAILY;COUNT=3\nEND:VEVENT\nEND:VCALENDAR\n";
        let updated =
            delete_occurrence(source, "overlap-delete", "2026-10-25T01:30:00+00:00").unwrap();
        assert!(updated.contains("EXDATE;TZID=Europe/London;X-ITSY-UTC-OFFSET=0:20261025T013000"));
        let item = parse(&updated).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-10-25T00:00:00Z".parse().unwrap(),
            "2026-10-28T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(starts.len(), 2);
        assert_eq!(starts[0].recurrence_wire(), "2026-10-26T01:30:00Z");
    }

    #[test]
    fn created_all_day_recurrence_uses_date_until() {
        let event = CreateEvent {
            title: "All day".into(),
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
        let source = create_ics("all-day", &event).unwrap();
        assert!(source.contains("DTSTART;VALUE=DATE:20260818\r\n"));
        assert!(source.contains("RRULE:FREQ=DAILY;INTERVAL=1;UNTIL=20260820"));
    }

    #[test]
    fn all_day_duration_is_calendar_days_across_spring_dst() {
        let item = parse_with_local_timezone(
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:all-day-dst\nDTSTART;VALUE=DATE:20260328\nDTEND;VALUE=DATE:20260330\nEND:VEVENT\nEND:VCALENDAR\n",
            Tz::Europe__London,
        )
        .unwrap();
        let occurrence_start = EventTime::Date(NaiveDate::from_ymd_opt(2026, 3, 29).unwrap());
        assert_eq!(
            shifted_end(&item.events[0], &occurrence_start),
            EventTime::Date(NaiveDate::from_ymd_opt(2026, 3, 31).unwrap())
        );
    }

    #[test]
    fn exdate_edit_preserves_unknown_data() {
        let source = include_str!("../fixtures/unknown.ics");
        let output = add_exdate(source, "unknown@example", "2026-08-25T09:00:00+01:00").unwrap();
        assert!(output.contains("X-ITSY-UNKNOWN:keep-me"));
        assert!(output.contains("BEGIN:VJOURNAL"));
        assert!(output.contains("EXDATE;TZID=Europe/London:20260825T090000"));
    }

    #[test]
    fn all_day_future_delete_uses_date_until() {
        let source = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:days\nDTSTART;VALUE=DATE:20260818\nDTEND;VALUE=DATE:20260819\nRRULE:FREQ=DAILY\nEND:VEVENT\nEND:VCALENDAR\n";
        let output = truncate_future(source, "days", "2026-08-21").unwrap();
        assert!(output.contains("RRULE:FREQ=DAILY;UNTIL=20260820"));
    }

    #[test]
    fn rdate_unions_deduplicates_and_applies_exdate() {
        let item = parse(include_str!("../fixtures/rdate.ics")).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-08-01T00:00:00Z".parse().unwrap(),
            "2026-09-01T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        assert_eq!(starts.len(), 2);
        assert_eq!(starts[0].recurrence_wire(), "2026-08-04T09:00:00+01:00");
        assert_eq!(starts[1].recurrence_wire(), "2026-08-20T14:00:00+01:00");
    }

    #[test]
    fn custom_vtimezone_rdate_resolves_each_wall_time() {
        let item = parse(include_str!("../fixtures/custom-vtimezone-rdate.ics")).unwrap();
        let starts = recurrence_starts(
            &item.events[0],
            "2026-03-01T00:00:00Z".parse().unwrap(),
            "2026-05-01T00:00:00Z".parse().unwrap(),
        )
        .unwrap();
        let hours: Vec<_> = starts.iter().map(|value| value.instant().hour()).collect();
        assert_eq!(hours, [9, 8]);
    }
}
