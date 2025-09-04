#!/bin/bash

# Multi-Site Management Script
# Save as: site-manage.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

WEB_ROOT="/var/www"
NGINX_SITES="/etc/nginx/sites-available"
NGINX_ENABLED="/etc/nginx/sites-enabled"

list_sites() {
    echo -e "${BLUE}=== Active Websites ===${NC}"
    printf "%-25s %-10s %-15s %-10s\n" "DOMAIN" "PHP VER" "SSL STATUS" "SIZE"
    echo "----------------------------------------------------------------"

    for site in $(ls $NGINX_ENABLED/ 2>/dev/null); do
        if [ -f "$NGINX_ENABLED/$site" ] && [ "$site" != "default" ]; then
            # Get PHP version
            php_ver=$(grep -o 'php[0-9]\+\.[0-9]\+' "$NGINX_ENABLED/$site" | head -1 | sed 's/php//')

            # Check SSL
            ssl_status="No"
            if grep -q "ssl_certificate" "$NGINX_ENABLED/$site"; then
                ssl_status="Yes"
            fi

            # Get directory size
            if [ -d "$WEB_ROOT/$site" ]; then
                size=$(du -sh "$WEB_ROOT/$site" 2>/dev/null | cut -f1)
            else
                size="N/A"
            fi

            printf "%-25s %-10s %-15s %-10s\n" "$site" "$php_ver" "$ssl_status" "$size"
        fi
    done
}

site_info() {
    local domain=$1
    if [ -z "$domain" ]; then
        print_error "Usage: site-manage.sh info <domain>"
        exit 1
    fi

    if [ ! -f "$NGINX_ENABLED/$domain" ]; then
        print_error "Site $domain not found"
        exit 1
    fi

    echo -e "${BLUE}=== Site Information: $domain ===${NC}"

    # Basic info
    echo "Domain: $domain"
    echo "Path: $WEB_ROOT/$domain"

    # PHP version
    php_ver=$(grep -o 'php[0-9]\+\.[0-9]\+' "$NGINX_ENABLED/$domain" | head -1 | sed 's/php//')
    echo "PHP Version: $php_ver"

    # SSL info
    if grep -q "ssl_certificate" "$NGINX_ENABLED/$domain"; then
        cert_file=$(grep "ssl_certificate[^_]" "$NGINX_ENABLED/$domain" | awk '{print $2}' | sed 's/;//')
        if [ -f "$cert_file" ]; then
            exp_date=$(openssl x509 -enddate -noout -in "$cert_file" | cut -d= -f2)
            echo "SSL: Enabled (expires: $exp_date)"
        fi
    else
        echo "SSL: Disabled"
    fi

    # Database info
    if [ -f "$WEB_ROOT/$domain/.env" ]; then
        db_name=$(grep "^DB_DATABASE=" "$WEB_ROOT/$domain/.env" | cut -d= -f2)
        echo "Database: ${db_name:-Not configured}"
    fi

    # Supervisor services
    if command -v supervisorctl &> /dev/null; then
        services=$(supervisorctl status | grep "$domain" | wc -l)
        echo "Supervisor Services: $services"
        if [ $services -gt 0 ]; then
            echo "Services:"
            supervisorctl status | grep "$domain" | awk '{printf "  - %s: %s\n", $1, $2}'
        fi
    fi

    # Disk usage
    if [ -d "$WEB_ROOT/$domain" ]; then
        echo "Disk Usage: $(du -sh "$WEB_ROOT/$domain" | cut -f1)"
        echo "Last Modified: $(stat -c %y "$WEB_ROOT/$domain" | cut -d. -f1)"
    fi

    # Laravel version (if Laravel)
    if [ -f "$WEB_ROOT/$domain/artisan" ]; then
        cd "$WEB_ROOT/$domain"
        laravel_ver=$(php artisan --version 2>/dev/null | cut -d' ' -f3 || echo "Unknown")
        echo "Laravel Version: $laravel_ver"
    fi
}

performance_check() {
    echo -e "${BLUE}=== Server Performance Overview ===${NC}"

    # Resource usage
    echo "CPU Usage: $(top -bn1 | grep "Cpu(s)" | awk '{print $2}')"
    echo "Memory: $(free -h | grep Mem | awk '{printf "%s/%s (%.1f%%)", $3, $2, $3/$2*100}')"
    echo "Disk: $(df -h / | tail -1 | awk '{printf "%s/%s (%s)", $3, $2, $5}')"

    echo ""
    echo "Active Sites: $(ls -1 $NGINX_ENABLED/ | grep -v default | wc -l)"
    echo "PHP Processes: $(pgrep php-fpm | wc -l)"
    echo "Supervisor Services: $(supervisorctl status 2>/dev/null | wc -l || echo "0")"

    # Top sites by size
    echo ""
    echo "Largest Sites:"
    if [ -d "$WEB_ROOT" ]; then
        du -sh $WEB_ROOT/* 2>/dev/null | sort -hr | head -5
    fi
}

backup_site() {
    local domain=$1
    if [ -z "$domain" ]; then
        print_error "Usage: site-manage.sh backup <domain>"
        exit 1
    fi

    if [ ! -d "$WEB_ROOT/$domain" ]; then
        print_error "Site directory not found: $WEB_ROOT/$domain"
        exit 1
    fi

    local backup_dir="/var/backups/sites"
    local date=$(date +%Y%m%d_%H%M%S)

    sudo mkdir -p "$backup_dir"

    print_status "Backing up site: $domain"

    # Backup files
    sudo tar -czf "$backup_dir/${domain}_files_${date}.tar.gz" -C "$WEB_ROOT" "$domain"

    # Backup database if configured
    if [ -f "$WEB_ROOT/$domain/.env" ]; then
        db_name=$(grep "^DB_DATABASE=" "$WEB_ROOT/$domain/.env" | cut -d= -f2)
        if [ ! -z "$db_name" ]; then
            read -s -p "Enter MySQL root password: " mysql_pass
            echo
            mysqldump -u root -p$mysql_pass "$db_name" | gzip > "$backup_dir/${domain}_database_${date}.sql.gz"
            print_status "Database backup: $backup_dir/${domain}_database_${date}.sql.gz"
        fi
    fi

    print_status "Files backup: $backup_dir/${domain}_files_${date}.tar.gz"
}

disable_site() {
    local domain=$1
    if [ -z "$domain" ]; then
        print_error "Usage: site-manage.sh disable <domain>"
        exit 1
    fi

    if [ ! -f "$NGINX_ENABLED/$domain" ]; then
        print_error "Site $domain is not enabled"
        exit 1
    fi

    print_status "Disabling site: $domain"
    sudo rm "$NGINX_ENABLED/$domain"
    sudo nginx -t && sudo systemctl reload nginx
    print_status "Site $domain disabled"
}

enable_site() {
    local domain=$1
    if [ -z "$domain" ]; then
        print_error "Usage: site-manage.sh enable <domain>"
        exit 1
    fi

    if [ ! -f "$NGINX_SITES/$domain" ]; then
        print_error "Site configuration $domain not found"
        exit 1
    fi

    print_status "Enabling site: $domain"
    sudo ln -sf "$NGINX_SITES/$domain" "$NGINX_ENABLED/$domain"
    sudo nginx -t && sudo systemctl reload nginx
    print_status "Site $domain enabled"
}

case ${1:-help} in
    list) list_sites ;;
    info) site_info $2 ;;
    performance) performance_check ;;
    backup) backup_site $2 ;;
    disable) disable_site $2 ;;
    enable) enable_site $2 ;;
    *)
        echo "Multi-Site Management Script"
        echo "Usage: site-manage.sh [command] [options]"
        echo ""
        echo "Commands:"
        echo "  list                           - List all sites"
        echo "  info <domain>                  - Show site information"
        echo "  performance                    - Show server performance overview"
        echo "  backup <domain>                - Backup site files and database"
        echo "  disable <domain>               - Disable site"
        echo "  enable <domain>                - Enable site"
        echo ""
        echo "Examples:"
        echo "  site-manage.sh list"
        echo "  site-manage.sh info mysite.com"
        echo "  site-manage.sh backup mysite.com"
        ;;
esac