import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Ui
import "../logic/CalendarLogic.js" as CalendarLogic

Item {
  id: root

  required property var host
  property real maximumHeight: 0
  property bool advancedExpanded: false
  property string calendarForm: ""
  property bool calendarFormBusy: false
  property string calendarFormError: ""

  implicitHeight: Math.min(headerColumn.implicitHeight + Style.space(10) + settingsColumn.implicitHeight, maximumHeight)

  function reset() {
    advancedExpanded = false
    calendarForm = ""
    calendarFormBusy = false
    calendarFormError = ""
    Qt.callLater(function() {
      if (settingsScroll.contentItem && settingsScroll.contentItem.contentY !== undefined) settingsScroll.contentItem.contentY = 0
    })
  }

  function openCalendarForm(form) {
    calendarForm = calendarForm === form ? "" : form
    calendarFormError = ""
  }

  function createLocalCalendar() {
    calendarFormBusy = true
    calendarFormError = ""
    host.service.createCalendar(localCalendarName.text, function(ok, message) {
      root.calendarFormBusy = false
      if (!ok) { root.calendarFormError = message; return }
      localCalendarName.text = ""
      root.calendarForm = ""
    })
  }

  function addUrlCalendar() {
    calendarFormBusy = true
    calendarFormError = ""
    host.service.addUrlCalendar(urlCalendarName.text, urlCalendarAddress.text, function(ok, message) {
      root.calendarFormBusy = false
      if (!ok) { root.calendarFormError = message; return }
      urlCalendarName.text = ""
      urlCalendarAddress.text = ""
      root.calendarForm = ""
    })
  }

  Column {
    id: headerColumn
    anchors { top: parent.top; left: parent.left; right: parent.right }
    spacing: Style.space(10)

    RowLayout {
      width: parent.width
      Button { text: "‹ Back"; focusable: true; onClicked: root.host.mode = "calendar" }
      Text { Layout.fillWidth: true; text: "Settings"; color: Color.foreground; font.pixelSize: Style.font.title; font.bold: true }
      Button { text: "Check"; tooltipText: "Check for updates"; onClicked: root.host.service.checkUpdate(true) }
    }
    RowLayout {
      width: parent.width
      visible: root.host.service && root.host.service.updateAvailable
      Text { Layout.fillWidth: true; text: "Update available · " + root.host.service.runtimeState.update.availableVersion; color: Color.accent; font.bold: true }
      Button { text: "Review"; onClicked: root.host.service.openUpdateFlow() }
    }
  }

  QQC.ScrollView {
    id: settingsScroll
    anchors { top: headerColumn.bottom; left: parent.left; right: parent.right; bottom: parent.bottom; topMargin: Style.space(10) }
    contentWidth: availableWidth
    contentHeight: settingsColumn.implicitHeight
    QQC.ScrollBar.horizontal.policy: QQC.ScrollBar.AlwaysOff

    Column {
      id: settingsColumn
      width: settingsScroll.availableWidth
      spacing: Style.space(10)

      SettingsSection {
        width: parent.width
        title: "Calendar"
        description: "Month view and agenda"
        Row {
          width: parent.width
          spacing: Style.space(6)
          Dropdown {
            width: (parent.width - parent.spacing) / 2
            label: "Agenda range"
            value: String(root.host.settings.agendaDays === undefined ? 7 : root.host.settings.agendaDays)
            options: [{value:"0",label:"Hidden"},{value:"1",label:"1 day"},{value:"2",label:"2 days"},{value:"3",label:"3 days"},{value:"4",label:"4 days"},{value:"5",label:"5 days"},{value:"6",label:"6 days"},{value:"7",label:"7 days"},{value:"14",label:"14 days"},{value:"31",label:"31 days"}]
            onChanged: root.host.service.persistSettings({ agendaDays: Number(value) })
          }
          Dropdown { width: (parent.width - parent.spacing) / 2; label: "Month rows"; value: String(root.host.rowCount); options: ["6","7","8","9","10"]; onChanged: root.host.service.persistSettings({ calendarRows: Number(value) }) }
        }
        Dropdown { width: parent.width; label: "Week starts on"; value: String(root.host.settings.firstWeekday); options: [{value:"-1",label:"Locale default"},{value:"0",label:"Sunday"},{value:"1",label:"Monday"},{value:"2",label:"Tuesday"},{value:"3",label:"Wednesday"},{value:"4",label:"Thursday"},{value:"5",label:"Friday"},{value:"6",label:"Saturday"}]; onChanged: root.host.service.persistSettings({ firstWeekday: Number(value) }) }
        SettingsToggle { width: parent.width; label: "ISO week numbers"; checked: root.host.settings.weekNumbers === true; onClicked: root.host.service.persistSettings({ weekNumbers: !checked }) }
        SettingsToggle { width: parent.width; label: "Outline current month"; checked: root.host.settings.currentMonthOutline !== false; onClicked: root.host.service.persistSettings({ currentMonthOutline: !checked }) }
        SettingsToggle { width: parent.width; label: "Event dots"; checked: root.host.settings.eventDots !== false; onClicked: root.host.service.persistSettings({ eventDots: !checked }) }
        SettingsToggle { width: parent.width; label: "Calendar-coloured dots"; checked: root.host.settings.coloredDots !== false; onClicked: root.host.service.persistSettings({ coloredDots: !checked }) }
        SettingsToggle { width: parent.width; label: "Show locations"; checked: root.host.settings.showLocations === true; onClicked: root.host.service.persistSettings({ showLocations: !checked }) }
        SettingsToggle { width: parent.width; label: "Show empty agenda days"; checked: root.host.settings.showEmptyDays === true; onClicked: root.host.service.persistSettings({ showEmptyDays: !checked }) }
      }

      SettingsSection {
        width: parent.width
        title: "Clock"
        description: "Appearance in the Omarchy bar"
        Row {
          width: parent.width
          spacing: Style.space(6)
          Dropdown { width: (parent.width - parent.spacing) / 2; label: "Icon"; value: String(root.host.settings.icon || "solid"); options: [{value:"solid",label:"Solid date"},{value:"outline",label:"Outline date"},{value:"calendar",label:"Calendar"},{value:"none",label:"None"}]; onChanged: root.host.service.persistSettings({ icon: value }) }
          Dropdown { width: (parent.width - parent.spacing) / 2; label: "Text size"; value: String(root.host.settings.textSize || "small"); options: [{value:"small",label:"Small"},{value:"medium",label:"Medium"},{value:"large",label:"Large"}]; onChanged: root.host.service.persistSettings({ textSize: value }) }
        }
        Text { text: "CLOCK PATTERN"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { width: parent.width; text: String(root.host.settings.format || ""); placeholderText: "dddd HH:mm"; Accessible.name: "Clock pattern"; onEditingFinished: root.host.service.persistSettings({ format: text }) }
        SettingsToggle { width: parent.width; label: "Show month"; checked: root.host.settings.showMonth === true; onClicked: root.host.service.persistSettings({ showMonth: !checked }) }
        SettingsToggle { width: parent.width; label: "Show weekday"; checked: root.host.settings.showWeekday === true; onClicked: root.host.service.persistSettings({ showWeekday: !checked }) }
      }

      SettingsSection {
        width: parent.width
        title: "Calendars"
        description: "Choose what appears and where new events go"
        Dropdown {
          width: parent.width
          label: "Create events in"
          value: String(root.host.settings.creationCalendar || "")
          options: [{value:"",label:"No writable calendar"}].concat(root.host.service ? root.host.service.calendars.filter(function(c){return c.writable}).map(function(c){return {value:c.calendarId,label:c.name}}) : [])
          onChanged: root.host.service.persistSettings({ creationCalendar: value })
        }
        Repeater {
          model: root.host.service ? root.host.service.calendars : []
          SettingsToggle {
            required property var modelData
            width: parent.width
            label: modelData.name
            description: modelData.source === "url" ? "URL subscription · Read only" : modelData.source === "local" ? "Local · Writable" : modelData.writable ? "Writable" : "Read only"
            checked: Array.isArray(root.host.settings.trackedCalendars) && root.host.settings.trackedCalendars.indexOf(modelData.calendarId) !== -1
            onClicked: {
              var ids = Array.isArray(root.host.settings.trackedCalendars) ? root.host.settings.trackedCalendars.slice() : []
              var index = ids.indexOf(modelData.calendarId)
              if (index < 0) ids.push(modelData.calendarId); else ids.splice(index, 1)
              root.host.service.persistSettings({ trackedCalendars: ids })
            }
          }
        }
        Row {
          width: parent.width
          spacing: Style.space(6)
          Button { text: "New calendar"; focusable: true; onClicked: root.openCalendarForm("local") }
          Button { text: "Add URL"; focusable: true; onClicked: root.openCalendarForm("url") }
        }
        Column {
          visible: root.calendarForm === "local"
          width: parent.width
          spacing: Style.space(6)
          Text { text: "NEW LOCAL CALENDAR"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
          TextField { id: localCalendarName; width: parent.width; placeholderText: "Calendar name"; Accessible.name: "New calendar name"; onAccepted: if (text.trim() && !root.calendarFormBusy) root.createLocalCalendar() }
          RowLayout {
            width: parent.width
            Item { Layout.fillWidth: true }
            Button { text: "Cancel"; enabled: !root.calendarFormBusy; onClicked: root.openCalendarForm("local") }
            Button { text: root.calendarFormBusy ? "Creating…" : "Create"; enabled: localCalendarName.text.trim() !== "" && !root.calendarFormBusy; onClicked: root.createLocalCalendar() }
          }
        }
        Column {
          visible: root.calendarForm === "url"
          width: parent.width
          spacing: Style.space(6)
          Text { text: "URL CALENDAR"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
          TextField { id: urlCalendarName; width: parent.width; placeholderText: "Calendar name"; Accessible.name: "URL calendar name" }
          TextField { id: urlCalendarAddress; width: parent.width; placeholderText: "HTTPS or webcal URL"; Accessible.name: "Calendar URL"; onAccepted: if (urlCalendarName.text.trim() && text.trim() && !root.calendarFormBusy) root.addUrlCalendar() }
          Text { width: parent.width; text: "Subscriptions are read only and refresh every 15 minutes."; color: Util.alpha(Color.foreground, 0.55); font.pixelSize: Style.font.caption; wrapMode: Text.WordWrap }
          RowLayout {
            width: parent.width
            Item { Layout.fillWidth: true }
            Button { text: "Cancel"; enabled: !root.calendarFormBusy; onClicked: root.openCalendarForm("url") }
            Button { text: root.calendarFormBusy ? "Adding…" : "Add"; enabled: urlCalendarName.text.trim() !== "" && urlCalendarAddress.text.trim() !== "" && !root.calendarFormBusy; onClicked: root.addUrlCalendar() }
          }
        }
        Text { visible: root.calendarFormError !== ""; width: parent.width; text: root.calendarFormError; color: Color.urgent; font.pixelSize: Style.font.caption; wrapMode: Text.WordWrap }
      }

      SettingsSection {
        width: parent.width
        title: "Meetings & sound"
        description: "Time-sensitive cues"
        SettingsToggle { width: parent.width; label: "Meeting indicator"; description: "Mark the clock while a meeting is joinable"; checked: root.host.settings.meetingIndicator === true; onClicked: root.host.service.persistSettings({ meetingIndicator: !checked }) }
        SettingsToggle { width: parent.width; label: "Keep Join active after meetings end"; checked: root.host.settings.keepMeetingJoinAfterEnd === true; onClicked: root.host.service.persistSettings({ keepMeetingJoinAfterEnd: !checked }) }
        SettingsToggle { width: parent.width; label: "Hourly sound"; checked: root.host.settings.hourlySound === true; onClicked: root.host.service.persistSettings({ hourlySound: !checked }) }
      }

      Button {
        width: parent.width
        text: root.advancedExpanded ? "Hide Advanced Settings" : "Advanced Settings"
        iconText: root.advancedExpanded ? "⌃" : "⌄"
        leftAlign: true
        bordered: true
        focusable: true
        onClicked: root.advancedExpanded = !root.advancedExpanded
      }

      SettingsSection {
        visible: root.advancedExpanded
        width: parent.width
        title: "Advanced"
        description: "Identity, integration, and fine tuning"
        SettingsToggle { width: parent.width; label: "Show event detail on hover"; checked: root.host.settings.detailOnHover === true; onClicked: root.host.service.persistSettings({ detailOnHover: !checked }) }
        SettingsToggle { width: parent.width; label: "Check for updates every four days"; checked: root.host.settings.checkUpdates !== false; onClicked: root.host.service.persistSettings({ checkUpdates: !checked }) }
        Dropdown { width: parent.width; label: "Clock baseline offset"; value: String(root.host.settings.baselineOffset || 0); options: ["-2","-1","0","1","2"]; onChanged: root.host.service.persistSettings({ baselineOffset: Math.max(-2, Math.min(2, Number(value))) }) }
        Text { text: "HIGHLIGHTED WEEKDAYS"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { width: parent.width; text: Array.isArray(root.host.settings.highlightedWeekdays) ? root.host.settings.highlightedWeekdays.join(",") : ""; placeholderText: "0=Sun … 6=Sat"; Accessible.name: "Highlighted weekdays"; onEditingFinished: root.host.service.persistSettings({ highlightedWeekdays: text.split(",").map(Number).filter(function(value){return value >= 0 && value <= 6}) }) }
        Text { text: "MY CALENDAR EMAILS"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { width: parent.width; text: Array.isArray(root.host.settings.myCalendarEmails) ? root.host.settings.myCalendarEmails.join(", ") : ""; placeholderText: "Optional, comma-separated"; Accessible.name: "My calendar email addresses"; onEditingFinished: root.host.service.persistSettings({ myCalendarEmails: CalendarLogic.normalizeEmailList(text) }) }
        Text { text: "CALENDAR STORE ROOTS"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { width: parent.width; text: Array.isArray(root.host.settings.storeRoots) ? root.host.settings.storeRoots.join(", ") : ""; placeholderText: "Absolute paths, comma-separated"; Accessible.name: "Calendar Store roots"; onEditingFinished: root.host.service.persistSettings({ storeRoots: text.split(",").map(function(v){return v.trim()}).filter(function(v){return v.charAt(0)==="/"}) }) }
        Text { text: "EXTERNAL CALENDAR"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { id: externalUrlTemplate; width: parent.width; text: root.host.settings.externalCalendar && root.host.settings.externalCalendar.urlTemplate ? root.host.settings.externalCalendar.urlTemplate : ""; placeholderText: "URL template"; Accessible.name: "External Calendar URL template"; onEditingFinished: if (text.trim() || !externalExecutable.text.trim()) root.host.persistExternalUrl(text) }
        TextField { id: externalExecutable; width: parent.width; text: root.host.settings.externalCalendar && root.host.settings.externalCalendar.executable ? root.host.settings.externalCalendar.executable : ""; placeholderText: "Executable"; Accessible.name: "External Calendar executable" }
        TextField { id: externalArguments; width: parent.width; text: root.host.settings.externalCalendar ? JSON.stringify(root.host.settings.externalCalendar.arguments || []) : "[]"; placeholderText: "Arguments, e.g. [\"{date}\"]"; Accessible.name: "External Calendar arguments"; onEditingFinished: root.host.persistStructuredCommand("externalCalendar", externalExecutable.text, text) }
        Text { text: "CALENDAR SYNC"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        TextField { id: syncExecutable; width: parent.width; text: root.host.settings.syncCommand ? root.host.settings.syncCommand.executable : ""; placeholderText: "Executable"; Accessible.name: "Calendar Sync executable" }
        TextField { id: syncArguments; width: parent.width; text: root.host.settings.syncCommand ? JSON.stringify(root.host.settings.syncCommand.arguments || []) : "[]"; placeholderText: "Arguments, e.g. [\"sync\"]"; Accessible.name: "Calendar Sync arguments"; onEditingFinished: root.host.persistStructuredCommand("syncCommand", syncExecutable.text, text) }
        Text { text: "GLOBAL SHORTCUT"; color: Util.alpha(Color.foreground, 0.58); font.pixelSize: Style.font.caption; font.bold: true }
        RowLayout {
          width: parent.width
          TextField { id: shortcutField; Layout.fillWidth: true; text: String(root.host.settings.globalShortcut || "SUPER + CTRL + ALT + D"); placeholderText: "SUPER + CTRL + ALT + D"; Accessible.name: "Global shortcut" }
          Button { text: "Apply…"; focusable: true; onClicked: root.host.confirmShortcut(shortcutField.text) }
        }
        Text { width: parent.width; text: "Panel keys · Ctrl+J Join · Ctrl+K Remove Row · Ctrl+Shift+J Add Row · Ctrl+N New Event · Ctrl+O Open Calendar · Ctrl+, Settings · Ctrl+Shift+T Go to Date · Ctrl+Alt+R Refresh · Ctrl+Q Disable"; color: Util.alpha(Color.foreground, 0.55); wrapMode: Text.WordWrap; font.pixelSize: Style.font.caption }
      }

      SettingsSection {
        width: parent.width
        title: "Tools"
        Row {
          width: parent.width
          spacing: Style.space(6)
          Button { text: "Go to Date"; focusable: true; onClicked: root.host.mode = "goto" }
          Button { text: "Sync Now"; visible: !!root.host.settings.syncCommand || (root.host.service && root.host.service.calendars.some(function(calendar) { return calendar.source === "url" })); focusable: true; onClicked: root.host.service.runSync(true) }
          Button { text: "Date & Time"; focusable: true; onClicked: Quickshell.execDetached(["omarchy-menu-timezone"]) }
        }
        Row {
          width: parent.width
          spacing: Style.space(6)
          Button { text: "Help"; focusable: true; onClicked: Quickshell.execDetached(["xdg-open", "https://www.mowglii.com/itsycal/help"]) }
          Button { text: "About"; focusable: true; onClicked: root.host.showAbout() }
        }
      }

      Button { width: parent.width; text: "Disable Itsy Calendar…"; foreground: Color.urgent; bordered: true; focusable: true; onClicked: root.host.confirmDisable() }
    }
  }
}
