import pathlib
import shutil
import subprocess
import tempfile
import unittest


TESTS = pathlib.Path(__file__).resolve().parent
ROOT = TESTS.parent
FASTPATHS_STUBS = TESTS / "cli_fastpaths"
TRACK_B_STUBS = TESTS / "cli_agentic_track_b" / "stubs"
TRACK_C_STUBS = TESTS / "cli_track_c"
ARKOCORE = ROOT.parents[4] / "arkocore" / "src"

SANITIZED = [
    "clang++",
    "-std=c++20",
    "-Wall",
    "-Wextra",
    "-Werror",
    "-Wno-unused-parameter",
    "-Wno-unused-private-field",
    "-g",
    "-O2",
    "-fsanitize=address,undefined",
    "-fno-sanitize-recover=all",
    "-fno-omit-frame-pointer",
]


@unittest.skipUnless(shutil.which("clang++"), "clang++ is required")
class CliTrackCTests(unittest.TestCase):
    def run_binary(self, sources, includes, expected_line):
        with tempfile.TemporaryDirectory(prefix="arko-cli-track-c-") as directory:
            executable = pathlib.Path(directory) / "scenarios"
            flags = [flag for inc in includes for flag in ("-I", str(inc))]
            compiled = subprocess.run(
                [*SANITIZED, *flags, *map(str, sources), "-o", str(executable)],
                capture_output=True,
                text=True,
                timeout=180,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run(
                [str(executable)],
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn(expected_line, result.stdout)

    def test_mojo_snapshot_and_hit_probe_parity_and_fallback(self):
        self.run_binary(
            [
                ROOT / "ac_cli_page_model.cc",
                ROOT / "ac_cli_ref_store.cc",
                ROOT / "ac_cli_page_delta.cc",
                ROOT / "ac_cli_tab_report.cc",
                ROOT / "ac_cli_mojo_snapshot.cc",
                ROOT / "ac_cli_mojo_hit_probe.cc",
                ROOT / "ac_cli_page_reader.cc",
                ROOT / "ac_cli_hit_probe.cc",
                TRACK_C_STUBS / "mojo_snapshot_scenarios.cc",
            ],
            [TRACK_C_STUBS, FASTPATHS_STUBS, TRACK_B_STUBS, ROOT.parents[2]],
            "track c mojo snapshot scenarios passed",
        )

    def test_agent_tab_interceptors_policy_and_host(self):
        self.run_binary(
            [TRACK_C_STUBS / "interceptor_policy_scenarios.cc"],
            [TRACK_C_STUBS, FASTPATHS_STUBS, ARKOCORE, ROOT.parents[2]],
            "track c interceptor scenarios passed",
        )

    def test_cross_platform_wiring_and_native_hooks(self):
        signals = (ROOT / "ac_cli_page_signals.cc").read_text()
        policy = (ROOT / "ac_cli_token_policy.cc").read_text()
        self.assertNotIn("BUILDFLAG(IS_MAC)", signals)
        self.assertNotIn("BUILDFLAG(IS_MAC)", policy)
        self.assertIn('"Arko.setLeanMode"', signals)
        self.assertIn('"Arko.pageScriptId"', signals)

        linux_host = (
            ROOT.parents[4] / "arkocore-linux" / "src" / "arko" / "linux" / "ac_linux_host.cc"
        ).read_text()
        gpui_return = linux_host.index("if (arkocore::StartLinuxAppHost()) return;")
        for hook in (
            "arko::InstallCliTabInterceptors();",
            "arkocore::InstallLinuxAgentPermissionPrompts();",
            "g_arko_will_create_subresource_url_loader_factory =",
            "g_arko_linux_page_host_binder = &arkocore::RegisterLinuxPageHostBinder;",
        ):
            self.assertIn(hook, linux_host)
            self.assertLess(linux_host.index(hook), gpui_return)

        perm_calls = (ROOT / "ac_cli_tab_interceptors_calls.cc").read_text()
        for symbol in (
            "AgentDownloadManagerDelegate",
            "DetermineDownloadTarget",
            "DownloadTargetDeterminer::Start",
            "DownloadPathReservationTracker::GetReservedPath",
            "DownloadConfirmationResult::CONTINUE_WITHOUT_CONFIRMATION",
            "ShouldBypassRedirectOpenDownload",
            "IsDangerous()",
            "IsInsecure()",
            "ShouldBlockFile(",
            "CaptureFileChooserBinding",
            "FileChooserFrameAllowed",
            "ScopedAgentPermissionIgnore",
        ):
            self.assertIn(symbol, perm_calls)
        self.assertNotIn("OnPathReserved", perm_calls)

        interceptors_cc = (ROOT / "ac_cli_tab_interceptors.cc").read_text()
        for symbol in (
            "EnsureAgentDownloadDelegate",
            "ResolveTabDownloadTarget",
            "armed_chooser_",
            "primary_nav_epoch_",
            "ShouldFinishFileChooser(",
        ):
            self.assertIn(symbol, interceptors_cc)
        self.assertFalse((ROOT / "ac_cli_tab_interceptors_relocate.h").exists())

        blink_patch = (
            ROOT.parents[4] / "patches" / "chromium-blink-page-snapshot.patch"
        ).read_text()
        self.assertIn('#include "arko/core/arko_page_snapshot.h"  // nogncheck', blink_patch)
        mojom_hunk = blink_patch.split(
            "--- a/third_party/blink/public/mojom/widget/platform_widget.mojom", 1
        )[1].split("--- a/", 1)[0]
        self.assertLess(
            mojom_hunk.index('import "ui/base/mojom/menu_source_type.mojom";'),
            mojom_hunk.index("struct ArkoSnapshotAxNode"),
        )
        snapshot_hdr = (ARKOCORE / "arko" / "core" / "arko_page_snapshot.h").read_text()
        self.assertIn("ArkoNonNull(", snapshot_hdr)
        self.assertIn("target_node->GetDocument().GetPage() != root_frame->GetPage()", snapshot_hdr)


if __name__ == "__main__":
    unittest.main()
