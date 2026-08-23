# Acceptance contract

The source of truth for detailed behavior is
[`reference/itsycal-0.15.12.md`](reference/itsycal-0.15.12.md). A release is
acceptable only when the following outcomes are demonstrated on Omarchy 4.

## Installation and recovery

- Marketplace-valid manifest; no reserved ID and no `clonedFrom` metadata.
- Explicit setup replaces exactly one stock clock without losing its position
  or settings and binds the existing clock shortcut to Itsy Calendar.
- Disable and uninstall restore only state still owned by setup. Ambiguous or
  user-edited state is left untouched with a useful diagnostic.
- Engine downloads are architecture-specific, version-pinned, and verified
  before execution. No executable is downloaded silently.

## Calendar correctness

- A malformed Calendar Item cannot hide valid items from the same store.
- Date-only, floating, UTC, named-timezone, DST-boundary, recurring, excluded,
  and detached occurrences are correct over an inclusive/exclusive range.
- Creation is limited to the chosen writable Creation Calendar.
- First startup creates and selects one writable Personal calendar without
  replacing or untracking existing stores.
- Calendar management creates additional writable local calendars, rejects
  duplicate or invalid names, and imports only HTTPS or webcal subscriptions.
- URL feeds containing multiple event UIDs produce distinct Calendar Items;
  refresh validates the complete download before replacing cached data.
- Delete supports non-recurring, one recurring occurrence, and this-and-future
  without corrupting unrelated or unknown ICS data.
- Engine capabilities describe tested behavior rather than desired behavior.

## User experience

- The bar clock and popup cover every non-localization behavior in the pinned
  reference: clock formatting, 6–10 calendar rows, navigation, agenda, event
  details, create/delete, meeting joins, pinning, settings, hourly sound,
  update checks, and date automation.
- One resident service owns polling, alerts, sound, IPC, and engine work across
  every monitor. Only one popup exists; pinning fixes its monitor.
- Keyboard behavior is complete, with macOS Command shortcuts mapped to Ctrl.
  Because that mapping collides with Itsycal's Control-J row command, Ctrl+J
  keeps Join and Ctrl+Shift+J adds a row; Ctrl+K removes one.
- Native controls follow Omarchy's process-wide system/light/dark theme. The
  plugin does not mutate the shell-wide palette to simulate a local override.
- Optional local calendar email identities resolve the current attendee's
  participation state. With no identities configured, the plugin does not
  guess from ambiguous ICS attendee data.
- Calendar alerts deduplicate across restarts and apply the agreed 15-minute
  missed-alert window. Clicking one selects its occurrence in the panel.
- Sync failures preserve local data and add only the compact actionable banner.
- Custom controls expose useful names, roles, states, and keyboard focus.

## Verification

- Rust formatting, type checks, strict linting, and all tests pass.
- Shell scripts pass syntax checks, ShellCheck, and hermetic mutation tests.
- The manifest passes `omarchy plugin validate`.
- QML entry points pass the strongest available static/runtime validation.
- Release workflows cover x86_64 and aarch64 Linux artifacts and checksums.
