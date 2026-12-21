# pocketid-cloudrun

![GitHub release (latest by date)](https://img.shields.io/github/v/release/thorsphere/pocketid-cloudrun)
![GitHub Top Language](https://img.shields.io/github/languages/top/thorsphere/pocketid-cloudrun)
![OSS Lifecycle](https://img.shields.io/osslifecycle/thorsphere/pocketid-cloudrun)

---

Stateless deployment setup for running Pocket ID on Google Cloud Run backed by Neon PostgreSQL.

---

Deploy Pocket ID on Google Cloud Run with Neon PostgreSQL for persistent state
and file storage. Cloud Run deploys the upstream
`ghcr.io/pocket-id/pocket-id:v3` image directly, no custom `Dockerfile` or
build pipeline required. Cloud Run reads the two app secrets from Secret
Manager when an instance starts; keep their values out of Git.

[Prerequisites](#prerequisites) · [One-time setup](#one-time-setup) ·
[First deployment](#first-deployment) · [Day-2 operations](#day-2-operations)

---

## Features

- **Upstream image directly**: deploys `ghcr.io/pocket-id/pocket-id:v3`
  without a custom `Dockerfile`, Cloud Build, or Artifact Registry.
- **Stateless by design**: users, OIDC clients, passkeys, and uploaded files
  (`FILE_BACKEND=database`) persist in Neon PostgreSQL; Cloud Run instances
  are ephemeral and disposable.
- **Low-cost scale-to-zero**: `--min-instances=0`, `--max-instances=1`,
  `--cpu=1`, `--memory=512Mi`, and `--cpu-boost` for faster cold starts.
- **Cloud Run-native networking**: serves on port `1411` with
  `--allow-unauthenticated`, `TRUST_PROXY=true`, and an explicit `https://`
  `POCKETID_APP_URL` for valid OIDC and passkey origins.
- **Least-privilege runtime identity**: uses a dedicated Cloud Run runtime
  service account (`pocketid@<project>.iam.gserviceaccount.com`) with
  `roles/secretmanager.secretAccessor` scoped to the two Pocket ID secrets.
- **Push-to-deploy CI/CD**: GitHub Actions deploys to Cloud Run on relevant
  pushes to `main`, authenticated through Workload Identity Federation (no
  long-lived JSON keys); doc-only changes do not trigger a run.
- **One script, local and CI**: `deploy.sh` runs the exact same deployment
  from a local machine or from GitHub Actions.

---

## How it works

```mermaid
flowchart LR
    push["git push (main)"] --> gha["GitHub Actions"]
    gha --> cr["Cloud Run"]
    ghcr["GHCR (pocket-id:v3)"] --> cr
    sm[("Secret Manager")] --> cr
    cr <--> neon[("Neon PostgreSQL")]
```

| Piece | Where it lives |
|---|---|
| Container image | Upstream `ghcr.io/pocket-id/pocket-id:v3` (overridable via `IMAGE`) |
| Runtime configuration | Cloud Run env vars set by `deploy.sh` (`APP_URL`, `TRUST_PROXY`, `FILE_BACKEND`, `SESSION_DURATION`) |
| Secrets | GCP Secret Manager, attached as env vars at deploy time (`ENCRYPTION_KEY`, `DB_CONNECTION_STRING`) |
| Persistent state & uploaded files | Neon PostgreSQL (`FILE_BACKEND=database`) |
| Ephemeral disk | Unused for durable state — instances scale to zero and are disposable |

---

## Repository layout

| Path | Purpose |
|---|---|
| `deploy.sh` | Deploys Pocket ID to Cloud Run (run locally and by CI) |
| `.github/workflows/deploy.yml` | Deploys to Cloud Run on push to `main` (or manual dispatch) |
| `.devcontainer/devcontainer.json` | GitHub Codespaces dev container configuration |
| `AGENTS.md` | Engineering and AI collaboration guidelines |

---

## Environment variables

Everything the deployment needs, in one place. **Actions** values live in the
GitHub repository settings, **Cloud Run** secrets live in Secret Manager and
are attached to the service by `deploy.sh`, and runtime env vars are set
directly by `deploy.sh`.

### GitHub Actions — repository variables

*Settings → Secrets and variables → Actions → Variables.* All five are
identifiers or public configuration, not credentials, so plain repo variables
are fine (the trust boundary is the WIF attribute condition that pins the
repository):

| Name | Value |
|---|---|
| `GOOGLE_WORKLOAD_PROVIDER` | `projects/${PROJECT_NUM}/locations/global/workloadIdentityPools/github-actions/providers/github-pocketid` |
| `GOOGLE_SERVICE_ACCOUNT` | `github-actions-deployer@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com` |
| `GOOGLE_PROJECT_ID` | your GCP project id |
| `GOOGLE_REGION` | e.g. `us-central1` |
| `POCKETID_APP_URL` | your public HTTPS URL, e.g. `https://id.yourdomain.com` |

> Values are literal strings to paste — GitHub Variables do **not** expand
> `${...}`. Where a value shows `${PROJECT_NUM}` or `${GOOGLE_PROJECT_ID}`,
> substitute your real project number / project id (step 4b prints the exact
> `GOOGLE_SERVICE_ACCOUNT` email).

### Cloud Run — runtime env vars (Secret Manager)

`deploy.sh` maps these two secrets to runtime env vars. Create them in
[step 3](#3-secret-manager-and-runtime-service-account). Secret Manager names
use the project-scoped `pocketid-` prefix; Pocket ID's env var names stay
unprefixed.

| Env var | Secret name | Content |
|---|---|---|
| `ENCRYPTION_KEY` | `pocketid-encryption-key` | `openssl rand -base64 32` (encrypts sensitive data at rest) |
| `DB_CONNECTION_STRING` | `pocketid-db-url` | full `postgresql://...` Neon connection string (step 1) |

For additional runtime settings, use `gcloud run services update` with
`--update-env-vars` for plain values or `--update-secrets` for Secret Manager
references. Add any extra mappings that must survive scripted deploys to
`--set-env-vars` or `--set-secrets` in `deploy.sh`, which replaces the
service's env var and secret mappings on each deploy.

### Cloud Run — runtime env vars (set by `deploy.sh`)

| Name | Value | Note |
|---|---|---|
| `APP_URL` | `${POCKETID_APP_URL}` | public `https://` URL (trailing slash stripped) used for OIDC and passkey origins |
| `TRUST_PROXY` | `true` | required behind Cloud Run's TLS-terminating reverse proxy |
| `FILE_BACKEND` | `database` | stores uploaded files (avatars, logos) in PostgreSQL instead of ephemeral disk |
| `SESSION_DURATION` | `1440` | session lifetime in minutes (24 hours) |

### Variables and overrides for `deploy.sh`

| Name | Default | Purpose |
|---|---|---|
| `POCKETID_APP_URL` | *(required)* | Public `https://` URL for Pocket ID (cannot be empty or `https://auth.example.com`) |
| `GOOGLE_PROJECT_ID` | active `gcloud` project | Target GCP project |
| `GOOGLE_REGION` | `us-central1` | Cloud Run region |
| `SERVICE_NAME` | `pocketid` | Cloud Run service name |
| `IMAGE` | `ghcr.io/pocket-id/pocket-id:v3` | Container image to deploy |
| `RUNTIME_SERVICE_ACCOUNT` | `${SERVICE_NAME}@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com` | Dedicated Cloud Run runtime service account |

---

## Prerequisites

- A GCP project with billing. This guide works two ways to choose from:
  - **CLI (`gcloud`)**: every step is shown as a command. Install the
    [Google Cloud SDK](https://cloud.google.com/sdk/docs/install) and
    authenticate:

    ```bash
    gcloud auth login
    gcloud config set project your-gcp-project
    ```

  - **GCP Console (manual)**: use the browser for cloud setup and generate
    secret values locally with `openssl`. Each setup step that shows `gcloud`
    commands also has an **"Or manually in the GCP Console"** walkthrough right
    below it — follow those instead. Two numbers appear throughout the console
    steps: the **project id** and the **project number** (console: *IAM & Admin
    → Settings*). The first deploy itself can also be done without `gcloud` by
    pushing to `main` or running the GitHub Actions workflow manually.

- A [Neon](https://neon.tech) PostgreSQL database.
- A public HTTPS URL for Pocket ID (either a custom domain mapped to Cloud Run
  or the Cloud Run `*.run.app` service URL — note that changing `APP_URL` later
  invalidates existing passkeys bound to the old origin).
- This repository pushed to GitHub (needed for the CI deploy path).

CLI users: set these once per shell; the commands below use them (console
users just note the values, `PROJECT_NUM` is the project number from
*IAM & Admin → Settings*):

```bash
export GOOGLE_PROJECT_ID=your-gcp-project
export GOOGLE_REGION=us-central1
export PROJECT_NUM=$(gcloud projects describe "$GOOGLE_PROJECT_ID" --format='value(projectNumber)')
```

---

## One-time setup

### 1. Neon PostgreSQL

1. Create a Neon project (free tier is sufficient) in a region close to
   `GOOGLE_REGION` to minimize query latency.
2. Create a database (or use the default `neondb`) and a role with full
   privileges on it.
3. Copy the **pooled** or **direct** PostgreSQL connection string with TLS
   enabled, for example:

   ```text
   postgresql://USER:PASS@ep-example.us-east-2.aws.neon.tech/neondb?sslmode=require
   ```

 You will store this string in Secret Manager in
   step 3.

### 2. Enable the APIs

```bash
gcloud services enable --project "$GOOGLE_PROJECT_ID" \
  run.googleapis.com secretmanager.googleapis.com \
  iamcredentials.googleapis.com
```

Or manually in the **GCP Console**: open *APIs & Services → Library*
([console.cloud.google.com/apis/library](https://console.cloud.google.com/apis/library)),
select the project at the top, search each API by its console name, and click
**Enable**:

| gcloud identifier | Console name |
|---|---|
| `run.googleapis.com` | Cloud Run Admin API |
| `secretmanager.googleapis.com` | Secret Manager API |
| `iamcredentials.googleapis.com` | IAM Service Account Credentials API |

(Enabling APIs needs Owner/Editor or `roles/serviceusage.serviceUsageAdmin`
on the project; a greyed-out **Enable** button means missing permission.)

### 3. Secret Manager and runtime service account

Create the dedicated runtime service account that Cloud Run will run as
(defaults to `pocketid@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com`):

```bash
gcloud iam service-accounts create pocketid \
  --project "$GOOGLE_PROJECT_ID" --display-name="Pocket ID Cloud Run runtime"

RUNTIME_SA="pocketid@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com"
```

Create the two secrets and add their first versions:

| Secret | Content |
|---|---|
| `pocketid-encryption-key` | `openssl rand -base64 32` |
| `pocketid-db-url` | full `postgresql://...` Neon connection string from step 1 |

```bash
create_secret() {
  gcloud secrets create "$1" --replication-policy=automatic --project "$GOOGLE_PROJECT_ID"
  printf '%s' "$2" | gcloud secrets versions add "$1" --data-file=- --project "$GOOGLE_PROJECT_ID"
}

read -r -s -p 'Neon PostgreSQL connection string: ' db_url; printf '\n'
create_secret pocketid-db-url "$db_url"
unset db_url
create_secret pocketid-encryption-key "$(openssl rand -base64 32)"
```

Grant the **Cloud Run runtime service account** read access to both secrets
(without this the revision fails at startup):

```bash
for s in pocketid-encryption-key pocketid-db-url; do
  gcloud secrets add-iam-policy-binding "$s" --project "$GOOGLE_PROJECT_ID" \
    --member="serviceAccount:${RUNTIME_SA}" \
    --role="roles/secretmanager.secretAccessor"
done
```

Or manually in the **GCP Console** — three parts:

**Create the runtime service account**: open *IAM & Admin → Service Accounts* →
**CREATE SERVICE ACCOUNT** → ID `pocketid` (skip the optional project-level
role grants).

**Create the secrets**: open *Secret Manager*, click **+ CREATE SECRET**, set
the name (`pocketid-encryption-key`, then `pocketid-db-url`), paste the value
(run `openssl rand -base64 32` locally for `pocketid-encryption-key`), leave
replication as *Google-managed* → **CREATE**.

**Grant access**: open each secret → *Permissions* tab → **+ GRANT ACCESS** →
principal `pocketid@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com` → role
**Secret Manager Secret Accessor** → **SAVE**. Repeat for both secrets.

> `deploy.sh` attaches these exact secret names to the service. If you rename
> one, update the `--set-secrets` list in `deploy.sh` too.

### 4. GitHub Actions deployer (Workload Identity Federation)

No long-lived JSON keys: GitHub's OIDC token is exchanged for short-lived
credentials, restricted to this one repository.

```bash
# 4a. Pool + provider (replace OWNER/REPO with your GitHub owner/repo)
# Skip creating the pool if "github-actions" already exists in this project.
gcloud iam workload-identity-pools create github-actions \
  --location=global --project "$GOOGLE_PROJECT_ID" --display-name="GitHub Actions"

gcloud iam workload-identity-pools providers create-oidc github-pocketid \
  --workload-identity-pool=github-actions --location=global --project "$GOOGLE_PROJECT_ID" \
  --display-name="GitHub (Pocket ID)" \
  --issuer-uri="https://token.actions.githubusercontent.com" \
  --attribute-mapping="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner" \
  --attribute-condition="assertion.repository=='OWNER/REPO'"

# 4b. Deployer service account + allow GitHub to impersonate it
gcloud iam service-accounts create github-actions-deployer \
  --project "$GOOGLE_PROJECT_ID" --display-name="GitHub Actions deployer"

DEPLOYER_SA="github-actions-deployer@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com"
printf 'GOOGLE_SERVICE_ACCOUNT=%s\n' "$DEPLOYER_SA"

gcloud iam service-accounts add-iam-policy-binding "$DEPLOYER_SA" \
  --project "$GOOGLE_PROJECT_ID" --role="roles/iam.workloadIdentityUser" \
  --member="principalSet://iam.googleapis.com/projects/${PROJECT_NUM}/locations/global/workloadIdentityPools/github-actions/attribute.repository/OWNER/REPO"

# 4c. What the deployer may do
for role in roles/run.admin roles/serviceusage.serviceUsageConsumer; do
  gcloud projects add-iam-policy-binding "$GOOGLE_PROJECT_ID" \
    --member="serviceAccount:${DEPLOYER_SA}" --role="$role"
done

# Allow the deployer to attach the dedicated Cloud Run runtime identity.
gcloud iam service-accounts add-iam-policy-binding \
  "pocketid@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com" \
  --project "$GOOGLE_PROJECT_ID" --role="roles/iam.serviceAccountUser" \
  --member="serviceAccount:${DEPLOYER_SA}"
```

Or manually in the **GCP Console** — three parts:

**4a. Pool + provider** — open *IAM & Admin → Workload Identity Federation* →
**CREATE POOL** (name `github-actions`, or reuse an existing one), then in the
pool → **ADD PROVIDER** → **OpenID Connect (OIDC)**: provider name
`github-pocketid`, issuer URL `https://token.actions.githubusercontent.com`,
and under *Provider attributes* set the mapping:
- `google.subject=assertion.sub`
- `attribute.actor=assertion.actor`
- `attribute.repository=assertion.repository`
- `attribute.repository_owner=assertion.repository_owner`

plus the attribute condition `assertion.repository=='OWNER/REPO'` (replace
`OWNER/REPO` with your GitHub owner/repo).

**4b. Deployer SA + impersonation** — open *IAM & Admin → Service Accounts* →
**CREATE SERVICE ACCOUNT** (ID `github-actions-deployer`; skip the optional
role grants in the wizard — 4c adds them). Then on the new account's
*Principals with access* tab → **+ GRANT ACCESS** → paste the principal
`principalSet://iam.googleapis.com/projects/${PROJECT_NUM}/locations/global/workloadIdentityPools/github-actions/attribute.repository/OWNER/REPO`
and pick role **Workload Identity User** → **SAVE**.

**4c. Roles** — open *IAM & Admin → IAM*, click **+ GRANT ACCESS**, paste
`github-actions-deployer@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com` into
*New principals*, and grant **Cloud Run Admin** and **Service Usage Consumer**.
Then open the `pocketid` runtime account in *IAM & Admin → Service Accounts*
and grant the deployer **Service Account User** on that account.

> **Role cheat-sheet** (which role does what):
>
> | Role | Scope | Needed for |
> |---|---|---|
> | Cloud Run Admin | Project | `gcloud run deploy` |
> | Service Usage Consumer | Project | use enabled project services (`serviceusage.services.use`) |
> | Service Account User | `pocketid` runtime SA | attach the runtime service account to Cloud Run |
>
> The deployer does **not** need access to Secret Manager values — only the
> `pocketid` runtime service account reads them (step 3).

### 5. GitHub repository configuration

*Settings → Secrets and variables → Actions → Variables*, add these five
(values from step 4); no repository secrets are needed:

| Variable | Value |
|---|---|
| `GOOGLE_WORKLOAD_PROVIDER` | `projects/${PROJECT_NUM}/locations/global/workloadIdentityPools/github-actions/providers/github-pocketid` |
| `GOOGLE_SERVICE_ACCOUNT` | `github-actions-deployer@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com` |
| `GOOGLE_PROJECT_ID` | your project id |
| `GOOGLE_REGION` | `us-central1` (or your region) |
| `POCKETID_APP_URL` | your public HTTPS URL, e.g. `https://id.yourdomain.com` |

---

## First deployment

Either run the script locally:

```bash
POCKETID_APP_URL="https://id.yourdomain.com" ./deploy.sh
```

or push to `main` with a change to `deploy.sh` or
`.github/workflows/deploy.yml`. After completing steps 1–5, use **Actions →
deploy → Run workflow** to deploy without a matching push. A README-only push
does not deploy. Both deployment paths deploy to the live Cloud Run service;
neither is a dry run.

When it finishes:

1. **Map your custom domain** (if using one for `POCKETID_APP_URL`) to the
   `pocketid` Cloud Run service (*Cloud Run → Domain mappings* or behind a load
   balancer) and wait for DNS and the managed TLS certificate to become active
   (typically ~10–15 minutes).
2. **Verify OIDC discovery** by opening
   `${POCKETID_APP_URL}/.well-known/openid-configuration` and confirming
   `"issuer"` matches `${POCKETID_APP_URL}`.
3. **Create the initial admin account immediately** by opening
   `${POCKETID_APP_URL}` (it redirects to `/signup/setup`). Do **not** complete
   setup on the temporary `*.run.app` URL, because passkeys are bound to the
   origin. Until the admin account exists, anyone who can reach the URL can
   claim the instance.
4. **Add a second/backup passkey** under **My account → Passkeys** on another
   device or password manager so you cannot lock yourself out of the admin
   account.
5. **Configure your OIDC clients and users** from the Pocket ID admin
   dashboard.

---

## Day-2 operations

**Rotate `DB_CONNECTION_STRING`** — no redeploy of the script is needed, just a
new secret version and revision:

```bash
read -r -s -p 'New Neon PostgreSQL connection string: ' db_url; printf '\n'
printf '%s' "$db_url" | gcloud secrets versions add pocketid-db-url --data-file=- --project "$GOOGLE_PROJECT_ID"
unset db_url
gcloud run services update pocketid --project "$GOOGLE_PROJECT_ID" \
  --region "$GOOGLE_REGION" --revision-suffix="db-$(date -u +%Y%m%d%H%M%S)" \
  --update-secrets=DB_CONNECTION_STRING=pocketid-db-url:latest
```

Cloud Run reads `:latest` when each instance starts; already-running instances
do not pick up changes. Verify the new revision is serving traffic before
revoking the old database credentials.

> **Do not casually rotate `pocketid-encryption-key`:** Pocket ID uses
> `ENCRYPTION_KEY` to decrypt stored secrets in PostgreSQL. Rotating it without
> re-encrypting existing database values will break decryption of stored data.

**Upgrade Pocket ID** — `deploy.sh` deploys `ghcr.io/pocket-id/pocket-id:v3` by
default. To pick up a newer patch release on the `v3` tag, re-run the workflow
(**Actions → deploy → Run workflow**) or run `./deploy.sh`. To pin a specific
version or move to a new major tag, update `IMAGE` in `deploy.sh` and push to
`main`.

**Logs**:

```bash
gcloud logging read 'resource.type="cloud_run_revision" AND resource.labels.service_name="pocketid"' \
  --project "$GOOGLE_PROJECT_ID" --limit=50
```

---

## Known Limitations

- **Cold starts with scale-to-zero**: `--min-instances=0` keeps idle cost near
  zero, but the first request after an idle period incurs a Cloud Run cold
  start (mitigated by `--cpu-boost`) and potentially a Neon compute wake-up if
  Neon also scales to zero.
- **Single instance, single region**: `--max-instances=1` in one region avoids
  multi-instance coordination overhead and caps cost, with no multi-region
  failover.
- **Passkeys are bound to `APP_URL`**: WebAuthn/passkey credentials are tied to
  the domain in `POCKETID_APP_URL`. Changing the domain later requires users to
  re-register passkeys.
- **Floating `:v3` image tag by default**: `IMAGE` defaults to
  `ghcr.io/pocket-id/pocket-id:v3`, so redeploying picks up new `v3.x`
  releases automatically. Pin a specific release tag or digest if you need
  strictly reproducible rollouts.
- **Neon free-tier limits**: Neon's free tier has compute-hour and storage
  quotas and scales compute to zero when idle. Upgrade your Neon plan if you
  need always-on compute or point-in-time recovery beyond the free tier.

---

## ⚖️ License & Commercial Usage

Required Notice: Copyright (c) 2026 thorsphere (https://thorsphere.com)

This project is publicly available under the [PolyForm Noncommercial License 1.0.0](LICENSE.md) (`PolyForm-Noncommercial-1.0.0`). That license permits noncommercial purposes and certain uses by qualifying organizations. If your intended use is not permitted by the public license, contact thorsphere for a separate license.

### 💼 Commercial Licensing & Inquiries

To purchase a commercial license or discuss custom terms, please reach out directly:

- 📩 **Contact:** business at thorsphere dot com
- 💬 **Response Time:** Usually within a couple of business days.

*Please include your company name and a brief overview of your use case so I can provide the right licensing details.*
