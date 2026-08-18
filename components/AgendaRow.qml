import QtQuick
import qs.Commons
import qs.Ui
import "../logic/CalendarLogic.js" as CalendarLogic
import "../logic/MeetingLogic.js" as MeetingLogic

Rectangle {
  id: root
  required property var occurrence
  property color calendarColor: Color.accent
  property bool showLocation: false
  property bool keepJoinAfterEnd: false
  property bool showDetailOnHover: false
  property string participation: ""
  property date now: new Date()
  signal opened()
  signal doubleClicked()
  signal contextRequested(real x, real y)
  signal joinRequested(string link)
  signal hoverChanged(bool hovered)

  readonly property var startDate: CalendarLogic.localDate(occurrence.start)
  readonly property var join: MeetingLogic.joinState(occurrence, now, keepJoinAfterEnd)
  readonly property bool pastToday: occurrence.start.kind !== "date" && CalendarLogic.dateKey(startDate) === CalendarLogic.dateKey(now) && CalendarLogic.localDate(occurrence.end) < now
  readonly property bool tentative: participation === "tentative"
  readonly property bool pending: participation === "pending"
  implicitHeight: content.implicitHeight + Style.space(12)
  color: pointer.containsMouse || activeFocus ? Util.alpha(Color.foreground, 0.08) : "transparent"
  border.width: tentative || pending ? Math.max(1, Style.normalBorderWidth) : 0
  border.color: Util.alpha(calendarColor, 0.75)
  opacity: pastToday ? 0.52 : 1
  activeFocusOnTab: true
  Accessible.name: String(occurrence.title || "Untitled") + ", " + (occurrence.start.kind === "date" ? "all day" : Qt.formatTime(startDate, "HH:mm"))
  Accessible.role: Accessible.ListItem
  Accessible.focusable: true
  Keys.onReturnPressed: root.opened()
  Keys.onEnterPressed: root.opened()

  Rectangle { width: Style.space(3); radius: width / 2; color: root.calendarColor; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } }

  Column {
    id: content
    anchors { left: parent.left; leftMargin: Style.space(10); right: joinButton.left; rightMargin: Style.space(8); verticalCenter: parent.verticalCenter }
    spacing: Style.space(2)
    Text {
      width: parent.width
      text: (root.occurrence.start.kind === "date" ? "All day · " : Qt.formatTime(root.startDate, "HH:mm") + " · ") + (root.pending ? "Pending · " : (root.tentative ? "Tentative · " : "")) + String(root.occurrence.title || "Untitled")
      color: Color.foreground; elide: Text.ElideRight; font.family: Style.font.family; font.pixelSize: Style.font.body
      font.italic: root.tentative
    }
    Text {
      width: parent.width; visible: root.showLocation && String(root.occurrence.location || "") !== ""
      text: String(root.occurrence.location || ""); color: Util.alpha(Color.foreground, 0.65); elide: Text.ElideRight
      font.family: Style.font.family; font.pixelSize: Style.font.caption
    }
  }

  Button {
    id: joinButton
    z: 2
    visible: root.join.visible
    enabled: root.join.enabled
    anchors.right: parent.right; anchors.rightMargin: Style.space(6); anchors.verticalCenter: parent.verticalCenter
    text: "Join"
    Accessible.name: "Join " + String(root.occurrence.title || "meeting")
    onClicked: root.joinRequested(root.join.link)
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    hoverEnabled: true
    propagateComposedEvents: true
    onClicked: function(mouse) {
      if (mouse.button === Qt.RightButton) root.contextRequested(mouse.x, mouse.y)
      else root.opened()
    }
    onDoubleClicked: root.doubleClicked()
    onEntered: root.hoverChanged(true)
    onExited: root.hoverChanged(false)
  }
  PanelToolTip {
    visible: root.showDetailOnHover && pointer.containsMouse
    text: String(root.occurrence.title || "Untitled") + "\n" + (root.occurrence.start.kind === "date" ? "All day" : Qt.formatDateTime(root.startDate, "dddd d MMMM, HH:mm")) + (root.occurrence.location ? "\n" + root.occurrence.location : "")
  }
}
