.pragma library

function pad(value) { return String(value).padStart(2, "0") }

function dateKey(date) {
  return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate())
}

function parseDateKey(value) {
  var match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(value || ""))
  if (!match) return null
  var year = Number(match[1]), month = Number(match[2]), day = Number(match[3])
  var parsed = new Date(year, month - 1, day, 12, 0, 0, 0)
  return parsed.getFullYear() === year && parsed.getMonth() === month - 1 && parsed.getDate() === day ? parsed : null
}

function addDays(date, count) {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + Number(count), 12, 0, 0, 0)
}

function addMonths(date, count) {
  var wantedDay = date.getDate()
  var result = new Date(date.getFullYear(), date.getMonth() + Number(count), 1, 12, 0, 0, 0)
  var lastDay = new Date(result.getFullYear(), result.getMonth() + 1, 0).getDate()
  result.setDate(Math.min(wantedDay, lastDay))
  return result
}

// Default to the next whole hour for today, rolling through date/month/year
// boundaries. Other selected dates use Itsycal's conventional 08:00 start.
function creationDefaults(selectedKey, now) {
  var selected = parseDateKey(selectedKey)
  var instant = now instanceof Date ? now : new Date(now)
  if (!selected || isNaN(instant.getTime())) return null
  var start
  if (dateKey(selected) === dateKey(instant)) {
    start = new Date(instant.getFullYear(), instant.getMonth(), instant.getDate(), instant.getHours() + 1, 0, 0, 0)
  } else {
    start = new Date(selected.getFullYear(), selected.getMonth(), selected.getDate(), 8, 0, 0, 0)
  }
  var end = new Date(start.getTime() + 3600000)
  function field(date) { return dateKey(date) + " " + pad(date.getHours()) + ":" + pad(date.getMinutes()) }
  return { start: field(start), end: field(end) }
}

function firstLink(text) {
  var match = /(?:https?|mailto|webcal|facetime):[^\s<]+/i.exec(String(text || ""))
  return match ? match[0].replace(/[),.;]+$/, "") : ""
}

function externalUrl(template, replacements) {
  var value = String(template || "").trim()
  if (!/^https?:\/\//i.test(value)) return ""
  for (var key in replacements) value = value.split("{" + key + "}").join(encodeURIComponent(String(replacements[key] || "")))
  return /^https?:\/\/[^\s]+$/i.test(value) ? value : ""
}

function normalizeShortcut(value) {
  var tokens = String(value || "").toUpperCase().split("+").map(function(token) { return token.trim() }).filter(Boolean)
  if (tokens.length < 2) return ""
  var modifiers = { SUPER: true, CTRL: true, ALT: true, SHIFT: true }
  var seen = {}, keys = []
  for (var i = 0; i < tokens.length; i++) {
    if (modifiers[tokens[i]]) {
      if (seen[tokens[i]]) return ""
      seen[tokens[i]] = true
    } else {
      if (!/^[A-Z0-9]$/.test(tokens[i]) && !/^F(?:[1-9]|1[0-2])$/.test(tokens[i])) return ""
      keys.push(tokens[i])
    }
  }
  if (keys.length !== 1) return ""
  var ordered = ["SUPER", "CTRL", "ALT", "SHIFT"].filter(function(token) { return seen[token] })
  if (!ordered.length) return ""
  ordered.push(keys[0])
  return ordered.join(" + ")
}

function isStatusHidden(icon, format) {
  return String(icon || "") === "none" && String(format === undefined || format === null ? "" : format) === ""
}

function adjustRows(current, delta, repeat) {
  var count = Math.max(1, Math.min(999, Math.floor(Number(repeat) || 1)))
  return Math.max(6, Math.min(10, Math.floor(Number(current) || 6) + Number(delta) * count))
}

function normalizeEmailList(value) {
  var source = Array.isArray(value) ? value : String(value || "").split(",")
  var out = []
  source.forEach(function(item) {
    var email = String(item || "").trim().toLowerCase()
    if (/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) && out.indexOf(email) === -1) out.push(email)
  })
  return out
}

// Participation is meaningful only after the user identifies their own
// calendar email; never infer identity from another attendee's response.
function participationState(occurrence, myEmails) {
  var identities = normalizeEmailList(myEmails)
  if (!identities.length || !occurrence || !Array.isArray(occurrence.attendees)) return ""
  for (var i = 0; i < occurrence.attendees.length; i++) {
    var attendee = occurrence.attendees[i] || {}
    if (identities.indexOf(String(attendee.email || "").trim().toLowerCase()) === -1) continue
    var status = String(attendee.status || "").trim().toLowerCase().replace(/_/g, "-")
    if (status === "needs-action" || status === "pending") return "pending"
    return status
  }
  return ""
}

function participatingOccurrences(occurrences, myEmails) {
  return (Array.isArray(occurrences) ? occurrences : []).filter(function(occurrence) {
    return participationState(occurrence, myEmails) !== "declined"
  })
}

function openingDate(todayKey, hiddenSince, nowMs, payloadDate, selectedKey) {
  if (parseDateKey(payloadDate)) return payloadDate
  if (Number(hiddenSince) > 0 && Number(nowMs) - Number(hiddenSince) >= 600000) return todayKey
  return parseDateKey(selectedKey) ? selectedKey : todayKey
}

function monthNavigationTarget(viewYear, viewMonth, monthDelta, today) {
  var target = new Date(Number(viewYear), Number(viewMonth) + Number(monthDelta), 1, 12, 0, 0, 0)
  var instant = today instanceof Date ? today : new Date(today)
  if (!isNaN(instant.getTime()) && target.getFullYear() === instant.getFullYear() && target.getMonth() === instant.getMonth()) return dateKey(instant)
  return dateKey(target)
}

function flattenAgenda(groups) {
  var rows = []
  ;(Array.isArray(groups) ? groups : []).forEach(function(group) {
    if (!group || !group.key) return
    var items = Array.isArray(group.occurrences) ? group.occurrences : []
    if (!items.length) rows.push({ section: group.key, key: group.key, occurrence: null })
    else items.forEach(function(occurrence) { rows.push({ section: group.key, key: group.key, occurrence: occurrence }) })
  })
  return rows
}

function isWritableCalendar(calendars, calendarId) {
  var wanted = String(calendarId || "")
  return wanted !== "" && (Array.isArray(calendars) ? calendars : []).some(function(calendar) {
    return calendar && calendar.writable === true && String(calendar.calendarId || "") === wanted
  })
}

// Timezone membership is validated by the engine against its IANA database.
// The shell only retains a non-empty string from a successful engine response.
function engineTimezone(value) {
  return typeof value === "string" && value !== "" ? value : ""
}

function retainedTimezone(current, candidate) {
  return engineTimezone(candidate) || engineTimezone(current)
}

function recurrenceUntil(dateValue, allDay, timedValue) {
  if (!dateValue) return null
  if (!parseDateKey(dateValue)) return undefined
  return allDay ? dateValue : String(timedValue || "") || undefined
}

function recurrenceSummary(recurrence) {
  var rule = recurrence && typeof recurrence.rule === "string" ? recurrence.rule : ""
  if (!rule) return ""
  var parts = {}
  rule.split(";").forEach(function(part) {
    var separator = part.indexOf("=")
    if (separator > 0) parts[part.slice(0, separator).toUpperCase()] = part.slice(separator + 1)
  })
  var frequency = String(parts.FREQ || "").toUpperCase()
  var unit = { DAILY:"day", WEEKLY:"week", MONTHLY:"month", YEARLY:"year" }[frequency]
  if (!unit) return "Repeating event"
  var interval = Math.max(1, Math.floor(Number(parts.INTERVAL) || 1))
  var summary = interval === 1
    ? { DAILY:"Daily", WEEKLY:"Weekly", MONTHLY:"Monthly", YEARLY:"Yearly" }[frequency]
    : "Every " + interval + " " + unit + "s"
  if (parts.BYDAY) {
    var weekdays = { MO:"Mon", TU:"Tue", WE:"Wed", TH:"Thu", FR:"Fri", SA:"Sat", SU:"Sun" }
    var days = parts.BYDAY.split(",").map(function(value) {
      return weekdays[String(value).replace(/^[+-]?\d+/, "").toUpperCase()] || ""
    }).filter(Boolean)
    if (days.length) summary += " · " + days.join(", ")
  }
  var until = /^(\d{4})(\d{2})(\d{2})/.exec(String(parts.UNTIL || ""))
  if (until) {
    var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    var month = months[Number(until[2]) - 1]
    if (month) summary += " · until " + Number(until[3]) + " " + month + " " + until[1]
  }
  return summary
}

function statusSummary(status) {
  var words = String(status || "").trim().toLowerCase().replace(/[-_]+/g, " ")
  return words ? words.charAt(0).toUpperCase() + words.slice(1) : ""
}

function localDateTimeValue(value, tzid) {
  var zone = engineTimezone(tzid)
  var match = /^(\d{4}-\d{2}-\d{2})[ T](\d{2}):(\d{2})$/.exec(String(value || "").trim())
  if (!match || !parseDateKey(match[1]) || Number(match[2]) > 23 || Number(match[3]) > 59 || !zone) return null
  var parts = match[1].split("-")
  var year = Number(parts[0]), month = Number(parts[1]) - 1, day = Number(parts[2]), hour = Number(match[2]), minute = Number(match[3])
  var date = new Date(year, month, day, hour, minute, 0, 0)
  if (isNaN(date.getTime()) || !sameLocalComponents(date, year, month, day, hour, minute)) return null
  var offset = -date.getTimezoneOffset(), sign = offset >= 0 ? "+" : "-", absolute = Math.abs(offset)
  var timestamp = match[1] + "T" + match[2] + ":" + match[3] + ":00" + sign + pad(Math.floor(absolute / 60)) + ":" + pad(absolute % 60)
  return { kind: "date-time", value: timestamp, tzid: zone }
}

// JS normalizes impossible calendar and DST-gap wall times. Creation must
// reject that normalization instead of silently saving a different instant.
function sameLocalComponents(date, year, month, day, hour, minute) {
  return date instanceof Date && !isNaN(date.getTime())
    && date.getFullYear() === Number(year) && date.getMonth() === Number(month)
    && date.getDate() === Number(day) && date.getHours() === Number(hour)
    && date.getMinutes() === Number(minute)
}

function startOfWeek(date, firstWeekday) {
  var day = date.getDay()
  var delta = (day - firstWeekday + 7) % 7
  return addDays(date, -delta)
}

function continuousGrid(year, month, rows, firstWeekday, selectedKey, todayKey) {
  var rowCount = Math.max(6, Math.min(10, Math.floor(Number(rows) || 6)))
  var start = startOfWeek(new Date(year, month, 1, 12), firstWeekday)
  var out = []
  for (var i = 0; i < rowCount * 7; i++) {
    var date = addDays(start, i)
    var key = dateKey(date)
    out.push({
      date: date,
      key: key,
      day: date.getDate(),
      inMonth: date.getMonth() === month,
      selected: key === selectedKey,
      today: key === todayKey,
      weekStart: i % 7 === 0,
      isoWeek: i % 7 === 0 ? isoWeek(addDays(date, (4 - date.getDay() + 7) % 7)) : 0
    })
  }
  return out
}

function isoWeek(date) {
  var utc = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()))
  var day = utc.getUTCDay() || 7
  utc.setUTCDate(utc.getUTCDate() + 4 - day)
  var yearStart = new Date(Date.UTC(utc.getUTCFullYear(), 0, 1))
  return Math.ceil((((utc - yearStart) / 86400000) + 1) / 7)
}

function localDate(value) {
  if (!value) return null
  if (value.kind === "date") return parseDateKey(value.value)
  var parsed = new Date(value.value)
  return isNaN(parsed.getTime()) ? null : parsed
}

function occurrenceStartKey(occurrence) {
  var start = occurrence && localDate(occurrence.start)
  return start ? dateKey(start) : ""
}

function occurrenceCoversDate(occurrence, key) {
  if (!occurrence || !occurrence.start || !occurrence.end) return false
  if (occurrence.start.kind === "date" && occurrence.end.kind === "date") {
    if (!parseDateKey(occurrence.start.value) || !parseDateKey(occurrence.end.value) || !parseDateKey(key)) return false
    return occurrence.start.value <= key && key < occurrence.end.value
  }
  var start = localDate(occurrence.start), end = localDate(occurrence.end)
  if (!start || !end) return false
  var parsed = parseDateKey(key)
  if (!parsed) return false
  var day = new Date(parsed.getFullYear(), parsed.getMonth(), parsed.getDate())
  var next = new Date(parsed.getFullYear(), parsed.getMonth(), parsed.getDate() + 1)
  return start < next && end > day
}

function occurrencesForDate(occurrences, key) {
  var source = Array.isArray(occurrences) ? occurrences : []
  return source.filter(function(item) { return occurrenceCoversDate(item, key) })
}

function compareOccurrences(left, right, calendarNames) {
  var leftStart = left && localDate(left.start), leftEnd = left && localDate(left.end)
  var rightStart = right && localDate(right.start), rightEnd = right && localDate(right.end)
  var leftAllDay = left && left.start && (left.start.kind === "date" || (leftStart && leftEnd && dateKey(leftStart) !== dateKey(leftEnd)))
  var rightAllDay = right && right.start && (right.start.kind === "date" || (rightStart && rightEnd && dateKey(rightStart) !== dateKey(rightEnd)))
  if (leftAllDay !== rightAllDay) return leftAllDay ? -1 : 1
  if (leftAllDay && rightAllDay) {
    var calendarDifference = String(calendarNames[left.calendarId] || "").localeCompare(String(calendarNames[right.calendarId] || ""))
    if (calendarDifference) return calendarDifference
  }
  var leftTime = leftStart, rightTime = rightStart
  var difference = (leftTime ? leftTime.getTime() : 0) - (rightTime ? rightTime.getTime() : 0)
  if (difference) return difference
  return String(left.title || "").localeCompare(String(right.title || ""))
}

function agendaDays(occurrences, selectedKey, horizon, includeEmpty, calendars) {
  var start = parseDateKey(selectedKey)
  if (!start) return []
  var count = Math.max(0, Math.floor(Number(horizon) || 0))
  var groups = []
  var calendarNames = {}
  ;(Array.isArray(calendars) ? calendars : []).forEach(function(calendar) { calendarNames[calendar.calendarId] = calendar.name || "" })
  for (var i = 0; i < count; i++) {
    var date = addDays(start, i), key = dateKey(date)
    var events = occurrencesForDate(occurrences, key).slice().sort(function(left, right) { return compareOccurrences(left, right, calendarNames) })
    if (events.length || includeEmpty) groups.push({ key: key, date: date, occurrences: events })
  }
  return groups
}

function dotColors(occurrences, calendars, key, colored) {
  var byId = {}
  ;(Array.isArray(calendars) ? calendars : []).forEach(function(calendar) { byId[calendar.calendarId] = calendar })
  var colors = []
  occurrencesForDate(occurrences, key).forEach(function(item) {
    var calendar = byId[item.calendarId]
    var color = colored && calendar ? String(calendar.color || "") : ""
    if (colors.indexOf(color) === -1) colors.push(color)
  })
  return colors.slice(0, 3)
}

function tooltip(occurrences, key) {
  return occurrencesForDate(occurrences, key).map(function(item) { return String(item.title || "Untitled") }).join("\n")
}

if (typeof module !== "undefined") module.exports = {
  dateKey: dateKey,
  parseDateKey: parseDateKey,
  addDays: addDays,
  addMonths: addMonths,
  creationDefaults: creationDefaults,
  firstLink: firstLink,
  externalUrl: externalUrl,
  normalizeShortcut: normalizeShortcut,
  isStatusHidden: isStatusHidden,
  adjustRows: adjustRows,
  normalizeEmailList: normalizeEmailList,
  participationState: participationState,
  participatingOccurrences: participatingOccurrences,
  openingDate: openingDate,
  monthNavigationTarget: monthNavigationTarget,
  flattenAgenda: flattenAgenda,
  isWritableCalendar: isWritableCalendar,
  engineTimezone: engineTimezone,
  retainedTimezone: retainedTimezone,
  recurrenceUntil: recurrenceUntil,
  localDateTimeValue: localDateTimeValue,
  sameLocalComponents: sameLocalComponents,
  startOfWeek: startOfWeek,
  continuousGrid: continuousGrid,
  isoWeek: isoWeek,
  localDate: localDate,
  occurrenceStartKey: occurrenceStartKey,
  occurrenceCoversDate: occurrenceCoversDate,
  occurrencesForDate: occurrencesForDate,
  agendaDays: agendaDays,
  dotColors: dotColors,
  tooltip: tooltip
}
