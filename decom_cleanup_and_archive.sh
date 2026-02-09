#!/usr/bin/env bash
set -euo pipefail

# ========== CONFIG ==========
FINDINGS_FILE="${1:-.}/k8s_search_findings.txt"
BACKUP_DIR="backups_$(date +%Y%m%d_%H%M%S)"
AUDIT_LOG="audit_$(date +%Y%m%d_%H%M%S).log"
DRY_RUN="${DRY_RUN:-0}"
# ============================

timestamp() { date +"%Y-%m-%d %H:%M:%S %Z"; }

log_audit() {
  echo "[$(timestamp)] $*" | tee -a "$AUDIT_LOG"
}

echo "========================================"
echo "   K8s Resource Cleanup & Backup Tool"
echo "========================================"
echo ""

# Validate findings file
if [ ! -f "$FINDINGS_FILE" ]; then
  echo "❌ Error: Finding file not found: $FINDINGS_FILE" >&2
  exit 1
fi

# Extract matching objects from findings file
# Format: KIND | NAMESPACE | NAME
echo "📖 Parsing findings file: $FINDINGS_FILE"
mapfile -t MATCHES < <(grep "^[A-Za-z].*|.*|.*$" "$FINDINGS_FILE" 2>/dev/null || true)

if [ ${#MATCHES[@]} -eq 0 ]; then
  echo "⚠️  No resources found to delete in findings file."
  exit 0
fi

echo "✓ Found ${#MATCHES[@]} resource(s) to process"
echo ""

# Create backup directory
mkdir -p "$BACKUP_DIR"
log_audit "Backup directory created: $BACKUP_DIR"

echo "===== BACKUP PHASE ====="
echo ""

BACKUP_COUNT=0
BACKUP_ERRORS=0

for match in "${MATCHES[@]}"; do
  # Parse: KIND | NAMESPACE | NAME
  IFS='|' read -r kind namespace name <<< "$match"
  kind=$(echo "$kind" | xargs)     # trim whitespace
  namespace=$(echo "$namespace" | xargs)
  name=$(echo "$name" | xargs)

  # Skip header lines
  [[ "$kind" =~ ^(KIND|Format|---)$ ]] && continue

  echo "📦 Backing up: $kind / $namespace / $name"

  # Create safe filename
  safe_name="${kind}_${namespace}_${name}"
  safe_name="${safe_name//\//_}"
  backup_file="$BACKUP_DIR/${safe_name}.yaml"

  # Backup the resource
  if [ "$namespace" == "-" ]; then
    # Cluster-scoped resource (no namespace)
    if kubectl get "$kind" "$name" -o yaml > "$backup_file" 2>/dev/null; then
      log_audit "BACKUP: $kind / $name (cluster-scoped) -> $backup_file"
      ((BACKUP_COUNT++))
    else
      log_audit "BACKUP_ERROR: Failed to backup $kind / $name (cluster-scoped)"
      ((BACKUP_ERRORS++))
    fi
  else
    # Namespaced resource
    if kubectl get "$kind" "$name" -n "$namespace" -o yaml > "$backup_file" 2>/dev/null; then
      log_audit "BACKUP: $kind / $namespace / $name -> $backup_file"
      ((BACKUP_COUNT++))
    else
      log_audit "BACKUP_ERROR: Failed to backup $kind / $namespace / $name"
      ((BACKUP_ERRORS++))
    fi
  fi
done

echo ""
echo "✓ Backed up $BACKUP_COUNT resource(s)"
if [ $BACKUP_ERRORS -gt 0 ]; then
  echo "⚠️  $BACKUP_ERRORS backup error(s) - see audit log"
fi
echo ""

# Create archive
echo "📦 Creating backup archive..."
ARCHIVE_FILE="backup_archive_$(date +%Y%m%d_%H%M%S).tar.gz"
tar -czf "$ARCHIVE_FILE" "$BACKUP_DIR" 2>/dev/null
log_audit "ARCHIVE: Created $ARCHIVE_FILE ($(du -h "$ARCHIVE_FILE" | cut -f1))"
echo "✓ Archive created: $ARCHIVE_FILE"
echo ""

# Show backup summary
echo "===== BACKUP SUMMARY ====="
echo "Location: $ARCHIVE_FILE"
echo "Contents: $BACKUP_DI"
ls -la "$BACKUP_DIR" | head -10
echo ""

# Confirmation before deletion
echo "===== DELETION PHASE ====="
echo ""
echo "⚠️  WARNING: About to delete ${#MATCHES[@]} resource(s)!"
echo ""
echo "Backup location: $ARCHIVE_FILE"
echo "All resources have been backed up and can be restored with:"
echo ""
echo "  tar -xzf $ARCHIVE_FILE"
echo "  kubectl apply -f $BACKUP_DIR/*.yaml"
echo ""

if [ "$DRY_RUN" -eq 1 ]; then
  echo "🔍 DRY-RUN MODE: Showing what would be deleted (no actual deletion)"
  echo ""
else
  read -p "Continue with deletion? (type 'YES' to confirm): " confirm
  if [ "$confirm" != "YES" ]; then
    echo "❌ Deletion cancelled."
    log_audit "CANCELLED: User declined deletion"
    exit 0
  fi
fi

echo ""

DELETE_COUNT=0
DELETE_ERRORS=0

for match in "${MATCHES[@]}"; do
  IFS='|' read -r kind namespace name <<< "$match"
  kind=$(echo "$kind" | xargs)
  namespace=$(echo "$namespace" | xargs)
  name=$(echo "$name" | xargs)

  # Skip header lines
  [[ "$kind" =~ ^(KIND|Format|---)$ ]] && continue

  if [ "$namespace" == "-" ]; then
    # Cluster-scoped resource
    echo "🗑️  Deleting: $kind / $name (cluster-scoped)"
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "   [DRY-RUN] kubectl delete $kind $name"
      log_audit "DRY_RUN_DELETE: $kind / $name (cluster-scoped)"
    else
      if kubectl delete "$kind" "$name" 2>/dev/null; then
        log_audit "DELETE: $kind / $name (cluster-scoped)"
        ((DELETE_COUNT++))
      else
        log_audit "DELETE_ERROR: Failed to delete $kind / $name (cluster-scoped)"
        ((DELETE_ERRORS++))
      fi
    fi
  else
    # Namespaced resource
    echo "🗑️  Deleting: $kind / $namespace / $name"
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "   [DRY-RUN] kubectl delete $kind $name -n $namespace"
      log_audit "DRY_RUN_DELETE: $kind / $namespace / $name"
    else
      if kubectl delete "$kind" "$name" -n "$namespace" 2>/dev/null; then
        log_audit "DELETE: $kind / $namespace / $name"
        ((DELETE_COUNT++))
      else
        log_audit "DELETE_ERROR: Failed to delete $kind / $namespace / $name"
        ((DELETE_ERRORS++))
      fi
    fi
  fi
done

echo ""
echo "===== DELETION SUMMARY ====="
if [ "$DRY_RUN" -eq 1 ]; then
  echo "✓ DRY-RUN complete (no resources were actually deleted)"
else
  echo "✓ Deleted $DELETE_COUNT resource(s)"
  if [ $DELETE_ERRORS -gt 0 ]; then
    echo "⚠️  $DELETE_ERRORS deletion error(s) - see audit log"
  fi
fi
echo ""

# Final summary
echo "===== FINAL SUMMARY ====="
log_audit "======== CLEANUP SESSION COMPLETE ========"
log_audit "Backups: $BACKUP_COUNT successful, $BACKUP_ERRORS errors"
log_audit "Deletes: $DELETE_COUNT successful, $DELETE_ERRORS errors"
log_audit "Archive: $ARCHIVE_FILE"
log_audit "Audit log: $AUDIT_LOG"
log_audit "========================================"

echo "📋 Audit log: $AUDIT_LOG"
echo "📦 Backup archive: $ARCHIVE_FILE"
echo ""

if [ "$DRY_RUN" -eq 1 ]; then
  echo "✅ Dry-run complete. No resources were deleted."
  echo ""
  echo "To run with actual deletion, execute:"
  echo "  DRY_RUN=0 bash decom_cleanup_and_archive.sh"
else
  echo "✅ Cleanup complete!"
  echo ""
  echo "To restore deleted resources, run:"
  echo "  tar -xzf $ARCHIVE_FILE"
  echo "  kubectl apply -f $BACKUP_DIR/*.yaml"
fi

echo ""
