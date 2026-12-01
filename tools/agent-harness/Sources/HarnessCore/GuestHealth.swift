import Foundation

enum GuestHealth {
    static let cleanPercent = 85
    static let warnPercent = 90
    static let growStepGB: UInt64 = 8
    static let maximumAutoGB: UInt64 = 128
    static let hostReserveGB: UInt64 = 20

    struct DiskReport: Equatable {
        let before: Int
        let after: Int
        let freedMB: Int
    }

    static func diskReport(_ line: String) -> DiskReport? {
        guard line.hasPrefix("diskguard: ") else {
            return nil
        }
        var values: [String: Int] = [:]
        for part in line.dropFirst("diskguard: ".count).split(separator: " ") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2, let value = Int(pair[1]) {
                values[String(pair[0])] = value
            }
        }
        guard let before = values["before"], let after = values["after"] else {
            return nil
        }
        return DiskReport(before: before, after: after, freedMB: values["freed_mb"] ?? 0)
    }

    static func oomKill(_ line: String) -> String? {
        guard let range = line.range(of: #"Killed process \d+ \(([^)]+)\)"#, options: .regularExpression) else {
            return nil
        }
        let match = line[range]
        guard let open = match.firstIndex(of: "("), let close = match.lastIndex(of: ")"), open < close else {
            return nil
        }
        return String(match[match.index(after: open) ..< close])
    }

    static func grownDiskGB(currentGB: UInt64, hostFreeGB: UInt64) -> UInt64? {
        let target = currentGB + growStepGB
        guard target <= maximumAutoGB, hostFreeGB >= growStepGB * 3 + hostReserveGB else {
            return nil
        }
        return target
    }

    static let bootScript = #"""
    cat > /usr/local/bin/harness-disk-guard.new <<'HARNESS_DISK_GUARD'
    #!/bin/bash
    used() { df --output=pcent / | tail -n 1 | tr -dc '0-9'; }
    avail() { df --output=avail -k / | tail -n 1 | tr -dc '0-9'; }
    before=$(used)
    [ "${before:-0}" -ge 85 ] || exit 0
    start=$(avail)
    apt-get clean >/dev/null 2>&1
    journalctl --vacuum-size=64M >/dev/null 2>&1
    for home in /root /home/hermes; do
      [ -d "$home" ] || continue
      if [ -d "$home/.cache" ]; then
        find "$home/.cache" -mindepth 1 -maxdepth 1 ! -name huggingface ! -name whisper -exec rm -rf {} + 2>/dev/null
      fi
      rm -rf "$home/.npm/_cacache" 2>/dev/null
      for folder in "$home/downloads" "$home/uploads"; do
        [ -d "$folder" ] && find "$folder" -type f -mtime +7 -delete 2>/dev/null
      done
    done
    find /tmp /var/tmp -type f -mtime +2 -delete 2>/dev/null
    after=$(used)
    freed=$(( ( $(avail) - start ) / 1024 ))
    echo "diskguard: before=$before after=$after freed_mb=$freed" | /usr/local/bin/harness-log
    HARNESS_DISK_GUARD
    chmod 755 /usr/local/bin/harness-disk-guard.new
    mv /usr/local/bin/harness-disk-guard.new /usr/local/bin/harness-disk-guard
    harness_units_changed=0
    harness_unit() {
      mkdir -p "$(dirname "$1")"
      if ! printf '%s' "$2" | cmp -s - "$1"; then
        printf '%s' "$2" > "$1"
        harness_units_changed=1
      fi
    }
    harness_unit /etc/systemd/system/harness-disk-guard.service "[Unit]
    Description=Free disk space in the agent VM when it runs low
    [Service]
    Type=oneshot
    ExecStart=/usr/local/bin/harness-disk-guard
    "
    harness_unit /etc/systemd/system/harness-disk-guard.timer "[Unit]
    Description=Check the agent VM disk every 10 minutes
    [Timer]
    OnBootSec=2min
    OnUnitActiveSec=10min
    [Install]
    WantedBy=timers.target
    "
    harness_unit /etc/systemd/system/hermes-gateway.service.d/90-harness-memory.conf "[Service]
    OOMPolicy=continue
    OOMScoreAdjust=-800
    MemoryHigh=85%
    MemoryMax=92%
    "
    if [ "$harness_units_changed" = 1 ]; then
      systemctl daemon-reload
      echo "memory: tasks now run under a memory cap; an out-of-memory task is stopped instead of the agent" | /usr/local/bin/harness-log
    fi
    systemctl enable --now harness-disk-guard.timer >/dev/null 2>&1 || true
    systemctl stop harness-oom-adjust.service >/dev/null 2>&1 || true
    systemd-run --unit=harness-oom-adjust --quiet /bin/bash -c 'while true; do main=$(systemctl show -p MainPID --value hermes-gateway.service); procs=/sys/fs/cgroup/system.slice/hermes-gateway.service/cgroup.procs; if [ -r "$procs" ]; then while read -r pid; do [ "$pid" = "$main" ] && continue; cmd=$(tr "\0" " " < /proc/$pid/cmdline 2>/dev/null); case "$cmd" in *harness_mcp.py*|*harness_widgets.py*) continue;; esac; [ "$(cat /proc/$pid/oom_score_adj 2>/dev/null)" = "500" ] || echo 500 > /proc/$pid/oom_score_adj 2>/dev/null; done < "$procs"; fi; sleep 3; done' || true

    """#

    static let repairSkills = #"""
    import json
    import os
    import sys


    def description(text, name):
        for line in text.splitlines():
            line = line.strip().lstrip("#").strip()
            if line and not line.startswith("```"):
                return line[:200]
        return "How to work with %s." % name


    def repaired(text, name):
        body = text.lstrip("﻿")
        stripped = body.lstrip()
        if stripped.startswith("---"):
            rest = stripped[3:]
            if "\n---" in rest:
                return None
        header = "---\nname: %s\ndescription: %s\n---\n\n" % (name, json.dumps(description(body, name), ensure_ascii=False))
        return header + body.lstrip("\n")


    def main(root):
        root = os.path.expanduser(root)
        if not os.path.isdir(root):
            return
        for folder, _, files in os.walk(root):
            if "SKILL.md" not in files:
                continue
            path = os.path.join(folder, "SKILL.md")
            try:
                with open(path, encoding="utf-8") as handle:
                    text = handle.read()
            except (OSError, UnicodeDecodeError):
                continue
            name = os.path.basename(folder)
            fixed = repaired(text, name)
            if fixed is None:
                continue
            with open(path + ".tmp", "w", encoding="utf-8") as handle:
                handle.write(fixed)
            os.replace(path + ".tmp", path)
            print("skills: added the missing front matter to %s" % name)


    if __name__ == "__main__":
        main(sys.argv[1] if len(sys.argv) > 1 else "~/.hermes/skills")
    """#
}

extension Harness {
    func handleGuestHealth(_ line: String) {
        if line.hasPrefix(GuestGuardian.gatewayStaysOff) {
            if (try? loadConfig())?.gatewayBlocked == false {
                _ = try? changeConfig { config in
                    config.gatewayBlocked = true
                    return config
                }
            }
            if phase == .starting {
                try? Data(Harness.gatewayBlockedMarker.utf8).write(to: paths.runningMarker)
                setPhase(.failed, CoreL10n.tr("agentUpdate.gateway.blocked"))
            }
        }
        if let report = GuestHealth.diskReport(line) {
            guard report.after >= GuestHealth.warnPercent else {
                return
            }
            var detail = CoreL10n.tr("notice.the.vm.disk.is.full.even.after.clearing.caches.freed", CoreL10n.argument(report.after), CoreL10n.argument(report.freedMB)) //TODOLANG
            if let grown = autoGrowDisk() {
                detail += CoreL10n.tr("notice.dictator.raised.the.disk.to.gb.it.grows.the.next", CoreL10n.argument(grown)) //TODOLANG
            } else {
                detail += CoreL10n.tr("notice.free.space.in.the.vm.or.give.it.a.bigger") //TODOLANG
            }
            incidents.report(CoreL10n.tr("notice.the.agent.s.disk.is.almost.full"), detail, lasting: true) //TODOLANG
            return
        }
        if line.hasPrefix("disk: "), let process = GuestHealth.oomKill(line) {
            journal.log("agent", "the VM ran out of memory and stopped \(process); the agent kept running")
            incidents.report(CoreL10n.tr("notice.a.task.ran.out.of.memory"), CoreL10n.tr("notice.the.vm.stopped.so.the.agent.could.keep.running.if", CoreL10n.argument(process)), lasting: true) //TODOLANG
        }
    }

    func autoGrowDisk() -> UInt64? {
        let free = (try? paths.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        let current = currentDiskGB
        let decision = try? changeConfig { config -> (target: UInt64, grew: Bool)? in
            if config.diskGB > current {
                return (config.diskGB, false)
            }
            guard let target = GuestHealth.grownDiskGB(currentGB: max(config.diskGB, current), hostFreeGB: UInt64(max(free, 0)) / (1024 * 1024 * 1024)) else {
                return nil
            }
            config.diskGB = target
            return (target, true)
        }
        guard let decision = decision ?? nil else {
            return nil
        }
        guard decision.grew else {
            return decision.target
        }
        let target = decision.target
        journal.log("config", "the agent's disk is almost full; it grows to \(target) GB on the next restart")
        return target
    }
}
