#!/bin/bash
# Laravel Deployment Script with PHP Version Support
# Save as: laravel-deploy.sh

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

# Detect default PHP version from system
get_default_php_version() {
    # Try to get PHP version from the main php binary
    if command -v php >/dev/null 2>&1; then
        php -r "echo PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;" 2>/dev/null
    else
        # Fallback: find the latest installed PHP-FPM
        local latest_php=$(ls /etc/php/ 2>/dev/null | grep -E '^[0-9]+\.[0-9]+$' | sort -V | tail -1)
        if [ -n "$latest_php" ]; then
            echo "$latest_php"
        else
            echo "8.3"  # Final fallback
        fi
    fi
}

DEFAULT_PHP_VERSION=$(get_default_php_version)

# Input validation
validate_domain() {
    local domain=$1
    if [[ ! "$domain" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{1,61}[a-zA-Z0-9]\.[a-zA-Z]{2,}$ ]]; then
        print_error "Invalid domain format: $domain"
        return 1
    fi
}

validate_git_url() {
    local url=$1
    if [[ ! "$url" =~ ^https?:// ]] && [[ ! "$url" =~ ^git@ ]]; then
        print_error "Invalid Git URL format: $url"
        return 1
    fi
}

# Secure MySQL execution
execute_mysql() {
    local password=$1
    shift
    local mysql_config="/tmp/.mysql_config_$$"

    cat > "$mysql_config" << MYSQL_CONFIG_EOF
[client]
user=root
password=$password
MYSQL_CONFIG_EOF

    chmod 600 "$mysql_config"
    mysql --defaults-file="$mysql_config" "$@"
    local exit_code=$?
    rm -f "$mysql_config"
    return $exit_code
}

if [ $# -lt 3 ]; then
    print_error "Usage: $0 domain.com git_repo_url branch [--with-database] [--php-version=X.Y] [--with-queue] [--with-scheduler] [--force]"
    exit 1
fi

DOMAIN=$1
REPO_URL=$2
BRANCH=$3
CREATE_DB=""
PHP_VERSION="$DEFAULT_PHP_VERSION"
SETUP_QUEUE=""
SETUP_SCHEDULER=""
FORCE_DEPLOY=""

# Input validation
if ! validate_domain "$DOMAIN"; then
    exit 1
fi

if ! validate_git_url "$REPO_URL"; then
    exit 1
fi

# Parse additional arguments
for arg in "${@:4}"; do
    case $arg in
        --with-database) CREATE_DB="yes" ;;
        --php-version=*) PHP_VERSION="${arg#*=}" ;;
        --with-queue) SETUP_QUEUE="yes" ;;
        --with-scheduler) SETUP_SCHEDULER="yes" ;;
        --force) FORCE_DEPLOY="yes" ;;
    esac
done

print_status "Deploying $DOMAIN from $REPO_URL ($BRANCH branch) with PHP $PHP_VERSION..."

# Validate PHP version format
if [[ ! "$PHP_VERSION" =~ ^[0-9]+\.[0-9]+$ ]]; then
    print_error "Invalid PHP version format: $PHP_VERSION (use format like 8.3)"
    exit 1
fi

# Verify PHP version is installed
if ! command -v php$PHP_VERSION &> /dev/null; then
    print_warning "PHP $PHP_VERSION not found. Installing..."
    if [ -f "/usr/local/bin/php-version.sh" ]; then
        /usr/local/bin/php-version.sh install $PHP_VERSION
    else
        print_error "php-version.sh not found. Install PHP $PHP_VERSION manually first."
        exit 1
    fi
fi

# Check if site directory exists
if [ -d "$WEB_ROOT/$DOMAIN" ]; then
    if [ "$FORCE_DEPLOY" != "yes" ]; then
        print_warning "Directory $WEB_ROOT/$DOMAIN already exists!"
        read -p "Do you want to remove it and continue? (y/N): " confirm
        if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
            print_status "Deployment cancelled"
            exit 0
        fi
    fi

    print_status "Removing existing directory..."
    sudo rm -rf "$WEB_ROOT/$DOMAIN"
fi

# Create database if requested
if [ "$CREATE_DB" = "yes" ]; then
    DB_NAME=$(echo $DOMAIN | sed 's/\./_/g' | sed 's/-/_/g')
    DB_USER="${DB_NAME}_user"
    DB_PASS=$(openssl rand -base64 32)

    echo -n "Enter MySQL root password: "
    read -s MYSQL_ROOT_PASSWORD
    echo

    if [ -z "$MYSQL_ROOT_PASSWORD" ]; then
        print_error "MySQL root password is required"
        exit 1
    fi

    # Test MySQL connection
    if ! execute_mysql "$MYSQL_ROOT_PASSWORD" -e "SELECT 1;" >/dev/null 2>&1; then
        print_error "Failed to connect to MySQL. Check your password."
        exit 1
    fi

    if execute_mysql "$MYSQL_ROOT_PASSWORD" -e "
        CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`;
        CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
        GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
        FLUSH PRIVILEGES;
    " 2>/dev/null; then
        print_status "Database created: $DB_NAME"
    else
        print_error "Failed to create database"
        exit 1
    fi
fi

# Create site directory and clone
sudo mkdir -p "$WEB_ROOT/$DOMAIN"
sudo chown $USER:$USER "$WEB_ROOT/$DOMAIN"

print_status "Cloning repository..."
if ! git clone -b $BRANCH $REPO_URL "$WEB_ROOT/$DOMAIN"; then
    print_error "Failed to clone repository"
    sudo rm -rf "$WEB_ROOT/$DOMAIN"
    exit 1
fi

# Set permissions
sudo chown -R $USER:www-data "$WEB_ROOT/$DOMAIN"
sudo chmod -R 755 "$WEB_ROOT/$DOMAIN"

# Create Laravel directories if they don't exist
sudo mkdir -p "$WEB_ROOT/$DOMAIN/storage/logs"
sudo mkdir -p "$WEB_ROOT/$DOMAIN/storage/framework/cache"
sudo mkdir -p "$WEB_ROOT/$DOMAIN/storage/framework/sessions"
sudo mkdir -p "$WEB_ROOT/$DOMAIN/storage/framework/views"
sudo mkdir -p "$WEB_ROOT/$DOMAIN/bootstrap/cache"

sudo chmod -R 775 "$WEB_ROOT/$DOMAIN/storage" "$WEB_ROOT/$DOMAIN/bootstrap/cache"

# Install dependencies using specific PHP version
cd "$WEB_ROOT/$DOMAIN"

print_status "Installing Composer dependencies..."
# Try different approaches to run composer with specific PHP version
if curl -sS https://getcomposer.org/installer | php$PHP_VERSION; then
    # Use locally downloaded composer with specific PHP
    if ! php$PHP_VERSION composer.phar install --no-dev --optimize-autoloader --no-interaction; then
        print_error "Failed to install Composer dependencies"
        exit 1
    fi
    rm composer.phar
elif command -v "composer$PHP_VERSION" >/dev/null 2>&1; then
    if ! composer$PHP_VERSION install --no-dev --optimize-autoloader --no-interaction; then
        print_error "Failed to install Composer dependencies"
        exit 1
    fi
else
    # Download composer specifically for this deployment
    print_status "Downloading Composer..."
    if curl -sS https://getcomposer.org/installer | php$PHP_VERSION; then
        php$PHP_VERSION composer.phar install --no-dev --optimize-autoloader --no-interaction
        rm composer.phar
    else
        print_error "Failed to download and run Composer"
        exit 1
    fi
fi

# Verify vendor directory exists
if [ ! -d "vendor" ] || [ ! -f "vendor/autoload.php" ]; then
    print_error "Composer dependencies not properly installed - vendor/autoload.php missing"
    exit 1
fi

# Setup Laravel
if [ ! -f ".env" ]; then
    if [ -f ".env.example" ]; then
        cp .env.example .env
    else
        print_warning ".env.example not found, creating basic .env file"
        cat > .env << ENV_EOF
APP_NAME=Laravel
APP_ENV=production
APP_KEY=
APP_DEBUG=false
APP_URL=https://$DOMAIN

LOG_CHANNEL=stack
LOG_DEPRECATIONS_CHANNEL=null
LOG_LEVEL=error

DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=
DB_USERNAME=
DB_PASSWORD=

BROADCAST_DRIVER=log
CACHE_DRIVER=file
FILESYSTEM_DRIVER=local
QUEUE_CONNECTION=sync
SESSION_DRIVER=file
SESSION_LIFETIME=120
ENV_EOF
    fi

    print_status "Generating application key..."
    php$PHP_VERSION artisan key:generate
fi

# Auto-configure database in .env if created
if [ "$CREATE_DB" = "yes" ]; then
    sed -i "s|DB_DATABASE=.*|DB_DATABASE=$DB_NAME|" .env
    sed -i "s|DB_USERNAME=.*|DB_USERNAME=$DB_USER|" .env
    sed -i "s|DB_PASSWORD=.*|DB_PASSWORD=$DB_PASS|" .env

    # Save credentials
    cat > database_credentials.txt << CRED_EOF
Database: $DB_NAME
Username: $DB_USER
Password: $DB_PASS
Created: $(date)
CRED_EOF
    chmod 600 database_credentials.txt

    print_status "Running database migrations..."
    php$PHP_VERSION artisan migrate --force
fi

# Cache optimization
print_status "Optimizing Laravel caches..."
php$PHP_VERSION artisan config:cache
php$PHP_VERSION artisan route:cache
php$PHP_VERSION artisan view:cache

# Create Nginx configuration with specific PHP version
print_status "Creating Nginx configuration..."
sudo tee "$NGINX_SITES/$DOMAIN" > /dev/null <<NGINX_EOF
server {
    listen 80;
    server_name $DOMAIN www.$DOMAIN;
    root $WEB_ROOT/$DOMAIN/public;

    index index.php;

    # Security headers
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-XSS-Protection "1; mode=block" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "no-referrer-when-downgrade" always;
    add_header Content-Security-Policy "default-src 'self' http: https: data: blob: 'unsafe-inline'" always;

    # Laravel routes
    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    # PHP processing
    location ~ \.php$ {
        fastcgi_pass unix:/var/run/php/php$PHP_VERSION-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_hide_header X-Powered-By;
        fastcgi_buffer_size 128k;
        fastcgi_buffers 4 256k;
        fastcgi_busy_buffers_size 256k;
    }

    # Deny access to hidden files
    location ~ /\.(?!well-known).* {
        deny all;
    }

    # Static assets caching
    location ~* \.(jpg|jpeg|png|gif|ico|css|js|woff|woff2|ttf|svg)$ {
        expires 1M;
        add_header Cache-Control "public, immutable";
        access_log off;
    }

    # Security restrictions
    location ~ /(\.ht|\.git|\.env|storage|tests|database|config|resources) {
        deny all;
    }
}
NGINX_EOF

# Enable site
print_status "Enabling Nginx site..."
sudo ln -sf "$NGINX_SITES/$DOMAIN" "$NGINX_ENABLED/$DOMAIN"

if ! sudo nginx -t; then
    print_error "Nginx configuration test failed"
    exit 1
fi

sudo systemctl reload nginx

# Install SSL
if command -v certbot &> /dev/null; then
    print_status "Installing SSL certificate..."
    if sudo certbot --nginx -d $DOMAIN -d www.$DOMAIN --non-interactive --agree-tos --email admin@$DOMAIN; then
        print_status "SSL certificate installed successfully"
    else
        print_warning "SSL certificate installation failed, but site is still accessible via HTTP"
    fi
else
    print_warning "Certbot not found. Install SSL manually later with: ssl install $DOMAIN"
fi

# Setup queue workers if requested
if [ "$SETUP_QUEUE" = "yes" ]; then
    print_status "Setting up queue workers..."
    if [ -f "/usr/local/bin/daemon-manage.sh" ]; then
        /usr/local/bin/daemon-manage.sh queue $DOMAIN default 3 90 256 $PHP_VERSION
    else
        print_warning "daemon-manage.sh not found. Set up queue workers manually."
    fi
fi

# Setup scheduler if requested
if [ "$SETUP_SCHEDULER" = "yes" ]; then
    print_status "Setting up task scheduler..."
    if [ -f "/usr/local/bin/daemon-manage.sh" ]; then
        /usr/local/bin/daemon-manage.sh scheduler $DOMAIN $PHP_VERSION
    else
        print_warning "daemon-manage.sh not found. Set up scheduler manually."
    fi
fi

# Final ownership and permissions
sudo chown -R $USER:www-data "$WEB_ROOT/$DOMAIN"
sudo chown -R www-data:www-data "$WEB_ROOT/$DOMAIN/storage"
sudo chown -R www-data:www-data "$WEB_ROOT/$DOMAIN/bootstrap/cache"

print_status "Deployment completed successfully!"
print_status "Site URL: https://$DOMAIN"
print_status "PHP Version: $PHP_VERSION"

if [ "$CREATE_DB" = "yes" ]; then
    print_status "Database: $DB_NAME (credentials saved in database_credentials.txt)"
fi

echo ""
echo "Next steps:"
echo "1. Review .env configuration: $WEB_ROOT/$DOMAIN/.env"
echo "2. Test the website: https://$DOMAIN"
if [ "$CREATE_DB" = "yes" ]; then
    echo "3. Database credentials saved in: $WEB_ROOT/$DOMAIN/database_credentials.txt"
fi