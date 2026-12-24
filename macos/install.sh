#!/bin/bash
set -eu
cd "$(dirname "$0")"
./build.sh
app="$HOME/Applications/TailRemote_Dulee71.app"
mkdir -p "$HOME/Applications"
if [[ -e "$app" ]] && [[ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" != com.reddawn.tailremote ]]; then
    echo "Another app occupies $app." >&2
    exit 1
fi
rsync -a --delete .build/TailRemote_Dulee71.app/ "$app/"
codesign --verify --deep --strict "$app"

# 옛 앱은 지우지 않고 알려 주기만 한다. 앱 식별자와 포트가 같아서 함께 두면 옛 앱이 대신 켜질 수 있다.
for old in "$HOME/Applications/TailRemote.app" /Applications/TailRemote.app; do
    if [[ -e "$old" ]]; then
        printf '\n주의: 옛 앱이 남아 있습니다: %s\n  로그인이 없는 공식판일 수 있습니다. 종료한 뒤 휴지통으로 옮기고 새 앱을 여세요.\n\n' "$old" >&2
    fi
done

cli_target="$app/Contents/MacOS/TailRemote"
if [[ -d /opt/homebrew/bin && -w /opt/homebrew/bin ]]; then
    ln -sf "$cli_target" /opt/homebrew/bin/tailremote
    printf 'Installed %s (CLI: /opt/homebrew/bin/tailremote)\n' "$app"
elif [[ "$(uname -m)" == "x86_64" && -d /usr/local/bin && -w /usr/local/bin ]]; then
    ln -sf "$cli_target" /usr/local/bin/tailremote
    printf 'Installed %s (CLI: /usr/local/bin/tailremote)\n' "$app"
else
    mkdir -p "$HOME/.local/bin"
    ln -sf "$cli_target" "$HOME/.local/bin/tailremote"
    printf 'Installed %s (CLI: %s/.local/bin/tailremote)\n' "$app" "$HOME"
fi
