#!/bin/bash
# Database Management Script
# Save as: db-manage.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

BACKUP_DIR="/var/backups/mysql"
DATE=$(date +%Y%m%d_%H%M%S)

# Input validation functions
validate_db_name() {
    local db_name=$1
    if [[ ! "$db_name" =~ ^[a-zA-Z0-9_]+$ ]]; then
        print_error "Invalid database name format: $db_name"
        print_error "Use only letters, numbers, and underscores"
        return 1
    fi
    if [ ${#db_name} -gt 64 ]; then
        print_error "Database name too long (max 64 characters): $db_name"
        return 1
    fi
}

validate_username() {
    local username=$1
    if [[ ! "$username" =~ ^[a-zA-Z0-9_]+$ ]]; then
        print_error "Invalid username format: $username"
        print_error "Use only letters, numbers, and underscores"
        return 1
    fi
    if [ ${#username} -gt 32 ]; then
        print_error "Username too long (max 32 characters): $username"
        return 1
    fi
}

# Secure MySQL execution with temporary config file
execute_mysql() {
    local password=$1
    shift
    local mysql_config="/tmp/.mysql_config_$$"

    # Create temporary MySQL config file
    cat > "$mysql_config" << MYSQL_CONFIG_EOF
[client]
user=root
password=$password
MYSQL_CONFIG_EOF

    chmod 600 "$mysql_config"

    # Execute MySQL command
    mysql --defaults-file="$mysql_config" "$@"
    local exit_code=$?

    # Cleanup
    rm -f "$mysql_config"

    return $exit_code
}

# Secure mysqldump execution
execute_mysqldump() {
    local password=$1
    shift
    local mysql_config="/tmp/.mysqldump_config_$$"

    # Create temporary MySQL config file
    cat > "$mysql_config" << MYSQLDUMP_CONFIG_EOF
[client]
user=root
password=$password
MYSQLDUMP_CONFIG_EOF

    chmod 600 "$mysql_config"

    # Execute mysqldump command
    mysqldump --defaults-file="$mysql_config" "$@"
    local exit_code=$?

    # Cleanup
    rm -f "$mysql_config"

    return $exit_code
}

case ${1:-help} in
    create)
        DB_NAME=$2
        DB_USER=${3:-${DB_NAME}_user}
        DB_PASS=${4:-$(openssl rand -base64 32)}

        if [ -z "$DB_NAME" ]; then
            print_error "Usage: $0 create db_name [user] [password]"
            exit 1
        fi

        # Validate inputs
        if ! validate_db_name "$DB_NAME"; then
            exit 1
        fi

        if ! validate_username "$DB_USER"; then
            exit 1
        fi

        # Secure password input
        echo -n "Enter MySQL root password: "
        read -s ROOT_PASS
        echo

        if [ -z "$ROOT_PASS" ]; then
            print_error "MySQL root password is required"
            exit 1
        fi

        # Test MySQL connection first
        if ! execute_mysql "$ROOT_PASS" -e "SELECT 1;" >/dev/null 2>&1; then
            print_error "Failed to connect to MySQL. Check your password."
            exit 1
        fi

        # Create database and user
        if execute_mysql "$ROOT_PASS" -e "
            CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`;
            CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
            GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
            FLUSH PRIVILEGES;
        " 2>/dev/null; then
            print_status "Database created: $DB_NAME"
            print_status "User: $DB_USER"
            print_status "Password: $DB_PASS"

            # Save credentials securely
            local cred_file="/tmp/db_credentials_${DB_NAME}_$$"
            cat > "$cred_file" << CRED_EOF
Database: $DB_NAME
User: $DB_USER
Password: $DB_PASS
Created: $(date)
CRED_EOF
            chmod 600 "$cred_file"
            print_status "Credentials saved to: $cred_file"
        else
            print_error "Failed to create database or user"
            exit 1
        fi
        ;;
    backup)
        DB_NAME=$2
        if [ -z "$DB_NAME" ]; then
            print_error "Usage: $0 backup db_name"
            exit 1
        fi

        if ! validate_db_name "$DB_NAME"; then
            exit 1
        fi

        sudo mkdir -p "$BACKUP_DIR"

        echo -n "Enter MySQL root password: "
        read -s ROOT_PASS
        echo

        if [ -z "$ROOT_PASS" ]; then
            print_error "MySQL root password is required"
            exit 1
        fi

        # Test connection and database existence
        if ! execute_mysql "$ROOT_PASS" -e "USE \`$DB_NAME\`;" >/dev/null 2>&1; then
            print_error "Database '$DB_NAME' not found or access denied"
            exit 1
        fi

        local backup_file="$BACKUP_DIR/${DB_NAME}_${DATE}.sql.gz"

        print_status "Creating backup of database: $DB_NAME"

        if execute_mysqldump "$ROOT_PASS" --single-transaction --routines --triggers \
            --add-drop-database --databases "$DB_NAME" | gzip > "$backup_file"; then

            sudo chown root:root "$backup_file"
            sudo chmod 600 "$backup_file"
            print_status "Backup created: $backup_file"
            print_status "Backup size: $(du -h "$backup_file" | cut -f1)"
        else
            print_error "Failed to create backup"
            rm -f "$backup_file"
            exit 1
        fi
        ;;
    restore)
        BACKUP_FILE=$2
        if [ -z "$BACKUP_FILE" ] || [ ! -f "$BACKUP_FILE" ]; then
            print_error "Usage: $0 restore backup_file.sql.gz"
            print_error "Backup file must exist and be accessible"
            exit 1
        fi

        # Extract database name from filename
        DB_NAME=$(basename "$BACKUP_FILE" | sed 's/_[0-9]*_[0-9]*.sql.gz$//')

        if ! validate_db_name "$DB_NAME"; then
            print_error "Cannot determine valid database name from filename"
            exit 1
        fi

        echo -n "Enter MySQL root password: "
        read -s ROOT_PASS
        echo

        if [ -z "$ROOT_PASS" ]; then
            print_error "MySQL root password is required"
            exit 1
        fi

        # Test MySQL connection
        if ! execute_mysql "$ROOT_PASS" -e "SELECT 1;" >/dev/null 2>&1; then
            print_error "Failed to connect to MySQL. Check your password."
            exit 1
        fi

        print_warning "This will REPLACE the existing database '$DB_NAME' if it exists"
        read -p "Type 'RESTORE' to confirm: " confirm

        if [ "$confirm" != "RESTORE" ]; then
            print_status "Restore cancelled"
            exit 0
        fi

        print_status "Restoring database: $DB_NAME"

        # Create a backup of existing database if it exists
        if execute_mysql "$ROOT_PASS" -e "USE \`$DB_NAME\`;" >/dev/null 2>&1; then
            local safety_backup="$BACKUP_DIR/${DB_NAME}_before_restore_${DATE}.sql.gz"
            print_status "Creating safety backup of existing database..."
            execute_mysqldump "$ROOT_PASS" --single-transaction --routines --triggers \
                --add-drop-database --databases "$DB_NAME" | gzip > "$safety_backup" 2>/dev/null || true
        fi

        # Restore database
        if [ "${BACKUP_FILE##*.}" = "gz" ]; then
            if zcat "$BACKUP_FILE" | execute_mysql "$ROOT_PASS" 2>/dev/null; then
                print_status "Database $DB_NAME restored from $BACKUP_FILE"
            else
                print_error "Failed to restore database"
                exit 1
            fi
        else
            if execute_mysql "$ROOT_PASS" < "$BACKUP_FILE" 2>/dev/null; then
                print_status "Database $DB_NAME restored from $BACKUP_FILE"
            else
                print_error "Failed to restore database"
                exit 1
            fi
        fi
        ;;
    list)
        echo -n "Enter MySQL root password: "
        read -s ROOT_PASS
        echo

        if [ -z "$ROOT_PASS" ]; then
            print_error "MySQL root password is required"
            exit 1
        fi

        # First check if we can connect and get databases
        if ! execute_mysql "$ROOT_PASS" -e "SELECT 1;" >/dev/null 2>&1; then
            print_error "Failed to connect to MySQL. Check your password."
            exit 1
        fi

        print_status "Databases:"

        # Show databases excluding system ones
        local user_databases=$(execute_mysql "$ROOT_PASS" -e "SHOW DATABASES;" 2>/dev/null | \
            grep -v -E '^(Database|information_schema|mysql|performance_schema|sys)$')

        if [ -n "$user_databases" ]; then
            echo "$user_databases"
            echo ""
            print_status "Database sizes:"
            execute_mysql "$ROOT_PASS" -e "
                SELECT
                    table_schema AS 'Database',
                    ROUND(SUM(data_length + index_length) / 1024 / 1024, 2) AS 'Size (MB)'
                FROM information_schema.tables
                WHERE table_schema NOT IN ('information_schema','mysql','performance_schema','sys')
                GROUP BY table_schema
                ORDER BY SUM(data_length + index_length) DESC;
            " 2>/dev/null || true
        else
            print_warning "No user databases found"
        fi
        ;;
    cleanup)
        local days=${2:-30}
        if [[ ! "$days" =~ ^[0-9]+$ ]] || [ "$days" -lt 1 ]; then
            print_error "Invalid days parameter. Must be a positive number."
            exit 1
        fi

        print_status "Cleaning up backup files older than $days days..."

        if [ -d "$BACKUP_DIR" ]; then
            local count=$(find "$BACKUP_DIR" -name "*.sql.gz" -mtime +$days -type f | wc -l)
            if [ "$count" -gt 0 ]; then
                print_status "Found $count old backup files"
                find "$BACKUP_DIR" -name "*.sql.gz" -mtime +$days -type f -delete
                print_status "Cleanup completed"
            else
                print_status "No old backup files found"
            fi
        else
            print_warning "Backup directory $BACKUP_DIR does not exist"
        fi
        ;;
    *)
        echo "Database Management Script"
        echo "Usage: $0 [action] [options]"
        echo ""
        echo "Actions:"
        echo "  create <db_name> [user] [password]  - Create database and user"
        echo "  backup <db_name>                    - Backup database"
        echo "  restore <backup_file>               - Restore database"
        echo "  list                                - List databases with sizes"
        echo "  cleanup [days]                      - Remove backup files older than N days (default: 30)"
        echo ""
        echo "Examples:"
        echo "  $0 create mysite_db"
        echo "  $0 backup mysite_db"
        echo "  $0 restore /var/backups/mysql/mysite_db_20240101_120000.sql.gz"
        echo "  $0 cleanup 7"
        ;;
esac