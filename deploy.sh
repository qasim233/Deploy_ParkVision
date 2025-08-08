#!/bin/bash

# ParkVision Deployment Script for Ubuntu Server
# This script automatically deploys the Flask parking detection app
# Usage: chmod +x deploy.sh && ./deploy.sh

# Disable exit on error for better error handling
set +e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
APP_NAME="parkvision"
APP_DIR="/opt/$APP_NAME"
SERVICE_NAME="parkvision"
PYTHON_VERSION="3.10"
PORT="5000"
USER="parkvision"

# Get the absolute path of the script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Function to print colored output
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Function to retry commands with backoff
retry_command() {
    local max_attempts=3
    local delay=2
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        if "$@"; then
            return 0
        else
            if [ $attempt -eq $max_attempts ]; then
                print_error "Command failed after $max_attempts attempts: $*"
                return 1
            fi
            print_warning "Attempt $attempt failed. Retrying in $delay seconds..."
            sleep $delay
            delay=$((delay * 2))
            attempt=$((attempt + 1))
        fi
    done
}

# Function to check if running as root
check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)"
        exit 1
    fi
    print_success "Running as root"
}

# Function to check disk space
check_disk_space() {
    print_status "Checking disk space..."
    local available_space=$(df / | awk 'NR==2 {print $4}')
    local required_space=2000000  # 2GB in KB
    
    if [ "$available_space" -lt "$required_space" ]; then
        print_error "Insufficient disk space. Available: ${available_space}KB, Required: ${required_space}KB"
        print_status "Cleaning up to free space..."
        apt clean
        apt autoremove -y
        
        # Check again
        available_space=$(df / | awk 'NR==2 {print $4}')
        if [ "$available_space" -lt "$required_space" ]; then
            print_error "Still insufficient disk space after cleanup"
            exit 1
        fi
    fi
    print_success "Sufficient disk space available"
}

# Function to verify project files before deployment
verify_project_files() {
    print_status "Verifying project files..."
    
    local source_dirs=(
        "$SCRIPT_DIR"
        "/tmp/Deploy_ParkVision"
        "$(pwd)"
    )
    
    local found_dir=""
    for dir in "${source_dirs[@]}"; do
        if [ -f "$dir/app.py" ] && [ -f "$dir/parking_detector.py" ]; then
            found_dir="$dir"
            break
        fi
    done
    
    if [ -z "$found_dir" ]; then
        print_error "Cannot find required project files!"
        print_error "Looking for: app.py, parking_detector.py"
        print_error "Searched in:"
        for dir in "${source_dirs[@]}"; do
            print_error "  - $dir"
            if [ -d "$dir" ]; then
                print_error "    Contents: $(ls -la "$dir" 2>/dev/null | grep -E '\.(py|json|txt)$' | wc -l) relevant files"
            else
                print_error "    (directory does not exist)"
            fi
        done
        exit 1
    fi
    
    print_success "Project files found in: $found_dir"
    
    # List what we found
    print_status "Available project files:"
    ls -la "$found_dir"/{*.py,*.json,*.txt,*.pt} 2>/dev/null | head -10 || print_warning "Some files may be missing"
}

# Function to update system packages
update_system() {
    print_status "Updating system packages..."
    if retry_command apt update; then
        if retry_command apt upgrade -y; then
            print_success "System packages updated"
        else
            print_warning "System upgrade had issues, continuing..."
        fi
    else
        print_error "Failed to update package lists"
        exit 1
    fi
}

# Function to install system dependencies
install_system_dependencies() {
    print_status "Installing system dependencies..."
    
    # Define packages in groups for better error handling
    local essential_packages=(
        "python3"
        "python3-pip" 
        "python3-venv"
        "python3-dev"
        "build-essential"
        "cmake"
        "pkg-config"
        "nginx"
        "curl"
        "wget"
        "git"
    )
    
    local opencv_packages=(
        "libopencv-dev"
        "libgtk-3-dev"
        "libavcodec-dev"
        "libavformat-dev"
        "libswscale-dev"
        "libv4l-dev"
        "libxvidcore-dev"
        "libx264-dev"
        "libjpeg-dev"
        "libpng-dev"
        "libtiff-dev"
        "gfortran"
        "openexr"
        "libatlas-base-dev"
        "libtbb2"
        "libtbb-dev"
        "libopenexr-dev"
        "libgstreamer-plugins-base1.0-dev"
        "libgstreamer1.0-dev"
    )
    
    local optional_packages=(
        "supervisor"
        "unzip"
        "htop"
        "tree"
        "net-tools"
    )
    
    # Install essential packages first
    print_status "Installing essential packages..."
    if ! apt install -y "${essential_packages[@]}"; then
        print_error "Failed to install essential packages"
        exit 1
    fi
    
    # Try to install OpenCV packages (some might fail on different Ubuntu versions)
    print_status "Installing OpenCV dependencies..."
    for package in "${opencv_packages[@]}"; do
        if ! apt install -y "$package"; then
            # Try alternative package names for Ubuntu 22.04
            case "$package" in
                "libdc1394-22-dev")
                    apt install -y "libdc1394-dev" 2>/dev/null || print_warning "Could not install libdc1394 development files"
                    ;;
                *)
                    print_warning "Could not install $package, continuing..."
                    ;;
            esac
        fi
    done
    
    # Install optional packages
    print_status "Installing optional packages..."
    for package in "${optional_packages[@]}"; do
        apt install -y "$package" 2>/dev/null || print_warning "Could not install optional package: $package"
    done
    
    print_success "System dependencies installation completed"
}

# Function to create application user
create_app_user() {
    print_status "Creating application user..."
    if ! id "$USER" &>/dev/null; then
        useradd -r -s /bin/false -d $APP_DIR $USER
        print_success "User $USER created"
    else
        print_warning "User $USER already exists"
    fi
}

# Function to create application directory
create_app_directory() {
    print_status "Creating application directory..."
    mkdir -p $APP_DIR
    
    # Define source directories to search for files
    local source_dirs=(
        "$SCRIPT_DIR"
        "/tmp/Deploy_ParkVision"
        "$(pwd)"
    )
    
    print_status "Searching for project files in multiple locations..."
    
    # Find the directory containing our project files
    local source_dir=""
    for dir in "${source_dirs[@]}"; do
        if [ -f "$dir/app.py" ] && [ -f "$dir/parking_detector.py" ]; then
            source_dir="$dir"
            print_success "Found project files in: $source_dir"
            break
        fi
    done
    
    if [ -z "$source_dir" ]; then
        print_error "Could not find project files (app.py and parking_detector.py)"
        print_error "Searched in:"
        for dir in "${source_dirs[@]}"; do
            print_error "  - $dir"
        done
        exit 1
    fi
    
    # Copy all project files
    print_status "Copying project files from $source_dir to $APP_DIR..."
    
    # Copy Python files
    local python_files=("app.py" "parking_detector.py")
    for file in "${python_files[@]}"; do
        if [ -f "$source_dir/$file" ]; then
            cp "$source_dir/$file" "$APP_DIR/"
            print_success "Copied $file"
        else
            print_error "Missing required file: $file"
            exit 1
        fi
    done
    
    # Copy configuration files
    local config_files=("requirements.txt" "*.json" "*.pt" "*.csv" "*.png")
    for pattern in "${config_files[@]}"; do
        for file in $source_dir/$pattern; do
            if [ -f "$file" ]; then
                cp "$file" "$APP_DIR/"
                print_success "Copied $(basename $file)"
            fi
        done
    done
    
    # Copy directories
    local directories=("Images" "Videos" "desktop_app")
    for dir in "${directories[@]}"; do
        if [ -d "$source_dir/$dir" ]; then
            cp -r "$source_dir/$dir" "$APP_DIR/"
            print_success "Copied directory: $dir"
        else
            print_warning "Directory not found: $dir (optional)"
        fi
    done
    
    # Set ownership
    chown -R $USER:$USER $APP_DIR
    
    # Verify essential files are present
    print_status "Verifying copied files..."
    local essential_files=("app.py" "parking_detector.py")
    for file in "${essential_files[@]}"; do
        if [ ! -f "$APP_DIR/$file" ]; then
            print_error "Essential file missing after copy: $file"
            exit 1
        fi
    done
    
    print_success "Application directory created and files copied successfully"
    print_status "Files in application directory:"
    ls -la $APP_DIR/
}

# Function to create Python virtual environment
create_virtual_environment() {
    print_status "Creating Python virtual environment..."
    
    # Ensure we're in the app directory
    cd $APP_DIR
    
    # Create virtual environment
    if sudo -u $USER python3 -m venv $APP_DIR/venv; then
        print_success "Virtual environment created"
    else
        print_error "Failed to create virtual environment"
        exit 1
    fi
    
    # Upgrade pip
    print_status "Upgrading pip..."
    if sudo -u $USER $APP_DIR/venv/bin/pip install --upgrade pip; then
        print_success "Pip upgraded"
    else
        print_warning "Pip upgrade failed, continuing..."
    fi
    
    # Install dependencies
    print_status "Installing Python dependencies..."
    
    if [ -f "$APP_DIR/requirements.txt" ]; then
        print_status "Installing from requirements.txt..."
        # Install CPU-only PyTorch first to save space
        if sudo -u $USER $APP_DIR/venv/bin/pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu; then
            print_success "PyTorch (CPU) installed"
        else
            print_warning "PyTorch installation failed, trying with requirements.txt"
        fi
        
        # Install other requirements
        if sudo -u $USER $APP_DIR/venv/bin/pip install -r $APP_DIR/requirements.txt; then
            print_success "Requirements installed from requirements.txt"
        else
            print_warning "Some packages from requirements.txt failed, installing essential packages manually..."
            install_essential_packages
        fi
    else
        print_warning "requirements.txt not found, installing essential dependencies..."
        install_essential_packages
    fi
    
    print_success "Virtual environment created and dependencies installed"
}

# Function to install essential packages manually
install_essential_packages() {
    print_status "Installing essential packages manually..."
    
    local essential_packages=(
        "flask"
        "flask-cors"
        "gunicorn"
        "opencv-python-headless"
        "numpy"
        "pillow"
        "ultralytics"
        "shapely"
    )
    
    # Install CPU-only PyTorch first
    sudo -u $USER $APP_DIR/venv/bin/pip install torch torchvision --index-url https://download.pytorch.org/whl/cpu 2>/dev/null || print_warning "PyTorch installation failed"
    
    for package in "${essential_packages[@]}"; do
        if sudo -u $USER $APP_DIR/venv/bin/pip install "$package"; then
            print_success "Installed $package"
        else
            print_warning "Failed to install $package"
        fi
    done
}

# Function to create systemd service
create_systemd_service() {
    print_status "Creating systemd service..."
    
    cat > /etc/systemd/system/$SERVICE_NAME.service << EOF
[Unit]
Description=ParkVision Flask Application
After=network.target

[Service]
Type=exec
User=$USER
Group=$USER
WorkingDirectory=$APP_DIR
Environment=PATH=$APP_DIR/venv/bin
Environment=FLASK_APP=app.py
Environment=FLASK_ENV=production
Environment=PORT=$PORT
ExecStart=$APP_DIR/venv/bin/gunicorn --bind 0.0.0.0:$PORT --workers 4 --timeout 120 --keep-alive 2 --max-requests 1000 --max-requests-jitter 100 app:app
ExecReload=/bin/kill -s HUP \$MAINPID
Restart=always
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable $SERVICE_NAME
    print_success "Systemd service created and enabled"
}

# Function to configure Nginx
configure_nginx() {
    print_status "Configuring Nginx..."
    
    # Remove default site
    rm -f /etc/nginx/sites-enabled/default
    
    # Create new site configuration
    cat > /etc/nginx/sites-available/$APP_NAME << EOF
server {
    listen 80;
    server_name _;
    
    client_max_body_size 100M;
    proxy_read_timeout 300s;
    proxy_connect_timeout 75s;
    
    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        
        # WebSocket support
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        
        # CORS headers
        add_header Access-Control-Allow-Origin *;
        add_header Access-Control-Allow-Methods "GET, POST, OPTIONS";
        add_header Access-Control-Allow-Headers "Content-Type, Authorization";
    }
    
    # Serve static files directly
    location /static/ {
        alias $APP_DIR/static/;
        expires 1y;
        add_header Cache-Control "public, immutable";
    }
    
    # Health check endpoint
    location /health {
        proxy_pass http://127.0.0.1:$PORT/health;
        access_log off;
    }
}
EOF

    # Enable the site
    ln -sf /etc/nginx/sites-available/$APP_NAME /etc/nginx/sites-enabled/
    
    # Test Nginx configuration
    nginx -t
    
    # Restart Nginx
    systemctl restart nginx
    systemctl enable nginx
    
    print_success "Nginx configured and restarted"
}

# Function to configure firewall
configure_firewall() {
    print_status "Configuring firewall..."
    
    # Install ufw if not present
    apt install -y ufw
    
    # Configure firewall rules
    ufw --force reset
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow ssh
    ufw allow 80/tcp
    ufw allow 443/tcp
    ufw --force enable
    
    print_success "Firewall configured"
}

# Function to create log directories
create_log_directories() {
    print_status "Creating log directories..."
    
    mkdir -p /var/log/$APP_NAME
    chown $USER:$USER /var/log/$APP_NAME
    
    # Create logrotate configuration
    cat > /etc/logrotate.d/$APP_NAME << EOF
/var/log/$APP_NAME/*.log {
    daily
    missingok
    rotate 52
    compress
    delaycompress
    notifempty
    create 644 $USER $USER
    postrotate
        systemctl reload $SERVICE_NAME
    endscript
}
EOF

    print_success "Log directories and rotation configured"
}

# Function to create backup script
create_backup_script() {
    print_status "Creating backup script..."
    
    cat > /usr/local/bin/backup-$APP_NAME << 'EOF'
#!/bin/bash
BACKUP_DIR="/opt/backups/parkvision"
DATE=$(date +%Y%m%d_%H%M%S)
APP_DIR="/opt/parkvision"

mkdir -p $BACKUP_DIR

# Create backup
tar -czf $BACKUP_DIR/parkvision_backup_$DATE.tar.gz \
    -C /opt parkvision \
    --exclude='parkvision/venv' \
    --exclude='parkvision/__pycache__' \
    --exclude='parkvision/*.pyc'

# Keep only last 7 backups
find $BACKUP_DIR -name "parkvision_backup_*.tar.gz" -mtime +7 -delete

echo "Backup created: $BACKUP_DIR/parkvision_backup_$DATE.tar.gz"
EOF

    chmod +x /usr/local/bin/backup-$APP_NAME
    
    # Add to crontab for daily backups
    (crontab -l 2>/dev/null; echo "0 2 * * * /usr/local/bin/backup-$APP_NAME") | crontab -
    
    print_success "Backup script created and scheduled"
}

# Function to start services
start_services() {
    print_status "Starting services..."
    
    # Test the Flask app first
    print_status "Testing Flask application..."
    cd $APP_DIR
    if sudo -u $USER timeout 10 $APP_DIR/venv/bin/python -c "
import sys
sys.path.insert(0, '$APP_DIR')
try:
    import app
    print('✓ Flask app imports successfully')
except Exception as e:
    print(f'✗ Flask app import failed: {e}')
    sys.exit(1)
"; then
        print_success "Flask application test passed"
    else
        print_warning "Flask application test failed, continuing anyway..."
    fi
    
    # Start services
    print_status "Starting ParkVision service..."
    if systemctl start $SERVICE_NAME; then
        print_success "ParkVision service started"
    else
        print_error "Failed to start ParkVision service"
        print_status "Checking service logs..."
        systemctl status $SERVICE_NAME --no-pager -l
        journalctl -u $SERVICE_NAME --no-pager -l
    fi
    
    print_status "Starting Nginx service..."
    if systemctl start nginx; then
        print_success "Nginx service started"
    else
        print_warning "Failed to start Nginx, checking configuration..."
        nginx -t
    fi
    
    # Wait for services to start
    sleep 5
    
    # Check service status
    if systemctl is-active --quiet $SERVICE_NAME; then
        print_success "ParkVision service is running"
    else
        print_error "ParkVision service is not running"
        print_status "Service status:"
        systemctl status $SERVICE_NAME --no-pager
        print_status "Recent logs:"
        journalctl -u $SERVICE_NAME --no-pager -n 20
    fi
    
    if systemctl is-active --quiet nginx; then
        print_success "Nginx service is running"
    else
        print_error "Nginx service is not running"
        systemctl status nginx --no-pager
    fi
}

# Function to run health check
health_check() {
    print_status "Running health check..."
    
    # Wait for application to be ready
    sleep 10
    
    # Check if port is listening
    if netstat -tlnp | grep -q ":$PORT "; then
        print_success "Application is listening on port $PORT"
    else
        print_warning "Application does not appear to be listening on port $PORT"
    fi
    
    # Test local connection
    local max_attempts=5
    local attempt=1
    
    while [ $attempt -le $max_attempts ]; do
        print_status "Health check attempt $attempt/$max_attempts..."
        
        if curl -f -s http://localhost/health > /dev/null 2>&1; then
            print_success "Application is responding correctly to health checks"
            return 0
        elif curl -f -s http://localhost/ > /dev/null 2>&1; then
            print_success "Application is responding (health endpoint may not exist)"
            return 0
        else
            if [ $attempt -eq $max_attempts ]; then
                print_warning "Application health check failed after $max_attempts attempts"
                print_status "Troubleshooting information:"
                print_status "Service status:"
                systemctl status $SERVICE_NAME --no-pager
                print_status "Port status:"
                netstat -tlnp | grep ":$PORT " || echo "Port $PORT not found"
                print_status "Recent logs:"
                journalctl -u $SERVICE_NAME --no-pager -n 10
            else
                print_status "Attempt $attempt failed, retrying in 5 seconds..."
                sleep 5
            fi
        fi
        attempt=$((attempt + 1))
    done
}

# Function to display deployment information
display_deployment_info() {
    clear
    echo -e "${GREEN}"
    echo "================================================="
    echo "    ParkVision Deployment Completed Successfully"
    echo "================================================="
    echo -e "${NC}"
    echo
    
    # Get server IP addresses
    local internal_ip=$(hostname -I | awk '{print $1}')
    local external_ip=$(curl -s --max-time 5 ifconfig.me 2>/dev/null || echo "Unable to determine")
    
    echo -e "${BLUE}Application Information:${NC}"
    echo "  • Internal URL: http://$internal_ip"
    echo "  • External URL: http://$external_ip (if ports are forwarded)"
    echo "  • Local URL: http://localhost"
    echo "  • Application Directory: $APP_DIR"
    echo "  • Service Name: $SERVICE_NAME"
    echo "  • Running User: $USER"
    echo "  • Port: $PORT"
    echo
    echo -e "${BLUE}Available Endpoints:${NC}"
    echo "  • / - API Information"
    echo "  • /snapshot - Current parking status"
    echo "  • /stream - Real-time data stream"
    echo "  • /health - Health check"
    echo "  • /cctv - CCTV detection images"
    echo "  • /detection/start - Start detection"
    echo "  • /detection/stop - Stop detection"
    echo
    echo -e "${BLUE}Service Management:${NC}"
    echo "  • Start service: sudo systemctl start $SERVICE_NAME"
    echo "  • Stop service: sudo systemctl stop $SERVICE_NAME"
    echo "  • Restart service: sudo systemctl restart $SERVICE_NAME"
    echo "  • View logs: sudo journalctl -u $SERVICE_NAME -f"
    echo "  • Service status: sudo systemctl status $SERVICE_NAME"
    echo
    echo -e "${BLUE}File Locations:${NC}"
    echo "  • Application files: $APP_DIR"
    echo "  • Service file: /etc/systemd/system/$SERVICE_NAME.service"
    echo "  • Nginx config: /etc/nginx/sites-available/$APP_NAME"
    echo "  • Logs: /var/log/$APP_NAME"
    echo "  • Backup script: /usr/local/bin/backup-$APP_NAME"
    echo
    echo -e "${BLUE}Quick Tests:${NC}"
    echo "  • Test health: curl http://localhost/health"
    echo "  • Test main page: curl http://localhost/"
    echo "  • Start detection: curl -X POST http://localhost/detection/start"
    echo "  • Get snapshot: curl http://localhost/snapshot"
    echo
    echo -e "${BLUE}Troubleshooting:${NC}"
    echo "  • Check service status: sudo systemctl status $SERVICE_NAME"
    echo "  • View real-time logs: sudo journalctl -u $SERVICE_NAME -f"
    echo "  • Check port usage: sudo netstat -tlnp | grep :$PORT"
    echo "  • Test Python environment: sudo -u $USER $APP_DIR/venv/bin/python -c 'import app'"
    echo
    echo -e "${YELLOW}Next Steps:${NC}"
    echo "  1. Test the application: curl http://localhost/health"
    echo "  2. Configure firewall/router for external access if needed"
    echo "  3. Set up SSL/HTTPS for production use"
    echo "  4. Configure domain name if required"
    echo
    
    # Show current service status
    echo -e "${BLUE}Current Service Status:${NC}"
    if systemctl is-active --quiet $SERVICE_NAME; then
        echo -e "  • ParkVision: ${GREEN}Running${NC}"
    else
        echo -e "  • ParkVision: ${RED}Stopped${NC}"
    fi
    
    if systemctl is-active --quiet nginx; then
        echo -e "  • Nginx: ${GREEN}Running${NC}"
    else
        echo -e "  • Nginx: ${RED}Stopped${NC}"
    fi
    
    echo
    echo -e "${GREEN}Deployment completed successfully!${NC}"
    echo -e "${BLUE}Access your application at: http://$internal_ip${NC}"
}

# Main deployment function
main() {
    print_status "Starting ParkVision deployment..."
    echo -e "${BLUE}================================================================${NC}"
    echo -e "${BLUE}  ParkVision Automated Deployment Script${NC}"
    echo -e "${BLUE}  This will install and configure your Flask application${NC}"
    echo -e "${BLUE}================================================================${NC}"
    echo
    
    # Pre-deployment checks
    check_root
    check_disk_space
    verify_project_files
    
    # Main deployment steps
    update_system
    install_system_dependencies
    create_app_user
    create_app_directory
    create_virtual_environment
    create_systemd_service
    configure_nginx
    configure_firewall
    create_log_directories
    create_backup_script
    start_services
    health_check
    display_deployment_info
    
    print_success "Deployment completed!"
}

# Enhanced error handling
handle_error() {
    local exit_code=$?
    local line_number=$1
    print_error "Deployment failed at line $line_number with exit code $exit_code"
    print_status "Recent system logs:"
    journalctl --no-pager -n 10
    
    if [ -f "/var/log/syslog" ]; then
        print_status "Recent syslog entries:"
        tail -10 /var/log/syslog
    fi
    
    print_status "Deployment troubleshooting:"
    print_status "1. Check system logs: sudo journalctl -f"
    print_status "2. Check disk space: df -h"
    print_status "3. Check service status: sudo systemctl status $SERVICE_NAME"
    print_status "4. View application logs: sudo journalctl -u $SERVICE_NAME -f"
    
    exit $exit_code
}

# Set up error trap
trap 'handle_error $LINENO' ERR

# Run main function
main "$@"