#!/usr/bin/env bash
set -euo pipefail

# ========== CONFIG ==========
# Put your search terms here (duplicates are okay; we'll dedupe).
TERMS_RAW=(
  acord-files-analysis-script
  agency-config-service
  agency-config-service
  carrier-integration-entrypoint
  carrier-integration-entrypoint
  carrier-integration-reporting
  carrier-submissions-entrypoint
  carrier-submissions-entrypoint
  data-enrichment
  data-ingestion
  data-processing-pipeline
  data-processing-pipeline
  email-ingestion-entrypoint
  file-ingestion-entrypoint
  frontend-javascript-sdk
  frontend-jewelers-mutual
  frontend-user-admin
  ingestion-config-management-ui
  ingestion-config-service
  internet-of-insurance
  internet-of-insurance
  ioi-action-service
  ioi-action-service
  ioi-addressbook
  ioi-agency-service
  ioi-agency-service
  ioi-apollo
  ioi-carrier-service
  ioi-carrier-service
  ioi-client
  ioi-client
  ioi-documentation
  ioi-documentation
  ioi-email-service
  ioi-email-service
  ioi-industry-service
  ioi-industry-service
  ioi-integrations-service
  ioi-leads-service
  ioi-notes
  ioi-notes
  ioi-notification-service
  ioi-plugin-service
  ioi-plugin-service
  ioi-policy-service
  ioi-policy-service
  ioi-proxy
  ioi-public-api
  ioi-question-service
  ioi-quote-service
  ioi-quote-service
  ioi-report-service
  ioi-rules-engine
  ioi-rules-engine
  ioi-scheduler-service
  ioi-scheduler-service
  ioi-small-commercial
  ioi-storefront-service
  ioi-storefront-service
  ioi-submission-service
  ioi-submission-service
  ioi-to-copper-sync
  ioi-verisk-importer
  ioi-websocket-notification
  ioi-websocket-notification
  ocr-library-utils
  ocr-ui
  payment-service
  pipeline-validator
  service-acroform
  service-ocr
  starter-python-app
  streaming-pipeline
  values-yaml-packager
)

OUT_FILE="k8s_search_findings.txt"
TMP_DIR="$(mktemp -d)"
# ============================

echo "Working dir: $TMP_DIR"
echo "All results will be written to: $OUT_FILE"
: > "$OUT_FILE"

# Dedupe and normalize terms (lowercase)
mapfile -t TERMS < <(printf "%s\n" "${TERMS_RAW[@]}" | awk 'NF' | tr '[:upper:]' '[:lower:]' | sort -u)

if ! command -v kubectl >/dev/null 2>&1; then
  echo "kubectl not found in PATH" >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "jq not found in PATH (required)" >&2
  exit 1
fi

HAVE_HELM=0
if command -v helm >/dev/null 2>&1; then
  HAVE_HELM=1
fi

timestamp() { date +"%Y-%m-%d %H:%M:%S %Z"; }

echo "======== K8s Multi-Search Report ========" >> "$OUT_FILE"
echo "Generated: $(timestamp)" >> "$OUT_FILE"
echo "=========================================" >> "$OUT_FILE"
echo "" >> "$OUT_FILE"

echo "Search terms (${#TERMS[@]} unique):" | tee -a "$OUT_FILE"
printf " - %s\n" "${TERMS[@]}" | tee -a "$OUT_FILE"
echo "" | tee -a "$OUT_FILE"

# Get resource kinds
echo "Enumerating API resources..."
mapfile -t NS_KINDS < <(kubectl api-resources --verbs=list --namespaced -o name 2>/dev/null | sort -u)
mapfile -t CLUSTER_KINDS < <(kubectl api-resources --verbs=list --namespaced=false -o name 2>/dev/null | sort -u)

echo "" | tee -a "$OUT_FILE"
echo "===== Kubernetes Resources (all namespaces) =====" | tee -a "$OUT_FILE"

# Function: search a kubectl JSON list for a term and print matched items kind|ns|name
# $1: resource kind, $2: json file, $3: term (already lowercase)
emit_matches_from_json() {
  local kind="$1" jf="$2" term="$3"
  # We lower-case text by using jq's ascii_downcase on the entire object stringified.
  # Select items where stringified object contains the term case-insensitively.
  jq -r --arg t "$term" --arg k "$kind" '
    .items[]
    | select( (tostring | ascii_downcase) | contains($t) )
    | "\($k)|\(.metadata.namespace // "-")|\(.metadata.name)"
  ' "$jf" 2>/dev/null || true
}

# Namespaced kinds
for kind in "${NS_KINDS[@]}"; do
  jsonf="$TMP_DIR/ns_${kind//\//_}.json"
  if kubectl get "$kind" -A -o json >"$jsonf" 2>/dev/null; then
    for term in "${TERMS[@]}"; do
      emit_matches_from_json "$kind" "$jsonf" "$term" >> "$TMP_DIR/k8s_raw_matches.txt" || true
    done
  fi
done

# Cluster-scoped kinds
for kind in "${CLUSTER_KINDS[@]}"; do
  jsonf="$TMP_DIR/cluster_${kind//\//_}.json"
  if kubectl get "$kind" -o json >"$jsonf" 2>/dev/null; then
    for term in "${TERMS[@]}"; do
      emit_matches_from_json "$kind" "$jsonf" "$term" >> "$TMP_DIR/k8s_raw_matches.txt" || true
    done
  fi
done

# Deduplicate and sort matches
if [ -f "$TMP_DIR/k8s_raw_matches.txt" ]; then
  sort -u "$TMP_DIR/k8s_raw_matches.txt" > "$TMP_DIR/k8s_matches.txt"
  if [ -s "$TMP_DIR/k8s_matches.txt" ]; then
    echo "" >> "$OUT_FILE"
    echo "----- Matching Kubernetes objects -----" >> "$OUT_FILE"
    echo "Format: KIND | NAMESPACE | NAME" >> "$OUT_FILE"
    cat "$TMP_DIR/k8s_matches.txt" >> "$OUT_FILE"
  else
    echo "No Kubernetes matches found." | tee -a "$OUT_FILE"
  fi
else
  echo "No Kubernetes matches found." | tee -a "$OUT_FILE"
fi

# Helm search (if helm available)
if [ "$HAVE_HELM" -eq 1 ]; then
  echo "" | tee -a "$OUT_FILE"
  echo "===== Helm Releases =====" | tee -a "$OUT_FILE"

  # Search in release list (namespaces + names)
  mapfile -t HELM_LS < <(helm ls -A 2>/dev/null | tail -n +2 || true)

  # a) Matches in helm ls output (release names / namespaces)
  if ((${#HELM_LS[@]})); then
    : > "$TMP_DIR/helm_matches_names.txt"
    while IFS= read -r line; do
      lc=$(echo "$line" | tr '[:upper:]' '[:lower:]')
      for term in "${TERMS[@]}"; do
        if grep -q "$term" <<< "$lc"; then
          echo "$line" >> "$TMP_DIR/helm_matches_names.txt"
          break
        fi
      done
    done < <(printf "%s\n" "${HELM_LS[@]}")

    if [ -s "$TMP_DIR/helm_matches_names.txt" ]; then
      echo "" >> "$OUT_FILE"
      echo "----- Helm ls matches (release row contains term) -----" >> "$OUT_FILE"
      sort -u "$TMP_DIR/helm_matches_names.txt" >> "$OUT_FILE"
    fi

    # b) Search rendered manifests to find deep references
    : > "$TMP_DIR/helm_manifest_matches.txt"
    # Get release names only
    while IFS= read -r rel; do
      [ -z "$rel" ] && continue
      ns=$(helm status "$rel" -A -o json 2>/dev/null | jq -r '.namespace // empty')
      if [ -z "$ns" ]; then
        # Try each ns from helm ls output if not in status (older Helm)
        ns=$(helm ls -A | awk -v r="$rel" '$0 ~ r {print $2; exit}')
      fi
      manf="$TMP_DIR/helm_${rel}_manifest.txt"
      if helm get manifest "$rel" ${ns:+-n "$ns"} > "$manf" 2>/dev/null; then
        lcfile="$TMP_DIR/helm_${rel}_manifest.lc.txt"
        tr '[:upper:]' '[:lower:]' < "$manf" > "$lcfile"
        for term in "${TERMS[@]}"; do
          if grep -q "$term" "$lcfile"; then
            echo "RELEASE=${rel} NAMESPACE=${ns:-unknown}" >> "$TMP_DIR/helm_manifest_matches.txt"
            grep -n "$term" "$lcfile" | sed "s|^|  line |"
          fi
        done
      fi
    done < <(helm ls -A -q 2>/dev/null | sort -u)

    if [ -s "$TMP_DIR/helm_manifest_matches.txt" ]; then
      echo "" >> "$OUT_FILE"
      echo "----- Helm rendered manifest matches -----" >> "$OUT_FILE"
      cat "$TMP_DIR/helm_manifest_matches.txt" >> "$OUT_FILE"
    fi
  else
    echo "No Helm releases found (or no access)." | tee -a "$OUT_FILE"
  fi
else
  echo "" | tee -a "$OUT_FILE"
  echo "Helm not found in PATH; skipping Helm checks." | tee -a "$OUT_FILE"
fi

# Final dedupe pass on the whole report (to be safe)
tmp_final="$TMP_DIR/final.txt"
awk 'BEGIN{prev=""} {if(!seen[$0]++){print}}' "$OUT_FILE" > "$tmp_final" && mv "$tmp_final" "$OUT_FILE"

echo ""
echo "✅ Done. Results saved to: $OUT_FILE"
echo "Tip: open it with 'less -S k8s_search_findings.txt' or attach it to your decom PR."
