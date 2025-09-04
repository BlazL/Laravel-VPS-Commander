#!/bin/bash
# Server Status and Monitoring Script
# Save as: server-status.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

show_system_overview() {
    echo -e "${BLUE}=== System Overview ===${NC}"
    echo "Hostname: $(hostname)"
    echo "Uptime: $(uptime -p)"
    echo "Load Average: $(uptime | awk -F'load average:' '{print $2}')"
    echo "Users: $(who | wc -l) logged in"
    echo ""

    echo -e "${BLUE}=== Resource Usage ===${NC}"
    echo "CPU Usage: $(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | awk -F'%' '{print $1}')%"
    echo "Memory: $(free -h | grep Mem | awk '{printf "%s/%s (%.1f%%)", $3, $2, $3/$2*100}')"
    echo "Disk: $(df -h / | tail -1 | awk '{printf "%s/%s (%s)", $3, $2, $5}')"
    echo "Swap: $(free -h | grep Swap | awk '{printf "%s/%s", $3, $2}')"
    echo ""
}

show_services() {
    echo -e "${BLUE}=== Critical Services ===${NC}"
    services=(nginx mysql redis-server supervisor php8.4-fpm)

    for service in "${services[@]}"; do
        if systemctl is-active --quiet $service 2>/dev/null; then
            echo -e "${GREEN}✓${NC} $service: Running"
        else
            echo -e "${RED}✗${NC} $service: Stopped"
        fi
    done
    echo ""
}

show_websites() {
    echo -e "${BLUE}=== Active Websites ===${NC}"
    if [ -d "/etc/nginx/sites-enabled" ]; then
        printf "%-25s %-10s %-10s\n" "DOMAIN" "SIZE" "SSL"
        echo "----------------------------------------------"

        for site in $(ls /etc/nginx/sites-enabled/ 2>/dev/null); do
            if [ -f "/etc/nginx/sites-enabled/$site" ] && [ "$site" != "default" ]; then
                size="N/A"
                ssl="No"

                if [ -d "/var/www/$site" ]; then
                    size=$(du -sh "/var/www/$site" 2>/dev/null | cut -f1)
                fi

                if grep -q "ssl_certificate" "/etc/nginx/sites-enabled/$site" 2>/dev/null; then
                    ssl="Yes"
                fi

                printf "%-25s %-10s %-10s\n" "$site" "$size" "$ssl"
            fi
        done
    fi
    echo ""
}

case ${1:-quick} in
    quick|status)
        show_system_overview
        show_services
        show_websites
        ;;
    full)
        show_system_overview
        show_services
        show_websites

        echo -e "${BLUE}=== Top Processes ===${NC}"
        ps aux --sort=-%mem | head -6
        echo ""
        ;;
    services) show_services ;;
    websites) show_websites ;;
    *)
        echo "Server Status Script"
        echo "Usage: server-status.sh [quick|full|services|websites]"
        ;;
esac