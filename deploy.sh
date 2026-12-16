#!/usr/bin/env bash
# WSL -> Raspberry Pi Zero 2 W deployment script
# Usage: ./deploy.sh <pi-zero-ip-or-hostname> [pi-user] [--restart-service]

set -euo pipefail

# Default values
PI_USER="pi"
RESTART_SERVICE=false
DRY_RUN=false

# Parse arguments
POSITIONAL_ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --restart-service)
            RESTART_SERVICE=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            echo "Usage: $0 <pi-host> [pi-user] [--restart-service] [--dry-run]"
            echo ""
            echo "Deploys CarHorn project from WSL to Raspberry Pi Zero 2 W"
            echo ""
            echo "Arguments:"
            echo "  pi-host           IP address or hostname of Pi Zero 2 W"
            echo "  pi-user           SSH username (default: pi)"
            echo ""
            echo "Options:"
            echo "  --restart-service Restart tesla-chime.service after deploy"
            echo "  --dry-run         Show what would be copied without doing it"
            echo "  -h, --help        Show this help"
            exit 0
            ;;
        *)
            POSITIONAL_ARGS+=("$1")
            shift
            ;;
    esac
done

if [[ ${#POSITIONAL_ARGS[@]} -lt 1 ]]; then
    echo "Error: Missing required argument <pi-host>"
    echo "Usage: $0 <pi-host> [pi-user] [--restart-service] [--dry-run]"
    exit 1
fi

PI_HOST="${POSITIONAL_ARGS[0]}"
[[ ${#POSITIONAL_ARGS[@]} -ge 2 ]] && PI_USER="${POSITIONAL_ARGS[1]}"

REMOTE_DIR="/opt/tesla-chime"
LOCAL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# Test SSH connectivity
test_ssh() {
    log_info "Testing SSH connection to ${PI_USER}@${PI_HOST}..."
    if ! ssh -o ConnectTimeout=5 -o BatchMode=yes "${PI_USER}@${PI_HOST}" "echo 'SSH OK'" 2>/dev/null; then
        log_error "Cannot connect to ${PI_USER}@${PI_HOST} via SSH"
        log_error "Ensure Pi is on Wi-Fi, SSH is enabled, and keys are set up"
        exit 1
    fi
    log_info "SSH connection successful"
}

# Deploy files via rsync
deploy_files() {
    log_info "Deploying files to ${PI_USER}@${PI_HOST}:${REMOTE_DIR}..."

    local rsync_opts=("-avz" "--progress" "--delete")
    [[ "$DRY_RUN" == "true" ]] && rsync_opts+=("--dry-run")

    # Ensure remote directories exist
    ssh "${PI_USER}@${PI_HOST}" "sudo mkdir -p ${REMOTE_DIR}/lock_library ${REMOTE_DIR}/backups"

    # Sync core script
    rsync "${rsync_opts[@]}" "${LOCAL_DIR}/chime_rotator.py" "${PI_USER}@${PI_HOST}:${REMOTE_DIR}/chime_rotator.py"

    # Sync lock_library if it has files
    if [[ -d "${LOCAL_DIR}/lock_library" ]] && [[ -n "$(ls -A "${LOCAL_DIR}/lock_library" 2>/dev/null)" ]]; then
        rsync "${rsync_opts[@]}" "${LOCAL_DIR}/lock_library/" "${PI_USER}@${PI_HOST}:${REMOTE_DIR}/lock_library/"
    else
        log_warn "Local lock_library is empty or missing, skipping audio sync"
    fi

    # Sync install script
    rsync "${rsync_opts[@]}" "${LOCAL_DIR}/install.sh" "${PI_USER}@${PI_HOST}:${REMOTE_DIR}/install.sh"

    log_info "File deployment complete"
}

# Set permissions and optionally run install
post_deploy() {
    log_info "Setting permissions on remote..."
    ssh "${PI_USER}@${PI_HOST}" "sudo chown -R root:root ${REMOTE_DIR} && sudo chmod 755 ${REMOTE_DIR}/chime_rotator.py ${REMOTE_DIR}/install.sh"

    if [[ "$RESTART_SERVICE" == "true" ]]; then
        log_info "Re-running install.sh on target (idempotent)..."
        ssh "${PI_USER}@${PI_HOST}" "sudo ${REMOTE_DIR}/install.sh"

        log_info "Restarting tesla-chime.service..."
        ssh "${PI_USER}@${PI_HOST}" "sudo systemctl restart tesla-chime.service"

        log_info "Service status:"
        ssh "${PI_USER}@${PI_HOST}" "sudo systemctl status tesla-chime.service --no-pager"
    fi
}

# Verify deployment
verify_deploy() {
    log_info "Verifying deployment..."
    ssh "${PI_USER}@${PI_HOST}" "
        echo '=== Remote files ==='
        ls -la ${REMOTE_DIR}/
        echo ''
        echo '=== Library contents ==='
        ls -la ${REMOTE_DIR}/lock_library/
        echo ''
        echo '=== Service status ==='
        systemctl is-enabled tesla-chime.service 2>/dev/null || echo 'Service not enabled'
        systemctl is-active tesla-chime.service 2>/dev/null || echo 'Service not active'
        echo ''
        echo '=== dwc2 config ==='
        grep dtoverlay=dwc2 /boot/firmware/config.txt || echo 'dwc2 not configured'
    "
}

main() {
    log_info "CarHorn Deployment Script"
    log_info "Target: ${PI_USER}@${PI_HOST}"
    [[ "$DRY_RUN" == "true" ]] && log_warn "DRY RUN MODE - no changes will be made"

    test_ssh
    deploy_files
    post_deploy
    verify_deploy

    log_info "Deployment complete!"
    if [[ "$RESTART_SERVICE" != "true" ]]; then
        log_info "Run with --restart-service to re-run install.sh and restart the service"
    fi
}

main "$@"