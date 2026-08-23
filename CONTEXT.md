# Itsy Calendar

Itsy Calendar is an Omarchy clock replacement that brings Itsycal's user-visible calendar experience to Linux while remaining native to Omarchy's interaction model.

## Language

**Clock Replacement**:
The calendar-aware bar item that occupies the stock clock's place without replacing the Omarchy bar itself.
_Avoid_: Bar replacement, custom bar

**Functional Parity**:
The complete set of non-localization capabilities in the Reference Snapshot, adapted to Omarchy rather than reproduced as a literal visual or technical clone. The initial interface is English-only.
_Avoid_: Full parity, pixel-perfect clone, source port

**Reference Snapshot**:
Itsycal 0.15.12 at upstream commit `8d7676d`, the latest release when implementation planning began. Later Itsycal changes do not enter scope automatically.
_Avoid_: Upstream latest, rolling parity

**Calendar Store**:
The local collection of per-calendar vdirs containing the calendar records Itsy Calendar reads and writes.
_Avoid_: Account, provider, remote calendar

**Managed Calendar**:
A calendar owned by Itsy Calendar, either a writable local calendar or a read-only URL Calendar.
_Avoid_: Built-in calendar, internal calendar

**URL Calendar**:
A read-only Managed Calendar whose records come from one HTTPS or webcal subscription.
_Avoid_: Synced calendar, web calendar

**Tracked Calendar**:
A calendar selected for display, Calendar Alerts, and meeting activity. Calendars in the Calendar Store need not be tracked.
_Avoid_: Enabled calendar, active calendar

**Creation Calendar**:
The explicitly chosen writable calendar that receives new Calendar Items by default.
_Avoid_: Default calendar, selected calendar

**Calendar Item**:
One stored calendar record representing either a single event or an event series.
_Avoid_: File, ICS object

**Occurrence**:
One dated instance of an event, whether standalone or produced by an event series.
_Avoid_: Event instance, recurrence

**Floating Time**:
A calendar date and time without a timezone, interpreted in the user's current system timezone.
_Avoid_: Local time, timezone-less time

**Calendar Sync**:
The external process that moves changes between the Calendar Store and authenticated remote calendar providers, normally vdirsyncer. URL Calendar refresh is distinct from Calendar Sync.
_Avoid_: Account integration, built-in sync

**Calendar Alert**:
A reminder attached to an event and delivered locally at its scheduled time.
_Avoid_: Alarm, notification rule

**Missed Alert**:
A Calendar Alert that became due while Itsy Calendar was unavailable. It is delivered after recovery only when at most 15 minutes late and its event has not ended.
_Avoid_: Late notification, stale alert

**Pinned Calendar**:
An open calendar panel that remains visible across focus and application changes and stays on its current monitor until unpinned.
_Avoid_: Persistent window, always-on-top mode

**Calendar Provider**:
A remote calendar service whose authenticated records reach Itsy Calendar through Calendar Sync. Provider identity does not change Itsy Calendar's behavior.
_Avoid_: Backend, account type

**External Calendar**:
A user-configured application command or web URL that opens a broader calendar view, optionally focused on a chosen date.
_Avoid_: Default calendar, system calendar

**Platform Equivalent**:
An Omarchy or Linux interaction that preserves an Itsycal user outcome when the original macOS mechanism does not exist.
_Avoid_: Workaround, emulation
