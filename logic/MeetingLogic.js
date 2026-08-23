.pragma library

var PROVIDERS = [
  /zoommtg:\/\/[^\s<]+/i,
  /https?:\/\/[^\s<]*(?:zoom\.us|zoomgov\.com)\/(?:j|s|w|my)\/[^\s<]+/i,
  /msteams:\/\/[^\s<]+/i,
  /https?:\/\/teams\.microsoft\.com\/l\/meetup-join\/[^\s<]+/i,
  /chime:\/\/[^\s<]+/i,
  /https?:\/\/chime\.aws\/[^\s<]+/i,
  /https?:\/\/(?:meet\.google\.com|hangouts\.google\.com)\/[^\s<]+/i,
  /https?:\/\/[^\s<]*webex\.com\/[^\s<]+/i,
  /facetime:\/\/[^\s<]+/i,
  /https?:\/\/facetime\.apple\.com\/join[^\s<]*/i,
  /https:\/\/(?:bigbluebutton|bbb)\.[^\s<]+/i,
  /https?:\/\/[^\s<]*(?:gotomeeting\.com\/join|ringcentral\.com\/j|bigbluebutton\.org\/gl|meet\.jit\.si\/|indigo\.collocall\.de|public\.senfcall\.de|workplace\.com\/meet|youcanbook\.me\/zoom\/|vk\.com\/call\/)[^\s<]*/i
]

function firstMatch(text) {
  var value = String(text || "")
  for (var i = 0; i < PROVIDERS.length; i++) {
    var match = PROVIDERS[i].exec(value)
    if (match) return match[0].replace(/[),.;]+$/, "")
  }
  return ""
}

function meetingLink(occurrence) {
  if (!occurrence) return ""
  return firstMatch(occurrence.location) || firstMatch(occurrence.url) || firstMatch(occurrence.notes)
}

function joinState(occurrence, now, indefinite) {
  var link = meetingLink(occurrence)
  if (!link || !occurrence || !occurrence.start || occurrence.start.kind === "date") return { link: link, visible: false, enabled: false }
  var start = new Date(occurrence.start.value), end = new Date(occurrence.end.value)
  var instant = now instanceof Date ? now : new Date(now)
  if (isNaN(start.getTime()) || isNaN(end.getTime()) || isNaN(instant.getTime())) return { link: link, visible: false, enabled: false }
  var enabled = instant >= new Date(start.getTime() - 930000) && (indefinite || instant <= end)
  return { link: link, visible: enabled, enabled: enabled }
}

function firstJoinable(occurrences, now, indefinite) {
  var items = Array.isArray(occurrences) ? occurrences : []
  for (var i = 0; i < items.length; i++) {
    var state = joinState(items[i], now, indefinite)
    if (state.enabled) return state.link
  }
  return ""
}

// Mirrors the three HTTPS-to-app transformations in pinned Itsycal. The
// caller decides whether the corresponding Linux scheme handler exists.
function nativeHandoff(link) {
  var source = String(link || "")
  var nativeUrl = "", scheme = ""
  if (/^https:\/\/[^\s<]*(?:zoom\.us|zoomgov\.com)\/(?:j|s|w|my)\//i.test(source)) {
    scheme = "zoommtg"
    nativeUrl = source.replace(/^https:\/\//i, "zoommtg://").replace(/\?/g, "&")
      .replace(/\/(?:j|s|w)\//i, "/join?confno=")
  } else if (/^https:\/\/teams\.microsoft\.com\/l\/meetup-join\//i.test(source)) {
    scheme = "msteams"
    nativeUrl = source.replace(/^https:\/\//i, "msteams://")
  } else if (/^https:\/\/chime\.aws\//i.test(source)) {
    scheme = "chime"
    nativeUrl = source.replace(/^https:\/\/chime\.aws\//i, "chime://meeting?pin=")
  }
  return scheme ? { scheme: scheme, nativeUrl: nativeUrl } : null
}

function handoffTarget(link, handlerAvailable) {
  var source = String(link || "")
  if (/^(?:zoommtg|msteams|chime):\/\//i.test(source)) return source
  var handoff = nativeHandoff(source)
  return handoff && handlerAvailable === true ? handoff.nativeUrl : source
}

function handlerAvailable(exitCode, desktopEntry) {
  return Number(exitCode) === 0 && String(desktopEntry || "").trim() !== ""
}

if (typeof module !== "undefined") module.exports = {
  firstMatch: firstMatch,
  meetingLink: meetingLink,
  joinState: joinState,
  firstJoinable: firstJoinable,
  nativeHandoff: nativeHandoff,
  handoffTarget: handoffTarget,
  handlerAvailable: handlerAvailable
}
