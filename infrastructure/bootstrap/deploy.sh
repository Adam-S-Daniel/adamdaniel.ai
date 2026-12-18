#!/usr/bin/env bash
# =============================================================================
# deploy.sh — Bootstrap AWS account for adamdaniel.ai CI/CD
# =============================================================================
#
# Thin wrapper around the cms-platform repo's PARAMETERIZED bootstrap stack.
# This site no longer vendors its own CloudFormation template — the template
# (and the deploy logic) are the single source of truth in cms-platform, so a
# fix made there (e.g. the CloudFront ErrorCachingMinTTL=0 fix) flows to every
# consumer site on the next platform_ref bump, instead of having to be applied
# in two places.
#
# How it works (mirrors the repo-wide ".cms-platform/ checkout-at-platform_ref"
# pattern the reusable-workflow callers use — see deploy-preview.yml, which
# `actions/checkout`s the platform repo at inputs.platform_ref into
# .cms-platform/):
#   1. Read platform_repo + platform_ref from platform.lock.
#   2. Check the platform repo out at that ref into .cms-platform/ (a dot-dir
#      Jekyll ignores; already gitignored — never committed).
#   3. Export adamdaniel.ai's site parameters and delegate to the platform's
#      .cms-platform/infrastructure/bootstrap/deploy.sh, which deploys
#      .cms-platform/infrastructure/bootstrap/template.yaml as the
#      `adamdaniel-ai-bootstrap` stack with CAPABILITY_NAMED_IAM.
#
# One-time setup that creates (via the platform template):
#   1. S3 bucket for CloudFormation/SAM deployment artifacts
#   2. Two IAM roles for GitHub Actions, assumed via OIDC (no long-lived keys):
#      adamdaniel-ai-github-actions (production deploy) and
#      adamdaniel-ai-github-actions-preview (preview deploy)
#   3. ACM certs + preview/production CloudFront distributions + Route53 records
# The GitHub OIDC identity provider itself is NOT created here (see below).
#
# Prerequisites:
#   • AWS CLI v2  (aws --version)
#   • git         (to check out the platform repo)
#   • AWS credentials configured (aws configure or IAM role)
#
# Usage:
#   bash infrastructure/bootstrap/deploy.sh
#
# The adamdaniel-ai-bootstrap stack no longer owns this account's GitHub OIDC
# provider: since 2026-12-17 aws-estate's github-oidc-provider stack holds it,
# retained on delete (cms-platform#1343). This wrapper pins
# CREATE_OIDC_PROVIDER=false, as jodidaniel.com's does. Setting it to true
# would ask the stack to create a second provider for the same URL, which IAM
# refuses, so the deploy fails without changing anything.
#
# To roll the admin CSP back to warn-only (it is enforced by default):
#   ADMIN_CSP_MODE=report-only bash infrastructure/bootstrap/deploy.sh
#
# To take the editor back off its own host, admin.<apex> (the default):
#   ADMIN_DOMAIN= bash infrastructure/bootstrap/deploy.sh
#
# This script is idempotent — safe to re-run at any time.
# =============================================================================

set -euo pipefail

# ── Colour output ──────────────────────────────────────────────────────────
BLUE='\033[0;34m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info() { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn() { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error() {
  echo -e "${RED}[ERROR]${NC} $*" >&2
  exit 1
}

# ── Validate prerequisites ─────────────────────────────────────────────────
command -v aws >/dev/null 2>&1 || error "AWS CLI not found. Install: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
command -v git >/dev/null 2>&1 || error "git not found — needed to check out the cms-platform template."

# ── Locate repo root + platform.lock ───────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LOCK_FILE="$REPO_ROOT/platform.lock"
[[ -f "$LOCK_FILE" ]] || error "platform.lock not found at $LOCK_FILE"

# Parse platform_repo + platform_ref out of platform.lock (the same lock the
# reusable-workflow callers pin platform_ref from). Format is `key: value`.
read_lock() {
  # shellcheck disable=SC2016  # awk field refs ($1/$2), not shell expansion.
  awk -v k="$1" '$1==k":" {print $2; exit}' "$LOCK_FILE"
}
PLATFORM_REPO="${PLATFORM_REPO:-$(read_lock platform_repo)}"
PLATFORM_REF="${PLATFORM_REF:-$(read_lock platform_ref)}"
[[ -n "$PLATFORM_REPO" ]] || error "platform_repo not found in $LOCK_FILE"
[[ -n "$PLATFORM_REF" ]] || error "platform_ref not found in $LOCK_FILE"

# ── Check the platform out at platform_ref into .cms-platform/ ──────────────
# Mirrors the workflow pattern (actions/checkout repository=<platform_repo>
# ref=<platform_ref> path=.cms-platform). The dot-dir is gitignored + excluded
# from Jekyll, so it never pollutes the site or the working tree.
PLATFORM_DIR="$REPO_ROOT/.cms-platform"
PLATFORM_URL="${PLATFORM_URL:-https://github.com/${PLATFORM_REPO}.git}"

info "Platform: ${PLATFORM_REPO}@${PLATFORM_REF}"
info "Checking platform out into .cms-platform/ …"
rm -rf "$PLATFORM_DIR"
git clone --quiet --depth 1 --branch "$PLATFORM_REF" "$PLATFORM_URL" "$PLATFORM_DIR" \
  || error "Failed to check out ${PLATFORM_REPO}@${PLATFORM_REF} into .cms-platform/"

PLATFORM_DEPLOY="$PLATFORM_DIR/infrastructure/bootstrap/deploy.sh"
PLATFORM_TEMPLATE="$PLATFORM_DIR/infrastructure/bootstrap/template.yaml"
[[ -f "$PLATFORM_TEMPLATE" ]] || error "Platform bootstrap template missing: $PLATFORM_TEMPLATE"
[[ -f "$PLATFORM_DEPLOY" ]] || error "Platform bootstrap deploy script missing: $PLATFORM_DEPLOY"
success "Platform checked out — deploying from $PLATFORM_TEMPLATE"

# ── adamdaniel.ai site parameters ──────────────────────────────────────────
# These reproduce the live `adamdaniel-ai-bootstrap` stack's parameters exactly.
# Everything else (RESOURCE_PREFIX=adamdaniel-ai, the three bucket names,
# STACK_NAME=adamdaniel-ai-bootstrap, PREVIEW_DOMAIN=*.adamdaniel.ai) derives
# from APEX_DOMAIN inside the platform deploy.sh — see its defaults. HOSTED_ZONE_ID
# is auto-detected from Route53 there if unset, preserving the old behavior.
# CAPABILITY_NAMED_IAM is applied by the platform deploy.sh.
export GITHUB_ORG="${GITHUB_ORG:-Adam-S-Daniel}"
export GITHUB_REPO="${GITHUB_REPO:-adamdaniel.ai}"
export APEX_DOMAIN="${APEX_DOMAIN:-adamdaniel.ai}"
export AWS_REGION="${AWS_REGION:-us-east-1}"
# aws-estate's github-oidc-provider stack owns the provider (cms-platform#1343).
# Pinned, not defaulted: `true` would try to create a second one.
export CREATE_OIDC_PROVIDER=false
# adamdaniel.ai is LIVE at its apex — the platform template gates apex/www A-records
# on CreateApexDnsRecords (DEFAULT false, for pre-go-live sites). Force it true so a
# redeploy never deletes the production apex/www DNS (would take the site offline).
export CREATE_APEX_DNS_RECORDS="${CREATE_APEX_DNS_RECORDS:-true}"
# The admin CSP has been ENFORCED since 2026-10-05. Unset, the platform deploy.sh
# keeps the deployed stack's AdminCspMode; only a new stack gets `report-only`.
# This default states the live mode here and covers a recreated stack. This
# wrapper does not source site-params.env, so the default lives here. Roll back with
# `ADMIN_CSP_MODE=report-only bash infrastructure/bootstrap/deploy.sh`.
export ADMIN_CSP_MODE="${ADMIN_CSP_MODE:-enforce}"
# The editor's own host (cms-platform#517; runbook: cms-platform
# docs/ADMIN-AUTH-SECURITY.md, "Runbook, per site"). Defaulted here because the
# platform script re-sends every parameter: a redeploy without it would ask
# CloudFormation to REMOVE the admin distribution, certificate and record.
# `-` and not `:-` on purpose: an explicitly empty ADMIN_DOMAIN is the rollback
# (`ADMIN_DOMAIN= bash infrastructure/bootstrap/deploy.sh`). The first run with
# this default CREATES the admin host and turns <apex>/admin into a redirect to
# it, so deploy the OAuth proxy with the admin origin in ALLOWED_ORIGINS first
# (runbook step 2).
export ADMIN_DOMAIN="${ADMIN_DOMAIN-admin.${APEX_DOMAIN}}"
# The public pages' Content-Security-Policy (cms-platform v0.1.184; runbook:
# cms-platform docs/ADMIN-AUTH-SECURITY.md, "The public pages' policy"). The
# platform script keeps the deployed stack's values when these are unset, so
# they are recorded here as this site's settings, not as something a redeploy
# needs. `-` and not `:-`: an explicitly empty value clears the deployed one.
# connect-src: where the CloudWatch RUM client reports from the browser.
export PUBLIC_CSP_CONNECT_SRC="${PUBLIC_CSP_CONNECT_SRC-https://dataplane.rum.us-east-1.amazonaws.com https://cognito-identity.us-east-1.amazonaws.com}"
# The policy for /assets/tools/* (the embedded tool apps), measured by loading
# both apps under it: the memory map loads a diagram library from cdnjs; the
# evals explorer loads Google Fonts and reads its results from GitHub.
export TOOL_APPS_CSP="${TOOL_APPS_CSP-default-src 'self'; script-src 'self' 'unsafe-inline' https://cdnjs.cloudflare.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; img-src 'self' data: blob:; font-src 'self' data: https://fonts.gstatic.com; connect-src 'self' https://raw.githubusercontent.com; frame-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'}"
# HOSTED_ZONE_ID passes through if the caller exported it; otherwise the
# platform script auto-detects it from Route53 (same as the old behavior).

# ── Delegate to the platform's bootstrap deploy.sh ─────────────────────────
# It cd's into its own script dir and deploys ./template.yaml (i.e.
# .cms-platform/infrastructure/bootstrap/template.yaml) as the
# adamdaniel-ai-bootstrap stack, then prints the stack outputs + next steps.
exec bash "$PLATFORM_DEPLOY"
