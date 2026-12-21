# Engineering & AI Collaboration Guidelines

## 🎯 Architecture & Intent
- **Context:** Pocket ID runs statelessly on disposable Google Cloud Run
  instances. Application data and uploaded files persist in Neon PostgreSQL
  (`FILE_BACKEND=database`, `DB_CONNECTION_STRING`).
- **Layout:** `deploy.sh` (Cloud Run deployment script),
  `.github/workflows/deploy.yml` (GitHub Actions deployment workflow),
  `.devcontainer/devcontainer.json` (Codespaces dev container config), and
  repository documentation (`README.md`, `CONTRIBUTING.md`, `SECURITY.md`,
  `CODE_OF_CONDUCT.md`, `LICENSE.md`, `OSSMETADATA`).
- **Tooling:** Bash (`deploy.sh`) calling `gcloud run deploy` with the
  upstream container image `ghcr.io/pocket-id/pocket-id:v3` (no Dockerfile or
  local app build), invoked by GitHub Actions using Workload Identity
  Federation.
- **Configuration:** Cloud Run receives app secrets as env vars from Google
  Secret Manager, and CI reads non-secret config from GitHub Actions `vars.*`
  with Workload Identity Federation (no long-lived service account keys). Keep
  credentials and local `.env` files out of Git.

---

## 🤖 AI Agent Instructions
When generating code, refactoring, or planning tasks, you MUST adhere to these technical constraints:

### 1. Coding Style
- **File header:** Use the thorsphere copyright notice and
  `SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0` in source files
  that support comments (see `deploy.sh` for the exact wording). Preserve
  required first lines such as a Bash shebang; place the notice after them.
- **Atomic lines:** Comment each added or changed line that carries behavior
  of its own (a call, assignment, branch, or return). Scaffolding lines do not
  need comments. Use preceding comments where inline comments would break syntax.
- **Naming prefixes:** Identifiers in shared, project-scoped namespaces
  (Secret Manager, IAM) carry an owning-service prefix (`pocketid-` for the
  app's secrets). Names scoped to a single container or repo stay unprefixed;
  GCP tooling env vars use `GOOGLE_` (the full conventions are listed in §2).
  Apply the same pattern to any new resource.

---

### 2. Deliberate Design Decisions — do NOT "fix" these
- **Upstream image only:** `deploy.sh` deploys `ghcr.io/pocket-id/pocket-id:v3`
  directly without a custom `Dockerfile`. Do not add one unless asked.
- **Database file backend:** `FILE_BACKEND=database` keeps uploaded files in
  Neon PostgreSQL because Cloud Run instances are ephemeral. Do not switch to
  local filesystem storage.
- **Single-instance scale-to-zero with startup boost:** `--min-instances=0`,
  `--max-instances=1`, `--cpu=1`, `--memory=512Mi`, and `--cpu-boost` are
  intentional for low-cost stateless hosting with faster cold starts.
- **Public ingress & proxy trust:** `--allow-unauthenticated` and
  `TRUST_PROXY=true` are required because Cloud Run terminates TLS and routes
  public OIDC/web traffic directly to the container on port `1411`.
- **Explicit HTTPS `POCKETID_APP_URL`:** `deploy.sh` requires
  `POCKETID_APP_URL` to be set to a non-placeholder `https://` URL (and strips
  any trailing slash) so OIDC/passkey origins are always valid.
- **Session duration:** `SESSION_DURATION=1440` (minutes) is set explicitly in
  `deploy.sh`.
- **Dedicated runtime service account:** `deploy.sh` passes
  `--service-account="${RUNTIME_SERVICE_ACCOUNT}"`, defaulting to
  `${SERVICE_NAME}@${GOOGLE_PROJECT_ID}.iam.gserviceaccount.com`, instead of
  using the default Compute Engine service account. The runtime service
  account needs `roles/secretmanager.secretAccessor` on the Pocket ID secrets,
  and the CI deploy service account needs `roles/iam.serviceAccountUser` on it.
- **CI auth & concurrency:** `.github/workflows/deploy.yml` uses Workload
  Identity Federation (`id-token: write`, `google-github-actions/auth@v3`)
  rather than static JSON keys, sets `cancel-in-progress: false` so live
  deploys are never interrupted, and caps job runtime at `timeout-minutes: 15`.
- **Naming conventions:**
  - `deploy.sh` & workflow GCP vars/env: `GOOGLE_PROJECT_ID`, `GOOGLE_REGION`.
  - GitHub Actions WIF vars: `GOOGLE_WORKLOAD_PROVIDER`,
    `GOOGLE_SERVICE_ACCOUNT`.
  - App-specific deploy override / var: `POCKETID_APP_URL`.
  - Generic single-service overrides: `SERVICE_NAME`, `IMAGE`,
    `RUNTIME_SERVICE_ACCOUNT`.
  - Secret Manager secrets: `pocketid-encryption-key`, `pocketid-db-url`
    (mapped to container env vars `ENCRYPTION_KEY`, `DB_CONNECTION_STRING`).

---

### 3. Build & Validation
There is no local application test suite or build step. Run the relevant
non-deploying check for the files changed:

- For `deploy.sh`: `bash -n deploy.sh` (and `shellcheck deploy.sh` if
  installed).
- For `.github/workflows/deploy.yml`: validate YAML syntax (e.g.,
  `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/deploy.yml'))"`
  and `actionlint` if installed).
- For `.devcontainer/devcontainer.json`: validate JSON syntax (e.g.,
  `python3 -m json.tool .devcontainer/devcontainer.json > /dev/null`).
- For documentation-only changes, check Markdown links and run
  `git diff --check`.
- Do not run `deploy.sh` or manually dispatch the workflow for local
  validation — both deploy to live GCP infrastructure.
- Automatic deploys require a push to `main` matching the path filter in
  [the deploy workflow](.github/workflows/deploy.yml) (`deploy.sh` or
  `.github/workflows/deploy.yml`). Documentation-only pushes do not trigger
  it; manual `workflow_dispatch` bypasses the path filter.

---

## 🛠️ Human Review & Hardening Process
All AI-generated code requires human review, hardening, and optimization before
submission. This applies to internal development; see [CONTRIBUTING.md](CONTRIBUTING.md)
for the external contribution policy.