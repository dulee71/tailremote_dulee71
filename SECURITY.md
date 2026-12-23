# Security Policy

## 이 포크의 원격 접속 로그인

아래 원문(영어)의 「Tailnet peer trust」와 「Direct Mode」 설명은 윈도우·맥 앱에서 다음과 같이 바뀝니다. 리눅스 호스트는 원문 그대로입니다.

| 항목 | 동작 |
|---|---|
| 확인하는 곳 | 접속받는 기기. 로그인하지 않은 원격 요청은 기기 이름·연결 방향 확인·깨우기·로그인 외에 모두 401로 거부한다 |
| 계정 미등록 | 원격 접속을 모두 거부한다. 등록·변경·삭제는 그 기기의 앱 화면에서만 한다 |
| 횟수 제한 | 접속해 오는 tailnet 기기별로 5회 실패하면 10분 잠금. 횟수와 잠금은 메모리에만 있어 앱을 다시 켜면 풀린다 |
| 로그인 유지 | 창마다 따로 로그인한다. 요청이나 화면 전송이 5분 동안 없으면 끝난다 |
| 비밀번호 | PBKDF2-HMAC-SHA256 600,000회와 16바이트 솔트. 원문은 저장하지 않는다 |
| OTP | RFC 6238(SHA1, 6자리, 30초, 앞뒤 1단계 허용). 한 번 쓴 번호는 다시 받지 않는다 |
| OTP 비밀키 보관 | 윈도우는 DPAPI로 암호화한다. 맥은 암호화하지 않고 본인만 읽을 수 있는 `settings.json`(권한 0600)에 둔다 |
| 복구 코드 | 1회용 10개. SHA-256 해시만 저장한다 |
| LAN / VPN 직접 연결 | 암호화되지 않은 HTTP라서 켤 수 없다 |
| 공식 업데이트 | 설치하면 로그인 기능이 사라지므로 확인하지도 설치하지도 않는다. 공식판의 보안 수정은 직접 합쳐야 한다 |

이미 그 기기에 로그인한 사용자나 관리자 권한을 가진 프로그램은 막지 못합니다.

## Security Model

TailRemote is designed around peer-to-peer, end-to-end encrypted remote access:

- **Tailscale mode (default)**: All signaling and media run directly over your private Tailscale WireGuard tailnet via Tailscale Serve HTTPS (`7443`) and WebRTC DTLS/SRTP, with no third-party relay servers and no TailRemote account.
- **Direct Mode (LAN / VPN)**: Serves the web UI, authentication, and signaling over plain HTTP (no built-in TLS) using a host-generated access token, per-IP rate limiting, and `HttpOnly`/`SameSite` session cookies, with WebRTC DTLS/SRTP for media and data. Because HTTP authentication and WebRTC signaling are unencrypted, an active or passive attacker on an untrusted LAN can intercept the access token or session cookie, or perform a man-in-the-middle attack on signaling SDP (including DTLS fingerprints). Use Direct Mode only on a trusted private LAN or inside an encrypted VPN/mesh tunnel, and never expose the Direct Mode port to the public internet or untrusted networks.
- **Privileged input (Remote Unlock)**: On macOS, uses a minimal local-only `SMAppService` LaunchDaemon that accepts input only from the authenticated local host process for the active console user. On Windows, runs via a `LocalSystem` Windows Service that launches the host in the active console session for Session 0, lock-screen capture, and SAS (`Ctrl+Alt+Del`) access, and requires a protected admin-only installation directory (such as the standard installer).

## Explicitly Out of Scope

The following are intentional design boundaries and are not treated as security vulnerabilities:

- **Tailnet peer trust**: In Tailscale mode, access control is delegated to Tailscale ACLs and node sharing. TailRemote is designed for unattended access and intentionally does not add per-session approval prompts or secondary account matching on top of Tailscale.
- **Direct Mode transport and short codes**: Direct Mode is for trusted LAN/VPN networks only (plain HTTP signaling with a 6-character code and per-source exponential backoff).
- **Authorized viewer actions**: Once a viewer is authorized to control the remote desktop, normal desktop actions (such as file uploads, clipboard sync, or triggering an official signed host update) are expected behavior, not privilege escalation.
- **Personal file transfers**: Files transferred between your own devices intentionally omit forced Mark-of-the-Web or quarantine attributes.
- **Update checks and unsigned test builds**: Periodic update checks contact `https://updates.tailremote.com/latest.json` (no analytics or user tracking). Self-built or unsigned development builds intentionally skip release signature pinning.
- **Unverified static/automated scans**: Reports must include a concrete, reproducible proof of concept against a running current release rather than unverified static-analysis or automated checklist output.

## Release Integrity & Privacy

- Official published releases on `github.com/LewisOrton/tailremote/releases` are built directly from public source on GitHub-hosted Actions runners and ship with SHA-256 checksums (`SHA256SUMS.txt`), GitHub build provenance attestations, and OS code signatures (Apple Developer ID signing and notarization on macOS; Authenticode EV on Windows when signing is configured; unsigned CI or fork builds are for testing only).
- TailRemote collects zero telemetry, analytics, or user data (aside from standard HTTPS requests to `https://updates.tailremote.com/latest.json` when checking for updates). All video, audio, and input stays peer-to-peer on your own network.

## Supported Versions

Security fixes are released for the latest version of TailRemote.

| Version | Supported |
| :--- | :--- |
| Latest release | Yes |
| Older releases | No (please update to the latest release) |

## Crash Dump & Diagnostic Privacy

- **Do not attach `.dmp` process/memory dumps or public cloud-drive dump links to public GitHub issues**, as memory dumps may contain private paths, clipboard contents, or session data.
- For public bug reports, share only redacted `tailremote status` output, `Copy for AI` diagnostics, or plain-text stack traces.
- If a raw crash dump is requested for investigation, send it privately to **`hello@lewiso.com`** (prefer minimal thread/stack minidumps over full memory dumps). Dumps are deleted immediately after investigation.

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, use **[GitHub Private Vulnerability Reporting (Security Advisories)](https://github.com/LewisOrton/tailremote/security/advisories/new)** to send a private report directly to Lewis Orton.

Please include:
- A clear description of the vulnerability and potential impact
- Steps to reproduce or a minimal proof of concept
- Affected platform (macOS, Windows, Linux / Omarchy, or Web viewer) and TailRemote version

I aim to acknowledge reports within 48 hours and coordinate a fix before public disclosure.

## Security Acknowledgments

Thanks to the following community members for responsibly reporting security improvements:

- **v2.3.0**: @ATTILA-KRB, @BenjaminJornet, @gavinmcfall, @imateusdev, @Laertees, @Liam-G, @sancri430-dev, @stilwellj1983, @sudoBrandino
