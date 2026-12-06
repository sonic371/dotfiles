#!/bin/bash
# PC B (archlinux) only: installed by setup.sh's hostname check.
# Shut down now and wake at the next scheduled wake time via the RTC alarm.
# Normally triggered by nightly-shutdown.timer at 04:00, so the wake time is
# later the same day; if run manually after that day's wake time has passed,
# it targets the next day's wake time instead.
# Wake time: 08:00 on Friday, Saturday and Sunday; 16:00 on other days.
# Arms the alarm first, then powers off ignoring inhibitors: "rtcwake -m off"
# goes through the normal shutdown path, which a block inhibitor can refuse.
set -e

# Print the wake time (HH:MM) for the day given as a `date -d` expression.
wake_for() {
    case "$(date -d "$1" +%u)" in   # 1=Mon ... 7=Sun
        5|6|7) echo '08:00' ;;
        *)     echo '16:00' ;;
    esac
}

now=$(date +%s)
target=$(date -d "today $(wake_for today)" +%s)
if (( target <= now )); then
    target=$(date -d "tomorrow $(wake_for tomorrow)" +%s)
fi

rtcwake -m no -t "$target"
systemctl poweroff --check-inhibitors=no
