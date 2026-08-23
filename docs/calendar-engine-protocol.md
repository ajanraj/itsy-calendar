# Calendar Engine protocol

The Calendar Engine is a short-lived executable. It reads exactly one JSON
request from standard input, writes exactly one JSON response to standard
output, logs only to standard error, and exits nonzero when the response is an
error. QML treats every identifier and calendar value as opaque.

## Envelope

Every request contains `"protocol": 1` and one of the operations `doctor`,
`snapshot`, or `apply`.

Success:

```json
{"protocol":1,"ok":true,"data":{}}
```

Failure:

```json
{"protocol":1,"ok":false,"error":{"code":"invalid_request","message":"Human-readable detail","retryable":false}}
```

Unknown fields are ignored. A missing or unsupported required field is an
error. Paths are absolute filesystem paths; no operation invokes a shell or a
sync command.

## `doctor`

Request:

```json
{"protocol":1,"op":"doctor","storeRoots":["/home/me/.local/share/vdirsyncer/calendars"]}
```

The result contains engine/version capabilities, discovered calendars, and
isolated diagnostics. Calendar identifiers are stable for a canonical vdir
path. A calendar is writable only when the engine can safely create and
atomically replace files inside it.

```json
{"engineVersion":"0.1.0","localTimezone":"Europe/London","capabilities":{"create":true,"delete":true,"deleteOccurrence":true,"deleteFuture":true,"detachedOverrides":true,"vtimezone":true},"calendars":[{"calendarId":"opaque","path":"/absolute/vdir","name":"Personal","writable":true,"color":"#7aa2f7"}],"diagnostics":[]}
```

A calendar containing `.itsy-calendar-read-only` reports `writable: false`
even when its directory remains writable for an external sync tool.

## `snapshot`

Request ranges are inclusive at `start`, exclusive at `end`, and expressed as
RFC 3339 instants. `calendarIds` is optional; absent means every discovered
calendar.

```json
{"protocol":1,"op":"snapshot","storeRoots":["/absolute/root"],"calendarIds":["opaque"],"range":{"start":"2026-08-01T00:00:00Z","end":"2026-10-01T00:00:00Z"}}
```

The result repeats `localTimezone` and `calendars`, then returns occurrence
records plus diagnostics. `localTimezone` is a validated IANA identifier used
for new local-time events; inability to detect it is an explicit engine error.
Malformed Calendar Items are excluded individually and reported without
blocking valid items.

```json
{"localTimezone":"Europe/London","calendars":[],"occurrences":[{"calendarId":"opaque","itemId":"opaque","uid":"opaque","recurrenceId":null,"title":"Planning","start":{"kind":"date-time","value":"2026-08-18T09:00:00+01:00","tzid":"Europe/London"},"end":{"kind":"date-time","value":"2026-08-18T10:00:00+01:00","tzid":"Europe/London"},"location":"","url":null,"notes":"","status":"confirmed","attendees":[],"organizer":null,"recurrence":null,"alarms":[],"sourceWritable":true}],"diagnostics":[]}
```

`kind` is `date` or `date-time`. Date values are ISO dates and never acquire a
timezone. Floating date-times have a null `tzid`; UTC date-times use `"UTC"`;
other timed values preserve their original `TZID`. The UI renders every timed
value in the system timezone while preserving this distinction on creation.

## `apply`

Create request:

```json
{"protocol":1,"op":"apply","storeRoots":["/absolute/root"],"mutation":{"type":"create","calendarId":"opaque","event":{"title":"Planning","start":{"kind":"date-time","value":"2026-08-18T09:00:00+01:00","tzid":"Europe/London"},"end":{"kind":"date-time","value":"2026-08-18T10:00:00+01:00","tzid":"Europe/London"},"location":"","url":null,"notes":"","recurrence":{"frequency":"weekly","interval":1,"until":null},"alarmMinutesBefore":15}}}
```

Delete request:

```json
{"protocol":1,"op":"apply","storeRoots":["/absolute/root"],"mutation":{"type":"delete","calendarId":"opaque","itemId":"opaque","uid":"opaque","recurrenceId":"2026-08-18T09:00:00+01:00","scope":"occurrence"}}
```

Delete scope is `occurrence` or `future`. A non-recurring item uses
`occurrence`. Unsafe or unsupported recurrence changes fail without mutation.
Writes use a same-directory temporary file, validation, and atomic rename.
Existing Calendar Items retain unknown properties and components unless the
requested mutation necessarily changes them.

The success result is a receipt:

```json
{"mutation":"create","calendarId":"opaque","itemId":"opaque","uid":"opaque"}
```
