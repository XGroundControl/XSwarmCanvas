# SPDX-License-Identifier: MPL-2.0
import json
import os
import subprocess
import struct
import tempfile
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
PRODUCT_FILE = ROOT / ".xgc2/product.yml"
if not PRODUCT_FILE.exists():
    PRODUCT_FILE = ROOT / ".xgc2/release.yml"
FLOWS = ROOT / (".xgc2/release/workflows" if (ROOT / ".xgc2/release.yml").exists() else ".github/workflows")


class DeliveryTests(unittest.TestCase):
    def test_packaged_identity_and_stable_control_protocol(self):
        pkg = json.loads((ROOT / "package.json").read_text())
        self.assertTrue(pkg["private"])
        self.assertEqual(pkg["productName"], "XSwarmCanvas")
        self.assertEqual(pkg["name"], "xswarmcanvas")
        self.assertEqual(pkg["repository"]["url"], "https://github.com/XGroundControl/XSwarmCanvas.git")
        manifest = PRODUCT_FILE.read_text()
        self.assertIn("\n  repository: XGroundControl/XSwarmCanvas\n  ref: main\n", manifest)
        self.assertIn("\n  install:\n  - xgc-swarmcanvas-web\n", manifest)
        self.assertIn("\n  packages:\n  - xgc-swarmcanvas-web\n  - xgc-swarmcanvas\n", manifest)
        self.assertRegex(manifest, rf"\nversion: {re.escape(pkg['version'])}-[1-9][0-9]*\n")
        definitions = ROOT / "xgc2/process-definitions"
        self.assertEqual([p.name for p in definitions.glob("*.json")], ["xswarmcanvas-web.json"])
        definition, = json.loads((definitions / "xswarmcanvas-web.json").read_text())["definitions"]
        self.assertEqual(definition["id"], "lichtblick-web")
        self.assertEqual(definition["services"][0]["service"], "xgc2.lichtblick.v1")
        self.assertEqual(definition["command"]["executable"], "/usr/bin/xswarmcanvas-web")
        self.assertTrue((ROOT / "xgc2/launcher/xswarmcanvas-web").is_file())


    def test_storage_is_a_verification_provider_not_a_local_daemon_requirement(self):
        desktop = (ROOT / "packages/suite-desktop/src/electronBuilderConfig.js").read_text()
        web = (ROOT / ".xgc2/scripts/build_web_deb.sh").read_text()
        manifest = PRODUCT_FILE.read_text()
        for config in (desktop, web):
            self.assertNotRegex(config, r"\bxgc2?-storage\b")
            self.assertIn("node-xgc-xrpc (>= 0.2.1-9~)", config)
        self.assertIn('fpm: ["--deb-suggests", "node-xgc-xrpc (>= 0.2.1-9~)"]', desktop)
        self.assertNotIn("node-xgc", desktop.split("deb: {", 1)[1].split("depends: [", 1)[1].split("]", 1)[0])
        self.assertIn("xgc-xrpc: rebuild", manifest)
        self.assertIn("xgc-storage: verify", manifest)
        self.assertNotIn("xgc-storage", manifest.split("usage:")[0])
        smoke = (ROOT / ".xgc2/scripts/build_deb_in_docker.sh").read_text()
        self.assertEqual(smoke.count('"$sdk_version" node-xgc-xrpc "$PACKAGE_DISTRIBUTION"'), 2)
        self.assertEqual(smoke.count('"node-xgc-xrpc=$xrpc_version"'), 2)
        self.assertIn('"$sdk_version" xgc-storage "$PACKAGE_DISTRIBUTION"', smoke)
        self.assertLess(smoke.index('apt-get install -y --no-install-recommends "xgc-storage=$storage_version"'),
                        smoke.index("/workspace/source/.xgc2/scripts/smoke_test_installed.sh"))

    def test_installed_grant_uses_the_storage_provider_binary(self):
        smoke = (ROOT / ".xgc2/scripts/smoke_test_installed.sh").read_text()
        fixture = (ROOT / "xgc2/tests/installed_fixture.cjs").read_text()
        binary = "/usr/bin/xgc-storage"
        self.assertIn(f"[[ -x {binary} ]]", smoke)
        self.assertIn(f'const INSTALLED_STORAGE = "{binary}";', fixture)
        self.assertNotRegex(smoke + fixture, r"/usr/bin/xgc2-storage\b")
        self.assertIn('const INSTALLED_SDK = "/usr/lib/xgc/node_modules/@xgc/xrpc";', fixture)

    def test_web_uses_a_websocket_endpoint_without_installing_ros(self):
        script = (ROOT / ".xgc2/scripts/build_web_deb.sh").read_text()
        control = script.split("/DEBIAN/control\" <<EOF\n", 1)[1].split("\nEOF", 1)[0]
        self.assertIn("node-xgc-xrpc", control)
        self.assertNotIn("foxglove-bridge", script)
        self.assertNotRegex(control, r"(?m)^(?:Pre-Depends|Depends|Recommends):.*\bros-")
        self.assertIn("CONTROL_PLANE_URL=ws://127.0.0.1:8765", (ROOT / "xgc2/launcher/web.env").read_text())

    def test_only_release_candidates_schedule_package_builds(self):
        self.assertEqual({p.name for p in FLOWS.iterdir()},
                         {"apt-ci.yml", "ci-bootstrap-gate.yml", "apt-release.yml"})
        for name in ("apt-ci.yml", "ci-bootstrap-gate.yml"):
            workflow = (FLOWS / name).read_text()
            trigger = workflow.split("\non:\n", 1)[1].split("\npermissions:", 1)[0].strip()
            self.assertEqual(trigger, 'push:\n    branches: [main]\n    paths: [".xgc2/product.yml"]')
        release = (FLOWS / "apt-release.yml").read_text()
        self.assertEqual(re.findall(r"^  ([\w-]+):", release.split("\npermissions:", 1)[0], re.M),
                         ["workflow_dispatch"])
        prepare, matrix = release.split("\n  deb-build-and-smoke:\n")
        for check in ("refs/heads/main", "EXPECTED_SOURCE_SHA", "EXPECTED_VERSION"):
            self.assertIn(check, prepare)
        self.assertIn("needs: prepare-contract", matrix)
        for name in ("apt-ci.yml", "apt-release.yml"):
            workflow = (FLOWS / name).read_text()
            self.assertEqual(workflow.count("actions/upload-artifact@"), 1)
            self.assertIn("retention-days: 14\n", workflow)
            self.assertNotIn("actions/cache@", workflow)
            self.assertNotIn("contents: write", workflow)
            self.assertEqual(workflow.count("runner: ubuntu-latest"), 1)
            self.assertEqual(workflow.count("runner: ubuntu-24.04-arm"), 1)
            self.assertIn("for target in focal:20.04 jammy:22.04 noble:24.04", workflow)
            self.assertEqual(workflow.count("persist-credentials: false"), workflow.count("actions/checkout@"))
            self.assertIn(" --suite-subdir", workflow)
            self.assertIn("xgc2_artifact_manifest.py pack", workflow)
            self.assertIn("path: xgc-packages.zip.zst", workflow)
            self.assertIn("archive: true", workflow)
            self.assertIn("compression-level: 0", workflow)
            self.assertIn("if-no-files-found: error", workflow)

    def test_public_automation_uses_only_the_reviewed_release_actions(self):
        shared = "XGroundControl/xgc-ci-actions/.github/"
        revision = "6bd5d639a1d6c55d7ce2dbd4b5a801a04125d28a"
        gate = shared + "workflows/reusable-check-ci-bootstrap.yml@" + revision
        reader = shared + "actions/apt-reader@" + revision
        for name in ("apt-ci", "apt-release", "ci-bootstrap-gate"):
            workflow = (FLOWS / (name + ".yml")).read_text()
            with self.subTest(workflow=name):
                actions = re.findall(r"(?m)^\s*-?\s*uses:\s*(\S+)", workflow)
                self.assertEqual([a for a in actions if not a.startswith("actions/")],
                                 [gate if name == "ci-bootstrap-gate" else reader])
                for action in actions:
                    self.assertRegex(action, r"@[0-9a-f]{40}$")
                self.assertNotRegex(workflow, r"secrets\.|id-token:|contents: write|pull_request")
                if name != "ci-bootstrap-gate":
                    self.assertLess(workflow.index("check_package_compliance.sh --deb-dir"),
                                    workflow.index("xgc2_artifact_manifest.py build"))
        for script in ("build_deb_in_docker.sh", "product-apt.sh"):
            entry = (ROOT / ".xgc2/scripts" / script).read_text()
            self.assertNotRegex(entry, r"auth\.conf\.d|--netrc-file")

    def test_archive_origin_is_public_and_pinned(self):
        helper = ROOT / ".xgc2/scripts/product-apt.sh"
        public = "https://apt.xgroundcontrol.com"
        for key in ("XGC2_APT_SOURCE_URL", "XGC2_APT_BASE_URL", "XGC2_APT_OVERLAY_URL"):
            for value in ("", public, public + "/", "https://archive.example.invalid", public + "/staging/test"):
                with self.subTest(key=key, origin=value):
                    result = subprocess.run(["bash", helper, "--print-source"], capture_output=True,
                                            text=True, env={"PATH": os.defpath, key: value})
                    if value in ("", public, public + "/"):
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(result.stdout.strip(), public)
                    else:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertEqual(result.stdout, "")

    def test_archive_review_checks_the_embedded_contact_without_yarn(self):
        manifest = json.loads((ROOT / "package.json").read_bytes())
        author = {"name": "XGroundControl Maintainers", "email": "apt@xgroundcontrol.com"}
        self.assertEqual(manifest["author"], author)
        reader = ROOT / "desktop/integration-test/verify-archive.cjs"
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "app.asar"

            def check(metadata, *, entry=None, truncated=False):
                data = json.dumps(metadata).encode()
                descriptor = {"offset": "0", "size": len(data), **(entry or {})}
                header = json.dumps({"files": {"package.json": descriptor}}).encode()
                padded = header.ljust((len(header) + 3) & ~3, b"\0")
                prefix = struct.pack("<4I", 4, len(padded) + 8, len(padded) + 4, len(header))
                path.write_bytes(prefix + padded + (data[:-1] if truncated else data))
                return subprocess.run(["node", reader, path, "--metadata-only"], cwd=ROOT,
                                      capture_output=True, text=True)

            expected = {key: manifest[key] for key in ("name", "author", "version", "license")}
            result = check(expected)
            self.assertEqual(result.returncode, 0, result.stderr)
            for field, value in (("author", {**author, "email": "other@example.invalid"}),
                                 ("author", {**author, "name": "Other"}),
                                 ("version", "0.0.0"), ("license", "unknown")):
                with self.subTest(field=field, value=value):
                    self.assertNotEqual(check({**expected, field: value}).returncode, 0)
            for entry in ({"unpacked": True}, {"link": "other"}, {"offset": "-1"}, {"size": 2**31}):
                with self.subTest(entry=entry):
                    self.assertNotEqual(check(expected, entry=entry).returncode, 0)
            self.assertNotEqual(check(expected, truncated=True).returncode, 0)

    def test_desktop_registration_only_uses_available_utilities(self):
        template = ROOT / "packages/suite-desktop/resources/linux/deb/postinst"
        with tempfile.TemporaryDirectory() as temporary:
            tools = Path(temporary)

            def command(name, text):
                path = tools / name
                path.write_text("#!/bin/sh\n" + text + "\n")
                path.chmod(0o700)

            def execute():
                # No system paths in PATH. Link and permissions are test commands.
                return subprocess.run(["/bin/bash", template], cwd=tools, env={"PATH": temporary},
                                      capture_output=True, text=True)

            command("ln", 'echo "link"')
            command("chmod", 'echo "mode"')
            for name, lines in (
                (None, ["link", "mode"]),
                ("update-mime-database", ["link", "mode", "/usr/share/mime"]),
                ("update-desktop-database", ["link", "mode", "/usr/share/mime", "/usr/share/applications"]),
            ):
                if name:
                    command(name, 'echo "$1"')
                result = execute()
                self.assertEqual((result.returncode, result.stderr), (0, ""))
                self.assertEqual(result.stdout.splitlines(), lines)
            command("ln", "exit 1")
            self.assertNotEqual(execute().returncode, 0)

    def test_static_web_build_copies_license_and_notices(self):
        webpack_cfg = (ROOT / "packages/suite-web/src/webpackConfigs.ts").read_text()
        self.assertIn('"LICENSE"), to: "LICENSE", toType: "file"', webpack_cfg)
        self.assertIn('"xgc2", "notices"), to: "notices"', webpack_cfg)
        self.assertEqual(
            (ROOT / "patches/braces/LICENSE").read_bytes(),
            (ROOT / "xgc2/notices/braces-LICENSE.txt").read_bytes(),
        )

    def test_compliance_script_validates_bootstrap_yaml_and_deb_notice_bytes(self):
        script = (ROOT / ".xgc2/scripts/check_package_compliance.sh").read_text()
        self.assertIn("yaml.safe_load", script)
        self.assertIn('cmp -s "${notice_path}" "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas/notices/${notice_file}"', script)
        self.assertIn('cmp -s "${notice_path}" "${control_dir}/extract/usr/share/doc/xgc-swarmcanvas-web/notices/${notice_file}"', script)
