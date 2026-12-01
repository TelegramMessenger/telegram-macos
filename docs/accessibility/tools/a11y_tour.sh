#!/bin/bash
set -uo pipefail

BIN="${A11Y_BIN:-$(mktemp -d)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PID="${1:?usage: a11y_tour.sh <telegram pid> [screen ...]}"
shift
OUT="${A11Y_OUT:-$BIN/tour}"
mkdir -p "$OUT"

for tool in a11y_live_audit a11y_press; do
    if [ ! -x "$BIN/$tool" ] || [ "$HERE/$tool.swift" -nt "$BIN/$tool" ]; then
        swiftc -O "$HERE/$tool.swift" -o "$BIN/$tool" || exit 2
    fi
done

wait_ui() {
    python3 -c 'import time,sys;time.sleep(float(sys.argv[1]))' "${1:-1.5}"
}

press() {
    "$BIN/a11y_press" "$PID" "$@"
}

dismiss() {
    "$BIN/a11y_press" "$PID" --dismiss > /dev/null
    wait_ui 1
}

escape() {
    osascript -e 'tell application "System Events" to key code 53' > /dev/null
    wait_ui 1.5
}

panel() {
    local name="$1"
    shift
    if press "$@" > /dev/null; then
        wait_ui 2
        audit "$name"
    else
        total=$((total + 1))
        failed=$((failed + 1))
        report+=("$(printf '%-34s press failed' "$name")")
    fi
}

total=0
failed=0
report=()

audit() {
    local name="$1"
    local file="$OUT/$(echo "$name" | tr ' /' '__').txt"
    "$BIN/a11y_live_audit" "$PID" > "$file"
    "$BIN/a11y_live_audit" "$PID" --tree | grep -vE '^(Target|Selector):' > "${file%.txt}.tree"
    local count
    count=$(grep -c -v "^a11y live audit" "$file")
    local elements
    elements=$(tail -1 "$file" | sed -E 's/.* ([0-9]+) visible element.*/\1/')
    total=$((total + 1))
    if [ "$count" -gt 0 ]; then
        failed=$((failed + 1))
    fi
    report+=("$(printf '%-34s %5s elements %4s issues' "$name" "$elements" "$count")")
}

tab() {
    if ! press "$1" --exact --role AXRadioButton > /dev/null; then
        total=$((total + 1))
        failed=$((failed + 1))
        report+=("$(printf '%-34s press failed' "Tab › $1")")
    fi
    wait_ui 2
}

deep() {
    local page="$1"
    shift
    for row in "$@"; do
        if ! press "$page" --exact --role AXButton --main > /dev/null; then
            total=$((total + 1)); failed=$((failed + 1))
            report+=("$(printf '%-34s press failed' "Settings › $page")")
            return
        fi
        wait_ui 1.5
        panel "Settings › $page › $row" "$row" --exact --main
        press Close --exact > /dev/null || press Back --exact --role AXButton --main > /dev/null
        wait_ui 1.5
        dismiss
    done
}

screens=("$@")
if [ ${#screens[@]} -eq 0 ]; then
    screens=(chats chat settings news assistant bubble)
fi

for screen in "${screens[@]}"; do
    case "$screen" in
    chats)
        tab Chats
        audit "Chats"
        panel "Chats › Compose menu" Compose --exact --role AXButton
        panel "Chats › New Group" "New Group" --exact --role AXMenuItem
        press Back --exact --role AXButton --main > /dev/null
        wait_ui 1.5
        panel "Chats › Chat row menu" "Saved Messages" --exact --role AXButton --main --row AXShowMenu
        dismiss
        panel "Chats › Archive" "Archived Chats" --exact --role AXButton --main
        press Back --exact --role AXButton --main > /dev/null
        wait_ui 1.5
        panel "Chats › Global search" "Search (⌘K)" --exact --main
        press Clear --exact --role AXButton --main > /dev/null
        wait_ui 1
        ;;
    settings)
        tab Settings
        audit "Settings"
        for row in "My Profile" "AI Assistant" "General" "Notifications and Sounds" "Privacy and Security" "Data and Storage" "Active Sessions" "Appearance" "Language" "Chat Folders" "Stickers and Emoji"; do
            if press "$row" --exact --role AXButton --main > /dev/null; then
                wait_ui 2
                audit "Settings › $row"
            else
                total=$((total + 1))
                failed=$((failed + 1))
                report+=("$(printf '%-34s press failed' "Settings › $row")")
            fi
        done
        ;;
    chat)
        tab Chats
        if press "${A11Y_CHAT:-Saved Messages}" --exact --role AXButton --main --row > /dev/null; then
            wait_ui 2.5
            audit "Chat › ${A11Y_CHAT:-Saved Messages}"
            if [ -n "${A11Y_MESSAGE-Your photo}" ]; then
                panel "Chat › Message menu" "${A11Y_MESSAGE-Your photo}" --exact --main AXShowMenu
                dismiss
                panel "Chat › Media viewer" "${A11Y_MESSAGE-Your photo}" --exact --main
                press Close --exact --role AXButton > /dev/null
                wait_ui 1.5
            fi
            panel "Chat › More menu" More --exact --role AXButton
            dismiss
            panel "Chat › Attach menu" "Send media" --exact --role AXButton
            dismiss
            panel "Chat › Emoji panel" Emoji --exact --role AXButton
            panel "Chat › Emoji panel › Stickers" Stickers --exact --role AXRadioButton
            panel "Chat › Emoji panel › GIFs" GIFs --exact --role AXRadioButton
            press Emoji --exact --role AXRadioButton > /dev/null
            wait_ui 1
            press Emoji --exact --role AXButton > /dev/null
            wait_ui 1
            panel "Chat › Search" Search --exact --role AXButton
            panel "Chat › Search › Calendar" Calendar --exact --role AXButton
            press Close --exact > /dev/null
            wait_ui 1
            press Cancel --exact --role AXButton > /dev/null
            wait_ui 1
            panel "Chat › ${A11Y_CHAT:-Saved Messages} › Profile" "${A11Y_CHAT:-Saved Messages}" --exact --role AXButton
            press Back --exact --role AXButton > /dev/null
            wait_ui 1.5
        else
            total=$((total + 1))
            failed=$((failed + 1))
            report+=("$(printf '%-34s press failed' "Chat › ${A11Y_CHAT:-Saved Messages}")")
        fi
        ;;
    settings2)
        tab Settings
        deep "General" "Power Saving Mode" "Keyboard Shortcuts"
        deep "Notifications and Sounds" "Private Chats" "Group Chats" "Channels" "Stories" "Reactions"
        deep "Privacy and Security" "Blocked Users" "Auto-Delete Messages" "Last Seen & Online" "Groups & Channels" "Calls" "Profile Photos" "Bio" "Gifts" "Birthday" "Forwarded Messages" "Voice Messages" "Messages" "Passcode Lock" "Two-Step Verification"
        deep "Data and Storage" "Storage Usage" "Data Usage" "Photos" "Videos" "Files" "Use Proxy"
        deep "Active Sessions" "MacBook Pro M5 Pro"
        deep "Appearance" "Chat Wallpaper" "Your Name Color" "Auto-Night Mode"
        deep "Stickers and Emoji" "Trending Stickers" "Archived Stickers" "Custom Emoji"
        deep "AI Assistant" "Model" "Agent Access" "Activity Log"
        ;;
    settings4)
        tab Settings
        deep "Chat Folders" "Unread" "Add a Custom Folder"
        deep "Notifications and Sounds" "Default Sound"
        deep "Language" "Do Not Translate"
        deep "Stickers and Emoji" "Suggest Stickers by Emoji"
        ;;
    chat2)
        tab Chats
        chat="${A11Y_CHAT2:-Telegram macOS}"
        if press "$chat" --exact --role AXButton --main --row > /dev/null; then
            wait_ui 2.5
            audit "Chat › $chat"
            panel "Chat › $chat › Message menu" "${A11Y_MESSAGE2:-Reply to message from}" --main AXShowMenu
            panel "Chat › $chat › Translate" Translate --exact --role AXMenuItem
            escape
            press "$chat" --exact --role AXButton --main --last > /dev/null
            wait_ui 2
            if press Polls --exact --role AXRadioButton --main > /dev/null; then
                wait_ui 2
                audit "Profile › Polls"
                panel "Profile › Polls › Results" "View Votes" --main
                escape
            fi
            press Back --exact --role AXButton > /dev/null
            wait_ui 1.5
        fi
        ;;
    attach)
        tab Chats
        press "${A11Y_CHAT:-Saved Messages}" --exact --role AXButton --main --row > /dev/null
        wait_ui 2.5
        for item in ${A11Y_ATTACH:-Checklist Audio Article}; do
            if press "Send media" --exact --role AXButton > /dev/null; then
                wait_ui 1.5
                panel "Chat › Attach › $item" "$item" --exact --role AXMenuItem
                escape
            fi
        done
        if press More --exact --role AXButton > /dev/null; then
            wait_ui 1.5
            panel "Chat › Export Chat History" "Export Chat History…" --exact --role AXMenuItem
            escape
        fi
        if press "Pinned Messages" --role AXButton > /dev/null; then
            wait_ui 2.5
            audit "Chat › Pinned Messages"
            press Back --exact --role AXButton > /dev/null
            wait_ui 1.5
        fi
        ;;
    settings6)
        tab Settings
        deep "Privacy and Security" "Login Email" "Phone Number" "Saved Music"
        deep "Data and Storage" "Export Telegram Data"
        deep "Stickers and Emoji" "Reactions"
        ;;
    settings5)
        for row in "Username" "Personal Channel" "Birthday" "Change Number" "Chat Automation" "Location"; do
            tab Settings
            press "Edit Profile" --exact --role AXButton > /dev/null
            wait_ui 2
            panel "Settings › Edit › $row" "$row" --exact --role AXButton --main
            escape
            press Back --exact --role AXButton --main > /dev/null
            wait_ui 1.5
            press Back --exact --role AXButton --main > /dev/null
            wait_ui 1.5
        done
        tab Settings
        press Back --exact --role AXButton --main > /dev/null
        wait_ui 1.5
        press Appearance --exact --role AXButton --main > /dev/null
        wait_ui 2
        panel "Settings › Appearance › Custom Color" "Custom Color" --exact --main
        escape
        panel "About" "About Telegram" --menu
        escape
        panel "Quick Search" "Quick Search" --menu
        escape
        escape
        tab Settings
        press "Stickers and Emoji" --exact --role AXButton --main > /dev/null
        wait_ui 2.5
        panel "Settings › Stickers › Sticker set" "${A11Y_STICKER_SET:-@tytvsechannel}" --exact --main
        press Close --exact --role AXButton > /dev/null
        wait_ui 1.5
        ;;
    group)
        group_name="${A11Y_GROUP:-Telegram macOS}"
        open_group_edit() {
            tab Chats
            if [ -n "${A11Y_GROUP_SEARCH:-}" ]; then
                press "Search (⌘K)" --exact --main > /dev/null
                wait_ui 1.5
                osascript -e "tell application \"System Events\" to keystroke \"$group_name\"" > /dev/null
                wait_ui 3
                press "$group_name" --exact --role AXButton --main > /dev/null || return 1
            else
                press "$group_name" --exact --role AXButton --main --row > /dev/null || return 1
            fi
            wait_ui 2.5
            press "$group_name" --exact --role AXButton --main --last > /dev/null || return 1
            wait_ui 2.5
            press Edit --exact --role AXButton --main --content > /dev/null || return 1
            wait_ui 2.5
        }
        open_failed() {
            total=$((total + 1))
            failed=$((failed + 1))
            report+=("$(printf '%-34s open failed' "$1")")
        }
        leave_group() {
            escape
            for _ in 1 2 3 4; do
                press Back --exact --role AXButton > /dev/null || break
                wait_ui 1.2
            done
            if [ -n "${A11Y_GROUP_SEARCH:-}" ]; then
                press Clear --exact --role AXButton --main > /dev/null
                wait_ui 1
                escape
            fi
        }
        IFS=';' read -ra rows <<< "${A11Y_GROUP_ROWS:-Group Type;Reactions;Appearance;Welcome Message;Group Sticker Set;Topics;Members;Invite Links;Permissions;Administrators}"
        if open_group_edit; then
            audit "Group › Edit"
        else
            open_failed "Group › Edit"
        fi
        leave_group
        for row in "${rows[@]}"; do
            if open_group_edit; then
                panel "Group › Edit › $row" "$row" --exact --role AXButton --main --content
            else
                open_failed "Group › Edit › $row"
            fi
            leave_group
        done
        IFS=';' read -ra deep_rows <<< "${A11Y_GROUP_DEEP:-Recent Actions;Permissions>Removed Users;Invite Links>t.me/+P9YefM63yPxiDVis;Administrators>Peer Isaac;Members>danil}"
        for entry in "${deep_rows[@]}"; do
            if ! open_group_edit; then
                open_failed "Group › Edit › ${entry/>/ › }"
            elif [[ "$entry" == *">"* ]]; then
                if press "${entry%%>*}" --exact --role AXButton --main --content > /dev/null; then
                    wait_ui 2.5
                    panel "Group › Edit › ${entry%%>*} › ${entry#*>}" "${entry#*>}" --exact --main --content
                else
                    open_failed "Group › Edit › ${entry%%>*} › ${entry#*>}"
                fi
            else
                panel "Group › Edit › $entry" "$entry" --exact --role AXButton --main --content
            fi
            leave_group
        done
        ;;
    settings3)
        tab Settings
        IFS=';' read -ra rows <<< "${A11Y_ROWS:-Edit;QR Code;Set Profile Color;Change Emoji Status;Telegram Premium}"
        for row in "${rows[@]}"; do
            panel "Settings › $row" "$row" --exact --main
            press Close --exact > /dev/null || press Cancel --exact --role AXButton > /dev/null || press Back --exact --role AXButton --main > /dev/null
            wait_ui 1.5
            dismiss
            tab Settings
        done
        ;;
    premium)
        tab Settings
        IFS=';' read -ra features <<< "${A11Y_FEATURES:-Stories;Telegram Business;Unlimited Cloud Storage;Doubled Limits;Last Seen Times;Voice-to-Text Conversion;Faster Download Speed}"
        for feature in "${features[@]}"; do
            if press "Telegram Premium" --exact --main > /dev/null; then
                wait_ui 2.5
                panel "Premium › $feature" "$feature" --exact --role AXButton --main
                press Back --exact --role AXButton --main > /dev/null
                wait_ui 1.5
                press Close --exact --role AXButton --main > /dev/null
                wait_ui 1.5
            fi
        done
        ;;
    profile)
        tab Chats
        if press "${A11Y_CHAT:-Saved Messages}" --exact --role AXButton --main --row > /dev/null; then
            wait_ui 2.5
            press "${A11Y_CHAT:-Saved Messages}" --exact --role AXButton --main --last > /dev/null
            wait_ui 2
            for media in ${A11Y_TABS:-Gifts Chats Posts Media Files Links Music Voice GIFs}; do
                if press "$media" --exact --role AXRadioButton --main > /dev/null; then
                    wait_ui 2
                    audit "Profile › $media"
                else
                    total=$((total + 1)); failed=$((failed + 1))
                    report+=("$(printf '%-34s press failed' "Profile › $media")")
                fi
            done
            press Back --exact --role AXButton > /dev/null
            wait_ui 1.5
        fi
        ;;
    news)
        tab News
        audit "News"
        ;;
    assistant)
        tab "AI Assistant"
        audit "AI Assistant"
        ;;
    bubble)
        panel "Floating assistant › Panel" "AI Assistant" --exact --role AXButton
        press "AI Assistant" --exact --role AXButton > /dev/null
        wait_ui 1.5
        panel "Floating assistant › Menu" "AI Assistant" --exact --role AXButton AXShowMenu
        dismiss
        ;;
    *)
        echo "unknown screen: $screen"
        ;;
    esac
done
tab Chats

printf '%s\n' "${report[@]}"
echo "a11y tour: $total screen(s), $failed with issues; details in $OUT"
[ "$failed" -eq 0 ]
