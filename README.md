# XSwarmCanvas

Robot visualization and log analysis for the desktop and browser.

## Build

The Linux packages target Ubuntu 20.04, 22.04 and 24.04 on amd64 and arm64.
Use Docker, Git and gzip on a native Linux host. With the signed dependencies
available, run the following from a checkout of the release revision.

```sh
./.xgc2/scripts/build_deb_in_docker.sh --ubuntu-version 24.04 --architecture amd64
```

The build runs installation checks and writes the packages to `debs/`.
The tool versions and image digests are in `xgc2/upstream.lock`.

## Packaging

Report packaging issues to XGroundControl Maintainers at apt@xgroundcontrol.com.
Both packages include the source for the public revision. To check the two
packages for one architecture and Ubuntu release, run the following from
the matching checkout.

```sh
./.xgc2/scripts/check_package_compliance.sh --deb-dir debs
```

## Source

Each revision contains the application, the dependency lock and packaging
scripts. The archive in each package corresponds to that revision.
See [the file-specific terms](LICENSING.md) and [source notices](xgc2/notices/SOURCE.md).
