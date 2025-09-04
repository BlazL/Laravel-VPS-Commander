#!/bin/bash
# Laravel Site Generator - Create new Laravel projects
# Save as: laravel-create.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

WEB_ROOT="/var/www"
NGINX_SITES="/etc/nginx/sites-available"
NGINX_ENABLED="/etc/nginx/sites-enabled"

if [ $# -lt 1 ]; then
    print_error "Usage: $0 domain.com [php-version] [--with-auth] [--with-breeze] [--with-jetstream]"
    exit 1
fi

DOMAIN=$1
PHP_VERSION=${2:-"8.3"}
WITH_AUTH=""
WITH_BREEZE=""
WITH_JETSTREAM=""

# Parse arguments
for arg in "${@:3}"; do
    case $arg in
        --with-auth) WITH_AUTH="yes" ;;
        --with-breeze) WITH_BREEZE="yes" ;;
        --with-jetstream) WITH_JETSTREAM="yes" ;;
    esac
done

print_status "Creating new Laravel project: $DOMAIN with PHP $PHP_VERSION"

# Check if PHP version is available
if ! command -v php$PHP_VERSION &> /dev/null; then
    print_error "PHP $PHP_VERSION not found. Install it first: php install $PHP_VERSION"
    exit 1
fi

# Create Laravel project
cd /tmp
composer create-project laravel/laravel $DOMAIN
sudo mv $DOMAIN $WEB_ROOT/
cd $WEB_ROOT/$DOMAIN

# Set permissions
sudo chown -R $USER:www-data $WEB_ROOT/$DOMAIN
sudo chmod -R 755 $WEB_ROOT/$DOMAIN
sudo chmod -R 775 storage bootstrap/cache

# Generate application key
php$PHP_VERSION artisan key:generate

# Install additional packages
if [ "$WITH_BREEZE" = "yes" ]; then
    print_status "Installing Laravel Breeze..."
    composer require laravel/breeze --dev
    php$PHP_VERSION artisan breeze:install blade
    if command -v npm &> /dev/null; then
        npm install && npm run build
    fi
elif [ "$WITH_JETSTREAM" = "yes" ]; then
    print_status "Installing Laravel Jetstream..."
    composer require laravel/jetstream
    php$PHP_VERSION artisan jetstream:install livewire
    if command -v npm &> /dev/null; then
        npm install && npm run build
    fi
elif [ "$WITH_AUTH" = "yes" ]; then
    print_status "Installing Laravel UI with Auth..."
    composer require laravel/ui
    php$PHP_VERSION artisan ui bootstrap --auth
    if command -v npm &> /dev/null; then
        npm install && npm run build
    fi
fi

# Create database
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

# Configure .env
sed -i "s/DB_DATABASE=.*/DB_DATABASE=$DB_NAME/" .env
sed -i "s/DB_USERNAME=.*/DB_USERNAME=$DB_USER/" .env
sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=$DB_PASS/" .env

# Run migrations
php$PHP_VERSION artisan migrate

# Create Nginx configuration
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
    sudo certbot --nginx -d $DOMAIN -d www.$DOMAIN --non-interactive --agree-tos --email admin@$DOMAIN
fi

# Save credentials
echo "Database: $DB_NAME" > database_credentials.txt
echo "Username: $DB_USER" >> database_credentials.txt
echo "Password: $DB_PASS" >> database_credentials.txt
chmod 600 database_credentials.txt

print_status "✅ Laravel project created successfully!"
print_status "🌐 URL: https://$DOMAIN"
print_status "🗄️ Database: $DB_NAME"
print_status "📁 Path: $WEB_ROOT/$DOMAIN"