import QtQuick
import qs.Commons
import qs.Ui

Rectangle {
  id: root
  required property var dayData
  property var dots: []
  property string tooltipText: ""
  property bool highlightedColumn: false
  property bool eventHovered: false
  property bool outlineTop: false
  property bool outlineBottom: false
  property bool outlineLeft: false
  property bool outlineRight: false
  property color foreground: Color.foreground
  property color accent: Color.accent
  signal selected()
  signal createRequested()

  radius: Style.cornerRadius
  color: "transparent"
  opacity: dayData.inMonth ? 1 : 0.52
  activeFocusOnTab: true
  Accessible.name: Qt.formatDate(dayData.date, "dddd d MMMM yyyy") + (dots.length ? ", has events" : "")
  Accessible.role: Accessible.Button
  Accessible.focusable: true
  Keys.onReturnPressed: root.selected()
  Keys.onEnterPressed: root.selected()
  Keys.onSpacePressed: root.selected()

  Rectangle {
    anchors.fill: parent
    anchors.margins: Style.space(2)
    radius: Math.max(0, root.radius - Style.space(2))
    color: root.dayData.selected ? root.accent
      : root.eventHovered ? Util.alpha(root.accent, 0.18)
      : root.highlightedColumn ? Util.alpha(root.accent, 0.08)
      : pointer.containsMouse ? Util.alpha(root.foreground, 0.08) : "transparent"
    border.width: root.dayData.today ? Math.max(1, Style.normalBorderWidth) : 0
    border.color: root.accent
  }

  // Four independent segments join across adjacent cells into one outline
  // around the nominal month, without conflating it with today's ring.
  Rectangle { visible: root.outlineTop; height: Math.max(1, Style.normalBorderWidth); color: Util.alpha(root.foreground, 0.42); anchors { top: parent.top; left: parent.left; right: parent.right; leftMargin: -Style.space(1); rightMargin: -Style.space(1) } }
  Rectangle { visible: root.outlineBottom; height: Math.max(1, Style.normalBorderWidth); color: Util.alpha(root.foreground, 0.42); anchors { bottom: parent.bottom; left: parent.left; right: parent.right; leftMargin: -Style.space(1); rightMargin: -Style.space(1) } }
  Rectangle { visible: root.outlineLeft; width: Math.max(1, Style.normalBorderWidth); color: Util.alpha(root.foreground, 0.42); anchors { top: parent.top; bottom: parent.bottom; left: parent.left; topMargin: -Style.space(1); bottomMargin: -Style.space(1) } }
  Rectangle { visible: root.outlineRight; width: Math.max(1, Style.normalBorderWidth); color: Util.alpha(root.foreground, 0.42); anchors { top: parent.top; bottom: parent.bottom; right: parent.right; topMargin: -Style.space(1); bottomMargin: -Style.space(1) } }

  Text {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.top
    anchors.topMargin: Style.space(4)
    text: root.dayData.day
    color: root.dayData.selected ? Color.background : root.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(3)
    spacing: Style.space(2)
    Repeater {
      model: root.dots
      Rectangle {
        required property var modelData
        width: Style.space(3); height: width; radius: width / 2
        color: String(modelData || "") || root.accent
      }
    }
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: root.selected()
    onDoubleClicked: root.createRequested()
    onEntered: if (root.tooltipText) toolTip.visible = true
    onExited: toolTip.visible = false
  }
  PanelToolTip { id: toolTip; visible: false; text: root.tooltipText }
}
