#!/bin/bash

# Laravel Daemon Management Script
# Save as: daemon-manage.sh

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
SUPERVISOR_DIR="/etc/supervisor/conf.d"

install_supervisor() {
    if ! command -v supervisorctl &> /dev/null; then
        print_status "Installing Supervisor..."
        sudo apt update
        sudo apt install -y supervisor
        sudo systemctl enable supervisor
        sudo systemctl start supervisor
    else
        print_status "Supervisor already installed"
    fi
}

create_queue_worker() {
    local domain=$1
    local queue=${2:-"default"}
    local workers=${3:-3}
    local timeout=${4:-90}
    local memory=${5:-512}
    local php_version=${6:-"8.3"}

    if [ -z "$domain" ]; then
        print_error "Usage: daemon-manage.sh queue <domain> [queue] [workers] [timeout] [memory] [php_version]"
        exit 1
    fi

    if [ ! -d "$WEB_ROOT/$domain" ]; then
        print_error "Site directory $WEB_ROOT/$domain not found"
        exit 1
    fi

    local service_name="${domain}-queue-${queue}"
    local config_file="$SUPERVISOR_DIR/${service_name}.conf"

    print_status "Creating queue worker for $domain (queue: $queue)..."

    sudo tee "$config_file" > /dev/null << QUEUE_EOF
[program:${service_name}]
process_name=%(program_name)s_%(process_num)02d
command=/usr/bin/php${php_version} $WEB_ROOT/$domain/artisan queue:work --queue=$queue --sleep=3 --tries=3 --max-time=3600 --memory=$memory --timeout=$timeout
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
user=www-data
numprocs=$workers
redirect_stderr=true
stdout_logfile=$WEB_ROOT/$domain/storage/logs/supervisor-queue-$queue.log
stopwaitsecs=3600
environment=HOME="/var/www",USER="www-data"
QUEUE_EOF

    print_status "Queue worker configuration created: $config_file"
}

create_scheduler() {
    local domain=$1
    local php_version=${2:-"8.3"}

    if [ -z "$domain" ]; then
        print_error "Usage: daemon-manage.sh scheduler <domain> [php_version]"
        exit 1
    fi

    if [ ! -d "$WEB_ROOT/$domain" ]; then
        print_error "Site directory $WEB_ROOT/$domain not found"
        exit 1
    fi

    local service_name="${domain}-scheduler"
    local config_file="$SUPERVISOR_DIR/${service_name}.conf"

    print_status "Creating scheduler for $domain..."

    sudo tee "$config_file" > /dev/null << SCHEDULER_EOF
[program:${service_name}]
process_name=%(program_name)s
command=/usr/bin/php${php_version} $WEB_ROOT/$domain/artisan schedule:work
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
user=www-data
numprocs=1
redirect_stderr=true
stdout_logfile=$WEB_ROOT/$domain/storage/logs/supervisor-scheduler.log
environment=HOME="/var/www",USER="www-data"
SCHEDULER_EOF

    print_status "Scheduler configuration created: $config_file"
}

create_horizon() {
    local domain=$1
    local php_version=${2:-"8.3"}

    if [ -z "$domain" ]; then
        print_error "Usage: daemon-manage.sh horizon <domain> [php_version]"
        exit 1
    fi

    if [ ! -d "$WEB_ROOT/$domain" ]; then
        print_error "Site directory $WEB_ROOT/$domain not found"
        exit 1
    fi

    # Check if Horizon is installed
    if [ ! -d "$WEB_ROOT/$domain/vendor/laravel/horizon" ]; then
        print_warning "Laravel Horizon not found. Install it first: composer require laravel/horizon"
        return 1
    fi

    local service_name="${domain}-horizon"
    local config_file="$SUPERVISOR_DIR/${service_name}.conf"

    print_status "Creating Horizon daemon for $domain..."

    sudo tee "$config_file" > /dev/null << HORIZON_EOF
[program:${service_name}]
process_name=%(program_name)s
command=/usr/bin/php${php_version} $WEB_ROOT/$domain/artisan horizon
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
user=www-data
redirect_stderr=true
stdout_logfile=$WEB_ROOT/$domain/storage/logs/supervisor-horizon.log
stopwaitsecs=3600
environment=HOME="/var/www",USER="www-data"
HORIZON_EOF

    print_status "Horizon configuration created: $config_file"
}

create_websocket() {
    local domain=$1
    local port=${2:-6001}
    local php_version=${3:-"8.3"}

    if [ -z "$domain" ]; then
        print_error "Usage: daemon-manage.sh websocket <domain> [port] [php_version]"
        exit 1
    fi

    if [ ! -d "$WEB_ROOT/$domain" ]; then
        print_error "Site directory $WEB_ROOT/$domain not found"
        exit 1
    fi

    local service_name="${domain}-websocket"
    local config_file="$SUPERVISOR_DIR/${service_name}.conf"

    print_status "Creating WebSocket server for $domain on port $port..."

    sudo tee "$config_file" > /dev/null << WEBSOCKET_EOF
[program:${service_name}]
process_name=%(program_name)s
command=/usr/bin/php${php_version} $WEB_ROOT/$domain/artisan websockets:serve --port=$port
autostart=true
autorestart=true
stopasgroup=true
killasgroup=true
user=www-data
redirect_stderr=true
stdout_logfile=$WEB_ROOT/$domain/storage/logs/supervisor-websocket.log
environment=HOME="/var/www",USER="www-data"
WEBSOCKET_EOF

    # Open port in firewall
    sudo ufw allow $port/tcp

    print_status "WebSocket server configuration created: $config_file"
    print_status "Port $port opened in firewall"
}

manage_daemon() {
    local action=$1
    local service=$2

    case $action in
        start) sudo supervisorctl start "$service" ;;
        stop) sudo supervisorctl stop "$service" ;;
        restart) sudo supervisorctl restart "$service" ;;
        status) sudo supervisorctl status "$service" ;;
        reload)
            sudo supervisorctl reread
            sudo supervisorctl update
            ;;
        *) print_error "Invalid action: $action" ;;
    esac
}

list_daemons() {
    print_status "Active supervisor processes:"
    sudo supervisorctl status
}

remove_daemon() {
    local service=$1
    if [ -z "$service" ]; then
        print_error "Usage: daemon-manage.sh remove <service_name>"
        exit 1
    fi

    print_status "Removing daemon: $service"
    sudo supervisorctl stop "$service" 2>/dev/null || true
    sudo rm -f "$SUPERVISOR_DIR/${service}.conf"
    sudo supervisorctl reread
    sudo supervisorctl update
    print_status "Daemon $service removed"
}

case ${1:-help} in
    install) install_supervisor ;;
    queue)
        install_supervisor
        create_queue_worker $2 $3 $4 $5 $6 $7
        sudo supervisorctl reread
        sudo supervisorctl update
        sudo supervisorctl start "${2}-queue-${3:-default}"
        ;;
    scheduler)
        install_supervisor
        create_scheduler $2 $3
        sudo supervisorctl reread
        sudo supervisorctl update
        sudo supervisorctl start "${2}-scheduler"
        ;;
    horizon)
        install_supervisor
        create_horizon $2 $3
        sudo supervisorctl reread
        sudo supervisorctl update
        sudo supervisorctl start "${2}-horizon"
        ;;
    websocket)
        install_supervisor
        create_websocket $2 $3 $4
        sudo supervisorctl reread
        sudo supervisorctl update
        sudo supervisorctl start "${2}-websocket"
        ;;
    start|stop|restart|status) manage_daemon $1 $2 ;;
    reload) manage_daemon reload ;;
    list) list_daemons ;;
    remove) remove_daemon $2 ;;
    logs)
        if [ -z "$2" ]; then
            print_error "Usage: daemon-manage.sh logs <service_name>"
            exit 1
        fi
        sudo supervisorctl tail -f "$2"
        ;;
    *)
        echo "Laravel Daemon Management Script"
        echo "Usage: daemon-manage.sh [command] [options]"
        echo ""
        echo "Setup Commands:"
        echo "  install                        - Install Supervisor"
        echo "  queue <domain> [queue] [workers] [timeout] [memory] [php_ver]"
        echo "  scheduler <domain> [php_ver]   - Create scheduler daemon"
        echo "  horizon <domain> [php_ver]     - Create Horizon daemon"
        echo "  websocket <domain> [port] [php_ver] - Create WebSocket daemon"
        echo ""
        echo "Management Commands:"
        echo "  start|stop|restart <service>   - Manage services"
        echo "  list                           - List all daemons"
        echo "  remove <service>               - Remove daemon"
        echo "  logs <service>                 - Show daemon logs"
        echo ""
        echo "Examples:"
        echo "  daemon-manage.sh queue mysite.com default 5 90 256 8.3"
        echo "  daemon-manage.sh horizon mysite.com 8.3"
        echo "  daemon-manage.sh logs mysite.com-queue-default"
        ;;
esac