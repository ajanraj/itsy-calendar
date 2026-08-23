import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "components"
import "logic/CalendarLogic.js" as CalendarLogic
import "logic/MeetingLogic.js" as MeetingLogic

Item {
  id: root

  property var shell: null
  property var service: null
  property var manifest: null
  readonly property string pluginId: "io.github.ajanraj.itsy-calendar"
  property bool opened: false
  readonly property bool pinned: settings.pinned === true
  property string targetScreenName: ""
  property real anchorX: 0
  property real anchorY: 0
  property bool hasAnchor: false
  property string selectedKey: CalendarLogic.dateKey(new Date())
  property int viewYear: new Date().getFullYear()
  property int viewMonth: new Date().getMonth()
  property string mode: "calendar"
  property var detailOccurrence: null
  property var hoverOccurrence: null
  property var pendingDelete: null
  property var agendaContextOccurrence: null
  property bool attendeesExpanded: false
  property string pendingShortcut: ""
  property bool deleteRunning: false
  property string repeatDigits: ""
  property string errorMessage: ""
  property double hiddenSince: 0
  property date today: new Date()
  property int previewRows: -1

  readonly property var settings: service ? service.settings : ({})
  readonly property int firstWeekday: Number(settings.firstWeekday) >= 0 ? Number(settings.firstWeekday) : Qt.locale().firstDayOfWeek % 7
  readonly property int rowCount: previewRows >= 6 ? previewRows : Math.max(6, Math.min(10, Number(settings.calendarRows || 6)))
  readonly property var gridDays: CalendarLogic.continuousGrid(viewYear, viewMonth, rowCount, firstWeekday, selectedKey, CalendarLogic.dateKey(today))
  readonly property var agenda: service ? CalendarLogic.agendaDays(service.visibleOccurrences, selectedKey, Number(settings.agendaDays || 0), settings.showEmptyDays === true, service.calendars) : []
  readonly property var agendaRows: CalendarLogic.flattenAgenda(agenda)
  readonly property var detailView: {
    var occurrence = detailOccurrence || {}
    var start = occurrence.start || { kind: "date", value: "" }
    var end = occurrence.end || { kind: "date", value: "" }
    var organizer = occurrence.organizer || {}
    var attendees = Array.isArray(occurrence.attendees) ? occurrence.attendees : []
    var attendeeNames = attendees.map(function(person) { return person.name || person.email || "" }).filter(Boolean)
    var dateText = ""
    if (detailOccurrence) {
      dateText = start.kind === "date" ? "All day"
        : Qt.formatDateTime(CalendarLogic.localDate(start), "dddd d MMMM · HH:mm") + "–" + Qt.formatTime(CalendarLogic.localDate(end), "HH:mm")
    }
    return {
      present: !!detailOccurrence,
      title: String(occurrence.title || ""),
      dateText: dateText,
      calendarName: root.calendarName(occurrence.calendarId),
      calendarColor: root.calendarColor(occurrence.calendarId),
      location: String(occurrence.location || ""),
      locationLink: CalendarLogic.firstLink(occurrence.location),
      recurrenceText: CalendarLogic.recurrenceSummary(occurrence.recurrence),
      organizerText: occurrence.organizer ? String(organizer.name || organizer.email || "") : "",
      attendeesText: (attendeesExpanded ? attendeeNames : attendeeNames.slice(0, 5)).join("\n"),
      attendeeCount: attendeeNames.length,
      notes: String(occurrence.notes || ""),
      status: CalendarLogic.statusSummary(occurrence.status),
      eventLink: CalendarLogic.firstLink(occurrence.url),
      joinLink: MeetingLogic.meetingLink(occurrence),
      sourceWritable: occurrence.sourceWritable === true,
      recurrenceId: String(occurrence.recurrenceId || "")
    }
  }
  readonly property var detailFacts: [
    { label: "Location", value: detailView.location },
    { label: "Repeats", value: detailView.recurrenceText },
    { label: "Organizer", value: detailView.organizerText },
    { label: "Status", value: detailView.status }
  ].filter(function(item) { return !!item.value })
  readonly property string focusedScreenName: Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
  readonly property var targetScreen: {
    var screens = Quickshell.screens || []
    var requestedName = targetScreenName || focusedScreenName
    for (var i = 0; i < screens.length; i++) if (String(screens[i].name || "") === requestedName) return screens[i]
    return screens.length ? screens[0] : null
  }
  readonly property int cellHeight: Style.space(34)
  readonly property int panelWidth: Style.space(430)
  readonly property string barPosition: shell && shell.bar ? String(shell.bar.position || "top") : "top"
  readonly property int barSize: shell && shell.bar ? Number(shell.bar.barSize || 0) : 0

  function payloadObject(payloadJson) {
    if (!payloadJson) return {}
    try { return JSON.parse(String(payloadJson)) || {} } catch (error) { return {} }
  }

  function rebuildAgendaModel() {
    agendaModel.clear()
    for (var i = 0; i < agendaRows.length; i++) agendaModel.append(agendaRows[i])
  }

  function open(payloadJson) {
    var payload = payloadObject(payloadJson)
    if (!pinned) {
      targetScreenName = payload.screen ? String(payload.screen) : focusedScreenName
      var payloadX = Number(payload.anchorX)
      var payloadY = Number(payload.anchorY)
      hasAnchor = payload.anchorX !== undefined && payload.anchorY !== undefined
        && isFinite(payloadX) && isFinite(payloadY) && payloadX >= 0 && payloadY >= 0
      if (hasAnchor) {
        anchorX = payloadX
        anchorY = payloadY
      }
    }
    var openingKey = CalendarLogic.openingDate(CalendarLogic.dateKey(new Date()), hiddenSince, Date.now(), payload.date, selectedKey)
    if (openingKey !== selectedKey || (payload.date && CalendarLogic.parseDateKey(payload.date))) selectDate(openingKey, true)
    opened = true
    hiddenSince = 0
    mode = payload.mode === "context" ? "context" : "calendar"
    if (payload.itemId && service) {
      for (var i = 0; i < service.occurrences.length; i++) {
        var occurrence = service.occurrences[i]
        if (String(occurrence.itemId || "") === String(payload.itemId)
            && String(occurrence.recurrenceId || "") === String(payload.recurrenceId || "")) {
          detailOccurrence = occurrence
          attendeesExpanded = false
          mode = "details"
          break
        }
      }
    }
    if (service) service.refreshForDate(selectedKey)
    Qt.callLater(function() { keyScope.forceActiveFocus() })
  }

  function openContext(payloadJson) {
    open(payloadJson)
    mode = "context"
    return "opened"
  }

  function close() {
    opened = false
    hiddenSince = Date.now()
    mode = "calendar"
    pendingDelete = null
    if (service) service.clearViewAnchor()
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(pluginId)
    else close()
  }

  function toggleFromBar(payloadJson) {
    var payload = payloadObject(payloadJson)
    var requested = String(payload.screen || "")
    if (pinned && requested && requested !== targetScreenName) return "pinned"
    if (!pinned && requested && requested !== targetScreenName) {
      targetScreenName = requested
      anchorX = Number(payload.anchorX || 0)
      anchorY = Number(payload.anchorY || 0)
      hasAnchor = true
      return "moved"
    }
    requestClose()
    return "closed"
  }

  function selectDate(key, revealMonth) {
    var date = CalendarLogic.parseDateKey(key)
    if (!date) return
    selectedKey = key
    if (revealMonth) { viewYear = date.getFullYear(); viewMonth = date.getMonth() }
    if (opened && service) service.refreshForDate(key)
  }

  function goToday() {
    today = new Date()
    selectDate(CalendarLogic.dateKey(today), true)
  }

  function repeatCount() {
    var value = Number(repeatDigits || "1")
    repeatDigits = ""
    repeatExpiry.stop()
    return Math.max(1, Math.min(999, value || 1))
  }

  function moveDays(delta) {
    var date = CalendarLogic.parseDateKey(selectedKey) || new Date()
    selectDate(CalendarLogic.dateKey(CalendarLogic.addDays(date, delta * repeatCount())), true)
  }

  function moveMonths(delta) {
    selectDate(CalendarLogic.monthNavigationTarget(viewYear, viewMonth, delta * repeatCount(), today), true)
  }

  function changeRows(delta) {
    var count = repeatCount()
    service.persistSettings({ calendarRows: CalendarLogic.adjustRows(rowCount, delta, count) })
  }

  function toggleSetting(key) {
    var patch = {}
    patch[key] = settings[key] !== true
    service.persistSettings(patch)
  }

  function confirmDisable() {
    confirmDialog.message = "Restore the stock Omarchy clock and disable Itsy Calendar? Settings and calendar data will be kept."
    confirmDialog.confirmText = "Disable"
    confirmDialog.disableAction = true
    confirmDialog.opened = true
  }

  function showDateInfo() {
    var events = service ? CalendarLogic.occurrencesForDate(service.visibleOccurrences, selectedKey) : []
    errorMessage = Qt.formatDate(CalendarLogic.parseDateKey(selectedKey), "dddd d MMMM yyyy") + (events.length ? "\n" + events.length + (events.length === 1 ? " event" : " events") : "\nNo events")
    errorDialog.opened = true
  }

  function handleKey(event) {
    if (confirmDialog.opened) { event.accepted = confirmDialog.handleKey(event); return }
    if (mode !== "calendar") {
      if (event.key === Qt.Key_Escape) { mode = "calendar"; keyScope.forceActiveFocus(); event.accepted = true }
      return
    }
    var text = String(event.text || "")
    if (/^[0-9]$/.test(text) && (repeatDigits.length || text !== "0")) {
      repeatDigits = (repeatDigits + text).slice(0, 3); repeatExpiry.restart(); event.accepted = true; return
    }
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0
    var alt = (event.modifiers & Qt.AltModifier) !== 0
    var noMods = !ctrl && !shift && !alt
    if (ctrl && !shift && !alt && event.key === Qt.Key_J) {
      if (service) service.joinFirst(); event.accepted = true
    } else if (ctrl && !shift && !alt && event.key === Qt.Key_K) { changeRows(-1); event.accepted = true }
    else if (ctrl && shift && !alt && event.key === Qt.Key_J) { changeRows(1); event.accepted = true }
    else if (ctrl && !shift && !alt && event.key === Qt.Key_N) { showCreate(); event.accepted = true }
    else if (ctrl && !shift && !alt && event.key === Qt.Key_O) { if (service) service.openExternal(selectedKey, null); event.accepted = true }
    else if (ctrl && !shift && !alt && event.key === Qt.Key_Q) { confirmDisable(); event.accepted = true }
    else if (ctrl && !shift && !alt && event.key === Qt.Key_Comma) { mode = "settings"; event.accepted = true }
    else if (ctrl && shift && !alt && event.key === Qt.Key_T) { mode = "goto"; Qt.callLater(function() { gotoField.forceActiveFocus() }); event.accepted = true }
    else if (ctrl && alt && !shift && event.key === Qt.Key_R) { if (service) service.refresh(); event.accepted = true }
    else if (noMods && text.toLowerCase() === "w") { toggleSetting("weekNumbers"); event.accepted = true }
    else if (noMods && text === ".") { toggleSetting("showLocations"); event.accepted = true }
    else if (noMods && text.toLowerCase() === "p") { service.persistSettings({ pinned: !pinned }); event.accepted = true }
    else if (event.key === Qt.Key_Space && noMods) { repeatDigits = ""; goToday(); event.accepted = true }
    else if (noMods && text === "h" || shift && event.key === Qt.Key_Left) { moveDays(-1); event.accepted = true }
    else if (noMods && text === "l" || shift && event.key === Qt.Key_Right) { moveDays(1); event.accepted = true }
    else if (noMods && text === "k" || shift && event.key === Qt.Key_Up) { moveDays(-7); event.accepted = true }
    else if (noMods && text === "j" || shift && event.key === Qt.Key_Down) { moveDays(7); event.accepted = true }
    else if (shift && event.key === Qt.Key_H) { moveMonths(-1); event.accepted = true }
    else if (shift && event.key === Qt.Key_L) { moveMonths(1); event.accepted = true }
    else if (shift && event.key === Qt.Key_J) { moveMonths(12); event.accepted = true }
    else if (shift && event.key === Qt.Key_K) { moveMonths(-12); event.accepted = true }
    else if (noMods && event.key === Qt.Key_Left) { moveMonths(-1); event.accepted = true }
    else if (noMods && event.key === Qt.Key_Right) { moveMonths(1); event.accepted = true }
    else if (noMods && event.key === Qt.Key_Down) { moveMonths(12); event.accepted = true }
    else if (noMods && event.key === Qt.Key_Up) { moveMonths(-12); event.accepted = true }
    else if (text === "#") { showDateInfo(); event.accepted = true }
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { showCreate(); event.accepted = true }
    else if (event.key === Qt.Key_Escape) { requestClose(); event.accepted = true }
  }

  function showCreate() {
    if (!service || !CalendarLogic.isWritableCalendar(service.calendars, settings.creationCalendar)) { errorMessage = "Choose a current writable Creation Calendar in Settings before creating an event."; errorDialog.opened = true; return }
    var selected = CalendarLogic.parseDateKey(selectedKey) || new Date()
    var current = new Date()
    var defaults = CalendarLogic.creationDefaults(CalendarLogic.dateKey(selected), current)
    createTitle.text = ""
    createLocation.text = ""
    createUrl.text = ""
    createNotes.text = ""
    createAllDay.checked = false
    createStart.text = defaults.start
    createEnd.text = defaults.end
    createRecurrence.value = "none"
    createUntil.text = ""
    createAlarm.value = "none"
    createCalendar.value = String(settings.creationCalendar)
    mode = "create"
    Qt.callLater(function() { createTitle.forceActiveFocus() })
  }

  function localDateTimeValue(text) {
    return CalendarLogic.localDateTimeValue(text, service ? service.localTimezone : "")
  }

  function saveCreatedEvent() {
    var title = createTitle.text.trim()
    if (!title) return
    if (!service || !CalendarLogic.isWritableCalendar(service.calendars, createCalendar.value)) { errorMessage = "The selected Creation Calendar is no longer writable or available. Choose another calendar in Settings."; errorDialog.opened = true; return }
    var start, end
    if (createAllDay.checked) {
      var startDate = String(createStart.text).slice(0, 10), endDate = String(createEnd.text).slice(0, 10)
      if (!CalendarLogic.parseDateKey(startDate) || !CalendarLogic.parseDateKey(endDate)) return
      start = { kind: "date", value: startDate, tzid: null }
      end = { kind: "date", value: CalendarLogic.dateKey(CalendarLogic.addDays(CalendarLogic.parseDateKey(endDate), 1)), tzid: null }
    } else {
      if (!CalendarLogic.engineTimezone(service.localTimezone)) { errorMessage = "The Calendar Engine has not reported the local IANA timezone. Refresh calendars or run Doctor, then try again."; errorDialog.opened = true; return }
      start = localDateTimeValue(createStart.text); end = localDateTimeValue(createEnd.text)
      if (!start || !end || new Date(end.value) <= new Date(start.value)) return
    }
    var recurrence = null
    if (createRecurrence.value !== "none") {
      var choice = createRecurrence.value
      var untilText = createUntil.text.trim()
      if (untilText && !CalendarLogic.parseDateKey(untilText)) { errorMessage = "Recurrence end must be a valid YYYY-MM-DD date."; errorDialog.opened = true; return }
      var timedUntil = untilText && !createAllDay.checked ? localDateTimeValue(untilText + " 23:59") : null
      if (untilText && !createAllDay.checked && !timedUntil) { errorMessage = "The recurrence end could not be represented in the local timezone."; errorDialog.opened = true; return }
      var untilValue = CalendarLogic.recurrenceUntil(untilText, createAllDay.checked, timedUntil ? timedUntil.value : "")
      recurrence = { frequency: choice === "fortnightly" ? "weekly" : choice, interval: choice === "fortnightly" ? 2 : 1, until: untilValue }
    }
    var alarm = createAlarm.value === "none" ? null : Number(createAlarm.value)
    service.applyMutation({
      type: "create",
      calendarId: String(createCalendar.value),
      event: {
        title: title, start: start, end: end,
        location: createLocation.text.trim(), url: /^(https?|mailto):[^\s]+$/i.test(createUrl.text.trim()) ? createUrl.text.trim() : null,
        notes: createNotes.text.trim(), recurrence: recurrence,
        alarmMinutesBefore: alarm
      }
    }, function(ok, data, message) {
      if (ok) { root.mode = "calendar"; keyScope.forceActiveFocus() }
      else { root.errorMessage = message; errorDialog.opened = true }
    })
  }

  function calendarColor(id) {
    if (!service) return Color.accent
    for (var i = 0; i < service.calendars.length; i++) if (service.calendars[i].calendarId === id) return service.calendars[i].color || Color.accent
    return Color.accent
  }

  function calendarName(id) {
    if (!service) return ""
    for (var i = 0; i < service.calendars.length; i++) if (service.calendars[i].calendarId === id) return String(service.calendars[i].name || "")
    return ""
  }

  function persistStructuredCommand(key, executable, argumentText) {
    var path = String(executable || "").trim()
    if (!path) { var cleared = {}; cleared[key] = null; service.persistSettings(cleared); return }
    if (path.charAt(0) !== "/") { errorMessage = "Command executables must be absolute paths."; errorDialog.opened = true; return }
    var argumentsValue = []
    try { argumentsValue = JSON.parse(String(argumentText || "[]")) } catch (error) { errorMessage = "Arguments must be a JSON array of strings."; errorDialog.opened = true; return }
    if (!Array.isArray(argumentsValue) || argumentsValue.some(function(value) { return typeof value !== "string" })) { errorMessage = "Arguments must be a JSON array of strings."; errorDialog.opened = true; return }
    var patch = {}; patch[key] = { executable: path, arguments: argumentsValue }; service.persistSettings(patch)
  }

  function persistExternalUrl(value) {
    var template = String(value || "").trim()
    if (!template) { service.persistSettings({ externalCalendar: null }); return }
    if (!/^https?:\/\/[^\s]+$/i.test(template)) { errorMessage = "External Calendar URL templates must use http or https."; errorDialog.opened = true; return }
    service.persistSettings({ externalCalendar: { urlTemplate: template } })
  }

  function confirmShortcut(value) {
    var normalized = CalendarLogic.normalizeShortcut(value)
    if (!normalized) { errorMessage = "Use one or more of SUPER, CTRL, ALT, SHIFT and one letter, digit, or F1–F12 key."; errorDialog.opened = true; return }
    pendingShortcut = normalized
    confirmDialog.message = "Replace the global Itsy Calendar shortcut with “" + normalized + "”?"
    confirmDialog.confirmText = "Apply Shortcut"
    confirmDialog.shortcutAction = true
    confirmDialog.opened = true
  }

  function showDetails(occurrence) { detailOccurrence = occurrence; attendeesExpanded = false; mode = "details" }
  function copyOccurrence(occurrence) {
    if (!occurrence || copyProc.running) return
    var interval = occurrence.start.kind === "date" ? occurrence.start.value
      : Qt.formatDateTime(CalendarLogic.localDate(occurrence.start), "yyyy-MM-dd HH:mm") + "–" + Qt.formatTime(CalendarLogic.localDate(occurrence.end), "HH:mm")
    copyProc.payload = [occurrence.title || "Untitled", interval, occurrence.location || "", occurrence.url || "", occurrence.notes || ""].filter(function(value) { return String(value).length }).join("\n")
    copyProc.stdinEnabled = true
    copyProc.command = ["wl-copy"]
    copyProc.running = true
  }
  function copyDetails() { copyOccurrence(detailOccurrence) }
  function openUri(value) {
    var link = CalendarLogic.firstLink(value)
    if (link) Qt.openUrlExternally(link)
  }
  function askDelete(occurrence) { pendingDelete = occurrence; confirmDialog.confirmText = "Delete"; confirmDialog.message = occurrence.recurrenceId ? "Delete this occurrence? Choose Delete for this event only; Advanced deletion is available below." : "Delete “" + occurrence.title + "”?"; confirmDialog.opened = true }
  function askDeleteFuture(occurrence) { pendingDelete = occurrence; confirmDialog.deleteScope = "future"; confirmDialog.confirmText = "Delete Future"; confirmDialog.message = "Delete this and all future occurrences of “" + occurrence.title + "”?"; confirmDialog.opened = true }
  function deletePending(scope) {
    var item = pendingDelete
    if (!item || !service || deleteRunning) return
    deleteRunning = true
    service.applyMutation({ type: "delete", calendarId: item.calendarId, itemId: item.itemId, uid: item.uid, recurrenceId: item.recurrenceId || null, scope: scope || "occurrence" }, function(ok, data, message) {
      root.deleteRunning = false
      if (ok) {
        root.pendingDelete = null
        root.mode = "calendar"
        keyScope.forceActiveFocus()
      } else {
        root.errorMessage = message || "Calendar Engine refused to delete this event."
        errorDialog.opened = true
      }
    })
  }

  Connections {
    target: root.service
    function onShowDateRequested(dateKey) { root.selectDate(dateKey, true) }
  }

  ListModel { id: agendaModel; dynamicRoles: true }
  onAgendaRowsChanged: rebuildAgendaModel()
  Component.onCompleted: rebuildAgendaModel()

  Timer { id: repeatExpiry; interval: 3000; onTriggered: root.repeatDigits = "" }
  SystemClock {
    precision: SystemClock.Minutes
    onDateChanged: {
      if (CalendarLogic.dateKey(date) !== CalendarLogic.dateKey(root.today)) root.goToday()
      root.today = date
    }
  }
  Process {
    id: copyProc
    property string payload: ""
    onStarted: { write(payload); stdinEnabled = false }
  }

  PanelWindow {
    id: window
    screen: root.targetScreen
    visible: root.opened
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "itsy-calendar"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    anchors { top: true; bottom: true; left: true; right: true }
    mask: Region {
      item: root.pinned ? panelCard : null
      width: root.pinned ? 0 : window.width
      height: root.pinned ? 0 : window.height
      Region {
        intersection: Intersection.Subtract
        x: root.barPosition === "right" ? window.width - root.barSize - Style.gapsOut : 0
        y: root.barPosition === "bottom" ? window.height - root.barSize - Style.gapsOut : 0
        width: root.pinned ? 0 : ((root.barPosition === "left" || root.barPosition === "right") ? root.barSize + Style.gapsOut : window.width)
        height: root.pinned ? 0 : ((root.barPosition === "top" || root.barPosition === "bottom") ? root.barSize + Style.gapsOut : window.height)
      }
    }

    MouseArea {
      anchors.fill: parent
      enabled: !root.pinned
      onClicked: root.requestClose()
    }

    FocusScope {
      id: keyScope
      focus: true
      anchors.fill: parent
      Keys.onPressed: event => root.handleKey(event)

      BorderSurface {
        id: panelCard
        readonly property real activePageHeight: {
          if (root.mode === "details") return detailsPage.implicitHeight
          if (root.mode === "create") return createColumn.implicitHeight
          if (root.mode === "goto") return gotoColumn.implicitHeight
          if (root.mode === "settings") return settingsColumn.implicitHeight
          if (root.mode === "context") return contextColumn.implicitHeight
          return calendarPage.implicitHeight
        }
        width: Math.min(root.panelWidth, window.width - Style.space(20))
        height: Math.min(window.height - Style.space(56), activePageHeight + Style.space(28))
        x: root.barPosition === "left" ? root.barSize + Style.gapsOut
          : root.barPosition === "right" ? window.width - width - root.barSize - Style.gapsOut
          : root.hasAnchor ? Math.max(Style.gapsOut, Math.min(window.width - width - Style.gapsOut, Math.round(root.anchorX - width / 2)))
          : Math.round((window.width - width) / 2)
        y: root.barPosition === "bottom" ? window.height - height - root.barSize - Style.gapsOut
          : root.barPosition === "top" ? root.barSize + Style.gapsOut
          : root.hasAnchor ? Math.max(Style.gapsOut, Math.min(window.height - height - Style.gapsOut, Math.round(root.anchorY - height / 2)))
          : Math.round((window.height - height) / 2)
        color: Color.popups.background
        borderSpec: Border.surfaceSpec("popups", "border", Color.popups.border, Style.normalBorderWidth)
        padding: Style.space(14)
        radius: Style.cornerRadius
        Accessible.name: "Itsy Calendar panel"
        Accessible.role: Accessible.Pane

        MouseArea { anchors.fill: parent; onClicked: mouse => mouse.accepted = true }

        StackLayout {
          id: contentStack
          anchors { fill: parent; margins: panelCard.padding }
          currentIndex: ["calendar", "details", "create", "goto", "settings", "context"].indexOf(root.mode)

          Item {
            implicitHeight: calendarPage.implicitHeight
            Column {
              id: calendarPage
              readonly property real gridSpacing: Style.space(2)
              readonly property real weekColumnWidth: root.settings.weekNumbers === true ? Style.space(25) : 0
              readonly property real dayCellWidth: {
                var weekGap = weekColumnWidth > 0 ? gridSpacing : 0
                var available = width - weekColumnWidth - weekGap - gridSpacing * 6
                return Math.max(Style.space(32), available / 7)
              }
              width: parent.width
              spacing: Style.space(8)

              RowLayout {
                width: parent.width
                Text { Layout.fillWidth: true; text: Qt.formatDate(new Date(root.viewYear, root.viewMonth, 1), "MMMM yyyy"); color: Color.foreground; font.family: Style.font.family; font.pixelSize: Style.font.title; font.bold: true }
                Button { text: "‹"; tooltipText: "Previous month"; focusable: true; Accessible.name: "Previous month"; onClicked: root.moveMonths(-1) }
                Button { text: "Today"; focusable: true; onClicked: root.goToday() }
                Button { text: "›"; tooltipText: "Next month"; focusable: true; Accessible.name: "Next month"; onClicked: root.moveMonths(1) }
              }
              Text { width: parent.width; visible: root.service && root.service.shortcutError !== ""; text: root.service ? root.service.shortcutError : ""; color: Color.urgent; wrapMode: Text.WordWrap }

              Row {
                width: parent.width
                spacing: calendarPage.gridSpacing
                Item { visible: root.settings.weekNumbers === true; width: Style.space(25); height: Style.space(20); Text { anchors.centerIn: parent; text: "W"; color: Util.alpha(Color.foreground, 0.55); font.pixelSize: Style.font.caption } }
                Repeater {
                  model: 7
                  Item {
                    required property int index
                    width: calendarPage.dayCellWidth; height: Style.space(20)
                    Text { anchors.centerIn: parent; text: Qt.locale().dayName(((root.firstWeekday + parent.index) % 7) || 7, Locale.ShortFormat).replace(/\.$/, "").toUpperCase(); color: Util.alpha(Color.foreground, 0.7); font.family: Style.font.family; font.pixelSize: Style.font.caption }
                  }
                }
              }

              Row {
                width: parent.width
                spacing: calendarPage.gridSpacing
                Column {
                  visible: root.settings.weekNumbers === true
                  spacing: Style.space(2)
                  Repeater {
                    model: root.rowCount
                    Item { required property int index; width: Style.space(25); height: root.cellHeight; Text { anchors.centerIn: parent; text: root.gridDays[parent.index * 7].isoWeek; color: Util.alpha(Color.foreground, 0.5); font.pixelSize: Style.font.caption } }
                  }
                }
                Grid {
                  id: calendarGrid
                  columns: 7; spacing: calendarPage.gridSpacing
                  DragHandler {
                    target: null
                    acceptedButtons: Qt.LeftButton
                    onActiveChanged: if (!active && Math.abs(activeTranslation.x) > Style.space(50)) root.moveMonths(activeTranslation.x > 0 ? -1 : 1)
                  }
                  Repeater {
                    model: root.gridDays
                    DayCell {
                      required property var modelData
                      required property int index
                      width: calendarPage.dayCellWidth; height: root.cellHeight
                      dayData: modelData
                      highlightedColumn: Array.isArray(root.settings.highlightedWeekdays) && root.settings.highlightedWeekdays.indexOf(modelData.date.getDay()) !== -1
                      dots: root.settings.eventDots === false || !root.service ? [] : CalendarLogic.dotColors(root.service.visibleOccurrences, root.service.calendars, modelData.key, root.settings.coloredDots !== false)
                      tooltipText: root.service ? CalendarLogic.tooltip(root.service.visibleOccurrences, modelData.key) : ""
                      eventHovered: root.hoverOccurrence ? CalendarLogic.occurrenceCoversDate(root.hoverOccurrence, modelData.key) : false
                      outlineTop: root.settings.currentMonthOutline !== false && modelData.inMonth && (index < 7 || !root.gridDays[index - 7].inMonth)
                      outlineBottom: root.settings.currentMonthOutline !== false && modelData.inMonth && (index + 7 >= root.gridDays.length || !root.gridDays[index + 7].inMonth)
                      outlineLeft: root.settings.currentMonthOutline !== false && modelData.inMonth && (index % 7 === 0 || !root.gridDays[index - 1].inMonth)
                      outlineRight: root.settings.currentMonthOutline !== false && modelData.inMonth && (index % 7 === 6 || !root.gridDays[index + 1].inMonth)
                      onSelected: root.selectDate(modelData.key, false)
                      onCreateRequested: { root.selectDate(modelData.key, false); root.showCreate() }
                    }
                  }
                }
              }

              Item {
                width: parent.width; height: Style.space(10)
                Accessible.name: "Calendar rows resize handle, " + root.rowCount + " rows"
                Accessible.role: Accessible.Slider
                Rectangle { anchors.centerIn: parent; width: Style.space(42); height: Style.space(2); radius: height / 2; color: Util.alpha(Color.foreground, 0.42) }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.SizeVerCursor
                  property real pressY: 0
                  property int initialRows: 6
                  onPressed: function(mouse) { pressY = mouse.y; initialRows = root.rowCount; root.previewRows = initialRows }
                  onPositionChanged: function(mouse) { if (pressed) root.previewRows = Math.max(6, Math.min(10, initialRows + Math.round((mouse.y - pressY) / root.cellHeight))) }
                  onReleased: { root.service.persistSettings({ calendarRows: root.previewRows }); root.previewRows = -1 }
                  onCanceled: root.previewRows = -1
                }
              }

              RowLayout {
                width: parent.width
                Button { text: "New Event"; iconText: "+"; focusable: true; onClicked: root.showCreate() }
                Item { Layout.fillWidth: true }
                Button { text: root.pinned ? "Unpin" : "Pin"; iconText: root.pinned ? "󰐃" : "󰐂"; focusable: true; onClicked: root.service.persistSettings({ pinned: !root.pinned }) }
                Button { visible: !!root.settings.externalCalendar; text: "Calendar"; focusable: true; onClicked: if (root.service) root.service.openExternal(root.selectedKey, null) }
                Button { text: root.service && root.service.updateAvailable ? "Options •" : "Options"; focusable: true; onClicked: root.mode = "settings" }
              }

              Rectangle {
                visible: root.service && root.service.syncError !== ""
                width: parent.width; height: syncBannerRow.implicitHeight + Style.space(10); radius: Style.cornerRadius; color: Util.alpha(Color.urgent, 0.12)
                RowLayout {
                  id: syncBannerRow
                  anchors { fill: parent; margins: Style.space(5) }
                  Text { Layout.fillWidth: true; text: "Sync failed"; color: Color.urgent; font.bold: true }
                  Button { text: "Details"; onClicked: { root.errorMessage = root.service.syncError; errorDialog.opened = true } }
                  Button { text: "Retry"; onClicked: root.service.retrySync() }
                }
              }
              Rectangle {
                visible: root.service && root.service.engineError !== ""
                width: parent.width; height: engineBannerRow.implicitHeight + Style.space(10); radius: Style.cornerRadius; color: Util.alpha(Color.urgent, 0.12)
                RowLayout {
                  id: engineBannerRow
                  anchors { fill: parent; margins: Style.space(5) }
                  Text { Layout.fillWidth: true; text: "Calendar Engine unavailable"; color: Color.urgent; font.bold: true }
                  Button { text: "Details"; onClicked: { root.errorMessage = root.service.engineError; errorDialog.opened = true } }
                  Button { text: "Repair…"; onClicked: { confirmDialog.message = "Download and verify the Calendar Engine required by this plugin version?"; confirmDialog.confirmText = "Install Engine"; confirmDialog.installAction = true; confirmDialog.opened = true } }
                }
              }
              Text { visible: root.service && root.service.syncRunning && root.service.syncUserVisible; text: "Syncing…"; color: Util.alpha(Color.foreground, 0.65) }

              ListView {
                id: agendaList
                width: parent.width
                implicitHeight: Math.min(Style.space(265), contentHeight)
                height: implicitHeight
                visible: count > 0
                clip: true
                reuseItems: true
                model: agendaModel
                section.property: "section"
                section.criteria: ViewSection.FullString
                section.labelPositioning: ViewSection.InlineLabels | ViewSection.CurrentLabelAtStart
                section.delegate: Rectangle {
                  required property string section
                  width: agendaList.width
                  height: heading.implicitHeight + Style.space(12)
                  color: Color.popups.background
                  z: 2
                  Text {
                    id: heading
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
                    text: parent.section === CalendarLogic.dateKey(root.today) ? "TODAY" : (parent.section === CalendarLogic.dateKey(CalendarLogic.addDays(root.today, 1)) ? "TOMORROW" : Qt.formatDate(CalendarLogic.parseDateKey(parent.section), "dddd d MMMM").toUpperCase())
                    color: Util.alpha(Color.foreground, 0.62); font.family: Style.font.family; font.pixelSize: Style.font.caption; font.bold: true
                  }
                }
                delegate: Item {
                  id: agendaDelegate
                  required property string key
                  required property var occurrence
                  width: agendaList.width
                  height: occurrence ? row.implicitHeight : Style.space(24)
                  Text { visible: !agendaDelegate.occurrence; anchors.verticalCenter: parent.verticalCenter; text: "—"; color: Util.alpha(Color.foreground, 0.45) }
                  AgendaRow {
                    id: row
                    visible: !!agendaDelegate.occurrence
                    width: parent.width
                    occurrence: agendaDelegate.occurrence || ({ start: { kind: "date", value: agendaDelegate.key }, end: { kind: "date", value: agendaDelegate.key }, attendees: [] })
                    calendarColor: root.calendarColor(occurrence.calendarId)
                    showLocation: root.settings.showLocations === true
                    keepJoinAfterEnd: root.settings.keepMeetingJoinAfterEnd === true
                    showDetailOnHover: root.settings.detailOnHover === true
                    participation: CalendarLogic.participationState(occurrence, root.settings.myCalendarEmails)
                    now: root.today
                    onOpened: root.showDetails(agendaDelegate.occurrence)
                    onDoubleClicked: if (root.service) root.service.openExternal(agendaDelegate.key, agendaDelegate.occurrence)
                    onJoinRequested: link => root.service.openMeeting(link)
                    onContextRequested: {
                      root.agendaContextOccurrence = agendaDelegate.occurrence
                      agendaMenu.popup()
                    }
                    onHoverChanged: function(hovered) { root.hoverOccurrence = hovered ? agendaDelegate.occurrence : null }
                  }
                }
              }
            }
          }

          Item {
            id: detailsPage
            implicitHeight: Math.min(detailsColumn.implicitHeight, window.height - Style.space(84))
            QQC.ScrollView {
              id: detailsScroll
              anchors.fill: parent
              contentWidth: availableWidth
              contentHeight: detailsColumn.implicitHeight
              QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff
              Column {
                id: detailsColumn
                width: detailsScroll.availableWidth
                spacing: Style.space(12)

                RowLayout {
                  width: parent.width
                  Button { text: "‹ Back"; focusable: true; onClicked: root.mode = "calendar" }
                  Item { Layout.fillWidth: true }
                  Rectangle { width: Style.space(7); height: width; radius: width / 2; color: root.detailView.calendarColor }
                  Text { text: root.detailView.calendarName.toUpperCase(); visible: text !== ""; color: Util.alpha(Color.foreground, 0.62); font.pixelSize: Style.font.caption; font.bold: true }
                }

                Text {
                  width: parent.width
                  text: root.detailView.present ? (root.detailView.title || "Untitled") : ""
                  color: Color.foreground
                  font.pixelSize: Style.font.title
                  font.bold: true
                  wrapMode: Text.WordWrap
                }
                Text { width: parent.width; text: root.detailView.dateText; color: Color.accent; wrapMode: Text.WordWrap }

                Row {
                  width: parent.width
                  spacing: Style.space(6)
                  Button {
                    visible: !!root.detailView.joinLink
                    text: "Join Meeting"
                    bordered: true
                    selected: true
                    focusable: true
                    onClicked: root.service.openMeeting(root.detailView.joinLink)
                  }
                  Button {
                    visible: !!root.detailView.locationLink && root.detailView.locationLink !== root.detailView.joinLink
                    text: "Open Location"
                    focusable: true
                    onClicked: root.openUri(root.detailView.locationLink)
                  }
                  Button {
                    visible: !!root.detailView.eventLink && root.detailView.eventLink !== root.detailView.joinLink && root.detailView.eventLink !== root.detailView.locationLink
                    text: "Open Event Link"
                    focusable: true
                    onClicked: root.openUri(root.detailView.eventLink)
                  }
                }

                Rectangle {
                  visible: root.detailFacts.length > 0
                  width: parent.width
                  height: visible ? detailsFacts.implicitHeight + Style.space(20) : 0
                  radius: Style.cornerRadius
                  color: Util.alpha(Color.foreground, 0.045)
                  Column {
                    id: detailsFacts
                    x: Style.space(10); y: Style.space(10)
                    width: parent.width - Style.space(20)
                    spacing: Style.space(10)
                    Repeater {
                      model: root.detailFacts
                      Column {
                        required property var modelData
                        width: detailsFacts.width
                        spacing: Style.space(2)
                        Text { text: parent.modelData.label.toUpperCase(); color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
                        Text { width: parent.width; text: parent.modelData.value; color: Color.foreground; wrapMode: Text.WordWrap }
                      }
                    }
                  }
                }

                Rectangle {
                  visible: !!root.detailView.attendeesText
                  width: parent.width
                  height: visible ? attendeeColumn.implicitHeight + Style.space(20) : 0
                  radius: Style.cornerRadius
                  color: Util.alpha(Color.foreground, 0.045)
                  Column {
                    id: attendeeColumn
                    x: Style.space(10); y: Style.space(10)
                    width: parent.width - Style.space(20)
                    spacing: Style.space(4)
                    Text { text: ("Attendees" + (root.detailView.attendeeCount ? " · " + root.detailView.attendeeCount : "")).toUpperCase(); color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
                    Text { width: parent.width; text: root.detailView.attendeesText; color: Color.foreground; wrapMode: Text.WordWrap }
                    Button {
                      visible: root.detailView.attendeeCount > 5
                      text: root.attendeesExpanded ? "Show fewer" : "Show all " + root.detailView.attendeeCount
                      leftAlign: true
                      focusable: true
                      onClicked: root.attendeesExpanded = !root.attendeesExpanded
                    }
                  }
                }

                Rectangle {
                  visible: !!root.detailView.notes
                  width: parent.width
                  height: visible ? notesColumn.implicitHeight + Style.space(20) : 0
                  radius: Style.cornerRadius
                  color: Util.alpha(Color.foreground, 0.045)
                  Column {
                    id: notesColumn
                    x: Style.space(10); y: Style.space(10)
                    width: parent.width - Style.space(20)
                    spacing: Style.space(4)
                    Text { text: "NOTES"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
                    Text { width: parent.width; text: root.detailView.notes; color: Color.foreground; wrapMode: Text.WordWrap }
                  }
                }

                RowLayout {
                  width: parent.width
                  Button { text: "Copy"; focusable: true; onClicked: root.copyDetails() }
                  Button { text: "Open in Calendar"; visible: !!root.settings.externalCalendar; focusable: true; onClicked: root.service.openExternal(root.selectedKey, root.detailOccurrence) }
                  Item { Layout.fillWidth: true }
                  Button { text: root.deleteRunning ? "Deleting…" : "Delete"; visible: root.detailView.sourceWritable; enabled: !root.deleteRunning; focusable: true; onClicked: root.askDelete(root.detailOccurrence) }
                }
                Button { text: "Delete this and future occurrences"; visible: root.detailView.sourceWritable && !!root.detailView.recurrenceId; enabled: !root.deleteRunning; focusable: true; onClicked: root.askDeleteFuture(root.detailOccurrence) }
              }
            }
          }

          Item {
            implicitHeight: createColumn.implicitHeight
            QQC.ScrollView { id: createScroll; anchors.fill: parent; contentWidth: availableWidth; contentHeight: createColumn.implicitHeight; QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff; Column { id: createColumn; width: createScroll.availableWidth; spacing: Style.space(8)
              RowLayout {
                width: parent.width
                Button { text: "Cancel"; focusable: true; onClicked: root.mode = "calendar" }
                Text { Layout.fillWidth: true; text: "New Event"; color: Color.foreground; font.pixelSize: Style.font.title; font.bold: true }
              }
              TextField { id: createTitle; width: parent.width; placeholderText: "Title"; Accessible.name: "Event title" }
              TextField { id: createLocation; width: parent.width; placeholderText: "Location or video call"; Accessible.name: "Location or video call" }
              TextField { id: createUrl; width: parent.width; placeholderText: "URL"; Accessible.name: "Event URL" }
              TextField { id: createNotes; width: parent.width; placeholderText: "Notes"; Accessible.name: "Event notes" }
              Dropdown { id: createCalendar; width: parent.width; label: "Calendar"; value: String(root.settings.creationCalendar || ""); options: root.service ? root.service.calendars.filter(function(c){return c.writable}).map(function(c){return {value:c.calendarId,label:c.name}}) : [] }
              Toggle { id: createAllDay; width: parent.width; label: "All day"; checked: false; onClicked: checked = !checked }
              RowLayout {
                width: parent.width
                TextField { id: createStart; Layout.fillWidth: true; placeholderText: createAllDay.checked ? "YYYY-MM-DD" : "YYYY-MM-DD HH:mm"; Accessible.name: "Start" }
                TextField { id: createEnd; Layout.fillWidth: true; placeholderText: createAllDay.checked ? "YYYY-MM-DD" : "YYYY-MM-DD HH:mm"; Accessible.name: "End" }
              }
              Dropdown { id: createRecurrence; width: parent.width; label: "Recurrence"; value: "none"; options: [{value:"none",label:"None"},{value:"daily",label:"Daily"},{value:"weekly",label:"Weekly"},{value:"fortnightly",label:"Every two weeks"},{value:"monthly",label:"Monthly"},{value:"yearly",label:"Yearly"}]; onChanged: value = value }
              TextField { id: createUntil; width: parent.width; visible: createRecurrence.value !== "none"; placeholderText: "Recurrence end (YYYY-MM-DD), blank for never"; Accessible.name: "Recurrence end" }
              Dropdown { id: createAlarm; width: parent.width; label: "Alert"; value: "none"; options: [{value:"none",label:"None"},{value:"0",label:"At event time"},{value:"5",label:"5 minutes before"},{value:"15",label:"15 minutes before"},{value:"30",label:"30 minutes before"},{value:"60",label:"1 hour before"},{value:"1440",label:"1 day before"}]; onChanged: value = value }
              Button { width: parent.width; text: service && service.engineBusy ? "Saving…" : "Save"; enabled: createTitle.text.trim() !== "" && service && !service.engineBusy; focusable: true; onClicked: root.saveCreatedEvent() }
            } }
          }

          Item {
            implicitHeight: gotoColumn.implicitHeight
            Column {
              id: gotoColumn
              width: parent.width
              spacing: Style.space(10)
              Text { text: "Go to Date"; color: Color.foreground; font.pixelSize: Style.font.title; font.bold: true }
              TextField {
                id: gotoField
                width: parent.width
                placeholderText: "YYYY-MM-DD"
                Accessible.name: "Date"
                onAccepted: {
                  var key = root.service ? root.service.normalizeDateRequest(text) : ""
                  if (key) { root.selectDate(key, true); root.mode = "calendar" }
                }
              }
              RowLayout {
                width: parent.width
                Button { text: "Cancel"; onClicked: root.mode = "calendar" }
                Item { Layout.fillWidth: true }
                Button { text: "Go"; onClicked: { var key = root.service ? root.service.normalizeDateRequest(gotoField.text) : ""; if (key) { root.selectDate(key, true); root.mode = "calendar" } } }
              }
            }
          }

          Item {
            implicitHeight: settingsScroll.implicitHeight
            QQC.ScrollView { id: settingsScroll; anchors.fill: parent; contentWidth: availableWidth; contentHeight: settingsColumn.implicitHeight; QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff; Column { id: settingsColumn; width: settingsScroll.availableWidth; spacing: Style.space(8)
              RowLayout {
                width: parent.width
                Button { text: "‹ Back"; focusable: true; onClicked: root.mode = "calendar" }
                Text { Layout.fillWidth: true; text: "Settings"; color: Color.foreground; font.pixelSize: Style.font.title; font.bold: true }
                Button { text: "Check for Updates"; onClicked: root.service.checkUpdate(true) }
              }
              RowLayout {
                width: parent.width
                visible: root.service && root.service.updateAvailable
                Text { Layout.fillWidth: true; text: "Update available · " + root.service.runtimeState.update.availableVersion; color: Color.accent; font.bold: true }
                Button { text: "Review Update"; onClicked: root.service.openUpdateFlow() }
              }
              Dropdown { width: parent.width; label: "Agenda"; value: String(root.settings.agendaDays || 7); options: ["0","1","2","3","4","5","6","7","14","31"]; onChanged: root.service.persistSettings({ agendaDays: Number(value) }) }
              Dropdown { width: parent.width; label: "Calendar rows"; value: String(root.rowCount); options: ["6","7","8","9","10"]; onChanged: root.service.persistSettings({ calendarRows: Number(value) }) }
              Dropdown { width: parent.width; label: "First weekday"; value: String(root.settings.firstWeekday); options: [{value:"-1",label:"Locale default"},{value:"0",label:"Sunday"},{value:"1",label:"Monday"},{value:"2",label:"Tuesday"},{value:"3",label:"Wednesday"},{value:"4",label:"Thursday"},{value:"5",label:"Friday"},{value:"6",label:"Saturday"}]; onChanged: root.service.persistSettings({ firstWeekday: Number(value) }) }
              Dropdown { width: parent.width; label: "Clock icon"; value: String(root.settings.icon || "solid"); options: [{value:"solid",label:"Solid day of month"},{value:"outline",label:"Outline day of month"},{value:"calendar",label:"Calendar outline"},{value:"none",label:"No icon"}]; onChanged: root.service.persistSettings({ icon: value }) }
              TextField { width: parent.width; text: String(root.settings.format || ""); placeholderText: "Clock pattern"; Accessible.name: "Clock pattern"; onEditingFinished: root.service.persistSettings({ format: text }) }
              Dropdown { width: parent.width; label: "Text size"; value: String(root.settings.textSize || "small"); options: [{value:"small",label:"Small"},{value:"medium",label:"Medium"},{value:"large",label:"Large"}]; onChanged: root.service.persistSettings({ textSize: value }) }
              Toggle { width: parent.width; label: "Show month in clock"; checked: root.settings.showMonth === true; onClicked: root.service.persistSettings({ showMonth: !checked }) }
              Toggle { width: parent.width; label: "Show weekday in clock"; checked: root.settings.showWeekday === true; onClicked: root.service.persistSettings({ showWeekday: !checked }) }
              Toggle { width: parent.width; label: "ISO week numbers"; checked: root.settings.weekNumbers === true; onClicked: root.service.persistSettings({ weekNumbers: !checked }) }
              TextField { width: parent.width; text: Array.isArray(root.settings.highlightedWeekdays) ? root.settings.highlightedWeekdays.join(",") : ""; placeholderText: "Highlighted weekdays (0=Sun … 6=Sat)"; Accessible.name: "Highlighted weekdays"; onEditingFinished: root.service.persistSettings({ highlightedWeekdays: text.split(",").map(Number).filter(function(value){return value >= 0 && value <= 6}) }) }
              Toggle { width: parent.width; label: "Event dots"; checked: root.settings.eventDots !== false; onClicked: root.service.persistSettings({ eventDots: !checked }) }
              Toggle { width: parent.width; label: "Calendar-coloured dots"; checked: root.settings.coloredDots !== false; onClicked: root.service.persistSettings({ coloredDots: !checked }) }
              Toggle { width: parent.width; label: "Show locations"; checked: root.settings.showLocations === true; onClicked: root.service.persistSettings({ showLocations: !checked }) }
              Toggle { width: parent.width; label: "Show empty agenda days"; checked: root.settings.showEmptyDays === true; onClicked: root.service.persistSettings({ showEmptyDays: !checked }) }
              Toggle { width: parent.width; label: "Hourly sound"; checked: root.settings.hourlySound === true; onClicked: root.service.persistSettings({ hourlySound: !checked }) }
              Toggle { width: parent.width; label: "Meeting indicator"; checked: root.settings.meetingIndicator === true; onClicked: root.service.persistSettings({ meetingIndicator: !checked }) }
              Text { text: "CALENDARS"; color: Util.alpha(Color.foreground, 0.62); font.pixelSize: Style.font.caption; font.bold: true }
              Dropdown { width: parent.width; label: "Creation Calendar"; value: String(root.settings.creationCalendar || ""); options: root.service ? root.service.calendars.filter(function(c){return c.writable}).map(function(c){return {value:c.calendarId,label:c.name}}) : []; onChanged: root.service.persistSettings({ creationCalendar: value }) }
              Repeater { model: root.service ? root.service.calendars : []; Toggle { required property var modelData; width: parent.width; label: modelData.name; description: modelData.writable ? "Writable" : "Read only"; checked: Array.isArray(root.settings.trackedCalendars) && root.settings.trackedCalendars.indexOf(modelData.calendarId) !== -1; onClicked: { var ids = Array.isArray(root.settings.trackedCalendars) ? root.settings.trackedCalendars.slice() : []; var i=ids.indexOf(modelData.calendarId); if(i<0) ids.push(modelData.calendarId); else ids.splice(i,1); root.service.persistSettings({trackedCalendars:ids}) } } }
              Text { text: "ADVANCED"; color: Util.alpha(Color.foreground, 0.62); font.pixelSize: Style.font.caption; font.bold: true }
              Toggle { width: parent.width; label: "Outline current month"; checked: root.settings.currentMonthOutline !== false; onClicked: root.service.persistSettings({ currentMonthOutline: !checked }) }
              Toggle { width: parent.width; label: "Show event detail on hover"; checked: root.settings.detailOnHover === true; onClicked: root.service.persistSettings({ detailOnHover: !checked }) }
              TextField { width: parent.width; text: Array.isArray(root.settings.myCalendarEmails) ? root.settings.myCalendarEmails.join(", ") : ""; placeholderText: "My calendar emails (optional, comma-separated)"; Accessible.name: "My calendar email addresses"; onEditingFinished: root.service.persistSettings({ myCalendarEmails: CalendarLogic.normalizeEmailList(text) }) }
              Dropdown { width: parent.width; label: "Clock baseline offset"; value: String(root.settings.baselineOffset || 0); options: ["-2","-1","0","1","2"]; onChanged: root.service.persistSettings({ baselineOffset: Math.max(-2, Math.min(2, Number(value))) }) }
              TextField { width: parent.width; text: Array.isArray(root.settings.storeRoots) ? root.settings.storeRoots.join(", ") : ""; placeholderText: "Calendar Store roots (comma-separated absolute paths)"; Accessible.name: "Calendar Store roots"; onEditingFinished: root.service.persistSettings({ storeRoots: text.split(",").map(function(v){return v.trim()}).filter(function(v){return v.charAt(0)==="/"}) }) }
              TextField { id: externalUrlTemplate; width: parent.width; text: root.settings.externalCalendar && root.settings.externalCalendar.urlTemplate ? root.settings.externalCalendar.urlTemplate : ""; placeholderText: "External Calendar URL template (or use command below)"; Accessible.name: "External Calendar URL template"; onEditingFinished: if (text.trim() || !externalExecutable.text.trim()) root.persistExternalUrl(text) }
              TextField { id: externalExecutable; width: parent.width; text: root.settings.externalCalendar && root.settings.externalCalendar.executable ? root.settings.externalCalendar.executable : ""; placeholderText: "External Calendar executable (or use URL above)"; Accessible.name: "External Calendar executable" }
              TextField { id: externalArguments; width: parent.width; text: root.settings.externalCalendar ? JSON.stringify(root.settings.externalCalendar.arguments || []) : "[]"; placeholderText: "External Calendar argument array, e.g. [\"{date}\"]"; Accessible.name: "External Calendar arguments"; onEditingFinished: root.persistStructuredCommand("externalCalendar", externalExecutable.text, text) }
              TextField { id: syncExecutable; width: parent.width; text: root.settings.syncCommand ? root.settings.syncCommand.executable : ""; placeholderText: "Calendar Sync executable"; Accessible.name: "Calendar Sync executable" }
              TextField { id: syncArguments; width: parent.width; text: root.settings.syncCommand ? JSON.stringify(root.settings.syncCommand.arguments || []) : "[]"; placeholderText: "Calendar Sync argument array, e.g. [\"sync\"]"; Accessible.name: "Calendar Sync arguments"; onEditingFinished: root.persistStructuredCommand("syncCommand", syncExecutable.text, text) }
              Toggle { width: parent.width; label: "Keep Join active after meetings end"; checked: root.settings.keepMeetingJoinAfterEnd === true; onClicked: root.service.persistSettings({ keepMeetingJoinAfterEnd: !checked }) }
              Toggle { width: parent.width; label: "Check for updates every four days"; checked: root.settings.checkUpdates !== false; onClicked: root.service.persistSettings({ checkUpdates: !checked }) }
              RowLayout {
                width: parent.width
                TextField { id: shortcutField; Layout.fillWidth: true; text: String(root.settings.globalShortcut || "SUPER + CTRL + ALT + D"); placeholderText: "SUPER + CTRL + ALT + D"; Accessible.name: "Global shortcut" }
                Button { text: "Apply…"; focusable: true; onClicked: root.confirmShortcut(shortcutField.text) }
              }
              Text { width: parent.width; text: "Panel keys: Ctrl+J Join · Ctrl+K Remove Row · Ctrl+Shift+J Add Row · Ctrl+N New Event · Ctrl+O Open Calendar · Ctrl+, Settings · Ctrl+Shift+T Go to Date · Ctrl+Alt+R Refresh · Ctrl+Q Disable"; color: Util.alpha(Color.foreground, 0.62); wrapMode: Text.WordWrap; font.pixelSize: Style.font.caption }
              Button { width: parent.width; text: "Go to Date"; focusable: true; onClicked: root.mode = "goto" }
              Button { width: parent.width; text: "Sync Now"; visible: !!root.settings.syncCommand; focusable: true; onClicked: root.service.runSync(true) }
              Button { width: parent.width; text: "Date & Time Settings"; focusable: true; onClicked: Quickshell.execDetached(["omarchy-menu-timezone"]) }
              Button { width: parent.width; text: "Help"; focusable: true; onClicked: Quickshell.execDetached(["xdg-open", "https://www.mowglii.com/itsycal/help"]) }
              Button { width: parent.width; text: "About Itsy Calendar"; focusable: true; onClicked: { root.errorMessage = "Itsy Calendar " + (root.manifest ? root.manifest.version : "") + "\nAn Omarchy-native calendar inspired by Itsycal 0.15.12."; errorDialog.opened = true } }
              Button { width: parent.width; text: "Disable Itsy Calendar…"; foreground: Color.urgent; focusable: true; onClicked: root.confirmDisable() }
            } }
          }

          Item {
            implicitHeight: contextColumn.implicitHeight
            Column {
              id: contextColumn
              width: parent.width
              spacing: Style.space(6)
              Text { width: parent.width; text: "Itsy Calendar"; color: Color.foreground; font.pixelSize: Style.font.title; font.bold: true }
              Button { width: parent.width; text: "Settings"; focusable: true; onClicked: root.mode = "settings" }
              Button { width: parent.width; text: "Date & Time"; focusable: true; onClicked: { Quickshell.execDetached(["omarchy-menu-timezone"]); root.requestClose() } }
              Button { width: parent.width; text: "Disable Itsy Calendar…"; foreground: Color.urgent; focusable: true; onClicked: root.confirmDisable() }
            }
          }
        }

        QQC.Menu {
          id: agendaMenu
          QQC.MenuItem {
            text: "Open Calendar"
            enabled: !!root.settings.externalCalendar
            onTriggered: if (root.agendaContextOccurrence && root.service) root.service.openExternal(CalendarLogic.occurrenceStartKey(root.agendaContextOccurrence), root.agendaContextOccurrence)
          }
          QQC.MenuItem { text: "Copy"; onTriggered: root.copyOccurrence(root.agendaContextOccurrence) }
          QQC.MenuItem { text: "Delete…"; visible: root.agendaContextOccurrence && root.agendaContextOccurrence.sourceWritable === true; enabled: !root.deleteRunning; onTriggered: root.askDelete(root.agendaContextOccurrence) }
          onClosed: root.agendaContextOccurrence = null
        }

        ConfirmDialog {
          id: confirmDialog
          property bool disableAction: false
          property bool installAction: false
          property bool shortcutAction: false
          property string deleteScope: "occurrence"
          anchors.fill: parent
          onCanceled: { opened = false; disableAction = false; installAction = false; shortcutAction = false; deleteScope = "occurrence"; root.pendingDelete = null; root.pendingShortcut = "" }
          onConfirmed: {
            if (disableAction) root.service.disablePlugin()
            else if (installAction) root.service.installEngine()
            else if (shortcutAction) root.service.setGlobalShortcut(root.pendingShortcut)
            else root.deletePending(deleteScope)
            opened = false; disableAction = false; installAction = false; shortcutAction = false; deleteScope = "occurrence"; root.pendingShortcut = ""
          }
        }
        ConfirmDialog {
          id: errorDialog
          anchors.fill: parent
          cancelText: "Close"; confirmText: "Close"
          message: root.errorMessage
          onCanceled: opened = false
          onConfirmed: opened = false
        }
      }
    }
  }

  // A click on another monitor dismisses only an unpinned panel. Pinned state
  // deliberately keeps both the surface and its output fixed.
  Variants {
    model: root.opened && !root.pinned ? Quickshell.screens : []
    delegate: Component {
      PanelWindow {
        required property var modelData
        screen: modelData
        visible: root.opened && root.targetScreen && modelData.name !== root.targetScreen.name
        color: "transparent"; exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "itsy-calendar-dismiss"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors { top: true; bottom: true; left: true; right: true }
        mask: Region {
          width: parent.width
          height: parent.height
          Region {
            intersection: Intersection.Subtract
            x: root.barPosition === "right" ? parent.width - root.barSize - Style.gapsOut : 0
            y: root.barPosition === "bottom" ? parent.height - root.barSize - Style.gapsOut : 0
            width: (root.barPosition === "left" || root.barPosition === "right") ? root.barSize + Style.gapsOut : parent.width
            height: (root.barPosition === "top" || root.barPosition === "bottom") ? root.barSize + Style.gapsOut : parent.height
          }
        }
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.requestClose() }
      }
    }
  }
}
