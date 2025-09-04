#!/bin/bash
# Daily Security Report Script
# Save as: security-report.sh

REPORT_FILE="/tmp/security-report-$(date +%Y%m%d).txt"
EMAIL="${ADMIN_EMAIL:-admin@$(hostname -d)}"
HOSTNAME=$(hostname)

# Validate email is configured
if [[ "$EMAIL" == "admin@" ]] || [[ -z "$EMAIL" ]]; then
    echo "Warning: ADMIN_EMAIL not configured. Set it in /etc/environment or script header."
    EMAIL="root@localhost"
fi

echo "Security Report for $HOSTNAME - $(date)" > $REPORT_FILE
echo "================================================" >> $REPORT_FILE
echo -e "\n--- System Uptime ---" >> $REPORT_FILE
uptime >> $REPORT_FILE

echo -e "\n--- Failed Login Attempts (Last 24 hours) ---" >> $REPORT_FILE
if [ -f /var/log/auth.log ]; then
    grep "Failed password" /var/log/auth.log | grep "$(date --date='1 day ago' '+%b %d')" >> $REPORT_FILE 2>/dev/null || echo "None found" >> $REPORT_FILE
else
    echo "Auth log not accessible" >> $REPORT_FILE
fi

echo -e "\n--- Service Status ---" >> $REPORT_FILE
for service in nginx mysql redis-server supervisor; do
    if systemctl is-active --quiet $service 2>/dev/null; then
        echo "$service: Running" >> $REPORT_FILE
    else
        echo "$service: NOT RUNNING" >> $REPORT_FILE
    fi
done

# Only send email if mail command is available
if command -v mail >/dev/null 2>&1; then
    mail -s "Daily Security Report - $HOSTNAME" $EMAIL < $REPORT_FILE
else
    echo "Mail command not available. Report saved to: $REPORT_FILE"
fi

# Keep report for 7 days
find /tmp -name "security-report-*.txt" -mtime +7 -delete 2>/dev/null || true