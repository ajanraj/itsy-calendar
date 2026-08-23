import QtQuick
import QtTest
import "../../logic/CalendarLogic.js" as CalendarLogic

TestCase {
  name: "CalendarLogic"

  function test_strictDateParsing() {
    verify(CalendarLogic.parseDateKey("2024-02-29") !== null)
    compare(CalendarLogic.parseDateKey("2023-02-29"), null)
    compare(CalendarLogic.parseDateKey("2026-8-18"), null)
    compare(CalendarLogic.parseDateKey("2026-08-18-more"), null)
  }

  function test_continuousGridRowsAndWeekStart() {
    var grid = CalendarLogic.continuousGrid(2026, 7, 10, 1, "2026-08-18", "2026-08-19")
    compare(grid.length, 70)
    compare(grid[0].date.getDay(), 1)
    verify(grid.some(function(day) { return day.selected }))
    verify(grid.some(function(day) { return day.today }))
  }

  function test_isoWeekBoundary() {
    compare(CalendarLogic.isoWeek(new Date(2021, 0, 1, 12)), 53)
    compare(CalendarLogic.isoWeek(new Date(2021, 0, 4, 12)), 1)
  }

  function test_allDayEndIsExclusive() {
    var occurrence = { start: { kind: "date", value: "2026-08-18" }, end: { kind: "date", value: "2026-08-20" } }
    verify(CalendarLogic.occurrenceCoversDate(occurrence, "2026-08-18"))
    verify(CalendarLogic.occurrenceCoversDate(occurrence, "2026-08-19"))
    verify(!CalendarLogic.occurrenceCoversDate(occurrence, "2026-08-20"))
  }

  function test_agendaHorizonAndEmptyDays() {
    var occurrence = { title: "Plan", start: { kind: "date-time", value: "2026-08-19T09:00:00+01:00" }, end: { kind: "date-time", value: "2026-08-19T10:00:00+01:00" } }
    compare(CalendarLogic.agendaDays([occurrence], "2026-08-18", 3, false).length, 1)
    compare(CalendarLogic.agendaDays([occurrence], "2026-08-18", 3, true).length, 3)
  }

  function test_spanningEventsSortBeforeTimedEvents() {
    var timed = { calendarId: "b", title: "Timed", start: { kind: "date-time", value: "2026-08-18T08:00:00+01:00" }, end: { kind: "date-time", value: "2026-08-18T09:00:00+01:00" } }
    var spanning = { calendarId: "a", title: "Spanning", start: { kind: "date-time", value: "2026-08-17T20:00:00+01:00" }, end: { kind: "date-time", value: "2026-08-19T08:00:00+01:00" } }
    var groups = CalendarLogic.agendaDays([timed, spanning], "2026-08-18", 1, false, [{calendarId:"a",name:"A"},{calendarId:"b",name:"B"}])
    compare(groups[0].occurrences[0].title, "Spanning")
  }

  function test_creationDefaultsRollAcrossBoundaries() {
    var day = CalendarLogic.creationDefaults("2026-08-18", new Date(2026, 7, 18, 23, 42))
    compare(day.start, "2026-08-19 00:00")
    compare(day.end, "2026-08-19 01:00")
    var year = CalendarLogic.creationDefaults("2026-12-31", new Date(2026, 11, 31, 23, 59))
    compare(year.start, "2027-01-01 00:00")
    compare(year.end, "2027-01-01 01:00")
    var future = CalendarLogic.creationDefaults("2027-03-01", new Date(2026, 11, 31, 23, 59))
    compare(future.start, "2027-03-01 08:00")
    compare(future.end, "2027-03-01 09:00")
  }

  function test_genericLinkDetection() {
    compare(CalendarLogic.firstLink("Room https://example.com/a)."), "https://example.com/a")
    compare(CalendarLogic.firstLink("No link"), "")
  }

  function test_externalUrlTemplate() {
    compare(CalendarLogic.externalUrl("https://calendar.example/day/{date}?id={itemId}", {date:"2026-08-18",itemId:"a b"}), "https://calendar.example/day/2026-08-18?id=a%20b")
    compare(CalendarLogic.externalUrl("file:///tmp/{date}", {date:"2026-08-18"}), "")
    compare(CalendarLogic.externalUrl("javascript:alert(1)", {}), "")
  }

  function test_shortcutValidationAndNormalization() {
    compare(CalendarLogic.normalizeShortcut("super+ctrl+alt+d"), "SUPER + CTRL + ALT + D")
    compare(CalendarLogic.normalizeShortcut("CTRL + F12"), "CTRL + F12")
    compare(CalendarLogic.normalizeShortcut("D"), "")
    compare(CalendarLogic.normalizeShortcut("CTRL + D + X"), "")
  }

  function test_emptyClockAndNoIconHidesStatusItem() {
    verify(CalendarLogic.isStatusHidden("none", ""))
    verify(!CalendarLogic.isStatusHidden("solid", ""))
    verify(!CalendarLogic.isStatusHidden("none", "HH:mm"))
  }

  function test_keyboardRowAdjustmentClampsAndRepeats() {
    compare(CalendarLogic.adjustRows(6, 1, 3), 9)
    compare(CalendarLogic.adjustRows(9, 1, 4), 10)
    compare(CalendarLogic.adjustRows(7, -1, 8), 6)
  }

  function test_participationRequiresConfiguredIdentity() {
    var occurrence = { attendees: [
      { email: "other@example.com", status: "declined" },
      { email: "ME@Example.com", status: "needs_action" }
    ] }
    compare(CalendarLogic.participationState(occurrence, []), "")
    compare(CalendarLogic.participationState(occurrence, ["me@example.com"]), "pending")
    compare(CalendarLogic.participationState(occurrence, " me@example.com, ME@example.com, bad "), "pending")
    compare(JSON.stringify(CalendarLogic.normalizeEmailList(" A@Example.com, a@example.com, invalid ")), '["a@example.com"]')
  }

  function test_declinedParticipationIsExactUserOnly() {
    var occurrence = { attendees: [{email:"me@example.com",status:"declined"},{email:"other@example.com",status:"accepted"}] }
    compare(CalendarLogic.participationState(occurrence, ["me@example.com"]), "declined")
    compare(CalendarLogic.participationState(occurrence, ["other@example.com"]), "accepted")
    compare(CalendarLogic.participatingOccurrences([occurrence], []).length, 1)
    compare(CalendarLogic.participatingOccurrences([occurrence], ["me@example.com"]).length, 0)
    compare(CalendarLogic.participatingOccurrences([occurrence], ["other@example.com"]).length, 1)
  }

  function test_explicitOpeningDateWinsHiddenReset() {
    compare(CalendarLogic.openingDate("2026-08-18", 1000, 700001, "2026-10-04", "2026-07-01"), "2026-10-04")
    compare(CalendarLogic.openingDate("2026-08-18", 1000, 700001, "", "2026-07-01"), "2026-08-18")
    compare(CalendarLogic.openingDate("2026-08-18", 1000, 2000, "", "2026-07-01"), "2026-07-01")
  }

  function test_monthNavigationSelectionSemantics() {
    var today = new Date(2026, 7, 18, 12)
    compare(CalendarLogic.monthNavigationTarget(2026, 6, 1, today), "2026-08-18")
    compare(CalendarLogic.monthNavigationTarget(2026, 7, 1, today), "2026-09-01")
    compare(CalendarLogic.monthNavigationTarget(2026, 7, 12, today), "2027-08-01")
  }

  function test_flattenedAgendaKeepsStickySectionsAndEmptyDays() {
    var event = {title:"Plan"}
    var rows = CalendarLogic.flattenAgenda([{key:"2026-08-18",occurrences:[event]},{key:"2026-08-19",occurrences:[]}])
    compare(rows.length, 2)
    compare(rows[0].section, "2026-08-18")
    compare(rows[0].occurrence.title, "Plan")
    compare(rows[1].section, "2026-08-19")
    compare(rows[1].occurrence, null)
  }

  function test_timedOccurrencesUseMidnightDayBoundaries() {
    var morning = {
      start: {kind:"date-time", value:"2026-08-24T09:30:00+01:00"},
      end: {kind:"date-time", value:"2026-08-24T10:30:00+01:00"}
    }
    verify(!CalendarLogic.occurrenceCoversDate(morning, "2026-08-23"))
    verify(CalendarLogic.occurrenceCoversDate(morning, "2026-08-24"))
  }

  function test_creationCalendarMustStillBeWritable() {
    var calendars = [{calendarId:"work",writable:true},{calendarId:"holidays",writable:false}]
    verify(CalendarLogic.isWritableCalendar(calendars, "work"))
    verify(!CalendarLogic.isWritableCalendar(calendars, "holidays"))
    verify(!CalendarLogic.isWritableCalendar(calendars, "missing"))
  }

  function test_engineTimezoneTrustBoundary() {
    compare(CalendarLogic.engineTimezone("Europe/London"), "Europe/London")
    compare(CalendarLogic.engineTimezone("CET"), "CET")
    compare(CalendarLogic.engineTimezone(""), "")
    compare(CalendarLogic.engineTimezone(42), "")
    compare(CalendarLogic.retainedTimezone("Europe/London", "America/New_York"), "America/New_York")
    compare(CalendarLogic.retainedTimezone("Europe/London", ""), "Europe/London")
    compare(CalendarLogic.retainedTimezone("", null), "")
  }

  function test_recurrenceUntilPreservesValueKind() {
    compare(CalendarLogic.recurrenceUntil("2026-09-30", true, "2026-09-30T23:59:00+01:00"), "2026-09-30")
    compare(CalendarLogic.recurrenceUntil("2026-09-30", false, "2026-09-30T23:59:00+01:00"), "2026-09-30T23:59:00+01:00")
    compare(CalendarLogic.recurrenceUntil("", true, ""), null)
    compare(CalendarLogic.recurrenceUntil("2026-02-30", true, ""), undefined)
  }

  function test_recurrenceSummaryIsHumanReadable() {
    compare(
      CalendarLogic.recurrenceSummary({rule:"FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH;UNTIL=20260930T225959Z"}),
      "Every 2 weeks · Tue, Thu · until 30 Sep 2026"
    )
    compare(CalendarLogic.recurrenceSummary({rule:"FREQ=DAILY"}), "Daily")
    compare(CalendarLogic.recurrenceSummary(null), "")
  }

  function test_statusSummaryUsesReadableWords() {
    compare(CalendarLogic.statusSummary("needs-action"), "Needs action")
    compare(CalendarLogic.statusSummary("CONFIRMED"), "Confirmed")
    compare(CalendarLogic.statusSummary(""), "")
  }

  function test_timedCreateUsesLocalIanaTimezone() {
    var value = CalendarLogic.localDateTimeValue("2026-08-19 09:30", "Europe/London")
    compare(value.kind, "date-time")
    compare(value.tzid, "Europe/London")
    verify(/^2026-08-19T09:30:00[+-]\d{2}:\d{2}$/.test(value.value))
    compare(CalendarLogic.localDateTimeValue("2026-08-19 09:30", ""), null)
    compare(CalendarLogic.localDateTimeValue("2026-08-19 24:00", "Europe/London"), null)
  }

  function test_localComponentRoundTripRejectsNormalization() {
    verify(CalendarLogic.sameLocalComponents(new Date(2026, 7, 19, 9, 30), 2026, 7, 19, 9, 30))
    verify(!CalendarLogic.sameLocalComponents(new Date(2026, 1, 30, 9, 30), 2026, 1, 30, 9, 30))
    // In Europe/London this wall time is normalized across the spring gap.
    var gap = new Date(2026, 2, 29, 1, 30)
    verify(!CalendarLogic.sameLocalComponents(gap, 2026, 2, 29, 1, 30))
    compare(CalendarLogic.localDateTimeValue("2026-03-29 01:30", "Europe/London"), null)
  }
}
