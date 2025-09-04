#!/bin/bash
# REDIS-MONITOR.SH - Redis monitoring and optimization
# Save as: redis-monitor.sh


RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }

show_redis_info() {
    print_status "Redis Server Information:"

    if ! command -v redis-cli >/dev/null 2>&1; then
        print_warning "Redis CLI not found"
        return 1
    fi

    echo -e "${BLUE}=== Redis Status ===${NC}"

    # Basic info
    local redis_version=$(redis-cli INFO server | grep "redis_version" | cut -d: -f2 | tr -d '\r')
    local uptime=$(redis-cli INFO server | grep "uptime_in_seconds" | cut -d: -f2 | tr -d '\r')
    local connected_clients=$(redis-cli INFO clients | grep "connected_clients" | cut -d: -f2 | tr -d '\r')

    echo "Version: $redis_version"
    echo "Uptime: $((uptime / 86400)) days $((uptime % 86400 / 3600)) hours"
    echo "Connected Clients: $connected_clients"
    echo ""

    # Memory usage
    echo -e "${BLUE}=== Memory Usage ===${NC}"
    local used_memory=$(redis-cli INFO memory | grep "used_memory_human" | cut -d: -f2 | tr -d '\r')
    local used_memory_peak=$(redis-cli INFO memory | grep "used_memory_peak_human" | cut -d: -f2 | tr -d '\r')

    echo "Used Memory: $used_memory"
    echo "Peak Memory: $used_memory_peak"
    echo ""

    # Stats
    echo -e "${BLUE}=== Statistics ===${NC}"
    local total_commands=$(redis-cli INFO stats | grep "total_commands_processed" | cut -d: -f2 | tr -d '\r')
    local keyspace_hits=$(redis-cli INFO stats | grep "keyspace_hits" | cut -d: -f2 | tr -d '\r')
    local keyspace_misses=$(redis-cli INFO stats | grep "keyspace_misses" | cut -d: -f2 | tr -d '\r')

    echo "Total Commands: $total_commands"
    echo "Cache Hits: $keyspace_hits"
    echo "Cache Misses: $keyspace_misses"

    if [ $keyspace_misses -gt 0 ]; then
        local hit_rate=$(echo "scale=2; $keyspace_hits * 100 / ($keyspace_hits + $keyspace_misses)" | bc)
        echo "Hit Rate: ${hit_rate}%"
    fi
}

monitor_redis() {
    print_status "Starting Redis real-time monitoring (Press Ctrl+C to stop)..."
    redis-cli monitor
}

flush_redis() {
    read -p "Are you sure you want to flush all Redis data? (y/N): " confirm
    if [ "$confirm" = "y" ] || [ "$confirm" = "Y" ]; then
        redis-cli FLUSHALL
        print_status "Redis data flushed"
    else
        print_status "Operation cancelled"
    fi
}

case ${1:-info} in
    info) show_redis_info ;;
    monitor) monitor_redis ;;
    flush) flush_redis ;;
    *)
        echo "Redis Monitoring Script"
        echo "Usage: redis-monitor.sh [command]"
        echo ""
        echo "Commands:"
        echo "  info (default)  - Show Redis information"
        echo "  monitor         - Real-time command monitoring"
        echo "  flush           - Flush all Redis data"
        ;;
esac