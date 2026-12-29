#!/usr/bin/env python3
from __future__ import annotations

import hashlib
import runpy
import io
import zipfile
import json
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PRODUCT_FILE = ROOT / ".xgc2/product.yml"
if not PRODUCT_FILE.exists():
    PRODUCT_FILE = ROOT / ".xgc2/release.yml"
TOOL = ROOT / ".xgc2/scripts/xgc2_artifact_manifest.py"


def read_assignment_file(path: Path) -> dict[str, str]:
    assignments: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        assignments[key.strip()] = value
    return assignments


def read_product_field(field: str) -> str:
    prefix = f"{field}:"
    for line in (PRODUCT_FILE).read_text(encoding="utf-8").splitlines():
        if line.startswith(prefix):
            return line[len(prefix) :].strip()
    raise RuntimeError(f"missing top-level product field: {field}")


LOCK = read_assignment_file(ROOT / "xgc2/upstream.lock")
DIST = "noble"
PRODUCT = read_product_field("id")
PACKAGE = "xgc-swarmcanvas"
CONTACT = "XGroundControl Maintainers <apt@xgroundcontrol.com>"
PRODUCT_VERSION = read_product_field("version")
DEB_VERSION = f"{PRODUCT_VERSION}~{DIST}"
SOURCE_SHA = "1" * 40
UPSTREAM_REPOSITORY = LOCK["LICHTBLICK_UPSTREAM_REPOSITORY"]
UPSTREAM_REF = LOCK["LICHTBLICK_UPSTREAM_REF"]
UPSTREAM_SHA = LOCK["LICHTBLICK_UPSTREAM_SHA"]


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


class ArtifactManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.work = Path(self.temporary.name)
        self.checkout = self.work / "checkout"
        (self.checkout / ".xgc2").mkdir(parents=True)
        (self.checkout / ".xgc2/product.yml").write_bytes(PRODUCT_FILE.read_bytes())

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def run_tool(
        self, *arguments: str, expected_returncode: int = 0
    ) -> subprocess.CompletedProcess[str]:
        result = subprocess.run(
            ["python3", str(TOOL), *arguments],
            cwd=self.checkout,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.assertEqual(
            result.returncode,
            expected_returncode,
            f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}",
        )
        return result

    def identity_arguments(self, *, upstream_sha: str = UPSTREAM_SHA) -> list[str]:
        return [
            "--product",
            PRODUCT,
            "--product-version",
            PRODUCT_VERSION,
            "--distribution",
            DIST,
            "--source-sha",
            SOURCE_SHA,
            "--upstream-repository",
            UPSTREAM_REPOSITORY,
            "--upstream-ref",
            UPSTREAM_REF,
            "--upstream-sha",
            upstream_sha,
        ]

    def build_deb(
        self,
        directory: Path,
        architecture: str,
        *,
        package: str = PACKAGE,
        version: str = DEB_VERSION,
        maintainer: str = CONTACT,
        original: str = "",
        vendor: str | None = None,
    ) -> Path:
        if vendor is None:
            vendor = CONTACT if package == PACKAGE else ""
        package_root = self.work / f"package-{package}-{version}-{architecture}"
        (package_root / "DEBIAN").mkdir(parents=True)
        (package_root / "DEBIAN").chmod(0o755)
        (package_root / "usr/share/xswarmcanvas").mkdir(parents=True)
        (package_root / "DEBIAN/control").write_text(
            "\n".join(
                [
                    f"Package: {package}",
                    f"Version: {version}",
                    "Section: science",
                    "Priority: optional",
                    f"Architecture: {architecture}",
                    f"Maintainer: {maintainer}",
                    *([f"Original-Maintainer: {original}"] if original else []),
                    *([f"Vendor: {vendor}"] if vendor else []),
                    "Description: XSwarmCanvas trusted artifact test",
                    "",
                ]
            ),
            encoding="utf-8",
        )
        (package_root / "usr/share/xswarmcanvas/architecture").write_text(
            architecture + "\n", encoding="utf-8"
        )
        directory.mkdir(parents=True, exist_ok=True)
        output = directory / f"{package}_{version}_{architecture}.deb"
        subprocess.run(
            ["dpkg-deb", "--root-owner-group", "--build", package_root, output],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        return output

    def test_manifest_rejects_wrong_package_contacts(self) -> None:
        metadata = runpy.run_path(str(TOOL))["deb_metadata"]
        other = "Other <other@example.invalid>"
        cases = [
            (PACKAGE, {"maintainer": other}),
            (PACKAGE, {"original": other}),
            (PACKAGE, {"vendor": other}),
            (PACKAGE, {"vendor": ""}),
            (PACKAGE + "-web", {"maintainer": other}),
            (PACKAGE + "-web", {"original": other}),
            (PACKAGE + "-web", {"vendor": other}),
        ]
        for index, (package, overrides) in enumerate(cases):
            with self.subTest(package=package, fields=overrides):
                deb = self.build_deb(self.work / "bad", "amd64", package=package,
                                     version=f"1.0.0-{index + 1}~noble", **overrides)
                with self.assertRaisesRegex(ValueError, "unexpected package"):
                    metadata(deb)

    def test_group_preserves_each_original_suite_and_rechecks_inputs(self) -> None:
        debs, manifests = self.work / "debs", self.work / "manifests"
        output = self.work / "xgc-packages.zip.zst"
        arch = "amd64"
        args = ["pack", "--deb-dir", str(debs), "--manifest-dir", str(manifests),
                "--architecture", arch, "--output", str(output), "--source-sha", SOURCE_SHA,
                "--ci-run-id", "12345"]
        expected = {}
        for suite in ["focal", "jammy", "noble"]:
            for name in [PACKAGE, PACKAGE + "-web"]:
                deb = self.build_deb(debs / suite, arch, package=name, version=f"{PRODUCT_VERSION}~{suite}")
                expected["debs/" + deb.name] = deb.read_bytes()
            identity = self.identity_arguments()
            identity[identity.index("--distribution") + 1] = suite
            self.run_tool("build", "--deb-dir", str(debs), "--suite-subdir",
                          "--output-dir", str(manifests), *identity, "--architecture", arch,
                          "--ci-run-id", "12345", "--ci-workflow", "CI", "--ci-workflow-ref", "fixture")
            proof = manifests / f"{PRODUCT}_{suite}_{arch}.build.json"
            expected["build-manifests/" + proof.name] = proof.read_bytes()
        (debs / "irrelevant.txt").write_text("do not export this")
        self.run_tool(*args)
        raw = subprocess.check_output(["zstd", "-qdc", "-M128MB", output])
        with zipfile.ZipFile(io.BytesIO(raw)) as archive:
            self.assertEqual(archive.namelist(), sorted(expected))
            self.assertEqual({name: archive.read(name) for name in archive.namelist()}, expected)
            self.assertTrue(all(i.compress_type == zipfile.ZIP_STORED for i in archive.infolist()))
        self.run_tool(*args, expected_returncode=2)
        output.unlink()
        self.run_tool(*args[:-1], "444", expected_returncode=2)
        self.run_tool(*[("2" * 40 if a == SOURCE_SHA else a) for a in args], expected_returncode=2)
        deb.write_bytes(deb.read_bytes() + b"unexpected")
        self.run_tool(*args, expected_returncode=2)
        proof.unlink()
        self.run_tool(*args, expected_returncode=2)
        self.assertFalse(output.exists())

    def create_build(self, architecture: str) -> tuple[list[Path], Path]:
        artifact = self.work / "artifacts" / architecture
        debs = [
            self.build_deb(artifact, architecture, package=PACKAGE),
            self.build_deb(artifact, architecture, package=f"{PACKAGE}-web"),
        ]
        self.run_tool(
            "build",
            "--deb-dir",
            str(artifact),
            "--output-dir",
            str(artifact),
            *self.identity_arguments(),
            "--architecture",
            architecture,
            "--ci-run-id",
            "12345",
            "--ci-workflow",
            "CI",
            "--ci-workflow-ref",
            "XGroundControl/XSwarmCanvas/.github/workflows/apt-ci.yml@refs/heads/main",
        )
        manifest = artifact / f"{PRODUCT}_{DIST}_{architecture}.build.json"
        return debs, manifest

    def verify_build(
        self,
        architecture: str,
        *,
        upstream_sha: str = UPSTREAM_SHA,
        expected_returncode: int = 0,
    ) -> subprocess.CompletedProcess[str]:
        return self.run_tool(
            "verify-build",
            "--artifact-dir",
            str(self.work / "artifacts"),
            "--deb-output-dir",
            str(self.work / "verified/debs"),
            "--manifest-output-dir",
            str(self.work / "verified/build-manifests"),
            *self.identity_arguments(upstream_sha=upstream_sha),
            "--architecture",
            architecture,
            "--ci-run-id",
            "12345",
            expected_returncode=expected_returncode,
        )

    def test_build_records_pinned_upstream_and_real_deb_metadata(self) -> None:
        for architecture in ("amd64", "arm64"):
            with self.subTest(architecture=architecture):
                debs, manifest_path = self.create_build(architecture)
                manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
                self.assertEqual(manifest["schema"], "xgc2.build-artifact.v1")
                self.assertEqual(manifest["source_sha"], SOURCE_SHA)
                self.assertEqual(manifest["upstream_repository"], UPSTREAM_REPOSITORY)
                self.assertEqual(manifest["upstream_ref"], UPSTREAM_REF)
                self.assertEqual(manifest["upstream_sha"], UPSTREAM_SHA)
                self.assertEqual(manifest["architecture"], architecture)
                self.assertEqual(manifest["debs"], [
                    {
                        "file": deb.name,
                        "package": subprocess.run(
                            ["dpkg-deb", "-f", deb, "Package"],
                            check=True,
                            stdout=subprocess.PIPE,
                            text=True,
                        ).stdout.strip(),
                        "version": DEB_VERSION,
                        "architecture": architecture,
                        "sha256": file_sha256(deb),
                        "size": deb.stat().st_size,
                    }
                    for deb in sorted(debs)
                ])

    def test_build_rejects_deb_for_a_different_architecture(self) -> None:
        artifact = self.work / "wrong-architecture"
        self.build_deb(artifact, "arm64", package=PACKAGE)
        self.build_deb(artifact, "arm64", package=f"{PACKAGE}-web")
        result = self.run_tool(
            "build",
            "--deb-dir",
            str(artifact),
            "--output-dir",
            str(artifact),
            *self.identity_arguments(),
            "--architecture",
            "amd64",
            "--ci-run-id",
            "12345",
            "--ci-workflow",
            "CI",
            "--ci-workflow-ref",
            "repo/.github/workflows/ci.yml@refs/heads/main",
            expected_returncode=2,
        )
        self.assertIn("does not match build architecture", result.stderr)

    def test_build_rejects_a_missing_web_package(self) -> None:
        artifact = self.work / "missing-web-package"
        self.build_deb(artifact, "amd64", package=PACKAGE)
        result = self.run_tool(
            "build",
            "--deb-dir",
            str(artifact),
            "--output-dir",
            str(artifact),
            *self.identity_arguments(),
            "--architecture",
            "amd64",
            "--ci-run-id",
            "12345",
            "--ci-workflow",
            "CI",
            "--ci-workflow-ref",
            "repo/.github/workflows/ci.yml@refs/heads/main",
            expected_returncode=2,
        )
        self.assertIn(f"{PACKAGE}-web", result.stderr)

    def test_build_rejects_application_ids_as_package_names(self) -> None:
        artifact = self.work / "wrong-names"
        self.build_deb(artifact, "amd64", package=PRODUCT)
        self.build_deb(artifact, "amd64", package=PRODUCT + "-web")
        result = self.run_tool(
            "build",
            "--deb-dir",
            str(artifact),
            "--output-dir",
            str(artifact),
            *self.identity_arguments(),
            "--architecture",
            "amd64",
            "--ci-run-id",
            "12345",
            "--ci-workflow",
            "CI",
            "--ci-workflow-ref",
            "repo/.github/workflows/ci.yml@refs/heads/main",
            expected_returncode=2,
        )
        self.assertIn(f"{PACKAGE}-web", result.stderr)

    def test_build_rejects_deb_version_outside_product_contract(self) -> None:
        artifact = self.work / "wrong-version"
        for package in (PACKAGE, f"{PACKAGE}-web"):
            self.build_deb(
                artifact,
                "amd64",
                package=package,
                version=f"{PRODUCT_VERSION}.mismatch~{DIST}",
            )
        result = self.run_tool(
            "build",
            "--deb-dir",
            str(artifact),
            "--output-dir",
            str(artifact),
            *self.identity_arguments(),
            "--architecture",
            "amd64",
            "--ci-run-id",
            "12345",
            "--ci-workflow",
            "CI",
            "--ci-workflow-ref",
            "repo/.github/workflows/ci.yml@refs/heads/main",
            expected_returncode=2,
        )
        self.assertIn("deb version", result.stderr)

    def test_verify_rechecks_deb_and_stages_only_matching_identity(self) -> None:
        debs, manifest = self.create_build("amd64")
        self.verify_build("amd64")
        copied_manifest = self.work / "verified/build-manifests" / manifest.name
        for deb in debs:
            copied_deb = self.work / "verified/debs" / deb.name
            self.assertEqual(file_sha256(copied_deb), file_sha256(deb))
        self.assertEqual(file_sha256(copied_manifest), file_sha256(manifest))

        result = self.verify_build("amd64", upstream_sha="4" * 40, expected_returncode=2)
        self.assertIn("no matching, valid build manifest", result.stderr)

    def test_verify_rejects_a_deb_modified_after_manifest_creation(self) -> None:
        debs, _manifest = self.create_build("amd64")
        deb = debs[0]
        with deb.open("ab") as stream:
            stream.write(b"tampered\n")
        result = self.verify_build("amd64", expected_returncode=2)
        # Older dpkg-deb accepts trailing bytes and the manifest catches the
        # changed digest; newer dpkg-deb rejects the corrupt archive itself.
        self.assertTrue(
            "deb metadata mismatch" in result.stderr or "dpkg-deb" in result.stderr,
            result.stderr,
        )
        self.assertFalse((self.work / "verified/debs" / deb.name).exists())

if __name__ == "__main__":
    unittest.main()
