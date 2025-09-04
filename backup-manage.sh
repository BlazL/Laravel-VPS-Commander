#!/bin/bash
# Enhanced Backup Management with Cloud Storage Support
# Save as: backup-manage.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Configuration
BACKUP_ROOT="/var/backups"
WEB_ROOT="/var/www"
DATE=$(date +%Y%m%d_%H%M%S)
CONFIG_FILE="/etc/vps-scripts/backup-config"

# Input validation
validate_domain() {
    local domain=$1
    if [[ ! "$domain" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{1,61}[a-zA-Z0-9]\.[a-zA-Z]{2,}$ ]]; then
        print_error "Invalid domain format: $domain"
        return 1
    fi
}

# Load configuration with validation
load_backup_config() {
    if [ -f "$CONFIG_FILE" ]; then
        source "$CONFIG_FILE"

        # Validate required variables
        if [ -z "$BACKUP_TYPE" ]; then
            print_error "BACKUP_TYPE not set in configuration"
            return 1
        fi

        # Validate backup type values
        if [[ ! "$BACKUP_TYPE" =~ ^[1-4]$ ]]; then
            print_error "Invalid BACKUP_TYPE in configuration: $BACKUP_TYPE"
            return 1
        fi
    else
        print_warning "Backup configuration not found. Run 'setup' first."
        return 1
    fi
}

# Setup backup configuration with enhanced security
setup_backup_config() {
    print_status "Setting up backup configuration..."

    sudo mkdir -p "$(dirname "$CONFIG_FILE")"

    echo "Select backup storage type:"
    echo "1) Local only"
    echo "2) Synology NAS"
    echo "3) Google Drive"
    echo "4) Both Synology and Google Drive"

    local storage_choice
    while true; do
        read -p "Choice (1-4): " storage_choice
        if [[ "$storage_choice" =~ ^[1-4]$ ]]; then
            break
        else
            print_error "Invalid choice. Please enter 1, 2, 3, or 4."
        fi
    done

    # Generate a secure backup key
    local backup_key=$(openssl rand -base64 32)

    sudo tee "$CONFIG_FILE" > /dev/null <<CONFIG_EOF
# Backup Configuration
BACKUP_TYPE="$storage_choice"
RETENTION_DAYS=30
COMPRESS_LEVEL=6
ENCRYPT_BACKUPS=true
BACKUP_KEY="$backup_key"
CONFIG_EOF

    case $storage_choice in
        2|4)
            echo ""
            echo "Synology NAS Configuration:"

            local synology_host synology_user synology_folder
            while true; do
                read -p "Synology IP/Hostname: " synology_host
                if [[ "$synology_host" =~ ^[a-zA-Z0-9.-]+$ ]]; then
                    break
                else
                    print_error "Invalid hostname format"
                fi
            done

            read -p "Username: " synology_user
            read -p "Shared Folder: " synology_folder

            # Secure password input
            echo -n "Password: "
            read -s synology_pass
            echo

            if [ -z "$synology_user" ] || [ -z "$synology_folder" ] || [ -z "$synology_pass" ]; then
                print_error "All Synology fields are required"
                return 1
            fi

            sudo tee -a "$CONFIG_FILE" > /dev/null <<SYNOLOGY_EOF

# Synology Configuration
SYNOLOGY_HOST="$synology_host"
SYNOLOGY_USER="$synology_user"
SYNOLOGY_FOLDER="$synology_folder"
SYNOLOGY_PASS="$synology_pass"
SYNOLOGY_PATH="/volume1/$synology_folder/server-backups"
SYNOLOGY_EOF
            ;;
    esac

    case $storage_choice in
        3|4)
            echo ""
            echo "Google Drive Configuration:"
            print_status "Installing rclone for Google Drive..."

            if ! command -v rclone &> /dev/null; then
                if ! curl -f https://rclone.org/install.sh | sudo bash; then
                    print_error "Failed to install rclone"
                    return 1
                fi
            fi

            print_status "Setting up Google Drive remote..."
            print_status "Follow the prompts to authenticate with Google Drive"

            if ! rclone config create gdrive drive; then
                print_error "Failed to configure Google Drive"
                return 1
            fi

            local gdrive_folder
            read -p "Google Drive folder path (e.g., /ServerBackups): " gdrive_folder

            if [ -z "$gdrive_folder" ]; then
                gdrive_folder="/ServerBackups"
                print_status "Using default folder: $gdrive_folder"
            fi

            sudo tee -a "$CONFIG_FILE" > /dev/null <<GDRIVE_EOF

# Google Drive Configuration
GDRIVE_REMOTE="gdrive"
GDRIVE_FOLDER="$gdrive_folder"
GDRIVE_EOF
            ;;
    esac

    sudo chmod 600 "$CONFIG_FILE"
    print_status "Backup configuration saved to $CONFIG_FILE"
}

# Encryption functions with validation
encrypt_file() {
    local file=$1
    local encrypted_file="${file}.enc"

    if [ ! -f "$file" ]; then
        print_error "File not found for encryption: $file"
        return 1
    fi

    if [ "$ENCRYPT_BACKUPS" = "true" ]; then
        if [ -z "$BACKUP_KEY" ]; then
            print_error "BACKUP_KEY not found in configuration"
            return 1
        fi

        if ! openssl enc -aes-256-cbc -salt -in "$file" -out "$encrypted_file" -pass pass:"$BACKUP_KEY"; then
            print_error "Failed to encrypt file: $file"
            return 1
        fi

        rm "$file"
        echo "$encrypted_file"
    else
        echo "$file"
    fi
}

decrypt_file() {
    local encrypted_file=$1
    local decrypted_file="${encrypted_file%.enc}"

    if [[ "$encrypted_file" == *.enc ]]; then
        if [ -z "$BACKUP_KEY" ]; then
            print_error "Backup key not found in configuration"
            return 1
        fi

        if ! openssl enc -aes-256-cbc -d -in "$encrypted_file" -out "$decrypted_file" -pass pass:"$BACKUP_KEY"; then
            print_error "Failed to decrypt file: $encrypted_file"
            return 1
        fi
        echo "$decrypted_file"
    else
        echo "$encrypted_file"
    fi
}

# Upload to Synology NAS with timeout and error handling
upload_to_synology() {
    local file=$1
    local remote_path="$SYNOLOGY_PATH/$(basename "$file")"

    if [ ! -f "$file" ]; then
        print_error "File not found: $file"
        return 1
    fi

    print_status "Uploading to Synology NAS: $(basename "$file")"

    # Test connection first with timeout
    if ! timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
        "$SYNOLOGY_USER@$SYNOLOGY_HOST" "echo 'Connection test'" >/dev/null 2>&1; then
        print_error "Cannot connect to Synology NAS"
        return 1
    fi

    # Create directory if it doesn't exist
    if ! timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
        "$SYNOLOGY_USER@$SYNOLOGY_HOST" "mkdir -p '$SYNOLOGY_PATH'" 2>/dev/null; then
        print_error "Failed to create directory on Synology"
        return 1
    fi

    # Upload file with timeout
    if timeout 1800 sshpass -p "$SYNOLOGY_PASS" scp -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
        "$file" "$SYNOLOGY_USER@$SYNOLOGY_HOST:$remote_path"; then
        print_status "Successfully uploaded to Synology: $remote_path"
        return 0
    else
        print_error "Failed to upload to Synology"
        return 1
    fi
}

# Download from Synology NAS with timeout
download_from_synology() {
    local remote_file=$1
    local local_path=${2:-"/tmp/$(basename "$remote_file")"}
    local remote_path="$SYNOLOGY_PATH/$remote_file"

    print_status "Downloading from Synology: $remote_file"

    if timeout 1800 sshpass -p "$SYNOLOGY_PASS" scp -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
        "$SYNOLOGY_USER@$SYNOLOGY_HOST:$remote_path" "$local_path"; then
        print_status "Downloaded to: $local_path"
        echo "$local_path"
    else
        print_error "Failed to download from Synology"
        return 1
    fi
}

# Upload to Google Drive with timeout
upload_to_gdrive() {
    local file=$1

    if [ ! -f "$file" ]; then
        print_error "File not found: $file"
        return 1
    fi

    print_status "Uploading to Google Drive: $(basename "$file")"

    if timeout 1800 rclone copy "$file" "$GDRIVE_REMOTE:$GDRIVE_FOLDER/" --progress; then
        print_status "Successfully uploaded to Google Drive"
        return 0
    else
        print_error "Failed to upload to Google Drive"
        return 1
    fi
}

# Download from Google Drive with timeout
download_from_gdrive() {
    local remote_file=$1
    local local_path=${2:-"/tmp/$(basename "$remote_file")"}

    print_status "Downloading from Google Drive: $remote_file"

    if timeout 1800 rclone copy "$GDRIVE_REMOTE:$GDRIVE_FOLDER/$remote_file" "$(dirname "$local_path")/" --progress; then
        print_status "Downloaded to: $local_path"
        echo "$local_path"
    else
        print_error "Failed to download from Google Drive"
        return 1
    fi
}

# Create comprehensive backup with enhanced validation
create_backup() {
    local backup_type=${1:-"full"}
    local target=${2:-""}

    if ! load_backup_config; then
        return 1
    fi

    # Validate target for website backup
    if [ "$backup_type" = "website" ]; then
        if [ -z "$target" ]; then
            print_error "Website name required for website backup"
            return 1
        fi

        if ! validate_domain "$target"; then
            return 1
        fi

        if [ ! -d "$WEB_ROOT/$target" ]; then
            print_error "Website directory not found: $WEB_ROOT/$target"
            return 1
        fi
    fi

    local backup_dir="$BACKUP_ROOT/$(date +%Y%m%d_%H%M%S)"
    sudo mkdir -p "$backup_dir"

    # Cleanup function
    cleanup_backup() {
        sudo rm -rf "$backup_dir" 2>/dev/null || true
    }
    trap cleanup_backup EXIT

    case $backup_type in
        "full")
            print_status "Creating full server backup..."

            # System configurations
            print_status "Backing up configurations..."
            sudo tar -czf "$backup_dir/configs.tar.gz" \
                /etc/nginx /etc/php /etc/mysql /etc/redis /etc/supervisor \
                /etc/ssl/certs /etc/letsencrypt 2>/dev/null || true

            # All websites
            if [ -d "$WEB_ROOT" ]; then
                print_status "Backing up websites..."
                sudo tar -czf "$backup_dir/websites.tar.gz" \
                    --exclude="*/storage/logs/*" \
                    --exclude="*/storage/framework/cache/*" \
                    --exclude="*/node_modules/*" \
                    --exclude="*/.git/*" \
                    -C "$WEB_ROOT" . 2>/dev/null || true
            fi

            # All databases
            print_status "Backing up databases..."
            sudo mkdir -p "$backup_dir/databases"
            if command -v mysql >/dev/null 2>&1; then
                mysql -e "SHOW DATABASES;" 2>/dev/null | grep -v -E '^(Database|information_schema|mysql|performance_schema|sys)$' | while read db; do
                    if [ -n "$db" ]; then
                        mysqldump --single-transaction --routines --triggers "$db" 2>/dev/null | gzip > "$backup_dir/databases/${db}.sql.gz"
                    fi
                done
            fi
            ;;

        "website")
            print_status "Backing up website: $target"

            # Website files
            if [ -d "$WEB_ROOT/$target" ]; then
                sudo tar -czf "$backup_dir/${target}_files.tar.gz" \
                    --exclude="storage/logs/*" \
                    --exclude="storage/framework/cache/*" \
                    --exclude="node_modules/*" \
                    --exclude=".git/*" \
                    -C "$WEB_ROOT" "$target"
            fi

            # Website database
            if [ -f "$WEB_ROOT/$target/.env" ]; then
                local db_name=$(grep "^DB_DATABASE=" "$WEB_ROOT/$target/.env" | cut -d= -f2 | tr -d '"' | tr -d "'")
                if [ -n "$db_name" ] && command -v mysql >/dev/null 2>&1; then
                    mysqldump --single-transaction --routines --triggers "$db_name" 2>/dev/null | gzip > "$backup_dir/${target}_database.sql.gz"
                fi
            fi
            ;;
    esac

    # Create backup manifest
    find "$backup_dir" -type f -exec ls -lh {} \; > "$backup_dir/manifest.txt"
    echo "Backup created: $(date)" >> "$backup_dir/manifest.txt"
    echo "Server: $(hostname)" >> "$backup_dir/manifest.txt"
    echo "Type: $backup_type" >> "$backup_dir/manifest.txt"
    echo "Target: $target" >> "$backup_dir/manifest.txt"

    # Create archive
    local archive_name="backup_$(hostname)_$(date +%Y%m%d_%H%M%S).tar.gz"
    local archive_path="/tmp/$archive_name"

    if ! tar -czf "$archive_path" -C "$(dirname "$backup_dir")" "$(basename "$backup_dir")"; then
        print_error "Failed to create backup archive"
        return 1
    fi

    # Encrypt if enabled
    local final_file
    if ! final_file=$(encrypt_file "$archive_path"); then
        return 1
    fi

    # Upload to cloud storage based on configuration
    local upload_success=0

    case $BACKUP_TYPE in
        2)
            if upload_to_synology "$final_file"; then
                upload_success=1
            fi
            ;;
        3)
            if upload_to_gdrive "$final_file"; then
                upload_success=1
            fi
            ;;
        4)
            local synology_ok=0
            local gdrive_ok=0

            if upload_to_synology "$final_file"; then
                synology_ok=1
            fi

            if upload_to_gdrive "$final_file"; then
                gdrive_ok=1
            fi

            if [ $synology_ok -eq 1 ] || [ $gdrive_ok -eq 1 ]; then
                upload_success=1
            fi
            ;;
    esac

    # Keep local copy if upload failed
    if [ $upload_success -eq 0 ]; then
        print_warning "Cloud upload failed. Keeping local backup: $final_file"
    else
        # Cleanup local files
        rm -f "$final_file"
    fi

    print_status "Backup completed: $archive_name"
}

# List available backups with error handling
list_backups() {
    if ! load_backup_config; then
        return 1
    fi

    echo -e "${BLUE}=== Available Backups ===${NC}"

    case $BACKUP_TYPE in
        2|4)
            echo "Synology NAS backups:"
            if timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
                "$SYNOLOGY_USER@$SYNOLOGY_HOST" "ls -lht '$SYNOLOGY_PATH' 2>/dev/null | head -20" 2>/dev/null; then
                echo ""
            else
                echo "Cannot connect to Synology"
                echo ""
            fi
            ;;
    esac

    case $BACKUP_TYPE in
        3|4)
            echo "Google Drive backups:"
            if timeout 30 rclone ls "$GDRIVE_REMOTE:$GDRIVE_FOLDER/" 2>/dev/null | sort -k2 -r | head -20; then
                echo ""
            else
                echo "Cannot connect to Google Drive"
                echo ""
            fi
            ;;
    esac

    echo "Local backups:"
    find "$BACKUP_ROOT" -name "*.tar.gz*" -o -name "*.enc" 2>/dev/null | sort || echo "No local backups found"
}

# Install required dependencies
install_dependencies() {
    print_status "Installing backup system dependencies..."

    # Basic tools
    if ! sudo apt update; then
        print_error "Failed to update package list"
        return 1
    fi

    if ! sudo apt install -y sshpass curl; then
        print_error "Failed to install required packages"
        return 1
    fi

    # For Google Drive
    if ! command -v rclone &> /dev/null; then
        print_status "Installing rclone..."
        if ! curl -f https://rclone.org/install.sh | sudo bash; then
            print_error "Failed to install rclone"
            return 1
        fi
    fi

    print_status "Dependencies installed successfully"
}

# Test connections with proper error handling
test_connections() {
    if ! load_backup_config; then
        return 1
    fi

    case $BACKUP_TYPE in
        2|4)
            print_status "Testing Synology connection..."
            if timeout 30 sshpass -p "$SYNOLOGY_PASS" ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 \
                "$SYNOLOGY_USER@$SYNOLOGY_HOST" "echo 'Synology connection OK'" 2>/dev/null; then
                print_status "Synology connection successful"
            else
                print_error "Synology connection failed"
            fi
            ;;
    esac

    case $BACKUP_TYPE in
        3|4)
            print_status "Testing Google Drive connection..."
            if timeout 30 rclone lsd "$GDRIVE_REMOTE:" >/dev/null 2>&1; then
                print_status "Google Drive connection successful"
            else
                print_error "Google Drive connection failed"
            fi
            ;;
    esac
}

# Main command handler
case ${1:-help} in
    setup) setup_backup_config ;;
    install) install_dependencies ;;
    backup) create_backup $2 $3 ;;
    list) list_backups ;;
    test) test_connections ;;
    *)
        echo "Enhanced Backup System with Cloud Storage"
        echo "Usage: backup-manage.sh [command] [options]"
        echo ""
        echo "Setup Commands:"
        echo "  install                     - Install required dependencies"
        echo "  setup                       - Configure backup destinations"
        echo "  test                        - Test cloud connections"
        echo ""
        echo "Backup Commands:"
        echo "  backup full                 - Full server backup"
        echo "  backup website <domain>     - Backup specific website"
        echo "  list                        - List available backups"
        echo ""
        echo "Examples:"
        echo "  backup-manage.sh setup"
        echo "  backup-manage.sh backup full"
        echo "  backup-manage.sh backup website example.com"
        ;;
esac