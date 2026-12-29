# Detail behind AGENTS.md

Text that [`AGENTS.md`](../../AGENTS.md) keeps only in short form, so it costs less context in every
session. Each block is copied as it stood; only relative link targets are adjusted for this folder.
Where this page and `AGENTS.md` differ, `AGENTS.md` is the rule.

## Preview subdomains

Each PR gets its own subdomain under `*.adamdaniel.ai`; a single preview
CloudFront distribution serves the whole preview bucket, and a pair of
CloudFront Functions maps `Host: preview-pr${N}...` to the S3 key prefix
`/pr-${N}/` and back, so preview and prod share one root-relative URL structure
(no `/pr-N/` in any visible URL). The platform's **preview-environments** skill has
the mechanics.

## GitHub Actions secrets

| Secret | Source | Used by |
| --- | --- | --- |
| `MASTODON_ACCESS_TOKEN` | hachyderm.io → Preferences → Development → New application, scopes `profile` + `read:statuses` + `write:statuses` (`read:statuses` is what the duplicate check needs; without it the leg fails with an `::error::`) | the platform's `cross-post.yml` reusable, via this repo's thin caller of the same name. Optional: unset prints a `::warning::` and skips the Mastodon leg (exit 0) rather than failing the run; the Substack Markdown artifact is still produced |
| `LINKEDIN_ACCESS_TOKEN` | LinkedIn developer portal token generator (app on a Company Page, products Share on LinkedIn + Sign In with LinkedIn using OpenID Connect), scopes `openid profile w_member_social`; lives 60 days, no refresh | the same `cross-post.yml` caller's LinkedIn leg. Optional: unset skips the leg with a `::warning::`. Record its mint date in the repo **variable** `LINKEDIN_TOKEN_MINTED` (YYYY-MM-DD); the weekly scheduled run goes red from day 50. Rotation: the platform's `docs/CROSS-POSTING.md` § "Rotating the LinkedIn token" |

## Bootstrap wrapper

**Bootstrap template is PLATFORM-OWNED (do not re-vendor it).** The
CloudFormation template is the single source of truth in **cms-platform**;
`infrastructure/bootstrap/deploy.sh` here is a thin wrapper that reads
`platform_repo` + `platform_ref` from `platform.lock`, checks the platform out
into `.cms-platform/`, exports this site's params and delegates. A bootstrap-infra
fix is made **once in cms-platform** and flows here on the next `platform_ref` bump
— never apply it locally. The wrapper pins or defaults these, and a redeploy
without them is harmful:

- **`CREATE_APEX_DNS_RECORDS=true`.** adamdaniel.ai's apex/www A-records are
  STACK-MANAGED but the platform template gates them on `CreateApexDnsRecords`
  (default `false`), so without that export a redeploy would DELETE the live apex
  DNS and take the site offline. Do NOT drop it.
- **`ADMIN_CSP_MODE=enforce`** (default; the admin CSP is enforced). Unset, the
  platform script keeps the deployed stack's mode; the wrapper's default states
  the live mode here and covers a recreated stack, which would otherwise get
  `report-only`. Roll back with
  `ADMIN_CSP_MODE=report-only bash infrastructure/bootstrap/deploy.sh`.
- **`ADMIN_DOMAIN` defaults to `admin.<apex>`**, the editor's own host (it exists;
  `cms.admin_origin` in `_config.yml`, and `<apex>/admin` redirects to it). The
  platform script re-sends every parameter, so without the default a redeploy would
  ask CloudFormation to REMOVE the admin distribution, certificate and record. Do
  NOT drop it. Roll back with `ADMIN_DOMAIN= bash infrastructure/bootstrap/deploy.sh`.
- **`CREATE_OIDC_PROVIDER=false`.** The `adamdaniel-ai-bootstrap` stack does not
  own this account's GitHub OIDC provider:
  [aws-estate](https://github.com/Adam-S-Daniel/aws-estate/blob/main/docs/access-strategy.md)'s
  `github-oidc-provider` stack holds it, retained on delete, as jodidaniel.com's
  wrapper also pins. Setting it to `true` would ask the stack to
  create a second provider for the same URL, which IAM refuses, so the deploy fails
  without changing anything.

The stack makes two deploy roles, one for production and one for previews (table
above; cms-platform's `docs/CONSUMER-PROVISIONING.md`, "Deploy roles"). The wrapper
does not source `site-params.env`, so cms-platform's `docs/ADMIN-AUTH-SECURITY.md`
step 4 does not apply here. Regression test for the wrapper's exports:
`bash scripts/test-bootstrap-deploy-wrapper.sh`.

## Analytics

Real-user monitoring is via Amazon CloudWatch RUM, deployed as a sibling CloudFormation stack `adamdaniel-ai-rum` (see `infrastructure/rum/`). The Jekyll snippet in `_includes/analytics/cloudwatch-rum.html` is a no-op unless **both** `JEKYLL_ENV=production` AND `site.analytics.cloudwatch_rum.app_monitor_id` are set, so local `jekyll serve` and PR previews stay silent. Identity-pool / app-monitor IDs are non-sensitive (visible in the rendered page source) so they live in `_config.yml`, not GitHub secrets. The automated check is platform-owned: cms-platform's `e2e/analytics-rum-client-vendored.test.js` hashes the vendored RUM client and runs the include's loader; nothing in this repo's tree tests it. Full deploy + tuning notes: [`ANALYTICS_SETUP.md`](../../ANALYTICS_SETUP.md). The cookieless visitor analytics at `/admin/analytics/` (the `analytics-api` and `analytics` stacks, the `analytics-rollup` and `analytics-stacks` workflows, `cms.analytics` in `_config.yml`) is a separate, platform-owned system: read cms-platform's [`docs/SITE-ANALYTICS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/SITE-ANALYTICS.md).

## No `actions.lock`

- **No `actions.lock` in this repo — do not add one** ([ADR 0024](https://github.com/Adam-S-Daniel/_agent-guidance/blob/main/docs/decisions/0024-actions-pin-through-lockfiles.md)). The fleet guidance's "Pinning GitHub Actions" section names the lockfile form, but cms-platform and both its consumers stay on full SHAs (a cross-repo ref to a cms-platform reusable is the exception: it stays on cms-platform's release tag, `@vX.Y.Z`, never a SHA): actionlint and `gh actions-lock --verify` both reject the platform's local-action refs, and every workflow here calls into the platform. cms-platform's [`AGENTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/AGENTS.md), section "No `actions.lock` here or in either consumer", has the detail.

## Prod loops, failure comments and flakiness

### Failure-comment composite action

Every Playwright-running workflow forwards its captured log to a shared, gitleaks-scrubbing composite action that posts (and resolves) a marker-tagged PR comment, so CI failures are triage-able without an authenticated `gh` CLI. → read `docs/WORKFLOWS.md` before adding a new Playwright-running workflow or a new failure-comment marker; see also the **post-failure-comment** skill.

### Recursion gate composite action

The three real-prod loop workflows can re-trigger themselves (their own canary-merge push matches their own `paths:` filter); a shared `recursion-gate` composite decides per-event whether the heavy loop job actually runs. → read `docs/WORKFLOWS.md` before touching loop trigger logic or adding a new self-triggering workflow; see also the **ci-watcher-loops** skill.

### Loop-aware required checks and byte-preserving harness baselines

When a real-prod loop spec mutates a persistent fixture in place, a required check and a harness `afterAll` safety net both need to agree on the fixture's canonical state — get the loop-aware exemption or the byte-preserving derivation wrong and you either deadlock the loop or silently corrupt `main`. → read `docs/CI-INVARIANTS.md` before changing a required check that asserts a `main`-state invariant or a harness baseline-restore safety net.

### CI-flakiness invariants — read before touching the prod loops / deploy waits

Six lint-locked flakiness classes — future-dated fixture builds, test-fixture leakage into public listings/crawls, the queue-aware deploy-lane wait, and more — each with a standing "do NOT undo this" guard (the audit behind them is written up in `docs/CI-INVARIANTS.md`). → read `docs/CI-INVARIANTS.md` before touching a prod loop, a deploy wait, or a public-content crawl exclusion; see also the **ci-watcher-loops** skill.
