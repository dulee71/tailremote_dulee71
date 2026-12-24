# Development, Packaging & Testing

This document covers building TailRemote from source, signing/notarizing macOS releases, and running end-to-end tests.

---

## Build from Source

### macOS
Requires Xcode Command Line Tools (Swift 5.10+) and CMake on Apple Silicon or Intel (macOS 13.0+):

```sh
./tailrtc/scripts/build_mbedtls_min.sh
./macos/install.sh
open ~/Applications/TailRemote_Dulee71.app
```

This builds `TailRemote_Dulee71.app`, installs it to `~/Applications/TailRemote_Dulee71.app`, and symlinks the CLI to `/opt/homebrew/bin/tailremote` (`/usr/local/bin/tailremote` on Intel).

> 이 포크: 공식판이나 이름을 바꾸기 전 앱(`TailRemote.app`)이 `/Applications` 또는 `~/Applications`에 있으면 함께 켜지지 않도록 먼저 종료하고 휴지통으로 옮깁니다. 두 앱은 같은 포트(17581)와 설정 파일을 씁니다. 인증서 없이 빌드하면 다시 빌드할 때마다 macOS가 화면 기록·손쉬운 사용 권한을 다시 물을 수 있습니다.

The build targets the host architecture. Set `VERSION=x.y.z` to stamp the bundle version, and `ARCH=x86_64` or `ARCH=arm64` (for both scripts) to pick the architecture explicitly.

Settings are persisted in `~/Library/Application Support/TailRemote/settings.json`.

### Windows
Requires CMake 3.24+ and Visual Studio 2022 Build Tools. See [windows/README.md](../windows/README.md) for full Windows setup and build instructions:

```powershell
.\windows\build.ps1 -Architecture x64
```

### Omarchy / Arch Linux
Requires CMake, Ninja, GCC, `wayland`, `wayland-protocols`, `libpipewire`, `wl-clipboard`, and `curl`:

```sh
./tailrtc/scripts/build_mbedtls_min.sh
cmake -S linux -B linux/build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build linux/build
ctest --test-dir linux/build --output-on-failure
```

### Slim WebRTC Source Build (macOS Benchmark / Receiver Harness Only)
Production macOS, Windows, and Linux builds use the in-tree C `tailrtc/` engine. If you want to run the macOS head-to-head `MediaTransport` benchmark against libwebrtc M158 as a reference receiver:

```sh
# macOS: build slim WebRTC.xcframework for the reference receiver / benchmark harness
./scripts/webrtc/build-macos.sh
TAILREMOTE_WEBRTC_LOCAL_PATH=/path/to/WebRTC.xcframework swift test --package-path macos
```

---

## Packaging & Notarization (macOS Release)

To build a signed `.dmg` and `.zip` for distribution (requires a `Developer ID Application` certificate):

```sh
# One-time setup for Apple notarization credentials
xcrun notarytool store-credentials tailremote \
  --apple-id <your-apple-id> \
  --team-id <YOUR_TEAM_ID> \
  --password <app-specific-password>

# Build, sign with hardened runtime, notarize, and staple
NOTARY_PROFILE=tailremote ./macos/release.sh
```

Output artifacts are written to `macos/dist/`.

---

## End-to-End Tests

With a virtual display active on macOS, run the visual input fixture on the host:

```sh
swift tests/e2e/input-fixture.swift
```

On the viewer machine (Chrome + Node.js 22+):

```sh
HEADED=1 node tests/e2e/viewer.mjs "$HOST_URL/display/virtual" --fixture
```
