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
DEFAULT_PHP_VERSION="8.3"

if [ $# -lt 3 ]; then
    print_error "Usage: $0 domain.com git_repo_url branch [--with-database] [--php-version=8.3] [--with-queue] [--with-scheduler]"
    exit 1
fi

DOMAIN=$1
REPO_URL=$2
BRANCH=$3
CREATE_DB=""
PHP_VERSION="$DEFAULT_PHP_VERSION"
SETUP_QUEUE=""
SETUP_SCHEDULER=""

# Parse additional arguments
for arg in "${@:4}"; do
    case $arg in
        --with-database) CREATE_DB="yes" ;;
        --php-version=*) PHP_VERSION="${arg#*=}" ;;
        --with-queue) SETUP_QUEUE="yes" ;;
        --with-scheduler) SETUP_SCHEDULER="yes" ;;
    esac
done

print_status "Deploying $DOMAIN from $REPO_URL ($BRANCH branch) with PHP $PHP_VERSION..."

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

# Create database if requested
if [ "$CREATE_DB" = "yes" ]; then
    DB_NAME=$(echo $DOMAIN | sed 's/\./_/g' | sed 's/-/_/g')
    DB_USER="${DB_NAME}_user"
    DB_PASS=$(openssl rand -base64 32)

    read -s -p "Enter MySQL root password: " MYSQL_ROOT_PASSWORD
    echo

    mysql -u root -p$MYSQL_ROOT_PASSWORD -e "
        CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`;
        CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
        GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'localhost';
        FLUSH PRIVILEGES;
    "

    print_status "Database created: $DB_NAME"
    mkdir -p "$WEB_ROOT/$DOMAIN"
    echo "Database: $DB_NAME" > "$WEB_ROOT/$DOMAIN/database_credentials.txt"
    echo "Username: $DB_USER" >> "$WEB_ROOT/$DOMAIN/database_credentials.txt"
    echo "Password: $DB_PASS" >> "$WEB_ROOT/$DOMAIN/database_credentials.txt"
    chmod 600 "$WEB_ROOT/$DOMAIN/database_credentials.txt"
fi

# Create site directory and clone
sudo mkdir -p "$WEB_ROOT/$DOMAIN"
sudo chown $USER:$USER "$WEB_ROOT/$DOMAIN"
git clone -b $BRANCH $REPO_URL "$WEB_ROOT/$DOMAIN"

# Set permissions
sudo chown -R $USER:www-data "$WEB_ROOT/$DOMAIN"
sudo chmod -R 755 "$WEB_ROOT/$DOMAIN"
sudo chmod -R 775 "$WEB_ROOT/$DOMAIN/storage" "$WEB_ROOT/$DOMAIN/bootstrap/cache"

# Install dependencies using specific PHP version
cd "$WEB_ROOT/$DOMAIN"
composer install --no-dev --optimize-autoloader

# Setup Laravel
if [ ! -f ".env" ]; then
    cp .env.example .env
    php$PHP_VERSION artisan key:generate
fi

# Auto-configure database in .env if created
if [ "$CREATE_DB" = "yes" ]; then
    sed -i "s/DB_DATABASE=.*/DB_DATABASE=$DB_NAME/" .env
    sed -i "s/DB_USERNAME=.*/DB_USERNAME=$DB_USER/" .env
    sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=$DB_PASS/" .env
    php$PHP_VERSION artisan migrate --force
fi

php$PHP_VERSION artisan config:cache
php$PHP_VERSION artisan route:cache
php$PHP_VERSION artisan view:cache

# Create Nginx configuration with specific PHP version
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

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location ~ \.php$ {
        fastcgi_pass unix:/var/run/php/php$PHP_VERSION-fpm.sock;
        fastcgi_param SCRIPT_FILENAME \$realpath_root\$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_hide_header X-Powered-By;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }

    location ~* \.(jpg|jpeg|png|gif|ico|css|js|woff|woff2)$ {
        expires 1M;
        add_header Cache-Control "public, immutable";
    }
}
NGINX_EOF

# Enable site
sudo ln -sf "$NGINX_SITES/$DOMAIN" "$NGINX_ENABLED/$DOMAIN"
sudo nginx -t && sudo systemctl reload nginx

# Install SSL
if command -v certbot &> /dev/null; then
    print_status "Installing SSL certificate..."
    sudo certbot --nginx -d $DOMAIN -d www.$DOMAIN --non-interactive --agree-tos --email admin@$DOMAIN
fi

# Setup queue workers if requested
if [ "$SETUP_QUEUE" = "yes" ]; then
    print_status "Setting up queue workers..."
    if [ -f "/usr/local/bin/daemon-manage.sh" ]; then
        /usr/local/bin/daemon-manage.sh queue $DOMAIN default 3 90 256 $PHP_VERSION
    fi
fi

# Setup scheduler if requested
if [ "$SETUP_SCHEDULER" = "yes" ]; then
    print_status "Setting up task scheduler..."
    if [ -f "/usr/local/bin/daemon-manage.sh" ]; then
        /usr/local/bin/daemon-manage.sh scheduler $DOMAIN $PHP_VERSION
    fi
fi

print_status "✅ Enhanced deployment completed successfully!"
print_status "🌐 Site URL: https://$DOMAIN"
print_status "🐘 PHP Version: $PHP_VERSION"

if [ "$CREATE_DB" = "yes" ]; then
    print_status "🗄️  Database: $DB_NAME (credentials saved)"
fi