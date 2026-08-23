import QtQuick
import QtTest
import "../../logic/MeetingLogic.js" as MeetingLogic

TestCase {
  name: "MeetingLogic"

  function test_sourcePrecedence() {
    var occurrence = {
      location: "Room · https://meet.google.com/location-first",
      url: "https://teams.microsoft.com/url-second",
      notes: "https://zoom.us/j/notes-third"
    }
    compare(MeetingLogic.meetingLink(occurrence), "https://meet.google.com/location-first")
  }

  function test_joinWindowStartsAtFifteenMinutesThirtySeconds() {
    var occurrence = {
      location: "https://zoom.us/j/123",
      start: { kind: "date-time", value: "2026-08-18T10:00:00Z" },
      end: { kind: "date-time", value: "2026-08-18T11:00:00Z" }
    }
    verify(!MeetingLogic.joinState(occurrence, new Date("2026-08-18T09:44:29Z"), false).enabled)
    verify(MeetingLogic.joinState(occurrence, new Date("2026-08-18T09:44:30Z"), false).enabled)
    verify(MeetingLogic.joinState(occurrence, new Date("2026-08-18T11:00:00Z"), false).enabled)
    verify(!MeetingLogic.joinState(occurrence, new Date("2026-08-18T11:00:01Z"), false).enabled)
    verify(MeetingLogic.joinState(occurrence, new Date("2026-08-18T11:00:01Z"), true).enabled)
  }

  function test_futureMeetingDoesNotExposeAnInertQuickJoinAction() {
    var occurrence = {
      location: "https://meet.google.com/example",
      start: { kind: "date-time", value: "2026-08-18T10:00:00Z" },
      end: { kind: "date-time", value: "2026-08-18T11:00:00Z" }
    }
    var state = MeetingLogic.joinState(occurrence, new Date("2026-08-18T09:00:00Z"), false)
    verify(!state.visible)
    verify(!state.enabled)
  }

  function test_allDayNeverJoinable() {
    var occurrence = {
      notes: "https://meet.google.com/example",
      start: { kind: "date", value: "2026-08-18" },
      end: { kind: "date", value: "2026-08-19" }
    }
    verify(!MeetingLogic.joinState(occurrence, new Date(), true).enabled)
  }

  function test_additionalProviders() {
    verify(MeetingLogic.firstMatch("Join https://meet.jit.si/team-room") !== "")
    verify(MeetingLogic.firstMatch("Join https://agency.zoomgov.com/j/123") !== "")
    verify(MeetingLogic.firstMatch("Call facetime://person@example.com") !== "")
  }

  function test_nativeAndPinnedProviderLinks() {
    compare(MeetingLogic.firstMatch("zoommtg://zoom.us/join?confno=1"), "zoommtg://zoom.us/join?confno=1")
    compare(MeetingLogic.firstMatch("msteams://teams.microsoft.com/l/meetup-join/abc"), "msteams://teams.microsoft.com/l/meetup-join/abc")
    compare(MeetingLogic.firstMatch("chime://meeting/abc"), "chime://meeting/abc")
    compare(MeetingLogic.firstMatch("https://facetime.apple.com/join#abc"), "https://facetime.apple.com/join#abc")
    compare(MeetingLogic.firstMatch("https://vk.com/call/join/abc"), "https://vk.com/call/join/abc")
    compare(MeetingLogic.firstMatch("https://vk.com/calls/legacy"), "")
    compare(MeetingLogic.firstMatch("https://bbb.example.org/rooms/abc"), "https://bbb.example.org/rooms/abc")
    compare(MeetingLogic.firstMatch("http://bbb.example.org/rooms/abc"), "")
  }

  function test_handlerAwareNativeHandoff() {
    var zoom = "https://agency.zoom.us/j/123?pwd=abc"
    compare(MeetingLogic.nativeHandoff(zoom).scheme, "zoommtg")
    compare(MeetingLogic.nativeHandoff(zoom).nativeUrl, "zoommtg://agency.zoom.us/join?confno=123&pwd=abc")
    compare(MeetingLogic.handoffTarget(zoom, false), zoom)
    compare(MeetingLogic.handoffTarget(zoom, true), "zoommtg://agency.zoom.us/join?confno=123&pwd=abc")
    var teams = "https://teams.microsoft.com/l/meetup-join/abc?context=x"
    compare(MeetingLogic.handoffTarget(teams, true), "msteams://teams.microsoft.com/l/meetup-join/abc?context=x")
    var chime = "https://chime.aws/1234567890"
    compare(MeetingLogic.handoffTarget(chime, true), "chime://meeting?pin=1234567890")
    compare(MeetingLogic.handoffTarget("zoommtg://zoom.us/join?confno=1", false), "zoommtg://zoom.us/join?confno=1")
    compare(MeetingLogic.nativeHandoff("https://meet.google.com/abc-defg-hij"), null)
    verify(MeetingLogic.handlerAvailable(0, "zoom.desktop\n"))
    verify(!MeetingLogic.handlerAvailable(0, ""))
    verify(!MeetingLogic.handlerAvailable(1, "zoom.desktop"))
  }

  function test_httpLinksAreRecognizedButNeverNativeConverted() {
    var zoom = "http://agency.zoom.us/j/123"
    var teams = "http://teams.microsoft.com/l/meetup-join/abc"
    var chime = "http://chime.aws/1234567890"
    compare(MeetingLogic.firstMatch(zoom), zoom)
    compare(MeetingLogic.firstMatch(teams), teams)
    compare(MeetingLogic.firstMatch(chime), chime)
    compare(MeetingLogic.nativeHandoff(zoom), null)
    compare(MeetingLogic.nativeHandoff(teams), null)
    compare(MeetingLogic.nativeHandoff(chime), null)
    compare(MeetingLogic.handoffTarget(zoom, true), zoom)
  }
}
