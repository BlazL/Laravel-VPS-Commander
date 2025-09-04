#!/bin/bash
# SSL Management Script
# Save as: ssl-manage.sh

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }

case ${1:-help} in
    install)
        if [ -z "$2" ]; then
            print_error "Usage: ssl-manage.sh install domain.com"
            exit 1
        fi

        DOMAIN=$2
        print_status "Installing SSL certificate for $DOMAIN..."

        if command -v certbot &> /dev/null; then
            sudo certbot --nginx -d $DOMAIN -d www.$DOMAIN --non-interactive --agree-tos --email admin@$DOMAIN
            print_status "SSL certificate installed successfully!"
        else
            print_error "Certbot not found. Install it first: sudo apt install certbot python3-certbot-nginx"
        fi
        ;;
    renew)
        print_status "Renewing SSL certificates..."
        if command -v certbot &> /dev/null; then
            sudo certbot renew --quiet --deploy-hook "systemctl reload nginx"
            print_status "SSL certificates renewed"
        else
            print_error "Certbot not found"
        fi
        ;;
    list)
        print_status "SSL certificates:"
        if command -v certbot &> /dev/null; then
            sudo certbot certificates
        else
            print_error "Certbot not found"
        fi
        ;;
    check)
        if [ -z "$2" ]; then
            print_error "Usage: ssl-manage.sh check domain.com"
            exit 1
        fi

        DOMAIN=$2
        print_status "Checking SSL certificate for $DOMAIN..."

        if command -v openssl &> /dev/null; then
            echo | openssl s_client -servername $DOMAIN -connect $DOMAIN:443 2>/dev/null | openssl x509 -noout -dates
        else
            print_error "OpenSSL not found"
        fi
        ;;
    *)
        echo "SSL Management Script"
        echo "Usage: ssl-manage.sh [command] [options]"
        echo ""
        echo "Commands:"
        echo "  install <domain>    - Install SSL certificate for domain"
        echo "  renew               - Renew all SSL certificates"
        echo "  list                - List all SSL certificates"
        echo "  check <domain>      - Check SSL certificate expiry"
        ;;
esac