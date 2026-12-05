"""Static contracts for idle CPU/GPU/RAM lifecycle and demand-driven services."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[2]


class IdlePerformanceLifecycleContractTests(unittest.TestCase):
    def read(self, path: str) -> str:
        return (ROOT / path).read_text(encoding="utf-8")

    def test_consumer_gated_services_share_lease_contract(self):
        for rel in (
            "services/CavaService.qml",
            "services/PortWatcher.qml",
            "services/AiPlanUsage.qml",
        ):
            src = self.read(rel)
            self.assertIn("property int consumerRequests: 0", src, rel)
            self.assertIn("function requestConsumer(on: bool)", src, rel)
            self.assertIn("consumerRequests > 0", src, rel)

        lease = self.read("services/ConsumerLease.qml")
        self.assertIn("Component.onDestruction", lease)
        self.assertIn("requestConsumer", lease)

    def test_cava_consumers_hold_leases_and_gate_visibility(self):
        consumers = (
            "modules/ii/dynamicIsland/styles/notch/NotchRestingFace.qml",
            "modules/ii/dynamicIsland/widgets/FloatingNotchMedia.qml",
            "modules/ii/bar/widgets/media/NeuralMedia.qml",
            "modules/ii/verticalBar/VerticalNeuralMedia.qml",
            "modules/ii/mediaControls/MediaControls.qml",
            "modules/ii/easyEffects/components/TopographyField.qml",
            "modules/ii/background/MediaMode.qml",
            "modules/ii/background/widgets/media/MediaWidget.qml",
            "modules/ii/background/widgets/visualizer/VisualizerWidget.qml",
            "modules/common/quickToggles/androidStyle/media/AndroidMediaCircleToggle.qml",
        )
        for rel in consumers:
            src = self.read(rel)
            self.assertIn("service: CavaService", src, rel)

    def test_background_fullscreen_checks_use_shared_hyprland_helper(self):
        for rel in (
            "modules/ii/background/BackgroundRoot.qml",
            "modules/ii/background/BackgroundWidgetsWindow.qml",
        ):
            src = self.read(rel)
            self.assertIn("HyprlandData.monitorHasFullscreenWindow", src, rel)
            self.assertNotIn("w.fullscreen === 3", src, rel)

    def test_overview_window_defers_screencopy_until_shown(self):
        src = self.read("modules/ii/overview/OverviewWindow.qml")
        self.assertIn("(root.visible || windowPreview.hasContent)", src)

    def test_weather_and_workspace_profiles_guard_boot_spawns(self):
        weather = self.read("services/Weather.qml")
        self.assertIn("property bool _fetchInFlight: false", weather)
        profiles = self.read("services/WorkspaceProfileService.qml")
        self.assertIn("property bool _binaryChecked: false", profiles)
        self.assertIn("if (!root.binaryExists || listProc.running)", profiles)

    def test_config_defaults_avoid_eager_heavy_preloads_and_3pass_blur(self):
        config = self.read("modules/common/Config.qml")
        self.assertIn("property int passes: 2", config)
        self.assertIn("property bool keepDashboardLoaded: false", config)
        self.assertIn("property bool keepRightSidebarLoaded: false", config)
        self.assertIn("property bool keepLeftSidebarLoaded: false", config)

    def test_on_demand_widget_loaders_prewarm_or_finish_synchronously_when_open(self):
        island = self.read("modules/ii/dynamicIsland/styles/notch/NotchIsland.qml")
        content = self.read("modules/ii/dynamicIsland/styles/notch/NotchContent.qml")
        sidebar = self.read("modules/ii/sidebarDashboard/SidebarDashboardContent.qml")
        bottom = self.read("modules/ii/sidebarDashboard/BottomWidgetGroup.qml")

        self.assertIn("dashboardWarming: hoverIntent.hovered", island)
        self.assertIn("content.dashboardWarming", content)
        self.assertIn("asynchronous: !content.isDashboard", content)
        self.assertIn("asynchronous: !(root.isLoadedOnLeft ? GlobalStates.sidebarLeftOpen : GlobalStates.sidebarRightOpen)", sidebar)
        self.assertIn("asynchronous: !GlobalStates.sidebarRightOpen", bottom)


if __name__ == "__main__":
    unittest.main()
