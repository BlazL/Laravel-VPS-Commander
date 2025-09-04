#!/bin/bash

# PHP Version Management Script
# Save as: php-version.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

NGINX_SITES="/etc/nginx/sites-available"

install_php_version() {
    local version=$1
    print_status "Installing PHP $version..."

    sudo apt update
    sudo apt install -y php$version-fpm php$version-mysql php$version-mbstring php$version-xml \
        php$version-gd php$version-curl php$version-zip php$version-intl php$version-bcmath \
        php$version-soap php$version-redis php$version-opcache php$version-imagick \
        php$version-dev php$version-cli php$version-common

    # Configure PHP-FPM
    sudo systemctl enable php$version-fpm
    sudo systemctl start php$version-fpm

    print_status "PHP $version installed successfully!"
}

set_global_php() {
    local version=$1
    print_status "Setting PHP $version as global default..."

    sudo update-alternatives --set php /usr/bin/php$version
    sudo update-alternatives --set phar /usr/bin/phar$version
    sudo update-alternatives --set phar.phar /usr/bin/phar.phar$version

    print_status "Global PHP version set to $version"
    php -v
}

set_site_php() {
    local domain=$1
    local version=$2

    if [ ! -f "$NGINX_SITES/$domain" ]; then
        print_error "Nginx config for $domain not found"
        exit 1
    fi

    print_status "Setting PHP $version for site $domain..."

    # Update Nginx config to use specific PHP version
    sudo sed -i "s|php[0-9]\+\.[0-9]\+-fpm|php$version-fpm|g" "$NGINX_SITES/$domain"

    # Test Nginx config and reload
    sudo nginx -t && sudo systemctl reload nginx

    print_status "Site $domain now uses PHP $version"
}

optimize_php() {
    local version=$1
    local type=${2:-"web"} # web, cli, or daemon

    print_status "Optimizing PHP $version for $type usage..."

    local ini_file="/etc/php/$version/fpm/php.ini"
    local pool_file="/etc/php/$version/fpm/pool.d/www.conf"

    case $type in
        "web")
            sudo sed -i 's/memory_limit = .*/memory_limit = 256M/' $ini_file
            sudo sed -i 's/max_execution_time = .*/max_execution_time = 60/' $ini_file
            sudo sed -i 's/pm.max_children = .*/pm.max_children = 50/' $pool_file
            ;;
        "daemon")
            sudo sed -i 's/memory_limit = .*/memory_limit = 512M/' $ini_file
            sudo sed -i 's/max_execution_time = .*/max_execution_time = 0/' $ini_file
            sudo sed -i 's/pm.max_children = .*/pm.max_children = 20/' $pool_file
            ;;
    esac

    sudo systemctl restart php$version-fpm
    print_status "PHP $version optimized for $type"
}

list_versions() {
    print_status "Available PHP versions:"
    dpkg -l | grep php | grep -E "php[0-9]\.[0-9]" | awk '{print $2}' | sort -u | grep -o '[0-9]\.[0-9]' | sort -u

    print_status "Active PHP-FPM services:"
    systemctl list-units --type=service --state=active | grep php | awk '{print $1}'
}

case ${1:-help} in
    install)
        if [ -z "$2" ]; then
            print_error "Usage: php-version.sh install <version>"
            exit 1
        fi
        install_php_version $2
        ;;
    global)
        if [ -z "$2" ]; then
            print_error "Usage: php-version.sh global <version>"
            exit 1
        fi
        set_global_php $2
        ;;
    site)
        if [ -z "$2" ] || [ -z "$3" ]; then
            print_error "Usage: php-version.sh site <domain> <version>"
            exit 1
        fi
        set_site_php $2 $3
        ;;
    optimize)
        if [ -z "$2" ]; then
            print_error "Usage: php-version.sh optimize <version> [web|daemon]"
            exit 1
        fi
        optimize_php $2 $3
        ;;
    list)
        list_versions
        ;;
    *)
        echo "PHP Version Management Script"
        echo "Usage: php-version.sh [command] [options]"
        echo ""
        echo "Commands:"
        echo "  install <version>              - Install PHP version (8.1, 8.2, 8.3, 8.4)"
        echo "  global <version>               - Set global PHP version"
        echo "  site <domain> <version>        - Set PHP version for specific site"
        echo "  optimize <version> [type]      - Optimize PHP for web/daemon usage"
        echo "  list                           - List installed PHP versions"
        echo ""
        echo "Examples:"
        echo "  php-version.sh install 8.3"
        echo "  php-version.sh site mysite.com 8.2"
        echo "  php-version.sh optimize 8.3 daemon"
        ;;
esac