# Runtime contract

## Paths

XDG defaults are used only when their environment variables are absent.

| Purpose | Path |
|---|---|
| Calendar Engine | `$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine` |
| Managed Calendar Store | `$XDG_DATA_HOME/itsy-calendar/calendars` |
| Setup journal | `$XDG_STATE_HOME/itsy-calendar/setup.json` |
| Runtime state | `$XDG_STATE_HOME/itsy-calendar/runtime.json` |
| Installed setup helper | `~/.config/omarchy/plugins/io.github.ajanraj.itsy-calendar/setup` |

User-facing settings live inline on the bar entry in Omarchy's `shell.json`.
The setup journal and runtime state are separate because disabling or repairing
system integration must not erase alert history or user preferences.

The managed store always contains the idempotently created Personal calendar.
Additional local calendars and URL subscriptions also live there. A URL source
is kept in a mode-`0600` metadata file inside its read-only calendar directory;
it is never written to the shell configuration or runtime diagnostics.

`myCalendarEmails` is an optional normalized list used only to match the local
user against ICS `ATTENDEE` addresses. An empty list disables current-user
participation inference. Theme colors come from Omarchy's global palette;
there is no per-plugin theme mutation.

## Runtime state

```json
{
  "version": 1,
  "deliveredAlerts": [
    {"key": "opaque calendar/item/occurrence/trigger tuple", "deliveredAt": "2026-08-18T09:00:00Z"}
  ],
  "update": {"checkedAt": "2026-08-18T09:00:00Z", "availableVersion": null}
}
```

The service writes this file atomically and retains at most 30 days or 2,048
delivered-alert entries, whichever is smaller. Malformed runtime state resets
only this cache and emits a diagnostic.

## Structured commands

Calendar Sync and External Calendar settings each contain an executable plus
an argument array. Placeholders are substituted inside individual arguments;
the result is executed directly and never passed to a shell.

## Setup calls from the UI

- `disable`: restore the stock clock and disable the plugin, retaining data.
- `doctor`: report integration and engine health without mutation.
- `check-update`: perform a non-mutating remote check and emit one protocol-1
  JSON envelope whose data is `{current, latest, available}`.
- `install-engine`: download and verify the engine pinned by this plugin. The
  UI must obtain explicit confirmation before invoking it.
