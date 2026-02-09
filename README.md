# Kubernetes Decommissioning Matching Objects Report

## Overview

`decom_matching_objects_report.sh` is a comprehensive search tool designed to identify all Kubernetes and Helm resources that match a set of search terms across your cluster. This is particularly useful when decommissioning services, as it helps locate all references to old services, applications, or infrastructure that need to be cleaned up.

## Purpose

When decommissioning services or applications, you need to find all instances across your cluster that reference the service (in deployments, ConfigMaps, secrets, etc.). This script automates that discovery by:

1. **Searching all Kubernetes resources** (Deployments, Services, ConfigMaps, StatefulSets, etc.) across all namespaces
2. **Searching Helm releases** (both release names and rendered manifests)
3. **Deduplicating results** and generating a single report

## How It Works

### 1. **Configuration Phase**
- The script starts with a hardcoded list of search terms (`TERMS_RAW` array)
- Terms are deduplicated, normalized to lowercase, and sorted
- Examples: `ioi-policy-service`, `data-processing-pipeline`, `frontend-javascript-sdk`

### 2. **Prerequisites Check**
- Verifies `kubectl` is installed and accessible
- Verifies `jq` (JSON processor) is installed and accessible
- Optionally detects `helm` (Helm package manager) availability

### 3. **Kubernetes Resource Discovery**
```
✓ Enumerates all available API resource kinds (e.g., Deployments, Services, StatefulSets)
✓ Separates namespaced resources (exist in specific namespaces) from cluster-scoped resources (cluster-wide)
✓ For each resource type, executes: kubectl get <kind> -A -o json
```

### 4. **Search Across Kubernetes Objects**
For each resource kind and each search term:
- Fetches all resources as JSON
- Uses `jq` to perform case-insensitive matching across the entire JSON object
- Converts objects to strings, lowercases them, and checks if they contain the search term
- Captures matches in the format: `KIND | NAMESPACE | NAME`
- Example match: `Deployment | production | ioi-policy-service`

### 5. **Helm Release Search** (if Helm is installed)

**Two-stage search:**

**Stage A: Release metadata matching**
- Lists all Helm releases across namespaces (`helm ls -A`)
- Checks if release names or namespaces contain any search terms
- Reports matching releases

**Stage B: Rendered manifest matching**
- For each Helm release, retrieves its rendered manifests (`helm get manifest`)
- Performs case-insensitive search for all terms within the manifest YAML
- Reports which Helm releases contain matching references

### 6. **Results Consolidation**
- Deduplicates all matches
- Sorts and formats the output
- Writes everything to `k8s_search_findings.txt`

## Output Format

The report includes:

```
======== K8s Multi-Search Report ========
Generated: [timestamp]
=========================================

Search terms (N unique):
 - term1
 - term2
 - ...

===== Kubernetes Resources (all namespaces) =====
----- Matching Kubernetes objects -----
Format: KIND | NAMESPACE | NAME
Deployment | prod | ioi-policy-service
Service | default | ioi-api-service
ConfigMap | prod | config-ioi-rules-engine

===== Helm Releases =====
----- Helm ls matches (release row contains term) -----
[matching helm releases]

----- Helm rendered manifest matches -----
RELEASE=my-release NAMESPACE=default
  [matching lines from manifests]
```

## Key Features

| Feature | Description |
|---------|-------------|
| **Case-Insensitive Search** | Matches regardless of capitalization |
| **Deep Object Matching** | Searches entire JSON representation, not just name fields |
| **All Namespaces** | Scans all namespaces simultaneously with `-A` flag |
| **Helm Integration** | Searches both release metadata and rendered manifests |
| **Deduplication** | Removes duplicate results automatically |
| **Error Handling** | Uses `set -euo pipefail` for robust error handling |

## Usage

### Basic Execution
```bash
./decom_matching_objects_report.sh
```

### Output
```bash
# View results
cat k8s_search_findings.txt

# Or use less for scrolling
less -S k8s_search_findings.txt
```

### Adding New Search Terms

Edit the `TERMS_RAW` array at the top of the script:

```bash
TERMS_RAW=(
  my-new-service
  another-service
  legacy-component
  # ... more terms
)
```

Duplicates are automatically removed, so you can include them for clarity (e.g., to group related terms).

## Prerequisites

### Required
- **kubectl**: Kubernetes command-line tool, configured with cluster access
- **jq**: JSON processor (install via: `brew install jq` on macOS)

### Optional
- **helm**: For searching Helm releases (install via: `brew install helm`)

### Installation Example (macOS)
```bash
brew install kubectl jq helm
```

## Error Handling

The script includes robust error handling:
- `set -euo pipefail`: Exits on first error
- Gracefully skips unavailable resource kinds
- Falls back if Helm is not installed
- Silently handles resources with permission issues

## Workflow Example (Decommissioning)

1. **List services to decommission**: Add them to `TERMS_RAW`
2. **Run the script**: `./decom_matching_objects_report.sh`
3. **Review findings**: `cat k8s_search_findings.txt`
4. **Plan cleanup**: Identify all resources that reference the services
5. **Execute removal**: Based on the report, delete/update the matched resources

## Performance Notes

- First run may take time as it fetches all resources from all namespaces
- Results are cached in a temporary directory for processing efficiency
- JSON processing via `jq` is memory-efficient even with large clusters
- Large clusters with many namespaces will require more processing time

## Troubleshooting

| Issue | Solution |
|-------|----------|
| `kubectl not found` | Ensure kubectl is installed and in PATH |
| `jq not found` | Install jq: `brew install jq` |
| Empty results | Verify search terms match actual resource names; check namespace access |
| Helm results missing | Verify Helm is installed and you have access to releases |
| Permission denied errors | Ensure your RBAC permissions allow listing all resource types |

## Example Output Analysis

```
Deployment | production | ioi-policy-service
Service | production | ioi-policy-service
ConfigMap | production | app-config
  └─ Contains "ioi-policy-service" in its data
```

This tells you:
- A Deployment named `ioi-policy-service` exists in production
- A Service exposing it exists
- A ConfigMap (possibly with configuration) references it

All three would need to be addressed during decommissioning.

## Sample Result File

See [k8s_search_findings.txt](k8s_search_findings.txt) for a real example output from a previous run (845 lines, 53 unique search terms).

---

# Kubernetes Cleanup & Archive Script

## Overview

`decom_cleanup_and_archive.sh` is a companion script to the discovery tool. It safely deletes resources identified in the findings report, with comprehensive backup and audit logging.

## Purpose

Once you've identified resources to decommission with `decom_matching_objects_report.sh`, this script:

1. **Backs up all matching resources** to YAML files
2. **Creates a compressed archive** of all backups for disaster recovery
3. **Deletes the resources** from your cluster (with confirmation)
4. **Creates an audit log** of all actions taken

## How It Works

### 1. **Parse Findings File**
- Reads `k8s_search_findings.txt` from the discovery script
- Extracts resource types, namespaces, and names
- Validates the file format

### 2. **Backup Phase**
- For each matched resource, exports it to YAML using: `kubectl get <kind> <name> -o yaml`
- Saves backups with descriptive filenames: `Deployment_production_ioi-policy-service.yaml`
- Logs each backup operation

### 3. **Archive Creation**
- Creates a timestamped tar.gz archive containing all backups
- Example: `backup_archive_20260209_143022.tar.gz`
- Archive can be used for complete rollback if needed

### 4. **Confirmation & Deletion**
- Displays backup location before deletion begins
- Requires explicit user confirmation (`type 'YES'`)
- Deletes each resource using `kubectl delete <kind> <name> -n <namespace>`
- Handles both namespaced and cluster-scoped resources

### 5. **Audit Logging**
- Logs every action with timestamps
- Records successes and failures separately
- Includes backup locations and rollback instructions
- Useful for compliance and incident investigation

## Usage

### Prerequisites
- Must have run `decom_matching_objects_report.sh` first
- Must have `k8s_search_findings.txt` in current directory or specify its path
- Requires kubectl access with delete permissions

### Dry-Run Mode (Recommended First Step)
```bash
DRY_RUN=1 ./decom_cleanup_and_archive.sh
```

Shows exactly what would be deleted without making any changes.

### Actual Execution
```bash
./decom_cleanup_and_archive.sh
```

Or with custom findings file:
```bash
./decom_cleanup_and_archive.sh /path/to/findings.txt
```

### Standard Workflow
```bash
# Step 1: Discover resources
./decom_matching_objects_report.sh

# Step 2: Dry-run to preview
DRY_RUN=1 ./decom_cleanup_and_archive.sh

# Step 3: Review and confirm
cat audit_20260209_143022.log

# Step 4: Execute cleanup
./decom_cleanup_and_archive.sh
```

## Output Files

| File | Purpose |
|------|---------|
| `backups_YYYYMMDD_HHMMSS/` | Directory containing all backed-up resources as YAML |
| `backup_archive_YYYYMMDD_HHMMSS.tar.gz` | Compressed archive of all backups |
| `audit_YYYYMMDD_HHMMSS.log` | Complete audit trail of all operations |

## Rollback Instructions

To restore deleted resources:

```bash
# Extract the backup archive
tar -xzf backup_archive_20260209_143022.tar.gz

# Apply all resources
kubectl apply -f backups_20260209_143022/*.yaml
```

## Audit Log Format

```
[2026-02-09 14:30:22 UTC] Backup directory created: backups_20260209_143022
[2026-02-09 14:30:23 UTC] BACKUP: Deployment / production / ioi-policy-service -> backups_20260209_143022/Deployment_production_ioi-policy-service.yaml
[2026-02-09 14:30:24 UTC] ARCHIVE: Created backup_archive_20260209_143022.tar.gz (2.3M)
[2026-02-09 14:30:25 UTC] DELETE: Deployment / production / ioi-policy-service
[2026-02-09 14:30:26 UTC] ======== CLEANUP SESSION COMPLETE ========
[2026-02-09 14:30:26 UTC] Backups: 47 successful, 0 errors
[2026-02-09 14:30:26 UTC] Deletes: 47 successful, 0 errors
```

## Safety Features

| Feature | Description |
|---------|-------------|
| **Dry-Run Mode** | `DRY_RUN=1` previews deletions without executing them |
| **User Confirmation** | Requires typing `YES` to proceed |
| **Automatic Backups** | All resources backed up before deletion |
| **Archive Format** | Compressed tar.gz for easy transport and storage |
| **Audit Trail** | Complete log of every operation with timestamps |
| **Namespace-Aware** | Correctly handles both namespaced and cluster-scoped resources |
| **Error Handling** | Reports backup/delete errors separately |

## Example Execution

```bash
$ ./decom_cleanup_and_archive.sh

========================================
   K8s Resource Cleanup & Backup Tool
========================================

📖 Parsing findings file: ./k8s_search_findings.txt
✓ Found 47 resource(s) to process

===== BACKUP PHASE =====

📦 Backing up: Deployment / production / ioi-policy-service
📦 Backing up: Service / production / ioi-policy-service
[... more backups ...]

✓ Backed up 47 resource(s)

📦 Creating backup archive...
✓ Archive created: backup_archive_20260209_143022.tar.gz

===== DELETION PHASE =====

⚠️  WARNING: About to delete 47 resource(s)!

Backup location: backup_archive_20260209_143022.tar.gz
All resources have been backed up and can be restored with:

  tar -xzf backup_archive_20260209_143022.tar.gz
  kubectl apply -f backups_20260209_143022/*.yaml

Continue with deletion? (type 'YES' to confirm): YES

🗑️  Deleting: Deployment / production / ioi-policy-service
[... more deletions ...]

✅ Cleanup complete!
```

## Troubleshooting

| Issue | Solution |
|-------|----------|
| `Finding file not found` | Ensure `k8s_search_findings.txt` exists or provide path as argument |
| `kubectl: not found` | Ensure kubectl is installed and in PATH |
| `Permission denied` | Verify you have delete permissions in RBAC for those resources |
| `Backup failed` | Check you have read permissions; resource may already be deleted |
| `Delete failed` | Resource may have finalizers preventing deletion; check audit log |

## Advanced: Custom Findings File

```bash
# Use findings from a different report
./decom_cleanup_and_archive.sh /path/to/alternate_findings.txt
```

## Important Notes

- **Permissions**: The script runs with your current kubectl context. Ensure you have delete permissions for target resources.
- **Cascading Deletes**: Some resources have dependencies; deletion order matters. The script handles this, but complex scenarios may need manual cleanup.
- **Immutable Resources**: Resources with `metadata.finalizers` may need manual intervention.
- **Storage**: Keep backup archives in a safe location before decommissioning infrastructure.
- **Compliance**: The audit log is valuable for compliance tracking and incident investigation.
