import QtQuick
import qs.Commons
import qs.Ui

Rectangle {
    id: root

    property string label: ""
    property string description: ""
    property bool checked: false
    signal clicked

    implicitWidth: Style.space(240)
    implicitHeight: Math.max(Style.space(38), labels.implicitHeight + Style.space(12))
    radius: Style.cornerRadius
    color: hover.hovered || activeFocus ? Util.alpha(Color.foreground, 0.07) : "transparent"
    activeFocusOnTab: true
    Accessible.name: label
    Accessible.description: description
    Accessible.role: Accessible.CheckBox
    Accessible.checked: checked
    Keys.onReturnPressed: root.clicked()
    Keys.onEnterPressed: root.clicked()
    Keys.onSpacePressed: root.clicked()

    Row {
        anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
        }
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(10)

        Column {
            id: labels
            width: parent.width - toggle.width - parent.spacing
            spacing: Style.space(1)
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width
                text: root.label
                color: Color.foreground
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.description !== ""
                text: root.description
                color: Util.alpha(Color.foreground, 0.55)
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
            }
        }

        ToggleSwitch {
            id: toggle
            checked: root.checked
            interactive: false
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    HoverHandler {
        id: hover
    }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
