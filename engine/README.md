# Itsy Calendar Engine

One-shot JSON calendar boundary documented in `../docs/calendar-engine-protocol.md`.

Doctor and snapshot results expose the detected IANA zone as `localTimezone`. On occurrence
values, `tzid: "UTC"` is canonical UTC while `tzid: null` is floating wall time.
Named-timezone creation validates the submitted offset against its TZID. For a DST overlap, the
engine records the selected offset in an `X-ITSY-UTC-OFFSET` parameter so snapshots round-trip the
chosen occurrence; nonexistent wall times and mismatched offsets are rejected before writing.

Calendar parsing uses calcard for structural validation and explicit typed validation at the
protocol boundary. Recurrence expansion uses `rrule`; inline `VTIMEZONE` definitions are resolved
from `STANDARD`/`DAYLIGHT` `DTSTART`, `TZOFFSETFROM`, `TZOFFSETTO`, `RRULE`, and `RDATE` transitions.
Ambiguous and nonexistent local timestamps are rejected instead of guessed.

Safety limits are intentional: recurrence expansion is capped at 20,000 occurrences per Calendar
Item and timezone transition expansion at 10,000 transitions per observance. Multiple `RRULE`
properties and deprecated VEVENT `EXRULE` are diagnosed rather than partially interpreted. Future
deletion rejects `COUNT` series and series with affected detached overrides. These cases never
mutate the source. `RDATE` date and date-time values are supported; `RDATE` periods are diagnosed.
