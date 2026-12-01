#!/usr/bin/env python3
import argparse
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.path.join(ROOT, "bin", "agent-harness")

READ_ONLY = [
    "app_appearance", "app_language", "app_settings", "archive_settings", "auto_download", "business_links",
    "business_settings", "chat_themes", "close_friends", "contact_birthdays", "downloads", "folder_tags", "frequent_contacts",
    "inactive_chats", "list_blocked", "list_chats", "list_contacts", "list_folders", "list_shortcuts", "list_stories",
    "main_profile_tab", "muted_chats", "my_boosts", "my_bots", "my_profile", "my_profile_photos", "my_sticker_sets",
    "network_usage", "notification_settings", "notification_sounds", "personal_channel", "privacy_settings",
    "profile_gifts", "quick_reaction", "quick_replies", "recent_calls", "saved_stickers", "saved_tags",
    "stars_subscriptions", "sticker_sets", "storage_usage", "story_albums", "story_archive", "story_stealth", "unread_count",
    "unread_mentions", "wallpapers", "web_sessions", "default_auto_delete", "call_state", "voice_chat_state", "player_state",
    "search_settings", "read_draft", "app_version", "notification_exceptions", "recent_searches", "premium_limits", "featured_sticker_sets", "do_not_translate", "search_stories", "app_icon", "usernames", "news_interests", "stars_history", "message_counts",
]

ARGUMENTS = {
    "search_settings": {"query": "passcode"},
    "read_draft": {"chat": "me"},
    "search_stories": {"hashtag": "telegram", "limit": 3},
    "message_counts": {"chat": "me", "by": "type"},
}


def run(action, timeout):
    try:
        done = subprocess.run([CLI, "telegram", action, json.dumps(ARGUMENTS.get(action, {}))], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return False, "timed out"
    if done.returncode != 0:
        lines = (done.stderr + done.stdout).strip().splitlines()
        return False, lines[-1].removeprefix("error: ") if lines else "failed"
    try:
        value = json.loads(done.stdout)
    except ValueError:
        return False, "not json"
    if isinstance(value, dict) and "error" in value:
        return False, str(value["error"])[:120]
    size = len(value) if isinstance(value, (list, dict)) else 1
    return True, "%d keys" % size if isinstance(value, dict) else "%d items" % size


def main():
    parser = argparse.ArgumentParser(description="Run read-only Telegram actions through the running harness and the Debug app. Prints only ok or the error, never content.")
    parser.add_argument("actions", nargs="*", help="Only these actions (default: every read-only one).")
    parser.add_argument("--timeout", type=int, default=90)
    args = parser.parse_args()
    unknown = [action for action in args.actions if action not in READ_ONLY]
    if unknown:
        sys.exit("not in the read-only list: " + ", ".join(unknown))
    failed = 0
    for action in args.actions or READ_ONLY:
        ok, detail = run(action, args.timeout)
        failed += 0 if ok else 1
        print("%-22s %s  %s" % (action, "ok  " if ok else "FAIL", detail))
        if not ok and detail in ("timed out", "Telegram for macOS is not connected to the harness"):
            print("Telegram isn't answering; stopping.")
            return 1
    print("%d of %d passed" % (len(args.actions or READ_ONLY) - failed, len(args.actions or READ_ONLY)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
