import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

/**
 * Dedicated Login Screen (SDDM + Qylock) settings tab.
 * Keeps in-session lockscreen untouched and lets the user browse visual
 * Qylock preset previews, sync Darkkal44/qylock, and apply themes to SDDM.
 */
Item {
    id: root

    property alias contentY: page.contentY
    property alias activeSubPage: subPageOverlay.activeSubPage

    property string activeDm: "unknown"
    property bool repoReady: false
    property string sddmPreset: ""
    property bool sddmQylockActive: false
    property var presetDetails: []
    property string selectedPreset: ""
    property string searchQuery: ""
    property string filterMode: "all" // "all" | "video" | "static"
    property bool busy: false
    property string feedbackText: ""

    readonly property string qylockScriptPath: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/lock/qylock.sh"))
    readonly property var selectedDetail: {
        for (const item of root.presetDetails) {
            if (item.id === root.selectedPreset)
                return item;
        }
        return root.presetDetails.length > 0 ? root.presetDetails[0] : null;
    }
    readonly property int videoCount: {
        let count = 0;
        for (const item of root.presetDetails) {
            if (item.isVideo)
                count++;
        }
        return count;
    }
    readonly property int staticCount: Math.max(0, root.presetDetails.length - root.videoCount)
    readonly property var filteredPresets: {
        const query = root.searchQuery.trim().toLowerCase();
        const out = [];
        for (const item of root.presetDetails) {
            if (root.filterMode === "video" && !item.isVideo)
                continue;
            if (root.filterMode === "static" && item.isVideo)
                continue;
            if (query !== "") {
                const hay = `${item.id} ${item.label} ${item.group} ${item.description}`.toLowerCase();
                if (!hay.includes(query))
                    continue;
            }
            out.push(item);
        }
        return out;
    }
    readonly property string statusSummary: {
        if (root.busy)
            return Translation.tr("Applying Qylock SDDM preset…");
        if (root.feedbackText !== "")
            return root.feedbackText;
        if (root.sddmQylockActive)
            return `SDDM · ${root.sddmPreset}`;
        return `${Translation.tr("Active display manager")}: ${root.activeDm}`;
    }
    readonly property bool selectedIsLive: root.sddmQylockActive
        && root.selectedPreset !== ""
        && root.selectedPreset === root.sddmPreset

    function fileUrl(path: string): string {
        if (!path)
            return "";
        return path.startsWith("file://") ? path : `file://${path}`;
    }

    function normalizeDetails(obj) {
        if (Array.isArray(obj.presetDetails))
            return obj.presetDetails;
        const list = Array.isArray(obj.presets) ? obj.presets : [];
        return list.map(name => ({
            id: name,
            label: name.includes("/") ? name.split("/").slice(1).join("/") : name,
            group: name.includes("/") ? name.split("/")[0] : "themes",
            preview: "",
            isVideo: false,
            hasFont: false,
            description: ""
        }));
    }

    function refreshStatus() {
        statusProc.running = false;
        statusProc.running = true;
    }

    function syncPresets() {
        if (root.busy)
            return;
        root.busy = true;
        root.feedbackText = "";
        actionProc.mode = "sync";
        actionProc.command = ["bash", root.qylockScriptPath, "sync-repo"];
        actionProc.running = false;
        actionProc.running = true;
    }

    function applyPreset(presetId: string) {
        if (root.busy)
            return;
        const preset = presetId || root.selectedPreset || root.sddmPreset || "material-you-dark";
        const user = SystemInfo.username || Quickshell.env("USER") || "pineapple";
        root.selectedPreset = preset;
        root.busy = true;
        root.feedbackText = "";
        actionProc.mode = "sddm";
        if (root.repoReady) {
            actionProc.command = ["pkexec", "bash", root.qylockScriptPath, "install-sddm", preset, user];
        } else {
            actionProc.command = [
                "bash", "-c",
                "bash \"$1\" sync-repo --quiet && exec pkexec bash \"$1\" install-sddm \"$2\" \"$3\"",
                "_", root.qylockScriptPath, preset, user
            ];
        }
        actionProc.running = false;
        actionProc.running = true;
    }

    // Defer initial --status probe off page incubation so Settings navigation renders first frame cleanly.
    Timer {
        id: initialStatusTimer
        interval: 0
        repeat: false
        running: true
        onTriggered: root.refreshStatus()
    }

    Process {
        id: statusProc
        command: ["bash", root.qylockScriptPath, "--status"]
        stdout: SplitParser {
            onRead: data => {
                const line = data.trim();
                if (!line.startsWith("{"))
                    return;
                try {
                    const obj = JSON.parse(line);
                    root.activeDm = obj.activeDm ?? "unknown";
                    root.repoReady = obj.repoReady === true;
                    root.sddmPreset = obj.sddmPreset ?? "";
                    root.sddmQylockActive = obj.sddmQylockActive === true;
                    const details = root.normalizeDetails(obj);
                    root.presetDetails = details;
                    const ids = details.map(item => item.id);
                    if (root.selectedPreset === "" || !ids.includes(root.selectedPreset)) {
                        if (root.sddmPreset !== "" && ids.includes(root.sddmPreset))
                            root.selectedPreset = root.sddmPreset;
                        else if (ids.includes("material-you-dark"))
                            root.selectedPreset = "material-you-dark";
                        else if (ids.length > 0)
                            root.selectedPreset = ids[0];
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: actionProc
        property string mode: ""
        onExited: (exitCode, exitStatus) => {
            root.busy = false;
            if (mode === "sddm") {
                root.feedbackText = exitCode === 0
                    ? Translation.tr("SDDM login updated")
                    : Translation.tr("Authorization cancelled or failed");
            } else {
                root.feedbackText = exitCode === 0
                    ? Translation.tr("Qylock presets synced")
                    : Translation.tr("Failed to sync Qylock presets");
            }
            root.refreshStatus();
        }
    }

    component MetaBadge: Rectangle {
        id: badgeRoot
        property string iconName: ""
        property string text: ""
        property color badgeColor: Appearance.colors.colSurfaceContainerHighest
        property color contentColor: Appearance.colors.colOnSurfaceVariant

        implicitHeight: 26
        implicitWidth: badgeRow.implicitWidth + 16
        radius: height / 2
        color: badgeRoot.badgeColor

        RowLayout {
            id: badgeRow
            anchors.centerIn: parent
            spacing: 5

            MaterialSymbol {
                visible: badgeRoot.iconName !== ""
                text: badgeRoot.iconName
                iconSize: 14
                fill: 1
                color: badgeRoot.contentColor
            }

            StyledText {
                text: badgeRoot.text
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.DemiBold
                color: badgeRoot.contentColor
            }
        }
    }

    ContentPage {
        id: page
        forceWidth: true
        opacity: subPageOverlay.slideProgress

        // ── Selected Qylock SDDM preset & live status hero ──────────────
        Rectangle {
            id: heroCard
            Layout.fillWidth: true
            implicitHeight: heroLayout.implicitHeight + 36
            radius: Appearance.rounding.verylarge
            color: Appearance.colors.colLayer1

            GridLayout {
                id: heroLayout
                anchors {
                    fill: parent
                    margins: 18
                }
                columns: heroCard.width >= 480 ? 2 : 1
                columnSpacing: 18
                rowSpacing: 14

                ClippingRectangle {
                    Layout.preferredWidth: heroCard.width >= 480 ? 236 : -1
                    Layout.fillWidth: heroCard.width < 480
                    Layout.preferredHeight: heroCard.width >= 480 ? 148 : 168
                    Layout.alignment: Qt.AlignTop
                    radius: Appearance.rounding.large
                    color: Appearance.colors.colSurfaceContainerHigh

                    Image {
                        anchors.fill: parent
                        source: root.fileUrl(root.selectedDetail?.preview ?? "")
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 480
                        sourceSize.height: 300
                        visible: status === Image.Ready
                    }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        visible: !root.selectedDetail || !root.selectedDetail.preview
                        text: "wallpaper"
                        iconSize: 40
                        color: Appearance.colors.colSubtext
                    }

                    MetaBadge {
                        anchors {
                            top: parent.top
                            left: parent.left
                            margins: 8
                        }
                        visible: root.selectedDetail !== null
                        iconName: root.selectedDetail?.isVideo ? "movie" : "image"
                        text: root.selectedDetail?.isVideo
                            ? Translation.tr("Video")
                            : Translation.tr("Static")
                        badgeColor: Qt.rgba(0, 0, 0, 0.62)
                        contentColor: "#ffffff"
                    }

                    MetaBadge {
                        anchors {
                            top: parent.top
                            right: parent.right
                            margins: 8
                        }
                        visible: root.selectedIsLive
                        iconName: "check_circle"
                        text: Translation.tr("Active")
                        badgeColor: Appearance.colors.colPrimary
                        contentColor: Appearance.colors.colOnPrimary
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        MaterialShapeWrappedMaterialSymbol {
                            text: "login"
                            iconSize: 20
                            padding: 10
                            fill: root.sddmQylockActive ? 1 : 0
                            shape: root.sddmQylockActive ? MaterialShape.Shape.Cookie7Sided : MaterialShape.Shape.Circle
                            color: root.sddmQylockActive ? Appearance.colors.colPrimary : Appearance.colors.colSecondaryContainer
                            colSymbol: root.sddmQylockActive ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                text: root.selectedDetail?.label || root.selectedPreset || "material-you-dark"
                                font.family: Appearance.font.family.title
                                font.variableAxes: Appearance.font.variableAxes.titleRounded
                                font.pixelSize: Appearance.font.pixelSize.larger
                                color: Appearance.colors.colOnLayer1
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: root.statusSummary
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colSubtext
                                elide: Text.ElideRight
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: (root.selectedDetail?.description ?? "") !== ""
                        text: root.selectedDetail?.description ?? ""
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        MetaBadge {
                            visible: root.selectedDetail?.group === "clockwork"
                            iconName: "schedule"
                            text: Translation.tr("Clockwork")
                        }

                        MetaBadge {
                            iconName: root.selectedDetail?.hasFont ? "font_download" : "match_case"
                            text: root.selectedDetail?.hasFont
                                ? Translation.tr("Bundled font")
                                : Translation.tr("System font")
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 8

                        RippleButton {
                            enabled: !root.busy
                            implicitHeight: 38
                            implicitWidth: applyBtnRow.implicitWidth + 28
                            buttonRadius: height / 2
                            buttonRadiusPressed: Appearance.rounding.normal
                            colBackground: root.selectedIsLive ? Appearance.colors.colSecondaryContainer : Appearance.colors.colPrimary
                            colBackgroundHover: root.selectedIsLive ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colPrimaryHover
                            colRipple: root.selectedIsLive ? Appearance.colors.colSecondaryContainerActive : Appearance.colors.colPrimaryActive
                            onClicked: root.applyPreset(root.selectedPreset)

                            contentItem: Item {
                                RowLayout {
                                    id: applyBtnRow
                                    anchors.centerIn: parent
                                    spacing: 6

                                    MaterialSymbol {
                                        text: root.selectedIsLive ? "refresh" : (root.sddmQylockActive ? "login" : "auto_awesome")
                                        iconSize: 18
                                        fill: 1
                                        color: root.selectedIsLive ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimary
                                    }

                                    StyledText {
                                        text: !root.sddmQylockActive
                                            ? Translation.tr("Switch DM to SDDM")
                                            : (root.selectedIsLive
                                                ? Translation.tr("Reapply preset")
                                                : Translation.tr("Set SDDM preset"))
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: Font.DemiBold
                                        color: root.selectedIsLive ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimary
                                    }
                                }
                            }
                        }

                        RippleButton {
                            enabled: !root.busy
                            implicitHeight: 38
                            implicitWidth: syncBtnRow.implicitWidth + 24
                            buttonRadius: height / 2
                            buttonRadiusPressed: Appearance.rounding.normal
                            colBackground: Appearance.colors.colSurfaceContainerHighest
                            colBackgroundHover: Appearance.colors.colSurfaceContainerHighestHover
                            colRipple: Appearance.colors.colSurfaceContainerHighestActive
                            onClicked: root.syncPresets()

                            contentItem: Item {
                                RowLayout {
                                    id: syncBtnRow
                                    anchors.centerIn: parent
                                    spacing: 6

                                    MaterialSymbol {
                                        text: "sync"
                                        iconSize: 18
                                        color: Appearance.colors.colOnSurface
                                    }

                                    StyledText {
                                        text: root.repoReady ? Translation.tr("Sync presets") : Translation.tr("Install presets")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnSurface
                                    }
                                }
                            }
                        }

                        RippleButton {
                            enabled: !root.busy
                            visible: root.selectedPreset !== "material-you-dark"
                            implicitHeight: 38
                            implicitWidth: defaultBtnRow.implicitWidth + 22
                            buttonRadius: height / 2
                            buttonRadiusPressed: Appearance.rounding.normal
                            colBackground: Appearance.colors.colSurfaceContainerHighest
                            colBackgroundHover: Appearance.colors.colSurfaceContainerHighestHover
                            colRipple: Appearance.colors.colSurfaceContainerHighestActive
                            onClicked: root.selectedPreset = "material-you-dark"

                            contentItem: Item {
                                RowLayout {
                                    id: defaultBtnRow
                                    anchors.centerIn: parent
                                    spacing: 6

                                    MaterialSymbol {
                                        text: "restart_alt"
                                        iconSize: 18
                                        color: Appearance.colors.colOnSurface
                                    }

                                    StyledText {
                                        text: Translation.tr("Default")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnSurface
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // ── Preset Gallery ──────────────────────────────────────────────
        ContentSection {
            icon: "palette"
            title: Translation.tr("Qylock presets")

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 40
                radius: height / 2
                color: Appearance.colors.colSurfaceContainerHigh

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 14
                        rightMargin: 10
                    }
                    spacing: 8

                    MaterialSymbol {
                        text: "search"
                        iconSize: 18
                        color: Appearance.colors.colSubtext
                    }

                    TextField {
                        id: presetSearchField
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        verticalAlignment: TextInput.AlignVCenter
                        placeholderText: Translation.tr("Search Qylock presets")
                        placeholderTextColor: Appearance.colors.colSubtext
                        color: Appearance.colors.colOnSurface
                        selectedTextColor: Appearance.colors.colOnSecondaryContainer
                        selectionColor: Appearance.colors.colSecondaryContainer
                        font {
                            family: Appearance.font.family.main
                            pixelSize: Appearance.font.pixelSize.small
                            hintingPreference: Font.PreferFullHinting
                            variableAxes: Appearance.font.variableAxes.main
                        }
                        background: Item {}
                        onTextChanged: root.searchQuery = text
                    }

                    RippleButton {
                        visible: root.searchQuery !== ""
                        implicitWidth: 26
                        implicitHeight: 26
                        buttonRadius: height / 2
                        colBackground: "transparent"
                        colBackgroundHover: Appearance.colors.colSurfaceContainerHighestHover
                        onClicked: {
                            presetSearchField.text = "";
                            root.searchQuery = "";
                        }

                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: "close"
                            iconSize: 16
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: 8

                M3EChip {
                    label: Translation.tr("All")
                    trailingCount: String(root.presetDetails.length)
                    selected: root.filterMode === "all"
                    onClicked: root.filterMode = "all"
                }

                M3EChip {
                    label: Translation.tr("Animated")
                    symbol: "movie"
                    trailingCount: String(root.videoCount)
                    selected: root.filterMode === "video"
                    onClicked: root.filterMode = "video"
                }

                M3EChip {
                    label: Translation.tr("Static")
                    symbol: "image"
                    trailingCount: String(root.staticCount)
                    selected: root.filterMode === "static"
                    onClicked: root.filterMode = "static"
                }
            }

            Flow {
                id: presetGrid
                Layout.fillWidth: true
                visible: root.filteredPresets.length > 0
                spacing: 10

                readonly property int columns: width >= 500 ? 3 : (width >= 300 ? 2 : 1)
                readonly property real tileWidth: Math.max(120, Math.floor((width - spacing * (columns - 1)) / columns))
                readonly property real previewHeight: Math.round(tileWidth * 0.625)

                Repeater {
                    model: root.filteredPresets

                    delegate: Rectangle {
                        id: card
                        required property var modelData

                        readonly property bool isSelected: root.selectedPreset === modelData.id
                        readonly property bool isLive: root.sddmQylockActive && root.sddmPreset === modelData.id

                        width: presetGrid.tileWidth
                        implicitHeight: cardColumn.implicitHeight + 12
                        radius: Appearance.rounding.large
                        color: card.isSelected
                            ? Appearance.colors.colSecondaryContainer
                            : (cardMouse.hovered ? Appearance.colors.colLayer1Hover : Appearance.colors.colSurfaceContainerHigh)
                        border.width: card.isSelected ? 2 : 0
                        border.color: Appearance.colors.colPrimary

                        Behavior on color {
                            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                        }

                        RippleButton {
                            id: cardMouse
                            anchors.fill: parent
                            buttonRadius: card.radius
                            colBackground: "transparent"
                            colBackgroundHover: Qt.alpha(Appearance.colors.colOnSurface, 0.04)
                            colRipple: Qt.alpha(Appearance.colors.colPrimary, 0.16)
                            onClicked: root.selectedPreset = card.modelData.id
                            onDoubleClicked: root.applyPreset(card.modelData.id)
                        }

                        ColumnLayout {
                            id: cardColumn
                            anchors {
                                top: parent.top
                                left: parent.left
                                right: parent.right
                                margins: 6
                            }
                            spacing: 6

                            ClippingRectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: presetGrid.previewHeight
                                radius: Math.max(4, card.radius - 6)
                                color: Appearance.colors.colLayer0

                                Image {
                                    anchors.fill: parent
                                    source: root.fileUrl(card.modelData.preview)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 360
                                    sourceSize.height: 225
                                    visible: status === Image.Ready
                                }

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    visible: !card.modelData.preview
                                    text: "image"
                                    iconSize: 28
                                    color: Appearance.colors.colSubtext
                                }

                                Rectangle {
                                    anchors {
                                        top: parent.top
                                        left: parent.left
                                        margins: 6
                                    }
                                    visible: card.modelData.isVideo
                                    height: 20
                                    width: videoBadgeRow.implicitWidth + 10
                                    radius: height / 2
                                    color: Qt.rgba(0, 0, 0, 0.62)

                                    RowLayout {
                                        id: videoBadgeRow
                                        anchors.centerIn: parent
                                        spacing: 3
                                        MaterialSymbol {
                                            text: "movie"
                                            iconSize: 12
                                            fill: 1
                                            color: "#ffffff"
                                        }
                                        StyledText {
                                            text: Translation.tr("Video")
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                            color: "#ffffff"
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors {
                                        top: parent.top
                                        right: parent.right
                                        margins: 6
                                    }
                                    visible: card.isLive
                                    height: 20
                                    width: liveBadgeRow.implicitWidth + 10
                                    radius: height / 2
                                    color: Appearance.colors.colPrimary

                                    RowLayout {
                                        id: liveBadgeRow
                                        anchors.centerIn: parent
                                        spacing: 3
                                        MaterialSymbol {
                                            text: "check_circle"
                                            iconSize: 12
                                            fill: 1
                                            color: Appearance.colors.colOnPrimary
                                        }
                                        StyledText {
                                            text: "SDDM"
                                            font.pixelSize: 10
                                            font.weight: Font.Bold
                                            color: Appearance.colors.colOnPrimary
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.leftMargin: 4
                                Layout.rightMargin: 4
                                Layout.bottomMargin: 2
                                spacing: 4

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: card.modelData.label
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: card.isSelected ? Font.Bold : Font.DemiBold
                                        color: card.isSelected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
                                        elide: Text.ElideRight
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        visible: card.modelData.group === "clockwork"
                                        text: "Clockwork"
                                        font.pixelSize: 10
                                        color: card.isSelected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colSubtext
                                        opacity: 0.78
                                    }
                                }

                                RippleButton {
                                    visible: card.isSelected && !card.isLive && !root.busy
                                    implicitHeight: 24
                                    implicitWidth: quickApplyText.implicitWidth + 14
                                    buttonRadius: height / 2
                                    colBackground: Appearance.colors.colPrimary
                                    colBackgroundHover: Appearance.colors.colPrimaryHover
                                    colRipple: Appearance.colors.colPrimaryActive
                                    onClicked: root.applyPreset(card.modelData.id)

                                    contentItem: StyledText {
                                        id: quickApplyText
                                        anchors.centerIn: parent
                                        text: Translation.tr("Apply")
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnPrimary
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.filteredPresets.length === 0
                spacing: 8

                StyledText {
                    Layout.fillWidth: true
                    text: root.repoReady
                        ? Translation.tr("No Qylock presets match this filter.")
                        : Translation.tr("Qylock preset repository is not synced yet.")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                }

                M3EChip {
                    visible: root.searchQuery !== "" || root.filterMode !== "all"
                    label: Translation.tr("Show all presets")
                    symbol: "restart_alt"
                    onClicked: {
                        presetSearchField.text = "";
                        root.searchQuery = "";
                        root.filterMode = "all";
                    }
                }
            }
        }

        // ── Related settings ────────────────────────────────────────────
        ContentSection {
            icon: "link"
            title: Translation.tr("Related settings")

            Flow {
                Layout.fillWidth: true
                spacing: 8

                RelatedChip {
                    pageId: "lockScreen"
                    label: Translation.tr("Lock Screen")
                }

                RelatedChip {
                    pageId: "colors"
                    label: Translation.tr("Colors & themes")
                }
            }
        }
    }

    ConfigSubPageHost {
        id: subPageOverlay
        anchors.fill: parent
        z: 10
    }
}
