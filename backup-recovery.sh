#!/bin/bash
# Backup Recovery and Monitoring Script
# Save as: backup-recovery.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }
print_header() { echo -e "${BLUE}$1${NC}"; }

CONFIG_FILE="/etc/vps-scripts/backup-config"

# Load configuration
load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        source "$CONFIG_FILE"
    else
        print_error "Backup configuration not found. Run setup-cloud-backup.sh first."
        exit 1
    fi
}

# Validate required tools
check_dependencies() {
    local missing_tools=()

    case $BACKUP_TYPE in
        2|4)
            if ! command -v sshpass >/dev/null 2>&1; then
                missing_tools+=("sshpass")
            fi
            ;;
    esac

    case $BACKUP_TYPE in
        3|4)
            if ! command -v rclone >/dev/null 2>&1; then
                missing_tools+=("rclone")
            fi
            ;;
    esac

    if [ ${#missing_tools[@]} -gt 0 ]; then
        print_error "Missing required tools: ${missing_tools[*]}"
        print_error "Install them first: sudo apt install ${missing_tools[*]}"
        return 1
    fi
}

# Quick recovery for common scenarios
quick_recovery() {
    local recovery_type=$1

    print_header "=== Quick Recovery Menu ==="
    echo "1) Restore latest full backup"
    echo "2) Restore specific website"
    echo "3) Restore only databases"
    echo "4) Restore only configurations"
    echo "5) Browse available backups"

    read -p "Select recovery type (1-5): " choice

    case $choice in
        1) restore_latest_full ;;
        2) restore_website_interactive ;;
        3) restore_databases_only ;;
        4) restore_configs_only ;;
        5) browse_backups ;;
        *) print_error "Invalid choice" ;;
    esac
}

# Restore latest full backup
restore_latest_full() {
    load_config
    check_dependencies

    print_warning "This will restore the ENTIRE server from the latest backup!"
    print_warning "Current data will be REPLACED!"
    echo ""
    read -p "Type 'RESTORE' to confirm: " confirm

    if [ "$confirm" != "RESTORE" ]; then
        print_status "Operation cancelled"
        return 1
    fi

    # Find latest backup
    local latest_backup=""

    # Fixed backup type logic
    if [[ "$BACKUP_TYPE" == "2" || "$BACKUP_TYPE" == "4" ]]; then
        print_status "Finding latest backup on Synology..."
        if [ -z "$SYNOLOGY_PASS" ] || [ -z "$SYNOLOGY_USER" ] || [ -z "$SYNOLOGY_HOST" ]; then
            print_error "Synology configuration incomplete"
            return 1
        fi
        latest_backup=$(timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 "$SYNOLOGY_USER@$SYNOLOGY_HOST" \
            "ls -t '$SYNOLOGY_PATH'/backup_*.tar.gz* 2>/dev/null | head -1 | xargs basename" 2>/dev/null)
    fi

    if [[ "$BACKUP_TYPE" == "3" || "$BACKUP_TYPE" == "4" ]] && [ -z "$latest_backup" ]; then
        print_status "Finding latest backup on Google Drive..."
        latest_backup=$(timeout 30 rclone ls "$GDRIVE_REMOTE:$GDRIVE_FOLDER/" --include "backup_*.tar.gz*" 2>/dev/null | sort -k2 -r | head -1 | awk '{print $2}')
    fi

    if [ -z "$latest_backup" ]; then
        print_error "No backups found"
        return 1
    fi

    print_status "Latest backup found: $latest_backup"
    /usr/local/bin/backup-system.sh restore "$latest_backup" full
}

# Interactive website restoration
restore_website_interactive() {
    echo "Available websites in backups:"
    browse_backups
    echo ""
    read -p "Enter backup filename: " backup_file
    read -p "Enter website name to restore: " website_name

    # Validate inputs
    if [ -z "$backup_file" ] || [ -z "$website_name" ]; then
        print_error "Both backup filename and website name are required"
        return 1
    fi

    restore_website_from_backup "$backup_file" "$website_name"
}

# Restore specific website from backup
restore_website_from_backup() {
    local backup_file=$1
    local website_name=$2

    # Input validation
    if [ -z "$backup_file" ] || [ -z "$website_name" ]; then
        print_error "Missing required parameters"
        return 1
    fi

    load_config
    check_dependencies

    print_status "Restoring website $website_name from $backup_file..."

    # Download and extract backup
    local temp_dir="/tmp/website_restore_$$"
    mkdir -p "$temp_dir"

    # Cleanup function
    cleanup_restore() {
        rm -rf "$temp_dir"
        rm -f "$local_backup" 2>/dev/null
    }
    trap cleanup_restore EXIT

    # Download backup
    local local_backup="/tmp/$backup_file"

    # Fixed backup type logic
    if [[ "$BACKUP_TYPE" == "2" || "$BACKUP_TYPE" == "4" ]]; then
        timeout 300 sshpass -p "$SYNOLOGY_PASS" scp -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
            "$SYNOLOGY_USER@$SYNOLOGY_HOST:$SYNOLOGY_PATH/$backup_file" "$local_backup"
    elif [[ "$BACKUP_TYPE" == "3" || "$BACKUP_TYPE" == "4" ]]; then
        timeout 300 rclone copy "$GDRIVE_REMOTE:$GDRIVE_FOLDER/$backup_file" "/tmp/"
    fi

    if [ ! -f "$local_backup" ]; then
        print_error "Failed to download backup file"
        return 1
    fi

    # Decrypt if necessary
    if [[ "$backup_file" == *.enc ]]; then
        if [ -z "$BACKUP_KEY" ]; then
            print_error "Backup key not found in configuration"
            return 1
        fi
        local decrypted_file="${local_backup%.enc}"
        openssl enc -aes-256-cbc -d -in "$local_backup" -out "$decrypted_file" -pass pass:"$BACKUP_KEY"
        local_backup="$decrypted_file"
    fi

    # Extract backup
    if ! tar -xzf "$local_backup" -C "$temp_dir" 2>/dev/null; then
        print_error "Failed to extract backup archive"
        return 1
    fi

    # Find website files in backup
    local website_backup=$(find "$temp_dir" -name "${website_name}_files.tar.gz" -o -name "websites.tar.gz" | head -1)
    local db_backup=$(find "$temp_dir" -name "${website_name}_database.sql.gz" | head -1)

    if [ -n "$website_backup" ]; then
        print_status "Restoring website files..."

        # Backup current website
        if [ -d "/var/www/$website_name" ]; then
            sudo mv "/var/www/$website_name" "/var/www/${website_name}.backup.$(date +%s)"
        fi

        # Restore files
        if [[ "$website_backup" == *"websites.tar.gz" ]]; then
            # Extract specific website from full backup
            sudo tar -xzf "$website_backup" -C "/var/www/" "$website_name" 2>/dev/null || {
                print_error "Failed to extract website from backup"
                return 1
            }
        else
            # Extract website-specific backup
            sudo mkdir -p "/var/www/$website_name"
            sudo tar -xzf "$website_backup" -C "/var/www/" 2>/dev/null || {
                print_error "Failed to extract website backup"
                return 1
            }
        fi

        # Fix permissions
        sudo chown -R www-data:www-data "/var/www/$website_name"
        sudo chmod -R 755 "/var/www/$website_name"
        sudo chmod -R 775 "/var/www/$website_name/storage" "/var/www/$website_name/bootstrap/cache" 2>/dev/null || true

        print_status "Website files restored"
    fi

    if [ -n "$db_backup" ]; then
        print_status "Restoring database..."

        # Get database name from .env
        local db_name=""
        if [ -f "/var/www/$website_name/.env" ]; then
            db_name=$(grep "^DB_DATABASE=" "/var/www/$website_name/.env" | cut -d= -f2 | tr -d '"' | tr -d "'")
        fi

        if [ -n "$db_name" ]; then
            # Backup current database
            mysqldump --single-transaction "$db_name" 2>/dev/null | gzip > "/tmp/${db_name}.backup.$(date +%s).sql.gz" || true

            # Restore database
            mysql -e "DROP DATABASE IF EXISTS \`$db_name\`; CREATE DATABASE \`$db_name\`;" 2>/dev/null || {
                print_error "Failed to recreate database"
                return 1
            }

            if ! zcat "$db_backup" | mysql "$db_name" 2>/dev/null; then
                print_error "Failed to restore database"
                return 1
            fi

            print_status "Database restored: $db_name"
        fi
    fi

    print_status "Website $website_name restored successfully"
}

# Browse available backups
browse_backups() {
    load_config
    check_dependencies

    print_header "=== Available Backups ==="

    # Fixed backup type logic
    if [[ "$BACKUP_TYPE" == "2" || "$BACKUP_TYPE" == "4" ]]; then
        echo "Synology NAS backups:"
        timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 "$SYNOLOGY_USER@$SYNOLOGY_HOST" \
            "ls -lht '$SYNOLOGY_PATH' 2>/dev/null | head -20" 2>/dev/null || echo "Cannot connect to Synology"
        echo ""
    fi

    if [[ "$BACKUP_TYPE" == "3" || "$BACKUP_TYPE" == "4" ]]; then
        echo "Google Drive backups:"
        timeout 30 rclone ls "$GDRIVE_REMOTE:$GDRIVE_FOLDER/" 2>/dev/null | sort -k2 -r | head -20 || echo "Cannot connect to Google Drive"
        echo ""
    fi
}

# Monitor backup health
monitor_backups() {
    load_config
    check_dependencies

    print_header "=== Backup Health Monitor ==="

    local issues=0

    # Check if backups are recent
    print_status "Checking backup freshness..."

    if [[ "$BACKUP_TYPE" == "2" || "$BACKUP_TYPE" == "4" ]]; then
        local last_backup_age=$(timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 "$SYNOLOGY_USER@$SYNOLOGY_HOST" \
            "find '$SYNOLOGY_PATH' -name 'backup_*.tar.gz*' -mtime -7 2>/dev/null | wc -l" 2>/dev/null || echo "0")

        if [ "$last_backup_age" -eq 0 ]; then
            print_warning "No backups found in Synology from last 7 days"
            issues=$((issues + 1))
        else
            print_status "Synology: $last_backup_age recent backups found"
        fi
    fi

    if [[ "$BACKUP_TYPE" == "3" || "$BACKUP_TYPE" == "4" ]]; then
        local gdrive_backups=$(timeout 30 rclone ls "$GDRIVE_REMOTE:$GDRIVE_FOLDER/" --include "backup_*.tar.gz*" 2>/dev/null | wc -l || echo "0")

        if [ "$gdrive_backups" -eq 0 ]; then
            print_warning "No backups found in Google Drive"
            issues=$((issues + 1))
        else
            print_status "Google Drive: $gdrive_backups backups found"
        fi
    fi

    # Check backup script
    if [ ! -f "/usr/local/bin/backup-system.sh" ]; then
        print_warning "Backup system script not found"
        issues=$((issues + 1))
    fi

    # Check cron job
    if ! crontab -l 2>/dev/null | grep -q "backup"; then
        print_warning "No backup cron job found"
        issues=$((issues + 1))
    else
        print_status "Backup cron job is configured"
    fi

    # Check disk space
    local disk_usage=$(df / 2>/dev/null | tail -1 | awk '{print $5}' | sed 's/%//' || echo "0")
    if [ "$disk_usage" -gt 85 ]; then
        print_warning "Disk usage is high: ${disk_usage}%"
        issues=$((issues + 1))
    else
        print_status "Disk usage: ${disk_usage}%"
    fi

    echo ""
    if [ $issues -eq 0 ]; then
        print_status "Backup system is healthy!"
    else
        print_warning "Found $issues potential issues with backup system"
    fi
}

# Stub functions for missing operations
restore_databases_only() {
    print_warning "Database-only restore not implemented yet"
}

restore_configs_only() {
    print_warning "Config-only restore not implemented yet"
}

# Emergency recovery mode
emergency_recovery() {
    print_header "=== EMERGENCY RECOVERY MODE ==="
    print_warning "This mode provides step-by-step recovery for critical failures"
    echo ""

    echo "What type of emergency are you facing?"
    echo "1) Server won't boot / Complete system failure"
    echo "2) Website is down / corrupted"
    echo "3) Database corruption"
    echo "4) Lost access to admin panel"
    echo "5) SSL certificate issues"

    read -p "Emergency type (1-5): " emergency_type

    case $emergency_type in
        1)
            echo "For complete system failure:"
            echo "1. Boot from rescue/recovery mode"
            echo "2. Mount your disk"
            echo "3. Download this script to recovery environment"
            echo "4. Run: ./backup-recovery.sh restore_latest_full"
            ;;
        2)
            echo "For website issues:"
            restore_website_interactive
            ;;
        3)
            echo "For database corruption:"
            echo "1. Stop MySQL: sudo systemctl stop mysql"
            echo "2. Backup corrupted database"
            echo "3. Run database restore"
            restore_databases_only
            ;;
        4)
            echo "For lost admin access:"
            echo "1. Access server via SSH"
            echo "2. Reset Laravel admin user:"
            echo "   php artisan tinker"
            echo "   User::where('email', 'admin@domain.com')->first()->update(['password' => Hash::make('newpassword')]);"
            ;;
        5)
            echo "For SSL issues:"
            echo "1. Check certificate: openssl x509 -in /path/to/cert -text -noout"
            echo "2. Renew: certbot renew"
            echo "3. Restart nginx: sudo systemctl restart nginx"
            ;;
    esac
}

# Main menu
case ${1:-menu} in
    menu)
        while true; do
            print_header "======================================"
            print_header "  Backup Recovery & Monitoring"
            print_header "======================================"
            echo "1) Quick Recovery"
            echo "2) Browse Backups"
            echo "3) Monitor Backup Health"
            echo "4) Emergency Recovery"
            echo "5) Test Connections"
            echo "6) Exit"
            echo ""
            read -p "Select option (1-6): " choice

            case $choice in
                1) quick_recovery ;;
                2) browse_backups ;;
                3) monitor_backups ;;
                4) emergency_recovery ;;
                5)
                    if [ -f "/usr/local/bin/backup-system.sh" ]; then
                        /usr/local/bin/backup-system.sh test
                    else
                        print_error "backup-system.sh not found"
                    fi
                    ;;
                6) exit 0 ;;
                *) print_error "Invalid choice" ;;
            esac

            echo ""
            read -p "Press Enter to continue..."
        done
        ;;
    restore) restore_latest_full ;;
    website) restore_website_interactive ;;
    browse) browse_backups ;;
    monitor) monitor_backups ;;
    emergency) emergency_recovery ;;
    *)
        echo "Backup Recovery and Monitoring Script"
        echo "Usage: backup-recovery.sh [command]"
        echo ""
        echo "Commands:"
        echo "  menu        - Interactive menu (default)"
        echo "  restore     - Restore latest full backup"
        echo "  website     - Restore specific website"
        echo "  browse      - Browse available backups"
        echo "  monitor     - Check backup system health"
        echo "  emergency   - Emergency recovery guide"
        ;;
esac