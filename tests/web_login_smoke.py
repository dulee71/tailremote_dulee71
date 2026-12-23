#!/usr/bin/env python3
"""원격 로그인 창 시험. 가짜 호스트와 헤드리스 Chrome으로 로그인 흐름을 확인한다.

사용법: python tests/web_login_smoke.py [--shots <폴더>]
"""

from __future__ import annotations

import base64
import functools
import http.server
import json
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

from e2e.smoke.cdp import CDPClient
from e2e.smoke.web_harness import MOCK_STATUS, Diagnostics, SmokeHTTPHandler, close_cdp_target, find_chrome, launch_chrome, open_cdp_target

WEB_DIR = Path(__file__).resolve().parent.parent / "web"
TOKEN = "ab" * 32
GOOD = {"username": "dulee", "password": "correct horse battery", "otp": "123456"}


class LoginHost(SmokeHTTPHandler):
    configured = True
    failures = 0
    locked_for = 0
    legacy = False
    attempts: list[dict[str, Any]] = []
    unauthenticated: list[str] = []

    def _allowed(self, path: str) -> bool:
        if not path.startswith("/api/") or path == "/api/login":
            return True
        if self.headers.get("X-TailRemote-Login") == TOKEN:
            return True
        type(self).unauthenticated.append(path)
        if self.legacy:
            self._send_json({"error": "Authentication required.", "authRequired": True}, 401)
        else:
            code = "login-required" if self.configured else "login-not-configured"
            self._send_json({"error": "Sign in to connect.", "code": code, "authRequired": True}, 401)
        return False

    def do_GET(self) -> None:
        path = self.path.split("?")[0]
        if not self._allowed(path):
            return
        if path == "/api/login":
            self._send_json({"configured": self.configured, "authenticated": False, "retryAfter": self.locked_for, "name": "거실 맥북"})
            return
        super().do_GET()

    def do_POST(self) -> None:
        path = self.path.split("?")[0]
        if path != "/api/login":
            if self._allowed(path):
                super().do_POST()
            return
        cls = type(self)
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        cls.attempts.append(body)
        if cls.locked_for:
            self._send_json({"error": "locked", "code": "login-locked", "retryAfter": cls.locked_for}, 429)
        elif body == GOOD:
            cls.failures = 0
            self._send_json({"ok": True, "token": TOKEN})
        else:
            cls.failures += 1
            if cls.failures >= 5:
                cls.locked_for = 600
                self._send_json({"error": "locked", "code": "login-locked", "retryAfter": 600}, 429)
            else:
                self._send_json({"error": "wrong", "code": "login-invalid", "remaining": 5 - cls.failures, "authRequired": True}, 401)


def main() -> int:
    shots = Path(sys.argv[sys.argv.index("--shots") + 1]) if "--shots" in sys.argv else None
    LoginHost.status_state = dict(MOCK_STATUS)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(LoginHost, directory=str(WEB_DIR)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    origin = f"http://127.0.0.1:{server.server_address[1]}"

    with tempfile.TemporaryDirectory(prefix="tailremote-login-smoke-", ignore_cleanup_errors=True) as td:
        proc, ws = launch_chrome(find_chrome(), Path(td))
        cdp = CDPClient(ws)
        diagnostics = Diagnostics()
        cdp.on_event(diagnostics.handle_event)
        try:
            def wait(sid: str, expression: str, what: str) -> Any:
                deadline = time.monotonic() + 8
                while time.monotonic() < deadline:
                    value = cdp.evaluate(f"Boolean(document.getElementById('loginForm')) && ({expression})", sid)
                    if value:
                        return value
                    time.sleep(0.05)
                shown = cdp.evaluate("document.getElementById('connection').innerText", sid)
                raise AssertionError(f"{what}: 화면={shown!r}")

            def shot(sid: str, name: str) -> None:
                if shots:
                    shots.mkdir(parents=True, exist_ok=True)
                    data = cdp.call("Page.captureScreenshot", {"format": "png"}, session_id=sid)["data"]
                    (shots / f"{name}.png").write_bytes(base64.b64decode(data))

            def open_page(width: int = 1280, height: int = 800) -> tuple[str, str]:
                target, sid = open_cdp_target(cdp)
                # --lang 옵션은 리눅스 Chrome에서 무시되므로 화면 언어를 직접 정한다.
                cdp.call("Page.addScriptToEvaluateOnNewDocument", {"source": "Object.defineProperty(navigator, 'languages', {get: () => ['ko-KR']})"}, session_id=sid)
                cdp.call("Emulation.setDeviceMetricsOverride", {"width": width, "height": height, "deviceScaleFactor": 1, "mobile": width < 600}, session_id=sid)
                cdp.call("Page.navigate", {"url": origin + "/"}, session_id=sid)
                return target, sid

            def submit(sid: str, username: str, password: str, otp: str) -> None:
                values = json.dumps({"loginUser": username, "loginPassword": password, "loginOtp": otp})
                cdp.evaluate(f"for (const [id, v] of Object.entries({values})) document.getElementById(id).value = v; document.getElementById('loginSubmit').click()", sid)

            form_ready = "!document.getElementById('loginForm').hidden && !document.getElementById('loginSubmit').disabled && document.getElementById('connectionTitle').textContent"
            error_text = "!document.getElementById('loginError').hidden && document.getElementById('loginError').textContent"

            # 1. 처음 열면 로그인 창이 나오고, 접속 코드 창은 나오지 않는다.
            target, sid = open_page()
            title = wait(sid, form_ready, "로그인 창")
            assert title == "거실 맥북에 로그인", title
            assert cdp.evaluate("document.getElementById('authForm').hidden", sid)
            assert cdp.evaluate("document.activeElement.id", sid) == "loginUser"
            shot(sid, "1-login")

            # 2. 틀리면 남은 횟수를 알려 주고 OTP만 비운다.
            submit(sid, "dulee", "wrong password", "111111")
            assert "4" in wait(sid, error_text, "실패 안내")
            assert cdp.evaluate("document.getElementById('loginOtp').value", sid) == ""
            assert cdp.evaluate("document.getElementById('loginUser').value", sid) == "dulee"
            shot(sid, "2-wrong")

            # 3. 맞으면 로그인 키를 붙여 상태를 읽고, 새로 고쳐도 유지된다.
            submit(sid, *GOOD.values())
            wait(sid, "document.getElementById('loginForm').hidden && !document.getElementById('addVirtualButton').hidden", "로그인 뒤 화면")
            assert cdp.evaluate("sessionStorage.getItem('tailremote.login')", sid) == TOKEN
            assert cdp.evaluate("document.cookie + JSON.stringify(localStorage)", sid).find(TOKEN) < 0
            LoginHost.unauthenticated.clear()
            cdp.call("Page.reload", session_id=sid)
            wait(sid, "document.readyState === 'complete' && !document.getElementById('addVirtualButton').hidden", "새로 고침 뒤 화면")
            assert not LoginHost.unauthenticated, LoginHost.unauthenticated
            close_cdp_target(cdp, target, sid)

            # 4. 새 창에서는 다시 로그인한다. 5회 실패하면 잠기고 남은 시간을 보여 준다.
            target, sid = open_page(390, 844)
            wait(sid, form_ready, "새 창 로그인")
            shot(sid, "3-mobile")
            for left in (4, 3, 2, 1):
                submit(sid, "dulee", "wrong password", "111111")
                wait(sid, f"{error_text} && document.getElementById('loginError').textContent.includes('{left}') && !document.getElementById('loginSubmit').disabled", f"남은 횟수 {left}")
            submit(sid, "dulee", "wrong password", "111111")
            wait(sid, f"document.getElementById('loginSubmit').disabled && /(10:00|9:5\\d)/.test({error_text} || '')", "잠금 안내")
            shot(sid, "4-locked")
            sent = len(LoginHost.attempts)
            submit(sid, *GOOD.values())
            time.sleep(0.3)
            assert len(LoginHost.attempts) == sent, "잠긴 동안 요청을 보냄"
            LoginHost.locked_for = 2
            cdp.call("Page.reload", session_id=sid)
            wait(sid, "document.getElementById('loginSubmit').disabled", "새로 고침 뒤에도 잠금")
            LoginHost.locked_for = LoginHost.failures = 0
            wait(sid, form_ready, "잠금 해제")
            close_cdp_target(cdp, target, sid)

            # 5. 계정이 없는 기기는 등록하라고 안내한다.
            LoginHost.configured = False
            target, sid = open_page()
            wait(sid, "document.getElementById('loginForm').hidden && /TailRemote/.test(document.getElementById('connectionTitle').textContent)", "미등록 안내")
            shot(sid, "5-not-configured")
            close_cdp_target(cdp, target, sid)

            # 6. 로그인 기능이 없는 호스트에서는 예전 접속 코드 창을 쓴다.
            LoginHost.legacy = True
            target, sid = open_page()
            wait(sid, "!document.getElementById('authForm').hidden && document.getElementById('loginForm').hidden", "접속 코드 창")
            close_cdp_target(cdp, target, sid)

            assert not diagnostics.page_errors, diagnostics.page_errors
        finally:
            cdp.close()
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
            server.shutdown()
    print("web_login_smoke: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
