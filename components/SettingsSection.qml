import QtQuick
import qs.Commons

Rectangle {
    id: root

    property string title: ""
    property string description: ""
    default property alias contentData: body.data

    implicitHeight: sectionColumn.implicitHeight + Style.space(20)
    radius: Style.cornerRadius
    color: Util.alpha(Color.foreground, 0.045)

    Column {
        id: sectionColumn
        x: Style.space(10)
        y: Style.space(10)
        width: parent.width - Style.space(20)
        spacing: Style.space(8)

        Column {
            width: parent.width
            spacing: Style.space(2)
            Text {
                width: parent.width
                text: root.title.toUpperCase()
                color: Util.alpha(Color.foreground, 0.62)
                font.pixelSize: Style.font.caption
                font.bold: true
            }
            Text {
                width: parent.width
                visible: root.description !== ""
                text: root.description
                color: Util.alpha(Color.foreground, 0.58)
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
            }
        }

        Column {
            id: body
            width: parent.width
            spacing: Style.space(6)
        }
    }
}
