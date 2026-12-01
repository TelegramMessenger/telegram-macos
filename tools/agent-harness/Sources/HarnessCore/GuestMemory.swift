import Foundation

enum GuestMemory {
    static let zramScript = """
    if ! grep -q '^/dev/zram' /proc/swaps && modprobe zram num_devices=1 2>/dev/null && [ -w /sys/block/zram0/disksize ]; then
    if [ "$(cat /sys/block/zram0/disksize)" != "0" ]; then echo 1 > /sys/block/zram0/reset 2>/dev/null || true; fi
    echo zstd > /sys/block/zram0/comp_algorithm 2>/dev/null || echo lz4 > /sys/block/zram0/comp_algorithm 2>/dev/null || true
    total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
    if echo $((total * 512)) > /sys/block/zram0/disksize && mkswap /dev/zram0 >/dev/null 2>&1 && swapon -p 100 /dev/zram0 2>/dev/null; then
    sysctl -q -w vm.swappiness=100 vm.page-cluster=0 >/dev/null 2>&1 || true
    echo "vm: compressed swap on ($((total / 2048)) MB zram, $(sed 's/.*\\[\\(.*\\)\\].*/\\1/' /sys/block/zram0/comp_algorithm))" | /usr/local/bin/harness-log
    fi
    fi

    """
}
