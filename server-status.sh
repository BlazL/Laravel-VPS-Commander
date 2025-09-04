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

# Detect active PHP-FPM versions
get_active_php_versions() {
    systemctl list-units --type=service --state=active | grep "php.*-fpm" | awk '{print $1}' | sed 's/\.service$//'
}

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

    # Base services
    base_services=(nginx mysql redis-server supervisor)

    # Get active PHP-FPM services
    php_services=($(get_active_php_versions))

    # Combine all services
    local all_services=("${base_services[@]}" "${php_services[@]}")

    for service in "${all_services[@]}"; do
        if [ -n "$service" ]; then
            if systemctl is-active --quiet "$service" 2>/dev/null; then
                echo -e "${GREEN}✓${NC} $service: Running"
            else
                echo -e "${RED}✗${NC} $service: Stopped"
            fi
        fi
    done

    # Show PHP version info if PHP-FPM is running
    if [ ${#php_services[@]} -gt 0 ]; then
        echo ""
        echo -e "${BLUE}=== PHP Information ===${NC}"
        for php_service in "${php_services[@]}"; do
            local php_version=$(echo "$php_service" | grep -o '[0-9]\+\.[0-9]\+')
            if [ -n "$php_version" ]; then
                echo "PHP $php_version: $php_service"
                # Show pool status if available
                local pool_status=$(systemctl show "$php_service" --property=SubState --value 2>/dev/null)
                if [ "$pool_status" = "running" ]; then
                    echo "  Status: Active"
                    # Try to get process count
                    local proc_count=$(pgrep -f "php-fpm.*pool" | wc -l 2>/dev/null || echo "Unknown")
                    echo "  Processes: $proc_count"
                fi
            fi
        done
    else
        echo ""
        echo -e "${YELLOW}[WARNING]${NC} No active PHP-FPM services found"
    fi
    echo ""
}

show_websites() {
    echo -e "${BLUE}=== Active Websites ===${NC}"
    if [ -d "/etc/nginx/sites-enabled" ]; then
        printf "%-25s %-10s %-10s %-10s\n" "DOMAIN" "SIZE" "SSL" "PHP"
        echo "-------------------------------------------------------"

        for site in $(ls /etc/nginx/sites-enabled/ 2>/dev/null); do
            if [ -f "/etc/nginx/sites-enabled/$site" ] && [ "$site" != "default" ]; then
                size="N/A"
                ssl="No"
                php_ver="N/A"

                if [ -d "/var/www/$site" ]; then
                    size=$(du -sh "/var/www/$site" 2>/dev/null | cut -f1)
                fi

                if grep -q "ssl_certificate" "/etc/nginx/sites-enabled/$site" 2>/dev/null; then
                    ssl="Yes"
                fi

                # Detect PHP version from nginx config
                local php_socket=$(grep -o "php[0-9]\+\.[0-9]\+-fpm" "/etc/nginx/sites-enabled/$site" 2>/dev/null | head -1)
                if [ -n "$php_socket" ]; then
                    php_ver=$(echo "$php_socket" | grep -o '[0-9]\+\.[0-9]\+')
                fi

                printf "%-25s %-10s %-10s %-10s\n" "$site" "$size" "$ssl" "$php_ver"
            fi
        done
    else
        echo "No nginx sites-enabled directory found"
    fi
    echo ""
}

show_php_status() {
    echo -e "${BLUE}=== PHP Status ===${NC}"

    local php_services=($(get_active_php_versions))

    if [ ${#php_services[@]} -eq 0 ]; then
        echo "No active PHP-FPM services found"
        return
    fi

    for php_service in "${php_services[@]}"; do
        local php_version=$(echo "$php_service" | grep -o '[0-9]\+\.[0-9]\+')
        echo "PHP $php_version ($php_service):"

        # Service status
        local status=$(systemctl is-active "$php_service" 2>/dev/null || echo "inactive")
        echo "  Service Status: $status"

        # Process count
        local proc_count=$(pgrep -f "$php_service" | wc -l 2>/dev/null || echo "0")
        echo "  Active Processes: $proc_count"

        # Memory usage
        local memory_usage=$(ps -C "php-fpm" -o pid,rss,comm --no-headers 2>/dev/null | grep "$php_version" | awk '{sum+=$2} END {printf "%.1f MB", sum/1024}' || echo "N/A")
        echo "  Memory Usage: $memory_usage"

        # Configuration file
        local config_file="/etc/php/$php_version/fpm/php-fpm.conf"
        if [ -f "$config_file" ]; then
            echo "  Config: $config_file"
        fi

        # Pool configuration
        local pool_dir="/etc/php/$php_version/fpm/pool.d"
        if [ -d "$pool_dir" ]; then
            local pool_count=$(ls "$pool_dir"/*.conf 2>/dev/null | wc -l || echo "0")
            echo "  Pools: $pool_count"
        fi

        echo ""
    done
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
        show_php_status

        echo -e "${BLUE}=== Top Processes ===${NC}"
        ps aux --sort=-%mem | head -6
        echo ""
        ;;
    services) show_services ;;
    websites) show_websites ;;
    php) show_php_status ;;
    *)
        echo "Server Status Script"
        echo "Usage: server-status.sh [quick|full|services|websites|php]"
        echo ""
        echo "Commands:"
        echo "  quick (default) - Basic system overview"
        echo "  full           - Complete system status including PHP details"
        echo "  services       - Service status only"
        echo "  websites       - Website status only"
        echo "  php            - Detailed PHP-FPM status"
        ;;
esac