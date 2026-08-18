.pragma library

var PROVIDERS = [
  /zoommtg:\/\/[^\s<]+/i,
  /https?:\/\/[^\s<]*(?:zoom\.us|zoom\.com|zoomgov\.com)\/[^\s<]+/i,
  /msteams:\/\/[^\s<]+/i,
  /https?:\/\/(?:teams\.microsoft\.com|teams\.live\.com)\/[^\s<]+/i,
  /chime:\/\/[^\s<]+/i,
  /https?:\/\/chime\.aws\/[^\s<]+/i,
  /https?:\/\/(?:meet\.google\.com|hangouts\.google\.com)\/[^\s<]+/i,
  /https?:\/\/[^\s<]*webex\.com\/[^\s<]+/i,
  /facetime:\/\/[^\s<]+/i,
  /https?:\/\/facetime\.apple\.com\/join[^\s<]*/i,
  /https?:\/\/[^\s<]*(?:gotomeeting\.com|ringcentral\.com|bigbluebutton|jitsi|meet\.jit\.si|collocall|senfcall|workplace\.com|youcanbook\.me|vk\.com\/call\/)[^\s<]*/i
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
  if (!link || !occurrence || !occurrence.start || occurrence.start.kind === "date") return { link: link, visible: !!link, enabled: false }
  var start = new Date(occurrence.start.value), end = new Date(occurrence.end.value)
  var instant = now instanceof Date ? now : new Date(now)
  if (isNaN(start.getTime()) || isNaN(end.getTime()) || isNaN(instant.getTime())) return { link: link, visible: true, enabled: false }
  return { link: link, visible: true, enabled: instant >= new Date(start.getTime() - 930000) && (indefinite || instant <= end) }
}

function firstJoinable(occurrences, now, indefinite) {
  var items = Array.isArray(occurrences) ? occurrences : []
  for (var i = 0; i < items.length; i++) {
    var state = joinState(items[i], now, indefinite)
    if (state.enabled) return state.link
  }
  return ""
}

if (typeof module !== "undefined") module.exports = {
  firstMatch: firstMatch,
  meetingLink: meetingLink,
  joinState: joinState,
  firstJoinable: firstJoinable
}
