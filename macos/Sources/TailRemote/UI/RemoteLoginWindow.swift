import AppKit

// MARK: - 접속 계정 카드

@MainActor
final class LoginAccountCard {
    let view = NSView()
    var onSetUp: (() -> Void)?
    var onRemove: (() -> Void)?

    let setUpButton = ModernButton(variant: .primary)
    let removeButton = ModernButton(variant: .secondary)
    let subtitleLabel = HubTheme.makeLabel("", size: 12.5, color: .secondaryLabelColor, singleLine: false)
    private let titleLabel = HubTheme.makeLabel("", size: 15, weight: .semibold)
    private let iconBadge = IconBadge(size: 40, cornerRadius: 11, symbol: "lock.shield", symbolSize: 18, tone: .warning)

    init() {
        view.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.preferredMaxLayoutWidth = 370
        let text = HubTheme.makeStack([titleLabel, subtitleLabel], orientation: .vertical, alignment: .leading, spacing: 2)
        let header = HubTheme.makeStack([iconBadge.view, text], orientation: .horizontal, alignment: .centerY, spacing: 12)
        let buttons = HubTheme.makeStack([setUpButton, removeButton], orientation: .horizontal, alignment: .centerY, spacing: 8)
        let root = HubTheme.makeStack([header, buttons], orientation: .vertical, alignment: .leading, spacing: 14)
        view.addSubview(root)
        root.pinEdges(to: view)
        setUpButton.onClick = { [weak self] in self?.onSetUp?() }
        removeButton.onClick = { [weak self] in self?.onRemove?() }
    }

    func update(state: HubState, lang: AppLanguage) {
        titleLabel.stringValue = lang.t("login.title")
        let registered = state.loginUsername != nil
        subtitleLabel.stringValue = state.loginUsername.map { lang.t("login.setUp", ["name": $0]) } ?? lang.t("login.notSetUp")
        subtitleLabel.textColor = registered ? .secondaryLabelColor : .systemOrange
        iconBadge.configure(symbol: "lock.shield", tone: registered ? .success : .warning)
        setUpButton.variant = registered ? .secondary : .primary
        setUpButton.configure(title: lang.t(registered ? "login.change" : "login.setUpButton"))
        removeButton.isHidden = !registered
        removeButton.configure(title: lang.t("login.remove"))
    }
}

// MARK: - 등록 창

/// 앱 메뉴에 편집 항목이 없어서 입력 칸의 복사·붙여넣기 단축키를 창이 직접 처리한다.
final class LoginSetupPanel: NSWindow {
    var onCancel: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// 원격 접속 계정 등록: 계정과 비밀번호 → QR과 OTP 확인 → 복구 코드.
@MainActor
final class LoginSetupController: NSObject {
    enum Step { case account, otp, recovery }

    private static let width: CGFloat = 400
    private static let padding: CGFloat = 24
    private static var inner: CGFloat { width - padding * 2 }

    let window: LoginSetupPanel
    private(set) var step: Step = .account
    private(set) var isWaiting = false
    private(set) var enrollment: RemoteLogin.Enrollment?

    let userField = NSTextField()
    let passwordField = NSSecureTextField()
    let againField = NSSecureTextField()
    let otpField = NSTextField()
    let keyField = NSTextField()
    let codesLabel = HubTheme.makeLabel("", size: 12, monospaced: true, singleLine: false)
    let errorLabel = HubTheme.makeLabel("", size: 12, color: .systemRed, singleLine: false)
    let primaryButton = ModernButton(variant: .primary, minWidth: 96)
    let cancelButton = ModernButton(variant: .secondary, minWidth: 80)
    let copyButton = ModernButton(variant: .secondary)

    private let model: HubViewModel
    private let onFinish: () -> Void
    private let titleLabel = HubTheme.makeLabel("", size: 16, weight: .semibold)
    private let hintLabel = HubTheme.makeLabel("", size: 12.5, color: .secondaryLabelColor, singleLine: false)
    private let qrView = QRCodeImage.makeCrispView()
    private let accountStack = HubTheme.makeStack(orientation: .vertical, alignment: .width, spacing: 10)
    private let otpStack = HubTheme.makeStack(orientation: .vertical, alignment: .width, spacing: 10)
    private let codesBox = ThemedView(style: .fill(.labelColor, alpha: 0.06))
    private let content = NSView()

    init(model: HubViewModel, onFinish: @escaping () -> Void) {
        self.model = model
        self.onFinish = onFinish
        window = LoginSetupPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 320),
            styleMask: [.titled], backing: .buffered, defer: true
        )
        super.init()
        window.isReleasedWhenClosed = false
        window.title = AppLanguage.t("login.title")
        window.onCancel = { [weak self] in self?.cancel() }
        build()
        userField.stringValue = model.loginUsername ?? ""
        show(.account)
    }

    private func build() {
        let lang = AppLanguage.shared
        for field in [userField, passwordField, againField, otpField, keyField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.bezelStyle = .roundedBezel
            field.font = .systemFont(ofSize: 13)
            field.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.target = self
            field.action = #selector(submitAction(_:))
            (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        }
        for field in [otpField, keyField] { field.font = .monospacedSystemFont(ofSize: 13, weight: .regular) }
        keyField.isEditable = false
        keyField.isSelectable = true

        func labelled(_ key: String, _ field: NSTextField) -> NSView {
            let label = HubTheme.makeLabel(lang.t(key), size: 12, color: .secondaryLabelColor)
            field.setAccessibilityLabel(lang.t(key))
            return HubTheme.makeStack([label, field], orientation: .vertical, alignment: .width, spacing: 4)
        }
        accountStack.addArrangedSubview(labelled("login.user", userField))
        accountStack.addArrangedSubview(labelled("login.password", passwordField))
        accountStack.addArrangedSubview(labelled("login.passwordAgain", againField))

        // 흰 여백이 있어야 어두운 화면에서도 QR을 읽을 수 있다.
        let tile = ThemedView(style: .fill(.white))
        tile.layer?.cornerRadius = 10
        tile.addSubview(qrView)
        tile.pinSize(width: 200, height: 200)
        qrView.pinSize(width: 168, height: 168)
        qrView.pinCenter(in: tile)
        let tileRow = NSView()
        tileRow.translatesAutoresizingMaskIntoConstraints = false
        tileRow.addSubview(tile)
        tileRow.pinSize(height: 200)
        tile.pinCenter(in: tileRow)
        otpStack.addArrangedSubview(tileRow)
        otpStack.addArrangedSubview(labelled("login.key", keyField))
        otpStack.addArrangedSubview(labelled("login.otp", otpField))

        codesLabel.isSelectable = true
        codesBox.layer?.cornerRadius = 8
        codesBox.addSubview(codesLabel)
        codesLabel.pinEdges(to: codesBox, horizontal: 14, vertical: 12)

        hintLabel.preferredMaxLayoutWidth = Self.inner
        errorLabel.preferredMaxLayoutWidth = Self.inner

        primaryButton.onClick = { [weak self] in self?.submit() }
        cancelButton.onClick = { [weak self] in self?.cancel() }
        cancelButton.configure(title: lang.t("login.cancel"))
        copyButton.configure(title: lang.t("login.copyCodes"))
        copyButton.onClick = { [weak self] in self?.copyCodes() }
        let buttons = HubTheme.makeStack(
            [copyButton, HubTheme.makeSpacer(minWidth: 8, priority: .init(1)), cancelButton, primaryButton],
            orientation: .horizontal, alignment: .centerY, spacing: 8
        )

        let root = HubTheme.makeStack(
            [titleLabel, hintLabel, accountStack, otpStack, codesBox, errorLabel, buttons],
            orientation: .vertical, alignment: .width, spacing: 14
        )
        content.addSubview(root)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.pinSize(width: Self.width)
        root.pinEdges(to: content, inset: Self.padding)
        window.contentView = content
        window.autorecalculatesKeyViewLoop = true
    }

    private func show(_ next: Step) {
        step = next
        let lang = AppLanguage.shared
        titleLabel.stringValue = lang.t(step == .recovery ? "login.recoveryTitle" : "login.title")
        hintLabel.stringValue = lang.t(step == .recovery ? "login.recoveryHint" : "login.scanHint")
        hintLabel.isHidden = step == .account
        accountStack.isHidden = step != .account
        otpStack.isHidden = step != .otp
        codesBox.isHidden = step != .recovery
        copyButton.isHidden = step != .recovery
        cancelButton.isHidden = step == .recovery
        primaryButton.configure(title: lang.t(
            step == .account ? "login.next" : step == .otp ? "login.confirm" : "login.done"
        ))
        setError(nil)
        switch step {
        case .account: window.makeFirstResponder(userField.stringValue.isEmpty ? userField : passwordField)
        case .otp: window.makeFirstResponder(otpField)
        case .recovery: window.makeFirstResponder(copyButton)
        }
    }

    private func setError(_ message: String?) {
        errorLabel.stringValue = message ?? ""
        errorLabel.isHidden = message == nil
        fitHeight()
        if let message {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }
    }

    private func fitHeight() {
        content.layoutSubtreeIfNeeded()
        let height = content.fittingSize.height
        guard abs((window.contentView?.frame.height ?? 0) - height) >= 1 else { return }
        // 위쪽을 고정한 채 아래로 늘어나게 한다.
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    private func setWaiting(_ waiting: Bool) {
        isWaiting = waiting
        primaryButton.isLoading = waiting
        primaryButton.isEnabled = !waiting
        cancelButton.isEnabled = !waiting
        for field in [userField, passwordField, againField, otpField] { field.isEnabled = !waiting }
    }

    @objc private func submitAction(_ sender: Any?) { submit() }

    func submit() {
        guard !isWaiting else { return }
        switch step {
        case .account: enroll()
        case .otp: confirm()
        case .recovery: finish()
        }
    }

    private func enroll() {
        let password = passwordField.stringValue
        guard password == againField.stringValue else {
            setError(AppLanguage.t("login.errMismatch"))
            window.makeFirstResponder(againField)
            return
        }
        setError(nil)
        setWaiting(true)
        Task { [weak self, model, username = userField.stringValue] in
            let result = await model.beginLoginEnrollment(username: username, password: password)
            guard let self else { return }
            self.setWaiting(false)
            switch result {
            case .success(let enrollment):
                self.enrollment = enrollment
                self.passwordField.stringValue = ""
                self.againField.stringValue = ""
                self.otpField.stringValue = ""
                self.keyField.stringValue = RemoteLogin.grouped(enrollment.secret).replacingOccurrences(of: "-", with: " ")
                QRCodeImage.setCrispImage(QRCodeImage.make(from: enrollment.uri), on: self.qrView)
                self.show(.otp)
            case .failure(let error):
                self.fail(error, focus: error == .username ? self.userField : self.passwordField)
            }
        }
    }

    private func confirm() {
        switch model.confirmLoginEnrollment(otp: otpField.stringValue) {
        case .success(let codes):
            clearSecrets()
            codesLabel.stringValue = stride(from: 0, to: codes.count, by: 2)
                .map { codes[$0..<min($0 + 2, codes.count)].joined(separator: "   ") }
                .joined(separator: "\n")
            show(.recovery)
        case .failure(.expired):
            clearSecrets()
            show(.account)
            fail(.expired, focus: passwordField)
        case .failure(let error):
            fail(error, focus: otpField)
        }
    }

    private func fail(_ error: RemoteLogin.EnrollError, focus field: NSTextField) {
        setError(AppLanguage.t("login." + error.rawValue))
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    private func clearSecrets() {
        enrollment = nil
        keyField.stringValue = ""
        otpField.stringValue = ""
        QRCodeImage.setCrispImage(nil, on: qrView)
    }

    private func copyCodes() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codesLabel.stringValue, forType: .string)
        copyButton.configure(title: AppLanguage.t("share.copied"), leadingSymbol: "checkmark")
        fitHeight()
    }

    /// 복구 코드는 다시 볼 수 없으므로 「완료」로만 닫는다.
    func cancel() {
        guard !isWaiting, step != .recovery else { return }
        model.cancelLoginEnrollment()
        finish()
    }

    private func finish() {
        clearSecrets()
        codesLabel.stringValue = ""
        if let parent = window.sheetParent { parent.endSheet(window) } else { window.orderOut(nil) }
        onFinish()
    }
}
