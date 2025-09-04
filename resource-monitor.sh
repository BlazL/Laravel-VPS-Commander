#!/bin/bash
# Resource Monitoring Script
# Save as: resource-monitor.sh

EMAIL="${ADMIN_EMAIL:-admin@$(hostname -d)}"
HOSTNAME=$(hostname)
LOG_FILE="/var/log/resource-monitor.log"

# Validate email is configured
if [[ "$EMAIL" == "admin@" ]] || [[ -z "$EMAIL" ]]; then
    EMAIL="root@localhost"
fi

# Ensure log file exists and is writable
sudo touch "$LOG_FILE" 2>/dev/null || LOG_FILE="/tmp/resource-monitor.log"

# Check if bc is available, fallback to awk for calculations
calculate_compare() {
    local value=$1
    local threshold=$2

    if command -v bc >/dev/null 2>&1; then
        echo "$value > $threshold" | bc -l
    else
        awk "BEGIN {print ($value > $threshold) ? 1 : 0}"
    fi
}

# Check CPU usage with timeout protection
CPU_USAGE=$(timeout 10 top -bn1 | grep "Cpu(s)" | awk '{print $2}' | awk -F'%' '{print $1}' 2>/dev/null || echo "0")

# Validate CPU_USAGE is numeric
if ! [[ "$CPU_USAGE" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    CPU_USAGE="0"
fi

if [ $(calculate_compare "$CPU_USAGE" "80") -eq 1 ]; then
    if command -v mail >/dev/null 2>&1; then
        echo "High CPU usage detected: $CPU_USAGE%" | mail -s "CPU Alert - $HOSTNAME" "$EMAIL"
    fi
fi

# Check memory usage
MEM_USAGE=$(free | grep Mem | awk '{printf "%.2f", $3/$2 * 100.0}' 2>/dev/null || echo "0")

# Validate MEM_USAGE is numeric
if ! [[ "$MEM_USAGE" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    MEM_USAGE="0"
fi

if [ $(calculate_compare "$MEM_USAGE" "85") -eq 1 ]; then
    if command -v mail >/dev/null 2>&1; then
        echo "High memory usage detected: $MEM_USAGE%" | mail -s "Memory Alert - $HOSTNAME" "$EMAIL"
    fi
fi

# Check disk usage
DISK_USAGE=$(df / 2>/dev/null | tail -1 | awk '{print $5}' | sed 's/%//' || echo "0")

# Validate DISK_USAGE is numeric
if ! [[ "$DISK_USAGE" =~ ^[0-9]+$ ]]; then
    DISK_USAGE="0"
fi

if [ "$DISK_USAGE" -gt 80 ]; then
    if command -v mail >/dev/null 2>&1; then
        echo "High disk usage detected: $DISK_USAGE%" | mail -s "Disk Alert - $HOSTNAME" "$EMAIL"
    fi
fi

# Log results
echo "$(date): CPU: $CPU_USAGE%, Memory: $MEM_USAGE%, Disk: $DISK_USAGE%" >> "$LOG_FILE"

# Rotate log if it gets too large (keep last 1000 lines)
if [ -f "$LOG_FILE" ] && [ $(wc -l < "$LOG_FILE") -gt 1000 ]; then
    tail -1000 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
fi