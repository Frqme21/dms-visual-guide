import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property bool isLoading: false
    property var activeBoxes: []
    property string guideSummary: ""
    property var captureGeo: ({ "is_region": false, "ox": 0, "oy": 0, "ow": 0, "oh": 0 })
    property string targetMonitorName: Quickshell.env("VISUAL_GUIDE_MONITOR") || ""

    // Bind the overlay to the same monitor guide.py captures.
    // The backend reports the monitor name in geo.monitor after each request.
    property var targetScreen: {
        for (let i = 0; i < Quickshell.screens.length; i++) {
            if (root.targetMonitorName && Quickshell.screens[i].name === root.targetMonitorName)
                return Quickshell.screens[i];
        }
        return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null;
    }

    function startGuide(promptText) {
        if (!promptText || promptText.trim() === "") return;
        root.activeBoxes = [];
        root.guideSummary = "";
        root.isLoading = true;
        if (root.closePopout) root.closePopout();
        captureTimer.promptToRun = promptText.trim();
        captureTimer.restart();
    }

    function clearGuide() {
        root.activeBoxes = [];
        root.guideSummary = "";
    }

    Timer {
        id: captureTimer
        interval: 250
        property string promptToRun: ""
        onTriggered: {
            guideProcess.command = [
                "python3",
                Quickshell.env("HOME") + "/.config/dms/plugins/visualGuide/guide.py",
                promptToRun
            ];
            guideProcess.running = true;
        }
    }

    Process {
        id: guideProcess
        stdout: StdioCollector {
            onStreamFinished: {
                root.isLoading = false;
                try {
                    const parsed = JSON.parse(this.text.trim());
                    const geo = parsed.geo || {
                        "is_region": false, "ox": 0, "oy": 0, "ow": 0, "oh": 0
                    };
                    if (geo.monitor) root.targetMonitorName = geo.monitor;
                    root.captureGeo = geo;
                    root.guideSummary = parsed.summary || "";
                    root.activeBoxes = parsed.boxes || [];
                } catch (e) {
                    console.log("VisualGuide JSON parse error:", e, this.text);
                }
            }
        }
    }

    // Click-through full-screen guidance overlay
    PanelWindow {
        id: overlayWindow
        visible: root.activeBoxes.length > 0 || root.guideSummary !== ""
        color: "transparent"
        screen: root.targetScreen

        anchors { top: true; bottom: true; left: true; right: true }
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore

        // Empty Region keeps the whole overlay click-through.
        mask: Region {}

        property real baseX: root.captureGeo.is_region ? root.captureGeo.ox : 0
        property real baseY: root.captureGeo.is_region ? root.captureGeo.oy : 0
        property real baseW: root.captureGeo.is_region ? root.captureGeo.ow : width
        property real baseH: root.captureGeo.is_region ? root.captureGeo.oh : height

        Repeater {
            model: root.activeBoxes
            delegate: Item {
                id: boxDelegate
                readonly property int boxIndex: index

                x: overlayWindow.baseX + (modelData.xmin / 1000.0) * overlayWindow.baseW
                y: overlayWindow.baseY + (modelData.ymin / 1000.0) * overlayWindow.baseH
                width: Math.max(24, ((modelData.xmax - modelData.xmin) / 1000.0) * overlayWindow.baseW)
                height: Math.max(24, ((modelData.ymax - modelData.ymin) / 1000.0) * overlayWindow.baseH)

                opacity: 0
                scale: 0.85
                transformOrigin: Item.Center

                // Quick staggered fade + springy expand.
                SequentialAnimation {
                    running: true
                    PauseAnimation { duration: boxDelegate.boxIndex * 70 }
                    ParallelAnimation {
                        NumberAnimation {
                            target: boxDelegate
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: 180
                            easing.type: Easing.OutQuad
                        }
                        NumberAnimation {
                            target: boxDelegate
                            property: "scale"
                            from: 0.85
                            to: 1
                            duration: 380
                            easing.type: Easing.OutBack
                        }
                    }
                }

                // Soft breathing halo.
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -8
                    radius: 16
                    color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.16)
                    opacity: 0.12
                    NumberAnimation on opacity {
                        from: 0.12
                        to: 0.45
                        duration: 1600
                        loops: Animation.Infinite
                        easing.type: Easing.InOutSine
                    }
                }

                // Fill layer — revealed only after the outline is drawn.
                Rectangle {
                    id: fillRect
                    anchors.fill: parent
                    radius: 8
                    color: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.22)
                    opacity: 0
                }

                // Outline: four edges drawn clockwise, then the fill fades in.
                Rectangle {
                    id: edgeTop
                    anchors { top: parent.top; left: parent.left }
                    width: 0
                    height: 3
                    radius: 2
                    color: Theme.primary
                }
                Rectangle {
                    id: edgeRight
                    anchors { top: parent.top; right: parent.right }
                    width: 3
                    height: 0
                    radius: 2
                    color: Theme.primary
                }
                Rectangle {
                    id: edgeBottom
                    anchors { bottom: parent.bottom; right: parent.right }
                    width: 0
                    height: 3
                    radius: 2
                    color: Theme.primary
                }
                Rectangle {
                    id: edgeLeft
                    anchors { bottom: parent.bottom; left: parent.left }
                    width: 3
                    height: 0
                    radius: 2
                    color: Theme.primary
                }

                SequentialAnimation {
                    running: true
                    PauseAnimation { duration: 120 + boxDelegate.boxIndex * 70 }
                    NumberAnimation {
                        target: edgeTop
                        property: "width"
                        from: 0
                        to: boxDelegate.width
                        duration: 130
                        easing.type: Easing.OutQuad
                    }
                    NumberAnimation {
                        target: edgeRight
                        property: "height"
                        from: 0
                        to: boxDelegate.height
                        duration: 130
                        easing.type: Easing.OutQuad
                    }
                    NumberAnimation {
                        target: edgeBottom
                        property: "width"
                        from: 0
                        to: boxDelegate.width
                        duration: 130
                        easing.type: Easing.OutQuad
                    }
                    NumberAnimation {
                        target: edgeLeft
                        property: "height"
                        from: 0
                        to: boxDelegate.height
                        duration: 130
                        easing.type: Easing.OutQuad
                    }
                    NumberAnimation {
                        target: fillRect
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: 320
                        easing.type: Easing.OutQuad
                    }
                }

                // Floating numbered tag — flips below when near the top edge,
                // and clamps horizontally/vertically so it never leaves the screen.
                Rectangle {
                    id: tagPill
                    width: tagRow.implicitWidth + 16
                    height: tagRow.implicitHeight + 8
                    radius: 12
                    color: Theme.surfaceContainerHighest
                    border.color: Theme.primary
                    border.width: 1.5

                    opacity: 0
                    scale: 0.7

                    property bool preferBelow: (boxDelegate.y - height - 6) < 8
                    property real tagGlobalX: Math.min(
                        Math.max(8, boxDelegate.x),
                        Math.max(8, overlayWindow.width - width - 8)
                    )
                    property real tagGlobalY: {
                        const above = boxDelegate.y - height - 6;
                        const below = boxDelegate.y + boxDelegate.height + 6;
                        let y = preferBelow ? below : above;
                        if (y < 8) y = below;
                        if (y + height > overlayWindow.height - 8) y = above;
                        return Math.max(8, Math.min(y, overlayWindow.height - height - 8));
                    }

                    x: tagGlobalX - boxDelegate.x
                    y: tagGlobalY - boxDelegate.y
                    transformOrigin: tagGlobalY > boxDelegate.y ? Item.TopLeft : Item.BottomLeft

                    SequentialAnimation {
                        running: true
                        PauseAnimation { duration: 260 + boxDelegate.boxIndex * 70 }
                        ParallelAnimation {
                            NumberAnimation {
                                target: tagPill
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: 260
                                easing.type: Easing.OutQuad
                            }
                            NumberAnimation {
                                target: tagPill
                                property: "scale"
                                from: 0.7
                                to: 1
                                duration: 340
                                easing.type: Easing.OutBack
                            }
                        }
                    }

                    Row {
                        id: tagRow
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            width: 18
                            height: 18
                            radius: 9
                            color: Theme.primary
                            StyledText {
                                anchors.centerIn: parent
                                text: String(boxDelegate.boxIndex + 1)
                                font.pixelSize: 10
                                font.bold: true
                                color: Theme.onPrimary
                            }
                        }

                        DankIcon {
                            name: "ads_click"
                            size: 14
                            color: Theme.primary
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        StyledText {
                            text: modelData.label
                            font.pixelSize: 12
                            font.bold: true
                            color: Theme.surfaceText
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
            }
        }

        // Bottom summary banner
        Rectangle {
            id: summaryBanner
            visible: root.guideSummary !== ""
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 28
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width - 80, summaryText.implicitWidth + 32)
            height: summaryText.implicitHeight + 16
            radius: 14
            color: Theme.surfaceContainerHighest
            border.color: Theme.primary
            border.width: 1

            opacity: 0
            transform: Translate { id: bannerOffset; y: 16 }

            onVisibleChanged: {
                if (visible) {
                    opacity = 0;
                    bannerOffset.y = 16;
                    fadeIn.start();
                    slideUp.start();
                }
            }

            NumberAnimation {
                id: fadeIn
                target: summaryBanner
                property: "opacity"
                to: 1
                duration: 350
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                id: slideUp
                target: bannerOffset
                property: "y"
                to: 0
                duration: 420
                easing.type: Easing.OutBack
            }

            StyledText {
                id: summaryText
                anchors.centerIn: parent
                width: parent.width - 24
                text: root.guideSummary + "  (Click 'Guide' in bar to clear)"
                font.pixelSize: 13
                color: Theme.surfaceText
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    horizontalBarPill: Component {
        Item {
            id: pillRoot
            implicitWidth: pillRow.implicitWidth + Theme.spacingS * 2
            implicitHeight: Math.max(pillRow.implicitHeight, root.iconSize + 4) + Theme.spacingXS * 2

            property bool hovered: false

            Rectangle {
                anchors.fill: parent
                radius: Theme.cornerRadius
                color: pillRoot.hovered
                       ? Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.16)
                       : "transparent"
                Behavior on color { ColorAnimation { duration: 180 } }
            }

            Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: Theme.spacingXS

                scale: pillRoot.hovered ? 1.06 : 1.0
                Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutQuad } }

                DankIcon {
                    id: pillIcon
                    name: root.activeBoxes.length > 0 ? "close" : (root.isLoading ? "hourglass_empty" : "visibility")
                    size: root.iconSize
                    color: root.activeBoxes.length > 0 ? Theme.error : Theme.primary
                    anchors.verticalCenter: parent.verticalCenter

                    RotationAnimation on rotation {
                        running: root.isLoading
                        from: 0
                        to: 360
                        duration: 900
                        loops: Animation.Infinite
                    }
                    Connections {
                        target: root
                        function onIsLoadingChanged() {
                            if (!root.isLoading) pillIcon.rotation = 0;
                        }
                    }
                }

                StyledText {
                    text: root.activeBoxes.length > 0 ? "Clear Tags" : (root.isLoading ? "Thinking..." : "Guide")
                    font.pixelSize: root.textSize
                    color: Theme.surfaceText
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            // Hover always works and does not eat clicks.
            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                z: 0
                onEntered: pillRoot.hovered = true
                onExited: pillRoot.hovered = false
            }

            // Only intercept clicks while tags are active; otherwise let the popout open.
            MouseArea {
                anchors.fill: parent
                z: 1
                enabled: root.activeBoxes.length > 0 || root.guideSummary !== ""
                cursorShape: Qt.PointingHandCursor
                onEntered: pillRoot.hovered = true
                onExited: pillRoot.hovered = false
                onClicked: root.clearGuide()
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS
            DankIcon {
                name: "visibility"
                size: root.iconSize
                color: Theme.primary
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    popoutWidth: 340
    popoutContent: Component {
        PopoutComponent {
            headerText: "Visual Screen Guide"
            detailsText: "Ask where to click or how to do something on screen"
            showCloseButton: true

            Item {
                width: parent.width
                height: col.implicitHeight + Theme.spacingM

                // Clear the prompt every time the popup content is created.
                Component.onCompleted: {
                    inputField.text = "";
                    inputField.focus = true;
                }

                Column {
                    id: col
                    width: parent.width
                    spacing: Theme.spacingS

                    Rectangle {
                        width: parent.width
                        height: 40
                        radius: Theme.cornerRadius
                        color: Theme.surfaceContainerHigh
                        border.color: inputField.activeFocus ? Theme.primary : Theme.outlineVariant
                        border.width: 1

                        TextInput {
                            id: inputField
                            anchors.fill: parent
                            anchors.margins: 10
                            color: Theme.surfaceText
                            font.pixelSize: Theme.fontSizeMedium
                            verticalAlignment: TextInput.AlignVCenter
                            clip: true
                            focus: true

                            Text {
                                anchors.fill: parent
                                text: "e.g. How do I save this file?"
                                color: Theme.surfaceVariantText
                                font.pixelSize: Theme.fontSizeMedium
                                verticalAlignment: Text.AlignVCenter
                                visible: !inputField.text && !inputField.activeFocus
                            }

                            Keys.onReturnPressed: root.startGuide(inputField.text)
                            Keys.onEnterPressed: root.startGuide(inputField.text)
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: Theme.spacingS

                        Rectangle {
                            height: 32
                            width: 72
                            radius: Theme.cornerRadius
                            color: Theme.primary

                            StyledText {
                                anchors.centerIn: parent
                                text: "Ask"
                                font.pixelSize: Theme.fontSizeSmall
                                font.bold: true
                                color: Theme.onPrimary
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.startGuide(inputField.text)
                            }
                        }
                    }
                }
            }
        }
    }
}
