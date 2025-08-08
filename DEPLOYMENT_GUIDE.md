# ParkVision Deployment Guide

This guide explains how to deploy the ParkVision Flask application on an Ubuntu server using the automated deployment script.

## Prerequisites

- Ubuntu 18.04 LTS or later
- Root access (sudo privileges)
- At least 2GB RAM
- At least 10GB free disk space
- Internet connection

## Quick Deployment

1. **Upload your project files to the server:**
   ```bash
   # Option 1: Using SCP
   scp -r /path/to/Deploy_ParkVision/ user@your-server:/tmp/

   # Option 2: Using Git
   git clone <your-repo> /tmp/Deploy_ParkVision
   ```

2. **Run the deployment script:**
   ```bash
   cd /tmp/Deploy_ParkVision
   chmod +x deploy.sh
   sudo ./deploy.sh
   ```

3. **Wait for completion** (typically 10-15 minutes depending on server speed)

4. **Access your application:**
   - Open your browser and go to `http://your-server-ip`
   - Or test locally: `curl http://localhost/health`

## What the Script Does

The deployment script automatically:

### System Setup
- Updates all system packages
- Installs Python 3, pip, and development tools
- Installs OpenCV and image processing libraries
- Installs Nginx web server
- Installs Supervisor for process management
- Configures UFW firewall

### Application Setup
- Creates dedicated user `parkvision`
- Creates application directory `/opt/parkvision`
- Copies all project files
- Creates Python virtual environment
- Installs all Python dependencies from requirements.txt

### Service Configuration
- Creates systemd service for automatic startup
- Configures Nginx as reverse proxy
- Sets up proper permissions and security
- Creates log rotation configuration
- Sets up automated daily backups

### Security Features
- Runs application as non-root user
- Configures firewall (allows only SSH, HTTP, HTTPS)
- Proper file permissions
- Process isolation

## Post-Deployment

### Starting/Stopping the Service
```bash
# Start the service
sudo systemctl start parkvision

# Stop the service
sudo systemctl stop parkvision

# Restart the service
sudo systemctl restart parkvision

# Check service status
sudo systemctl status parkvision
```

### Viewing Logs
```bash
# View real-time logs
sudo journalctl -u parkvision -f

# View recent logs
sudo journalctl -u parkvision -n 100

# View Nginx logs
sudo tail -f /var/log/nginx/access.log
sudo tail -f /var/log/nginx/error.log
```

### Testing the Application
```bash
# Health check
curl http://localhost/health

# Get parking status
curl http://localhost/snapshot

# Start detection
curl -X POST http://localhost/detection/start

# Get CCTV feed
curl http://localhost/cctv
```

### File Locations
- **Application files:** `/opt/parkvision/`
- **Virtual environment:** `/opt/parkvision/venv/`
- **Service configuration:** `/etc/systemd/system/parkvision.service`
- **Nginx configuration:** `/etc/nginx/sites-available/parkvision`
- **Application logs:** `/var/log/parkvision/`
- **Backup script:** `/usr/local/bin/backup-parkvision`

## Updating the Application

1. **Stop the service:**
   ```bash
   sudo systemctl stop parkvision
   ```

2. **Update application files:**
   ```bash
   cd /opt/parkvision
   # Copy new files or pull from git
   sudo -u parkvision git pull  # if using git
   # or copy files manually
   ```

3. **Update dependencies if needed:**
   ```bash
   sudo -u parkvision /opt/parkvision/venv/bin/pip install -r requirements.txt
   ```

4. **Restart the service:**
   ```bash
   sudo systemctl start parkvision
   ```

## Backup and Recovery

### Manual Backup
```bash
sudo /usr/local/bin/backup-parkvision
```

### Restore from Backup
```bash
# Stop service
sudo systemctl stop parkvision

# Extract backup (replace DATE with actual backup date)
cd /opt/backups/parkvision
sudo tar -xzf parkvision_backup_DATE.tar.gz -C /opt/

# Fix permissions
sudo chown -R parkvision:parkvision /opt/parkvision

# Start service
sudo systemctl start parkvision
```

## SSL/HTTPS Setup (Optional)

For production deployment with SSL:

1. **Install Certbot:**
   ```bash
   sudo apt install certbot python3-certbot-nginx
   ```

2. **Get SSL certificate:**
   ```bash
   sudo certbot --nginx -d your-domain.com
   ```

3. **Auto-renewal is automatically configured**

## Troubleshooting

### Service Won't Start
```bash
# Check service status
sudo systemctl status parkvision

# Check logs
sudo journalctl -u parkvision -n 50

# Check if port is in use
sudo netstat -tlnp | grep :5000
```

### Application Errors
```bash
# Check application logs
sudo journalctl -u parkvision -f

# Check Nginx logs
sudo tail -f /var/log/nginx/error.log

# Test configuration
sudo nginx -t
```

### Performance Issues
```bash
# Monitor resources
htop
df -h
free -h

# Check service performance
sudo systemctl status parkvision
```

### Port Issues
```bash
# Check what's using the port
sudo lsof -i :5000
sudo lsof -i :80

# Check firewall
sudo ufw status
```

## Support

If you encounter issues:

1. Check the logs first: `sudo journalctl -u parkvision -f`
2. Verify all files are present in `/opt/parkvision/`
3. Check that the virtual environment has all dependencies
4. Ensure proper file permissions: `sudo chown -R parkvision:parkvision /opt/parkvision`
5. Test the application directly: `sudo -u parkvision /opt/parkvision/venv/bin/python /opt/parkvision/app.py`

## Security Notes

- The application runs as a non-privileged user
- Firewall is configured to allow only necessary ports
- All file permissions are properly set
- Consider setting up SSL for production use
- Regular backups are automatically scheduled
- Keep the system updated: `sudo apt update && sudo apt upgrade`
