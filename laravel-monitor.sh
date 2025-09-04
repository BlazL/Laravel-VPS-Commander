#!/bin/bash
# LARAVEL MONITOR
# Save as: laravel-monitor.sh

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

WEB_ROOT="/var/www"

check_laravel_site() {
    local domain=$1
    local site_path="$WEB_ROOT/$domain"

    if [ ! -d "$site_path" ]; then
        print_error "Site not found: $domain"
        return 1
    fi

    if [ ! -f "$site_path/artisan" ]; then
        print_warning "$domain is not a Laravel application"
        return 1
    fi

    echo -e "${BLUE}=== Laravel Site: $domain ===${NC}"

    cd "$site_path"

    # Laravel version
    local laravel_version=$(php artisan --version 2>/dev/null | awk '{print $3}' || echo "Unknown")
    echo "Laravel Version: $laravel_version"

    # Environment
    local environment=$(php artisan env 2>/dev/null || echo "Unknown")
    echo "Environment: $environment"

    # Check .env file
    if [ -f ".env" ]; then
        echo "Environment file: Present"

        # Database connection
        local db_connection=$(grep "^DB_CONNECTION=" .env 2>/dev/null | cut -d= -f2)
        local db_database=$(grep "^DB_DATABASE=" .env 2>/dev/null | cut -d= -f2)
        echo "Database: $db_connection ($db_database)"

        # Cache driver
        local cache_driver=$(grep "^CACHE_DRIVER=" .env 2>/dev/null | cut -d= -f2)
        echo "Cache Driver: ${cache_driver:-file}"

        # Queue driver
        local queue_driver=$(grep "^QUEUE_CONNECTION=" .env 2>/dev/null | cut -d= -f2)
        echo "Queue Driver: ${queue_driver:-sync}"
    else
        print_warning "Environment file missing"
    fi

    # Check storage permissions
    if [ -d "storage" ]; then
        local storage_writable=$(test -w storage && echo "Yes" || echo "No")
        echo "Storage writable: $storage_writable"
    fi

    # Check for common issues
    echo ""
    echo -e "${BLUE}=== Health Check ===${NC}"

    # Check if up
    if php artisan list >/dev/null 2>&1; then
        echo "Application: Healthy"
    else
        print_error "Application: Error (check logs)"
    fi

    # Check database connection
    if php artisan migrate:status >/dev/null 2>&1; then
        echo "Database: Connected"
        local pending_migrations=$(php artisan migrate:status 2>/dev/null | grep "Pending" | wc -l)
        if [ $pending_migrations -gt 0 ]; then
            print_warning "Pending migrations: $pending_migrations"
        fi
    else
        print_error "Database: Connection failed"
    fi

    # Check logs for errors
    local log_file="storage/logs/laravel.log"
    if [ -f "$log_file" ]; then
        local recent_errors=$(tail -50 "$log_file" | grep -c "ERROR\|CRITICAL" || echo "0")
        if [ $recent_errors -gt 0 ]; then
            print_warning "Recent errors in log: $recent_errors"
        else
            echo "Logs: Clean"
        fi
    fi

    echo ""
}

check_all_laravel_sites() {
    print_status "Checking all Laravel sites..."

    for site in "$WEB_ROOT"/*; do
        if [ -d "$site" ]; then
            local domain=$(basename "$site")
            check_laravel_site "$domain"
        fi
    done
}

show_laravel_logs() {
    local domain=$1
    local lines=${2:-50}

    if [ -z "$domain" ]; then
        print_error "Usage: laravel-monitor.sh logs <domain> [lines]"
        return 1
    fi

    local log_file="$WEB_ROOT/$domain/storage/logs/laravel.log"

    if [ -f "$log_file" ]; then
        print_status "Recent Laravel logs for $domain:"
        tail -$lines "$log_file"
    else
        print_warning "Log file not found for $domain"
    fi
}

clear_laravel_caches() {
    local domain=$1

    if [ -z "$domain" ]; then
        print_error "Usage: laravel-monitor.sh clear-cache <domain>"
        return 1
    fi

    local site_path="$WEB_ROOT/$domain"

    if [ ! -f "$site_path/artisan" ]; then
        print_error "$domain is not a Laravel application"
        return 1
    fi

    cd "$site_path"

    print_status "Clearing caches for $domain..."
    php artisan cache:clear
    php artisan config:clear
    php artisan route:clear
    php artisan view:clear

    print_status "Caches cleared for $domain"
}

case ${1:-all} in
    all) check_all_laravel_sites ;;
    site)
        if [ -z "$2" ]; then
            print_error "Usage: laravel-monitor.sh site <domain>"
            exit 1
        fi
        check_laravel_site "$2"
        ;;
    logs) show_laravel_logs "$2" "$3" ;;
    clear-cache) clear_laravel_caches "$2" ;;
    *)
        echo "Laravel Application Monitoring Script"
        echo "Usage: laravel-monitor.sh [command] [options]"
        echo ""
        echo "Commands:"
        echo "  all (default)           - Check all Laravel sites"
        echo "  site <domain>           - Check specific Laravel site"
        echo "  logs <domain> [lines]   - Show Laravel logs"
        echo "  clear-cache <domain>    - Clear all caches"
        echo ""
        echo "Examples:"
        echo "  laravel-monitor.sh"
        echo "  laravel-monitor.sh site example.com"
        echo "  laravel-monitor.sh logs example.com 100"
        ;;
esac