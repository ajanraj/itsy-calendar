# Itsycal 0.15.12 behavior reference

This is the parity target for the Omarchy plugin. It is pinned to Itsycal `0.15.12`, commit [`8d7676d`](https://github.com/sfsam/Itsycal/tree/8d7676d2269a37c926ecf79a5095944559beeea3), not to an evolving `main` branch. The official [product page](https://www.mowglii.com/itsycal/), [help](https://www.mowglii.com/itsycal/help), [menu-bar customization guide](https://www.mowglii.com/itsycal/menubar), [date/time pattern guide](https://www.mowglii.com/itsycal/datetime), and [version history](https://www.mowglii.com/itsycal/versionhistory) are normative for user-visible intent; the pinned source below resolves exact behavior.

## Exact first-run defaults

Defaults are registered in [`AppDelegate.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AppDelegate.m#L24-L57). An absent Objective-C preference reads as zero, `false`, or `nil`.

| Preference | Default |
|---|---|
| Pinned | Off |
| Week numbers | Off |
| Highlighted weekday columns | None |
| Agenda horizon | 7 days |
| First weekday | Current locale/calendar first weekday, clamped to Sunday–Saturday |
| Month and weekday in menu icon | Both off |
| Event dots / colored dots | On / on |
| Theme | System |
| Hide icon | Off |
| Event locations / empty agenda days | Off / off |
| Current-month outline | On |
| Hourly sound / meeting indicator | Off / off |
| Meeting button after meeting ends | Off |
| Event detail on hover | Off |
| Calendar rows | 6 (an absent value is clamped to six) |
| Menu icon | Solid dynamic day-of-month icon |
| Text size | Small (11 pt in the macOS implementation) |
| Clock pattern / baseline offset | No custom pattern / zero |
| Global shortcut | Unset |
| Tracked calendars | None; stored calendar identifiers are the only source of selection |
| Check for updates | On, every 345,600 seconds (four days); unattended installation off |
| Launch at login | Off unless already present in the system login-item list |

On first launch Itsycal immediately requests full EventKit calendar access; denial does not raise a launch alert ([`EventCenter.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventCenter.m#L50-L76)).

## Clock label and popup

- Left-clicking the status item toggles the popup. Right-clicking opens a compact menu containing Settings, Date & Time, and Quit ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L513-L575)). If the popup is already on another display, clicking the item on a new display moves it there instead of closing it ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L824-L935)).
- Four icon types are available: solid or outline day-of-month icons, calendar outline, and no icon. The first two update daily. Optional month and weekday labels precede the clock. A custom Unicode/LDML-style pattern may contain literal text and seconds; an empty pattern plus no icon hides the status item ([official guide](https://www.mowglii.com/itsycal/menubar), [`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L660-L744)).
- The popup is a non-activating, keyable menu-level panel that follows the active Space. It is centered under the clicked status item and constrained to ten pixels from the screen's right edge ([`ItsycalWindow.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ItsycalWindow.m#L37-L59), [`ItsycalWindow.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ItsycalWindow.m#L118-L143)). It closes on Escape or loss of key focus unless pinned; pinning keeps it open ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L959-L991)). Opening focuses the calendar, not the agenda.
- Layout, top to bottom: month grid; action row with New Event at left and Pin, external Calendar, and Options at right; then the agenda ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L74-L123)). The agenda is a full-width transparent scrolling table with sticky day headers and a height capped by the current screen ([`AgendaViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AgendaViewController.m#L62-L147)).

## Calendar grid and navigation

- The grid is Gregorian and locale-aware. Its header has the month/year at upper left and Previous, Today, Next at upper right; below are weekday headings, an optional week-number column, seven day columns, and a bottom resize handle ([`MoCalendar.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/MoCalendar.m#L58-L120)). The handle selects 6–10 continuous rows, so the panel can show roughly one to two months rather than separate month cards.
- Selected dates, today, days outside the nominal month, an optional current-month outline, configurable highlighted weekday columns, ISO week numbers, and event dots are distinct states. Dots can be off, monochrome, or calendar-colored and are capped at three per day. Hovering a day with events shows its event tooltip; days without events have none ([`TooltipViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/TooltipViewController.m#L14-L23)).
- Mouse: click selects; double-click opens New Event for that day; horizontal swipe changes month; dragging the handle changes row count. Clicking a visible out-of-month day selects it without forcing the nominal month to change ([`MoCalendar.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/MoCalendar.m#L492-L627)).
- Keyboard behavior is defined by the pinned source: plain `h/l` move the selection by a day and `j/k` by a week; Shift-H/L change month and Shift-J/K change year. Plain Left/Right change month and Up/Down change year, while their Shift variants move the selection by a day/week. Control-J/K changes the visible row count; Space returns to today; `#` shows date information. Plain `w` toggles week numbers and `.` toggles locations. Command-N/O/J open New Event/External Calendar/join the first active meeting; Command-comma opens Settings, Command-Shift-T opens Go to Date, and Command-Option-R refreshes. `p` toggles pinning. Vim-style numeric repeat counts are accepted up to 999 and expire after three seconds ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L85-L106), [`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L207-L237), [`MoCalendar.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/MoCalendar.m#L419-L490), [`MoCalendar.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/MoCalendar.m#L632-L653)).
- A local day change resets immediately to today. Otherwise, the chosen date survives closing and reopening for ten minutes; after 600 hidden seconds it resets to today ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1339-L1354)).

## Calendars, events, and agenda

- The calendar picker enumerates EventKit calendars grouped and sorted by source then title. A missing source title is shown as `???`; a calendar with no color is omitted. Selection is persisted by stable calendar identifier, and unavailable stored identifiers are ignored. There is no first-run auto-selection ([`EventCenter.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventCenter.m#L195-L237)). Read-only calendars may be tracked and displayed; only writable calendars are creation targets and expose Delete.
- Fetch results are not deduplicated. Declined events are omitted. Multi-day events are expanded into one display record per covered date. All-day and spanning events sort before timed events; all-day ties sort by calendar title and timed ties by start time ([`EventCenter.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventCenter.m#L285-L356)).
- Agenda choices are none, 1–7, 14, or 31 days. Day groups are Today, Tomorrow, or localized dates. By default days without events disappear; the option to show them adds a dim date and dash. Past events earlier today are dimmed. Rows show one title line, up to two location lines when enabled, all-day/tentative/pending state, and calendar color.
- Clicking an agenda row opens a transient detail popover; double-clicking opens the external calendar on that agenda day. Hover highlights every grid day covered by the event and may open details under the hidden preference. Right-click offers Open in Calendar, Copy, and—only if writable—Delete ([`AgendaViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AgendaViewController.m#L181-L299)).
- Details include title, interval, location, first recurrence rule, attendees, organizer, status, notes, and URL when present. A missing attendee name falls back to email, then `***`. Copy uses local-time text. There is no event-editing UI: official parity is display, create, and delete, but **not edit** ([official product page](https://www.mowglii.com/itsycal/)).

### Creation and deletion

- The form contains title, writable calendar, location/video-call text, URL, notes, all-day, start/end, recurrence, recurrence end, and one alert. Save remains disabled until the trimmed title is nonempty ([`EventViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventViewController.m#L42-L204)).
- A new event on today starts at the next whole hour; another selected day starts at 08:00. It is timed by default. Duration comes from Apple Calendar's default-event-duration preference, falling back to 60 minutes. Fields are empty, recurrence is None with Never end, and alert is None unless the selected calendar's first default alarm exactly matches a supported option ([`EventViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventViewController.m#L311-L355), [`EventViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventViewController.m#L427-L546)). EventKit's default writable calendar is selected if it appears in the list.
- Recurrence choices are none, daily, weekly, every two weeks, monthly, and yearly, ending never or on a date. Timed events are saved in local time; all-day events have no assigned time zone. Title, location, URL, and notes are trimmed; blank notes are omitted and an invalid URL is silently omitted. Existing default alarms are removed and at most one chosen alarm is written ([`EventViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventViewController.m#L559-L648)).
- Deleting a writable non-recurring event asks for confirmation. A recurring instance offers This Event Only or All Future Events; it does not offer deleting the entire past series. Save/delete failures are modal errors ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1047-L1103)).
- Itsycal only writes calendar alarms through EventKit. macOS/Apple Calendar owns alarm scheduling and notification delivery; this is separate from Itsycal's hourly sound.

### Time zones and data edge cases

- The visible calendar tracks the system's autoupdating calendar and local time zone; clock, locale, time-zone, day-change, and wake notifications trigger the appropriate refresh ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1434-L1486)). Agenda detail and copied timestamps render in local time. There is no time-zone picker.
- Itsycal delegates imported all-day, floating-time, recurrence, malformed-file, and sync normalization to EventKit. It compensates for macOS all-day end-date representation when displaying/copying, but defines no portable floating-time model itself.
- Missing color causes a calendar to be skipped; duplicate events remain duplicated; invalid created URLs are dropped; missing source and attendee names use the fallbacks above. Unknown recurrence frequencies fall back to a generic recurrence mark. No general malformed-calendar error UI exists.

## Meetings

- Meeting-link discovery searches location, then event URL, then notes, taking the first recognized link. It recognizes Zoom/ZoomGov, Microsoft Teams, Amazon Chime, Google Meet/Hangouts, Webex, GoToMeeting, RingCentral, BigBlueButton, Jitsi, Collocall, Senfcall, FaceTime, Workplace, YouCanBookMe Zoom, and VK Calls. Zoom, Teams, and Chime use native URI schemes when a handler is installed ([`EventCenter.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventCenter.m#L388-L462)).
- A recognized timed event gets a Join button. It is visible but disabled until exactly 15 minutes 30 seconds before start, then enabled through the event end; the hidden indefinite preference keeps it enabled afterward. All-day events never become joinable. Command-J invokes the first enabled meeting in agenda order and emits the system beep if none exists ([`AgendaViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AgendaViewController.m#L586-L650)).
- The optional status-label meeting indicator is independently active from 15 minutes 30 seconds before start until end and is not extended by the indefinite-button preference ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1246-L1263)).

## Hourly sound

When enabled, Itsycal plays at exactly minute 0, second 0. It uses the bundled sound unless `~/Library/Application Support/com.mowglii.ItsycalApp/beep.mp3` exists, in which case that file replaces it. Playback volume is capped at 0.12 relative to current system output volume. A present but undecodable custom file has no explicit fallback ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1266-L1337)).

## Deep links and external calendar

- `itsycal://date/now` and `itsycal://date/YYYY-MM-DD` select a date and show the popup if hidden. Only the first incoming URL is considered; the host must be `date` and there must be exactly one path component. Invalid input is silently ignored. If already visible, the date changes without closing the popup ([`AppDelegate.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AppDelegate.m#L139-L160), [`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L1007-L1019)).
- The external-calendar button opens the selected day in the default `.ics` editor. BusyCal and Fantastical use their URL schemes; otherwise Itsycal drives Apple Calendar and preserves its last-used view. Agenda double-click instead requests a day view. A missing Apple Calendar app raises a critical alert ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L313-L373), [`AgendaViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/AgendaViewController.m#L309-L330)).

## Settings, lifecycle, and failure states

- General settings: launch at login, update checks/manual update, hourly sound, first weekday, global shortcut, tracked calendars, and agenda horizon. Appearance: icon type, month/weekday labels, date/time pattern, icon hiding, three text sizes, system/light/dark theme, highlighted columns, dots/colors, locations, empty agenda days, and week numbers. About is the third settings tab. The settings window is a separate titled/closable panel and animates tab-size changes over 0.2 seconds ([`PrefsVC.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/PrefsVC.m#L15-L150)).
- The full Options menu is About, Check for Updates, Go to Date, Settings, Date & Time, Help, and Quit ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L375-L412)). Sparkle checks automatically every four days but cannot install unattended updates ([`Info.plist`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/Info.plist#L60-L69)). Launch at login adds/removes the native login item.
- Loading is deliberately blank: EventKit arrays begin empty, fetch asynchronously, and there is no spinner, skeleton, or loading label ([`EventCenter.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/EventCenter.m#L50-L60)). No tracked calendars, no events, or a zero-day horizon produces no agenda message; the agenda simply collapses. Optional empty-day rows are the only explicit empty state.
- Denied calendar access is silent at launch. General Settings then explains the denial and disables calendar/horizon controls; New Event shows a modal denial error, and no writable calendar shows a separate modal error ([`PrefsGeneralVC.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/PrefsGeneralVC.m#L259-L280), [`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L240-L286)). There is no offline, sync-progress, sync-conflict, or EventKit parse-error state.

## Accessibility and hidden preferences

- The status item has an explicit accessibility title containing “Itsycal,” the date, and rendered clock text. Action icons have tooltips and keyboard equivalents, native Cocoa controls inherit platform semantics, and keyboard calendar navigation is complete ([`ViewController.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/ViewController.m#L660-L711)). Agenda rows intentionally refuse first-responder/selectable focus. The source defines no explicit accessible names or roles for custom day cells, dots, meeting indicator, resize handle, or icon picker.
- Hidden/default keys are centralized in [`Itsycal.m`](https://github.com/sfsam/Itsycal/blob/8d7676d2269a37c926ecf79a5095944559beeea3/Itsycal/Itsycal.m#L11-L34): meeting indicator; allow running outside `/Applications`; clock format; baseline offset (clamped to -2…2); keep meeting buttons active indefinitely; suppress current-month outline; show empty agenda days; show event detail on hover; and macOS 26 menu icons. An additional `DoNotCheckLoginItemStatus` key hides the login-item control. All are false/absent by default except settings also exposed in the normal UI.

## macOS mechanism → required parity outcome

| macOS mechanism | User-visible outcome required on Omarchy |
|---|---|
| `NSStatusItem` + non-activating `NSPanel` | Clock label replaces the default bar clock; left-click toggles a focusable popup, pin prevents focus-loss dismissal, and the popup positions on the clicked monitor. |
| EventKit | Enumerate/select calendars, honor read-only status, query instances, preserve recurrence/all-day semantics, create/delete events, obtain default calendar/duration/alarm, and react to store changes. |
| Apple Calendar notifications | Deliver the single alarm written by Itsycal; Itsycal itself does not own calendar-alert delivery on macOS. |
| `NSCalendar`/locale/time-zone notifications | Locale-correct Gregorian labels plus immediate refresh after locale, time-zone, clock, day, and wake changes. |
| Launch Services + Apple Events | Open the selected event/day in the user's calendar application, with agenda double-click requesting day view. |
| Login items | Optional automatic start after login. |
| Sparkle | Automatic update checks, visible manual check, no unattended install. |
| URL scheme registration | External automation can select/show `now` or an ISO date. |
| AppKit accessibility/system colors | Screen-reader name for the clock, keyboard-complete navigation, discoverable controls, usable focus, themes, and three text sizes. |

## Linux/Omarchy resolution ledger

The source cannot supply Linux policy. The project has already settled the following substitutions:

- A colorless calendar gets a stable theme-derived fallback and remains usable.
- Creation requires an explicitly selected writable Creation Calendar; it is disabled when that choice is unavailable.
- Floating timestamps follow the current system timezone; timed events render in the system timezone while preserving their original `TZID`; all-day values remain date-only.
- Alert identity and short missed-alert recovery are persistent and occurrence-aware. An Omarchy notification click opens that occurrence in Itsy Calendar; Join remains in its details. If notification delivery is unavailable, the alert remains pending until its 15-minute recovery window expires.
- External Calendar is an optional URL template or executable-plus-argument-vector contract. It is hidden when unset.
- IPC always provides exact date-selection automation. `itsycal://` registration is an opt-in setup action.
- Only one popup exists. An unpinned popup follows the invoked monitor; a pinned popup stays on its monitor.
- Custom QML controls receive explicit accessible names, roles, states, focus order, and announcements instead of copying gaps in the AppKit implementation.
- An undecodable custom hourly sound is silent, matching Itsycal; diagnostics record the playback failure.
- Omarchy Shell startup supplies launch-at-login behavior, so the macOS login-item control does not appear.

The remaining Linux substitutions are settled as follows:

- macOS Command shortcuts become `Ctrl` shortcuts inside the panel; `Super` remains reserved for desktop/global bindings.
- Quit becomes **Disable Itsy Calendar…**. After confirmation, it transactionally restores the stock clock and disables the plugin without deleting settings or Calendar Store data.
- A non-mutating update check runs every four days and is also available manually. An available update is indicated in the UI; installation opens Omarchy's reviewed plugin-update flow and never installs unattended. The plugin version pins its compatible Calendar Engine release.
- Calendar Sync leaves local data visible. Failures add a compact **Sync failed · Details · Retry** banner; only a user-triggered sync shows progress, and success adds no persistent status.

No source/ADR-unresolved product decisions remain.
