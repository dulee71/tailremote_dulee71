import Foundation

extension AppLanguage {
    // Newline-delimited UTF-8 localization tables (one key list and one value block per language).
    static let strings: [String: [String: String]] = {
        let keys = rawKeys.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var result: [String: [String: String]] = [:]
        result.reserveCapacity(rawTables.count)
        for (code, block) in rawTables {
            let values = block.split(separator: "\n", omittingEmptySubsequences: false)
            var table: [String: String] = [:]
            table.reserveCapacity(keys.count + (code == "en" ? englishOnlyStrings.count : 0))
            for (key, value) in zip(keys, values) {
                table[key] = String(value)
            }
            if code == "en" {
                for (key, value) in englishOnlyStrings {
                    table[key] = value
                }
            }
            result[code] = table
        }
        return result
    }()

    // English-only technical/backend errors (AppLanguage.t falls back to "en" automatically).
    private static let englishOnlyStrings: [String: String] = [
        "direct.noInterface": "No active network connection",
        "devices.errorTitle": "Could not load devices",
        "update.checkFailedTitle": "Update check failed",
        "alert.openFailed": "Could not open {name}",
        "alert.checkTailscale": "Check that both devices are connected to Tailscale.",
        "alert.launchAtLoginFailed": "Could not update Launch at Login",
        "alert.remoteUnlockFailed": "Could not update Remote Unlock",
        "alert.launchAtLoginSummary": "macOS could not update the login item for TailRemote_Dulee71.",
        "alert.remoteUnlockSummary": "macOS could not update the Remote Unlock background service.",
        "alert.loginItemRequiresApproval": "Enable TailRemote_Dulee71 under Allow in the Background (or Background App Activity) in System Settings → General → Login Items & Extensions, then try again.",
        "ai.directFailed": "Direct network couldn’t start on this port.",
        "ai.tailscaleFailed": "Tailscale connection hit an unexpected issue.",
        "tailscale.tunRequired": "Tailscale requires TUN mode (userspace unsupported).",
        "ai.updateFailed": "Couldn’t complete the update.",
    ]

    private static let rawKeys = """
    menu.local
    menu.connected
    menu.looking
    menu.noPeers
    menu.controlling
    menu.unavailable
    menu.open
    menu.connectTailscale
    menu.checkUpdates
    menu.updateAvailable
    menu.quit
    status.connected
    status.ready
    status.setupNeeded
    status.offline
    perm.title
    perm.screenName
    perm.screenDesc
    perm.accessibilityName
    perm.accessibilityDesc
    perm.grant
    perm.granted
    share.title
    share.scanOrCopy
    share.connecting
    share.copied
    share.copyLink
    tailscale.httpsRequired
    tailscale.openConsole
    direct.title
    direct.active
    direct.inactive
    direct.rotateHelp
    direct.portTooltip
    direct.portTitle
    direct.portApply
    direct.portHint
    direct.portInvalid
    devices.title
    devices.looking
    devices.emptyTitle
    devices.emptySub
    devices.controlling
    devices.online
    devices.offline
    devices.connect
    devices.connected
    devices.show
    footer.remoteUnlock
    footer.remoteUnlockHelp
    footer.launchAtLogin
    update.downloading
    update.verifying
    update.installing
    update.upToDateTitle
    update.upToDateBody
    update.ok
    update.availableTitle
    update.now
    update.later
    ai.copy
    ai.copied
    devices.wake
    devices.wakeSentVia
    devices.wakeNoRelay
    devices.wakeFailed
    time.justNow
    time.minAgo
    time.hourAgo
    time.dayAgo
    login.tab
    login.title
    login.notSetUp
    login.setUp
    login.setUpButton
    login.change
    login.remove
    login.removeConfirm
    login.user
    login.password
    login.passwordAgain
    login.next
    login.scanHint
    login.key
    login.otp
    login.confirm
    login.recoveryTitle
    login.recoveryHint
    login.copyCodes
    login.cancel
    login.done
    login.errUser
    login.errPassword
    login.errMismatch
    login.errOtp
    login.errExpired
    login.errFailed
    """

    private static let rawTables: [(String, String)] = [
        ("en", """
        TailRemote_Dulee71 · Local
        TailRemote_Dulee71 · {count} connected
        Looking for desktops…
        No other TailRemote_Dulee71 desktops online
        {name} · Controlling this Mac
        {name} · Unavailable
        Open TailRemote_Dulee71…
        Connect to Tailscale
        Check for Updates…
        Update Available (v{version})…
        Quit TailRemote_Dulee71
        {count} connected
        Ready
        Setup needed
        Offline
        macOS permissions needed
        Screen Recording
        View this Mac’s screen
        Accessibility
        Control mouse and keyboard
        Grant
        Granted
        Share This Mac
        Scan with your phone, or copy the link
        Connecting to Tailscale…
        Copied
        Copy Link
        Enable HTTPS Certificates in Tailscale Admin
        Open Console
        Direct Network
        All interfaces active · choose an address to share
        Also allow Wi-Fi, EasyTier, NetBird, or WireGuard
        Reset access token and sign out existing browsers
        Click to change port
        Direct Network Port
        Apply
        1024-65535 (excluding 7443 and 17581)
        Enter a port between 1024 and 65535 (not 7443 or 17581).
        My Devices
        Looking for your other devices…
        No other devices yet
        Open TailRemote_Dulee71 on another computer to connect in one click, or scan the QR code above from your phone.
        Controlling this Mac
        Online
        Offline
        Connect
        Connected
        Show
        Remote unlock
        Allow typing your password remotely on the macOS Lock Screen
        Launch at login
        Downloading v{version}… {pct}%
        Verifying update…
        Installing & restarting…
        You’re up to date
        TailRemote_Dulee71 {version} is currently the newest version available.
        OK
        Update Available (v{version})
        Update Now
        Later
        Copy for AI
        Copied · Paste to AI
        Wake
        Wake packet sent via {host}
        No LAN relay
        Wake failed
        just now
        {n}m ago
        {n}h ago
        {n}d ago
        Sign-in
        Remote access account
        Not set up. No one can connect to this device yet.
        {name} · password and one-time code required
        Set Up
        Change
        Remove
        Remove the account and end remote connections? No one can connect until you set it up again.
        Account
        Password (10 or more characters)
        Repeat password
        Next
        Scan this with an authenticator app, then enter the 6-digit code.
        Setup key
        6-digit code
        Confirm
        Recovery codes
        If you lose your authenticator, enter one of these instead of the code. Each works once and they are not shown again.
        Copy Codes
        Cancel
        Done
        Enter an account name (up to 48 letters).
        Use a password of at least 10 characters.
        The passwords do not match.
        The code is incorrect. Check that the clock on this device is right.
        Setup timed out. Start again.
        Could not save the account.
        """),
        ("zh-Hans", """
        TailRemote_Dulee71 · 仅本地
        TailRemote_Dulee71 · {count} 个连接
        正在查找设备…
        暂无其他在线的 TailRemote_Dulee71 设备
        {name} · 正在控制此 Mac
        {name} · 不可用
        打开 TailRemote_Dulee71…
        连接 Tailscale
        检查更新…
        发现新版本 (v{version})…
        退出 TailRemote_Dulee71
        {count} 个连接
        就绪
        待授权
        离线
        需要 macOS 权限
        屏幕录制
        查看此 Mac 的屏幕画面
        辅助功能
        远程控制鼠标与键盘
        去授权
        已授权
        共享此 Mac
        用手机扫码，或复制链接
        正在连接 Tailscale…
        已复制
        复制链接
        请在 Tailscale 控制台开启 HTTPS 证书
        打开控制台
        直连网络
        所有网络已就绪 · 选择要共享的地址
        同时支持 Wi-Fi、EasyTier、NetBird 或 WireGuard
        重置访问口令并断开已连接的浏览器
        点击修改端口
        直连网络端口
        应用
        1024-65535（不含 7443 与 17581）
        请输入 1024 至 65535 之间的端口（不能为 7443 或 17581）。
        我的设备
        正在查找其他设备…
        暂无其他设备
        在另一台电脑打开 TailRemote_Dulee71 即可一键连接，或用手机扫描上方二维码。
        正在控制此 Mac
        在线
        离线
        连接
        已连接
        切换
        远程解锁
        允许在 macOS 锁屏界面远程输入密码
        开机自启
        正在下载 v{version}… {pct}%
        正在校验安装包…
        正在安装并重启…
        已是最新版本
        TailRemote_Dulee71 {version} 已是当前最新版本。
        好
        发现新版本 (v{version})
        立即更新
        稍后
        复制给 AI 排错
        已复制 · 粘贴给 AI
        唤醒
        已通过 {host} 发送唤醒包
        无局域网中继
        唤醒失败
        刚刚
        {n} 分钟前
        {n} 小时前
        {n} 天前
        登录
        远程访问账户
        尚未设置，目前无法远程连接此设备。
        {name} · 需要密码和一次性验证码
        设置
        更改
        移除
        要移除账户并断开所有远程连接吗？重新设置之前将无法连接。
        账户
        密码（至少 10 个字符）
        再次输入密码
        下一步
        使用身份验证器应用扫描，然后输入 6 位验证码。
        设置密钥
        6 位验证码
        确认
        恢复代码
        丢失验证器时，可用其中一个代替验证码。每个只能使用一次，且不会再次显示。
        复制代码
        取消
        完成
        请输入账户名（最多 48 个字母）。
        密码至少需要 10 个字符。
        两次输入的密码不一致。
        验证码不正确。请检查此设备的时间是否准确。
        设置已超时，请重新开始。
        无法保存账户。
        """),
        ("zh-Hant", """
        TailRemote_Dulee71 · 僅本機
        TailRemote_Dulee71 · {count} 個已連線
        正在搜尋裝置…
        目前無其他線上 TailRemote_Dulee71 裝置
        {name} · 正在控制此 Mac
        {name} · 無法使用
        開啟 TailRemote_Dulee71…
        連線至 Tailscale
        檢查更新…
        有新版本可用 (v{version})…
        結束 TailRemote_Dulee71
        {count} 個已連線
        就緒
        待授權
        離線
        需要 macOS 權限
        螢幕錄製
        檢視此 Mac 的螢幕畫面
        輔助使用
        遠端控制滑鼠與鍵盤
        前往授權
        已授權
        分享此 Mac
        用手機掃描 QR 碼，或複製連結
        正在連線至 Tailscale…
        已複製
        複製連結
        請在 Tailscale 管理主控台開啟 HTTPS 憑證
        開啟主控台
        直連網路
        所有介面已啟用 · 選擇要分享的位址
        同時支援 Wi-Fi、EasyTier、NetBird 或 WireGuard
        重設存取權杖並登出現有瀏覽器
        點擊變更連接埠
        直連網路連接埠
        套用
        1024-65535（不含 7443 與 17581）
        請輸入 1024 至 65535 之間的連接埠（不可為 7443 或 17581）。
        我的裝置
        正在搜尋其他裝置…
        尚無其他裝置
        在另一台電腦開啟 TailRemote_Dulee71 即可一鍵連線，或用手機掃描上方 QR 碼。
        正在控制此 Mac
        線上
        離線
        連線
        已連線
        切換
        遠端解鎖
        允許在 macOS 鎖定畫面遠端輸入密碼
        登入時啟動
        正在下載 v{version}… {pct}%
        正在驗證更新…
        正在安裝並重新啟動…
        已是最新版本
        TailRemote_Dulee71 {version} 已是目前最新版本。
        好
        有新版本可用 (v{version})
        立即更新
        稍後
        複製給 AI 診斷
        已複製 · 貼給 AI
        喚醒
        已透過 {host} 傳送喚醒封包
        無同區網中繼
        喚醒失敗
        剛剛
        {n} 分鐘前
        {n} 小時前
        {n} 天前
        登入
        遠端存取帳號
        尚未設定，目前無法遠端連線到此裝置。
        {name} · 需要密碼和一次性驗證碼
        設定
        變更
        移除
        要移除帳號並中斷所有遠端連線嗎？重新設定之前將無法連線。
        帳號
        密碼（至少 10 個字元）
        再次輸入密碼
        下一步
        使用驗證器應用程式掃描，然後輸入 6 位數驗證碼。
        設定金鑰
        6 位數驗證碼
        確認
        復原碼
        遺失驗證器時，可用其中一個代替驗證碼。每個只能使用一次，且不會再次顯示。
        複製代碼
        取消
        完成
        請輸入帳號名稱（最多 48 個字母）。
        密碼至少需要 10 個字元。
        兩次輸入的密碼不一致。
        驗證碼不正確。請檢查此裝置的時間是否正確。
        設定已逾時，請重新開始。
        無法儲存帳號。
        """),
        ("ja", """
        TailRemote_Dulee71 · ローカル
        TailRemote_Dulee71 · {count} 件接続中
        デバイスを検索中…
        他にオンラインの TailRemote_Dulee71 デバイスはありません
        {name} · この Mac を操作中
        {name} · 利用不可
        TailRemote_Dulee71 を開く…
        Tailscale に接続
        アップデートを確認…
        アップデートあり (v{version})…
        TailRemote_Dulee71 を終了
        {count} 件接続中
        準備完了
        設定が必要
        オフライン
        macOS の権限が必要です
        画面収録
        この Mac の画面を表示
        アクセシビリティ
        マウスとキーボードを操作
        許可
        許可済み
        この Mac を共有
        スマホでスキャンするか、リンクをコピー
        Tailscale に接続中…
        コピー済み
        リンクをコピー
        Tailscale 管理画面で HTTPS 証明書を有効にしてください
        管理画面を開く
        ダイレクト接続
        全インターフェース有効 · 共有するアドレスを選択
        Wi-Fi、EasyTier、NetBird、WireGuard にも対応
        アクセストークンをリセットし、接続中のブラウザを切断
        クリックしてポートを変更
        ダイレクト接続ポート
        適用
        1024-65535（7443 と 17581 を除く）
        1024〜65535 のポートを入力してください（7443・17581 は不可）。
        マイデバイス
        他のデバイスを検索中…
        他のデバイスはありません
        別のコンピューターで TailRemote_Dulee71 を開いてワンクリックで接続するか、スマホで上の QR コードを読み取ってください。
        この Mac を操作中
        オンライン
        オフライン
        接続
        接続済み
        表示
        リモートロック解除
        macOS のロック画面でリモートからのパスワード入力を許可
        ログイン時に起動
        v{version} をダウンロード中… {pct}%
        アップデートを検証中…
        インストールして再起動中…
        最新バージョンです
        TailRemote_Dulee71 {version} は現在最新です。
        OK
        アップデートあり (v{version})
        今すぐアップデート
        後で
        AI 診断用にコピー
        コピー済み · AI に貼り付け
        スリープ解除
        {host} 経由で起動パケットを送信しました
        LAN 中継なし
        スリープ解除に失敗
        たった今
        {n}分前
        {n}時間前
        {n}日前
        サインイン
        リモートアクセス用アカウント
        未設定です。まだ誰もこのデバイスに接続できません。
        {name} · パスワードとワンタイムコードが必要
        設定
        変更
        削除
        アカウントを削除し、リモート接続をすべて切断しますか？再設定するまで接続できません。
        アカウント
        パスワード（10文字以上）
        パスワードの再入力
        次へ
        認証アプリで読み取り、6桁のコードを入力してください。
        セットアップキー
        6桁のコード
        確認
        リカバリーコード
        認証アプリを使えないときは、コードの代わりに1つ入力します。各コードは1回限りで、再表示されません。
        コードをコピー
        キャンセル
        完了
        アカウント名を入力してください（英字48文字以内）。
        パスワードは10文字以上にしてください。
        パスワードが一致しません。
        コードが正しくありません。このデバイスの時刻を確認してください。
        設定の有効時間が過ぎました。最初からやり直してください。
        アカウントを保存できませんでした。
        """),
        ("ko", """
        TailRemote_Dulee71 · 로컬
        TailRemote_Dulee71 · {count}개 연결됨
        기기 검색 중…
        온라인 상태인 다른 TailRemote_Dulee71 기기가 없습니다
        {name} · 이 Mac 제어 중
        {name} · 사용 불가
        TailRemote_Dulee71 열기…
        Tailscale 연결
        업데이트 확인…
        업데이트 가능 (v{version})…
        TailRemote_Dulee71 종료
        {count}개 연결됨
        준비됨
        설정 필요
        오프라인
        macOS 권한 필요
        화면 기록
        이 Mac 화면 보기
        손쉬운 사용
        마우스 및 키보드 제어
        허용
        허용됨
        이 Mac 공유
        휴대폰으로 스캔하거나 링크 복사
        Tailscale에 연결 중…
        복사됨
        링크 복사
        Tailscale 관리 콘솔에서 HTTPS 인증서를 활성화하세요
        콘솔 열기
        직접 연결
        모든 네트워크 활성 · 공유할 주소 선택
        Wi-Fi, EasyTier, NetBird, WireGuard 연결도 허용
        액세스 토큰 재설정 및 기존 브라우저 로그아웃
        클릭하여 포트 변경
        직접 연결 포트
        적용
        1024-65535 (7443, 17581 제외)
        1024~65535 사이의 포트를 입력하세요 (7443, 17581 제외).
        내 기기
        다른 기기 검색 중…
        다른 기기가 아직 없습니다
        다른 컴퓨터에서 TailRemote_Dulee71을 열어 원클릭으로 연결하거나 위 QR 코드를 스캔하세요.
        이 Mac 제어 중
        온라인
        오프라인
        연결
        연결됨
        전환
        원격 잠금 해제
        macOS 잠금 화면에서 원격으로 암호 입력 허용
        로그인 시 실행
        v{version} 다운로드 중… {pct}%
        업데이트 검증 중…
        설치 및 재시작 중…
        최신 버전입니다
        현재 최신 버전(TailRemote_Dulee71 {version})을 사용 중입니다.
        확인
        업데이트 가능 (v{version})
        지금 업데이트
        나중에
        AI용으로 복사
        복사됨 · AI에 붙여넣기
        깨우기
        {host} 경유로 깨우기 패킷을 보냈습니다.
        동일 LAN 릴레이 없음
        깨우기 실패
        방금 전
        {n}분 전
        {n}시간 전
        {n}일 전
        접속 계정
        원격 접속 계정
        등록 전에는 아무도 이 기기에 원격으로 접속할 수 없습니다.
        {name} · 비밀번호와 OTP 필요
        등록
        변경
        삭제
        계정을 삭제하고 원격 연결을 모두 끊을까요? 다시 등록하기 전에는 접속할 수 없습니다.
        접속 계정
        비밀번호 (10자 이상)
        비밀번호 다시 입력
        다음
        OTP 앱으로 QR 코드를 찍은 뒤 6자리 번호를 입력하세요.
        직접 입력용 키
        OTP 6자리
        확인
        복구 코드
        OTP 기기를 쓸 수 없을 때 OTP 대신 하나를 입력하세요. 각각 한 번만 쓸 수 있고, 다시 볼 수 없습니다.
        코드 복사
        취소
        완료
        접속 계정을 입력하세요. 영문 48자, 한글 16자까지 쓸 수 있습니다.
        비밀번호는 10자 이상이어야 합니다.
        두 비밀번호가 서로 다릅니다.
        번호가 맞지 않습니다. 이 기기의 시계가 정확한지 확인하세요.
        등록 시간이 지났습니다. 처음부터 다시 하세요.
        계정을 저장하지 못했습니다.
        """),
        ("de", """
        TailRemote_Dulee71 · Lokal
        TailRemote_Dulee71 · {count} verbunden
        Suche nach Desktops…
        Keine weiteren TailRemote_Dulee71-Geräte online
        {name} · Steuert diesen Mac
        {name} · Nicht verfügbar
        TailRemote_Dulee71 öffnen…
        Mit Tailscale verbinden
        Nach Updates suchen…
        Update verfügbar (v{version})…
        TailRemote_Dulee71 beenden
        {count} verbunden
        Bereit
        Einrichtung nötig
        Offline
        macOS-Berechtigungen erforderlich
        Bildschirmaufnahme
        Bildschirm anzeigen
        Bedienungshilfen
        Maus & Tastatur steuern
        Erlauben
        Erlaubt
        Diesen Mac teilen
        Mit dem Handy scannen oder Link kopieren
        Verbindung zu Tailscale…
        Kopiert
        Link kopieren
        HTTPS-Zertifikate in der Tailscale-Konsole aktivieren
        Konsole öffnen
        Direktnetzwerk
        Alle Schnittstellen aktiv · Adresse zum Teilen wählen
        Auch WLAN, EasyTier, NetBird oder WireGuard zulassen
        Zugriffstoken zurücksetzen und aktive Browser abmelden
        Zum Ändern des Ports klicken
        Direktnetzwerk-Port
        Übernehmen
        1024-65535 (ohne 7443 und 17581)
        Gib einen Port zwischen 1024 und 65535 ein (nicht 7443 oder 17581).
        Meine Geräte
        Suche nach anderen Geräten…
        Noch keine anderen Geräte
        Öffne TailRemote_Dulee71 auf einem anderen Computer oder scanne oben den QR-Code.
        Steuert diesen Mac
        Online
        Offline
        Verbinden
        Verbunden
        Anzeigen
        Fernentsperrung
        Passworteingabe auf dem macOS-Sperrbildschirm erlauben
        Bei Anmeldung öffnen
        v{version} wird geladen… {pct}%
        Update wird überprüft…
        Wird installiert & neu gestartet…
        Auf dem neuesten Stand
        TailRemote_Dulee71 {version} ist die neueste Version.
        OK
        Update verfügbar (v{version})
        Jetzt aktualisieren
        Später
        Für KI kopieren
        Kopiert · In KI einfügen
        Aufwecken
        Wecksignal über {host} gesendet
        Kein LAN-Relay
        Aufwecken fehlgeschlagen
        gerade eben
        vor {n} Min.
        vor {n} Std.
        vor {n} T.
        Anmeldung
        Fernzugriffskonto
        Nicht eingerichtet. Noch kann sich niemand mit diesem Gerät verbinden.
        {name} · Passwort und Einmalcode erforderlich
        Einrichten
        Ändern
        Entfernen
        Konto entfernen und Fernverbindungen trennen? Bis zur erneuten Einrichtung ist keine Verbindung möglich.
        Konto
        Passwort (mindestens 10 Zeichen)
        Passwort wiederholen
        Weiter
        Mit einer Authenticator-App scannen und den 6-stelligen Code eingeben.
        Einrichtungsschlüssel
        6-stelliger Code
        Bestätigen
        Wiederherstellungscodes
        Ohne Authenticator statt des Codes einen davon eingeben. Jeder gilt einmal und wird nicht erneut angezeigt.
        Codes kopieren
        Abbrechen
        Fertig
        Kontonamen eingeben (höchstens 48 Buchstaben).
        Das Passwort muss mindestens 10 Zeichen lang sein.
        Die Passwörter stimmen nicht überein.
        Der Code ist falsch. Prüfe, ob die Uhr dieses Geräts stimmt.
        Zeit abgelaufen. Bitte neu beginnen.
        Das Konto konnte nicht gespeichert werden.
        """),
        ("fr", """
        TailRemote_Dulee71 · Local
        TailRemote_Dulee71 · {count} connecté(s)
        Recherche d’appareils…
        Aucun autre appareil TailRemote_Dulee71 en ligne
        {name} · Contrôle ce Mac
        {name} · Indisponible
        Ouvrir TailRemote_Dulee71…
        Se connecter à Tailscale
        Rechercher des mises à jour…
        Mise à jour disponible (v{version})…
        Quitter TailRemote_Dulee71
        {count} connecté(s)
        Prêt
        À configurer
        Hors ligne
        Autorisations macOS requises
        Enregistrement de l’écran
        Afficher l’écran de ce Mac
        Accessibilité
        Contrôler souris et clavier
        Autoriser
        Autorisé
        Partager ce Mac
        Scannez avec votre téléphone ou copiez le lien
        Connexion à Tailscale…
        Copié
        Copier le lien
        Activez les certificats HTTPS dans la console Tailscale
        Ouvrir la console
        Réseau direct
        Toutes les interfaces actives · choisissez une adresse
        Autoriser aussi Wi-Fi, EasyTier, NetBird ou WireGuard
        Réinitialiser le jeton et déconnecter les navigateurs
        Cliquer pour modifier le port
        Port du réseau direct
        Appliquer
        1024-65535 (hors 7443 et 17581)
        Saisissez un port entre 1024 et 65535 (hors 7443 et 17581).
        Mes appareils
        Recherche d’autres appareils…
        Aucun autre appareil
        Ouvrez TailRemote_Dulee71 sur un autre ordinateur ou scannez le QR code ci-dessus.
        Contrôle ce Mac
        En ligne
        Hors ligne
        Se connecter
        Connecté
        Afficher
        Déverrouillage à distance
        Autoriser la saisie du mot de passe à distance sur l’écran verrouillé
        Ouvrir avec la session
        Téléchargement de v{version}… {pct}\u{00A0}%
        Vérification…
        Installation et redémarrage…
        À jour
        TailRemote_Dulee71 {version} est la dernière version disponible.
        OK
        Mise à jour disponible (v{version})
        Mettre à jour
        Plus tard
        Copier pour l’IA
        Copié · Coller dans l’IA
        Réveiller
        Signal de réveil envoyé via {host}
        Aucun relais LAN
        Échec du réveil
        à l’instant
        il y a {n} min
        il y a {n} h
        il y a {n} j
        Connexion
        Compte d’accès à distance
        Non configuré. Personne ne peut encore se connecter à cet appareil.
        {name} · mot de passe et code à usage unique requis
        Configurer
        Modifier
        Supprimer
        Supprimer le compte et couper les connexions à distance ? Aucune connexion ne sera possible avant une nouvelle configuration.
        Compte
        Mot de passe (10 caractères minimum)
        Répéter le mot de passe
        Suivant
        Scannez avec une application d’authentification, puis saisissez le code à 6 chiffres.
        Clé de configuration
        Code à 6 chiffres
        Confirmer
        Codes de récupération
        Sans votre application, saisissez l’un d’eux à la place du code. Chacun sert une fois et ne sera plus affiché.
        Copier les codes
        Annuler
        Terminé
        Saisissez un nom de compte (48 lettres maximum).
        Utilisez un mot de passe d’au moins 10 caractères.
        Les mots de passe ne correspondent pas.
        Code incorrect. Vérifiez que l’heure de cet appareil est exacte.
        Délai dépassé. Recommencez.
        Impossible d’enregistrer le compte.
        """),
        ("es", """
        TailRemote_Dulee71 · Local
        TailRemote_Dulee71 · {count} conectado(s)
        Buscando equipos…
        No hay otros equipos TailRemote_Dulee71 en línea
        {name} · Controlando este Mac
        {name} · No disponible
        Abrir TailRemote_Dulee71…
        Conectar a Tailscale
        Buscar actualizaciones…
        Actualización disponible (v{version})…
        Salir de TailRemote_Dulee71
        {count} conectado(s)
        Listo
        Sin configurar
        Sin conexión
        Se requieren permisos de macOS
        Grabación de pantalla
        Ver la pantalla de este Mac
        Accesibilidad
        Controlar ratón y teclado
        Permitir
        Permitido
        Compartir este Mac
        Escanea con tu teléfono o copia el enlace
        Conectando a Tailscale…
        Copiado
        Copiar enlace
        Activa los certificados HTTPS en la consola de Tailscale
        Abrir consola
        Red directa
        Todas las interfaces activas · elige una dirección
        Permitir también Wi-Fi, EasyTier, NetBird o WireGuard
        Restablecer token y cerrar sesiones activas
        Haz clic para cambiar el puerto
        Puerto de red directa
        Aplicar
        1024-65535 (excepto 7443 y 17581)
        Introduce un puerto entre 1024 y 65535 (excepto 7443 y 17581).
        Mis dispositivos
        Buscando otros dispositivos…
        Aún no hay otros dispositivos
        Abre TailRemote_Dulee71 en otro equipo o escanea el código QR de arriba con tu teléfono.
        Controlando este Mac
        En línea
        Sin conexión
        Conectar
        Conectado
        Mostrar
        Desbloqueo remoto
        Permitir escribir la contraseña a distancia en la pantalla de bloqueo de macOS
        Abrir al iniciar sesión
        Descargando v{version}… {pct}%
        Verificando actualización…
        Instalando y reiniciando…
        Estás al día
        TailRemote_Dulee71 {version} es la versión más reciente.
        Aceptar
        Actualización disponible (v{version})
        Actualizar ahora
        Más tarde
        Copiar para IA
        Copiado · Pegar en IA
        Despertar
        Paquete de activación enviado vía {host}
        Sin relay LAN
        Error al despertar
        ahora mismo
        hace {n} min
        hace {n} h
        hace {n} d
        Acceso
        Cuenta de acceso remoto
        Sin configurar. Nadie puede conectarse todavía a este dispositivo.
        {name} · requiere contraseña y código de un solo uso
        Configurar
        Cambiar
        Eliminar
        ¿Eliminar la cuenta y cortar las conexiones remotas? Nadie podrá conectarse hasta que la configures de nuevo.
        Cuenta
        Contraseña (10 caracteres o más)
        Repetir contraseña
        Siguiente
        Escanéalo con una app de autenticación e introduce el código de 6 dígitos.
        Clave de configuración
        Código de 6 dígitos
        Confirmar
        Códigos de recuperación
        Si pierdes el autenticador, introduce uno en lugar del código. Cada uno sirve una vez y no se vuelve a mostrar.
        Copiar códigos
        Cancelar
        Listo
        Introduce un nombre de cuenta (máximo 48 letras).
        Usa una contraseña de al menos 10 caracteres.
        Las contraseñas no coinciden.
        El código no es correcto. Comprueba la hora de este dispositivo.
        Se agotó el tiempo. Empieza de nuevo.
        No se pudo guardar la cuenta.
        """),
        ("pt", """
        TailRemote_Dulee71 · Local
        TailRemote_Dulee71 · {count} conectado(s)
        Procurando computadores…
        Nenhum outro computador TailRemote_Dulee71 online
        {name} · Controlando este Mac
        {name} · Indisponível
        Abrir TailRemote_Dulee71…
        Conectar ao Tailscale
        Verificar atualizações…
        Atualização disponível (v{version})…
        Encerrar TailRemote_Dulee71
        {count} conectado(s)
        Pronto
        Configurar
        Offline
        Permissões do macOS necessárias
        Gravação de Tela
        Ver a tela deste Mac
        Acessibilidade
        Controlar mouse e teclado
        Permitir
        Permitido
        Compartilhar este Mac
        Escaneie com seu celular ou copie o link
        Conectando ao Tailscale…
        Copiado
        Copiar link
        Ative os certificados HTTPS no console do Tailscale
        Abrir console
        Rede direta
        Todas as interfaces ativas · escolha um endereço
        Permitir também Wi-Fi, EasyTier, NetBird ou WireGuard
        Redefinir token de acesso e desconectar navegadores
        Clique para alterar a porta
        Porta de rede direta
        Aplicar
        1024-65535 (exceto 7443 e 17581)
        Digite uma porta entre 1024 e 65535 (exceto 7443 e 17581).
        Meus dispositivos
        Procurando outros dispositivos…
        Ainda não há outros dispositivos
        Abra o TailRemote_Dulee71 em outro computador para conectar com um clique, ou escaneie o código QR acima.
        Controlando este Mac
        Online
        Offline
        Conectar
        Conectado
        Mostrar
        Desbloqueio remoto
        Permitir digitar sua senha na tela bloqueada do macOS
        Abrir ao iniciar sessão
        Baixando v{version}… {pct}%
        Verificando atualização…
        Instalando e reiniciando…
        Tudo atualizado
        TailRemote_Dulee71 {version} já é a versão mais recente.
        OK
        Atualização disponível (v{version})
        Atualizar agora
        Mais tarde
        Copiar para IA
        Copiado · Cole na IA
        Acordar
        Pacote de ativação enviado via {host}
        Sem relay LAN
        Falha ao acordar
        agora
        há {n} min
        há {n} h
        há {n} d
        Acesso
        Conta de acesso remoto
        Não configurada. Ninguém pode se conectar a este dispositivo ainda.
        {name} · exige senha e código de uso único
        Configurar
        Alterar
        Remover
        Remover a conta e encerrar as conexões remotas? Ninguém poderá se conectar até você configurá-la novamente.
        Conta
        Senha (10 ou mais caracteres)
        Repita a senha
        Avançar
        Escaneie com um app autenticador e digite o código de 6 dígitos.
        Chave de configuração
        Código de 6 dígitos
        Confirmar
        Códigos de recuperação
        Se perder o autenticador, digite um destes no lugar do código. Cada um funciona uma vez e não será exibido de novo.
        Copiar códigos
        Cancelar
        Concluir
        Digite um nome de conta (até 48 letras).
        Use uma senha com pelo menos 10 caracteres.
        As senhas não coincidem.
        O código está incorreto. Verifique o relógio deste dispositivo.
        O tempo esgotou. Comece de novo.
        Não foi possível salvar a conta.
        """),
    ]
}
