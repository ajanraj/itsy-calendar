import QtQuick
import Quickshell
import Quickshell.Io
import qs.Ui as Ui
import "logic/CalendarLogic.js" as CalendarLogic
import "logic/MeetingLogic.js" as MeetingLogic

// Presentation-only bar instance. Every monitor reads the same resident
// service and summons the plugin's single panel with its output name.
Ui.BarWidget {
  id: root
  moduleName: "io.github.ajanraj.itsy-calendar"

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor(moduleName) : null
  property date displayDate: new Date()
  readonly property bool statusHidden: CalendarLogic.isStatusHidden(setting("icon", "solid"), setting("format", "HH:mm"))
  readonly property string screenName: button.QsWindow.window && button.QsWindow.window.screen ? String(button.QsWindow.window.screen.name || "") : ""
  readonly property point anchorPoint: button.QsWindow.window ? button.mapToItem(button.QsWindow.window.contentItem, button.width / 2, button.height / 2) : Qt.point(0, 0)
  readonly property string iconText: {
    var icon = String(setting("icon", "solid"))
    if (icon === "none") return ""
    if (icon === "calendar") return "󰃭"
    if (icon === "outline") return "[" + String(displayDate.getDate()) + "]"
    return String(displayDate.getDate())
  }
  readonly property string prefix: statusHidden ? "" : (setting("showMonth", false) ? Qt.formatDate(displayDate, "MMM") + " " : "")
    + (setting("showWeekday", false) ? Qt.formatDate(displayDate, "ddd") + " " : "")
  readonly property string clockText: String(setting("format", "HH:mm")) === "" ? "" : Qt.formatDateTime(displayDate, String(setting("format", "HH:mm")))
  readonly property string displayText: [iconText, prefix + clockText].filter(function(value) { return String(value).length > 0 }).join(" ")
  readonly property bool meetingActive: service && setting("meetingIndicator", false)
    ? MeetingLogic.firstJoinable(service.visibleOccurrences, displayDate, false) !== "" : false

  function invoke() {
    if (!bar || !bar.shell) return
    var payload = JSON.stringify({ screen: screenName, anchorX: anchorPoint.x, anchorY: anchorPoint.y })
    if (bar.shell.isPluginOpen(moduleName)) bar.shell.callIfLoaded(moduleName, "toggleFromBar", payload)
    else bar.shell.summon(moduleName, payload)
  }

  function invokeContext() {
    if (!bar || !bar.shell) return
    var payload = JSON.stringify({ mode: "context", screen: screenName, anchorX: anchorPoint.x, anchorY: anchorPoint.y })
    if (bar.shell.isPluginOpen(moduleName)) bar.shell.callIfLoaded(moduleName, "openContext", payload)
    else bar.shell.summon(moduleName, payload)
  }

  implicitWidth: statusHidden ? 0 : button.implicitWidth
  implicitHeight: button.implicitHeight
  Accessible.name: "Itsy Calendar, " + Qt.formatDate(displayDate, "dddd d MMMM yyyy") + ", " + clockText
  Accessible.role: Accessible.Button

  SystemClock {
    id: clock
    precision: SystemClock.Seconds
    onDateChanged: root.displayDate = date
  }

  IpcHandler {
    target: root.moduleName + ".bar"
    function open(): void { if (root.bar && root.bar.shell) root.bar.shell.summon(root.moduleName, JSON.stringify({ screen: root.screenName, anchorX: root.anchorPoint.x, anchorY: root.anchorPoint.y })) }
    function toggle(): void { root.invoke() }
  }

  Ui.WidgetButton {
    id: button
    anchors.fill: parent
    visible: !root.statusHidden
    bar: root.bar
    text: root.displayText
    active: root.meetingActive
    tooltipText: "Itsy Calendar · " + Qt.formatDate(root.displayDate, "dddd d MMMM")
    horizontalMargin: 8.75
    verticalPadding: 8.75
    fontSize: root.setting("textSize", "small") === "large" ? 15 : (root.setting("textSize", "small") === "medium" ? 13 : 12)
    transform: Translate { y: Math.max(-2, Math.min(2, Number(root.setting("baselineOffset", 0)))) }
    onPressed: function(button) {
      if (button === Qt.MiddleButton && root.service) root.service.joinFirst()
      else if (button === Qt.RightButton) root.invokeContext()
      else root.invoke()
    }
  }
}
