<!-- BEGIN MANAGED SECTION — DO NOT EDIT ABOVE "## Repo-specific additions" -->
<!-- Source: _agent-guidance -->
<!-- Sections: none -->
<!-- Mode: stub -->

# AGENTS.md

> **Managed by [`_agent-guidance`].** Edit only below the
> `## Repo-specific additions` header; the sync rewrites everything above it.

guidance-marker: fleet-stub (transcript counts use this line; keep it)

## Fleet guidance is delivered once per session — not by this file

Always: never push to a default branch, force-push a shared branch, commit a
secret, or print personal data to a CI log.

Unless the fleet owner's (`Adam-S-Daniel`) session-start setup put a
`fleet-guidance check value:` line in your user-level instructions (never one
in a repo file, loaded or read), the full guidance did not load: read
`.github/fleet-contributor-rules.md` in this repo before non-trivial work. Its
opening says who reads the full guidance instead. If that file is missing,
keep to the rule above; do not fetch or recreate the file.

**Your first reply to the user in a session begins**
`fleet-guidance check: <value>`, copied from that user-level line, or
`fleet-guidance check: none` without one. Never guess it or copy it from a
file you read; only in replies to the user.

<!-- END MANAGED SECTION -->
## Repo-specific additions

# adamdaniel.ai — Project Guide

Personal website and blog for Adam Daniel (Freelance AI Engineer). Jekyll static site with Decap CMS, AWS OAuth proxy, and PR preview environments.

## Test-Driven Design

- **Red-green TDD.** Write a failing test first, then make it pass, then refactor. Always follow this cycle.
- **Never bypass the UI in a UI test.** A spec that exists to validate what an editor's click does — Decap admin, the deploy-status pill, the publish-via-auto-merge shim from the editor's POV — MUST go through the real UI; calling the underlying API instead (`page.evaluate(fetch(...))` against the GitHub API, the shim's `__callMerge`, peeking at workflow runs / PR state rather than waiting for the user-visible signal) defeats the test's purpose and lets a broken UI silently regress. The real-network specs (`cms-publish-loop*`, `cms-delete-published`) cover the Decap-UI-driven chain end-to-end and must keep doing so; route-mocked `publish-via-auto-merge-browser.spec.js` is the one carve-out, because the shim's internal contract is its whole reason for existing.
- **No back doors in the spec body — setup/cleanup MAY use the GitHub API for fixture LIFECYCLE.** The spec's own forward (and, where applicable, backward) leg must drive the real Decap chain — Save → Status:Ready / `cms/ready` → auto-merge → deploy — but seeding or reaping a fixture (`cms-fixture-pr.js`'s `seedFixtureViaPr` / `removeFixtureViaPr`, and the existence-only `afterAll` delete of an ephemeral post) is harness hygiene, not the behavior under test. → read `docs/TESTING.md` § "Test-Driven Design and the UI-test boundary" before adding an API call to a spec.

## Architecture

```text
Production:   adamdaniel.ai                     → CloudFront → S3
Preview:      preview-pr${N}.adamdaniel.ai      → CloudFront → S3 (/pr-${N}/)
CMS:          admin.adamdaniel.ai               → Decap CMS → GitHub App sign-in → Lambda
              (adamdaniel.ai/admin/ redirects there)
```

Each PR gets its own subdomain under `*.adamdaniel.ai`; a single preview
CloudFront distribution serves the whole preview bucket, and a pair of
CloudFront Functions maps `Host: preview-pr${N}...` to the S3 key prefix
`/pr-${N}/` and back, so preview and prod share one root-relative URL structure
(no `/pr-N/` in any visible URL). The platform's **preview-environments** skill has
the mechanics.

**Sign-in is a GitHub App, not an OAuth App.** Editors sign in through the GitHub
App `adamdaniel-ai-cms-signin` (live since 2026-11-30, installed on this repo only);
the old OAuth Apps were deleted on 2026-12-04. The Lambda proxy stack
`adamdaniel-ai-oauth-proxy` still brokers the handshake, and the editor is served from
`https://admin.adamdaniel.ai` (`cms.admin_origin` in `_config.yml`). Rollout record and
the permission set: cms-platform's
[`docs/ADMIN-AUTH-SECURITY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/ADMIN-AUTH-SECURITY.md#github-app-sign-in-516).

**`admin/` is GEM-DELIVERED (do not re-vendor the machinery).** The Decap admin UI and its `config*.base.yml` templates ship inside the `cms-platform-theme` gem (pinned in `Gemfile` / `platform.lock`), whose render hook copies them into `_site/admin/` at build time; this repo tracks only the site-owned seam, `admin/collections.site.yml` (with its template `admin/collections.site.yml.example`), and the e2e harness lives in the platform too (this repo tracks no `e2e/`). Change the admin UI in **cms-platform** and ship a release — the sync path is a gem bump landed by **`platform-bump.yml`**. A re-vendored copy would shadow the gem and silently drift; anything below that references in-repo `admin/config*.yml` or `e2e/cms-*.spec.js` describes the platform-owned source of truth, not files you edit here. → read `docs/CMS-ADMIN.md` § "`admin/` is gem-delivered" first.

## Deeper references

Progressive-disclosure docs — read the relevant one before working in that area; this file stays a map, not the territory.

- [`docs/WORKFLOWS.md`](docs/WORKFLOWS.md) — read when adding/changing a GitHub Actions workflow or its path filter, working out where a cron lives, or debugging a required status check; it holds this site's trigger table and caller values and points to cms-platform for the machinery.
- [`docs/CMS-ADMIN.md`](docs/CMS-ADMIN.md) — read when changing a Decap collection/field, the live-preview machinery, the posts-list dashboard, mobile admin CSS, or the HTML-embed widget seam.
- [`docs/CI-INVARIANTS.md`](docs/CI-INVARIANTS.md) — read before touching a prod publish loop, a deploy-wait, or any required check that asserts a `main`-state invariant.
- [`docs/TESTING.md`](docs/TESTING.md) — read when adding a test or running the harness against this site: the site-owned build verifier and script tests, the UI-test boundary, sandbox notes, and where cms-platform documents the Playwright suite.
- [`docs/CONTENT_GUIDE.md`](docs/CONTENT_GUIDE.md) — editor-facing walkthrough of the CMS for someone using it for the first time.
- [`docs/CONTRIBUTOR_CAPABILITIES.md`](docs/CONTRIBUTOR_CAPABILITIES.md) — maps documented contributor capabilities to the platform e2e spec that proves each one.
- [`docs/SKILLS.md`](docs/SKILLS.md) — read when adding a "see also the **X** skill" pointer, regenerating `skills.lock`, or working out which bundle a skill ships in.
- [`docs/decisions/`](docs/decisions/) — ADRs for non-obvious, load-bearing decisions; read the README there for the format and when to add one.

## Environment / WSL

- **No `sudo` in the non-interactive shell.** Do NOT run `sudo` commands inside the non-interactive bash session — they fail because no password prompt is available. Instead, output the `sudo` commands for the user to run manually in their own terminal.

## Key commands

**Check out the platform e2e harness before running any Playwright command
locally.** This repo vendors no Node toolchain — there is no root `package.json`
(see "Code quality"). The harness, and the `decap-server` /
`serve` / `@playwright/test` it needs, live in cms-platform: check
`Adam-S-Daniel/cms-platform` out at `platform.lock`'s `platform_ref` into
`.cms-platform/` (as the CI reusables do), `npm ci` in `.cms-platform/e2e`, and
run Playwright FROM there with `SITE_ROOT` pointing at this repo.
`scripts/setup-test-environment.sh` does not do that checkout — it installs apt
packages and the Gemfile gems, plus the harness install + browser download once
`.cms-platform/` exists. It calls `sudo`, so per the rule above, hand it to the
user to run in their own terminal.

```bash
# Local dev
jekyll serve --livereload          # http://localhost:4000
npx --yes decap-server             # CMS local backend (port 8081) — no root manifest, npx fetches it
                                   # (.cms-platform/e2e/node_modules/.bin/decap-server once the harness is installed)

# AWS infrastructure
bash infrastructure/bootstrap/deploy.sh     # deploy/update bootstrap stack (consumes the PLATFORM template — see note below)
bash oauth-proxy/deploy.sh                  # deploy OAuth proxy (delegates to the platform at platform_ref; needs env vars)

# Tests — from the platform harness checkout, against this site
export SITE_ROOT="$(git rev-parse --show-toplevel)"
cd .cms-platform/e2e
npx playwright test                               # full matrix (10 projects: 8 public + 2 admin)
npx playwright test --project chromium-desktop-1080 # single project (public lane)
npx playwright test glow-banding.spec.js           # single test file
```

**The admin (`@admin-read` / `@admin-write`) lane needs two workarounds in a
sandboxed / Claude-Code-web session**, neither of which CI hits: an unrehashed rbenv
`jekyll` shim (build with the full-path binary, start `serve` + `decap-server` by
hand), and WebKit's missing `.so`s (`npx playwright install-deps webkit`). →
`docs/TESTING.md` § "Sandboxed-shell gotchas for the admin e2e lane" for the exact
commands.

## GitHub Actions secrets

The AWS deploy secrets (`AWS_ROLE_ARN`, `AWS_PREVIEW_ROLE_ARN`, `PRODUCTION_CLOUDFRONT_ID`, `PREVIEW_CLOUDFRONT_ID`), `CMS_E2E_PAT`, the CMS automation App and the repository variables are provisioned the same way on every platform site: read cms-platform's [`docs/CONSUMER-PROVISIONING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONSUMER-PROVISIONING.md) (including its "Deploy roles" and "`CMS_E2E_PAT`" sections) rather than a copy here. This table keeps only what is specific to this site.

| Secret | Source | Used by |
| --- | --- | --- |
| `MASTODON_ACCESS_TOKEN` | hachyderm.io → Preferences → Development → New application, scopes `profile` + `read:statuses` + `write:statuses` (`read:statuses` is what the duplicate check needs; without it the leg fails with an `::error::`) | the platform's `cross-post.yml` reusable, via this repo's thin caller of the same name. Optional: unset prints a `::warning::` and skips the Mastodon leg (exit 0) rather than failing the run; the Substack Markdown artifact is still produced |
| `LINKEDIN_ACCESS_TOKEN` | LinkedIn developer portal token generator (app on a Company Page, products Share on LinkedIn + Sign In with LinkedIn using OpenID Connect), scopes `openid profile w_member_social`; lives 60 days, no refresh | the same `cross-post.yml` caller's LinkedIn leg. Optional: unset skips the leg with a `::warning::`. Record its mint date in the repo **variable** `LINKEDIN_TOKEN_MINTED` (YYYY-MM-DD); the weekly scheduled run goes red from day 50. Rotation: the platform's `docs/CROSS-POSTING.md` § "Rotating the LinkedIn token" |

## AWS resources (us-east-1)

| Resource | Name / ID |
| --- | --- |
| CloudFormation stack | `adamdaniel-ai-bootstrap` |
| S3 artifacts bucket | `adamdaniel-ai-cfn-artifacts` |
| S3 production bucket | `adamdaniel-ai-production` (external, not CFN-managed) |
| S3 preview bucket | `adamdaniel-ai-previews` (external, not CFN-managed) |
| CloudFront (production) | see bootstrap stack output `ProductionDistributionId` |
| CloudFront (preview) | see bootstrap stack output `PreviewDistributionId` |
| Production URL | `https://adamdaniel.ai` |
| Preview URL | `https://preview-pr${N}.adamdaniel.ai` |
| IAM role (production deploy) | `adamdaniel-ai-github-actions` (secret `AWS_ROLE_ARN`) |
| IAM role (preview deploy and visual regression) | `adamdaniel-ai-github-actions-preview` (secret `AWS_PREVIEW_ROLE_ARN`; the preview callers fall back to `AWS_ROLE_ARN` until it is set) |
| OAuth proxy stack | `adamdaniel-ai-oauth-proxy` |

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
  DNS and take the site offline. Do NOT drop it (this was a reviewer-caught
  regression in the template-removal PR, #1922).
- **`ADMIN_CSP_MODE=enforce`** (default; the admin CSP has been enforced since
  2026-10-05). The platform script defaults to `report-only`, so without the export
  a plain redeploy silently reverts the live CSP to warn-only. Roll back with
  `ADMIN_CSP_MODE=report-only bash infrastructure/bootstrap/deploy.sh`.
- **`ADMIN_DOMAIN` defaults to `admin.<apex>`**, the editor's own host (it exists;
  `cms.admin_origin` in `_config.yml`, and `<apex>/admin` redirects to it). The
  platform script re-sends every parameter, so without the default a redeploy would
  ask CloudFormation to REMOVE the admin distribution, certificate and record. Do
  NOT drop it. Roll back with `ADMIN_DOMAIN= bash infrastructure/bootstrap/deploy.sh`.
- **`CREATE_OIDC_PROVIDER=false`.** The `adamdaniel-ai-bootstrap` stack no longer
  owns this account's GitHub OIDC provider: since 2026-12-17
  [aws-estate](https://github.com/Adam-S-Daniel/aws-estate/blob/main/docs/access-strategy.md)'s
  `github-oidc-provider` stack holds it, retained on delete (cms-platform#1343), as
  jodidaniel.com's wrapper also pins. Setting it to `true` would ask the stack to
  create a second provider for the same URL, which IAM refuses, so the deploy fails
  without changing anything.

The stack makes two deploy roles, one for production and one for previews (table
above; cms-platform's `docs/CONSUMER-PROVISIONING.md`, "Deploy roles"). The wrapper
does not source `site-params.env`, so cms-platform's `docs/ADMIN-AUTH-SECURITY.md`
step 4 does not apply here. Regression test for the wrapper's exports:
`bash scripts/test-bootstrap-deploy-wrapper.sh`.

## Content model

Posts, Tags, Tools, Pages, and the `_e2e/` canary system collection are all Decap folder collections with their own field sets and gotchas (the `test_fixture` flag, the posts-list summary date-format contract, the Tools section's static-asset + iframe embed pattern, vendored-tool sync). Projects is switched off (`base_collections` in `_config.yml` leaves it out), so an editor cannot reach it. → read `docs/CMS-ADMIN.md` before adding a field, changing a collection, or touching the Tools section; see also the **embeddable-tool-pages** skill for adding a new tool.

## Live preview

The `/preview/` WYSIWYG surface, the posts-list dashboard (live-url banner, published/draft links), mobile-responsive admin CSS, and the HTML-embed widget seam are all interlinked, script-load-order-sensitive admin machinery with locked invariants (e.g. the `live-url-derive.js` → `live-url-banner.js` → `native-preview-href.js` → `posts-list-enhance.js` load order). → read `docs/CMS-ADMIN.md` before touching any admin-loaded script or the preview layout; see also the **browser-testing** and **admin-config-render** skills.

## Analytics

Real-user monitoring is via Amazon CloudWatch RUM, deployed as a sibling CloudFormation stack `adamdaniel-ai-rum` (see `infrastructure/rum/`). The Jekyll snippet in `_includes/analytics/cloudwatch-rum.html` is a no-op unless **both** `JEKYLL_ENV=production` AND `site.analytics.cloudwatch_rum.app_monitor_id` are set, so local `jekyll serve` and PR previews stay silent. Identity-pool / app-monitor IDs are non-sensitive (visible in the rendered page source) so they live in `_config.yml`, not GitHub secrets. The automated check is platform-owned: cms-platform's `e2e/analytics-rum-client-vendored.test.js` hashes the vendored RUM client and runs the include's loader; nothing in this repo's tree tests it. Full deploy + tuning notes: [`ANALYTICS_SETUP.md`](ANALYTICS_SETUP.md). The cookieless visitor analytics at `/admin/analytics/` (the `analytics-api` and `analytics` stacks, the `analytics-rollup` and `analytics-stacks` workflows, `cms.analytics` in `_config.yml`) is a separate, platform-owned system: read cms-platform's [`docs/SITE-ANALYTICS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/SITE-ANALYTICS.md).

## Code quality

**There is no lint toolchain in this repo, by decision.** It has no root `package.json` (eslint, prettier, stylelint, markdownlint-cli2, a second `@playwright/test` beside the harness's), no lockfile and no matching configs. Every reusable's `npm ci` runs in the platform's `.cms-platform/e2e` against *its* lockfile, so nothing in CI would install a root one: its Dependabot security jobs could not resolve (`docs/TESTING.md` records the case), and root `npx playwright` would resolve a different `@playwright/test` than the harness config it is handed. Don't re-add one; the platform's **code-quality** skill is the reference if a lint is ever wanted here again.

**Line width — 100 columns, house-wide.** The formatters that reflow code are all platform-side now — Prettier (`printWidth: 100`), Ruff (`line-length = 100`), RuboCop (`Layout/LineLength: Max: 100`) — and `.editorconfig` here carries `max_line_length = 100` as the editor hint. **Markdown and YAML opt out** (prose, long URLs/tables and workflow `${{ }}` expressions run longer by nature). When adding a new code language, set its formatter's width to 100 too.

**Local — pre-commit hook.** `scripts/lint-staged.sh` (platform-delivered by `dev-hooks-sync.yml`, wired into `.githooks/pre-commit` and `.gitconfig-fragment`) lints only the **staged** files of each language and **skips any linter whose tool is absent** — with no root `node_modules` that is every npm-based one here, so the hook is effectively inert on this repo and never blocks a commit. Bypass one commit with `SKIP_LINT_STAGED=1`.

**Parse structured formats with a real parser — never hand-roll.** Anything that reads a workflow, an `action.yml`, or the Decap/Jekyll config YAML goes through a real parser (the [`yaml`](https://www.npmjs.com/package/yaml) library in JS, `YAML.safe_load_file(..., aliases: true)` in Ruby), never a regex or line-scanner. GitHub workflows accept YAML anchors, so a line-based scanner silently mis-reads aliased values. Kept inline rather than deferred to a skill because it governs any script written here, not just the lint toolchain.

→ read `docs/TESTING.md` § "Code quality: lint toolchain, line width, pre-commit hook" for the full rationale behind the first three.

## Workflow path-filtering rule

Every workflow that triggers on `pull_request` or `push` must filter on its salient paths, or use the always-run + early-skip pattern if it's a required check — get this wrong and you either burn runner minutes on no-ops or create a missing-check trap that blocks every merge. → read `docs/WORKFLOWS.md` before adding a workflow trigger or changing a `paths:`/`paths-ignore:` list; see also the **workflow-path-audit** skill.

## CI / GitHub Actions

- **Validate workflow / composite-action YAML before committing.** Quote `description` and other string values that contain special characters, and parse the file with the [`yaml`](https://www.npmjs.com/package/yaml) library or `yamllint` before committing — never eyeball it. (Complements the parser rule under Code quality, which governs how tests/scripts *read* these files at runtime.)

- **No `actions.lock` in this repo — do not add one** ([ADR 0024](https://github.com/Adam-S-Daniel/_agent-guidance/blob/main/docs/decisions/0024-actions-pin-through-lockfiles.md)). The fleet guidance's "Pinning GitHub Actions" section names the lockfile form, but cms-platform and both its consumers stay on full SHAs (a cross-repo ref to a cms-platform reusable is the exception: it stays on cms-platform's release tag, `@vX.Y.Z`, never a SHA): actionlint and `gh actions-lock --verify` both reject the platform's local-action refs, and every workflow here calls into the platform. cms-platform's [`AGENTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/AGENTS.md), section "No `actions.lock` here or in either consumer", has the detail.

## Workflows

Every workflow is a thin caller of a cms-platform reusable. `docs/WORKFLOWS.md` has this site's trigger and salient-paths table, the note that **no workflow has an `on: schedule` (the crons are in `.github/scheduler.yml`)**, the values each caller supplies, and the pointers to cms-platform for branch protection (the live `main` ruleset is `consumer-main` in cms-platform's `repo-settings.yml`), the loops and the composites. → read `docs/WORKFLOWS.md` before adding a workflow, changing branch protection, or triaging a stuck/failing CI run; see also the **cms-stuck-pr-triage**, **editorial-label-audit**, **post-failure-comment** and **platform-release-and-bump** skills. A green `e2e / e2e` on a docs-only or content-only PR can mean the job reported success without running a test, by design (cms-platform's `docs/CI-INVARIANTS.md`, "A required context has one publisher").

## E2E testing

This repo tracks no specs. The 10-project browser/viewport matrix (public-page lane + admin lane), tag-based project routing (`@admin-write`/`@admin-read`), the custom `e2e/base.js` fixture and the CI harness mechanics are cms-platform's: its `docs/CONTRIBUTING.md`, `docs/CONSUMER-COMPATIBILITY.md` and `docs/E2E-PARALLELISM.md`, and the **browser-testing** skill. → read `docs/TESTING.md` for what this repo owns and for the sandbox notes before running the harness here.

## Failure-comment composite action

Every Playwright-running workflow forwards its captured log to a shared, gitleaks-scrubbing composite action that posts (and resolves) a marker-tagged PR comment, so CI failures are triage-able without an authenticated `gh` CLI. → read `docs/WORKFLOWS.md` before adding a new Playwright-running workflow or a new failure-comment marker; see also the **post-failure-comment** skill.

## Recursion gate composite action

The three real-prod loop workflows can re-trigger themselves (their own canary-merge push matches their own `paths:` filter); a shared `recursion-gate` composite decides per-event whether the heavy loop job actually runs. → read `docs/WORKFLOWS.md` before touching loop trigger logic or adding a new self-triggering workflow; see also the **ci-watcher-loops** skill.

## Loop-aware required checks and byte-preserving harness baselines

When a real-prod loop spec mutates a persistent fixture in place, a required check and a harness `afterAll` safety net both need to agree on the fixture's canonical state — get the loop-aware exemption or the byte-preserving derivation wrong and you either deadlock the loop or silently corrupt `main`. → read `docs/CI-INVARIANTS.md` before changing a required check that asserts a `main`-state invariant or a harness baseline-restore safety net.

## CI-flakiness invariants — read before touching the prod loops / deploy waits

Six lint-locked flakiness classes — future-dated fixture builds, test-fixture leakage into public listings/crawls, the queue-aware deploy-lane wait, and more — each with a standing "do NOT undo this" guard (the audit behind them is written up in `docs/CI-INVARIANTS.md`). → read `docs/CI-INVARIANTS.md` before touching a prod loop, a deploy wait, or a public-content crawl exclusion; see also the **ci-watcher-loops** skill.

## Preview environment flow

1. PR opened → Jekyll builds at root (no baseurl) → sync to `s3://adamdaniel-ai-previews/pr-{N}/`
2. CloudFront cache invalidated at `/pr-{N}/*` (what the viewer-request Function rewrites requests to)
3. Bot posts `https://preview-pr{N}.adamdaniel.ai/` as PR comment
4. PR closed → S3 files deleted, CloudFront invalidated, existing comment updated to "cleaned up"

## Skills

**This consumer vendors no platform skills — do NOT re-vendor them.**
cms-platform publishes its `skills/` as the federated **`cms-platform` bundle**
in the `agentskills` marketplace (`docs/SKILLS.md`). (The gem is NOT the skills
channel — it ships the `/admin` machinery.) Ephemeral
sessions get skills from the committed **`skills.lock`** via the
`skills-bootstrap` SessionStart hook in `.claude/hooks/` — two registries pinned
at immutable commits with a per-skill sha256; on a durable machine the
hook is a deliberate no-op.

- **`skills.lock` pins commits, not branches, so it does not self-update.**
  Regenerate it with `agentskills`' `scripts/generate_skills_lock.py`
  (`--check-current` reports the gap). Bumping `platform_ref` does NOT move it.
- **That hook's SessionStart entry carries `timeout: 90`, not the `30` its
  sibling uses** — its own fetch budget is 60s, so a 30s harness timeout would
  kill it mid-fetch. JSON has no comments, hence the note here.
- **The one site-owned skill is `.claude/skills/embeddable-tool-pages/`** (adding
  a `/tools/` page — see `docs/CMS-ADMIN.md`, "Tools section"). Nothing syncs it.

→ read `docs/SKILLS.md` before adding a skill pointer or regenerating the lock;
it maps every "see also the **X** skill" pointer here to the bundle that ships it
(including `workflow-path-audit`, which ships in the `adam-coding-anywhere` bundle).
