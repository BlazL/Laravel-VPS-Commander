#!/bin/bash

# Complete VPS Management System - Master Installer
# This script installs ALL management tools at once
# Save as: install.sh

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }
print_header() {
    echo -e "${BLUE}============================================${NC}"
    echo -e "${BLUE} Complete VPS Management Installation${NC}"
    echo -e "${BLUE}============================================${NC}"
}

# Check if running as root
if [[ $EUID -eq 0 ]]; then
    print_error "This script should not be run as root"
    exit 1
fi

# Validate email address format
validate_email() {
    local email=$1
    if [[ "$email" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; then
        return 0
    else
        return 1
    fi
}

print_header

# Get email address with validation
EMAIL_ADDRESS=${1:-""}
while [ -z "$EMAIL_ADDRESS" ] || ! validate_email "$EMAIL_ADDRESS"; do
    if [ -n "$EMAIL_ADDRESS" ]; then
        print_error "Invalid email format: $EMAIL_ADDRESS"
    fi
    read -p "Enter your email address for notifications: " EMAIL_ADDRESS
    if [ -z "$EMAIL_ADDRESS" ]; then
        print_warning "Email is required for notifications"
    fi
done

SCRIPTS_DIR="/usr/local/bin"

print_status "Installing complete VPS management system..."
print_status "Email for notifications: $EMAIL_ADDRESS"

# Check if sudo is available
if ! command -v sudo >/dev/null 2>&1; then
    print_error "sudo is required but not installed"
    exit 1
fi

# Test sudo access
if ! sudo -v >/dev/null 2>&1; then
    print_error "sudo access required. Please run 'sudo -v' first"
    exit 1
fi

# Install required packages
print_status "Installing required system packages..."
sudo apt update
if ! sudo apt install -y bc mailutils supervisor curl wget git unzip; then
    print_error "Failed to install required packages"
    exit 1
fi

# Create required directories
print_status "Creating directory structure..."
sudo mkdir -p /etc/vps-scripts
sudo mkdir -p /var/backups/sites
sudo mkdir -p /var/backups/mysql
sudo mkdir -p /var/log/vps-scripts

# Set proper permissions
sudo chmod 755 /etc/vps-scripts
sudo chmod 755 /var/backups/sites
sudo chmod 755 /var/backups/mysql

print_status "Setting up email configuration..."

# Configure environment variable for scripts
if [ -d "/etc/environment.d" ]; then
    sudo tee /etc/environment.d/vps-scripts.conf >/dev/null << ENV_EOF
ADMIN_EMAIL="$EMAIL_ADDRESS"
ENV_EOF
else
    # Fallback for systems without environment.d
    echo "export ADMIN_EMAIL=\"$EMAIL_ADDRESS\"" | sudo tee -a /etc/environment >/dev/null
fi

# Test mail configuration
print_status "Testing mail configuration..."
if command -v mail >/dev/null 2>&1; then
    echo "VPS Management System installed successfully" | mail -s "Test Email - $(hostname)" "$EMAIL_ADDRESS" 2>/dev/null || {
        print_warning "Mail system not properly configured. Install postfix: sudo apt install postfix"
    }
else
    print_warning "Mail command not available. Email notifications will be disabled."
fi

# Core Management Scripts list
scripts=(
    "laravel-deploy.sh"
    "php-version.sh"
    "daemon-manage.sh"
    "db-manage.sh"
    "site-manage.sh"
    "laravel-create.sh"
    "server-status.sh"
    "ssl-manage.sh"
    "backup-manage.sh"
    "backup-recovery.sh"
)

# Monitoring Scripts list
monitoring_scripts=(
    "resource-monitor.sh"
    "security-report.sh"
    "mysql-tune.sh"
    "redis-monitor.sh"
    "laravel-monitor.sh"
)

print_status "Creating script placeholders..."

# Create placeholder scripts that show they need to be installed
for script in "${scripts[@]}" "${monitoring_scripts[@]}"; do
    if [ ! -f "$SCRIPTS_DIR/$script" ]; then
        sudo tee "$SCRIPTS_DIR/$script" >/dev/null << PLACEHOLDER_EOF
#!/bin/bash
echo "Script $script is not yet installed."
echo "Please copy the actual script content to $SCRIPTS_DIR/$script"
echo "and run: sudo chmod +x $SCRIPTS_DIR/$script"
exit 1
PLACEHOLDER_EOF
        sudo chmod +x "$SCRIPTS_DIR/$script"
    fi
done

# Create command aliases
print_status "Creating command aliases..."
sudo ln -sf "$SCRIPTS_DIR/laravel-deploy.sh" "$SCRIPTS_DIR/deploy" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/php-version.sh" "$SCRIPTS_DIR/php" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/daemon-manage.sh" "$SCRIPTS_DIR/daemon" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/db-manage.sh" "$SCRIPTS_DIR/db" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/site-manage.sh" "$SCRIPTS_DIR/sites" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/laravel-create.sh" "$SCRIPTS_DIR/laravel-new" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/server-status.sh" "$SCRIPTS_DIR/status" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/ssl-manage.sh" "$SCRIPTS_DIR/ssl" 2>/dev/null || true
sudo ln -sf "$SCRIPTS_DIR/backup-manage.sh" "$SCRIPTS_DIR/backup" 2>/dev/null || true

# Add bash aliases with validation
print_status "Adding comprehensive bash aliases..."
ALIAS_FILE="/home/$USER/.bash_aliases"

# Backup existing aliases
if [ -f "$ALIAS_FILE" ]; then
    cp "$ALIAS_FILE" "$ALIAS_FILE.backup.$(date +%s)" 2>/dev/null || true
fi

cat >> "$ALIAS_FILE" << 'ALIAS_EOF'
# ===== VPS Management Aliases =====

# Core Deployment
alias deploy='sudo /usr/local/bin/deploy'
alias laravel-new='sudo /usr/local/bin/laravel-new'

# PHP Management
alias php='sudo /usr/local/bin/php'
alias php-list='sudo /usr/local/bin/php list'

# Daemon Management
alias daemon='sudo /usr/local/bin/daemon'
alias daemon-list='sudo /usr/local/bin/daemon list'

# Site Management
alias sites='sudo /usr/local/bin/sites'
alias sites-list='sudo /usr/local/bin/sites list'

# Database Management
alias db='sudo /usr/local/bin/db'
alias db-list='sudo /usr/local/bin/db list'

# SSL Management
alias ssl='sudo /usr/local/bin/ssl'

# Backup Management
alias backup='sudo /usr/local/bin/backup'

# Monitoring & Status
alias status='sudo /usr/local/bin/status'

# Supervisor shortcuts
alias supervisor-status='sudo supervisorctl status'
alias supervisor-reload='sudo supervisorctl reread && sudo supervisorctl update'

# Service management
alias restart-web='sudo systemctl restart nginx php8.3-fpm'
alias restart-all='sudo systemctl restart nginx php8.3-fpm mysql redis-server supervisor'

# Log monitoring
alias log-nginx='sudo tail -f /var/log/nginx/error.log'
alias log-php='sudo tail -f /var/log/php8.3-fpm.log'

# System monitoring
alias mem='free -h'
alias disk='df -h'
alias processes='ps aux --sort=-%mem | head -10'
ALIAS_EOF

# Set up basic monitoring cron jobs
print_status "Setting up basic monitoring cron jobs..."

# Create cron job file
CRON_FILE="/tmp/vps-scripts-cron"
cat > "$CRON_FILE" << CRON_EOF
# VPS Management System Cron Jobs
# Resource monitoring every 5 minutes
*/5 * * * * /usr/local/bin/resource-monitor.sh >/dev/null 2>&1

# Daily security report at 6 AM
0 6 * * * /usr/local/bin/security-report.sh >/dev/null 2>&1

# SSL renewal check daily at 3 AM
0 3 * * * /usr/local/bin/ssl-manage.sh renew >/dev/null 2>&1
CRON_EOF

# Install cron jobs
if crontab -l >/dev/null 2>&1; then
    # Merge with existing crontab
    (crontab -l 2>/dev/null; cat "$CRON_FILE") | crontab -
else
    # Create new crontab
    crontab "$CRON_FILE"
fi

rm -f "$CRON_FILE"

print_status ""
print_status "✅ Master installer framework completed!"
print_status ""
print_status "🔥 Next Steps:"
print_status "1. Copy individual script files to $SCRIPTS_DIR/"
print_status "2. Make them executable: sudo chmod +x $SCRIPTS_DIR/*.sh"
print_status "3. Restart your shell: source ~/.bash_aliases"
print_status "4. Test: status"
print_status ""
print_status "📧 Email notifications configured for: $EMAIL_ADDRESS"

echo ""
echo "🎯 IMPORTANT: This master installer sets up the framework."
echo "📁 You now need to copy the individual script files:"
echo ""
echo "   Required scripts to copy to $SCRIPTS_DIR/:"
for script in "${scripts[@]}" "${monitoring_scripts[@]}"; do
    echo "   - $script"
done
echo ""
echo "📋 All files are provided as separate artifacts for download!"

# Create installation verification script
sudo tee "$SCRIPTS_DIR/verify-installation.sh" >/dev/null << VERIFY_EOF
#!/bin/bash
echo "=== VPS Management System Installation Verification ==="
echo ""

missing_scripts=()
for script in laravel-deploy.sh php-version.sh daemon-manage.sh db-manage.sh site-manage.sh laravel-create.sh server-status.sh ssl-manage.sh backup-manage.sh backup-recovery.sh resource-monitor.sh security-report.sh mysql-tune.sh redis-monitor.sh laravel-monitor.sh; do
    if [ ! -f "$SCRIPTS_DIR/\$script" ] || grep -q "is not yet installed" "$SCRIPTS_DIR/\$script" 2>/dev/null; then
        missing_scripts+=("\$script")
    fi
done

if [ \${#missing_scripts[@]} -eq 0 ]; then
    echo "✅ All scripts are properly installed!"
else
    echo "❌ Missing or placeholder scripts:"
    for script in "\${missing_scripts[@]}"; do
        echo "   - \$script"
    done
fi

echo ""
echo "Email configured: \${ADMIN_EMAIL:-Not set}"
echo "Cron jobs: \$(crontab -l 2>/dev/null | grep -c "/usr/local/bin" || echo "0") installed"
VERIFY_EOF

sudo chmod +x "$SCRIPTS_DIR/verify-installation.sh"

print_status ""
print_status "🔍 Run 'sudo /usr/local/bin/verify-installation.sh' to check installation status"