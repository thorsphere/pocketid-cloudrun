#!/usr/bin/env bash
#
# Required Notice: Copyright (c) 2026 thorsphere (https://thorsphere.com)
#
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Use is governed by the PolyForm Noncommercial License 1.0.0 that can be
# found in the LICENSE.md file. Any use not permitted by the license requires a separate license.
#
# Deploy Pocket ID to Google Cloud Run backed by Neon PostgreSQL.
#

# Exit on error, undefined variables, and failed pipeline stages.
set -euo pipefail

# Verify gcloud CLI is available before reading config or deploying.
command -v gcloud >/dev/null 2>&1 || { echo "Error: gcloud CLI is required." >&2; exit 1; }

# Resolve target GCP project from env var or active gcloud config.
GOOGLE_PROJECT_ID="${GOOGLE_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null || true)}"
# Fail fast when no GCP project is configured or when gcloud reports "(unset)".
if [[ -z "${GOOGLE_PROJECT_ID}" || "${GOOGLE_PROJECT_ID}" == "(unset)" ]]; then
  echo "Error: GOOGLE_PROJECT_ID is not set and no active gcloud project was found." >&2
  exit 1
fi

# Resolve deployment region, service name, and container image overrides.
GOOGLE_REGION="${GOOGLE_REGION:-us-central1}"
SERVICE_NAME="${SERVICE_NAME:-pocketid}"
IMAGE="${IMAGE:-ghcr.io/pocket-id/pocket-id:v3}"
# Default the Cloud Run runtime service account to match the service name in the target project.
RUNTIME_SERVICE_ACCOUNT="${RUNTIME_SERVICE_ACCOUNT:-${SERVICE_NAME}@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com}"

# Require an explicit HTTPS app URL so OIDC/passkey origins are not deployed with a placeholder.
POCKETID_APP_URL="${POCKETID_APP_URL:-}"
if [[ -z "${POCKETID_APP_URL}" || "${POCKETID_APP_URL}" == "https://auth.example.com" ]]; then
  echo "Error: Set POCKETID_APP_URL to your public HTTPS URL (e.g. https://id.yourdomain.com)." >&2
  exit 1
fi
# Ensure POCKETID_APP_URL uses HTTPS as expected behind Cloud Run TLS termination.
if [[ "${POCKETID_APP_URL}" != https://* ]]; then
  echo "Error: POCKETID_APP_URL must start with https:// (got: ${POCKETID_APP_URL})." >&2
  exit 1
fi
# Strip a trailing slash to avoid mismatched OIDC redirect/origin URLs.
POCKETID_APP_URL="${POCKETID_APP_URL%/}"

# Deploy the stateless Pocket ID container with secrets injected from Secret Manager.
gcloud run deploy "${SERVICE_NAME}" \
  --project="${GOOGLE_PROJECT_ID}" \
  --region="${GOOGLE_REGION}" \
  --image="${IMAGE}" \
  --service-account="${RUNTIME_SERVICE_ACCOUNT}" \
  --port=1411 \
  --allow-unauthenticated \
  --min-instances=0 \
  --max-instances=1 \
  --cpu=1 \
  --memory=512Mi \
  --cpu-boost \
  --set-env-vars="APP_URL=${POCKETID_APP_URL},TRUST_PROXY=true,FILE_BACKEND=database,SESSION_DURATION=1440" \
  --set-secrets="ENCRYPTION_KEY=pocketid-encryption-key:latest,DB_CONNECTION_STRING=pocketid-db-url:latest"
