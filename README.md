# DiskThings

[简体中文](README.zh-CN.md) | English

DiskThings is a lightweight, native macOS utility for inspecting and managing external drives. It reads device, volume, S.M.A.R.T., and NVMe health data through macOS system services and provides mount, unmount, Finder, report-copying, and safe-eject actions in one focused interface.

![DiskThings health dashboard](docs/health-dashboard.png)

## Features

- Detect external physical drives and their APFS or standard volumes.
- Show vendor, model, firmware revision, serial number (masked until revealed), capacity, bus protocol, partition scheme, block size, mount path, and write access.
- "Connection & I/O" tab: physical interconnect, transport (UAS / BOT / NVMe / SATA), USB version and negotiated link speed, VID:PID, power allocation, and PCIe link generation and width, with a hint when the link is degraded or UAS is not in use.
- "All Properties" tab listing every raw field read (DiskArbitration, diskutil, raw S.M.A.R.T. data, partition map, APFS container, each IOKit node of the device chain, volume attributes, file-system capabilities, and the mount table), searchable, collapsible by source, and copyable; serial-number fields are masked by default.
- Graphical dashboard: ring gauges for remaining life, spare capacity (with threshold tick), unsafe-shutdown ratio, and controller busy ratio; temperature zone scale and history; lifetime read/write and command ratio bars; full-drive-write blocks; link speed and power allocation scales; I/O read/write split, latency and average block size comparisons; per-volume capacity segments and usage rings.
- Live read/write throughput chart (sampled every second) plus I/O totals, operation counts, average latency, errors, and retries since the drive was attached.
- Partition layout and detailed per-volume attributes: exact file system, UUIDs, allocation block size, free space including purgeable data, maximum file size, case sensitivity, journaling, ownership, cloning/compression support, encryption and lock state, and APFS container.
- Display S.M.A.R.T./NVMe temperature, power-on hours, power cycles, unsafe shutdowns, remaining life, spare capacity, media errors, and error-log entries.
- Show lifetime data read/written, host command counts, and controller busy time when the device exposes them, plus derived average daily writes, full-drive writes, and power-on years.
- Overall health assessment (Good / Needs attention / At risk) based on S.M.A.R.T. status, media errors, remaining life, spare capacity, and temperature, with specific warnings.
- Open mounted volumes in Finder, mount or unmount individual volumes, mount/unmount all volumes, and safely eject a physical drive.
- Menu bar icon to open or mount volumes and safely eject one or all external drives without opening the main window (can be turned off in Settings).
- Copy a report to the clipboard, or export it as plain text or JSON to keep a record of drive health over time.
- Query drives in parallel and time out stalled disk queries so one slow device cannot freeze the interface.
- Run locally with no analytics, account, or network dependency.

## Requirements

- macOS 13 Ventura or later.
- Apple Silicon or Intel Mac. Release archives are universal binaries.
- Detailed health fields depend on the drive and USB/Thunderbolt bridge. Some devices expose only basic information.

## Download

Download the latest `DiskThings-*-macos-universal.zip` from [GitHub Releases](../../releases/latest), unzip it, and move `DiskThings.app` to Applications.

The downloadable build is ad-hoc signed and not notarized. On first launch, use Control-click > Open if macOS asks you to confirm the application.

## Build From Source

Install Apple's Command Line Tools, then run:

```bash
git clone https://github.com/cndichengyu/DiskThings.git
cd DiskThings
chmod +x build.sh package.sh
chmod +x test.sh
./test.sh
./build.sh
open build/DiskThings.app
```

Build only one architecture when needed:

```bash
ARCHS=arm64 ./build.sh
ARCHS=x86_64 ./build.sh
```

Create the universal release archive and checksum:

```bash
./package.sh
```

## Project Structure

```text
Sources/Models.swift          Data models, health assessment, and report generation
Sources/DiskService.swift     diskutil invocation and parsing
Sources/IORegistryProbe.swift IOKit hardware, link, and I/O counter probing
Sources/DiskArbitrationProbe.swift Whole-disk facts without opening the raw device
Sources/RawProperties.swift   Raw property flattening and sensitive-field detection
Sources/Charts.swift          Dashboard chart components
Sources/PropertiesView.swift  "All Properties" tab
Sources/DriveStore.swift      App state, disk operations, and live throughput sampling
Sources/Views.swift           SwiftUI interface and menu bar extra
Sources/DiskThingsApp.swift   App entry point
Resources/AppIcon.icns   macOS application icon
Assets/AppIcon.png       1024px icon source
Tools/generate_icon.py   Reproducible icon generator
Tests/SMARTParserTests.swift  SMART/NVMe parser tests
build.sh                 Universal app builder
test.sh                  Native parser test runner
package.sh               Release archive and SHA-256 generator
```

## Privacy and Safety

DiskThings reads drive information through DiskArbitration, IOKit, and `/usr/sbin/diskutil` invoked directly without a shell; whole-disk details come from DiskArbitration so the raw device is normally not opened. It does not upload drive information. Safe eject is the default removal action; forced unmounting is intentionally not exposed. Serial numbers are left out of copied and exported reports unless enabled in Settings; reports can still contain volume names, mount paths, UUIDs, and device-tree paths, so review them before posting publicly.

## Contributing

Issues and pull requests are welcome. Please include the macOS version, drive model, connection type, and filesystem when reporting device-detection problems. Do not include a drive serial number unless it is necessary and intentionally redacted.

## License

[MIT](LICENSE)
