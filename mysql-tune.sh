#!/bin/bash
# MYSQL-TUNE.SH - MySQL Performance Tuning
# Save as: mysql-tune.sh

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

analyze_mysql() {
    print_status "Analyzing current MySQL configuration..."

    # Get system memory
    local total_memory=$(free -m | grep '^Mem:' | awk '{print $2}')
    local recommended_buffer=$((total_memory * 70 / 100))

    echo -e "${BLUE}=== MySQL Analysis ===${NC}"
    echo "Total System Memory: ${total_memory}MB"
    echo "Recommended InnoDB Buffer Pool: ${recommended_buffer}MB"
    echo ""

    # Check current settings
    mysql -e "SHOW VARIABLES LIKE 'innodb_buffer_pool_size';" 2>/dev/null | tail -1 | awk '{printf "Current InnoDB Buffer Pool: %.0fMB\n", $2/1024/1024}'
    mysql -e "SHOW VARIABLES LIKE 'max_connections';" 2>/dev/null | tail -1 | awk '{printf "Current Max Connections: %s\n", $2}'

    # Show performance metrics
    echo ""
    echo -e "${BLUE}=== Performance Metrics ===${NC}"
    mysql -e "SHOW STATUS LIKE 'Threads_connected';" 2>/dev/null | tail -1 | awk '{printf "Active Connections: %s\n", $2}'
    mysql -e "SHOW STATUS LIKE 'Innodb_buffer_pool_read_requests';" 2>/dev/null | tail -1 | awk '{printf "Buffer Pool Read Requests: %s\n", $2}'
    mysql -e "SHOW STATUS LIKE 'Innodb_buffer_pool_reads';" 2>/dev/null | tail -1 | awk '{printf "Buffer Pool Reads: %s\n", $2}'
}

tune_mysql() {
    local config_file="/etc/mysql/mysql.conf.d/mysqld.cnf"
    local backup_file="${config_file}.backup.$(date +%Y%m%d_%H%M%S)"

    print_status "Creating MySQL configuration backup..."
    sudo cp "$config_file" "$backup_file"

    # Calculate optimal settings
    local total_memory=$(free -m | grep '^Mem:' | awk '{print $2}')
    local innodb_buffer=$((total_memory * 70 / 100))
    local log_file_size=$((innodb_buffer / 4))

    if [ $log_file_size -gt 512 ]; then
        log_file_size=512
    fi

    print_status "Applying MySQL optimizations..."

    # Add optimized configuration
    sudo tee -a "$config_file" > /dev/null << MYSQL_EOF

# Performance Tuning - Added $(date)
[mysqld]
# InnoDB Settings
innodb_buffer_pool_size = ${innodb_buffer}M
innodb_log_file_size = ${log_file_size}M
innodb_log_buffer_size = 16M
innodb_flush_log_at_trx_commit = 2
innodb_flush_method = O_DIRECT
innodb_file_per_table = 1

# General Settings
max_connections = 200
max_allowed_packet = 64M
table_open_cache = 4000
query_cache_type = 1
query_cache_size = 64M
query_cache_limit = 2M

# Logging
slow_query_log = 1
slow_query_log_file = /var/log/mysql/slow.log
long_query_time = 2

# Network Settings
max_allowed_packet = 64M
interactive_timeout = 300
wait_timeout = 300
MYSQL_EOF

    print_status "Restarting MySQL service..."
    sudo systemctl restart mysql

    if systemctl is-active --quiet mysql; then
        print_status "MySQL optimization completed successfully!"
        echo "Backup saved: $backup_file"
    else
        print_error "MySQL failed to start. Restoring backup..."
        sudo cp "$backup_file" "$config_file"
        sudo systemctl restart mysql
    fi
}

show_slow_queries() {
    print_status "Analyzing slow queries..."

    local slow_log="/var/log/mysql/slow.log"
    if [ -f "$slow_log" ]; then
        echo "Recent slow queries:"
        tail -20 "$slow_log"
    else
        print_warning "Slow query log not found or not enabled"
    fi
}

case ${1:-analyze} in
    analyze) analyze_mysql ;;
    tune) tune_mysql ;;
    slow) show_slow_queries ;;
    *)
        echo "MySQL Performance Tuning Script"
        echo "Usage: mysql-tune.sh [command]"
        echo ""
        echo "Commands:"
        echo "  analyze (default)  - Analyze current MySQL configuration"
        echo "  tune              - Apply performance optimizations"
        echo "  slow              - Show slow queries"
        ;;
esac
