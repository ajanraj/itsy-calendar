import QtQuick
import Quickshell
import Quickshell.Io
import "logic/CalendarLogic.js" as CalendarLogic
import "logic/MeetingLogic.js" as MeetingLogic

// The only continuously-running Itsy Calendar object. Bar widgets and the
// panel consume this state; they never invoke the Calendar Engine themselves.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginId: "io.github.ajanraj.itsy-calendar"
  readonly property string home: Quickshell.env("HOME")
  readonly property string dataHome: Quickshell.env("XDG_DATA_HOME") || home + "/.local/share"
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || home + "/.local/state"
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || home + "/.config"
  readonly property string enginePath: dataHome + "/itsy-calendar/bin/itsy-calendar-engine"
  readonly property string managedStoreRoot: dataHome + "/itsy-calendar/calendars"
  readonly property string runtimePath: stateHome + "/itsy-calendar/runtime.json"
  readonly property string setupPath: home + "/.config/omarchy/plugins/" + pluginId + "/setup"
  readonly property string customSoundPath: configHome + "/itsy-calendar/beep.mp3"
  readonly property string bundledSoundPath: manifest && manifest.__sourceDir ? String(manifest.__sourceDir) + "/assets/beep.mp3" : ""

  readonly property var defaults: ({
    format: "HH:mm", icon: "solid", baselineOffset: 0, showMonth: false, showWeekday: false,
    agendaDays: 7, calendarRows: 6, weekNumbers: false, eventDots: true,
    coloredDots: true, showLocations: false, showEmptyDays: false,
    hourlySound: false, meetingIndicator: false, keepMeetingJoinAfterEnd: false,
    firstWeekday: -1, highlightedWeekdays: [], trackedCalendars: [],
    creationCalendar: "", storeRoots: [], detailOnHover: false,
    currentMonthOutline: true, externalCalendar: null, syncCommand: null,
    myCalendarEmails: [], managedCalendarInitialized: false,
    checkUpdates: true, textSize: "small", pinned: false,
    globalShortcut: "SUPER + CTRL + ALT + D"
  })

  readonly property var settings: {
    var config = shell ? shell.shellConfig : null
    var found = {}
    if (config && config.bar && config.bar.layout) {
      var sections = ["left", "center", "right"]
      for (var s = 0; s < sections.length; s++) {
        var entries = config.bar.layout[sections[s]] || []
        for (var i = 0; i < entries.length; i++) {
          if (entries[i] && String(entries[i].id || "") === pluginId) found = entries[i]
        }
      }
    }
    var merged = {}
    for (var key in defaults) merged[key] = defaults[key]
    for (var configured in found) if (configured !== "id") merged[configured] = found[configured]
    return merged
  }

  property var calendars: []
  property var occurrences: []
  property var diagnostics: []
  property bool snapshotReady: false
  property bool engineBusy: false
  property string engineError: ""
  property bool syncRunning: false
  property bool syncUserVisible: false
  property bool syncPending: false
  property string syncError: ""
  property string shortcutError: ""
  property bool updateAvailable: runtimeState.update.availableVersion !== null
  property var runtimeState: ({ version: 1, deliveredAlerts: [], update: { checkedAt: null, availableVersion: null } })
  property bool runtimeLoaded: false
  property var requestQueue: []
  property var activeRequest: null
  property string stdoutText: ""
  property string stderrText: ""
  property var alertQueue: []
  property var activeAlert: null
  property string hourlySoundPath: ""
  property date now: new Date()
  property string requestedAnchorKey: ""
  property string localTimezone: ""
  property var meetingOpenQueue: []
  property bool calendarBootstrapRequested: false
  property bool calendarDefaultsPending: false
  readonly property var visibleOccurrences: CalendarLogic.participatingOccurrences(occurrences, settings.myCalendarEmails)

  signal showDateRequested(string dateKey)
  signal mutationFinished(bool ok, string message)

  function persistSettings(patch) {
    var entry = { id: pluginId }
    for (var key in settings) entry[key] = settings[key]
    for (var changed in patch) entry[changed] = patch[changed]
    if (shell && typeof shell.updateEntryInline === "function") shell.updateEntryInline(pluginId, entry)
  }

  function normalizeDateRequest(value) {
    var text = String(value || "")
    if (text === "now") return CalendarLogic.dateKey(new Date())
    return CalendarLogic.parseDateKey(text) ? text : ""
  }

  function selectDate(value) {
    var key = normalizeDateRequest(value)
    if (!key) return "invalid-date"
    showDateRequested(key)
    if (shell && typeof shell.summon === "function") shell.summon(pluginId, JSON.stringify({ date: key }))
    return "ok"
  }

  function selectOccurrence(value) {
    var requested = null
    try { requested = JSON.parse(decodeURIComponent(String(value || ""))) } catch (error) {}
    if (!requested || !normalizeDateRequest(requested.date)) return "invalid-occurrence"
    showDateRequested(requested.date)
    if (shell && typeof shell.summon === "function") shell.summon(pluginId, JSON.stringify({
      date: requested.date,
      itemId: String(requested.itemId || ""),
      recurrenceId: requested.recurrenceId === null ? null : String(requested.recurrenceId || "")
    }))
    return "ok"
  }

  function configuredTrackedIds() {
    return Array.isArray(settings.trackedCalendars) ? settings.trackedCalendars : []
  }

  function trackedIds() {
    var configured = configuredTrackedIds()
    if (!calendars.length) return []
    var known = {}
    calendars.forEach(function(calendar) { known[calendar.calendarId] = true })
    return configured.filter(function(id) { return known[id] === true })
  }

  function configuredStoreRoots() {
    var roots = [], seen = {}
    if (Array.isArray(settings.storeRoots)) settings.storeRoots.forEach(function(path) {
      var value = String(path)
      if (value.charAt(0) === "/" && !seen[value]) { seen[value] = true; roots.push(value) }
    })
    return roots
  }

  function storeRoots() {
    return [managedStoreRoot].concat(configuredStoreRoots().filter(function(path) { return path !== managedStoreRoot }))
  }

  function snapshotRequest() {
    var instant = new Date()
    var anchor = CalendarLogic.parseDateKey(requestedAnchorKey) || instant
    var currentStart = new Date(instant.getFullYear(), instant.getMonth() - 2, 1)
    var anchorStart = new Date(anchor.getFullYear(), anchor.getMonth() - 2, 1)
    var currentEnd = new Date(instant.getFullYear(), instant.getMonth() + 5, 1)
    var anchorEnd = new Date(anchor.getFullYear(), anchor.getMonth() + 5, 1)
    var start = currentStart < anchorStart ? currentStart : anchorStart
    var end = currentEnd > anchorEnd ? currentEnd : anchorEnd
    var request = { protocol: 1, op: "snapshot", storeRoots: storeRoots(), calendarIds: trackedIds(), range: { start: start.toISOString(), end: end.toISOString() } }
    return request
  }

  function refresh() { enqueue(snapshotRequest(), "snapshot", null) }
  function refreshForDate(key) { if (CalendarLogic.parseDateKey(key)) requestedAnchorKey = key; refresh() }
  function clearViewAnchor() { requestedAnchorKey = ""; refresh() }
  function doctor(callback) { enqueue({ protocol: 1, op: "doctor", storeRoots: storeRoots() }, "doctor", callback) }

  function manageCalendar(action, kind, callback) {
    enqueue({ protocol: 1, op: "manage", storeRoot: managedStoreRoot, action: action }, kind || "manage", callback)
  }

  function bootstrapCalendars() {
    if (calendarBootstrapRequested) return
    calendarBootstrapRequested = true
    manageCalendar({ type: "ensureDefault" }, "bootstrap", function(ok, data, message) {
      if (!ok) { root.engineError = message; return }
      root.refresh()
      root.syncUrlCalendars()
    })
  }

  function ensureManagedDefaults() {
    if (settings.managedCalendarInitialized === true || calendarDefaultsPending) return
    var personalPath = managedStoreRoot + "/personal", personal = null
    for (var i = 0; i < calendars.length; i++) if (String(calendars[i].path || "") === personalPath) personal = calendars[i]
    if (!personal) return
    var tracked = configuredTrackedIds().slice()
    if (tracked.indexOf(personal.calendarId) < 0) tracked.push(personal.calendarId)
    var patch = { managedCalendarInitialized: true, trackedCalendars: tracked }
    if (!CalendarLogic.isWritableCalendar(calendars, settings.creationCalendar)) patch.creationCalendar = personal.calendarId
    calendarDefaultsPending = true
    persistSettings(patch)
  }

  function persistCreatedCalendar(calendar, makeCreationTarget) {
    if (!calendar || !calendar.calendarId) return
    var tracked = configuredTrackedIds().slice()
    if (tracked.indexOf(calendar.calendarId) < 0) tracked.push(calendar.calendarId)
    var patch = { managedCalendarInitialized: true, trackedCalendars: tracked }
    if (makeCreationTarget && !CalendarLogic.isWritableCalendar(calendars, settings.creationCalendar)) patch.creationCalendar = calendar.calendarId
    persistSettings(patch)
  }

  function createCalendar(name, callback) {
    manageCalendar({ type: "createCalendar", name: String(name || "") }, "manage", function(ok, data, message) {
      if (ok && data && data.calendar) { root.persistCreatedCalendar(data.calendar, true); root.refresh() }
      if (callback) callback(ok, message || "")
    })
  }

  function addUrlCalendar(name, url, callback) {
    manageCalendar({ type: "addSubscription", name: String(name || ""), url: String(url || "") }, "manage", function(ok, data, message) {
      if (ok && data && data.calendar) { root.persistCreatedCalendar(data.calendar, false); root.refresh() }
      if (callback) callback(ok, message || "")
    })
  }

  function applyMutation(mutation, callback) {
    enqueue({ protocol: 1, op: "apply", storeRoots: storeRoots(), mutation: mutation }, "apply", function(ok, data, message) {
      if (ok) {
        root.refresh()
        root.scheduleSync()
      }
      root.mutationFinished(ok, message || "")
      if (callback) callback(ok, data, message)
    })
  }

  function enqueue(request, kind, callback) {
    var next = requestQueue.slice()
    if (kind === "snapshot") next = next.filter(function(job) { return job.kind !== "snapshot" })
    next.push({ request: request, kind: kind, callback: callback })
    requestQueue = next
    runNext()
  }

  function runNext() {
    if (engineProc.running || activeRequest || requestQueue.length === 0) return
    var next = requestQueue.slice(), job = next.shift()
    requestQueue = next
    activeRequest = job
    stdoutText = ""
    stderrText = ""
    engineBusy = true
    engineProc.stdinEnabled = true
    engineProc.command = [enginePath]
    engineProc.running = true
  }

  function finishRequest(exitCode) {
    var job = activeRequest
    activeRequest = null
    engineBusy = false
    var envelope = null
    try { envelope = JSON.parse(stdoutText) } catch (error) {}
    var ok = exitCode === 0 && envelope && envelope.protocol === 1 && envelope.ok === true
    var message = ok ? "" : (envelope && envelope.error ? String(envelope.error.message || envelope.error.code || "Engine error") : (stderrText.trim() || "Calendar Engine did not return protocol 1 JSON"))
    if (ok && envelope.data) localTimezone = CalendarLogic.retainedTimezone(localTimezone, envelope.data.localTimezone)
    if (ok && job.kind === "snapshot") {
      var requestedNoCalendars = Array.isArray(job.request.calendarIds) && job.request.calendarIds.length === 0
      calendars = Array.isArray(envelope.data.calendars) ? envelope.data.calendars : []
      occurrences = Array.isArray(envelope.data.occurrences) ? envelope.data.occurrences : []
      diagnostics = Array.isArray(envelope.data.diagnostics) ? envelope.data.diagnostics : []
      snapshotReady = true
      engineError = ""
      ensureManagedDefaults()
      checkAlerts()
      if (requestedNoCalendars && trackedIds().length > 0) Qt.callLater(refresh)
    } else if (!ok && (job.kind === "snapshot" || job.kind === "doctor" || job.kind === "bootstrap")) {
      engineError = message
      if (job.kind === "snapshot" && envelope && envelope.error && envelope.error.code === "calendar_not_found") {
        calendars = []
        Qt.callLater(refresh)
      }
    }
    if (job.callback) job.callback(ok, ok ? envelope.data : null, message)
    Qt.callLater(runNext)
  }

  function alertCandidates() {
    var candidates = []
    var instant = now.getTime()
    for (var i = 0; i < visibleOccurrences.length; i++) {
      var occurrence = visibleOccurrences[i]
      var start = CalendarLogic.localDate(occurrence.start), end = CalendarLogic.localDate(occurrence.end)
      if (!start || !end || end.getTime() <= instant) continue
      var alarms = Array.isArray(occurrence.alarms) ? occurrence.alarms : []
      for (var a = 0; a < alarms.length; a++) {
        var alarm = alarms[a] || {}
        var due = alarm.trigger ? new Date(alarm.trigger) : new Date(start.getTime() - Number(alarm.minutesBefore || 0) * 60000)
        if (isNaN(due.getTime()) || instant < due.getTime() || instant - due.getTime() > 900000) continue
        var recurrence = occurrence.recurrenceId || (occurrence.start ? occurrence.start.value : "")
        candidates.push({
          key: JSON.stringify([occurrence.calendarId, occurrence.itemId, recurrence, due.toISOString()]),
          occurrence: occurrence,
          due: due
        })
      }
    }
    return candidates
  }

  function delivered(key) {
    var entries = runtimeState.deliveredAlerts || []
    for (var i = 0; i < entries.length; i++) if (entries[i].key === key) return true
    return false
  }

  function checkAlerts() {
    var candidates = alertCandidates()
    var queued = {}
    if (activeAlert) queued[activeAlert.key] = true
    alertQueue.forEach(function(item) { queued[item.key] = true })
    var next = alertQueue.slice()
    for (var i = 0; i < candidates.length; i++) {
      if (delivered(candidates[i].key) || queued[candidates[i].key]) continue
      next.push(candidates[i])
    }
    alertQueue = next
    runNextAlert()
  }

  function runNextAlert() {
    if (alertProc.running || activeAlert || alertQueue.length === 0) return
    var queue = alertQueue.slice(), candidate = queue.shift()
    alertQueue = queue
    activeAlert = candidate
    var occurrence = candidate.occurrence
    var date = CalendarLogic.occurrenceStartKey(occurrence)
    var token = encodeURIComponent(JSON.stringify({ date: date, itemId: occurrence.itemId, recurrenceId: occurrence.recurrenceId || null }))
    var action = "omarchy-shell " + pluginId + " occurrence " + token
    alertProc.command = ["omarchy-notification-send", "--exec", action, "--app-name", "Itsy Calendar", "-g", "󰃭", String(occurrence.title || "Calendar alert"), date]
    alertProc.running = true
  }

  function alertFinished(exitCode) {
    var candidate = activeAlert
    activeAlert = null
    if (exitCode === 0 && candidate) {
      var next = (runtimeState.deliveredAlerts || []).slice()
      next.push({ key: candidate.key, deliveredAt: new Date().toISOString() })
      runtimeState = { version: 1, deliveredAlerts: pruneAlerts(next), update: runtimeState.update }
      saveRuntime()
    }
    Qt.callLater(runNextAlert)
  }

  function pruneAlerts(entries) {
    var cutoff = Date.now() - 30 * 86400000
    return entries.filter(function(entry) {
      var time = new Date(entry.deliveredAt).getTime()
      return isFinite(time) && time >= cutoff
    }).slice(-2048)
  }

  function loadRuntime(raw) {
    try {
      var parsed = JSON.parse(String(raw || ""))
      if (!parsed || parsed.version !== 1 || !Array.isArray(parsed.deliveredAlerts)) throw new Error("unsupported runtime state")
      runtimeState = {
        version: 1,
        deliveredAlerts: pruneAlerts(parsed.deliveredAlerts),
        update: parsed.update && typeof parsed.update === "object" ? parsed.update : { checkedAt: null, availableVersion: null }
      }
      runtimeLoaded = true
      Qt.callLater(function() { root.checkUpdate(false) })
    } catch (error) {
      runtimeState = { version: 1, deliveredAlerts: [], update: { checkedAt: null, availableVersion: null } }
      diagnostics = diagnostics.concat([{ code: "runtime_state_reset", message: String(error) }])
      runtimeLoaded = true
      saveRuntime()
      Qt.callLater(function() { root.checkUpdate(false) })
    }
  }

  function saveRuntime() { runtimeFile.setText(JSON.stringify(runtimeState, null, 2) + "\n") }

  function runStructured(command, replacements, process) {
    if (!command || typeof command.executable !== "string" || command.executable.charAt(0) !== "/" || !Array.isArray(command.arguments)) return false
    var args = [command.executable]
    command.arguments.forEach(function(argument) {
      var value = String(argument)
      for (var key in replacements) value = value.split("{" + key + "}").join(String(replacements[key]))
      args.push(value)
    })
    process.command = args
    process.running = true
    return true
  }

  function scheduleSync() { syncDebounce.restart() }

  function subscriptionErrors(ok, data, message) {
    var errors = []
    if (!ok) errors.push(message || "URL calendar sync failed")
    var items = data && Array.isArray(data.diagnostics) ? data.diagnostics : []
    items.forEach(function(item) { if (item && item.message) errors.push(String(item.message)) })
    return errors.join("\n")
  }

  function syncUrlCalendars() {
    if (syncRunning) return
    manageCalendar({ type: "syncSubscriptions" }, "sync", function(ok, data, message) {
      root.syncError = root.subscriptionErrors(ok, data, message)
      root.refresh()
    })
  }

  function runSync(userTriggered) {
    if (syncRunning) { syncPending = true; syncUserVisible = syncUserVisible || userTriggered === true; return }
    syncError = ""
    syncUserVisible = userTriggered === true
    syncRunning = true
    manageCalendar({ type: "syncSubscriptions" }, "sync", function(ok, data, message) {
      root.syncError = root.subscriptionErrors(ok, data, message)
      var configuredRoots = root.configuredStoreRoots()
      if (!runStructured(root.settings.syncCommand, { storeRoot: configuredRoots[0] || root.managedStoreRoot }, syncProc)) root.finishSync()
    })
  }

  function retrySync() { runSync(true) }

  function finishSync() {
    syncRunning = false
    syncUserVisible = false
    refresh()
    if (syncPending) { syncPending = false; syncDebounce.restart() }
  }

  function openExternal(dateKey, occurrence) {
    var item = occurrence || {}
    var replacements = {
      date: dateKey,
      url: item.url || "",
      calendarId: item.calendarId || "",
      itemId: item.itemId || ""
    }
    if (settings.externalCalendar && settings.externalCalendar.urlTemplate) {
      var target = CalendarLogic.externalUrl(settings.externalCalendar.urlTemplate, replacements)
      if (target) return Qt.openUrlExternally(target)
      diagnostics = diagnostics.concat([{ code: "external_calendar", message: "External Calendar URL template is invalid" }])
      return false
    }
    return runStructured(settings.externalCalendar, replacements, externalProc)
  }

  function setGlobalShortcut(chord) {
    var normalized = CalendarLogic.normalizeShortcut(chord)
    if (!normalized || shortcutProc.running) return false
    shortcutError = ""
    shortcutProc.pendingChord = normalized
    shortcutProc.command = [setupPath, "shortcut", normalized]
    shortcutProc.running = true
    return true
  }

  function openMeeting(link) {
    var source = String(link || "")
    if (!source) return
    var handoff = MeetingLogic.nativeHandoff(source)
    if (!handoff) { Qt.openUrlExternally(source); return }
    var next = meetingOpenQueue.slice()
    next.push(source)
    meetingOpenQueue = next
    runNextMeetingOpen()
  }

  function runNextMeetingOpen() {
    if (meetingHandlerProc.running || meetingOpenQueue.length === 0) return
    var next = meetingOpenQueue.slice(), source = String(next.shift())
    meetingOpenQueue = next
    var handoff = MeetingLogic.nativeHandoff(source)
    if (!handoff) { Qt.openUrlExternally(source); Qt.callLater(runNextMeetingOpen); return }
    meetingHandlerProc.sourceUrl = source
    meetingHandlerProc.command = ["xdg-mime", "query", "default", "x-scheme-handler/" + handoff.scheme]
    meetingHandlerProc.running = true
  }

  function joinFirst() {
    var link = MeetingLogic.firstJoinable(visibleOccurrences, new Date(), settings.keepMeetingJoinAfterEnd)
    if (link) { openMeeting(link); return true }
    Quickshell.execDetached(["canberra-gtk-play", "-i", "dialog-warning"])
    return false
  }

  function playHourlySound() {
    if (soundPresenceProc.running || soundVolumeProc.running || soundPlayerProc.running) return
    soundPresenceProc.command = ["test", "-f", customSoundPath]
    soundPresenceProc.running = true
  }

  function probeHourlyVolume(path) {
    hourlySoundPath = path
    soundVolumeProc.command = ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"]
    soundVolumeProc.running = true
  }

  function runHourlyPlayer(volume) {
    var scalar = Number(volume)
    var percent = isFinite(scalar) && scalar >= 0 ? 100 * Math.min(1, scalar === 0 ? 1 : 0.12 / scalar) : 12
    soundPlayerProc.command = ["mpv", "--no-video", "--really-quiet", "--volume=" + String(percent), hourlySoundPath]
    soundPlayerProc.running = true
  }

  function checkUpdate(manual) {
    if (updateProc.running) return
    if (!manual && settings.checkUpdates === false) return
    var last = new Date(runtimeState.update.checkedAt || 0).getTime()
    if (!manual && isFinite(last) && Date.now() - last < 345600000) return
    updateProc.command = [setupPath, "check-update"]
    updateProc.running = true
  }

  function openUpdateFlow() { Quickshell.execDetached(["omarchy-launch-terminal", "omarchy", "plugin", "update", pluginId]) }

  function disablePlugin() { Quickshell.execDetached([setupPath, "disable"]) }
  function installEngine() { Quickshell.execDetached([setupPath, "install-engine"]) }

  Process {
    id: engineProc
    stdout: SplitParser { onRead: data => root.stdoutText += data }
    stderr: SplitParser { onRead: data => root.stderrText += data }
    onStarted: {
      write(JSON.stringify(root.activeRequest.request))
      stdinEnabled = false
    }
    onExited: function(exitCode) { root.finishRequest(exitCode) }
  }

  Process { id: alertProc; onExited: function(exitCode) { root.alertFinished(exitCode) } }
  Process { id: externalProc; onExited: function(exitCode) { if (exitCode !== 0) root.diagnostics = root.diagnostics.concat([{ code: "external_calendar", message: "External Calendar command failed" }]) } }
  Process {
    id: meetingHandlerProc
    property string sourceUrl: ""
    stdout: StdioCollector { id: meetingHandlerOutput; waitForEnd: true }
    onExited: function(exitCode) {
      var available = MeetingLogic.handlerAvailable(exitCode, meetingHandlerOutput.text)
      Qt.openUrlExternally(MeetingLogic.handoffTarget(sourceUrl, available))
      sourceUrl = ""
      Qt.callLater(root.runNextMeetingOpen)
    }
  }
  Process {
    id: shortcutProc
    property string pendingChord: ""
    stderr: StdioCollector { id: shortcutStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.persistSettings({ globalShortcut: pendingChord })
      else {
        root.shortcutError = shortcutStderr.text.trim() || "Global shortcut setup failed"
        root.diagnostics = root.diagnostics.concat([{ code: "global_shortcut", message: root.shortcutError }])
      }
      pendingChord = ""
    }
  }
  Process {
    id: soundPresenceProc
    onExited: function(exitCode) { root.probeHourlyVolume(exitCode === 0 ? root.customSoundPath : root.bundledSoundPath) }
  }
  Process {
    id: soundVolumeProc
    stdout: StdioCollector { id: soundVolumeOutput; waitForEnd: true }
    onExited: function(exitCode) {
      var match = /Volume:\s*([0-9.]+)/.exec(soundVolumeOutput.text)
      root.runHourlyPlayer(exitCode === 0 && match ? Number(match[1]) : NaN)
    }
  }
  Process {
    id: soundPlayerProc
    onExited: function(exitCode) {
      if (exitCode !== 0) root.diagnostics = root.diagnostics.concat([{
        code: root.hourlySoundPath === root.customSoundPath ? "custom_hourly_sound" : "hourly_sound",
        message: "Hourly sound playback failed: " + root.hourlySoundPath
      }])
    }
  }
  Process {
    id: syncProc
    stderr: StdioCollector { id: syncStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        var message = syncStderr.text.trim() || "Calendar Sync failed"
        root.syncError = root.syncError ? root.syncError + "\n" + message : message
      }
      root.finishSync()
    }
  }
  Process {
    id: updateProc
    stdout: StdioCollector { id: updateStdout; waitForEnd: true }
    onExited: function(exitCode) {
      var availableVersion = null, valid = false
      if (exitCode === 0) try {
        var envelope = JSON.parse(updateStdout.text)
        if (envelope.protocol === 1 && envelope.ok) {
          valid = true
          if (envelope.data.available) availableVersion = String(envelope.data.latest)
        }
      } catch (error) {
        root.diagnostics = root.diagnostics.concat([{ code: "update_check", message: String(error) }])
      }
      if (!valid) {
        root.diagnostics = root.diagnostics.concat([{ code: "update_check", message: "Update check failed" }])
        return
      }
      root.runtimeState = { version: 1, deliveredAlerts: root.runtimeState.deliveredAlerts, update: { checkedAt: new Date().toISOString(), availableVersion: availableVersion } }
      root.saveRuntime()
    }
  }

  FileView {
    id: runtimeFile
    path: root.runtimePath
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadRuntime(text())
    onLoadFailed: {
      root.runtimeLoaded = true
      root.saveRuntime()
      Qt.callLater(function() { root.checkUpdate(false) })
    }
  }

  SystemClock {
    precision: SystemClock.Seconds
    onDateChanged: {
      root.now = date
      if (date.getSeconds() === 0) root.checkAlerts()
      if (root.settings.hourlySound && date.getMinutes() === 0 && date.getSeconds() === 0)
        root.playHourlySound()
    }
  }

  Timer { interval: 60000; repeat: true; running: true; onTriggered: root.refresh() }
  Timer { id: syncDebounce; interval: 1000; onTriggered: root.runSync(false) }
  Timer { interval: 900000; repeat: true; running: true; onTriggered: root.syncUrlCalendars() }
  Timer {
    interval: 345600000
    repeat: true
    running: root.settings.checkUpdates !== false
    triggeredOnStart: false
    onTriggered: root.checkUpdate(false)
  }

  Connections {
    target: root.shell
    function onShellConfigChanged() {
      if (root.settings.managedCalendarInitialized === true) root.calendarDefaultsPending = false
      root.refresh()
    }
  }

  IpcHandler {
    target: root.pluginId
    function date(value: string): string { return root.selectDate(value) }
    function occurrence(value: string): string { return root.selectOccurrence(value) }
    function now(): string { return root.selectDate("now") }
    function refresh(): string { root.refresh(); return "ok" }
    function join(): string { return root.joinFirst() ? "ok" : "none" }
    function status(): string { return JSON.stringify({ ready: root.snapshotReady, engineBusy: root.engineBusy, engineError: root.engineError, syncError: root.syncError }) }
  }

  Component.onCompleted: {
    Qt.callLater(function() { if (runtimeFile) runtimeFile.reload() })
    Qt.callLater(function() { if (root.shell) root.bootstrapCalendars() })
  }
  onShellChanged: if (shell) root.bootstrapCalendars()
}
