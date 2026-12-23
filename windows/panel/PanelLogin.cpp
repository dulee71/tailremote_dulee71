#include "PanelState.h"
#include <cstdio>

// 원격 접속 계정 등록 창: 계정과 비밀번호 → QR과 OTP 확인 → 복구 코드.
namespace panel_ui {
namespace {
using tv::i18n::Key;

enum class Step { Account, Otp, Recovery };
enum class Action { Enroll, Confirm, Remove };
enum LoginID {
    LoginPrimary = 401, LoginCancel, LoginCopy,
    LblTitle = 410, LblHint, LblUser, LblPassword, LblAgain, LblKey, LblOtp, LblError,
    EdUser = 430, EdPassword, EdAgain, EdKey, EdOtp, EdCodes
};

struct Reply {
    Action action = Action::Enroll;
    panel::LoginCall call;
};

HWND dialog = nullptr;
Step step = Step::Account;
bool waiting = false;
std::optional<QrCode> enrollQr;
HFONT fontText = nullptr, fontTitle = nullptr, fontMono = nullptr;
HBRUSH cardBrush = nullptr;

constexpr int kDialogW = 400, kPad = 24, kFieldH = 32;
constexpr int kStepH[] = {338, 522, 352};
constexpr int kQrTile = 200, kQrTop = 84;

HWND item(int id) { return GetDlgItem(dialog, id); }
bool isField(int id) { return id >= EdUser && id <= EdCodes; }

std::wstring clean(std::wstring text) {
    const auto first = text.find_first_not_of(L" \t\r\n");
    if (first == std::wstring::npos) return {};
    return text.substr(first, text.find_last_not_of(L" \t\r\n") - first + 1);
}

// 같은 한글도 조합 방식이 다르면 다른 비밀번호가 된다. 웹 화면과 똑같이 NFC로 맞춘다.
std::string normalized(const std::wstring &text) {
    if (text.empty()) return {};
    const int need = NormalizeString(NormalizationC, text.c_str(), int(text.size()), nullptr, 0);
    if (need <= 0) return utf8(text);
    std::wstring out(size_t(need), L'\0');
    const int got = NormalizeString(NormalizationC, text.c_str(), int(text.size()), out.data(), need);
    if (got <= 0) return utf8(text);
    out.resize(size_t(got));
    return utf8(out);
}

void createFonts() {
    auto make = [](int size, int weight, const wchar_t *family) {
        return CreateFontW(-px(size), 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS, CLEARTYPE_NATURAL_QUALITY, DEFAULT_PITCH, family);
    };
    fontText = make(13, FW_NORMAL, L"Segoe UI");
    fontTitle = make(16, FW_SEMIBOLD, L"Segoe UI");
    fontMono = make(13, FW_NORMAL, L"Consolas");
}

void setError(const std::wstring &text) {
    SetWindowTextW(item(LblError), text.c_str());
    if (!text.empty()) NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, item(LblError), OBJID_CLIENT, CHILDID_SELF);
}

void setWaiting(bool on) {
    waiting = on;
    for (int id : {int(LoginPrimary), int(LoginCancel), int(EdUser), int(EdPassword), int(EdAgain), int(EdOtp)})
        EnableWindow(item(id), !on);
}

void place(int id, int x, int y, int w, int h, bool show = true) {
    HWND control = item(id);
    if (show) {
        // 글자가 테두리에 붙지 않게 입력 칸 안쪽에 놓는다. 테두리는 창이 직접 그린다.
        if (isField(id)) {
            const int inset = id == EdCodes ? 8 : (h - 18) / 2;
            MoveWindow(control, px(x + 10), px(y + inset), px(w - 20), px(h) - 2 * px(inset), TRUE);
        } else {
            MoveWindow(control, px(x), px(y), px(w), px(h), TRUE);
        }
    }
    ShowWindow(control, show ? SW_SHOWNA : SW_HIDE);
}

RECT fieldFrame(int id) {
    RECT r{};
    GetWindowRect(item(id), &r);
    MapWindowPoints(nullptr, dialog, reinterpret_cast<POINT *>(&r), 2);
    InflateRect(&r, px(10), id == EdCodes ? px(8) : (px(kFieldH) - (r.bottom - r.top)) / 2);
    return r;
}

void showStep(Step next) {
    step = next;
    const bool account = step == Step::Account, otp = step == Step::Otp, recovery = step == Step::Recovery;
    const int inner = kDialogW - 2 * kPad, h = kStepH[int(step)];

    RECT r{}, owner{};
    GetWindowRect(mainWindow, &owner);
    MONITORINFO mi{sizeof mi};
    GetMonitorInfoW(MonitorFromWindow(mainWindow, MONITOR_DEFAULTTONEAREST), &mi);
    if (IsWindowVisible(dialog)) GetWindowRect(dialog, &r);
    else r = owner;
    const int w = px(kDialogW), hp = px(h);
    const int x = std::clamp<int>((r.left + r.right - w) / 2, mi.rcWork.left, std::max(mi.rcWork.left, mi.rcWork.right - w));
    const int y = std::clamp<int>((r.top + r.bottom - hp) / 2, mi.rcWork.top, std::max(mi.rcWork.top, mi.rcWork.bottom - hp));
    SetWindowPos(dialog, nullptr, x, y, w, hp, SWP_NOZORDER | SWP_NOACTIVATE);

    SetWindowTextW(item(LblTitle), T(recovery ? Key::LoginRecoveryTitle : Key::LoginCardTitle).c_str());
    SetWindowTextW(item(LblHint), T(recovery ? Key::LoginRecoveryHint : Key::LoginScanHint).c_str());
    SetWindowTextW(item(LoginPrimary),
                   T(account ? Key::LoginNextBtn : otp ? Key::LoginConfirmBtn : Key::LoginDoneBtn).c_str());

    place(LblTitle, kPad, 18, inner, 24);
    place(LblHint, kPad, 44, inner, recovery ? 72 : 36, !account);

    place(LblUser, kPad, 54, inner, 18, account);
    place(EdUser, kPad, 74, inner, kFieldH, account);
    place(LblPassword, kPad, 114, inner, 18, account);
    place(EdPassword, kPad, 134, inner, kFieldH, account);
    place(LblAgain, kPad, 174, inner, 18, account);
    place(EdAgain, kPad, 194, inner, kFieldH, account);

    place(LblKey, kPad, 294, inner, 18, otp);
    place(EdKey, kPad, 314, inner, kFieldH, otp);
    place(LblOtp, kPad, 354, inner, 18, otp);
    place(EdOtp, kPad, 374, inner, kFieldH, otp);

    place(EdCodes, kPad, 124, inner, 124, recovery);

    const int buttonY = h - 20 - 34;
    place(LblError, kPad, buttonY - 48, inner, 38, !recovery);
    place(LoginPrimary, kDialogW - kPad - 116, buttonY, 116, 34);
    place(LoginCancel, kDialogW - kPad - 116 - 8 - 96, buttonY, 96, 34, !recovery);
    place(LoginCopy, kPad, buttonY, 140, 34, recovery);

    setError(L"");
    InvalidateRect(dialog, nullptr, TRUE);
    if (account) SetFocus(item(GetWindowTextLengthW(item(EdUser)) ? EdPassword : EdUser));
    if (otp) SetFocus(item(EdOtp));
    if (recovery) SetFocus(item(LoginCopy));
}

void callHost(Action action, const wchar_t *method, const wchar_t *path, std::string body) {
    HWND target = mainWindow;
    std::thread([=, body = std::move(body)] {
        auto reply = std::make_unique<Reply>();
        reply->action = action;
        reply->call = panel::loginRequest(method, path, body);
        if (PostMessageW(target, loginDone, 0, (LPARAM)reply.get()))
            reply.release();
    }).detach();
}

void submit() {
    if (waiting) return;
    setError(L"");
    if (step == Step::Recovery) {
        DestroyWindow(dialog);
        return;
    }
    auto doc = tv::MutJsonDoc::object();
    if (step == Step::Account) {
        const auto password = getText(item(EdPassword));
        if (password != getText(item(EdAgain))) {
            setError(T(Key::LoginErrMismatch));
            SetFocus(item(EdAgain));
            return;
        }
        doc.root().set("username", normalized(clean(getText(item(EdUser))))).set("password", normalized(password));
        setWaiting(true);
        callHost(Action::Enroll, L"POST", L"/api/login/enroll", doc.dump());
    } else {
        doc.root().set("otp", utf8(getText(item(EdOtp))));
        setWaiting(true);
        callHost(Action::Confirm, L"POST", L"/api/login/confirm", doc.dump());
    }
}

void cancel() {
    // 복구 코드는 다시 볼 수 없으므로 「완료」로만 닫는다.
    if (!waiting && step != Step::Recovery) DestroyWindow(dialog);
}

std::wstring grouped(const std::string &secret) {
    std::wstring out;
    for (size_t i = 0; i < secret.size(); ++i) {
        if (i && i % 4 == 0) out += L' ';
        out += wchar_t(secret[i]);
    }
    return out;
}

void onEnrolled(const tv::JsonVal &root) {
    for (int id : {int(EdPassword), int(EdAgain), int(EdOtp)}) SetWindowTextW(item(id), L"");
    enrollQr = QrCode::encodeText(root.str("uri").c_str());
    SetWindowTextW(item(EdKey), grouped(root.str("secret")).c_str());
    showStep(Step::Otp);
}

void onConfirmed(const tv::JsonVal &root) {
    std::wstring codes;
    int n = 0;
    root["recoveryCodes"].forEachArray([&](tv::JsonVal code) {
        if (n) codes += n % 2 ? L"    " : L"\r\n";
        codes += wide(std::string(code.str()));
        ++n;
    });
    enrollQr.reset();
    SetWindowTextW(item(EdKey), L"");
    SetWindowTextW(item(EdOtp), L"");
    SetWindowTextW(item(EdCodes), codes.c_str());
    showStep(Step::Recovery);
}

void onFailed(const std::string &code) {
    if (code == "enroll-expired") showStep(Step::Account);
    setError(T(code == "enroll-username"   ? Key::LoginErrUser
               : code == "enroll-password" ? Key::LoginErrPassword
               : code == "enroll-expired"  ? Key::LoginErrExpired
               : code == "enroll-otp"      ? Key::LoginErrOtp
                                           : Key::LoginErrFailed));
    HWND field = item(code == "enroll-username" ? EdUser : step == Step::Otp ? EdOtp : EdPassword);
    SetFocus(field);
    SendMessageW(field, EM_SETSEL, 0, -1);
}

void paintDialog(HWND w) {
    ensureD2D();
    PAINTSTRUCT ps{};
    HDC dc = BeginPaint(w, &ps);
    RECT cr{};
    GetClientRect(w, &cr);
    const int cw = std::max(1L, cr.right), ch = std::max(1L, cr.bottom);
    HDC mem = CreateCompatibleDC(dc);
    HBITMAP bmp = CreateCompatibleBitmap(dc, cw, ch);
    auto oldBmp = SelectObject(mem, bmp);
    if (theme.d2dRT) {
        RECT lr{0, 0, cw, ch};
        theme.d2dRT->BindDC(mem, &lr);
        theme.d2dRT->BeginDraw();
        theme.d2dRT->SetTransform(D2D1::Matrix3x2F::Identity());
        theme.d2dRT->Clear(d2dColor(theme.card));
        auto edge = makeBrush(theme.line);
        theme.d2dRT->DrawRectangle(D2D1::RectF(0.5f, 0.5f, float(cw) - 0.5f, float(ch) - 0.5f), edge.Get(), 1.0f);
        const HWND focus = GetFocus();
        for (int id = EdUser; id <= EdCodes; ++id) {
            if (!(GetWindowLongPtrW(item(id), GWL_STYLE) & WS_VISIBLE)) continue;
            const RECT f = fieldFrame(id);
            const bool active = focus == item(id);
            fillRoundRect(float(f.left), float(f.top), float(f.right - f.left), float(f.bottom - f.top), pxf(8.0f),
                          theme.bg, active ? theme.accent : theme.line, 1.0f, active ? 2.0f : 1.0f);
        }
        if (step == Step::Otp && enrollQr && enrollQr->getSize() > 0) {
            const float tile = float(px(kQrTile)), left = float((cw - px(kQrTile)) / 2), top = float(px(kQrTop));
            fillRoundRect(left, top, tile, tile, pxf(10.0f), RGB(255, 255, 255), theme.line, 1.0f, 1.0f);
            const int n = enrollQr->getSize();
            const int module = std::max(1, px(kQrTile) / (n + 8));
            const float qx = left + float((px(kQrTile) - n * module) / 2), qy = top + float((px(kQrTile) - n * module) / 2);
            auto black = makeBrush(RGB(0, 0, 0));
            theme.d2dRT->SetAntialiasMode(D2D1_ANTIALIAS_MODE_ALIASED);
            for (int y = 0; y < n; ++y)
                for (int x = 0; x < n; ++x)
                    if (enrollQr->getModule(x, y))
                        theme.d2dRT->FillRectangle(D2D1::RectF(qx + float(x * module), qy + float(y * module),
                                                               qx + float((x + 1) * module), qy + float((y + 1) * module)),
                                                   black.Get());
            theme.d2dRT->SetAntialiasMode(D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        }
        theme.d2dRT->EndDraw();
    }
    BitBlt(dc, 0, 0, cw, ch, mem, 0, 0, SRCCOPY);
    SelectObject(mem, oldBmp);
    DeleteObject(bmp);
    DeleteDC(mem);
    EndPaint(w, &ps);
}

void createControls(HWND w) {
    dialog = w;
    auto add = [w](const wchar_t *cls, int id, DWORD style, HFONT font, const std::wstring &text = {}) {
        HWND h = CreateWindowExW(0, cls, text.c_str(), WS_CHILD | style, 0, 0, 1, 1, w, (HMENU)(INT_PTR)id,
                                 GetModuleHandleW(nullptr), nullptr);
        SendMessageW(h, WM_SETFONT, (WPARAM)font, FALSE);
        return h;
    };
    // 라벨을 입력 칸 바로 앞에 만들어야 화면 읽기 프로그램이 칸 이름으로 읽는다.
    auto label = [&](int id, Key key) { add(L"STATIC", id, SS_NOPREFIX, fontText, T(key)); };
    constexpr DWORD kEdit = WS_TABSTOP | ES_AUTOHSCROLL;
    add(L"STATIC", LblTitle, SS_NOPREFIX, fontTitle);
    add(L"STATIC", LblHint, SS_NOPREFIX, fontText);
    label(LblUser, Key::LoginUserLabel);
    SendMessageW(add(L"EDIT", EdUser, kEdit, fontText, wide(model.loginUsername)), EM_SETLIMITTEXT, 48, 0);
    label(LblPassword, Key::LoginPasswordLabel);
    SendMessageW(add(L"EDIT", EdPassword, kEdit | ES_PASSWORD, fontText), EM_SETLIMITTEXT, 128, 0);
    label(LblAgain, Key::LoginPasswordAgain);
    SendMessageW(add(L"EDIT", EdAgain, kEdit | ES_PASSWORD, fontText), EM_SETLIMITTEXT, 128, 0);
    label(LblKey, Key::LoginKeyLabel);
    add(L"EDIT", EdKey, kEdit | ES_READONLY, fontMono);
    label(LblOtp, Key::LoginOtpLabel);
    SendMessageW(add(L"EDIT", EdOtp, kEdit | ES_NUMBER, fontMono), EM_SETLIMITTEXT, 6, 0);
    add(L"EDIT", EdCodes, WS_TABSTOP | ES_MULTILINE | ES_READONLY, fontMono);
    add(L"STATIC", LblError, SS_NOPREFIX, fontText);
    for (auto [id, key] : {std::pair{LoginCopy, Key::LoginCopyCodes}, std::pair{LoginCancel, Key::VddCancelBtn},
                           std::pair{LoginPrimary, Key::LoginNextBtn}})
        SetWindowSubclass(add(L"BUTTON", id, WS_TABSTOP | BS_OWNERDRAW, fontText, T(key)), hoverProc, 1, 0);
}
} // namespace

LRESULT CALLBACK loginProc(HWND w, UINT msg, WPARAM a, LPARAM b) {
    switch (msg) {
    case WM_CREATE: {
        BOOL dark = theme.darkMode ? TRUE : FALSE;
        DwmSetWindowAttribute(w, 20, &dark, sizeof dark);
        DWORD corner = 2; // DWMWCP_ROUND
        DwmSetWindowAttribute(w, 33, &corner, sizeof corner);
        waiting = false;
        cardBrush = CreateSolidBrush(theme.card);
        createFonts();
        createControls(w);
        return 0;
    }
    case WM_NCHITTEST: {
        LRESULT hit = DefWindowProcW(w, msg, a, b);
        return hit == HTCLIENT ? HTCAPTION : hit;
    }
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT:
        paintDialog(w);
        return 0;
    case WM_DRAWITEM: {
        const auto &d = *(DRAWITEMSTRUCT *)b;
        drawDialogButton(d, d.CtlID == LoginPrimary);
        return TRUE;
    }
    case WM_CTLCOLOREDIT:
    case WM_CTLCOLORSTATIC: {
        const int id = GetDlgCtrlID((HWND)b);
        const bool field = isField(id);
        SetBkColor((HDC)a, field ? theme.bg : theme.card);
        SetTextColor((HDC)a, id == LblError             ? (theme.darkMode ? RGB(255, 138, 128) : RGB(190, 40, 34))
                             : field || id == LblTitle ? theme.ink
                                                       : theme.muted);
        return (LRESULT)(field ? theme.surfaceBrush : cardBrush);
    }
    case WM_COMMAND:
        if (isField(LOWORD(a)) && (HIWORD(a) == EN_SETFOCUS || HIWORD(a) == EN_KILLFOCUS)) {
            InvalidateRect(w, nullptr, FALSE);
            return 0;
        }
        if (HIWORD(a) != BN_CLICKED) break;
        if (LOWORD(a) == LoginPrimary) submit();
        else if (LOWORD(a) == LoginCancel) cancel();
        else if (LOWORD(a) == LoginCopy) {
            copyTextToClipboard(getText(item(EdCodes)));
            SetWindowTextW(item(LoginCopy), T(Key::BtnCopied).c_str());
        }
        return 0;
    case WM_CLOSE:
        cancel();
        return 0;
    case WM_DESTROY:
        for (int id = EdUser; id <= EdCodes; ++id) SetWindowTextW(item(id), L"");
        for (HFONT *f : {&fontText, &fontTitle, &fontMono}) {
            if (*f) DeleteObject(*f);
            *f = nullptr;
        }
        if (cardBrush) DeleteObject(cardBrush);
        cardBrush = nullptr;
        enrollQr.reset();
        dialog = nullptr;
        dialogs.loginWindow = nullptr;
        return 0;
    }
    return DefWindowProcW(w, msg, a, b);
}

void openLoginDialog() {
    if (dialogs.loginWindow) {
        SetForegroundWindow(dialogs.loginWindow);
        return;
    }
    dialogs.loginWindow = CreateWindowExW(WS_EX_TOOLWINDOW, loginClass, T(Key::LoginCardTitle).c_str(),
                                          WS_POPUP | WS_CLIPCHILDREN, 0, 0, px(kDialogW), px(kStepH[0]), mainWindow,
                                          nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!dialogs.loginWindow) return;
    showStep(Step::Account);
    ShowWindow(dialogs.loginWindow, SW_SHOW);
    SetFocus(item(GetWindowTextLengthW(item(EdUser)) ? EdPassword : EdUser));
}

void removeLoginAccount() {
    if (MessageBoxW(mainWindow, T(Key::LoginRemoveConfirm).c_str(), T(Key::AppTitle).c_str(),
                    MB_ICONWARNING | MB_YESNO | MB_DEFBUTTON2) != IDYES)
        return;
    callHost(Action::Remove, L"DELETE", L"/api/login/account", {});
}

// Enter와 Esc를 처리했으면 true.
bool loginDialogKey(const MSG &msg) {
    if (!dialog || msg.message != WM_KEYDOWN || (msg.hwnd != dialog && !IsChild(dialog, msg.hwnd))) return false;
    if (msg.wParam == VK_ESCAPE) {
        cancel();
        return true;
    }
    if (msg.wParam == VK_RETURN) {
        const int id = GetDlgCtrlID(msg.hwnd);
        SendMessageW(dialog, WM_COMMAND, MAKEWPARAM(id == LoginCancel || id == LoginCopy ? id : LoginPrimary, BN_CLICKED), 0);
        return true;
    }
    return false;
}

void onLoginDone(LPARAM payload) {
    std::unique_ptr<Reply> reply((Reply *)payload);
    if (!mainWindow || !reply) return;
    const bool ok = reply->call.status >= 200 && reply->call.status < 300;
    refresh();
    if (reply->action == Action::Remove) {
        if (!ok)
            MessageBoxW(mainWindow, T(Key::LoginErrFailed).c_str(), T(Key::AppTitle).c_str(), MB_ICONWARNING);
        return;
    }
    if (!dialog) return;
    setWaiting(false);
    auto doc = tv::JsonDoc::parse(reply->call.body);
    if (!ok || !doc.isObject()) {
        onFailed(doc.isObject() ? doc.root().str("code") : std::string{});
    } else if (reply->action == Action::Enroll) {
        onEnrolled(doc.root());
    } else {
        onConfirmed(doc.root());
    }
}

} // namespace panel_ui
