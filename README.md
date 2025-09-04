# Laravel VPS Commander

> ⚠️ **Note: This project is currently in active development.**  
> Features and scripts may change frequently. Use in production at your own risk.

**Complete VPS Management Suite for Laravel Applications**

A comprehensive collection of bash scripts designed to streamline Laravel application deployment, monitoring, and maintenance on Ubuntu/Debian VPS servers. Built with security, reliability, and ease of use in mind.

## Features

### 🚀 **Deployment & Site Management**
- **One-command Laravel deployment** from Git repositories
- **Multi-PHP version support** (8.1, 8.2, 8.3, 8.4)
- **Automatic SSL certificate installation** with Let's Encrypt
- **Database creation and configuration**
- **Queue workers and scheduler setup**
- **Site creation from scratch** with popular packages (Breeze, Jetstream)

### 🔧 **System Management**
- **Multi-site management** with detailed information
- **Database backup and restore** with compression
- **PHP version switching** per site or globally
- **Nginx configuration management**
- **Supervisor daemon management**

### 📊 **Monitoring & Performance**
- **Real-time resource monitoring** (CPU, Memory, Disk)
- **Automated security reports** with failed login detection
- **Laravel application health checks**
- **MySQL performance tuning**
- **Redis monitoring and management**
- **SSL certificate expiry tracking**

### 💾 **Backup & Recovery**
- **Cloud backup support** (Google Drive, Synology NAS)
- **Encrypted backups** with AES-256
- **Automated retention policies**
- **Full system or selective restoration**
- **Emergency recovery procedures**

### 🛡️ **Security Features**
- **Secure credential handling** (no plaintext passwords)
- **Input validation and sanitization**
- **Timeout protection for network operations**
- **Proper file permissions and cleanup**
- **Connection testing before operations**

## Quick Start

### Prerequisites

- Ubuntu 18.04+ or Debian 10+
- Root or sudo access
- Basic LEMP stack (optional - scripts can help install)

### Installation

```bash
# 1. Clone the repository
git clone https://github.com/BlazL/laravel-vps-commander.git
cd laravel-vps-commander

# 2. Run the master installer
chmod +x install.sh
./install.sh your-email@domain.com

# 3. Copy all scripts to system directory
sudo cp *.sh /usr/local/bin/
sudo chmod +x /usr/local/bin/*.sh

# 4. Verify installation
sudo /usr/local/bin/verify-installation.sh

# 5. Load aliases
source ~/.bash_aliases
```

### First Steps

```bash
# Check system status
status

# Deploy your first Laravel app
deploy your-domain.com https://github.com/user/repo.git main --with-database --php-version=8.4

# Set up backups
backup-manage.sh setup

# Monitor your server
sites list
daemon list
```

## Script Reference

### Core Management

| Script | Command | Description |
|--------|---------|-------------|
| `laravel-deploy.sh` | `deploy` | Deploy Laravel apps from Git |
| `laravel-create.sh` | `laravel-new` | Create new Laravel projects |
| `site-manage.sh` | `sites` | Multi-site management |
| `php-version.sh` | `php` | PHP version management |
| `daemon-manage.sh` | `daemon` | Laravel queue/scheduler daemons |
| `db-manage.sh` | `db` | Database operations |
| `ssl-manage.sh` | `ssl` | SSL certificate management |

### Monitoring & Maintenance

| Script | Purpose | Auto-run |
|--------|---------|----------|
| `server-status.sh` | System overview | Manual |
| `resource-monitor.sh` | Resource alerts | Every 5 min |
| `security-report.sh` | Daily security report | Daily 6 AM |
| `laravel-monitor.sh` | Laravel app health | Manual |
| `mysql-tune.sh` | Database optimization | Manual |
| `redis-monitor.sh` | Redis statistics | Manual |

### Backup & Recovery

| Script | Purpose | Features |
|--------|---------|----------|
| `backup-manage.sh` | Create backups | Cloud storage, encryption |
| `backup-recovery.sh` | Restore backups | Interactive recovery |

## Usage Examples

### Deploy a Laravel Application

```bash
# Basic deployment
deploy mysite.com https://github.com/user/myapp.git main

# Full deployment with database and background workers
deploy mysite.com https://github.com/user/myapp.git main \
  --with-database \
  --php-version=8.3 \
  --with-queue \
  --with-scheduler
```

### Create a New Laravel Project

```bash
# Basic Laravel installation
laravel-new newsite.com

# With authentication scaffolding
laravel-new newsite.com 8.3 --with-breeze

# With Jetstream
laravel-new newsite.com 8.3 --with-jetstream
```

### Manage PHP Versions

```bash
# Install PHP 8.4
php install 8.4

# Switch site to PHP 8.3
php site mysite.com 8.3

# Set global PHP version
php global 8.3
```

### Set Up Background Workers

```bash
# Create queue workers
daemon queue mysite.com default 5 90 256 8.3

# Set up task scheduler
daemon scheduler mysite.com 8.3

# Install Laravel Horizon
daemon horizon mysite.com 8.3

# Create WebSocket server
daemon websocket mysite.com 6001 8.3
```

### Database Management

```bash
# Create database with user
db create myapp_production

# Backup database
db backup myapp_production

# Restore from backup
db restore /var/backups/mysql/myapp_production_20240101_120000.sql.gz

# List all databases
db list
```

### Site Management

```bash
# List all sites
sites list

# Get detailed site information
sites info mysite.com

# Backup specific site
sites backup mysite.com

# Disable/enable site
sites disable mysite.com
sites enable mysite.com
```

### SSL Management

```bash
# Install SSL certificate
ssl install mysite.com

# Renew all certificates
ssl renew

# Check certificate expiry
ssl check mysite.com

# List all certificates
ssl list
```

### Backup Configuration

```bash
# Set up backup destinations
backup-manage.sh setup

# Create full server backup
backup-manage.sh backup full

# Backup specific website
backup-manage.sh backup website mysite.com

# List available backups
backup-manage.sh list

# Test cloud connections
backup-manage.sh test
```

### System Monitoring

```bash
# Check system status
status

# View server performance
sites performance

# Monitor Laravel applications
laravel-monitor.sh

# Check Redis status
redis-monitor.sh

# Tune MySQL performance
mysql-tune.sh tune
```

## Configuration

### Environment Variables

Set in `/etc/environment` or during installation:

```bash
ADMIN_EMAIL="admin@yourdomain.com"
```

### Backup Configuration

Located at `/etc/vps-scripts/backup-config`:

```bash
BACKUP_TYPE="4"  # 1=Local, 2=Synology, 3=Google Drive, 4=Both
RETENTION_DAYS=30
ENCRYPT_BACKUPS=true
```

### Automated Tasks

The installer sets up these cron jobs:

```bash
# Resource monitoring (every 5 minutes)
*/5 * * * * /usr/local/bin/resource-monitor.sh

# Daily security report (6 AM)
0 6 * * * /usr/local/bin/security-report.sh

# SSL renewal check (3 AM daily)
0 3 * * * /usr/local/bin/ssl-manage.sh renew
```

## Directory Structure

```
/usr/local/bin/           # Main scripts
/etc/vps-scripts/         # Configuration files
/var/backups/sites/       # Site backups
/var/backups/mysql/       # Database backups
/var/log/vps-scripts/     # Log files
```

## Requirements

### System Requirements

- **OS**: Ubuntu 18.04+ or Debian 10+
- **Memory**: 1GB RAM minimum (2GB+ recommended)
- **Storage**: 10GB free space for backups
- **Network**: Internet connection for package installation

### Software Dependencies

Automatically installed by the setup script:

- `nginx` - Web server
- `mysql-server` - Database server
- `php8.3-fpm` (and extensions) - PHP runtime
- `redis-server` - Caching and sessions
- `supervisor` - Process management
- `certbot` - SSL certificates
- `git` - Version control
- `composer` - PHP dependency manager

### Optional Dependencies

For backup functionality:

- `sshpass` - Synology NAS access
- `rclone` - Google Drive integration

## Security

### Built-in Security Features

- **No plaintext passwords** stored or transmitted
- **Input validation** prevents injection attacks
- **Secure file permissions** (600) for sensitive data
- **Encrypted backups** using AES-256
- **Connection timeouts** prevent hanging operations
- **Automatic cleanup** of temporary files

### Security Best Practices

1. **Change default passwords** for all services
2. **Enable UFW firewall** and configure appropriate rules
3. **Use SSH keys** instead of password authentication
4. **Regularly update** system packages and scripts
5. **Monitor logs** for unusual activity
6. **Test backups** regularly for integrity

## Troubleshooting

### Common Issues

**Permission Denied Errors**
```bash
# Fix script permissions
sudo chmod +x /usr/local/bin/*.sh

# Fix web directory permissions
sudo chown -R www-data:www-data /var/www/
```

**MySQL Connection Failures**
```bash
# Reset MySQL root password
sudo mysql_secure_installation

# Check MySQL service
sudo systemctl status mysql
```

**Nginx Configuration Errors**
```bash
# Test configuration
sudo nginx -t

# Reload configuration
sudo systemctl reload nginx
```

**Backup Failures**
```bash
# Test connections
backup-manage.sh test

# Check configuration
cat /etc/vps-scripts/backup-config
```

### Log Files

- **System logs**: `/var/log/syslog`
- **Nginx logs**: `/var/log/nginx/error.log`
- **PHP logs**: `/var/log/php8.3-fpm.log`
- **Script logs**: `/var/log/vps-scripts/`

### Getting Help

1. **Check script help**: Most scripts show usage with `--help` or no arguments
2. **Verify installation**: Run `/usr/local/bin/verify-installation.sh`
3. **Check logs**: Look in relevant log files for error details
4. **Test components**: Use individual test commands to isolate issues

## Contributing

### Development

1. Fork the repository
2. Create a feature branch
3. Test thoroughly on a development server
4. Submit a pull request with detailed description

### Testing

Before submitting changes:

```bash
# Test on clean Ubuntu/Debian instance
# Verify all scripts execute without errors
# Test both successful and failure scenarios
# Check for security vulnerabilities
```

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Support

- **Documentation**: This README and inline script help
- **Issues**: GitHub Issues for bug reports and feature requests
- **Security**: Report security issues privately to the maintainers

## Changelog

### Version 1.0.0
- Initial release with core functionality
- Support for Laravel deployment and management
- Cloud backup integration
- Comprehensive monitoring suite
- Security hardening and input validation

---

**Laravel VPS Commander** - Streamline your Laravel VPS management with powerful, secure automation scripts.